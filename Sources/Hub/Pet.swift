import AppKit
import Combine
import SwiftUI

enum PetFigure: String, CaseIterable, Identifiable {
    case cat, dog, panda, chick, hayko

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    // A 4 × 2 pose sheet in the app bundle, laid out like the ones made for the pets folder.
    var sheet: URL? { Bundle.main.url(forResource: label, withExtension: "png", subdirectory: "Pets") }
    // A second 4 × 3 sheet with the newer poses (four-frame walk, listening, talking…); optional.
    var extraSheet: URL? { Bundle.main.url(forResource: "\(label)-2", withExtension: "png", subdirectory: "Pets") }
    // A short sound played when the pet starts listening: Pets/<Name>.wav, .m4a, .mp3, .aiff or .caf; optional.
    var sound: URL? {
        ["wav", "m4a", "mp3", "aiff", "caf"].lazy.compactMap { Bundle.main.url(forResource: label, withExtension: $0, subdirectory: "Pets") }.first
    }
}

enum PetSize: String, CaseIterable {
    case small, medium, large

    var label: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
    var points: CGFloat {
        switch self {
        case .small: 56
        case .medium: 72
        case .large: 96
        }
    }
}

enum PetActivity: String, CaseIterable {
    case calm, normal, lively

    var label: String {
        switch self {
        case .calm: "Calm"
        case .normal: "Normal"
        case .lively: "Lively"
        }
    }
    // Seconds between decisions.
    var pause: ClosedRange<Double> {
        switch self {
        case .calm: 20...60
        case .normal: 8...28
        case .lively: 3...12
        }
    }
}

enum PetPose: Equatable { case idle, walk, jump, fall, held, sleep, work, dance, happy, listen, think, talk, shrug, wave, yawn }
enum PetBadge: Equatable { case heart, notice, sparkle }

struct PetLook: Equatable {
    var figure: PetFigure = .cat
    var pose: PetPose = .idle
    var step = 0
    var facingLeft = false
    var blink = false
    var breathe = false
    var hungry = false
    var badge: PetBadge?
}

// A small creature that wanders the desktop on its own and lives off Hub's day: finished tasks and focus sessions
// feed it, it works quietly during focus, dances when music starts, naps when the Mac is idle and perks up at new
// messages. It walks along the bottom of the screen and jumps onto the top edges of windows.
// Timers run only while it moves; standing still it costs a blink every few seconds.
@MainActor
final class PetController: ObservableObject {
    @Published private(set) var look = PetLook()

    private struct Prefs: Equatable {
        var on, climb, focusStill, sleeps, bubbles: Bool
        var figure: PetFigure
        var size: PetSize
        var activity: PetActivity
        var name: String

        static func read() -> Prefs {
            let d = UserDefaults.standard
            return Prefs(on: d.bool(forKey: SettingsKey.petOn), climb: d.bool(forKey: SettingsKey.petClimb),
                         focusStill: d.bool(forKey: SettingsKey.petFocusStill), sleeps: d.bool(forKey: SettingsKey.petSleeps),
                         bubbles: d.bool(forKey: SettingsKey.petBubbles),
                         figure: PetFigure(rawValue: d.string(forKey: SettingsKey.petFigure) ?? "") ?? .cat,
                         size: PetSize(rawValue: d.string(forKey: SettingsKey.petSize) ?? "") ?? .medium,
                         activity: PetActivity(rawValue: d.string(forKey: SettingsKey.petActivity) ?? "") ?? .normal,
                         name: d.string(forKey: SettingsKey.petName) ?? "Mochi")
        }
    }

    private enum Surface: Equatable {
        case ground, air
        case perch(window: CGWindowID, minX: CGFloat, maxX: CGFloat, top: CGFloat)
    }

    private enum Motion {
        case walk(to: CGFloat)
        case hop(from: CGPoint, to: CGPoint, height: CGFloat, duration: Double, start: CFTimeInterval, then: Surface)
        case fall(velocity: CGFloat)
    }

    private weak var model: HubModel?
    private var prefs = Prefs.read()
    private var panel: NSPanel?
    private var bubble: NSPanel?
    private var feet = CGPoint.zero
    private var surface: Surface = .ground { didSet { if surface != oldValue { watchPerch() } } }
    private var motion: Motion?
    private var motionTimer: Timer?
    private var lastTick: CFTimeInterval = 0
    private var walked: CGFloat = 0
    private var grab: CGPoint?
    private var napping = false
    private var sleptAt: Date?
    private var danceUntil = Date.distantPast
    private var lastHungerTalk = Date.distantPast
    private var doneToday = 0
    private var focusDone = 0
    private var decideTimer: Timer?
    private var blinkTimer: Timer?
    private var danceTimer: Timer?
    private var badgeTimer: Timer?
    private var bubbleTimer: Timer?
    private var perchTimer: Timer?
    private var snoozeTimer: Timer?
    private var breathTimer: Timer?
    private var gestureTimer: Timer?
    private var talkTimer: Timer?
    // Set while the pet is listening to or thinking about a voice command; it stays in that pose.
    private var voiceHold: PetPose?
    private var subscriptions: Set<AnyCancellable> = []

