import AppKit
import Combine

struct HubItem: Identifiable, Codable, Hashable {
    enum Kind: Codable, Hashable {
        case web(url: URL)
        case native(bundleID: String, path: String)
    }

    var id: UUID
    var name: String
    var kind: Kind
    var keepAwake: Bool?
    var notify: Bool?
    var dividerBelow: Bool?

    init(id: UUID = UUID(), name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    var webURL: URL? {
        if case .web(let url) = kind { return url }
        return nil
    }

    var isNative: Bool {
        if case .native = kind { return true }
        return false
    }

    var isKeptAwake: Bool { keepAwake ?? false }
    var notificationsOn: Bool { notify ?? true }
    var hasDividerBelow: Bool { dividerBelow ?? false }
}

private struct LegacyWebItem: Decodable {
    var id: UUID
    var name: String
    var url: URL
}

@MainActor
final class HubModel: ObservableObject {
    @Published private(set) var apps: [HubItem]
    @Published private(set) var selectedID: UUID?
    @Published private(set) var icons: [UUID: NSImage] = [:]
    @Published var showingAddSheet = false
    @Published private(set) var badges: [UUID: String] = [:]
    @Published private(set) var sleeping: Set<UUID> = []
    @Published var showingPlanner = false

    let native = NativeAppHost()
    let music = MusicController()
    let notifier = Notifier()
    let planner = Planner(directory: HubModel.supportDir)
    private var plannerCount: AnyCancellable?
    let plannerHost = PlannerHost()
    let focus = FocusTimer()
    let keepAwake = KeepAwake()
    let phone = PhoneHost()
    let tv = TVController()
    let pet = PetController()
    let voice = VoiceAssistant()
    // TV is a surface of its own, not an app in the list: it takes the middle while showing.
    @Published private(set) var tvShowing = false
    // The TV view stays mounted once opened, so its player layer exists for Picture in Picture after switching away.
    @Published private(set) var tvOpened = false
    private var tvPlaying: AnyCancellable?
    @Published var showingPhone = false
    @Published private(set) var phoneSize = CGSize(width: 330, height: 700)
    // Where the phone's window sits, in the main window's top-left coordinates; cut out of Hub's background.
    @Published private(set) var phoneHole: CGRect = .zero
    private weak var phoneWindow: NSWindow?
    private var focusPhase: AnyCancellable?
    private var dayObserver: NSObjectProtocol?
    lazy var switcher = AppSwitcher(model: self)
    private var recent: [UUID] = []
    @Published private(set) var sessions: [UUID: WebSession] = [:]
    private var lastUsed: [UUID: Date] = [:]
    private var maintenanceTimer: Timer?
    private var maintenanceTicks = 0

    // A copy built with another bundle identifier (a demo profile for screenshots) keeps its own data; its settings
    // and website data are already separate because they follow the identifier.
    private static var folderName: String {
        let id = Bundle.main.bundleIdentifier ?? "studio.busune.hub"
        return id == "studio.busune.hub" ? "Hub" : id
    }

