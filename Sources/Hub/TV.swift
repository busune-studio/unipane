import AVKit
import Security
import SwiftUI

// Live TV from an Xtream Codes server (server URL + username + password, the format most IPTV providers use).
// Hub is only the player; the password lives in the keychain, never in apps.json or UserDefaults.
enum TVCredentials {
    private static let service = "studio.busune.hub.tv"

    static var server: String { UserDefaults.standard.string(forKey: "tvServer") ?? "" }
    static var username: String { UserDefaults.standard.string(forKey: "tvUsername") ?? "" }

    static var password: String? {
        var item: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: username, kSecReturnData as String: true]
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(server: String, username: String, password: String) {
        let defaults = UserDefaults.standard
        let old = self.username
        defaults.set(server.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")), forKey: "tvServer")
        defaults.set(username.trimmingCharacters(in: .whitespaces), forKey: "tvUsername")
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: old] as CFDictionary)
        guard !password.isEmpty else { return }
        SecItemAdd([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                    kSecAttrAccount as String: self.username, kSecValueData as String: Data(password.utf8)] as CFDictionary, nil)
    }

    static var isConfigured: Bool { !server.isEmpty && !username.isEmpty && password != nil }
}

struct TVChannel: Identifiable, Hashable {
    let id: Int
    let name: String
    let icon: URL?
    let category: String
}

struct TVCategory: Identifiable, Hashable {
    let id: String
    let name: String
}

struct TVMovie: Identifiable, Hashable {
    let id: Int
    let name: String
    let poster: URL?
    let category: String
    let container: String
    let rating: String?
}

struct TVSeries: Identifiable, Hashable {
    let id: Int
    let name: String
    let cover: URL?
    let category: String
    let plot: String?
}

struct TVEpisode: Identifiable, Hashable {
    let id: String
    let title: String
    let season: Int
    let number: Int
    let container: String
}

// AVPlayer handles MP4/MOV/HLS; MKV and AVI need another player.
private let playableContainers: Set<String> = ["mp4", "m4v", "mov", "m3u8", "ts"]

@MainActor
final class TVController: ObservableObject {
    enum State: Equatable { case notConfigured, loading, ready, failed(String) }
    enum Mode: String, CaseIterable { case live = "Live", movies = "Movies", series = "Series" }

    struct Playing: Equatable {
        let title: String
        let url: URL
        let isLive: Bool
        // Key under which the position of a movie or episode is remembered.
        let resumeKey: String?
    }

    @Published private(set) var state: State = .notConfigured
    @Published var mode: Mode = .live
    @Published private(set) var categories: [TVCategory] = []
    @Published private(set) var channels: [TVChannel] = []
    @Published private(set) var movieCategories: [TVCategory] = []
    @Published private(set) var movies: [TVMovie] = []
    @Published private(set) var seriesCategories: [TVCategory] = []
    @Published private(set) var series: [TVSeries] = []
    @Published private(set) var loadingLibrary = false
    @Published private(set) var current: TVChannel?
    @Published private(set) var playing: Playing?
    @Published private(set) var favorites: Set<Int>
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackError: String?
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    // Shown on hover: what the stream asks for versus what the connection delivers, and how often it stalled.
    @Published private(set) var streamInfo: String?

    let player = AVPlayer()
    var pip: AVPictureInPictureController?
    private var format = "m3u8"
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var itemObservers: [NSObjectProtocol] = []
    private var watchdog: DispatchWorkItem?
    private var stalls = 0
    private var restarts = 0

