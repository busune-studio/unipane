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

enum MediaCommand {
    case playPause, next, previous
    case seek(Double)
    case volume(Double)

    var appleScript: String {
        switch self {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        case .seek(let seconds): "set player position to \(Int(seconds))"
        case .volume(let value): "set sound volume to \(Int(value.rounded()))"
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
}

// Talks to Spotify and Apple Music over AppleScript (osascript), so it never blocks the main thread and never launches a player that isn't running.
@MainActor
final class MusicController: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    var webPlayers: () -> [(id: UUID, name: String, session: WebSession)] = { [] }

    private var timer: Timer?
    private var polling = false
    private var generation = 0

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
            nowPlaying = states.first(where: \.isPlaying) ?? states.first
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
        send(.seek(seconds))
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
                _ = await Self.run("tell application \"\(app.appName)\" to \(command.appleScript)")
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
                return (player state as string) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (artwork url of t) & linefeed & ((duration of t) / 1000 as string) & linefeed & (player position as string) & linefeed & (sound volume as string)
              end tell
            end if
            """
        case .music:
            script = """
            if application "Music" is running then
              tell application "Music"
                set t to current track
                return (player state as string) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & "" & linefeed & (duration of t as string) & linefeed & (player position as string) & linefeed & (sound volume as string)
              end tell
            end if
            """
        }
        guard let output = await run(script) else { return nil }
        let parts = output.components(separatedBy: "\n")
        guard parts.count >= 7, !parts[1].isEmpty else { return nil }
        let number = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0 }
        return NowPlaying(
            source: .app(source),
            title: parts[1],
            artist: parts[2],
            artworkURL: URL(string: parts[3]),
            duration: number(parts[4]),
            position: number(parts[5]),
            isPlaying: parts[0] == "playing",
            volume: number(parts[6])
        )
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
                        .frame(width: 32, height: 32)
                        .clipShape(.rect(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("\(now.source.displayName) uygulamasını aç")

                VStack(alignment: .leading, spacing: 1) {
                    Text(now.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(now.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 200, alignment: .leading)

                HStack(spacing: 4) {
                    control("backward.fill") { music.previous() }
                    control(now.isPlaying ? "pause.fill" : "play.fill", size: 16) { music.playPause() }
                    control("forward.fill") { music.next() }
                }

                ProgressScrubber(position: now.position, duration: now.duration) { music.seek(to: $0) }
                    .allowsHitTesting(now.canAdjust)

                Image(systemName: "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                Slider(value: Binding(get: { now.volume }, set: { music.setVolume($0) }), in: 0...100)
                    .controlSize(.mini)
                    .frame(width: 90)
                    .disabled(!now.canAdjust)
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
        }
    }

    @ViewBuilder
    private func artwork(_ now: NowPlaying) -> some View {
        if let url = now.artworkURL {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
        } else if case .web(let id, _) = now.source, let icon = model.icons[id] {
            Image(nsImage: icon).resizable()
        } else if case .app(let source) = now.source,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable()
        } else {
            Color.secondary.opacity(0.2)
        }
    }

    private func control(_ symbol: String, size: CGFloat = 12, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct ProgressScrubber: View {
    let position: Double
    let duration: Double
    let onSeek: (Double) -> Void

    private var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }

    var body: some View {
        HStack(spacing: 8) {
            Text(Self.format(position)).monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.tint).frame(width: geo.size.width * fraction)
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture { location in onSeek(location.x / max(geo.size.width, 1)) }
            }
            .frame(height: 16)
            Text(Self.format(duration)).monospacedDigit()
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
    }

    private static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
