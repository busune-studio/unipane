import SwiftUI

enum ClockPlace: String, CaseIterable {
    case top, sidebar, off

    var label: String {
        switch self {
        case .top: "Top bar"
        case .sidebar: "Sidebar"
        case .off: "Hidden"
        }
    }
}

// Hour text shared by both clocks; the 12/24-hour choice is Hub's own setting, not the system locale.
enum ClockText {
    static func hour(_ date: Date, twelveHour: Bool) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        guard twelveHour else { return String(format: "%02d", hour) }
        return String(hour % 12 == 0 ? 12 : hour % 12)
    }

    static func minute(_ date: Date) -> String { String(format: "%02d", Calendar.current.component(.minute, from: date)) }
    static func second(_ date: Date) -> String { String(format: "%02d", Calendar.current.component(.second, from: date)) }
    static func amPM(_ date: Date) -> String { Calendar.current.component(.hour, from: date) < 12 ? "AM" : "PM" }

    static func time(_ date: Date, twelveHour: Bool) -> String {
        let text = hour(date, twelveHour: twelveHour) + ":" + minute(date)
        return twelveHour ? text + " " + amPM(date) : text
    }
}

// Digital clock on the right of the top bar: date, time with a blinking colon, optional seconds, the seconds
// sweeping underneath, and the next timed task from the Today panel. Clicking opens the Today panel.
struct TopBarClock: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.clock12h) private var twelveHour = false
    @AppStorage(SettingsKey.clockSeconds) private var showSeconds = false
    @AppStorage(SettingsKey.clockDate) private var showDate = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let second = Calendar.current.component(.second, from: now)
            let next = model.planner.open.compactMap { task in task.due.map { (task, $0) } }
                .filter { $0.1 > now }.min { $0.1 < $1.1 }
            Button { model.togglePlanner() } label: {
                HStack(spacing: 8) {
                    if showDate {
                        Text(now.formatted(.dateTime.weekday(.abbreviated)).uppercased() + " " + now.formatted(.dateTime.day()))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        digits(ClockText.hour(now, twelveHour: twelveHour))
                        Text(":")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.tint)
                            .opacity(second % 2 == 0 ? 1 : 0.25)
                            .animation(.easeInOut(duration: 0.4), value: second)
                            .offset(y: -1)
                        digits(ClockText.minute(now))
                        if showSeconds {
                            Text(ClockText.second(now))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                                .animation(.spring(duration: 0.4), value: second)
                                .padding(.leading, 2)
                        }
                        if twelveHour {
                            Text(ClockText.amPM(now))
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 3)
                        }
                    }
                    if let (task, due) = next {
                        Label(ClockText.time(due, twelveHour: twelveHour), systemImage: "bell.fill")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(due.timeIntervalSince(now) < 15 * 60 ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.tint.opacity(0.12)))
                            .help(task.title)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.1))
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.tint.opacity(0.25), lineWidth: 0.5)
                }
                .overlay(alignment: .bottomLeading) {
                    GeometryReader { geo in
                        Capsule().fill(.tint.opacity(0.7))
                            .frame(width: max(2, (geo.size.width - 16) * Double(second) / 59), height: 1.5)
                            .offset(x: 8)
                            .animation(.linear(duration: 1), value: second)
                    }
                    .frame(height: 1.5)
                    .padding(.bottom, 2)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(now.formatted(date: .complete, time: .omitted) + " · Today panel (⌥N)")
        }
        .padding(.trailing, 6)
    }

    private func digits(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .contentTransition(.numericText())
            .animation(.spring(duration: 0.5), value: text)
    }
}

struct ClockSettings: View {
    @AppStorage(SettingsKey.clockPlace) private var place = ClockPlace.top.rawValue
    @AppStorage(SettingsKey.clock12h) private var twelveHour = false
    @AppStorage(SettingsKey.clockSeconds) private var showSeconds = false
    @AppStorage(SettingsKey.clockDate) private var showDate = true

    var body: some View {
        Section("Clock") {
            Picker("Show the clock in", selection: $place) {
                ForEach(ClockPlace.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Picker("Format", selection: $twelveHour) {
                Text("24-hour").tag(false)
                Text("12-hour").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(place == ClockPlace.off.rawValue)
            Toggle("Show seconds", isOn: $showSeconds).disabled(place != ClockPlace.top.rawValue)
            Toggle("Show the date", isOn: $showDate).disabled(place != ClockPlace.top.rawValue)
        }
    }
}
