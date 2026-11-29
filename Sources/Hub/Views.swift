import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Group {
                if let session = model.currentSession {
                    VStack(spacing: 0) {
                        NavBar(session: session)
                        WebStage(model: model, selected: session)
                    }
                } else {
                    EmptyState()
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(.rect(cornerRadius: 10))
            .padding([.top, .bottom, .trailing], 8)
        }
        .background(VisualEffect().ignoresSafeArea())
        .ignoresSafeArea()
        .sheet(isPresented: $model.showingAddSheet) { AddAppSheet() }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(model.apps.enumerated()), id: \.element.id) { index, app in
                AppButton(app: app, index: index)
            }
            Spacer()
            Button { model.showingAddSheet = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Uygulama ekle (⇧⌘N)")
        }
        .padding(.top, 44)
        .padding(.bottom, 14)
        .frame(width: 64)
        .gesture(WindowDragGesture())
    }
}

struct AppButton: View {
    @EnvironmentObject private var model: HubModel
    let app: WebApp
    let index: Int

    private var isSelected: Bool { model.selectedID == app.id }

    var body: some View {
        Button { model.select(app.id) } label: {
            AppIcon(app: app, image: model.icons[app.id])
                .frame(width: 30, height: 30)
                .padding(5)
                .background(
                    RoundedRectangle(cornerRadius: 9)
                        .fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(index < 9 ? "\(app.name)  ⌘\(index + 1)" : app.name)
        .contextMenu {
            Button("Yukarı taşı") { model.move(app.id, by: -1) }.disabled(index == 0)
            Button("Aşağı taşı") { model.move(app.id, by: 1) }.disabled(index == model.apps.count - 1)
            Divider()
            Button("Kaldır", role: .destructive) { model.remove(app.id) }
        }
    }
}

struct AppIcon: View {
    let app: WebApp
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .clipShape(.rect(cornerRadius: 7))
        } else {
            RoundedRectangle(cornerRadius: 7)
                .fill(.quaternary)
                .overlay(Text(app.name.prefix(1).uppercased()).font(.system(size: 14, weight: .semibold)))
        }
    }
}

struct NavBar: View {
    @ObservedObject var session: WebSession

    var body: some View {
        HStack(spacing: 4) {
            navButton("chevron.left", "Geri (⌘[)", enabled: session.canGoBack) { session.webView.goBack() }
            navButton("chevron.right", "İleri (⌘])", enabled: session.canGoForward) { session.webView.goForward() }
            navButton(session.isLoading ? "xmark" : "arrow.clockwise", "Yenile (⌘R)", enabled: true) {
                if session.isLoading { session.webView.stopLoading() } else { session.webView.reload() }
            }
            Text(session.title.isEmpty ? session.app.name : session.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.leading, 6)
            Text(session.url?.host ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer()
            navButton("arrow.up.right.square", "Tarayıcıda aç (⇧⌘O)", enabled: session.url != nil) { session.openExternally() }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
        .overlay(alignment: .bottom) { Divider() }
    }

    private func navButton(_ symbol: String, _ help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .disabled(!enabled)
        .help(help)
    }
}

struct WebStage: NSViewRepresentable {
    let model: HubModel
    let selected: WebSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let view = selected.webView
        if view.superview !== container {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        for sub in container.subviews { sub.isHidden = sub !== view }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }
}

struct EmptyState: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 12) {
            Text("Henüz uygulama yok").font(.title3)
            Button("Uygulama ekle") { model.showingAddSheet = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AddAppSheet: View {
    @EnvironmentObject private var model: HubModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""

    private var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), url.host?.contains(".") == true else { return nil }
        return url
    }

    var body: some View {
        Form {
            TextField("Adres", text: $address, prompt: Text("youtube.com"))
            TextField("Ad", text: $name, prompt: Text(url?.host?.replacingOccurrences(of: "www.", with: "") ?? "YouTube"))
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    guard let url else { return }
                    let fallback = url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
                    model.add(name: name.isEmpty ? fallback : name, url: url)
                    dismiss()
                }
                .disabled(url == nil)
            }
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