    init() {
        favorites = Set(UserDefaults.standard.array(forKey: "tvFavorites") as? [Int] ?? [])
        rateObservation = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.isPlaying = playing } }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
    }

    func load() async {
        guard TVCredentials.isConfigured, let password = TVCredentials.password else {
            state = .notConfigured
            return
        }
        state = .loading
        do {
            let info = try await api(password: password, action: nil)
            guard let user = info["user_info"] as? [String: Any], "\(user["auth"] ?? 0)" == "1" else {
                state = .failed("The server rejected the username or password.")
                return
            }
            // HLS plays in AVPlayer; raw MPEG-TS does not, so prefer m3u8 whenever the account allows it.
            let formats = (user["allowed_output_formats"] as? [String]) ?? []
            format = formats.isEmpty || formats.contains("m3u8") ? "m3u8" : "ts"
            categories = Self.categories(try await apiList(password: password, action: "get_live_categories"))
            channels = try await apiList(password: password, action: "get_live_streams").compactMap { item in
                guard let id = Self.int(item["stream_id"]), let name = item["name"] as? String else { return nil }
                return TVChannel(id: id, name: name, icon: Self.url(item["stream_icon"]), category: Self.string(item["category_id"]))
            }
            state = .ready
            let last = UserDefaults.standard.integer(forKey: "tvLastChannel")
            if playing == nil, let channel = channels.first(where: { $0.id == last }) { play(channel, autoplay: false) }
        } catch {
            state = .failed("Couldn't reach the server: \(error.localizedDescription)")
        }
    }

    // Movies and series are loaded the first time their tab opens; catalogues can run to tens of thousands of items.
    func loadLibrary(_ mode: Mode) async {
        guard let password = TVCredentials.password, !loadingLibrary else { return }
        if mode == .movies, !movies.isEmpty { return }
        if mode == .series, !series.isEmpty { return }
        guard mode != .live else { return }
        loadingLibrary = true
        defer { loadingLibrary = false }
        if mode == .movies {
            movieCategories = Self.categories((try? await apiList(password: password, action: "get_vod_categories")) ?? [])
            movies = ((try? await apiList(password: password, action: "get_vod_streams")) ?? []).compactMap { item in
                guard let id = Self.int(item["stream_id"]), let name = item["name"] as? String else { return nil }
                let rating = Self.string(item["rating"])
                return TVMovie(id: id, name: name, poster: Self.url(item["stream_icon"]), category: Self.string(item["category_id"]),
                               container: Self.string(item["container_extension"]).lowercased(),
                               rating: rating.isEmpty || rating == "0" ? nil : rating)
            }
        } else {
            seriesCategories = Self.categories((try? await apiList(password: password, action: "get_series_categories")) ?? [])
            series = ((try? await apiList(password: password, action: "get_series")) ?? []).compactMap { item in
                guard let id = Self.int(item["series_id"]), let name = item["name"] as? String else { return nil }
                let plot = Self.string(item["plot"])
                return TVSeries(id: id, name: name, cover: Self.url(item["cover"]), category: Self.string(item["category_id"]),
                                plot: plot.isEmpty ? nil : plot)
            }
        }
    }

    func episodes(of show: TVSeries) async -> [Int: [TVEpisode]] {
        guard let password = TVCredentials.password,
              let info = try? await api(password: password, action: "get_series_info", extra: [URLQueryItem(name: "series_id", value: "\(show.id)")]),
              let seasons = info["episodes"] as? [String: Any] else { return [:] }
        var result: [Int: [TVEpisode]] = [:]
        for (season, value) in seasons {
            guard let list = value as? [[String: Any]] else { continue }
            let number = Int(season) ?? 0
            result[number] = list.compactMap { item in
                let id = Self.string(item["id"])
                guard !id.isEmpty else { return nil }
                return TVEpisode(id: id, title: (item["title"] as? String) ?? "Episode", season: number,
                                 number: Self.int(item["episode_num"]) ?? 0,
                                 container: Self.string(item["container_extension"]).lowercased())
            }.sorted { $0.number < $1.number }
        }
        return result
    }

    func isPlayable(_ container: String) -> Bool { container.isEmpty || playableContainers.contains(container) }

    func movieURL(_ movie: TVMovie) -> URL? { streamURL(kind: "movie", id: "\(movie.id)", ext: movie.container.isEmpty ? "mp4" : movie.container) }
    func episodeURL(_ episode: TVEpisode) -> URL? { streamURL(kind: "series", id: episode.id, ext: episode.container.isEmpty ? "mp4" : episode.container) }

    func play(_ channel: TVChannel, autoplay: Bool = true) {
        guard let url = streamURL(kind: "live", id: "\(channel.id)", ext: format) else { return }
        current = channel
        UserDefaults.standard.set(channel.id, forKey: "tvLastChannel")
        start(Playing(title: channel.name, url: url, isLive: true, resumeKey: nil), autoplay: autoplay)
    }

    func play(_ movie: TVMovie) {
        guard let url = movieURL(movie) else { return }
        current = nil
        start(Playing(title: movie.name, url: url, isLive: false, resumeKey: "movie-\(movie.id)"))
    }

    func play(_ episode: TVEpisode, of show: TVSeries) {
        guard let url = episodeURL(episode) else { return }
        current = nil
        start(Playing(title: "\(show.name) · S\(episode.season) E\(episode.number)", url: url, isLive: false, resumeKey: "episode-\(episode.id)"))
    }

    // Hands a file AVPlayer can't open (MKV, AVI) to VLC or IINA when one is installed.
    static var externalPlayer: URL? {
        ["org.videolan.vlc", "com.colliderli.iina"].lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    func openExternally(_ url: URL) {
        guard let app = Self.externalPlayer else { return }
        player.pause()
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func step(_ delta: Int, in list: [TVChannel]) {
        guard !list.isEmpty else { return }
        let index = current.flatMap { channel in list.firstIndex(of: channel) } ?? -delta
        play(list[(index + delta + list.count) % list.count])
    }

    func togglePlay() { isPlaying ? player.pause() : player.play() }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
        position = seconds
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func toggleFavorite(_ channel: TVChannel) {
        if favorites.contains(channel.id) { favorites.remove(channel.id) } else { favorites.insert(channel.id) }
        UserDefaults.standard.set(Array(favorites), forKey: "tvFavorites")
    }

    func stop() {
        saveResume()
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        playing = nil
    }

    func enterPictureInPictureIfPlaying() {
        guard isPlaying, let pip, pip.isPictureInPicturePossible, !pip.isPictureInPictureActive else { return }
        pip.startPictureInPicture()
    }

    func exitPictureInPicture() {
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
    }

    private func start(_ next: Playing, autoplay: Bool = true) {
        saveResume()
        playing = next
        playbackError = nil
        position = 0
        duration = 0
        stalls = 0
        restarts = 0
        streamInfo = nil
        load(next.url, autoplay: autoplay)
        if let key = next.resumeKey, let resume = (UserDefaults.standard.dictionary(forKey: "tvResume") as? [String: Double])?[key], resume > 30 {
            seek(to: resume)
        }
    }

    private func load(_ url: URL, autoplay: Bool) {
        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            let failed = item.status == .failed
            let message = item.error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard failed, let self else { return }
                    self.playbackError = (self.playing?.isLive == true && self.format == "ts")
                        ? "This channel is only offered as an MPEG-TS stream, which macOS can't play without an extra engine."
                        : (message ?? "The stream couldn't be played.")
                }
            }
        }
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stalled() }
            },
            center.addObserver(forName: AVPlayerItem.newAccessLogEntryNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateStreamInfo() }
            },
        ]
        player.replaceCurrentItem(with: item)
        if autoplay { player.play() }
    }

    // A live HLS stream that stalls sometimes never catches up again; restarting it from the live edge does.
    private func stalled() {
        stalls += 1
        updateStreamInfo()
        guard playing?.isLive == true else { return }
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let playing = self.playing, playing.isLive, self.player.timeControlStatus != .playing else { return }
            self.restarts += 1
            self.load(playing.url, autoplay: true)
            self.updateStreamInfo()
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func updateStreamInfo() {
        guard let event = player.currentItem?.accessLog()?.events.last else {
            streamInfo = stalls > 0 ? "\(stalls) stalls" : nil
            return
        }
        let mbps = { (bits: Double) in String(format: "%.1f Mbps", bits / 1_000_000) }
        var parts: [String] = []
        if event.indicatedBitrate > 0 { parts.append("stream " + mbps(event.indicatedBitrate)) }
        if event.observedBitrate > 0 { parts.append("connection " + mbps(event.observedBitrate)) }
        parts.append("\(stalls) \(stalls == 1 ? "stall" : "stalls")")
        if restarts > 0 { parts.append("\(restarts) restarted") }
        streamInfo = parts.joined(separator: " · ")
    }

    private func tick(_ time: CMTime) {
        guard let item = player.currentItem, playing?.isLive == false else { return }
        position = time.seconds.isFinite ? time.seconds : 0
        let total = item.duration.seconds
        duration = total.isFinite ? total : 0
        if Int(position) % 10 == 0 { saveResume() }
    }

    private func saveResume() {
        guard let key = playing?.resumeKey, duration > 0 else { return }
        var resume = (UserDefaults.standard.dictionary(forKey: "tvResume") as? [String: Double]) ?? [:]
        // Near the end counts as watched; next time it starts from the beginning.
        resume[key] = position > duration - 60 ? nil : position
        UserDefaults.standard.set(resume, forKey: "tvResume")
    }

    private func streamURL(kind: String, id: String, ext: String) -> URL? {
        guard let password = TVCredentials.password else { return nil }
        return URL(string: "\(TVCredentials.server)/\(kind)/\(TVCredentials.username)/\(password)/\(id).\(ext)")
    }

    private static func categories(_ list: [[String: Any]]) -> [TVCategory] {
        list.compactMap { item in
            let id = string(item["category_id"])
            guard !id.isEmpty, let name = item["category_name"] as? String else { return nil }
            return TVCategory(id: id, name: name)
        }
    }

    private static func string(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        return "\(value)"
    }

    private static func int(_ value: Any?) -> Int? { (value as? Int) ?? Int(string(value)) }

    private static func url(_ value: Any?) -> URL? {
        let text = string(value)
        return text.isEmpty ? nil : URL(string: text)
    }

    private func api(password: String, action: String?, extra: [URLQueryItem] = []) async throws -> [String: Any] {
        let data = try await fetch(password: password, action: action, extra: extra)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func apiList(password: String, action: String) async throws -> [[String: Any]] {
        let data = try await fetch(password: password, action: action, extra: [])
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    private func fetch(password: String, action: String?, extra: [URLQueryItem]) async throws -> Data {
        guard var components = URLComponents(string: TVCredentials.server + "/player_api.php") else { throw URLError(.badURL) }
        components.queryItems = [URLQueryItem(name: "username", value: TVCredentials.username),
                                 URLQueryItem(name: "password", value: password)]
            + (action.map { [URLQueryItem(name: "action", value: $0)] } ?? []) + extra
        guard let url = components.url else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        return data
    }
}

// AVPlayerLayer hosted directly (not AVPlayerView) so Hub can start Picture in Picture itself when switching away.
private struct PlayerLayerView: NSViewRepresentable {
    let tv: TVController

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: tv.player)
        layer.videoGravity = .resizeAspect
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        tv.pip = AVPictureInPictureController(playerLayer: layer)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct TVView: View {
    @ObservedObject var tv: TVController
    @ViewState private var query = ""
    @ViewState private var category = "all"
    @ViewState private var hovering = false
    // Movies and series show a poster grid until something plays; the player then takes the right side.
    @ViewState private var showingPlayer = false
    @ViewState private var openSeries: TVSeries?
    @ViewState private var seasons: [Int: [TVEpisode]] = [:]
    @ViewState private var season = 1
    @ViewState private var unsupported: URL?

    private func matches(_ name: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || name.localizedCaseInsensitiveContains(text)
    }

    private var visibleChannels: [TVChannel] {
        let base: [TVChannel] = switch category {
        case "all": tv.channels
        case "favorites": tv.channels.filter { tv.favorites.contains($0.id) }
        default: tv.channels.filter { $0.category == category }
        }
        return base.filter { matches($0.name) }
    }

    private var visibleMovies: [TVMovie] {
        tv.movies.filter { (category == "all" || $0.category == category) && matches($0.name) }
    }

    private var visibleSeries: [TVSeries] {
        tv.series.filter { (category == "all" || $0.category == category) && matches($0.name) }
    }

    var body: some View {
        Group {
            switch tv.state {
            case .notConfigured:
                message("Set up TV", detail: "Add your Xtream Codes server, username and password in Settings → TV.", settings: true)
            case .loading:
                VStack(spacing: 10) { ProgressView(); Text("Loading channels…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                message("Couldn't load TV", detail: error, settings: true)
            case .ready:
                HStack(spacing: 0) {
                    sidebar.frame(width: 280)
                    Divider()
                    content
                }
            }
        }
        .task { if tv.state == .notConfigured || tv.channels.isEmpty { await tv.load() } }
        .onChange(of: tv.mode) { _, mode in
            category = "all"
            query = ""
            openSeries = nil
            showingPlayer = false
            Task { await tv.loadLibrary(mode) }
        }
        .alert("This file can't be played in Unipane", isPresented: Binding(get: { unsupported != nil }, set: { if !$0 { unsupported = nil } })) {
            if TVController.externalPlayer != nil {
                Button("Open in \(TVController.externalPlayer?.deletingPathExtension().lastPathComponent ?? "player")") {
                    if let url = unsupported { tv.openExternally(url) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(TVController.externalPlayer == nil
                 ? "It's an MKV or AVI file, which macOS can't play. Installing VLC or IINA lets Unipane hand these over."
                 : "It's an MKV or AVI file, which macOS can't play.")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            Picker("", selection: $tv.mode) {
                ForEach(TVController.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            Picker("", selection: $category) {
                Text(tv.mode == .live ? "All channels" : "All").tag("all")
                if tv.mode == .live { Text("Favorites").tag("favorites") }
                Divider()
                ForEach(tv.mode == .live ? tv.categories : tv.mode == .movies ? tv.movieCategories : tv.seriesCategories) {
                    Text($0.name).tag($0.id)
                }
            }
            .labelsHidden()
            if tv.mode == .live {
                channelList
                Text("\(visibleChannels.count) channels").font(.caption).foregroundStyle(.tertiary)
            } else {
                Spacer()
                if tv.loadingLibrary { ProgressView().controlSize(.small) }
                Text(tv.mode == .movies ? "\(visibleMovies.count) movies" : "\(visibleSeries.count) series")
                    .font(.caption).foregroundStyle(.tertiary)
                if showingPlayer {
                    Button { showingPlayer = false; tv.player.pause() } label: { Label("Back to the list", systemImage: "chevron.left") }
                }
            }
        }
        .padding(10)
    }

    private var channelList: some View {
        List(visibleChannels, selection: Binding(get: { tv.current?.id }, set: { id in
            if let id, let channel = tv.channels.first(where: { $0.id == id }) { tv.play(channel) }
        })) { channel in
            HStack(spacing: 8) {
                AsyncImage(url: channel.icon) { $0.resizable().scaledToFit() } placeholder: {
                    Image(systemName: "tv").foregroundStyle(.tertiary)
                }
                .frame(width: 28, height: 20)
                Text(channel.name).lineLimit(1)
                Spacer()
                if tv.favorites.contains(channel.id) {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow)
                }
            }
            .tag(channel.id)
            .contextMenu {
                Button(tv.favorites.contains(channel.id) ? "Remove from Favorites" : "Add to Favorites") { tv.toggleFavorite(channel) }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var content: some View {
        if tv.mode == .live || showingPlayer {
            player
        } else if tv.mode == .movies {
            posterGrid(visibleMovies.map { ($0.id, $0.name, $0.poster, $0.rating, tv.isPlayable($0.container) ? nil : $0.container) }) { id in
                guard let movie = tv.movies.first(where: { $0.id == id }) else { return }
                if tv.isPlayable(movie.container) {
                    tv.play(movie)
                    showingPlayer = true
                } else {
                    unsupported = tv.movieURL(movie)
                }
            }
        } else if let show = openSeries {
            seriesDetail(show)
        } else {
            posterGrid(visibleSeries.map { ($0.id, $0.name, $0.cover, nil, nil) }) { id in
                guard let show = tv.series.first(where: { $0.id == id }) else { return }
                openSeries = show
                seasons = [:]
                Task {
                    seasons = await tv.episodes(of: show)
                    season = seasons.keys.min() ?? 1
                }
            }
        }
    }

    private func posterGrid(_ items: [(id: Int, name: String, image: URL?, badge: String?, unsupported: String?)],
                            open: @escaping (Int) -> Void) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 14)], spacing: 18) {
                ForEach(items, id: \.id) { item in
                    Button { open(item.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            AsyncImage(url: item.image) { $0.resizable().scaledToFill() } placeholder: {
                                ZStack {
                                    Color.secondary.opacity(0.15)
                                    Image(systemName: "film").font(.title2).foregroundStyle(.tertiary)
                                }
                            }
                            .frame(height: 200)
                            .frame(maxWidth: .infinity)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay(alignment: .topTrailing) {
                                HStack(spacing: 4) {
                                    if let container = item.unsupported {
                                        Text(container.uppercased()).font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5).padding(.vertical, 2)
                                            .background(Capsule().fill(.orange)).foregroundStyle(.white)
                                    }
                                    if let badge = item.badge {
                                        Label(badge, systemImage: "star.fill").font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5).padding(.vertical, 2)
                                            .background(Capsule().fill(.black.opacity(0.6))).foregroundStyle(.white)
                                    }
                                }
                                .padding(6)
                            }
                            Text(item.name).font(.system(size: 11, weight: .medium)).lineLimit(2)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private func seriesDetail(_ show: TVSeries) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                AsyncImage(url: show.cover) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                    .frame(width: 120, height: 170)
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 8) {
                    Button { openSeries = nil } label: { Label("All series", systemImage: "chevron.left") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    Text(show.name).font(.title2.weight(.semibold))
                    if let plot = show.plot { Text(plot).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(5) }
                    if seasons.count > 1 {
                        Picker("Season", selection: $season) {
                            ForEach(seasons.keys.sorted(), id: \.self) { Text("Season \($0)").tag($0) }
                        }
                        .frame(width: 180)
                    }
                }
            }
            if seasons.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            }
            List(seasons[season] ?? []) { episode in
                Button {
                    if tv.isPlayable(episode.container) {
                        tv.play(episode, of: show)
                        showingPlayer = true
                    } else {
                        unsupported = tv.episodeURL(episode)
                    }
                } label: {
                    HStack {
                        Text("\(episode.number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                        Text(episode.title).lineLimit(1)
                        Spacer()
                        if !tv.isPlayable(episode.container) {
                            Text(episode.container.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
                        }
                        Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.tint)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
        }
        .padding(16)
    }

    private var player: some View {
        ZStack {
            Color.black
            PlayerLayerView(tv: tv)
            if tv.playing == nil {
                Text(tv.mode == .live ? "Pick a channel" : "Pick something to watch").foregroundStyle(.secondary)
            } else if let error = tv.playbackError {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(error).multilineTextAlignment(.center).frame(maxWidth: 360)
                }
                .foregroundStyle(.white.opacity(0.8))
            }
            if let playing = tv.playing, hovering || !tv.isPlaying {
                VStack(spacing: 0) {
                    if let info = tv.streamInfo {
                        HStack {
                            Spacer()
                            Text(info).font(.system(size: 10, weight: .medium)).monospacedDigit()
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(.black.opacity(0.6)))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .padding(10)
                    }
                    Spacer()
                    VStack(spacing: 6) {
                        if !playing.isLive && tv.duration > 0 {
                            HStack(spacing: 8) {
                                Text(Self.clock(tv.position)).monospacedDigit()
                                Slider(value: Binding(get: { tv.position }, set: { tv.seek(to: $0) }), in: 0...max(tv.duration, 1))
                                    .controlSize(.small)
                                Text(Self.clock(tv.duration)).monospacedDigit()
                            }
                            .font(.system(size: 10))
                        }
                        HStack(spacing: 14) {
                            if playing.isLive {
                                Text("LIVE").font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(.red))
                            }
                            Text(playing.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer()
                            if playing.isLive {
                                control("chevron.up") { tv.step(-1, in: visibleChannels) }.help("Previous channel")
                            } else {
                                control("gobackward.10") { tv.skip(-10) }.help("Back 10 seconds")
                            }
                            control(tv.isPlaying ? "pause.fill" : "play.fill") { tv.togglePlay() }
                            if playing.isLive {
                                control("chevron.down") { tv.step(1, in: visibleChannels) }.help("Next channel")
                                if let channel = tv.current {
                                    control(tv.favorites.contains(channel.id) ? "star.fill" : "star") { tv.toggleFavorite(channel) }
                                        .help("Favorite")
                                }
                            } else {
                                control("goforward.30") { tv.skip(30) }.help("Forward 30 seconds")
                            }
                            control("pip.enter") { tv.pip?.startPictureInPicture() }.help("Picture in Picture")
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                }
                .transition(.opacity)
            }
        }
        .onHover { over in withAnimation(.easeOut(duration: 0.2)) { hovering = over } }
    }

    private static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func control(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func message(_ title: String, detail: String, settings: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "tv").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text(title).font(.title3)
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            if settings { SettingsLink { Text("Open Settings") } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TVSettings: View {
    @EnvironmentObject private var model: HubModel
    @ViewState private var server = TVCredentials.server
    @ViewState private var username = TVCredentials.username
    @ViewState private var password = ""
    @ViewState private var saved = false

    var body: some View {
        Form {
            Section { PaneHeader(pane: .tv, subtitle: "Live TV, movies and series from your IPTV provider.") }
            Section {
                TextField("Server", text: $server, prompt: Text("http://example.com:8080"))
                TextField("Username", text: $username)
                SecureField("Password", text: $password, prompt: Text(TVCredentials.password == nil ? "" : "Saved in the keychain"))
            } footer: {
                Text("Xtream Codes login from your TV provider. The password is stored in the macOS keychain. Unipane only plays the streams your provider gives you.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if saved { Text("Saved").foregroundStyle(.secondary) }
                Button("Save and show TV") {
                    TVCredentials.save(server: server, username: username, password: password.isEmpty ? (TVCredentials.password ?? "") : password)
                    password = ""
                    saved = true
                    model.openTV(reload: true)
                }
                .disabled(server.isEmpty || username.isEmpty || (password.isEmpty && TVCredentials.password == nil))
            }
        }
        .formStyle(.grouped)
    }
}
