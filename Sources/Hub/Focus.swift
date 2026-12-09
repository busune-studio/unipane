import SwiftUI

// Pomodoro cycle: focus, then a short break (a long one after every fourth focus), then idle until the next start.
@MainActor
final class FocusTimer: ObservableObject {
    enum Phase: Equatable {
        case idle, focus, shortBreak, longBreak

        var isBreak: Bool { self == .shortBreak || self == .longBreak }
        var label: String {
            switch self {
            case .idle: "Focus"
            case .focus: "Focus"
            case .shortBreak: "Short break"
            case .longBreak: "Long break"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var endsAt: Date?
    @Published private(set) var pausedRemaining: TimeInterval?
    @Published private(set) var task: String?
    @Published private(set) var completedToday: Int

    var onPhaseChange: ((_ from: Phase, _ to: Phase) -> Void)?

    private var timer: Timer?
    // A length asked for once (a voice command); the setting is left alone.
    private var focusOverride: TimeInterval?
    // Keeps App Nap from stretching the timer while Hub sits in the background.
    private var activity: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        completedToday = defaults.string(forKey: "focusDay") == Self.today ? defaults.integer(forKey: "focusCount") : 0
    }

    private static var today: String { Date().formatted(.iso8601.year().month().day()) }

    var isFocusing: Bool { phase == .focus && pausedRemaining == nil }
    var isPaused: Bool { pausedRemaining != nil }

    func duration(of phase: Phase) -> TimeInterval {
        let defaults = UserDefaults.standard
        return switch phase {
        case .idle: 0
        case .focus: focusOverride ?? Double(defaults.integer(forKey: SettingsKey.focusMinutes)) * 60
        case .shortBreak: Double(defaults.integer(forKey: SettingsKey.breakMinutes)) * 60
        case .longBreak: Double(defaults.integer(forKey: SettingsKey.breakMinutes)) * 3 * 60
        }
    }

    func remaining(at date: Date) -> TimeInterval {
        pausedRemaining ?? max(0, (endsAt ?? date).timeIntervalSince(date))
    }

    func start(task: String? = nil, minutes: Int? = nil) {
        self.task = task
        focusOverride = minutes.map { Double($0) * 60 }
        begin(.focus)
    }

    func startBreak() { begin(completedToday % 4 == 0 && completedToday > 0 ? .longBreak : .shortBreak) }

    func stop() {
        let old = phase
        timer?.invalidate()
        phase = .idle
        endsAt = nil
        pausedRemaining = nil
        task = nil
        focusOverride = nil
        endActivity()
        if old != .idle { onPhaseChange?(old, .idle) }
    }

    func togglePause() {
        guard phase != .idle else { return }
        if let remaining = pausedRemaining {
            pausedRemaining = nil
            endsAt = Date().addingTimeInterval(remaining)
            schedule()
        } else {
            pausedRemaining = remaining(at: Date())
            timer?.invalidate()
        }
    }

    func skip() {
        guard phase != .idle else { return }
        phaseEnded(counted: false)
    }

    private func begin(_ next: Phase) {
        let old = phase
        if next != .focus { focusOverride = nil }
        phase = next
        pausedRemaining = nil
        endsAt = Date().addingTimeInterval(duration(of: next))
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Focus timer")
        }
        schedule()
        onPhaseChange?(old, next)
    }

    private func schedule() {
        timer?.invalidate()
        guard let endsAt else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(0.1, endsAt.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.phaseEnded(counted: true) }
        }
        timer?.tolerance = 0.5
    }

    private func phaseEnded(counted: Bool) {
        switch phase {
        case .focus:
            if counted {
                let defaults = UserDefaults.standard
                if defaults.string(forKey: "focusDay") != Self.today { completedToday = 0 }
                completedToday += 1
                defaults.set(Self.today, forKey: "focusDay")
                defaults.set(completedToday, forKey: "focusCount")
            }
            startBreak()
        case .shortBreak, .longBreak:
            let old = phase
            timer?.invalidate()
            phase = .idle
            endsAt = nil
            pausedRemaining = nil
            endActivity()
            onPhaseChange?(old, .idle)
        case .idle:
            break
        }
    }

    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}

struct FocusControl: View {
    @ObservedObject var focus: FocusTimer

    private var color: Color { focus.phase.isBreak ? .green : .accentColor }

    var body: some View {
        Group {
            if focus.phase == .idle { idle } else { running }
        }
        .padding(.top, 6)
        .animation(.spring(duration: 0.35), value: focus.phase)
    }

    private var idle: some View {
        Button { focus.start() } label: {
            HStack(spacing: 6) {
                Image(systemName: "timer").font(.system(size: 13, weight: .semibold))
                Text("Focus").font(.system(size: 12, weight: .semibold))
                if focus.completedToday > 0 {
                    Text("\(focus.completedToday)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(.tint.opacity(0.2)))
                }
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.1)))
            .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle(highlight: false))
        .help("Start a \(Int(focus.duration(of: .focus) / 60)) minute focus session")
        .contextMenu {
            Button("Start focus") { focus.start() }
            Button("Start break") { focus.startBreak() }
        }
    }

    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = focus.remaining(at: context.date)
            let total = max(1, focus.duration(of: focus.phase))
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: 1 - remaining / total)
                        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: focus.phase.isBreak ? "cup.and.saucer.fill" : "brain.head.profile")
                        .font(.system(size: 11))
                        .foregroundStyle(color)
                        .symbolEffect(.pulse, isActive: focus.isPaused)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.format(remaining))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.default, value: Int(remaining))
                    HStack(spacing: 4) {
                        Text(focus.isPaused ? "Paused" : focus.phase == .focus ? (focus.task ?? "Focus") : focus.phase.label)
                            .lineLimit(1)
                        if focus.phase == .focus {
                            HStack(spacing: 2) {
                                ForEach(0..<4, id: \.self) { index in
                                    Circle().fill(index < focus.completedToday % 4 ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary))
                                        .frame(width: 4, height: 4)
                                }
                            }
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
                .frame(width: 120, alignment: .leading)

                HStack(spacing: 0) {
                    BarButton(symbol: focus.isPaused ? "play.fill" : "pause.fill", size: 11) { focus.togglePause() }
                        .help(focus.isPaused ? "Resume" : "Pause")
                    BarButton(symbol: "forward.end.fill", size: 11) { focus.skip() }
                        .help(focus.phase == .focus ? "End focus and take a break" : "Skip break")
                    BarButton(symbol: "stop.fill", size: 11) { focus.stop() }
                        .help("Stop")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.14)))
        }
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
