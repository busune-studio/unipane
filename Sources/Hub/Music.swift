import AppKit
import SwiftUI

enum MusicSource: String, CaseIterable, Identifiable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var id: String { rawValue }
    var appName: String { self == .spotify ? "Spotify" : "Music" }
    var displayName: String { self == .spotify ? "Spotify" : "Apple Music" }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
}

enum PlayerSource: Equatable {
    case app(MusicSource)
    case web(id: UUID, name: String)

    var displayName: String {
        switch self {
        case .app(let source): source.displayName
        case .web(_, let name): name
        }
    }
}

enum RepeatMode: String {
    case off, all, one

    var symbol: String { self == .one ? "repeat.1" : "repeat" }
    var help: String {
        switch self {
        case .off: "Tekrar kapalı"
        case .all: "Tümünü tekrarla"
        case .one: "Bu şarkıyı tekrarla"
        }
    }
}

enum MediaCommand {
    case playPause, next, previous
    case seek(Double)
    case volume(Double)
    case setShuffle(Bool)
    case setRepeat(RepeatMode)
    case setLiked(Bool)

    func appleScript(for app: MusicSource) -> String? {
        switch self {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        case .seek(let seconds): "set player position to \(Int(seconds))"
        case .volume(let value): "set sound volume to \(Int(value.rounded()))"
        case .setShuffle(let on): app == .spotify ? "set shuffling to \(on)" : "set shuffle enabled to \(on)"
        case .setRepeat(let mode): app == .spotify ? "set repeating to \(mode != .off)" : "set song repeat to \(mode.rawValue)"
        // Spotify's AppleScript dictionary has no like. Music renamed "loved" to "favorited" in macOS 14.
        case .setLiked(let on): app == .spotify ? nil : """
            try
              set favorited of current track to \(on)
            on error
              set loved of current track to \(on)
            end try
            """
        }
    }
}

struct NowPlaying: Equatable {
    var source: PlayerSource
    var title: String
    var artist: String
    var artworkURL: URL?
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var volume: Double
    // False for web players whose audio element is out of reach (Spotify's web player keeps it outside the DOM).
    var canAdjust = true
    // nil when the player doesn't expose the control; the bar then hides its button.
    var shuffle: Bool?
    var repeatMode: RepeatMode?
    var liked: Bool?
    var fetchedAt = Date()

    // Position extrapolated between polls so the bar moves smoothly.
    func position(at date: Date) -> Double {
        guard isPlaying else { return position }
        let live = position + date.timeIntervalSince(fetchedAt)
        return duration > 0 ? min(duration, live) : live
    }
}

