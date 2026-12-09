import SwiftUI
import UniformTypeIdentifiers

struct PlanTask: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var created = Date()
    var doneAt: Date?
    var due: Date?

    var isDone: Bool { doneAt != nil }
    var isOverdue: Bool { !isDone && (due ?? .distantFuture) < Date() }

    // "14:00 Report", "Report 14.30": a time at either end becomes today's reminder and leaves the title.
    static func splitTime(_ text: String) -> (title: String, due: Date?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [(#"^(\d{1,2})[:.](\d{2})\s+(.+)$"#, 1, 2, 3), (#"^(.+?)\s+(\d{1,2})[:.](\d{2})$"#, 2, 3, 1)]
        for (pattern, hourGroup, minuteGroup, titleGroup) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let hourRange = Range(match.range(at: hourGroup), in: trimmed),
                  let minuteRange = Range(match.range(at: minuteGroup), in: trimmed),
                  let titleRange = Range(match.range(at: titleGroup), in: trimmed),
                  let hour = Int(trimmed[hourRange]), let minute = Int(trimmed[minuteRange]),
                  hour < 24, minute < 60,
                  let due = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) else { continue }
            return (String(trimmed[titleRange]), due)
        }
        return (trimmed, nil)
    }
}

// Today's tasks and a scratch note, kept in planner.json next to apps.json.
// Unfinished tasks roll over to the next day; finished ones drop off once their day is over.
@MainActor
final class Planner: ObservableObject {
    @Published private(set) var tasks: [PlanTask] = [] { didSet { onTasksChanged?(tasks) } }
    // Set when the panel opened by itself at the start of the day; shows the greeting until the panel closes.
    @Published var morning = false
    var onTasksChanged: (([PlanTask]) -> Void)?
    @Published var note = "" { didSet { scheduleSave() } }
    @Published var focusRequest = 0

    private let file: URL
    private var saveWork: DispatchWorkItem?

    private struct Stored: Codable {
        var tasks: [PlanTask]
        var note: String
        var shelf: [URL]?
    }

    // Files kept at hand in the panel. They stay where they are; the shelf only remembers them.
    @Published private(set) var shelf: [URL] = []
    private let shelfFolder: URL

