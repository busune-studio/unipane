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

@MainActor
final class TVController: ObservableObject {
    enum State: Equatable { case notConfigured, loading, ready, failed(String) }

    @Published private(set) var state: State = .notConfigured
    @Published private(set) var categories: [TVCategory] = []
    @Published private(set) var channels: [TVChannel] = []
    @Published private(set) var current: TVChannel?
    @Published private(set) var favorites: Set<Int>
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackError: String?

    let player = AVPlayer()
    var pip: AVPictureInPictureController?
    private var format = "m3u8"
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?

    init() {
        favorites = Set(UserDefaults.standard.array(forKey: "tvFavorites") as? [Int] ?? [])
        rateObservation = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.isPlaying = playing } }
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
            let rawCategories = try await apiList(password: password, action: "get_live_categories")
            let rawStreams = try await apiList(password: password, action: "get_live_streams")
            categories = rawCategories.compactMap { item in
                guard let id = item["category_id"].map({ "\($0)" }), let name = item["category_name"] as? String else { return nil }
                return TVCategory(id: id, name: name)
            }
            channels = rawStreams.compactMap { item in
                guard let id = (item["stream_id"] as? Int) ?? Int("\(item["stream_id"] ?? "")"),
                      let name = item["name"] as? String else { return nil }
                let icon = (item["stream_icon"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
                return TVChannel(id: id, name: name, icon: icon, category: item["category_id"].map { "\($0)" } ?? "")
            }
            state = .ready
            let last = UserDefaults.standard.integer(forKey: "tvLastChannel")
            if current == nil, let channel = channels.first(where: { $0.id == last }) { play(channel, autoplay: false) }
        } catch {
            state = .failed("Couldn't reach the server: \(error.localizedDescription)")
        }
    }

    func play(_ channel: TVChannel, autoplay: Bool = true) {
        guard let password = TVCredentials.password,
              let url = URL(string: "\(TVCredentials.server)/live/\(TVCredentials.username)/\(password)/\(channel.id).\(format)") else { return }
        current = channel
        playbackError = nil
        UserDefaults.standard.set(channel.id, forKey: "tvLastChannel")
        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            let failed = item.status == .failed
            let message = item.error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if failed {
                        self?.playbackError = (self?.format == "ts")
                            ? "This channel is only offered as an MPEG-TS stream, which macOS can't play without an extra engine."
                            : (message ?? "The stream couldn't be played.")
                    }
                }
            }
        }
        player.replaceCurrentItem(with: item)
        if autoplay { player.play() }
    }

    func step(_ delta: Int, in list: [TVChannel]) {
        guard !list.isEmpty else { return }
        let index = current.flatMap { channel in list.firstIndex(of: channel) } ?? -delta
        play(list[(index + delta + list.count) % list.count])
    }

    func togglePlay() { isPlaying ? player.pause() : player.play() }

    func toggleFavorite(_ channel: TVChannel) {
        if favorites.contains(channel.id) { favorites.remove(channel.id) } else { favorites.insert(channel.id) }
        UserDefaults.standard.set(Array(favorites), forKey: "tvFavorites")
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
    }

    func enterPictureInPictureIfPlaying() {
        guard isPlaying, let pip, pip.isPictureInPicturePossible, !pip.isPictureInPictureActive else { return }
        pip.startPictureInPicture()
    }

    func exitPictureInPicture() {
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
    }

    private func api(password: String, action: String?) async throws -> [String: Any] {
        let data = try await fetch(password: password, action: action)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func apiList(password: String, action: String) async throws -> [[String: Any]] {
        let data = try await fetch(password: password, action: action)
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    private func fetch(password: String, action: String?) async throws -> Data {
        guard var components = URLComponents(string: TVCredentials.server + "/player_api.php") else { throw URLError(.badURL) }
        components.queryItems = [URLQueryItem(name: "username", value: TVCredentials.username),
                                 URLQueryItem(name: "password", value: password)]
            + (action.map { [URLQueryItem(name: "action", value: $0)] } ?? [])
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

    private var visible: [TVChannel] {
        let base: [TVChannel] = switch category {
        case "all": tv.channels
        case "favorites": tv.channels.filter { tv.favorites.contains($0.id) }
        default: tv.channels.filter { $0.category == category }
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(text) }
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
                    channelList.frame(width: 280)
                    Divider()
                    player
                }
            }
        }
        .task { if tv.state == .notConfigured || tv.channels.isEmpty { await tv.load() } }
    }

    private var channelList: some View {
        VStack(spacing: 8) {
            TextField("Search channels", text: $query).textFieldStyle(.roundedBorder)
            Picker("", selection: $category) {
                Text("All channels").tag("all")
                Text("Favorites").tag("favorites")
                Divider()
                ForEach(tv.categories) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            List(visible, selection: Binding(get: { tv.current?.id }, set: { id in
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
            Text("\(visible.count) channels").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(10)
    }

    private var player: some View {
        ZStack {
            Color.black
            PlayerLayerView(tv: tv)
            if tv.current == nil {
                Text("Pick a channel").foregroundStyle(.secondary)
            } else if let error = tv.playbackError {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text(error).multilineTextAlignment(.center).frame(maxWidth: 360)
                }
                .foregroundStyle(.white.opacity(0.8))
            }
            if let channel = tv.current, hovering || !tv.isPlaying {
                VStack {
                    Spacer()
                    HStack(spacing: 14) {
                        Text("LIVE").font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(.red))
                        Text(channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer()
                        control("chevron.up") { tv.step(-1, in: visible) }.help("Previous channel")
                        control(tv.isPlaying ? "pause.fill" : "play.fill") { tv.togglePlay() }
                        control("chevron.down") { tv.step(1, in: visible) }.help("Next channel")
                        control(tv.favorites.contains(channel.id) ? "star.fill" : "star") { tv.toggleFavorite(channel) }
                            .help("Favorite")
                        control("pip.enter") { tv.pip?.startPictureInPicture() }.help("Picture in Picture")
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
            Section {
                TextField("Server", text: $server, prompt: Text("http://example.com:8080"))
                TextField("Username", text: $username)
                SecureField("Password", text: $password, prompt: Text(TVCredentials.password == nil ? "" : "Saved in the keychain"))
            } footer: {
                Text("Xtream Codes login from your TV provider. The password is stored in the macOS keychain. Hub only plays the streams your provider gives you.")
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