// Talks to Spotify and Apple Music over AppleScript (osascript), so it never blocks the main thread and never launches a player that isn't running.
@MainActor
final class MusicController: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var glow: Color?
    var webPlayers: () -> [(id: UUID, name: String, session: WebSession)] = { [] }

    private var timer: Timer?
    private var polling = false
    private var generation = 0
    private var artworkURL: URL?
    private var unmutedVolume: Double = 50

    func start() {
        guard timer == nil else { return }
        schedule(after: 0)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        nowPlaying = nil
    }

    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        guard !polling else { return }
        polling = true
        let preference = UserDefaults.standard.string(forKey: SettingsKey.musicSource) ?? "auto"
        let candidates: [MusicSource] = switch preference {
        case MusicSource.spotify.rawValue: [.spotify]
        case MusicSource.music.rawValue: [.music]
        default: [.spotify, .music]
        }
        let running = candidates.filter(\.isRunning)
        let web = preference == "auto" ? webPlayers() : []
        let gen = generation
        Task {
            var states: [NowPlaying] = []
            for source in running {
                if let state = await Self.fetch(source) { states.append(state) }
            }
            for player in web {
                if let state = await player.session.nowPlaying(id: player.id, name: player.name) { states.append(state) }
            }
            guard gen == generation else { polling = false; return }
            var next = states.first(where: \.isPlaying) ?? states.first
            // Players report whole seconds; keep the smooth estimate unless the jump is real (seek, track change).
            if let previous = nowPlaying, var fresh = next, previous.source == fresh.source, previous.title == fresh.title,
               previous.isPlaying, fresh.isPlaying {
                let predicted = previous.position(at: fresh.fetchedAt)
                if abs(predicted - fresh.position) < 1.5 { fresh.position = predicted }
                next = fresh
            }
            nowPlaying = next
            updateArtwork()
            polling = false
            schedule(after: nowPlaying?.isPlaying == true ? 1 : 3)
        }
    }

    private func refreshSoon() {
        generation += 1
        polling = false
        schedule(after: 0.25)
    }

    func playPause() { send(.playPause) }
    func next() { send(.next) }
    func previous() { send(.previous) }

    func seek(to fraction: Double) {
        guard let now = nowPlaying else { return }
        let seconds = max(0, min(1, fraction)) * now.duration
        nowPlaying?.position = seconds
        nowPlaying?.fetchedAt = Date()
        send(.seek(seconds))
    }

    func toggleShuffle() {
        guard let on = nowPlaying?.shuffle else { return }
        nowPlaying?.shuffle = !on
        send(.setShuffle(!on))
    }

    func cycleRepeat() {
        guard let now = nowPlaying, let mode = now.repeatMode else { return }
        let next: RepeatMode = switch (mode, now.source) {
        case (.off, _): .all
        case (.all, .app(.spotify)): .off
        case (.all, _): .one
        case (.one, _): .off
        }
        nowPlaying?.repeatMode = next
        send(.setRepeat(next))
    }

    func toggleLike() {
        guard let liked = nowPlaying?.liked else { return }
        nowPlaying?.liked = !liked
        send(.setLiked(!liked))
    }

    func toggleMute() {
        guard let volume = nowPlaying?.volume else { return }
        if volume > 0 {
            unmutedVolume = volume
            setVolume(0)
        } else {
            setVolume(unmutedVolume)
        }
    }

    func setVolume(_ value: Double) {
        nowPlaying?.volume = value
        send(.volume(value), refresh: false)
    }

    func showPlayer(using model: HubModel) {
        guard let player = nowPlaying?.source else { return }
        guard case .app(let source) = player else {
            if case .web(let id, _) = player { model.select(id) }
            return
        }
        if let item = model.apps.first(where: { if case .native(let id, _) = $0.kind { id == source.rawValue } else { false } }) {
            model.select(item.id)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func send(_ command: MediaCommand, refresh: Bool = true) {
        guard let source = nowPlaying?.source else { return }
        Task {
            switch source {
            case .app(let app):
                if let script = command.appleScript(for: app) {
                    _ = await Self.run("tell application \"\(app.appName)\"\n\(script)\nend tell")
                }
            case .web(let id, _):
                await webPlayers().first { $0.id == id }?.session.perform(command)
            }
            if refresh { refreshSoon() }
        }
    }

    private static func fetch(_ source: MusicSource) async -> NowPlaying? {
        let script: String
        switch source {
        case .spotify:
            script = """
            if application "Spotify" is running then
              tell application "Spotify"
                set t to current track
                return (player state as string) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (artwork url of t) & linefeed & ((duration of t) / 1000 as string) & linefeed & (player position as string) & linefeed & (sound volume as string) & linefeed & (shuffling as string) & linefeed & (repeating as string)
              end tell
            end if
            """
        case .music:
            script = """
            if application "Music" is running then
              tell application "Music"
                set t to current track
                set extra to linefeed
                try
                  set extra to (shuffle enabled as string) & linefeed & (song repeat as string)
                end try
                set fav to ""
                try
                  set fav to (favorited of t as string)
                on error
                  try
                    set fav to (loved of t as string)
                  end try
                end try
                return (player state as string) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & "" & linefeed & (duration of t as string) & linefeed & (player position as string) & linefeed & (sound volume as string) & linefeed & extra & linefeed & fav
              end tell
            end if
            """
        }
        guard let output = await run(script) else { return nil }
        let parts = output.components(separatedBy: "\n")
        guard parts.count >= 7, !parts[1].isEmpty else { return nil }
        let number = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0 }
        let flag = { (i: Int) -> Bool? in
            guard parts.count > i else { return nil }
            return parts[i] == "true" ? true : parts[i] == "false" ? false : nil
        }
        let repeatMode: RepeatMode? = switch source {
        case .spotify: flag(8).map { $0 ? .all : .off }
        case .music: parts.count > 8 ? RepeatMode(rawValue: parts[8]) : nil
        }
        return NowPlaying(
            source: .app(source),
            title: parts[1],
            artist: parts[2],
            artworkURL: URL(string: parts[3]),
            duration: number(parts[4]),
            position: number(parts[5]),
            isPlaying: parts[0] == "playing",
            volume: number(parts[6]),
            shuffle: flag(7),
            repeatMode: repeatMode,
            liked: source == .music ? flag(9) : nil
        )
    }

    private func updateArtwork() {
        let url = nowPlaying?.artworkURL
        guard url != artworkURL else { return }
        artworkURL = url
        guard let url else {
            artwork = nil
            glow = nil
            return
        }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data), url == artworkURL else { return }
            artwork = image
            glow = Self.dominantColor(of: image)
        }
    }

    private static func dominantColor(of image: NSImage) -> Color? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        let average = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                              blue: CGFloat(pixel[2]) / 255, alpha: 1)
        // A plain average of a cover is muddy; push it towards a vivid version of the same hue.
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(1, saturation * 1.5 + 0.1), brightness: max(0.55, min(0.9, brightness * 1.2)))
    }

    private static func run(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            process.terminationHandler = { p in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: p.terminationStatus == 0 ? text : nil)
            }
            do { try process.run() } catch { continuation.resume(returning: nil) }
        }
    }
}

