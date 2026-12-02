import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.musicBar) private var musicBar = true

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            VStack(spacing: 0) {
                TopBar()
                HStack(spacing: 8) {
                    ZStack {
                        WebStage(sessions: model.liveSessions, selected: model.currentSession,
                                 position: model.apps.firstIndex { $0.id == model.selectedID })
                        if model.tvOpened {
                            TVView(tv: model.tv)
                                .background(ThemedCard())
                                .opacity(model.tvShowing ? 1 : 0)
                                .allowsHitTesting(model.tvShowing)
                        }
                        if let item = model.selectedItem, item.isNative, !model.tvShowing {
                            NativePlaceholder(item: item, host: model.native)
                        } else if model.apps.isEmpty {
                            EmptyState()
                        }
                    }
                    .background(ContentAnchor { model.native.updateContentFrame($0, in: $1) })
                    .background(ThemedCard())
                    .clipShape(.rect(cornerRadius: 10))
                    if model.showingPlanner {
                        // The panel itself is a separate window placed over this slot (see PlannerHost).
                        Color.clear
                            .frame(width: 300)
                            .background(ContentAnchor { model.plannerHost.update($0, in: $1) })
                    }
                    if model.showingPhone { PhoneSlot() }
                }
                HStack(spacing: 8) {
                    FocusControl(focus: model.focus)
                    KeepAwakeButton(awake: model.keepAwake)
                    DownloadChip(center: DownloadCenter.shared)
                    if musicBar { MusicBar(music: model.music) }
                }
                .animation(.spring(duration: 0.35), value: DownloadCenter.shared.items.count)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding([.bottom, .trailing], 8)
        }
        .background(
            ThemedChrome()
                .mask(HoleMask(hole: model.phoneHole).fill(style: FillStyle(eoFill: true)))
                .ignoresSafeArea()
        )
        .ignoresSafeArea()
        .sheet(isPresented: $model.showingAddSheet) { AddAppSheet() }
        .onAppear { if musicBar { model.music.start() } }
        .onChange(of: musicBar) { _, on in if on { model.music.start() } else { model.music.stop() } }
    }
}

// Slot on the right for iPhone Mirroring. Until the phone's window is in place it shows a waiting state;
// afterwards the area is transparent (see HoleMask) and a click that still lands on Hub brings the phone forward.
struct PhoneSlot: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        ZStack {
            if model.phoneHole == .zero {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Connecting to iPhone…").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text("Keep the iPhone locked and nearby.").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ThemedCard().clipShape(.rect(cornerRadius: 10)))
            } else {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { model.phone.activate() }
            }
        }
        .frame(width: model.phoneSize.width)
        .background(ContentAnchor { model.updatePhoneSlot($0, in: $1) })
    }
}