    init(directory: URL) {
        file = directory.appendingPathComponent("planner.json")
        shelfFolder = directory.appendingPathComponent("shelf", isDirectory: true)
        if let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            tasks = stored.tasks.filter { ($0.doneAt ?? .distantFuture) > cutoff }
            note = stored.note
            shelf = (stored.shelf ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    var open: [PlanTask] { tasks.filter { !$0.isDone } }
    var doneToday: [PlanTask] {
        tasks.filter { $0.doneAt.map(Calendar.current.isDateInToday) ?? false }.sorted { $0.doneAt! < $1.doneAt! }
    }

    func add(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let (title, due) = PlanTask.splitTime(trimmed)
        tasks.append(PlanTask(title: title, due: due))
        scheduleSave()
    }

    func add(title: String, due: Date?) {
        tasks.append(PlanTask(title: title, due: due))
        scheduleSave()
    }

    func applyTime(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let (title, due) = PlanTask.splitTime(tasks[index].title)
        guard let due else { return }
        tasks[index].title = title
        tasks[index].due = due
        scheduleSave()
    }

    func clearTime(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].due = nil
        scheduleSave()
    }

    func complete(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }), !tasks[index].isDone else { return }
        tasks[index].doneAt = Date()
        scheduleSave()
    }

    func snooze(_ id: UUID, minutes: Int) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].due = Date().addingTimeInterval(Double(minutes) * 60)
        scheduleSave()
    }

    func toggle(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].doneAt = tasks[index].isDone ? nil : Date()
        scheduleSave()
    }

    func rename(_ id: UUID, to title: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].title = title
        scheduleSave()
    }

    func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        scheduleSave()
    }

    func addToShelf(_ urls: [URL]) {
        let fresh = urls.filter { !shelf.contains($0) }
        guard !fresh.isEmpty else { return }
        shelf = fresh.reversed() + shelf
        scheduleSave()
    }

    func removeFromShelf(_ url: URL) {
        shelf.removeAll { $0 == url }
        scheduleSave()
    }

    func clearShelf() {
        shelf = []
        scheduleSave()
    }

    // Images dragged out of web pages arrive as data, not files; they are saved next to planner.json.
    func addImageToShelf(_ image: NSImage) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        let url = DownloadCenter.unique(shelfFolder.appendingPathComponent("Image \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "."))).png"))
        guard (try? png.write(to: url)) != nil else { return }
        addToShelf([url])
    }

    func moveOpen(from source: IndexSet, to destination: Int) {
        var reordered = open
        reordered.move(fromOffsets: source, toOffset: destination)
        tasks = reordered + tasks.filter(\.isDone)
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let data = try? JSONEncoder().encode(Stored(tasks: self.tasks, note: self.note, shelf: self.shelf)) else { return }
            try? data.write(to: self.file, options: .atomic)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

struct PlannerPanel: View {
    @ObservedObject var planner: Planner
    @EnvironmentObject private var model: HubModel
    @ViewState private var draft = ""
    @FocusState private var addFocused: Bool

    var body: some View {
        VSplitView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if planner.morning { greeting }
                addField
                taskList
            }
            .padding([.horizontal, .top], 14)
            .frame(minHeight: 220, maxHeight: .infinity, alignment: .top)

            noteSection
                .frame(minHeight: 110, idealHeight: 220, maxHeight: .infinity)
        }
        .onChange(of: planner.focusRequest) { addFocused = true }
        .onExitCommand { model.closePlanner() }
    }

    private var header: some View {
        let total = planner.open.count + planner.doneToday.count
        let done = planner.doneToday.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today").font(.system(size: 17, weight: .semibold))
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if total > 0 {
                    Text("\(done)/\(total)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                }
                Button { model.closePlanner() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close (⌥N)")
            }
            if total > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(.tint).frame(width: geo.size.width * CGFloat(done) / CGFloat(total))
                    }
                }
                .frame(height: 4)
                .animation(.spring(duration: 0.4), value: done)
            }
        }
    }

    private var greeting: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let hello = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let carried = planner.open.filter { !Calendar.current.isDateInToday($0.created) }.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(hello).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { withAnimation { planner.morning = false } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Text(carried == 0 ? "Plan your day." : "Plan your day. \(carried) unfinished \(carried == 1 ? "task" : "tasks") carried over.")
                .font(.system(size: 12))
            Text("Add a time like 14:00 to get a reminder.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.12)))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
            TextField("Add a task, e.g. 14:00 Report", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($addFocused)
                .onSubmit {
                    withAnimation(.spring(duration: 0.3)) { planner.add(draft) }
                    draft = ""
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.05)))
    }

    @ViewBuilder
    private var taskList: some View {
        if planner.open.isEmpty && planner.doneToday.isEmpty {
            Text("Nothing planned yet. What's on for today?")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(planner.open) { task in TaskRow(task: task, planner: planner) }
                    .onMove { planner.moveOpen(from: $0, to: $1) }
                ForEach(planner.doneToday) { task in TaskRow(task: task, planner: planner) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 26)
        }
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShelfView(planner: planner)
                .padding(.bottom, 6)
            Text("Note").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                if planner.note.isEmpty {
                    Text("Jot something down…").font(.system(size: 13)).foregroundStyle(.tertiary).padding(.leading, 5)
                }
                TextEditor(text: $planner.note)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
            }
        }
        .padding(14)
    }
}

private struct TaskRow: View {
    let task: PlanTask
    @ObservedObject var planner: Planner
    @EnvironmentObject private var model: HubModel
    @ViewState private var hovering = false