struct MusicBar: View {
    @ObservedObject var music: MusicController
    @EnvironmentObject private var model: HubModel

    var body: some View {
        if let now = music.nowPlaying {
            HStack(spacing: 12) {
                Button { music.showPlayer(using: model) } label: {
                    artwork(now)
                        .frame(width: 34, height: 34)
                        .clipShape(.rect(cornerRadius: 6))
                        .shadow(color: (music.glow ?? .black).opacity(now.isPlaying ? 0.6 : 0.2), radius: now.isPlaying ? 6 : 2)
                        .scaleEffect(now.isPlaying ? 1 : 0.9)
                }
                .buttonStyle(.plain)
                .help("\(now.source.displayName) uygulamasını aç")

                Equalizer(isPlaying: now.isPlaying)

                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(now.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(now.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .id(now.title + "\n" + now.artist)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .top).combined(with: .opacity)))
                }
                .frame(width: 190, height: 32, alignment: .leading)
                .clipped()

                if let liked = now.liked {
                    let webLiked = liked && now.source.isWeb
                    BarButton(symbol: liked ? "heart.fill" : "heart", active: liked) { music.toggleLike() }
                        .disabled(webLiked)
                        .help(webLiked ? "Beğenilenlerde" : liked ? "Beğeniyi kaldır" : "Beğen")
                }

                HStack(spacing: 2) {
                    if let shuffle = now.shuffle {
                        BarButton(symbol: "shuffle", size: 11, active: shuffle) { music.toggleShuffle() }
                            .help(shuffle ? "Karışık çalma açık" : "Karışık çalma kapalı")
                    }
                    BarButton(symbol: "backward.fill") { music.previous() }.help("Önceki")
                    PlayButton(isPlaying: now.isPlaying) { music.playPause() }
                    BarButton(symbol: "forward.fill") { music.next() }.help("Sonraki")
                    if let mode = now.repeatMode {
                        BarButton(symbol: mode.symbol, size: 11, active: mode != .off) { music.cycleRepeat() }
                            .help(mode.help)
                    }
                }

                ProgressScrubber(now: now) { music.seek(to: $0) }
                    .allowsHitTesting(now.canAdjust)

                HStack(spacing: 4) {
                    BarButton(symbol: now.volume > 0 ? "speaker.wave.3.fill" : "speaker.slash.fill",
                              size: 11, variable: now.volume / 100) { music.toggleMute() }
                        .help(now.volume > 0 ? "Sessize al" : "Sesi aç")
                    Slider(value: Binding(get: { now.volume }, set: { music.setVolume($0) }), in: 0...100)
                        .controlSize(.mini)
                        .frame(width: 80)
                }
                .disabled(!now.canAdjust)
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [(music.glow ?? .accentColor).opacity(now.isPlaying ? 0.30 : 0.12),
                                                  (music.glow ?? .accentColor).opacity(0.04)],
                                         startPoint: .leading, endPoint: .trailing))
            }
            .padding(.top, 6)
            .animation(.spring(duration: 0.45), value: now.title)
            .animation(.spring(duration: 0.35), value: now.isPlaying)
            .animation(.easeInOut(duration: 0.8), value: music.glow)
        }
    }

    @ViewBuilder
    private func artwork(_ now: NowPlaying) -> some View {
        if let image = music.artwork {
            Image(nsImage: image).resizable().scaledToFill()
        } else if case .web(let id, _) = now.source, let icon = model.icons[id] {
            Image(nsImage: icon).resizable()
        } else if case .app(let source) = now.source,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable()
        } else {
            Color.secondary.opacity(0.2)
        }
    }
}