// Always-present strip above the content: a drag handle for the window even when a native app covers the content area.
struct TopBar: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.clockPlace) private var clockPlace = ClockPlace.top.rawValue

    var body: some View {
        HStack(spacing: 4) {
            if model.tvShowing {
                Image(systemName: "tv").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
                Text("TV").font(.system(size: 12, weight: .medium))
                Spacer()
            } else if let session = model.currentSession {
                NavBar(session: session)
            } else if let item = model.selectedItem {
                AppIcon(app: item, image: model.icons[item.id]).frame(width: 16, height: 16)
                Text(item.name).font(.system(size: 12, weight: .medium))
                Spacer()
            } else {
                Spacer()
            }
            if clockPlace == ClockPlace.top.rawValue { TopBarClock() }
        }
        .padding(.horizontal, 4)
        .frame(height: 38)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.clockPlace) private var clockPlace = ClockPlace.top.rawValue
    @ViewState private var dragging: UUID?
    @ViewState private var dragOffset: CGFloat = 0
    @ViewState private var dragFrom: Int?
    @ViewState private var dragTarget: Int?

    // Icon (30) + padding (2 × 5) + stack spacing (10).
    private static let slot: CGFloat = 50
    // A separator under an icon: its row spacing (6) and its own height (9).
    private static let dividerHeight: CGFloat = 15

    private func showsDivider(_ index: Int) -> Bool {
        model.apps[index].hasDividerBelow && index < model.apps.count - 1
    }

    private func height(_ index: Int) -> CGFloat {
        Self.slot + (showsDivider(index) ? Self.dividerHeight : 0)
    }

    // While dragging, the list itself doesn't change: the dragged icon follows the pointer and the icons between
    // its old and new place slide by the dragged row's height. The order changes once, on release, so nothing jumps
    // under the pointer. A separator belongs to the icon above it and moves with it.
    private func shift(for index: Int) -> CGFloat {
        guard let from = dragFrom, let to = dragTarget, dragging != nil, model.apps.indices.contains(from) else { return 0 }
        if from < to, index > from, index <= to { return -height(from) }
        if to < from, index >= to, index < from { return height(from) }
        return 0
    }

    private func target(from: Int, translation: CGFloat) -> Int {
        var top: CGFloat = 0
        var tops: [CGFloat] = []
        for index in model.apps.indices { tops.append(top); top += height(index) }
        let center = tops[from] + height(from) / 2 + translation
        return tops.lastIndex { $0 <= center } ?? 0
    }

    private func reorderGesture(for id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if dragging != id {
                    dragging = id
                    dragFrom = model.apps.firstIndex { $0.id == id }
                }
                guard let from = dragFrom, model.apps.indices.contains(from) else { return }
                dragOffset = value.translation.height
                dragTarget = target(from: from, translation: value.translation.height)
            }
            .onEnded { _ in
                let target = dragTarget
                withAnimation(.spring(duration: 0.3)) {
                    if let target { model.move(id, to: target) }
                    dragging = nil
                    dragOffset = 0
                    dragFrom = nil
                    dragTarget = nil
                }
            }
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(model.apps.enumerated()), id: \.element.id) { index, app in
                VStack(spacing: 6) {
                    AppButton(app: app, index: index)
                        .scaleEffect(dragging == app.id ? 1.12 : 1)
                        .shadow(color: .black.opacity(dragging == app.id ? 0.3 : 0), radius: 6, y: 3)
                        // Takes precedence over the sidebar's window drag; a plain click (no movement) still reaches the button.
                        .highPriorityGesture(reorderGesture(for: app.id))
                    if showsDivider(index) { SidebarDivider(below: app.id) }
                }
                .offset(y: dragging == app.id ? dragOffset : shift(for: index))
                .animation(dragging == app.id ? nil : .spring(duration: 0.25), value: dragTarget)
                .zIndex(dragging == app.id ? 1 : 0)
            }
            Spacer()
            if clockPlace == ClockPlace.sidebar.rawValue { SidebarClock() }
            Button { model.toggleTV() } label: {
                Image(systemName: model.tvShowing ? "tv.fill" : "tv")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.tint.opacity(model.tvShowing ? 0.22 : 0)))
                    .contentShape(.rect)
                    .overlay(alignment: .topTrailing) {
                        // A small dot while a channel keeps playing (in Picture in Picture or behind another app).
                        if model.tv.isPlaying && !model.tvShowing {
                            Circle().fill(.red).frame(width: 6, height: 6).offset(x: -4, y: 4)
                        }
                    }
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.tvShowing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help("TV (⌥T)")
            Button { model.togglePhone() } label: {
                Image(systemName: "iphone")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.tint.opacity(model.showingPhone ? 0.22 : 0)))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.showingPhone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help("iPhone Mirroring (⌥I)")
            Button { model.togglePlanner() } label: {
                Image(systemName: "checklist")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.tint.opacity(model.showingPlanner ? 0.22 : 0)))
                    .contentShape(.rect)
                    .overlay(alignment: .topTrailing) {
                        let count = model.planner.open.count
                        if count > 0 && !model.showingPlanner {
                            Text("\(count)")
                                .font(.system(size: 9, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 15, minHeight: 15)
                                .background(Capsule().fill(.tint))
                                .offset(x: 2, y: -2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.showingPlanner ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help("Today (⌥N)")
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings (⌘,)")
            Button { model.showingAddSheet = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Add app (⇧⌘N)")
        }
        .padding(.top, 44)
        .padding(.bottom, 14)
        .frame(width: 64)
        .gesture(WindowDragGesture())
    }
}

// Stacked digital clock for the narrow sidebar, with the next timed task from the Today panel underneath.
struct SidebarClock: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.clock12h) private var twelveHour = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let second = Calendar.current.component(.second, from: now)
            let next = model.planner.open.compactMap { task in task.due.map { (task, $0) } }
                .filter { $0.1 > now }.min { $0.1 < $1.1 }
            Button { model.togglePlanner() } label: {
                VStack(spacing: 5) {
                    VStack(spacing: 0) {
                        digits(ClockText.hour(now, twelveHour: twelveHour))
                        HStack(spacing: 5) {
                            ForEach(0..<2, id: \.self) { _ in
                                Circle().fill(.tint).frame(width: 3, height: 3)
                            }
                        }
                        .opacity(second % 2 == 0 ? 1 : 0.25)
                        .animation(.easeInOut(duration: 0.15), value: second)
                        .frame(height: 6)
                        digits(ClockText.minute(now))
                    }
                    .padding(.top, 7)
                    .padding(.bottom, 6)
                    .frame(width: 46)
                    .background {
                        RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.1))
                        RoundedRectangle(cornerRadius: 10).strokeBorder(.tint.opacity(0.25), lineWidth: 0.5)
                    }
                    .overlay(alignment: .bottom) {
                        GeometryReader { geo in
                            Capsule().fill(.tint.opacity(0.7))
                                .frame(width: max(2, (geo.size.width - 16) * Double(second) / 59), height: 2)
                                .offset(x: 8)
                            }
                        .frame(height: 2)
                        .padding(.bottom, 3)
                    }

                    Text(now.formatted(.dateTime.weekday(.abbreviated)).uppercased() + " " + now.formatted(.dateTime.day()))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)

                    if let (task, due) = next {
                        Label(ClockText.time(due, twelveHour: twelveHour), systemImage: "bell.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.tint)
                            .help(task.title)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(now.formatted(date: .complete, time: .omitted))
        }
        .padding(.bottom, 4)
    }

    private func digits(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 19, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .contentTransition(.numericText())
            .animation(.spring(duration: 0.5), value: text)
    }
}

