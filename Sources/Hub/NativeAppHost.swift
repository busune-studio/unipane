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
                lastError = "\(item.name) açılamadı."
                return
            }
            guard active?.id == item.id else { return }
            app.unhide()
            app.activate()
            await align(app, retries: 30)
        }
    }

    func hide(_ item: HubItem) {
        guard case .native(let bundleID, _) = item.kind else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.hide() }
    }

    func release() {
        pendingActivation?.cancel()
        active = nil
    }

    func refreshLayout() { realign() }

    private func realign() {
        guard let item = active, case .native(let bundleID, _) = item.kind,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        Task { await align(app, retries: 0) }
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

    private func align(_ app: NSRunningApplication, retries: Int) async {
        guard isTrusted else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var attempts = retries
        while true {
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