private extension PlayerSource {
    var isWeb: Bool { if case .web = self { true } else { false } }
}

private struct BarButton: View {
    let symbol: String
    var size: CGFloat = 12
    var active = false
    var variable: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol, variableValue: variable)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 26, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle())
    }
}

private struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30)
                .background(Circle().fill(.tint))
                .contentShape(.circle)
        }
        .buttonStyle(HoverButtonStyle(highlight: false))
        .help(isPlaying ? "Duraklat" : "Çal")
    }
}

private struct HoverButtonStyle: ButtonStyle {
    var highlight = true

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, highlight: highlight)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        let highlight: Bool
        @Environment(\.isEnabled) private var isEnabled
        @ViewState private var hovering = false

        var body: some View {
            configuration.label
                .background(Circle().fill(.primary.opacity(highlight && hovering && isEnabled ? 0.1 : 0)))
                .scaleEffect(configuration.isPressed ? 0.85 : hovering && isEnabled ? 1.08 : 1)
                .opacity(isEnabled ? 1 : 0.6)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

private struct Equalizer: View {
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isPlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { bar in
                    let i = Double(bar)
                    let wave = abs(sin(t * (5.3 + i * 1.7) + i) * 0.6 + sin(t * (2.9 + i * 0.8) + i * 2.1) * 0.4)
                    Capsule()
                        .fill(.tint)
                        .frame(width: 2.5, height: 14 * (isPlaying ? 0.25 + 0.75 * wave : 0.2))
                }
            }
            .frame(width: 17, height: 14, alignment: .bottom)
        }
        .opacity(isPlaying ? 1 : 0.5)
    }
}

private struct ProgressScrubber: View {
    let now: NowPlaying
    let onSeek: (Double) -> Void
    @ViewState private var hovering = false
    @ViewState private var dragFraction: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !now.isPlaying || dragFraction != nil)) { context in
            let live = now.position(at: context.date)
            let fraction = dragFraction ?? (now.duration > 0 ? min(1, live / now.duration) : 0)
            let active = hovering || dragFraction != nil
            HStack(spacing: 8) {
                Text(Self.format(dragFraction.map { $0 * now.duration } ?? live))
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(.tint).frame(width: width * fraction)
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.3), radius: 1.5)
                            .frame(width: 11, height: 11)
                            .offset(x: width * fraction - 5.5)
                            .scaleEffect(active ? 1 : 0.2)
                            .opacity(active ? 1 : 0)
                    }
                    .frame(height: active ? 6 : 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { dragFraction = min(1, max(0, $0.location.x / width)) }
                            .onEnded {
                                onSeek(min(1, max(0, $0.location.x / width)))
                                dragFraction = nil
                            }
                    )
                }
                .frame(height: 16)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: active)
                Text(Self.format(now.duration))
                    .monospacedDigit()
                    .frame(width: 34, alignment: .leading)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    private static func format(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