struct AppButton: View {
    @EnvironmentObject private var model: HubModel
    let app: HubItem
    let index: Int

    private var isSelected: Bool { model.selectedID == app.id && !model.tvShowing }
    @ViewState private var hovering = false

    var body: some View {
        Button { model.select(app.id) } label: {
            AppIcon(app: app, image: model.icons[app.id])
                .frame(width: 30, height: 30)
                .modifier(IconStyling(active: isSelected || hovering))
                .opacity(model.sleeping.contains(app.id) ? 0.45 : 1)
                .overlay(alignment: .topTrailing) {
                    if let badge = model.badges[app.id], !model.badgesHidden { BadgeView(text: badge).offset(x: 7, y: -6) }
                }
                .padding(5)
                .background(
                    RoundedRectangle(cornerRadius: 9)
                        .fill(.tint.opacity(isSelected ? 0.22 : 0))
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(helpText)
        .contextMenu {
            if app.webURL != nil {
                Button("Reload icon") { model.reloadIcon(app.id) }
                Button("Clear website data…") { model.clearSiteData(app.id) }
            }
            Button("Move up") { model.move(app.id, by: -1) }.disabled(index == 0)
            Button("Move down") { model.move(app.id, by: 1) }.disabled(index == model.apps.count - 1)
            Toggle("Separator below", isOn: Binding(get: { app.hasDividerBelow }, set: { model.setDividerBelow(app.id, $0) }))
                .disabled(index == model.apps.count - 1 && !app.hasDividerBelow)
            if app.webURL != nil {
                Divider()
                Toggle("Keep always on", isOn: Binding(get: { app.isKeptAwake }, set: { model.setKeepAwake(app.id, $0) }))
                Toggle("Notifications", isOn: Binding(get: { app.notificationsOn }, set: { model.setNotifications(app.id, $0) }))
            }
            Divider()
            Button("Remove", role: .destructive) { model.remove(app.id) }
        }
    }

    private var helpText: String {
        var text = index < 9 ? "\(app.name)  ⌘\(index + 1)" : app.name
        if model.sleeping.contains(app.id) { text += " (asleep)" }
        return text
    }
}

struct SidebarDivider: View {
    @EnvironmentObject private var model: HubModel
    let below: UUID

    var body: some View {
        Capsule()
            .fill(.secondary.opacity(0.35))
            .frame(width: 26, height: 1)
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .contentShape(.rect)
            .contextMenu {
                Button("Remove separator") { model.setDividerBelow(below, false) }
            }
    }
}

struct BadgeView: View {
    let text: String

    var body: some View {
        Text(text.count > 3 ? "•" : text)
            .font(.system(size: 9, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(.red))
            .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
    }
}

struct AppIcon: View {
    let app: HubItem
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .clipShape(.rect(cornerRadius: 7))
        } else {
            RoundedRectangle(cornerRadius: 7)
                .fill(.quaternary)
                .overlay(Text(app.name.prefix(1).uppercased()).font(.system(size: 14, weight: .semibold)))
        }
    }
}

struct NavBar: View {
    @ObservedObject var session: WebSession