    private var carriedOver: String? {
        guard !task.isDone, !Calendar.current.isDateInToday(task.created) else { return nil }
        return "From " + task.created.formatted(.dateTime.weekday(.abbreviated))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { withAnimation(.spring(duration: 0.35)) { planner.toggle(task.id) } } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(task.isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }

            VStack(alignment: .leading, spacing: 1) {
                TextField("", text: Binding(get: { task.title }, set: { planner.rename(task.id, to: $0) }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                    .onSubmit {
                        if task.title.trimmingCharacters(in: .whitespaces).isEmpty { planner.remove(task.id) } else { planner.applyTime(task.id) }
                    }
                if task.due != nil || carriedOver != nil {
                    HStack(spacing: 6) {
                        if let due = task.due {
                            TimelineView(.everyMinute) { _ in
                                Label(due.formatted(date: .omitted, time: .shortened), systemImage: task.isOverdue ? "bell.badge" : "bell")
                                    .font(.system(size: 10, weight: .medium))
                                    .monospacedDigit()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .foregroundStyle(task.isDone ? AnyShapeStyle(.tertiary) : task.isOverdue ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                                    .background(Capsule().fill(task.isOverdue ? AnyShapeStyle(.red.opacity(0.12)) : AnyShapeStyle(.tint.opacity(0.12))))
                            }
                        }
                        if let carriedOver {
                            Text(carriedOver).font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            Spacer(minLength: 4)
            if !task.isDone {
                Button { model.focus.start(task: task.title) } label: {
                    Image(systemName: "timer").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .opacity(hovering ? 1 : 0)
                .help("Focus on this")
            }
            Button { withAnimation(.spring(duration: 0.3)) { planner.remove(task.id) } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .opacity(hovering ? 1 : 0)
            .help("Delete")
        }
        .padding(.vertical, 3)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
        .onHover { hovering = $0 }
        .contextMenu {
            Button(task.isDone ? "Mark as not done" : "Mark as done") { planner.toggle(task.id) }
            if !task.isDone { Button("Focus on this") { model.focus.start(task: task.title) } }
            if task.due != nil, !task.isDone {
                Button("Remind me in 10 minutes") { planner.snooze(task.id, minutes: 10) }
                Button("Remove time") { planner.clearTime(task.id) }
            }
            Button("Delete", role: .destructive) { planner.remove(task.id) }
        }
    }
}

// The panel lives in its own non-activating window laid over a slot in Hub's window, so it can take the keyboard
// without bringing Hub forward. It is deliberately not a child window: clicking a child orders its parent to the front,
// which covers the native app selected in the middle. Instead it follows the slot and re-raises itself above Hub's window.
@MainActor
final class PlannerHost {
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var panel: NSPanel?
    private weak var parent: NSWindow?
    private var slot: CGRect = .zero
    private var wanted = false
    private var focusWhenShown = false
    private var parentObservers: [NSObjectProtocol] = []
    private var appObserver: NSObjectProtocol?

    var onFocus: (() -> Void)?
    var isKey: Bool { panel?.isKeyWindow ?? false }

    init() {
        appObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.raise() }
        }
    }

    func update(_ frame: CGRect, in window: NSWindow) {
        if parent !== window { observe(window) }
        slot = frame
        if wanted { present() }
    }

    func show(model: HubModel, focus: Bool) {
        wanted = true
        focusWhenShown = focusWhenShown || focus
        if panel == nil { panel = makePanel(model: model) }
        present()
    }

    func hide() {
        wanted = false
        focusWhenShown = false
        slot = .zero
        panel?.orderOut(nil)
    }

    private func observe(_ window: NSWindow) {
        parent = window
        parentObservers.forEach(NotificationCenter.default.removeObserver)
        let center = NotificationCenter.default
        // Hub's window comes to the front when it becomes key or main; put the panel back on top of it.
        parentObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didDeminiaturizeNotification].map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.raise() }
            }
        }
        parentObservers.append(center.addObserver(forName: NSWindow.willMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
        })
    }

    private func raise() {
        guard wanted, let panel, let parent, parent.isVisible, !parent.isMiniaturized, slot.width > 0 else { return }
        panel.orderFrontRegardless()
    }

    private func present() {
        guard let panel, let parent, parent.isVisible, slot.width > 0, slot.height > 0 else { return }
        panel.setFrame(slot, display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        }
        if focusWhenShown {
            focusWhenShown = false
            panel.makeKey()
            onFocus?()
        }
    }

    private func makePanel(model: HubModel) -> NSPanel {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.fullScreenAuxiliary]
        let root = PlannerPanel(planner: model.planner)
            .background(ThemedCard())
            .clipShape(.rect(cornerRadius: 10))
            .environmentObject(model)
            .modifier(AccentTint())
        panel.contentView = NSHostingView(rootView: AnyView(root))
        return panel
    }
}

private struct ShelfView: View {
    @ObservedObject var planner: Planner
    @ViewState private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Shelf").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if !planner.shelf.isEmpty {
                    Button("Clear") { withAnimation { planner.clearShelf() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            Group {
                if planner.shelf.isEmpty {
                    Text("Drop files here to keep them at hand")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(planner.shelf, id: \.self) { url in ShelfTile(url: url, planner: planner) }
                        }
                        .padding(6)
                    }
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: planner.shelf.isEmpty ? [4, 3] : []))
                    .foregroundStyle(targeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(targeted ? 0.12 : 0))
            }
            .animation(.easeOut(duration: 0.15), value: targeted)
            .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
                for provider in providers {
                    if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            DispatchQueue.main.async { MainActor.assumeIsolated { withAnimation { planner.addToShelf([url]) } } }
                        }
                    } else if provider.canLoadObject(ofClass: NSImage.self) {
                        _ = provider.loadObject(ofClass: NSImage.self) { image, _ in
                            guard let image = image as? NSImage else { return }
                            DispatchQueue.main.async { MainActor.assumeIsolated { withAnimation { planner.addImageToShelf(image) } } }
                        }
                    }
                }
                return true
            }
        }
    }
}

private struct ShelfTile: View {
    let url: URL
    @ObservedObject var planner: Planner
    @ViewState private var hovering = false

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: Self.preview(url))
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 34)
            Text(url.lastPathComponent)
                .font(.system(size: 9))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 52)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.08 : 0)))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { withAnimation { planner.removeFromShelf(url) } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain)
                .offset(x: 3, y: -3)
            }
        }
        .onHover { hovering = $0 }
        .help(url.path)
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Remove from Shelf") { planner.removeFromShelf(url) }
        }
    }

    private static func preview(_ url: URL) -> NSImage {
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           (attributes[.size] as? Int ?? .max) < 20_000_000, let image = NSImage(contentsOf: url) {
            return image
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
