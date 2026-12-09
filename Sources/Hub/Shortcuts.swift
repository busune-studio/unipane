import AppKit
import Carbon.HIToolbox
import SwiftUI

// System-wide hot keys through Carbon's RegisterEventHotKey: they fire even while an embedded Mac app is frontmost,
// and unlike a global event monitor they consume the key press and need no extra permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeyCenter.shared.actions[id]?() } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    @discardableResult
    func register(_ keyCode: Int, _ modifiers: Int, action: @escaping () -> Void) -> UInt32? {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x4855_4221, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        actions[id] = action
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
    }
}

// ⌥Tab switcher in the style of ⌘Tab: hold ⌥, Tab moves forward, ⇧Tab back, releasing ⌥ switches.
@MainActor
final class AppSwitcher: ObservableObject {
    @Published private(set) var order: [HubItem] = []
    @Published var index = 0

    private weak var model: HubModel?
    private var hotKeys: [UInt32] = []
    private var escapeKey: UInt32?
    private var panel: NSPanel?
    private var modifierTimer: Timer?
    private var active = false

    private static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    init(model: HubModel) { self.model = model }

    func applySettings() {
        hotKeys.forEach { HotKeyCenter.shared.unregister($0) }
        hotKeys = []
        guard UserDefaults.standard.bool(forKey: SettingsKey.globalShortcuts) else { return }
        let center = HotKeyCenter.shared
        if let id = center.register(kVK_Tab, optionKey, action: { [weak self] in self?.step(1) }) { hotKeys.append(id) }
        if let id = center.register(kVK_Tab, optionKey | shiftKey, action: { [weak self] in self?.step(-1) }) { hotKeys.append(id) }
        if let id = center.register(kVK_ANSI_T, optionKey, action: { [weak self] in self?.model?.toggleTV() }) { hotKeys.append(id) }
        if let id = center.register(kVK_ANSI_I, optionKey, action: { [weak self] in self?.model?.togglePhone() }) { hotKeys.append(id) }
        if let id = center.register(kVK_ANSI_N, optionKey, action: { [weak self] in self?.model?.togglePlanner() }) { hotKeys.append(id) }
        if UserDefaults.standard.bool(forKey: SettingsKey.voice),
           let id = center.register(kVK_ANSI_V, optionKey, action: { [weak self] in self?.model?.voice.toggle() }) { hotKeys.append(id) }
        for (index, key) in Self.digitKeys.enumerated() {
            if let id = center.register(key, optionKey | cmdKey, action: { [weak self] in self?.jump(to: index) }) { hotKeys.append(id) }
        }
    }

    private func jump(to position: Int) {
        guard let model, model.apps.indices.contains(position) else { return }
        model.bringForward(model.apps[position].id)
    }

    private func step(_ delta: Int) {
        guard let model else { return }
        if !active {
            order = model.recentOrder
            guard order.count > 1 else { return }
            active = true
            index = 0
            startWatchingModifier()
            escapeKey = HotKeyCenter.shared.register(kVK_Escape, optionKey) { [weak self] in self?.cancel() }
            // Like ⌘Tab, a quick tap switches without flashing the panel.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, self.active else { return }
                self.showPanel()
            }
        }
        index = (index + delta + order.count) % order.count
    }

    func choose(_ position: Int) {
        index = position
        finish(commit: true)
    }

    private func cancel() { finish(commit: false) }

    private func startWatchingModifier() {
        modifierTimer?.invalidate()
        modifierTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Reads the live hardware state, so it works while another app is frontmost.
                if !NSEvent.modifierFlags.contains(.option) { self?.finish(commit: true) }
            }
        }
    }

    private func finish(commit: Bool) {
        guard active else { return }
        active = false
        modifierTimer?.invalidate()
        modifierTimer = nil
        if let escapeKey { HotKeyCenter.shared.unregister(escapeKey) }
        escapeKey = nil
        panel?.orderOut(nil)
        if commit, order.indices.contains(index) { model?.bringForward(order[index].id) }
    }

    private func showPanel() {
        guard let model else { return }
        let panel = self.panel ?? makePanel(model: model)
        self.panel = panel
        let size = panel.contentView?.fittingSize ?? NSSize(width: 400, height: 140)
        let screen = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.screen ?? NSScreen.main
        let frame = screen?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel(model: HubModel) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: SwitcherView(switcher: self).environmentObject(model).modifier(AccentTint()))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }
}

private struct SwitcherView: View {
    @ObservedObject var switcher: AppSwitcher
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Array(switcher.order.enumerated()), id: \.element.id) { position, item in
                    let selected = position == switcher.index
                    tile(item)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(selected ? 0.16 : 0)))
                        .scaleEffect(selected ? 1.06 : 1)
                        .contentShape(.rect)
                        .onTapGesture { switcher.choose(position) }
                }
            }
            Text(switcher.order.indices.contains(switcher.index) ? switcher.order[switcher.index].name : "")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .animation(.spring(duration: 0.2), value: switcher.index)
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.08)))
        .fixedSize()
    }

    private func tile(_ item: HubItem) -> some View {
        Group {
            if let icon = model.icons[item.id] {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                    .overlay(Text(item.name.prefix(1)).font(.system(size: 26, weight: .semibold)))
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            if let badge = model.badges[item.id], !model.badgesHidden { BadgeView(text: badge).offset(x: 6, y: -6) }
        }
    }
}
