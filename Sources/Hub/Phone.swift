import AppKit
import ApplicationServices
import SwiftUI

// iPhone Mirroring in a slot on the right of Hub's window, outside the app list.
// Its window is placed over the slot through the Accessibility API, like native apps in the middle.
// Hub's window has a transparent hole where the phone sits, so the phone stays visible (and, through the
// transparent pixels, clickable) even while Hub's window is in front of it.
@MainActor
final class PhoneHost {
    static let bundleID = "com.apple.ScreenContinuity"
    // Transparent margins of the mirroring window around the phone (top holds its hover toolbar), measured at the default size.
    static let margin = NSEdgeInsets(top: 38, left: 8, bottom: 8, right: 8)

    var onSize: ((CGSize) -> Void)?
    var onPlaced: ((CGRect?) -> Void)?
    // Called once the phone's window is in place, so the app in the middle can be put back above Hub's window.
    var onReady: (() -> Void)?

    // The phone itself (without the window's transparent margins), in AppKit screen coordinates.
    private var phoneFrame: CGRect?
    private var monitors: [Any] = []

    init() {
        // iPhone Mirroring only takes touches and scrolls while it is the active app. A scroll or click over the
        // phone while something else is active brings it forward; the first gesture may be lost, the rest arrive.
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerActivity() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown], handler: handler) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown], handler: { event in
            handler(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    private func pointerActivity() {
        guard wanted, let phoneFrame, phoneFrame.contains(NSEvent.mouseLocation), let app, !app.isActive else { return }
        app.activate()
    }

    private var slot: CGRect = .zero
    private var wanted = false
    private var placing: Task<Void, Never>?

    private var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
    }

    func update(_ frame: CGRect) {
        slot = frame
        if wanted { _ = place() }
    }

    func open() {
        wanted = true
        placing?.cancel()
        placing = Task {
            if app == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
            guard let app else { return }
            setHidden(app, false)
            app.activate()
            // The window appears only after the phone connects; keep trying for a while.
            for _ in 0..<50 where wanted && !Task.isCancelled {
                if place() {
                    try? await Task.sleep(for: .milliseconds(150))
                    onReady?()
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func close() {
        wanted = false
        placing?.cancel()
        phoneFrame = nil
        onPlaced?(nil)
        if let app { setHidden(app, true) }
    }

    func activate() { app?.activate() }

    private func setHidden(_ app: NSRunningApplication, _ hidden: Bool) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(element, kAXHiddenAttribute as CFString, hidden as CFBoolean)
    }

    // The window keeps its own size (iPhone Mirroring only offers fixed sizes); the slot adapts to it.
    private func place() -> Bool {
        guard AXIsProcessTrusted(), let app, slot.width > 0, let primary = NSScreen.screens.first,
              let window = Self.window(of: AXUIElementCreateApplication(app.processIdentifier)) else { return false }
        var sizeValue: CFTypeRef?
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let sizeValue, AXValueGetValue(sizeValue as! AXValue, .cgSize, &size), size.width > 0 else { return false }
        onSize?(size)
        let frame = CGRect(x: slot.midX - size.width / 2, y: slot.maxY - max(0, (slot.height - size.height) / 2) - size.height,
                           width: size.width, height: size.height)
        // AX uses a top-left origin on the primary screen; AppKit uses bottom-left.
        var origin = CGPoint(x: frame.minX, y: primary.frame.height - frame.maxY)
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        phoneFrame = CGRect(x: frame.minX + Self.margin.left, y: frame.minY + Self.margin.bottom,
                            width: frame.width - Self.margin.left - Self.margin.right,
                            height: frame.height - Self.margin.top - Self.margin.bottom)
        onPlaced?(frame)
        return true
    }

    private static func window(of app: AXUIElement) -> AXUIElement? {
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
           let list = windows as? [AXUIElement], let first = list.first {
            return first
        }
        return nil
    }
}

// Full rectangle minus a rounded hole, filled even-odd: used as a mask to cut the phone's window out of Hub's background.
struct HoleMask: Shape {
    var hole: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        // Matches the phone's own corner radius as drawn by iPhone Mirroring (measured at the default size).
        if hole.width > 0 { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 50, height: 50), style: .continuous) }
        return path
    }
}
