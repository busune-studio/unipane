import AppKit

// Native macOS full screen moves Hub to its own Space, where other apps' windows can't follow.
// Hub instead fills the screen on the current Space.
@MainActor
enum WindowFill {
    private static var savedFrames: [ObjectIdentifier: NSRect] = [:]

    static func configure(_ window: NSWindow) {
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.collectionBehavior.insert(.fullScreenNone)
        // Lets the iPhone Mirroring window show through the hole cut in the background (see HoleMask).
        window.isOpaque = false
        window.backgroundColor = .clear
    }

    static func toggle(_ window: NSWindow?) {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let key = ObjectIdentifier(window)
        if let saved = savedFrames[key], window.frame == screen.visibleFrame {
            window.setFrame(saved, display: true, animate: true)
            savedFrames[key] = nil
        } else {
            savedFrames[key] = window.frame
            window.setFrame(screen.visibleFrame, display: true, animate: true)
        }
    }
}
