import SwiftUI

@main
struct HubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = HubModel()
    @AppStorage(SettingsKey.menuBarIcon) private var menuBarIcon = true

    init() { SettingsKey.registerDefaults() }

    var body: some Scene {
        Window("Unipane", id: "main") {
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

        MenuBarExtra(isInserted: $menuBarIcon) {
            MenuBarPanel(focus: model.focus, music: model.music, planner: model.planner, awake: model.keepAwake)
                .environmentObject(model)
        } label: {
            MenuBarLabel(focus: model.focus)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { SettingsKey.applyAppearance() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Links handed over by macOS while Hub is the default browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where ["http", "https"].contains(url.scheme?.lowercased() ?? "") { LinkRouter.shared.open(url) }
        }
    }
}

struct HubCommands: Commands {
    @ObservedObject var model: HubModel

    var body: some Commands {
        CommandMenu("Apps") {
            ForEach(Array(model.apps.prefix(9).enumerated()), id: \.element.id) { index, app in
                Button(app.name) { model.select(app.id) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            Button("Today Panel") { model.togglePlanner() }
                .keyboardShortcut("n", modifiers: .option)
            Button("TV") { model.toggleTV() }
                .keyboardShortcut("t", modifiers: .option)
            Button("iPhone Mirroring") { model.togglePhone() }
                .keyboardShortcut("i", modifiers: .option)
            Button("Add app…") { model.showingAddSheet = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .windowSize) {
            Button("Fill screen") { WindowFill.toggle(NSApp.windows.first { $0.isVisible && !$0.isSheet && $0.canBecomeMain }) }
                .keyboardShortcut("f", modifiers: [.control, .command])
        }
        CommandMenu("Navigation") {
            Button("Back") { model.currentSession?.webView.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button("Forward") { model.currentSession?.webView.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            Button("Reload") { model.currentSession?.webView.reload() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Go to home page") { model.currentSession?.goHome() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Picture in Picture") { model.currentSession?.togglePictureInPicture() }
                .keyboardShortcut("p", modifiers: [.control, .command])
            Divider()
            Button("Copy address") { model.currentSession?.copyURL() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Open in browser") { model.currentSession?.openExternally() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
    }
}
