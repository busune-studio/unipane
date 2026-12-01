import SwiftUI

// Hub in the macOS menu bar: an icon that turns into the focus countdown while a session runs, and a small panel
// with the day at a glance and quick controls, reachable while any app is in front.
// The label is plain text driven by a once-a-second timer: a TimelineView in a MenuBarExtra label makes the status
// item re-render itself in a loop and hangs the main thread.
struct MenuBarLabel: View {
    @ObservedObject var focus: FocusTimer
    @StateObject private var clock = MenuBarCountdown()

    var body: some View {
        Group {
            if focus.phase == .idle {
                Image(systemName: "sidebar.left")
            } else {
                let seconds = Int(focus.remaining(at: clock.now).rounded(.up))
                HStack(spacing: 3) {
                    Image(systemName: focus.phase.isBreak ? "cup.and.saucer.fill" : "brain.head.profile")
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
                }
            }
        }
        .onAppear { clock.run(focus.phase != .idle) }
        .onChange(of: focus.phase) { _, phase in clock.run(phase != .idle) }
    }
}

final class MenuBarCountdown: ObservableObject {
    @Published private(set) var now = Date()
    private var timer: Timer?

    func run(_ on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        now = Date()
        guard on else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        timer?.tolerance = 0.2
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject private var model: HubModel
    @ObservedObject var focus: FocusTimer
    @ObservedObject var music: MusicController
    @ObservedObject var planner: Planner
    @ObservedObject var awake: KeepAwake

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            focusRow
            if let now = music.nowPlaying { musicRow(now) }
            tasks
            Divider()
            toggles
            apps
            Divider()
            HStack {
                SettingsLink { Text("Settings…") }.buttonStyle(.plain)
                Spacer()
                Button("Quit Unipane") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 300)
        .modifier(AccentTint())
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let next = planner.open.compactMap { task in task.due.map { (task, $0) } }
                .filter { $0.1 > context.date }.min { $0.1 < $1.1 }
            VStack(alignment: .leading, spacing: 2) {
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: 14, weight: .semibold))
                if let (task, due) = next {
                    Label("\(due.formatted(date: .omitted, time: .shortened)) · \(task.title)", systemImage: "bell.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tint)
                        .lineLimit(1)
                } else {
                    Text("No more reminders today").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var focusRow: some View {
        if focus.phase == .idle {
            Button { focus.start() } label: {
                Label("Start a \(Int(focus.duration(of: .focus) / 60)) minute focus", systemImage: "timer")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = Int(focus.remaining(at: context.date).rounded(.up))
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(focus.isPaused ? "Paused" : focus.phase == .focus ? (focus.task ?? "Focus") : focus.phase.label)
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    iconButton(focus.isPaused ? "play.fill" : "pause.fill") { focus.togglePause() }
                    iconButton("forward.end.fill") { focus.skip() }
                    iconButton("stop.fill") { focus.stop() }
                }
            }
        }
    }

    private func musicRow(_ now: NowPlaying) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(now.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(now.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            iconButton("backward.fill") { music.previous() }
            iconButton(now.isPlaying ? "pause.fill" : "play.fill") { music.playPause() }
            iconButton("forward.fill") { music.next() }
        }
    }

    @ViewBuilder
    private var tasks: some View {
        let open = Array(planner.open.prefix(4))
        if !open.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Today").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(open) { task in
                    Button { withAnimation { planner.toggle(task.id) } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "circle").foregroundStyle(.secondary)
                            Text(task.title).lineLimit(1)
                            Spacer()
                            if let due = task.due {
                                Text(due.formatted(date: .omitted, time: .shortened)).font(.system(size: 10))
                                    .foregroundStyle(task.isOverdue ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                            }
                        }
                        .font(.system(size: 12))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if planner.open.count > open.count {
                    Text("+\(planner.open.count - open.count) more").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var toggles: some View {
        HStack(spacing: 8) {
            toggle("Today", symbol: "checklist", on: model.showingPlanner) { model.togglePlanner() }
            toggle("Awake", symbol: awake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer", on: awake.isOn) { awake.toggle() }
            toggle("iPhone", symbol: "iphone", on: model.showingPhone) { model.togglePhone() }
            toggle("TV", symbol: "tv", on: model.tvShowing) { model.toggleTV() }
        }
    }

    private var apps: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 8) {
            ForEach(model.apps) { app in
                Button { model.bringForward(app.id) } label: {
                    AppIcon(app: app, image: model.icons[app.id])
                        .frame(width: 26, height: 26)
                        .overlay(alignment: .topTrailing) {
                            if let badge = model.badges[app.id], !model.badgesHidden {
                                Circle().fill(.red).frame(width: 7, height: 7).help(badge)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(app.name)
            }
        }
    }

    private func toggle(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                Text(title).font(.system(size: 10))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func iconButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