    static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("icons"), withIntermediateDirectories: true)
        return dir
    }()
    private static var appsFile: URL { supportDir.appendingPathComponent("apps.json") }
    private static func iconFile(_ id: UUID) -> URL { supportDir.appendingPathComponent("icons/\(id.uuidString).png") }

    static let defaultApps: [HubItem] = [
        HubItem(name: "YouTube", kind: .web(url: URL(string: "https://www.youtube.com")!)),
        HubItem(name: "Netflix", kind: .web(url: URL(string: "https://www.netflix.com")!)),
    ]

    init() {
        apps = Self.loadApps()
        for app in apps {
            switch app.kind {
            case .web:
                if let image = NSImage(contentsOf: Self.iconFile(app.id)) { icons[app.id] = image }
            case .native(_, let path):
                icons[app.id] = NSWorkspace.shared.icon(forFile: path)
            }
        }
        selectedID = apps.first?.id
        recent = apps.first.map { [$0.id] } ?? []
        notifier.model = self
        LinkRouter.shared.model = self
        plannerHost.onFocus = { [weak self] in self?.planner.focusRequest += 1 }
        focusPhase = focus.$phase.removeDuplicates().dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
        focus.onPhaseChange = { [weak self] from, to in
            guard let self else { return }
            self.notifier.focusPhaseChanged(from: from, to: to, timer: self.focus)
        }
        tvPlaying = tv.$isPlaying.removeDuplicates().dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
        phone.onSize = { [weak self] size in if self?.phoneSize != size { self?.phoneSize = size } }
        phone.onPlaced = { [weak self] frame in self?.setPhoneHole(frame) }
        // Opening the phone activates it, which can leave Hub's window above the native app in the middle.
        phone.onReady = { [weak self] in
            if let item = self?.selectedItem, item.isNative { self?.native.show(item) }
        }
        if UserDefaults.standard.bool(forKey: SettingsKey.keepAwakeAtLaunch) { keepAwake.turnOn(minutes: nil) }
        DownloadCenter.shared.onFinished = { [weak self] file in
            guard let self else { return }
            self.planner.addToShelf([file])
            self.notifier.downloadFinished(file)
        }
        planner.onTasksChanged = { [weak self] in self?.notifier.syncTaskReminders($0) }
        notifier.syncTaskReminders(planner.tasks)
        dayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDailyPlan() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.checkDailyPlan() }
        // Only the open-task count shows outside the panel; forwarding every keystroke of the note would redraw the whole window.
        plannerCount = planner.$tasks.map { $0.filter { !$0.isDone }.count }.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
        switcher.applySettings()
        if let first = apps.first, first.webURL != nil { _ = session(for: first) }
        music.webPlayers = { [weak self] in
            guard let self else { return [] }
            return self.apps.compactMap { item in
                guard Self.isMusicService(item.webURL) else { return nil }
                return self.sessions[item.id].map { (item.id, item.name, $0) }
            }
        }
        if let first = apps.first, first.isNative { native.show(first) }
        for item in apps where item.webURL != nil && item.isKeptAwake { _ = session(for: item) }
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.maintain() }
        }
        maintain()
        pet.attach(self)
        voice.attach(self)
    }

    // The music bar is for music only; video sites like YouTube are handled by PiP instead.
    static func isMusicService(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return ["open.spotify.com", "music.apple.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    var liveSessions: [WebSession] { apps.compactMap { sessions[$0.id] } }

    private func maintain() {
        refreshNativeBadges()
        native.checkPlacement()
        maintenanceTicks += 1
        if maintenanceTicks % 12 == 0 { sleepIdleSessions() }
    }

    private func refreshNativeBadges() {
        let dock = native.dockBadges()
        for item in apps {
            guard case .native(_, let path) = item.kind else { continue }
            setBadge(dock[URL(fileURLWithPath: path).standardizedFileURL.path], for: item.id)
        }
    }

    private func setBadge(_ badge: String?, for id: UUID) {
        let value = badge?.isEmpty == false ? badge : nil
        if badges[id] != value { badges[id] = value }
    }

    // Unloads web services that haven't been opened for a while; a playing page (music, picture in picture) stays.
    private func sleepIdleSessions() {
        let minutes = UserDefaults.standard.integer(forKey: SettingsKey.sleepAfter)
        guard minutes > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(minutes) * 60)
        for item in apps where item.webURL != nil && !item.isKeptAwake && item.id != selectedID {
            guard let session = sessions[item.id], (lastUsed[item.id] ?? .distantPast) < cutoff else { continue }
            let id = item.id
            Task {
                if await session.isPlayingMedia() {
                    lastUsed[id] = Date()
                    return
                }
                guard selectedID != id, sessions[id] === session else { return }
                session.tearDown()
                sessions[id] = nil
                badges[id] = nil
                sleeping.insert(id)
            }
        }
    }

    func setKeepAwake(_ id: UUID, _ keep: Bool) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].keepAwake = keep ? true : nil
        if keep, apps[index].webURL != nil { _ = session(for: apps[index]) }
        save()
    }

    private static func loadApps() -> [HubItem] {
        guard let data = try? Data(contentsOf: appsFile) else { return defaultApps }
        if let items = try? JSONDecoder().decode([HubItem].self, from: data) { return items }
        if let legacy = try? JSONDecoder().decode([LegacyWebItem].self, from: data) {
            return legacy.map { HubItem(id: $0.id, name: $0.name, kind: .web(url: $0.url)) }
        }
        return defaultApps
    }

    var selectedItem: HubItem? { apps.first { $0.id == selectedID } }

    var currentSession: WebSession? {
        guard let item = selectedItem, item.webURL != nil else { return nil }
        return session(for: item)
    }

    func session(for item: HubItem) -> WebSession {
        if let existing = sessions[item.id] { return existing }
        let id = item.id
        let session = WebSession(name: item.name, homeURL: item.webURL!,
                                 // A stored icon wins: some pages (Gmail) draw their unread count into the favicon.
                                 onIcon: { [weak self] image, forced in
                                     if forced || self?.icons[id] == nil { self?.setIcon(image, for: id) }
                                 },
                                 onBadge: { [weak self] badge in self?.setBadge(badge, for: id) })
        session.onNotification = { [weak self] note in
            guard let self, let item = self.apps.first(where: { $0.id == id }) else { return }
            self.notifier.post(note, from: item, iconFile: Self.iconFile(id))
        }
        sessions[id] = session
        lastUsed[id] = Date()
        sleeping.remove(id)
        return session
    }

    func select(_ id: UUID) {
        guard let item = apps.first(where: { $0.id == id }) else { return }
        let previous = selectedItem
        if let previous, previous.id != id, UserDefaults.standard.bool(forKey: SettingsKey.autoPiP) {
            sessions[previous.id]?.enterPictureInPictureIfPlaying()
        }
        if tvShowing {
            tvShowing = false
            if UserDefaults.standard.bool(forKey: SettingsKey.autoPiP) { tv.enterPictureInPictureIfPlaying() }
        }
        if let previous { lastUsed[previous.id] = Date() }
        lastUsed[id] = Date()
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        // Created here rather than while the view reads currentSession, so publishing it doesn't happen during a view update.
        if item.webURL != nil { _ = session(for: item) }
        selectedID = id
        if let session = sessions[id] {
            // Leaving picture in picture while the page is still hidden can leave it stuck; wait until it is on screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard self?.selectedID == id else { return }
                session.exitPictureInPictureIfActive()
                session.reloadIfUnresponsive()
            }
        }
        if let previous, previous.isNative, previous.id != id { native.hide(previous) }
        if item.isNative {
            // Native windows can't fade; they slide in the direction of travel like web pages do.
            let from = previous.flatMap { prev in apps.firstIndex { $0.id == prev.id } }
            let to = apps.firstIndex { $0.id == id }
            let slide = previous?.id != id && UserDefaults.standard.bool(forKey: SettingsKey.switchAnimation)
            native.show(item, slideFromBelow: slide ? (to ?? 0) >= (from ?? -1) : nil)
        } else {
            native.release()
            NSApp.activate()
        }
    }

    // Most recently used first, then the rest in sidebar order; the ⌥Tab switcher walks this list.
    var recentOrder: [HubItem] {
        let used = recent.compactMap { id in apps.first { $0.id == id } }
        return used + apps.filter { !recent.contains($0.id) }
    }

    // Switches from anywhere, including while Hub is behind another app or minimized.
    func bringForward(_ id: UUID) {
        for window in NSApp.windows where window.isMiniaturized && window.canBecomeMain { window.deminiaturize(nil) }
        NSApp.activate()
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        select(id)
    }

    // From outside Hub the shortcut always opens the panel; only a second press while Hub is in front closes it.
    // Closes when Hub (or the native app in its middle) is what the user is looking at; from anywhere else it brings the panel up.
    func togglePlanner() {
        let nativeID = selectedItem.flatMap { item -> String? in
            if case .native(let bundleID, _) = item.kind { bundleID } else { nil }
        }
        let inFront = NSApp.isActive || plannerHost.isKey
            || (nativeID != nil && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == nativeID)
        if showingPlanner && inFront { closePlanner() } else { openPlanner() }
    }

    func toggleTV() {
        if tvShowing { closeTV() } else { openTV() }
    }

    func openTV(reload: Bool = false) {
        if let item = selectedItem, item.isNative {
            native.hide(item)
            native.release()
        }
        NSApp.activate()
        tvOpened = true
        tvShowing = true
        tv.exitPictureInPicture()
        if reload || tv.channels.isEmpty { Task { await tv.load() } }
    }

    func closeTV() {
        guard tvShowing else { return }
        tvShowing = false
        if UserDefaults.standard.bool(forKey: SettingsKey.autoPiP) { tv.enterPictureInPictureIfPlaying() }
        if let item = selectedItem, item.isNative { native.show(item) }
    }

    func togglePhone() {
        if showingPhone {
            showingPhone = false
            phone.close()
            if let item = selectedItem, item.isNative { native.show(item) }
        } else {
            showingPhone = true
            phone.open()
        }
    }

    func updatePhoneSlot(_ frame: CGRect, in window: NSWindow) {
        phoneWindow = window
        phone.update(frame)
    }

    private func setPhoneHole(_ frame: CGRect?) {
        guard let frame, let window = phoneWindow else {
            phoneHole = .zero
            return
        }
        let local = window.convertFromScreen(frame)
        // The mirroring window is larger than the phone: transparent margins on the sides and bottom, and a strip on top
        // for its hover toolbar. Cutting only the phone keeps whatever is behind Hub from showing around it.
        let margin = PhoneHost.margin
        let hole = CGRect(x: local.minX + margin.left, y: window.frame.height - local.maxY + margin.top,
                          width: max(0, local.width - margin.left - margin.right),
                          height: max(0, local.height - margin.top - margin.bottom))
        if hole != phoneHole { phoneHole = hole }
    }

    func closePlanner() {
        showingPlanner = false
        planner.morning = false
        plannerHost.hide()
        if let item = selectedItem, item.isNative { native.show(item) }
    }

    var focusSilencing: Bool { focus.phase == .focus && UserDefaults.standard.bool(forKey: SettingsKey.focusSilence) }
    var badgesHidden: Bool { focusSilencing }

    func handleFocusAction(_ action: String) {
        switch action {
        case "startFocus": focus.start()
        case "skipBreak": focus.start(task: focus.task)
        default: break
        }
    }

    func handleTaskReminder(_ id: UUID, action: String) {
        switch action {
        case "done": planner.complete(id)
        case "snooze": planner.snooze(id, minutes: 10)
        default: openPlanner()
        }
    }

    // The first time Hub is used on a new day, the Today panel opens by itself with a greeting.
    private func checkDailyPlan() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.dailyPlan) else { return }
        let today = Date().formatted(.iso8601.year().month().day())
        guard UserDefaults.standard.string(forKey: "lastDailyPlan") != today else { return }
        UserDefaults.standard.set(today, forKey: "lastDailyPlan")
        planner.morning = true
        openPlanner()
    }

    func openPlanner() {
        // The panel takes the keyboard without activating Hub, so the app in the middle has to be in front first:
        // the selected native app if there is one, otherwise Hub. A native app activated after the panel would take the key back.
        let nativeID = selectedItem.flatMap { item -> String? in
            if case .native(let bundleID, _) = item.kind { bundleID } else { nil }
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var wait = 0.0
        if !NSApp.isActive && (nativeID == nil || frontmost != nativeID) {
            for window in NSApp.windows where window.isMiniaturized && window.canBecomeMain { window.deminiaturize(nil) }
            NSApp.activate()
            wait = 0.2
        }
        if let item = selectedItem, item.isNative, frontmost != nativeID || NSApp.isActive {
            native.show(item)
            wait = 0.35
        }
        showingPlanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.showingPlanner else { return }
            self.plannerHost.show(model: self, focus: true)
        }
    }

    func openFromNotification(_ id: UUID, jsID: Int?) {
        bringForward(id)
        if let jsID { sessions[id]?.notificationClicked(jsID) }
    }

    func setNotifications(_ id: UUID, _ on: Bool) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].notify = on ? nil : false
        save()
    }

    func add(_ item: HubItem, iconURL: URL? = nil) {
        apps.append(item)
        if case .native(_, let path) = item.kind { icons[item.id] = NSWorkspace.shared.icon(forFile: path) }
        if let iconURL {
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: iconURL),
                      let image = NSImage(data: data), image.isValid else { return }
                setIcon(image, for: item.id)
            }
        }
        save()
        select(item.id)
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].name = trimmed
        save()
    }

    func updateURL(_ id: UUID, to address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), url.host != nil,
              let index = apps.firstIndex(where: { $0.id == id }), apps[index].webURL != nil else { return }
        apps[index].kind = .web(url: url)
        sessions[id]?.tearDown()
        sessions[id] = nil
        if selectedID == id || apps[index].isKeptAwake { _ = session(for: apps[index]) }
        save()
    }

    func remove(_ id: UUID) {
        if let item = apps.first(where: { $0.id == id }), item.isNative, selectedID == id { native.release() }
        sessions[id]?.tearDown()
        sessions[id] = nil
        badges[id] = nil
        sleeping.remove(id)
        recent.removeAll { $0 == id }
        icons[id] = nil
        try? FileManager.default.removeItem(at: Self.iconFile(id))
        apps.removeAll { $0.id == id }
        if selectedID == id, let first = apps.first { select(first.id) } else if apps.isEmpty { selectedID = nil }
        save()
    }

    func reloadIcon(_ id: UUID) {
        guard let item = apps.first(where: { $0.id == id }), item.webURL != nil else { return }
        session(for: item).reloadIcon()
    }

    func clearSiteData(_ id: UUID) {
        guard let item = apps.first(where: { $0.id == id }), let url = item.webURL else { return }
        let alert = NSAlert()
        alert.messageText = "Clear website data for \(item.name)?"
        alert.informativeText = "Cookies, storage and cache for \(WebEngine.baseDomain(url.host) ?? url.host ?? "this site") are removed and the page reloads. You'll need to sign in again, also in other services on the same domain."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let session = session(for: item)
        select(id)
        Task { await session.clearSiteData() }
    }

    func setDividerBelow(_ id: UUID, _ on: Bool) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].dividerBelow = on ? true : nil
        save()
    }

    func move(_ id: UUID, to index: Int) {
        guard let from = apps.firstIndex(where: { $0.id == id }), apps.indices.contains(index), from != index else { return }
        apps.move(fromOffsets: IndexSet(integer: from), toOffset: index > from ? index + 1 : index)
        save()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let from = apps.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard apps.indices.contains(to) else { return }
        apps.swapAt(from, to)
        save()
    }

    private func setIcon(_ image: NSImage, for id: UUID) {
        icons[id] = image
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: Self.iconFile(id))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        try? data.write(to: Self.appsFile, options: .atomic)
    }
}