    private var side: CGFloat { prefs.size.points }

    func attach(_ model: HubModel) {
        self.model = model
        doneToday = model.planner.doneToday.count
        focusDone = model.focus.completedToday
        model.planner.$tasks
            .map { $0.filter { $0.doneAt.map(Calendar.current.isDateInToday) ?? false }.count }
            .removeDuplicates().dropFirst()
            .sink { [weak self] count in self?.tasksDone(count) }
            .store(in: &subscriptions)
        model.focus.$completedToday.removeDuplicates().dropFirst()
            .sink { [weak self] count in self?.focusCount(count) }
            .store(in: &subscriptions)
        model.focus.$phase.removeDuplicates().dropFirst()
            .sink { [weak self] phase in self?.focusChanged(phase) }
            .store(in: &subscriptions)
        model.music.$nowPlaying.map { $0?.isPlaying == true ? $0?.title : nil }.removeDuplicates().dropFirst()
            .sink { [weak self] title in if title != nil { self?.dance(seconds: 8) } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyPrefs() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.settle() }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.settle() }
            .store(in: &subscriptions)
        applyPrefs(force: true)
    }

    private func applyPrefs(force: Bool = false) {
        let fresh = Prefs.read()
        guard force || fresh != prefs else { return }
        let old = prefs
        prefs = fresh
        look.figure = fresh.figure
        guard fresh.on, snoozeTimer == nil else { return tearDown() }
        if panel == nil {
            build()
            return
        }
        if old.size != fresh.size {
            panel?.setContentSize(NSSize(width: side, height: side))
            place()
        }
        if old.climb && !fresh.climb { settle() }
    }

    private func build() {
        let panel = PetPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = PetHostingView(rootView: PetView(pet: self))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        feet = CGPoint(x: .random(in: area.minX + side...max(area.minX + side, area.maxX - side)),
                       y: area.minY)
        surface = .ground
        place()
        panel.orderFrontRegardless()
        updateHunger()
        scheduleBlink()
        startBreathing()
        decide(after: 3)
    }

    private func tearDown() {
        for timer in [motionTimer, decideTimer, blinkTimer, danceTimer, badgeTimer, bubbleTimer, perchTimer, breathTimer, gestureTimer, talkTimer] {
            timer?.invalidate()
        }
        motionTimer = nil; decideTimer = nil; blinkTimer = nil; danceTimer = nil; badgeTimer = nil; bubbleTimer = nil; perchTimer = nil
        breathTimer = nil; gestureTimer = nil; talkTimer = nil
        motion = nil
        panel?.orderOut(nil)
        bubble?.orderOut(nil)
        panel = nil
        bubble = nil
    }

    // Hidden for an hour from the menu; comes back by itself.
    func snooze() {
        tearDown()
        snoozeTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.snoozeTimer = nil
                self?.applyPrefs(force: true)
            }
        }
    }

    func hide() { UserDefaults.standard.set(false, forKey: SettingsKey.petOn) }

    private var screen: NSScreen {
        NSScreen.screens.first { $0.frame.insetBy(dx: -2, dy: -2).contains(feet) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
    private var area: NSRect { screen.visibleFrame }

    private func place() {
        panel?.setFrameOrigin(NSPoint(x: (feet.x - side / 2).rounded(), y: feet.y.rounded()))
        placeBubble()
    }

    // Back on solid ground after the screen layout changed or the figure switched between walking and flying.
    private func settle() {
        guard panel != nil, grab == nil else { return }
        stopMotion()
        let area = area
        feet.x = min(max(feet.x, area.minX + side / 2), area.maxX - side / 2)
        feet.y = area.minY
        surface = .ground
        setPose(.idle)
        place()
    }


    private func start(_ next: Motion) {
        motion = next
        lastTick = CACurrentMediaTime()
        guard motionTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        motionTimer = timer
    }

    private func stopMotion() {
        motion = nil
        motionTimer?.invalidate()
        motionTimer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, now - lastTick)
        lastTick = now
        guard let motion else { return stopMotion() }
        switch motion {
        case .walk(let target):
            let distance = side * 0.9 * dt
            if abs(target - feet.x) <= distance {
                feet.x = target
                place()
                return arrived()
            }
            feet.x += target > feet.x ? distance : -distance
            walked += distance
            let frame = Int(walked / (side * 0.12)) % 4
            if look.step != frame { look.step = frame }
            place()
        case .hop(let from, let to, let height, let duration, let begin, let then):
            let t = min(1, (now - begin) / duration)
            feet.x = from.x + (to.x - from.x) * t
            feet.y = from.y + (to.y - from.y) * t + height * 4 * t * (1 - t)
            place()
            if t >= 1 {
                surface = then
                arrived()
            }
        case .fall(var velocity):
            velocity -= 2600 * dt
            let next = feet.y + velocity * dt
            let floor = floorBelow(x: feet.x, from: feet.y)
            if next <= floor.y {
                feet.y = floor.y
                surface = floor.surface
                place()
                return landed(fromSpeed: -velocity)
            }
            feet.y = next
            self.motion = .fall(velocity: velocity)
            place()
        }
    }

    private func arrived() {
        stopMotion()
        setPose(voiceHold ?? .idle)
    }

    private func landed(fromSpeed speed: CGFloat) {
        stopMotion()
        setPose(.idle)
        if speed > 1400 { say(["Oof!", "Whoa!", "I'm okay!"].randomElement()!) }
        decide(after: 2)
    }

    // The highest surface under the pet: a window's top edge or the bottom of the screen.
    private func floorBelow(x: CGFloat, from y: CGFloat) -> (y: CGFloat, surface: Surface) {
        var best: (y: CGFloat, surface: Surface) = (area.minY, .ground)
        guard prefs.climb else { return best }
        for perch in perches() where perch.minX <= x && x <= perch.maxX && perch.top <= y + 1 && perch.top > best.y {
            best = (perch.top, .perch(window: perch.id, minX: perch.minX, maxX: perch.maxX, top: perch.top))
        }
        return best
    }

    // Top edges of ordinary windows on the pet's screen that are wide enough to walk on and leave room under the menu bar.
    private func perches() -> [(id: CGWindowID, minX: CGFloat, maxX: CGFloat, top: CGFloat)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let area = area
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  rect.width >= 200, rect.height >= 100 else { return nil }
            let top = primaryTop - rect.minY
            let minX = max(rect.minX, area.minX) + side * 0.3
            let maxX = min(rect.maxX, area.maxX) - side * 0.3
            guard top > area.minY + side, top < area.maxY - side * 0.9, maxX - minX > side else { return nil }
            return (id, minX, maxX, top)
        }
    }

    // While perched, the window is checked twice a second: if it moves, closes or hides, the pet falls off.
    private func watchPerch() {
        perchTimer?.invalidate()
        perchTimer = nil
        guard case .perch = surface else { return }
        perchTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPerch() }
        }
        perchTimer?.tolerance = 0.2
    }

    private func checkPerch() {
        guard case .perch(let id, _, _, let top) = surface, grab == nil else { return }
        let still = perches().first { $0.id == id }
        guard let still, abs(still.top - top) < 1 else {
            stopMotion()
            surface = .ground
            setPose(.fall)
            start(.fall(velocity: 0))
            return
        }
        surface = .perch(window: id, minX: still.minX, maxX: still.maxX, top: still.top)
        if feet.x < still.minX - side * 0.3 || feet.x > still.maxX + side * 0.3 {
            stopMotion()
            surface = .ground
            setPose(.fall)
            start(.fall(velocity: 0))
        }
    }


    private func decide(after delay: Double) {
        decideTimer?.invalidate()
        decideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.decide() }
        }
        decideTimer?.tolerance = 0.5
    }

    private func decide() {
        guard panel != nil else { return }
        guard motion == nil, grab == nil, Date() > danceUntil, voiceHold == nil else { return decide(after: 3) }
        updateHunger()

        if shouldSleep {
            if look.pose != .sleep {
                setPose(.sleep)
                sleptAt = Date()
            }
            return decide(after: 6)
        }
        if look.pose == .sleep {
            let away = sleptAt.map { Date().timeIntervalSince($0) } ?? 0
            sleptAt = nil
            if away > 600 {
                gesture(.yawn, seconds: 1.6) { [weak self] in
                    self?.gesture(.wave, seconds: 1.8)
                    self?.say(["Oh, you're back!", "Hi again!", "Morning!"].randomElement()!)
                }
            } else {
                setPose(.happy)
            }
            return decide(after: 4)
        }
        if prefs.focusStill, model?.focus.phase == .focus {
            setPose(.work)
            return decide(after: 15)
        }
        if look.hungry, Date().timeIntervalSince(lastHungerTalk) > 3600 {
            lastHungerTalk = Date()
            say(["I'm hungry… finish a task?", "A focus session would be tasty.", "Feed me a done task? 🍪"].randomElement()!)
            playSound()
        }

        let pause = Double.random(in: prefs.activity.pause)
        let roll = Double.random(in: 0..<1)
        if case .perch = surface, roll < 0.25 {
            jumpDown()
        } else if prefs.climb, surface == .ground, roll < 0.2, climb() {
        } else if roll < 0.7 {
            wander()
        } else if roll < 0.8 {
            turnAround()
        } else if roll < 0.92 {
            fidget()
        } else {
            setPose(.idle)
        }
        decide(after: pause)
    }

    private var shouldSleep: Bool {
        if napping { return true }
        guard prefs.sleeps else { return false }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let hour = Calendar.current.component(.hour, from: Date())
        return idle > 300 || (hour < 6 && idle > 60)
    }

    private var walkRange: ClosedRange<CGFloat> {
        if case .perch(_, let minX, let maxX, _) = surface { return minX...max(minX, maxX) }
        let area = area
        return (area.minX + side / 2)...max(area.minX + side / 2, area.maxX - side / 2)
    }

    private func wander() {
        let range = walkRange
        var target = CGFloat.random(in: range)
        if abs(target - feet.x) < side { target = min(max(feet.x + (Bool.random() ? 3 : -3) * side, range.lowerBound), range.upperBound) }
        guard abs(target - feet.x) > 4 else { return setPose(.idle) }
        look.facingLeft = target < feet.x
        setPose(.walk)
        start(.walk(to: target))
    }

    private func turnAround() {
        look.facingLeft.toggle()
        setPose(.idle)
    }

    // A short gesture while standing around; late at night it yawns more.
    private func fidget() {
        let hour = Calendar.current.component(.hour, from: Date())
        let late = hour >= 23 || hour < 6
        let pose: PetPose = late && Bool.random() ? .yawn : [.think, .wave, .yawn, .listen, .shrug].randomElement()!
        gesture(pose, seconds: pose == .think ? 2.4 : 1.6)
        // Now and then a sound of its own, at most every 20 minutes and not at night.
        if !late, Double.random(in: 0..<1) < 0.15, Date().timeIntervalSince(lastIdleSound) > 1200 {
            lastIdleSound = Date()
            playSound()
        }
    }

    // Holds a pose for a moment and goes back to standing, unless something else took over meanwhile.
    private func gesture(_ pose: PetPose, seconds: Double, then: (() -> Void)? = nil) {
        guard motion == nil, grab == nil, voiceHold == nil else { return }
        setPose(pose)
        gestureTimer?.invalidate()
        gestureTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.gestureTimer = nil
                if self.look.pose == pose { self.setPose(.idle) }
                then?()
            }
        }
    }

    // Standing still it breathes slowly; the view eases between the two states.
    private func startBreathing() {
        breathTimer?.invalidate()
        breathTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.look.pose == .idle else { return }
                self.look.breathe.toggle()
            }
        }
        breathTimer?.tolerance = 0.3
    }

    private func climb() -> Bool {
        let candidates = perches().filter { $0.top - feet.y < 700 && $0.top > feet.y + side * 0.5 }
        guard let perch = candidates.randomElement() else { return false }
        let x = CGFloat.random(in: perch.minX...max(perch.minX, perch.maxX))
        hop(to: CGPoint(x: x, y: perch.top), then: .perch(window: perch.id, minX: perch.minX, maxX: perch.maxX, top: perch.top))
        return true
    }

    private func jumpDown() {
        let range = walkRange
        let edge = Bool.random() ? range.lowerBound - side * 0.8 : range.upperBound + side * 0.8
        let x = min(max(edge, area.minX + side / 2), area.maxX - side / 2)
        surface = .ground
        let landing = floorBelow(x: x, from: feet.y - 1)
        hop(to: CGPoint(x: x, y: landing.y), then: landing.surface)
    }

    private func hop(to target: CGPoint, then: Surface, height: CGFloat? = nil) {
        look.facingLeft = target.x < feet.x
        let distance = hypot(target.x - feet.x, target.y - feet.y)
        setPose(.jump)
        start(.hop(from: feet, to: target, height: height ?? max(side * 0.6, min(160, distance * 0.35)),
                   duration: 0.45 + Double(distance) / 1400, start: CACurrentMediaTime(), then: then))
    }

    private func setPose(_ pose: PetPose) {
        guard look.pose != pose else { return }
        look.pose = pose
        look.breathe = false
        if pose != .walk && pose != .dance && pose != .talk { look.step = 0 }
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: .random(in: 3...7), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel != nil else { return }
                if self.look.pose != .sleep {
                    self.look.blink = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { self.look.blink = false }
                }
                self.scheduleBlink()
            }
        }
        blinkTimer?.tolerance = 0.5
    }

    private func dance(seconds: Double) {
        guard panel != nil, motion == nil, grab == nil, look.pose != .sleep, look.pose != .work else { return }
        danceUntil = Date().addingTimeInterval(seconds)
        setPose(.dance)
        danceTimer?.invalidate()
        danceTimer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                if Date() > self.danceUntil || self.look.pose != .dance {
                    timer.invalidate()
                    self.danceTimer = nil
                    if self.look.pose == .dance { self.setPose(.idle) }
                    return
                }
                self.look.step = 1 - self.look.step
            }
        }
    }

    private func show(_ badge: PetBadge, for seconds: Double) {
        look.badge = badge
        badgeTimer?.invalidate()
        badgeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.look.badge = nil }
        }
    }


    private func tasksDone(_ count: Int) {
        defer { doneToday = count }
        guard count > doneToday else { return }
        feed(15)
        celebrate()
        say(["Nice one! \(count) done today.", "Yum, thanks! 🎉", "Another one done!", "\(count) today. Keep going!"].randomElement()!)
    }

    private func focusCount(_ count: Int) {
        defer { focusDone = count }
        guard count > focusDone else { return }
        feed(25)
        dance(seconds: 4)
        show(.sparkle, for: 4)
        say("Focus done! Time to stretch ☕")
    }

    private func focusChanged(_ phase: FocusTimer.Phase) {
        guard panel != nil else { return }
        switch phase {
        case .focus:
            if prefs.focusStill { say("Focus time. I'll be quiet 🤫") }
        case .shortBreak, .longBreak:
            if look.pose == .work { setPose(.happy) }
        case .idle:
            if look.pose == .work { setPose(.idle) }
        }
        decide(after: 1.5)
    }

    func notice() {
        guard panel != nil, look.pose != .sleep else { return }
        show(.notice, for: 2.5)
    }

    private func celebrate() {
        guard panel != nil, look.pose != .sleep else { return }
        show(.heart, for: 2.5)
        guard motion == nil, grab == nil else { return }
        let then = surface
        hop(to: feet, then: then, height: side * 0.45)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in if self?.look.pose == .jump { self?.look.pose = .happy } }
    }


    private var fullness: Double {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: SettingsKey.petFullness) as? Double ?? 70
        let at = defaults.double(forKey: SettingsKey.petFedAt)
        guard at > 0 else { return stored }
        return max(0, stored - (Date().timeIntervalSince1970 - at) / 3600 * 4)
    }

    private func feed(_ amount: Double) {
        let value = min(100, fullness + amount)
        UserDefaults.standard.set(value, forKey: SettingsKey.petFullness)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: SettingsKey.petFedAt)
        updateHunger()
        playSound()
    }

    private func updateHunger() {
        let hungry = fullness < 25
        if look.hungry != hungry { look.hungry = hungry }
    }


    func tapped() {
        if voiceHold == .listen { return model?.voice.toggle() ?? () }
        if look.pose == .sleep {
            napping = false
            sleptAt = nil
            setPose(.happy)
            show(.notice, for: 1.2)
            say("Huh? I'm up!")
            return decide(after: 3)
        }
        celebrate()
        say(summary)
    }

    private var summary: String {
        let done = model?.planner.doneToday.count ?? 0
        let focus = model?.focus.completedToday ?? 0
        let mood = switch fullness {
        case 70...: "I'm full 😊"
        case 25..<70: "Could eat a little."
        default: "I'm hungry 🥺"
        }
        var lines = ["\(done) task\(done == 1 ? "" : "s") done, \(focus) focus session\(focus == 1 ? "" : "s"). \(mood)"]
        if let next = model?.planner.open.compactMap({ task in task.due.map { (task, $0) } }).filter({ $0.1 > Date() }).min(by: { $0.1 < $1.1 }) {
            lines.append("Next: \(next.1.formatted(date: .omitted, time: .shortened)) \(next.0.title)")
        }
        return lines.joined(separator: "\n")
    }

    func listenFromMenu() { model?.voice.toggle() }

    func treat() {
        feed(8)
        celebrate()
        say(["Yum! 🍪", "Thank you!", "Crunchy!"].randomElement()!)
    }

    var isNapping: Bool { look.pose == .sleep }

    func toggleNap() {
        if look.pose == .sleep {
            tapped()
        } else {
            napping = true
            stopMotion()
            setPose(.sleep)
            decide(after: 6)
        }
    }

    func dragChanged() {
        let mouse = NSEvent.mouseLocation
        if grab == nil {
            grab = CGPoint(x: mouse.x - feet.x, y: mouse.y - feet.y)
            stopMotion()
            danceUntil = .distantPast
            napping = false
            surface = .air
            setPose(.held)
        }
        guard let grab else { return }
        feet = CGPoint(x: mouse.x - grab.x, y: mouse.y - grab.y)
        place()
    }

    func dragEnded() {
        grab = nil
        setPose(.fall)
        start(.fall(velocity: 0))
    }


    func voiceListening() {
        playSound()
        if case .walk = motion { stopMotion() }
        napping = false
        voiceHold = .listen
        gestureTimer?.invalidate()
        if motion == nil { setPose(.listen) }
        say("Dinliyorum…", always: true)
    }

    private var currentSound: NSSound?
    private var lastIdleSound = Date.distantPast

    // The figure's own sound, or a system one if it has none; off with the Sounds setting.
    private func playSound() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.petSounds), panel != nil else { return }
        let sound = look.figure.sound.flatMap { NSSound(contentsOf: $0, byReference: true) } ?? NSSound(named: "Pop")
        currentSound?.stop()
        currentSound = sound
        sound?.play()
    }

    func voiceHeard(_ text: String) { say(text, always: true) }

    func voiceThinking() {
        voiceHold = .think
        if motion == nil { setPose(.think) }
    }

    func voiceReply(_ text: String) {
        voiceHold = nil
        if motion == nil, grab == nil { setPose(.idle) }
        if !text.isEmpty { say(text, always: true) }
        decide(after: 4)
    }

    private func say(_ text: String, always: Bool = false) {
        guard prefs.bubbles || always, panel != nil else { return }
        let host = NSHostingView(rootView: PetBubble(text: text))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        if bubble == nil {
            let panel = PetPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            bubble = panel
        }
        bubble?.contentView = host
        bubble?.setContentSize(size)
        placeBubble()
        bubble?.orderFrontRegardless()
        mouth(seconds: min(2.4, 0.6 + Double(text.count) * 0.04))
        bubbleTimer?.invalidate()
        bubbleTimer = Timer.scheduledTimer(withTimeInterval: 2.5 + Double(text.count) * 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.bubble?.orderOut(nil) }
        }
    }

    // Moves its mouth while a bubble appears, if it is just standing there.
    private func mouth(seconds: Double) {
        guard look.pose == .idle || look.pose == .talk, motion == nil, grab == nil else { return }
        setPose(.talk)
        let until = Date().addingTimeInterval(seconds)
        talkTimer?.invalidate()
        talkTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.look.pose == .talk, Date() < until else {
                    timer.invalidate()
                    if self?.look.pose == .talk { self?.setPose(.idle) }
                    return
                }
                self.look.step = 1 - self.look.step
            }
        }
    }

    private func placeBubble() {
        guard let bubble, bubble.isVisible || bubbleTimer?.isValid == true else { return }
        let size = bubble.frame.size
        let screen = screen.frame
        var origin = NSPoint(x: feet.x - size.width / 2, y: feet.y + side * 0.92)
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        if origin.y + size.height > screen.maxY { origin.y = feet.y - size.height - 4 }
        bubble.setFrameOrigin(origin)
    }
}

