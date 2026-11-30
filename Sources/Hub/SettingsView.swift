import ServiceManagement
import SwiftUI

enum SettingsKey {
    static let appearance = "appearance"
    static let accent = "accent"
    static let autoPiP = "autoPiP"
    static let musicBar = "musicBar"
    static let musicSource = "musicSource"
    static let nativeInset = "nativeInset"
    static let sleepAfter = "sleepAfterMinutes"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            appearance: "system",
            accent: AccentPalette.system.rawValue,
            autoPiP: true,
            musicBar: true,
            musicSource: "auto",
            nativeInset: 10.0,
            sleepAfter: 30,
        ])
    }

    static func applyAppearance() {
        switch UserDefaults.standard.string(forKey: appearance) {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

enum AccentPalette: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, yellow, green, graphite

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: "Sistem"
        case .blue: "Mavi"
        case .purple: "Mor"
        case .pink: "Pembe"
        case .red: "Kırmızı"
        case .orange: "Turuncu"
        case .yellow: "Sarı"
        case .green: "Yeşil"
        case .graphite: "Grafit"
        }
    }

    var color: Color {
        switch self {
        case .system: .accentColor
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .graphite: .gray
        }
    }
}

struct AccentTint: ViewModifier {
    @AppStorage(SettingsKey.accent) private var accent = AccentPalette.system.rawValue

    func body(content: Content) -> some View {
        content.tint((AccentPalette(rawValue: accent) ?? .system).color)
    }
}

private struct AccentSwatches: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AccentPalette.allCases) { option in
                let isSelected = selection == option.rawValue
                Button { selection = option.rawValue } label: {
                    Circle()
                        .fill(option == .system ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center)) : AnyShapeStyle(option.color))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(.black.opacity(0.15)))
                        .overlay {
                            if isSelected { Circle().fill(.white).frame(width: 6, height: 6) }
                        }
                        .padding(2)
                        .overlay(Circle().strokeBorder(isSelected ? option.color : .clear, lineWidth: 2))
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(option.displayName)
            }
        }
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("Genel", systemImage: "gearshape") }
            AppsSettings().tabItem { Label("Uygulamalar", systemImage: "square.grid.2x2") }
            MusicSettings().tabItem { Label("Müzik", systemImage: "music.note") }
        }
        .frame(width: 560, height: 460)
        .modifier(AccentTint())
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.appearance) private var appearance = "system"
    @AppStorage(SettingsKey.accent) private var accent = AccentPalette.system.rawValue
    @AppStorage(SettingsKey.autoPiP) private var autoPiP = true
    @AppStorage(SettingsKey.nativeInset) private var nativeInset = 10.0
    @AppStorage(SettingsKey.sleepAfter) private var sleepAfter = 30
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ViewState private var loginError: String?

    var body: some View {
        Form {
            Picker("Görünüm", selection: $appearance) {
                Text("Sistem").tag("system")
                Text("Açık").tag("light")
                Text("Koyu").tag("dark")
            }
            .onChange(of: appearance) { SettingsKey.applyAppearance() }

            LabeledContent("Vurgu rengi") { AccentSwatches(selection: $accent) }

            Toggle("Girişte Hub'ı aç", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }

            Section("Web servisleri") {
                Picker("Kullanılmayanları uyut", selection: $sleepAfter) {
                    Text("Kapalı").tag(0)
                    Text("15 dakika sonra").tag(15)
                    Text("30 dakika sonra").tag(30)
                    Text("1 saat sonra").tag(60)
                    Text("3 saat sonra").tag(180)
                }
                Text("Uyuyan servis bellekten çıkar, tıklayınca yeniden yüklenir. Bildirim beklediğin servisleri (ör. WhatsApp) kenar çubuğunda sağ tıklayıp \"Her zaman açık tut\" yap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Video") {
                Toggle("Sekme değiştirince oynayan videoyu resim içinde resme al", isOn: $autoPiP)
            }

            Section("Mac uygulamaları") {
                LabeledContent("Pencere kenar boşluğu") {
                    HStack {
                        Slider(value: $nativeInset, in: 0...24, step: 2).frame(width: 180)
                        Text("\(Int(nativeInset)) pt").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                .onChange(of: nativeInset) { model.native.refreshLayout() }
                LabeledContent("Erişilebilirlik izni") {
                    if model.native.isTrusted {
                        Label("Verildi", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("İzin ver") { model.native.requestTrust() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppsSettings: View {
    @EnvironmentObject private var model: HubModel
    @ViewState private var showingAdd = false

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(Array(model.apps.enumerated()), id: \.element.id) { index, item in
                    AppRow(item: item, index: index)
                }
            }
            Divider()
            HStack {
                Button { showingAdd = true } label: { Label("Uygulama ekle", systemImage: "plus") }
                Spacer()
                Text("Sıra, ⌘1…9 kısayollarını belirler.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .sheet(isPresented: $showingAdd) { AddAppSheet() }
    }
}

private struct AppRow: View {
    @EnvironmentObject private var model: HubModel
    let item: HubItem
    let index: Int
    @ViewState private var name = ""
    @ViewState private var address = ""

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(app: item, image: model.icons[item.id]).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Ad", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .onSubmit { model.rename(item.id, to: name) }
                if item.webURL != nil {
                    TextField("Adres", text: $address)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .onSubmit { model.updateURL(item.id, to: address) }
                } else {
                    Text("Mac uygulaması").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { model.move(item.id, by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(index == 0)
            Button { model.move(item.id, by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(index == model.apps.count - 1)
            Button(role: .destructive) { model.remove(item.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
        .onAppear {
            name = item.name
            address = item.webURL?.absoluteString ?? ""
        }
    }
}

private struct MusicSettings: View {
    @AppStorage(SettingsKey.musicBar) private var musicBar = true
    @AppStorage(SettingsKey.musicSource) private var musicSource = "auto"

    var body: some View {
        Form {
            Toggle("Altta müzik çubuğunu göster", isOn: $musicBar)
            Picker("Kaynak", selection: $musicSource) {
                Text("Otomatik (çalan uygulama)").tag("auto")
                ForEach(MusicSource.allCases) { Text($0.displayName).tag($0.rawValue) }
            }
            .disabled(!musicBar)
            Text("Hub, Spotify ve Apple Music'i yalnızca açıksa kontrol eder; ilk kullanımda macOS otomasyon izni ister.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