    var body: some View {
        HStack(spacing: 4) {
            navButton("chevron.left", "Back (⌘[)", enabled: session.canGoBack) { session.webView.goBack() }
            navButton("chevron.right", "Forward (⌘])", enabled: session.canGoForward) { session.webView.goForward() }
            navButton(session.isLoading ? "xmark" : "arrow.clockwise", "Reload (⌘R)", enabled: true) {
                if session.isLoading { session.webView.stopLoading() } else { session.webView.reload() }
            }
            Text(session.title.isEmpty ? session.name : session.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.leading, 6)
            Text(session.url?.host ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer()
            navButton("pip.enter", "Picture in Picture (⌃⌘P)", enabled: true) { session.togglePictureInPicture() }
            navButton("arrow.up.right.square", "Open in browser (⇧⌘O)", enabled: session.url != nil) { session.openExternally() }
        }
    }

    private func navButton(_ symbol: String, _ help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .disabled(!enabled)
        .help(help)
    }
}

// Web views stay attached to the window even when hidden so background playback keeps running.
struct WebStage: NSViewRepresentable {
    let sessions: [WebSession]
    let selected: WebSession?
    // Place of the selected app in the sidebar, so a switch slides in from the direction of travel.
    let position: Int?

    func makeNSView(context: Context) -> NSView {
        let container = StageView()
        container.wantsLayer = true
        return container
    }

    // Web Inspector docks itself into this view next to the page and shrinks the page. Once it is gone, the pages
    // are put back to full size; while it is there, WebKit owns the layout.
    final class StageView: NSView {
        override func layout() {
            super.layout()
            guard !subviews.contains(where: { !($0 is WKWebView) && !$0.isHidden }) else { return }
            for page in subviews where page is WKWebView && page.frame != bounds { page.frame = bounds }
        }

        override func willRemoveSubview(_ subview: NSView) {
            super.willRemoveSubview(subview)
            if !(subview is WKWebView) { needsLayout = true }
        }
    }

    // A short slide and fade, like turning to the next slide; Reduce Motion keeps only the fade.
    static func slideIn(_ view: NSView, fromBelow: Bool) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        var animations: [CAAnimation] = [fade]
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            // Layer coordinates point up even for flipped views: a negative offset starts the page lower on screen.
            slide.fromValue = fromBelow ? -22.0 : 22.0
            slide.toValue = 0.0
            animations.append(slide)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = 0.24
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
        layer.add(group, forKey: "hubSwitch")
    }

    final class Coordinator {
        weak var current: NSView?
        weak var shown: NSView?
        var lastPosition: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ container: NSView, context: Context) {
        let view = selected?.webView
        context.coordinator.current = view
        let previousPosition = context.coordinator.lastPosition
        context.coordinator.lastPosition = position
        // Every live session sits in the window so pages kept awake keep running (title badges, notifications).
        for session in sessions where session.webView.superview !== container && session !== selected {
            session.webView.frame = container.bounds
            session.webView.autoresizingMask = [.width, .height]
            session.webView.isHidden = true
            container.addSubview(session.webView, positioned: .below, relativeTo: nil)
        }
        if let view {
            if view.superview !== container {
                view.frame = container.bounds
                view.autoresizingMask = [.width, .height]
            }
            view.isHidden = false
            container.addSubview(view, positioned: .above, relativeTo: nil)
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
            if view !== context.coordinator.shown, UserDefaults.standard.bool(forKey: SettingsKey.switchAnimation) {
                let down = (position ?? 0) >= (previousPosition ?? -1)
                Self.slideIn(view, fromBelow: down)
            }
        }
        context.coordinator.shown = view
        // Hiding a page right away cancels a picture in picture request it just received, so outgoing pages stay visible behind the new one for a moment.
        // Only Hub's own pages: anything else in here (Web Inspector) is WebKit's to show and hide.
        let coordinator = context.coordinator
        for sub in sessions.map(\.webView) where sub.superview === container && sub !== view && !sub.isHidden {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak sub] in
                guard let sub, sub !== coordinator.current else { return }
                sub.isHidden = true
            }
        }
    }
}

