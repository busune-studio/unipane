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
    // The placed window of the active app, kept so moving Hub only has to set its position.
    private var placedWindow: (itemID: UUID, window: AXUIElement)?
    // Where the content area sits inside Hub's window, to follow a drag by polling the window frame.
    private var contentOffset: CGPoint = .zero
    private var follower: Timer?
    // Mouse and window position when a click in Hub starts, so a window drag can be followed from the pointer
    // (current) rather than from the window frame (which AppKit updates late during a drag).
    private var dragStart: (mouse: CGPoint, window: CGPoint)?
    private let mover = WindowMover()
    // The window each app was first placed with. Windows an app opens later (a Teams meeting) are left where they are.
    private var homeWindows: [UUID: AXUIElement] = [:]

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
            if event.type == .leftMouseDown, let window = self?.hubWindow, event.window === window {
                self?.dragStart = (NSEvent.mouseLocation, window.frame.origin)
            }
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            if event.window === self?.hubWindow { self?.scheduleReturnAfterClick() }
            return event
        }
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            // macOS moves other apps' windows itself after a display change, sometimes seconds later.
            for delay in [0.5, 1.5, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.realign() }
            }
        })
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
        let movedOnly = frame.size == contentFrame.size
        contentFrame = frame
        contentOffset = CGPoint(x: frame.minX - window.frame.minX, y: frame.minY - window.frame.minY)
        if movedOnly, movePlacedWindow() {
            followDrag()
        } else {
            realign()
        }
    }

    // Window move notifications arrive late and in bursts while Hub is dragged; polling the frame each display frame
    // until the mouse is released keeps the native window under the content area.
    private func followDrag() {
        guard follower == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        follower = timer
    }

    private func followTick() {
        guard let window = hubWindow else { return }
        let released = NSEvent.pressedMouseButtons == 0
        var windowOrigin = window.frame.origin
        if !released, let start = dragStart {
            let mouse = NSEvent.mouseLocation
            windowOrigin = CGPoint(x: start.window.x + mouse.x - start.mouse.x, y: start.window.y + mouse.y - start.mouse.y)
        }
        let origin = CGPoint(x: windowOrigin.x + contentOffset.x, y: windowOrigin.y + contentOffset.y)
        if origin != contentFrame.origin {
            contentFrame.origin = origin
            movePlacedWindow()
        }
        if released {
            follower?.invalidate()
            follower = nil
            dragStart = nil
        }
    }

    @discardableResult
    private func movePlacedWindow() -> Bool {
        guard let item = active, let placed = placedWindow, placed.itemID == item.id, let origin = axOrigin() else { return false }
        mover.move(placed.window, to: origin)
        return true
    }

    // Native windows can't fade, so they slide a little into place instead: the window is put at the start of the
    // slide before it is unhidden (otherwise it shows at its old place first), then eased in over a quarter second.
    private func prepareSlide(_ app: NSRunningApplication, fromBelow: Bool) -> (window: AXUIElement, target: CGPoint, distance: CGFloat)? {
        guard isTrusted, let target = axOrigin(), let itemID = active?.id,
              let window = hostedWindow(of: app, for: itemID) else { return nil }
        let distance: CGFloat = fromBelow ? 22 : -22
        var start = CGPoint(x: target.x, y: target.y + distance)
        if let value = AXValueCreate(.cgPoint, &start) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        // Some apps (Chrome) apply moves later and out of step, and the slide stutters; those just appear in place.
        var current: CFTypeRef?
        var applied = CGPoint(x: -1, y: -1)
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &current) == .success, let current {
            AXValueGetValue(current as! AXValue, .cgPoint, &applied)
        }
        guard abs(applied.y - start.y) < 1, abs(applied.x - start.x) < 1 else { return nil }
        return (window, target, distance)
    }

    private func runSlide(_ slide: (window: AXUIElement, target: CGPoint, distance: CGFloat), app: NSRunningApplication, for itemID: UUID) async {
        app.activate()
        let steps = 14
        for step in 1...steps {
            guard active?.id == itemID else { return }
            try? await Task.sleep(for: .milliseconds(17))
            let eased = 1 - pow(1 - Double(step) / Double(steps), 3)
            mover.move(slide.window, to: CGPoint(x: slide.target.x, y: slide.target.y + slide.distance * (1 - eased)))
        }
    }

    private func axOrigin() -> CGPoint? {
        guard contentFrame.width > 0, let primary = NSScreen.screens.first else { return nil }
        let inset = max(0, UserDefaults.standard.double(forKey: SettingsKey.nativeInset))
        let frame = contentFrame.insetBy(dx: inset, dy: inset)
        // AX uses a top-left origin on the primary screen; AppKit uses bottom-left.
        return CGPoint(x: frame.minX, y: primary.frame.height - frame.maxY)
    }

    func show(_ item: HubItem, slideFromBelow: Bool? = nil) {
        guard case .native(let bundleID, let path) = item.kind else { return }
        pendingActivation?.cancel()
        active = item
        placedWindow = nil
        lastError = nil
        Task {
            guard let app = await launch(bundleID: bundleID, path: path) else {
                lastError = "Couldn't open \(item.name)."
                return
            }
            guard active?.id == item.id else { return }
            let slide = slideFromBelow.flatMap { prepareSlide(app, fromBelow: $0) }
            setHidden(app, false)
            if let slide { await runSlide(slide, app: app, for: item.id) }
            app.activate()
            await align(app, retries: 30, for: item.id)
        }
    }

    // An app with another window open (a Teams meeting) isn't hidden, so that window stays on screen;
    // the hosted window is left behind whatever takes its place.
    func hide(_ item: HubItem) {
        guard case .native(let bundleID, _) = item.kind else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !hasOtherWindows($0, for: item.id) }
        apps.forEach { setHidden($0, true) }
        // Some apps (Teams) bring a window back right after being hidden; check once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.active?.id != item.id else { return }
            apps.filter { !$0.isHidden && !$0.isTerminated }.forEach { self.setHidden($0, true) }
        }
    }

    private func hasOtherWindows(_ app: NSRunningApplication, for itemID: UUID) -> Bool {
        guard isTrusted, let home = homeWindows[itemID] else { return false }
        return Self.windows(of: Self.element(for: app)).contains { window in
            !CFEqual(window, home) && Self.isOpenStandardWindow(window)
        }
    }

    private static func isOpenStandardWindow(_ window: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        var minimized: CFTypeRef?
        var sizeValue: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
        AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
        AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue)
        var size = CGSize.zero
        if let sizeValue { AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) }
        return subrole as? String == kAXStandardWindowSubrole as String
            && (minimized as? Bool) != true && size.width > 200 && size.height > 150
    }

    // A hung app would otherwise hold Hub's main thread for the default six-second AX timeout.
    private static func element(for app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        return element
    }

    private static func windows(of app: AXUIElement) -> [AXUIElement] {
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success else { return [] }
        return windows as? [AXUIElement] ?? []
    }

    private func hostedWindow(of app: NSRunningApplication, for itemID: UUID) -> AXUIElement? {
        let element = Self.element(for: app)
        // A hidden app may list no windows at all; that doesn't mean the home window is gone.
        let windows = Self.windows(of: element)
        if let home = homeWindows[itemID], windows.isEmpty || windows.contains(where: { CFEqual($0, home) }) { return home }
        guard let window = Self.mainWindow(of: element) else { return nil }
        homeWindows[itemID] = window
        return window
    }

    // Puts the window back if something else moved or resized it (a display change, the app itself).
    func checkPlacement() {
        guard isTrusted, follower == nil, NSEvent.pressedMouseButtons == 0, let item = active,
              let placed = placedWindow, placed.itemID == item.id, let target = axOrigin() else { return }
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(placed.window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(placed.window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        let inset = max(0, UserDefaults.standard.double(forKey: SettingsKey.nativeInset))
        let expected = contentFrame.insetBy(dx: inset, dy: inset).size
        if abs(position.x - target.x) > 2 || abs(position.y - target.y) > 2
            || abs(size.width - expected.width) > 2 || abs(size.height - expected.height) > 2 {
            place(placed.window, resize: true)
        }
    }

    // NSRunningApplication.hide()/unhide() are ignored by some apps (Safari); the AX hidden attribute works for all of them.
    private func setHidden(_ app: NSRunningApplication, _ hidden: Bool) {
        if isTrusted {
            let element = Self.element(for: app)
            let value: CFBoolean = hidden ? kCFBooleanTrue : kCFBooleanFalse
            if AXUIElementSetAttributeValue(element, kAXHiddenAttribute as CFString, value) == .success { return }
        }
        if hidden { app.hide() } else { app.unhide() }
    }

    func release() {
        pendingActivation?.cancel()
        active = nil
        placedWindow = nil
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
        var attempts = retries
        while active?.id == itemID {
            if let window = hostedWindow(of: app, for: itemID) {
                placedWindow = (itemID, window)
                place(window, resize: true)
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

    private func place(_ window: AXUIElement, resize: Bool) {
        guard contentFrame.width > 0, let primary = NSScreen.screens.first else { return }
        let inset = max(0, UserDefaults.standard.double(forKey: SettingsKey.nativeInset))
        let frame = contentFrame.insetBy(dx: inset, dy: inset)
        // AX uses a top-left origin on the primary screen; AppKit uses bottom-left.
        var origin = CGPoint(x: frame.minX, y: primary.frame.height - frame.maxY)
        var size = frame.size
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        if resize, let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
    }
}

// Setting another app's window position is a round trip to that app; doing it off the main thread and dropping
// positions that were overtaken keeps Hub's drag smooth and the window only one round trip behind.
final class WindowMover: @unchecked Sendable {
    private let queue = DispatchQueue(label: "studio.busune.hub.window-mover", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: (window: AXUIElement, origin: CGPoint)?
    private var running = false

    func move(_ window: AXUIElement, to origin: CGPoint) {
        lock.lock()
        pending = (window, origin)
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let next = pending else {
                running = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            var origin = next.origin
            if let value = AXValueCreate(.cgPoint, &origin) {
                AXUIElementSetAttributeValue(next.window, kAXPositionAttribute as CFString, value)
            }
        }
    }
}
