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
    static let globalShortcuts = "globalShortcuts"
    static let webNotifications = "webNotifications"
    static let dailyPlan = "dailyPlan"
    static let focusMinutes = "focusMinutes"
    static let breakMinutes = "breakMinutes"
    static let focusSilence = "focusSilence"
    static let keepAwakeAtLaunch = "keepAwakeAtLaunch"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            appearance: "system",
            accent: AccentPalette.system.rawValue,
            autoPiP: true,
            musicBar: true,
            musicSource: "auto",
            nativeInset: 10.0,
            sleepAfter: 30,
            globalShortcuts: true,
            webNotifications: true,
            dailyPlan: true,
            focusMinutes: 25,
            breakMinutes: 5,
            focusSilence: true,
            keepAwakeAtLaunch: false,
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
        case .system: "System"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .graphite: "Graphite"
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
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            AppsSettings().tabItem { Label("Apps", systemImage: "square.grid.2x2") }
            MusicSettings().tabItem { Label("Music", systemImage: "music.note") }
            TVSettings().tabItem { Label("TV", systemImage: "tv") }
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
    @AppStorage(SettingsKey.globalShortcuts) private var globalShortcuts = true
    @AppStorage(SettingsKey.webNotifications) private var webNotifications = true
    @AppStorage(SettingsKey.dailyPlan) private var dailyPlan = true
    @AppStorage(SettingsKey.focusMinutes) private var focusMinutes = 25
    @AppStorage(SettingsKey.breakMinutes) private var breakMinutes = 5
    @AppStorage(SettingsKey.focusSilence) private var focusSilence = true
    @AppStorage(SettingsKey.keepAwakeAtLaunch) private var keepAwakeAtLaunch = false
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ViewState private var loginError: String?

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .onChange(of: appearance) { SettingsKey.applyAppearance() }

            LabeledContent("Accent color") { AccentSwatches(selection: $accent) }

            Toggle("Open Hub at login", isOn: $launchAtLogin)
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

            Section("Shortcuts") {
                Toggle("Shortcuts also work while Hub is in the background", isOn: $globalShortcuts)
                    .onChange(of: globalShortcuts) { model.switcher.applySettings() }
                Text("⌥Tab switches between apps: hold ⌥, press Tab to move forward or ⇧Tab to go back, and release ⌥ to switch. A single tap returns to the previous app. ⌥⌘1…9 jumps straight to an app by its position.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                Toggle("Show notifications from web services", isOn: $webNotifications)
                Text("Right-click a service in the sidebar to turn its notifications off. A sleeping service can't send notifications, so set the ones you expect them from to \"Keep always on\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open macOS notification settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }

            Section("Today") {
                Toggle("Open the Today panel at the start of each day", isOn: $dailyPlan)
                Text("Write a time at the start or end of a task (14:00 Report) to get a reminder at that time. ⌥N opens the panel from anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Focus") {
                Picker("Focus length", selection: $focusMinutes) {
                    ForEach([15, 25, 30, 45, 50, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Picker("Break length", selection: $breakMinutes) {
                    ForEach([5, 10, 15], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Toggle("Hold web notifications and hide badges while focusing", isOn: $focusSilence)
                Text("Every fourth break is three times longer. Held notifications arrive as one summary when the break starts. Mac apps like Teams keep their own notifications; use macOS Focus for those.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Keep awake") {
                Toggle("Keep the Mac awake whenever Hub is open", isOn: $keepAwakeAtLaunch)
                    .onChange(of: keepAwakeAtLaunch) { _, on in
                        if on { model.keepAwake.turnOn(minutes: nil) } else { model.keepAwake.turnOff() }
                    }
                Text("Turns on the cup in the bottom bar when Hub starts, like Caffeine. It stops when Hub quits; closing the lid still puts the Mac to sleep.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Web services") {
                Picker("Put unused services to sleep", selection: $sleepAfter) {
                    Text("Off").tag(0)
                    Text("After 15 minutes").tag(15)
                    Text("After 30 minutes").tag(30)
                    Text("After 1 hour").tag(60)
                    Text("After 3 hours").tag(180)
                }
                Text("A sleeping service is unloaded from memory and reloads when you click it. Right-click services you expect notifications from (e.g. WhatsApp) in the sidebar and choose \"Keep always on\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Video") {
                Toggle("Move playing video to Picture in Picture when switching apps", isOn: $autoPiP)
            }

            Section("Mac apps") {
                LabeledContent("Window margin") {
                    HStack {
                        Slider(value: $nativeInset, in: 0...24, step: 2).frame(width: 180)
                        Text("\(Int(nativeInset)) pt").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                .onChange(of: nativeInset) { model.native.refreshLayout() }
                LabeledContent("Accessibility access") {
                    if model.native.isTrusted {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Grant access") { model.native.requestTrust() }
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
                Button { showingAdd = true } label: { Label("Add app", systemImage: "plus") }
                Spacer()
                Text("Order sets the ⌘1…9 shortcuts (⌥⌘1…9 while Hub is in the background).").font(.caption).foregroundStyle(.secondary)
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
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .onSubmit { model.rename(item.id, to: name) }
                if item.webURL != nil {
                    TextField("Address", text: $address)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .onSubmit { model.updateURL(item.id, to: address) }
                } else {
                    Text("Mac app").font(.system(size: 11)).foregroundStyle(.secondary)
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
            Toggle("Show the music bar at the bottom", isOn: $musicBar)
            Picker("Source", selection: $musicSource) {
                Text("Automatic (whichever is playing)").tag("auto")
                ForEach(MusicSource.allCases) { Text($0.displayName).tag($0.rawValue) }
            }
            .disabled(!musicBar)
            Text("Hub controls Spotify and Apple Music only while they are open; macOS asks for automation permission the first time.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