struct ContentAnchor: NSViewRepresentable {
    let onChange: (CGRect, NSWindow) -> Void

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.onChange = onChange
        view.report()
    }

    final class AnchorView: NSView {
        var onChange: ((CGRect, NSWindow) -> Void)?
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            WindowFill.configure(window)
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        func report() {
            guard let window else { return }
            onChange?(window.convertToScreen(convert(bounds, to: nil)), window)
        }
    }
}

struct NativePlaceholder: View {
    let item: HubItem
    @ObservedObject var host: NativeAppHost
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 14) {
            AppIcon(app: item, image: model.icons[item.id]).frame(width: 64, height: 64)
            Text(item.name).font(.title3.weight(.semibold))
            if !host.isTrusted {
                Text("Grant Unipane Accessibility access to place the window here.")
                    .foregroundStyle(.secondary)
                Button("Grant access") { host.requestTrust() }
                    .buttonStyle(.borderedProminent)
            } else if let error = host.lastError {
                Text(error).foregroundStyle(.secondary)
            } else {
                Button("Bring to front") { model.select(item.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ThemedCard())
    }
}

struct EmptyState: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 12) {
            Text("No apps yet").font(.title3)
            Button("Add app") { model.showingAddSheet = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ThemedCard())
    }
}

struct AddAppSheet: View {
    enum Mode: String, CaseIterable { case services = "Web services", mac = "Mac apps", custom = "Custom address" }

    @EnvironmentObject private var model: HubModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var mode: Mode = .services

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(16)

            switch mode {
            case .services: WebServicePicker { add($0, iconURL: $1) }
            case .mac: MacAppPicker { add($0, iconURL: nil) }
            case .custom: WebAppForm { add($0, iconURL: nil) }
            }

            Divider()
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 600)
    }

    private func add(_ item: HubItem, iconURL: URL?) {
        model.add(item, iconURL: iconURL)
        dismiss()
    }
}

struct InstalledApp: Identifiable, Hashable {
    let name: String
    let bundleID: String
    let path: String
    var id: String { path }

    static func scan() -> [InstalledApp] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications"]
        var seen = Set<String>()
        var result: [InstalledApp] = []
        for dir in dirs {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".app") {
                let path = "\(dir)/\(name)"
                guard let app = make(path: path), app.bundleID != Bundle.main.bundleIdentifier, seen.insert(app.bundleID).inserted else { continue }
                result.append(app)
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func make(path: String) -> InstalledApp? {
        guard let bundle = Bundle(path: path), let bundleID = bundle.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        return InstalledApp(name: name, bundleID: bundleID, path: path)
    }
}

struct MacAppPicker: View {
    let onPick: (HubItem) -> Void
    @EnvironmentObject private var model: HubModel
    @ViewState private var apps: [InstalledApp] = []
    @ViewState private var query = ""

    private var added: Set<String> {
        Set(model.apps.compactMap { if case .native(let id, _) = $0.kind { id } else { nil } })
    }

    private var filtered: [InstalledApp] {
        query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Search", text: $query).textFieldStyle(.roundedBorder)
                Button("Other…", action: chooseFile)
            }
            .padding(.horizontal, 16)

            List(filtered) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                        .resizable().frame(width: 24, height: 24)
                    Text(app.name)
                    Spacer()
                    if added.contains(app.bundleID) {
                        Text("Added").foregroundStyle(.tertiary)
                    } else {
                        Button("Add") { pick(app) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .task { apps = await Task.detached { InstalledApp.scan() }.value }
    }

    private func pick(_ app: InstalledApp) {
        onPick(HubItem(name: app.name, kind: .native(bundleID: app.bundleID, path: app.path)))
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let app = InstalledApp.make(path: url.path) else { return }
        pick(app)
    }
}

struct WebAppForm: View {
    let onAdd: (HubItem) -> Void
    @ViewState private var name = ""
    @ViewState private var address = ""

    private var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), url.host?.contains(".") == true else { return nil }
        return url
    }

    private var fallbackName: String {
        url?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
    }

    var body: some View {
        Form {
            TextField("Address", text: $address, prompt: Text("youtube.com"))
            TextField("Name", text: $name, prompt: Text(fallbackName.isEmpty ? "YouTube" : fallbackName))
            HStack {
                Spacer()
                Button("Add") {
                    guard let url else { return }
                    onAdd(HubItem(name: name.isEmpty ? fallbackName : name, kind: .web(url: url)))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(url == nil)
            }
        }
        .formStyle(.grouped)
        Spacer()
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
