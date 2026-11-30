import SwiftUI
import WebKit

// Embedded WebKit drops downloads unless the app takes them: web sessions hand every WKDownload here,
// files land in ~/Downloads, and finished ones are reported (and put on the Today panel's shelf).
@MainActor
final class DownloadCenter: NSObject, ObservableObject, WKDownloadDelegate {
    static let shared = DownloadCenter()

    struct Item: Identifiable {
        let id = UUID()
        var name = "Downloading…"
        var fraction = 0.0
        var file: URL?
        var finished = false
        var failed = false
    }

    @Published private(set) var items: [Item] = []
    var onFinished: ((URL) -> Void)?

    private var ids: [ObjectIdentifier: UUID] = [:]
    private var observations: [UUID: NSKeyValueObservation] = [:]

    func track(_ download: WKDownload) {
        download.delegate = self
        let item = Item()
        items.append(item)
        ids[ObjectIdentifier(download)] = item.id
        let id = item.id
        observations[id] = download.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(id) { $0.fraction = fraction } } }
        }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let url = Self.unique(folder.appendingPathComponent(suggestedFilename.isEmpty ? "Download" : suggestedFilename))
        if let id = ids[ObjectIdentifier(download)] {
            update(id) {
                $0.name = url.lastPathComponent
                $0.file = url
            }
        }
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let id = ids.removeValue(forKey: ObjectIdentifier(download)) else { return }
        observations[id] = nil
        update(id) {
            $0.finished = true
            $0.fraction = 1
        }
        if let file = items.first(where: { $0.id == id })?.file { onFinished?(file) }
        removeLater(id)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let id = ids.removeValue(forKey: ObjectIdentifier(download)) else { return }
        observations[id] = nil
        update(id) { $0.failed = true }
        removeLater(id)
    }

    func dismiss(_ id: UUID) { items.removeAll { $0.id == id } }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    private func removeLater(_ id: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            withAnimation { self?.dismiss(id) }
        }
    }

    // "report.pdf" → "report (1).pdf" when the name is taken, like Safari.
    static func unique(_ url: URL) -> URL {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for index in 1... {
            let name = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !manager.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}

struct DownloadChip: View {
    @ObservedObject var center: DownloadCenter

    var body: some View {
        if let item = center.items.last {
            Button {
                if item.finished, let file = item.file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(.quaternary, lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: item.fraction)
                            .stroke(item.failed ? Color.red : Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.3), value: item.fraction)
                        Image(systemName: item.failed ? "exclamationmark" : item.finished ? "checkmark" : "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(item.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(item.failed ? "Failed" : item.finished ? "Show in Finder" : "\(Int(item.fraction * 100))%")
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 110, alignment: .leading)
                    if center.items.count > 1 {
                        Text("+\(center.items.count - 1)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.06)))
                .contentShape(.rect)
            }
            .buttonStyle(HoverButtonStyle(highlight: false))
            .padding(.top, 6)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}

// Keeps the Mac and its display awake, indefinitely or for a while; Hub's take on Amphetamine / Lungo.
@MainActor
final class KeepAwake: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var until: Date?

    private var activity: NSObjectProtocol?
    private var timer: Timer?

    func toggle() { isOn ? turnOff() : turnOn(minutes: nil) }

    func turnOn(minutes: Int?) {
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated], reason: "Keep awake")
        }
        isOn = true
        timer?.invalidate()
        until = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        if let until {
            timer = Timer.scheduledTimer(withTimeInterval: until.timeIntervalSinceNow, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.turnOff() }
            }
        }
    }

    func turnOff() {
        timer?.invalidate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        isOn = false
        until = nil
    }
}

struct KeepAwakeButton: View {
    @ObservedObject var awake: KeepAwake

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Button { awake.toggle() } label: {
                VStack(spacing: 2) {
                    Image(systemName: awake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                        .font(.system(size: 14, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.pulse, options: .repeating.speed(0.4), isActive: awake.isOn)
                    if let until = awake.until {
                        Text(Self.left(until.timeIntervalSince(context.date)))
                            .font(.system(size: 9, weight: .semibold))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(awake.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 40, height: 50)
                .background(RoundedRectangle(cornerRadius: 10).fill(awake.isOn ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.06))))
                .contentShape(.rect)
            }
            .buttonStyle(HoverButtonStyle(highlight: false))
            .help(awake.isOn ? "Keeping the Mac awake. Click to stop." : "Keep the Mac and display awake (right-click for a time limit)")
            .contextMenu {
                Button("For 30 minutes") { awake.turnOn(minutes: 30) }
                Button("For 1 hour") { awake.turnOn(minutes: 60) }
                Button("For 2 hours") { awake.turnOn(minutes: 120) }
                Button("Until turned off") { awake.turnOn(minutes: nil) }
                if awake.isOn {
                    Divider()
                    Button("Turn off") { awake.turnOff() }
                }
            }
        }
        .padding(.top, 6)
    }

    private static func left(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h\(minutes % 60 > 0 ? "\(minutes % 60)" : "")" : "\(minutes)m"
    }
}
