import AppKit
import ApplicationServices

@MainActor
final class NativeAppHost: ObservableObject {
    @Published private(set) var isTrusted = AXIsProcessTrusted()
    @Published private(set) var lastError: String?

    private(set) var active: HubItem?
    private var contentFrame: CGRect = .zero
    private weak var hubWindow: NSWindow?
    private var pendingActivation: DispatchWorkItem?
    private var trustTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hubBecameActive() }
        })
        observers.append(center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let item = self?.active { self?.hide(item) } }
        })
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            self?.pendingActivation?.cancel()
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            if event.window === self?.hubWindow { self?.scheduleReturnAfterClick() }
            return event
        }
        if !isTrusted { watchTrust() }
    }

    func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isTrusted = AXIsProcessTrustedWithOptions(options)
        if !isTrusted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            watchTrust()
        }
    }

    private func watchTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted() else { return }
                timer.invalidate()
                self.isTrusted = true
                if let item = self.active { self.show(item) }
            }
        }
    }

    func updateContentFrame(_ frame: CGRect, in window: NSWindow) {
        hubWindow = window
        guard frame != contentFrame, frame.width > 0, frame.height > 0 else { return }
        contentFrame = frame
        realign()
    }

    func show(_ item: HubItem) {
        guard case .native(let bundleID, let path) = item.kind else { return }
        pendingActivation?.cancel()
        active = item
        lastError = nil
        Task {
            guard let app = await launch(bundleID: bundleID, path: path) else {
                lastError = "Couldn't open \(item.name)."
                return
            }
            guard active?.id == item.id else { return }
            setHidden(app, false)
            app.activate()
            await align(app, retries: 30, for: item.id)
        }
    }

    func hide(_ item: HubItem) {
        guard case .native(let bundleID, _) = item.kind else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        apps.forEach { setHidden($0, true) }
        // Some apps (Teams) bring a window back right after being hidden; check once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.active?.id != item.id else { return }
            apps.filter { !$0.isHidden && !$0.isTerminated }.forEach { self.setHidden($0, true) }
        }
    }

    // NSRunningApplication.hide()/unhide() are ignored by some apps (Safari); the AX hidden attribute works for all of them.
    private func setHidden(_ app: NSRunningApplication, _ hidden: Bool) {
        if isTrusted {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            let value: CFBoolean = hidden ? kCFBooleanTrue : kCFBooleanFalse
            if AXUIElementSetAttributeValue(element, kAXHiddenAttribute as CFString, value) == .success { return }
        }
        if hidden { app.hide() } else { app.unhide() }
    }

    func release() {
        pendingActivation?.cancel()
        active = nil
    }

    func refreshLayout() { realign() }

    // Badge text the Dock shows for each app, keyed by the app's path.
    func dockBadges() -> [String: String] {
        guard isTrusted, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
        }
        var badges: [String: String] = [:]
        let lists = value(AXUIElementCreateApplication(dock.processIdentifier), kAXChildrenAttribute) as? [AXUIElement] ?? []
        for list in lists {
            for item in value(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard let url = value(item, kAXURLAttribute) as? URL, let label = value(item, "AXStatusLabel") as? String else { continue }
                badges[url.standardizedFileURL.path] = label
            }
        }
        return badges
    }

    private func realign() {
        guard let item = active, case .native(let bundleID, _) = item.kind,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        Task { await align(app, retries: 0, for: item.id) }
    }

    // Returning to Hub (Cmd-Tab, Dock) while a native app is selected should surface that app, unless the user is clicking inside Hub.
    private func hubBecameActive() {
        guard let item = active, case .native(let bundleID, _) = item.kind else { return }
        pendingActivation?.cancel()
        guard NSEvent.pressedMouseButtons == 0, !Self.hubIsBusy else { return }
        let work = DispatchWorkItem { [weak self] in
            guard self?.active?.id == item.id, NSEvent.pressedMouseButtons == 0, !Self.hubIsBusy else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
        }
        pendingActivation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // A click in Hub's own chrome (music bar, top bar) brings Hub forward over the native window; hand focus back once the click is handled.
    private func scheduleReturnAfterClick() {
        guard let item = active, case .native(let bundleID, _) = item.kind else { return }
        pendingActivation?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active?.id == item.id, NSEvent.pressedMouseButtons == 0, !Self.hubIsBusy,
                  NSApp.isActive, NSApp.keyWindow === self.hubWindow else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
        }
        pendingActivation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private static var hubIsBusy: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil || ($0.isVisible && $0.isSheet) }
    }

    private func launch(bundleID: String, path: String) async -> NSRunningApplication? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { return running }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
    }

    // Waiting for a slow app's window can outlast its selection; raising it after the user moved on would unhide it.
    private func align(_ app: NSRunningApplication, retries: Int, for itemID: UUID) async {
        guard isTrusted else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var attempts = retries
        while active?.id == itemID {
            if let window = Self.mainWindow(of: element) {
                place(window)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                return
            }
            guard attempts > 0 else { return }
            attempts -= 1
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func mainWindow(of app: AXUIElement) -> AXUIElement? {
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success, let value {
                return (value as! AXUIElement)
            }
        }
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
           let list = windows as? [AXUIElement] {
            return list.first
        }
        return nil
    }

    private func place(_ window: AXUIElement) {
        guard contentFrame.width > 0, let primary = NSScreen.screens.first else { return }
        let inset = max(0, UserDefaults.standard.double(forKey: SettingsKey.nativeInset))
        let frame = contentFrame.insetBy(dx: inset, dy: inset)
        // AX uses a top-left origin on the primary screen; AppKit uses bottom-left.
        var origin = CGPoint(x: frame.minX, y: primary.frame.height - frame.maxY)
        var size = frame.size
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
    }
}
