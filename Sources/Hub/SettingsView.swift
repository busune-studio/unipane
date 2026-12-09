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
    static let theme = "theme"
    static let customBase = "customThemeBase"
    static let customAccent = "customThemeAccent"
    static let iconStyle = "iconStyle"
    static let menuBarIcon = "menuBarIcon"
    static let clockPlace = "clockPlace"
    static let clock12h = "clock12h"
    static let clockSeconds = "clockSeconds"
    static let clockDate = "clockDate"
    static let linkBrowser = "linkBrowser"
    static let switchAnimation = "switchAnimation"
    static let petOn = "petOn"
    static let petName = "petName"
    static let petFigure = "petFigure"
    static let petSize = "petSize"
    static let petActivity = "petActivity"
    static let petClimb = "petClimb"
    static let petFocusStill = "petFocusStill"
    static let petSleeps = "petSleeps"
    static let petBubbles = "petBubbles"
    static let petSounds = "petSounds"
    static let voice = "voice"
    static let petFullness = "petFullness"
    static let petFedAt = "petFedAt"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            appearance: "system",
            switchAnimation: true,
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
            theme: "system",
            customBase: 0x2B2F36,
            customAccent: 0x5B8DEF,
            iconStyle: IconStyle.color.rawValue,
            menuBarIcon: true,
            voice: true,
            petOn: true,
            petName: "Mochi",
            petFigure: PetFigure.cat.rawValue,
            petSize: PetSize.medium.rawValue,
            petActivity: PetActivity.normal.rawValue,
            petClimb: true,
            petFocusStill: true,
            petSleeps: true,
            petBubbles: true,
            petSounds: true,
        ])
    }

    static func applyAppearance() {
        if let dark = HubTheme.current.dark {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            return
        }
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
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.customBase) private var customBase = 0x2B2F36
    @AppStorage(SettingsKey.customAccent) private var customAccent = 0x5B8DEF

    // "System" accent defers to the theme's own accent when it has one.
    func body(content: Content) -> some View {
        let palette = AccentPalette(rawValue: accent) ?? .system
        let theme = HubTheme.resolve(self.theme, base: customBase, accent: customAccent)
        return content.tint(palette == .system ? (theme.accent ?? palette.color) : palette.color)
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

// System Settings style: a sidebar of coloured icons, one pane per topic.
enum SettingsPane: String, CaseIterable, Identifiable {
    case appearance, shortcuts, today, notifications, web, mac, awake, apps, music, tv, pet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .shortcuts: "Shortcuts"
        case .today: "Today & Focus"
        case .notifications: "Notifications"
        case .web: "Web Services"
        case .mac: "Mac Apps"
        case .awake: "Keep Awake"
        case .apps: "Apps"
        case .music: "Music"
        case .tv: "TV"
        case .pet: "Pet"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette.fill"
        case .shortcuts: "keyboard.fill"
        case .today: "checklist"
        case .notifications: "bell.badge.fill"
        case .web: "globe"
        case .mac: "macwindow"
        case .awake: "cup.and.heat.waves.fill"
        case .apps: "square.grid.2x2.fill"
        case .music: "music.note"
        case .tv: "tv.fill"
        case .pet: "pawprint.fill"
        }
    }

    var color: Color {
        switch self {
        case .appearance: .purple
        case .shortcuts: .gray
        case .today: .orange
        case .notifications: .red
        case .web: .blue
        case .mac: .indigo
        case .awake: .brown
        case .apps: .teal
        case .music: .pink
        case .tv: .cyan
        case .pet: .green
        }
    }
}