private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// The first click on the pet should act even though its panel is never key.
private final class PetHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct PetView: View {
    @ObservedObject var pet: PetController
    @AppStorage(SettingsKey.petFigure) private var figure = PetFigure.cat.rawValue

    var body: some View {
        PetFigureView(look: pet.look)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 2).onChanged { _ in pet.dragChanged() }.onEnded { _ in pet.dragEnded() })
            .onTapGesture { pet.tapped() }
            .contextMenu {
                if UserDefaults.standard.bool(forKey: SettingsKey.voice) {
                    Button("Talk to me (⌥V)") { pet.listenFromMenu() }
                }
                Button("Give a treat 🍪") { pet.treat() }
                Button(pet.isNapping ? "Wake up" : "Take a nap") { pet.toggleNap() }
                Picker("Figure", selection: $figure) {
                    ForEach(PetFigure.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Divider()
                Button("Hide for an hour") { pet.snooze() }
                Button("Hide pet") { pet.hide() }
                SettingsLink { Text("Pet settings…") }
            }
    }
}

private struct PetBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundStyle(Color(hex: 0x2B2B33))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 11).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            .fixedSize()
            .padding(4)
    }
}


// Every figure is a pose sheet; the dance sways the current pose.
struct PetFigureView: View {
    let look: PetLook

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width, geo.size.height) / 100
            figure
                // Breathing is a slight stretch rather than a frame swap, so it matches the blink frame drawn with idle.
                .scaleEffect(x: 1, y: look.breathe ? 1.025 : 1, anchor: .bottom)
                .animation(.easeInOut(duration: 1.4), value: look.breathe)
                .rotationEffect(.degrees(look.pose == .dance ? (look.step == 0 ? -8 : 8) : 0), anchor: .bottom)
                .offset(y: look.pose == .dance && look.step == 1 ? -4 * scale : 0)
                .scaleEffect(x: look.facingLeft ? -1 : 1)
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay(alignment: .topTrailing) { badge(scale) }
        }
    }

    @ViewBuilder
    private var figure: some View {
        if let pack = PetPacks.pack(look.figure) {
            PackFigure(look: look, pack: pack)
        }
    }

    @ViewBuilder
    private func badge(_ scale: CGFloat) -> some View {
        let symbol: (String, Color)? = switch (look.pose, look.badge) {
        case (_, .heart): ("heart.fill", Color(hex: 0xFF5C8A))
        case (_, .sparkle): ("sparkles", Color(hex: 0xFFC233))
        case (.dance, _): ("music.note", Color(hex: 0x9B7BFF))
        default: nil
        }
        if let symbol {
            Image(systemName: symbol.0)
                .font(.system(size: 18 * scale, weight: .bold))
                .foregroundStyle(symbol.1)
                .offset(x: -2 * scale, y: 2 * scale)
        }
    }
}

