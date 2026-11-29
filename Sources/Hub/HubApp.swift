import SwiftUI

@main
struct HubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = HubModel()

    init() { SettingsKey.registerDefaults() }

    var body: some Scene {
        Window("Hub", id: "main") {
            ContentView()
                .environmentObject(model)
                .modifier(AccentTint())
                .frame(minWidth: 760, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 900)
        .commands { HubCommands(model: model) }

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { SettingsKey.applyAppearance() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct HubCommands: Commands {
    @ObservedObject var model: HubModel

    var body: some Commands {
        CommandMenu("Uygulamalar") {
            ForEach(Array(model.apps.prefix(9).enumerated()), id: \.element.id) { index, app in
                Button(app.name) { model.select(app.id) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            Button("Uygulama ekle…") { model.showingAddSheet = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .windowSize) {
            Button("Ekranı doldur") { WindowFill.toggle(NSApp.windows.first { $0.isVisible && !$0.isSheet && $0.canBecomeMain }) }
                .keyboardShortcut("f", modifiers: [.control, .command])
        }
        CommandMenu("Gezinti") {
            Button("Geri") { model.currentSession?.webView.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button("İleri") { model.currentSession?.webView.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            Button("Yenile") { model.currentSession?.webView.reload() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Ana sayfaya dön") { model.currentSession?.goHome() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Resim içinde resim") { model.currentSession?.togglePictureInPicture() }
                .keyboardShortcut("p", modifiers: [.control, .command])
            Divider()
            Button("Adresi kopyala") { model.currentSession?.copyURL() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Tarayıcıda aç") { model.currentSession?.openExternally() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
    }
}