struct SettingsView: View {
    @ViewState private var pane: SettingsPane = .appearance

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                Section {
                    ForEach([SettingsPane.appearance, .shortcuts, .today, .notifications]) { row($0) }
                }
                Section {
                    ForEach([SettingsPane.web, .mac, .awake]) { row($0) }
                }
                Section {
                    ForEach([SettingsPane.apps, .music, .tv, .pet]) { row($0) }
                }
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            detail
                .navigationTitle(pane.title)
        }
        .frame(width: 760, height: 560)
        .modifier(AccentTint())
    }

    private func row(_ pane: SettingsPane) -> some View {
        Label {
            Text(pane.title)
        } icon: {
            Image(systemName: pane.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(pane.color.gradient))
        }
        .tag(pane)
    }

    @ViewBuilder
    private var detail: some View {
        switch pane {
        case .appearance: AppearanceSettings()
        case .shortcuts: ShortcutSettings()
        case .today: TodaySettings()
        case .notifications: NotificationSettings()
        case .web: WebSettings()
        case .mac: MacAppSettings()
        case .awake: AwakeSettings()
        case .apps: AppsSettings()
        case .music: MusicSettings()
        case .tv: TVSettings()
        case .pet: PetSettings()
        }
    }
}

// Pane header: big coloured icon, title and one line on what the pane is for.
struct PaneHeader: View {
    let pane: SettingsPane
    let subtitle: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: pane.symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 11).fill(pane.color.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}