struct PetSettings: View {
    @AppStorage(SettingsKey.petOn) private var on = true
    @AppStorage(SettingsKey.petName) private var name = "Mochi"
    @AppStorage(SettingsKey.petFigure) private var figure = PetFigure.cat.rawValue
    @AppStorage(SettingsKey.petSize) private var size = PetSize.medium.rawValue
    @AppStorage(SettingsKey.petActivity) private var activity = PetActivity.normal.rawValue
    @AppStorage(SettingsKey.petClimb) private var climb = true
    @AppStorage(SettingsKey.petFocusStill) private var focusStill = true
    @AppStorage(SettingsKey.petSleeps) private var sleeps = true
    @AppStorage(SettingsKey.petBubbles) private var bubbles = true
    @AppStorage(SettingsKey.petSounds) private var sounds = true
    @AppStorage(SettingsKey.voice) private var voice = true
    @EnvironmentObject private var model: HubModel

    private var choices: [(tag: String, label: String, look: PetLook)] {
        PetFigure.allCases.map { ($0.rawValue, $0.label, PetLook(figure: $0)) }
    }

    var body: some View {
        Form {
            Section { PaneHeader(pane: .pet, subtitle: "A little companion that wanders your screen and lives off your day.") }
            Section {
                Toggle("Show the pet", isOn: $on)
                TextField("Name", text: $name)
            }
            Section("Look") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: PetFigure.allCases.count), spacing: 10) {
                    ForEach(choices, id: \.tag) { item in
                        Button { figure = item.tag } label: {
                            VStack(spacing: 4) {
                                PetFigureView(look: item.look)
                                    .frame(width: 60, height: 60)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(figure == item.tag ? Color.accentColor : .clear, lineWidth: 2))
                                Text(item.label).font(.system(size: 11, weight: figure == item.tag ? .semibold : .regular)).lineLimit(1)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Picker("Size", selection: $size) {
                    ForEach(PetSize.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            .disabled(!on)
            Section("Behavior") {
                Picker("Activity", selection: $activity) {
                    ForEach(PetActivity.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle("Climb onto windows", isOn: $climb)
                Toggle("Sit still and work while you focus", isOn: $focusStill)
                Toggle("Nap when you step away", isOn: $sleeps)
                Toggle("Speech bubbles", isOn: $bubbles)
                Toggle("Sounds", isOn: $sounds)
                Toggle("Voice commands (⌥V, in Turkish)", isOn: $voice)
                    .onChange(of: voice) { model.switcher.applySettings() }
                Note("Finished tasks and focus sessions feed it; on idle days it gets hungry. It dances when a song starts and perks up at new messages. Drag it anywhere, click it for your day, right-click for more.")
            }
            .disabled(!on)
        }
        .formStyle(.grouped)
    }
}

// Each figure is a 4 × 2 sheet of poses in Resources/Pets, plus an optional 4 × 3 "<Name>-2" sheet (order below).
// Every pose is cropped to its drawing, then all poses are scaled alike and stood on the same baseline, so a loosely
// drawn sheet still lines up. The second sheet is drawn at its own size, so its standing pose is matched to the first one's.
enum PetFrame: CaseIterable {
    case idle, blink, walk1, walk2, surprised, happy, sleep, work
    case stand, breathe, listen, think, step1, step2, step3, step4, talk, shrug, wave, yawn

    static let first: [PetFrame] = [.idle, .blink, .walk1, .walk2, .surprised, .happy, .sleep, .work]
    static let second: [PetFrame] = [.stand, .breathe, .listen, .think, .step1, .step2, .step3, .step4, .talk, .shrug, .wave, .yawn]
}

struct PetPack {
    let frames: [PetFrame: NSImage]
    var hasSecondSheet: Bool { frames[.step1] != nil }
}

@MainActor
enum PetPacks {
    private static var loaded: [PetFigure: PetPack] = [:]

    static func pack(_ figure: PetFigure) -> PetPack? {
        if let hit = loaded[figure] { return hit }
        guard let url = figure.sheet else { return nil }
        var cut = cells(url, columns: 4, rows: 2, frames: PetFrame.first)
        guard let idle = cut[.idle] else { return nil }
        var factor: [PetFrame: CGFloat] = [:]
        if let extra = figure.extraSheet {
            let more = cells(extra, columns: 4, rows: 3, frames: PetFrame.second)
            if let stand = more[.stand] {
                let ratio = CGFloat(idle.height) / CGFloat(stand.height)
                for (frame, image) in more {
                    cut[frame] = image
                    factor[frame] = ratio
                }
            }
        }
        let tallest = cut.map { CGFloat($0.value.height) * (factor[$0.key] ?? 1) }.max() ?? 1
        let widest = cut.map { CGFloat($0.value.width) * (factor[$0.key] ?? 1) }.max() ?? 1
        let canvas: CGFloat = 256
        let scale = min((canvas - 8) / tallest, (canvas - 4) / widest)
        var frames: [PetFrame: NSImage] = [:]
        for (frame, image) in cut {
            guard let context = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { continue }
            context.interpolationQuality = .high
            let s = scale * (factor[frame] ?? 1)
            let size = CGSize(width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
            context.draw(image, in: CGRect(x: (canvas - size.width) / 2, y: 2, width: size.width, height: size.height))
            if let out = context.makeImage() { frames[frame] = NSImage(cgImage: out, size: NSSize(width: canvas, height: canvas)) }
        }
        let pack = PetPack(frames: frames)
        loaded[figure] = pack
        return pack
    }

    private static func cells(_ url: URL, columns: Int, rows: Int, frames: [PetFrame]) -> [PetFrame: CGImage] {
        guard let sheet = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [:] }
        let width = sheet.width / columns, height = sheet.height / rows
        var cut: [PetFrame: CGImage] = [:]
        for (index, frame) in frames.enumerated() {
            let cell = CGRect(x: (index % columns) * width, y: (index / columns) * height, width: width, height: height)
            if let piece = sheet.cropping(to: cell).flatMap(trim) { cut[frame] = piece }
        }
        return cut
    }

    // Crops a transparent cell to its drawing.
    private static func trim(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where data[(y * width + x) * 4 + 3] > 24 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return context.makeImage()?.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }
}

private struct PackFigure: View {
    let look: PetLook
    let pack: PetPack

    var body: some View {
        if let image = pack.frames[frame] ?? pack.frames[fallback] ?? pack.frames[.idle] {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        }
    }

    private var frame: PetFrame {
        switch look.pose {
        case .sleep: return .sleep
        case .work: return .work
        case .held, .fall: return .surprised
        case .jump: return pack.hasSecondSheet ? .step2 : .walk2
        case .walk:
            if pack.hasSecondSheet { return [.step1, .step2, .step3, .step4][look.step % 4] }
            return look.step % 2 == 0 ? .walk1 : .walk2
        case .dance: return look.step == 0 ? .happy : .idle
        case .happy: return .happy
        case .listen: return .listen
        case .think: return .think
        case .talk: return look.step == 0 ? .talk : .stand
        case .shrug: return .shrug
        case .wave: return .wave
        case .yawn: return .yawn
        case .idle:
            if look.blink { return .blink }
            if look.badge == .notice { return .surprised }
            if look.badge == .heart { return .happy }
            return .idle
        }
    }

    // Figures without the second sheet stand in their closest older pose.
    private var fallback: PetFrame {
        switch look.pose {
        case .listen, .shrug: return .surprised
        case .wave: return .happy
        case .yawn: return .blink
        default: return .idle
        }
    }
}