private struct AppearanceSettings: View {
    @AppStorage(SettingsKey.appearance) private var appearance = "system"
    @AppStorage(SettingsKey.accent) private var accent = AccentPalette.system.rawValue
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.iconStyle) private var iconStyle = IconStyle.color.rawValue
    @AppStorage(SettingsKey.menuBarIcon) private var menuBarIcon = true
    @AppStorage(SettingsKey.switchAnimation) private var switchAnimation = true
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ViewState private var loginError: String?

    var body: some View {
        Form {
            Section { PaneHeader(pane: .appearance, subtitle: "Theme, colours and icons of Unipane's own frame.") }
            Section("Theme") {
                ThemePicker()
                if theme != "system" {
                    Note("Light or dark comes from the theme. Web services switch to their own dark or light mode with it.")
                }
            }
            Section {
                LabeledContent("Accent color") { AccentSwatches(selection: $accent) }
                Picker("Sidebar icons", selection: $iconStyle) {
                    ForEach(IconStyle.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .onChange(of: appearance) { SettingsKey.applyAppearance() }
                .disabled(theme != "system")
                Toggle("Show Unipane in the menu bar", isOn: $menuBarIcon)
                Toggle("Slide between web services when switching", isOn: $switchAnimation)
            }
            ClockSettings()
            Section {
                Toggle("Open Unipane at login", isOn: $launchAtLogin)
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
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutSettings: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.globalShortcuts) private var globalShortcuts = true

    private let list: [(String, String)] = [
        ("⌥Tab", "Switch between apps (hold ⌥, Tab / ⇧Tab, release)"),
        ("⌥⌘1…9", "Jump to an app by its place in the sidebar"),
        ("⌥N", "Today panel"),
        ("⌥I", "iPhone Mirroring"),
        ("⌥T", "TV"),
        ("⌥V", "Talk to the pet (voice command)"),
        ("⌘1…9", "Jump to an app while Unipane is in front"),
        ("⌃⌘F", "Fill the screen"),
        ("⌃⌘P", "Picture in Picture"),
    ]

    var body: some View {
        Form {
            Section { PaneHeader(pane: .shortcuts, subtitle: "Reach Unipane's apps and surfaces from anywhere.") }
            Section {
                Toggle("Shortcuts also work while Unipane is in the background", isOn: $globalShortcuts)
                    .onChange(of: globalShortcuts) { model.switcher.applySettings() }
            }
            Section("Keys") {
                ForEach(list, id: \.0) { key, action in
                    LabeledContent(action) {
                        Text(key).font(.system(size: 12, weight: .medium, design: .rounded))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct TodaySettings: View {
    @AppStorage(SettingsKey.dailyPlan) private var dailyPlan = true
    @AppStorage(SettingsKey.focusMinutes) private var focusMinutes = 25
    @AppStorage(SettingsKey.breakMinutes) private var breakMinutes = 5
    @AppStorage(SettingsKey.focusSilence) private var focusSilence = true

    var body: some View {
        Form {
            Section { PaneHeader(pane: .today, subtitle: "The Today panel, reminders and the focus timer.") }
            Section("Today") {
                Toggle("Open the Today panel at the start of each day", isOn: $dailyPlan)
                Note("Write a time at the start or end of a task (14:00 Report) to get a reminder at that time. ⌥N opens the panel from anywhere.")
            }
            Section("Focus") {
                Picker("Focus length", selection: $focusMinutes) {
                    ForEach([15, 25, 30, 45, 50, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Picker("Break length", selection: $breakMinutes) {
                    ForEach([5, 10, 15], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Toggle("Hold web notifications and hide badges while focusing", isOn: $focusSilence)
                Note("Every fourth break is three times longer. Held notifications arrive as one summary when the break starts. Mac apps like Teams keep their own notifications; use macOS Focus for those.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotificationSettings: View {
    @AppStorage(SettingsKey.webNotifications) private var webNotifications = true

    var body: some View {
        Form {
            Section { PaneHeader(pane: .notifications, subtitle: "Notifications from web services, sent through macOS.") }
            Section {
                Toggle("Show notifications from web services", isOn: $webNotifications)
                Note("Right-click a service in the sidebar to turn its notifications off. A sleeping service can't send notifications, so set the ones you expect them from to \"Keep always on\".")
                Button("Open macOS notification settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct WebSettings: View {
    @AppStorage(SettingsKey.sleepAfter) private var sleepAfter = 30
    @AppStorage(SettingsKey.autoPiP) private var autoPiP = true

    var body: some View {
        Form {
            Section { PaneHeader(pane: .web, subtitle: "Memory use and video for services opened inside Unipane.") }
            Section("Memory") {
                Picker("Put unused services to sleep", selection: $sleepAfter) {
                    Text("Off").tag(0)
                    Text("After 15 minutes").tag(15)
                    Text("After 30 minutes").tag(30)
                    Text("After 1 hour").tag(60)
                    Text("After 3 hours").tag(180)
                }
                Note("A sleeping service is unloaded from memory and reloads when you click it. Right-click services you expect notifications from (e.g. WhatsApp) in the sidebar and choose \"Keep always on\".")
            }
            Section("Video") {
                Toggle("Move playing video to Picture in Picture when switching apps", isOn: $autoPiP)
            }
            LinkSettings()
        }
        .formStyle(.grouped)
    }
}

private struct MacAppSettings: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.nativeInset) private var nativeInset = 10.0

    var body: some View {
        Form {
            Section { PaneHeader(pane: .mac, subtitle: "Mac apps placed in Unipane's middle, like Teams or Outlook.") }
            Section {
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
                Note("Accessibility access lets Unipane move, show and hide other apps' windows. It is also needed for iPhone Mirroring.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AwakeSettings: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.keepAwakeAtLaunch) private var keepAwakeAtLaunch = false

    var body: some View {
        Form {
            Section { PaneHeader(pane: .awake, subtitle: "The cup in the bottom bar keeps the Mac and display awake.") }
            Section {
                Toggle("Keep the Mac awake whenever Unipane is open", isOn: $keepAwakeAtLaunch)
                    .onChange(of: keepAwakeAtLaunch) { _, on in
                        if on { model.keepAwake.turnOn(minutes: nil) } else { model.keepAwake.turnOff() }
                    }
                Note("Turns on the cup when Unipane starts, like Caffeine. It stops when Unipane quits; closing the lid still puts the Mac to sleep. Right-click the cup for a time limit.")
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
                Text("Order sets the ⌘1…9 shortcuts (⌥⌘1…9 while Unipane is in the background).").font(.caption).foregroundStyle(.secondary)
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
            Section { PaneHeader(pane: .music, subtitle: "The music bar for Spotify and Apple Music, apps or web.") }
            Toggle("Show the music bar at the bottom", isOn: $musicBar)
            Picker("Source", selection: $musicSource) {
                Text("Automatic (whichever is playing)").tag("auto")
                ForEach(MusicSource.allCases) { Text($0.displayName).tag($0.rawValue) }
            }
            .disabled(!musicBar)
            Text("Unipane controls Spotify and Apple Music only while they are open; macOS asks for automation permission the first time.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
