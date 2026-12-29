import ActivityKit
import SwiftUI
import WidgetKit

// Draws the focus timer on the Lock Screen and in the Dynamic Island. It uses the same colors as the widgets
// (Personalize > Widgets), sent by the app with every start, pause and look change.
// iOS counts down by itself; when the round ends the activity goes stale and shows "Time's up".

typealias TimerState = MaxiTimerAttributes.ContentState

extension TimerState {
    var isFocus: Bool { mode == "focus" }
    var name: String { mode == "focus" ? "Focus" : mode == "long" ? "Long break" : "Short break" }
    var tint: Color { Color(hex: isFocus ? "#7c4dff" : "#12a08a")! }
    /// The same two colors, a little lighter, for the black Dynamic Island.
    var islandTint: Color { Color(hex: isFocus ? "#a98bff" : "#3fd0b8")! }
    var icon: String { isFocus ? "book.fill" : "cup.and.saucer.fill" }
    func doneTitle() -> String { isFocus ? "Time's up!" : "Break's over!" }
    func doneText() -> String { isFocus ? "Nice work. Take a break." : "Ready for another round?" }
    /// One of the widgets' colors for light or dark.
    func color(_ key: String, _ scheme: ColorScheme) -> Color {
        let usual = ["paper": ["#ffffff", "#171923"], "ink": ["#1b1d29", "#e8e9f1"], "soft": ["#5d6275", "#a2a6b8"],
                     "head": ["#2443c9", "#8ea4ff"], "acc": ["#ff5a3c", "#ff5a3c"]]
        let pair = theme[key].flatMap { $0.count == 2 ? $0 : nil } ?? usual[key]!
        return Color(hex: pair[scheme == .dark ? 1 : 0]) ?? .primary
    }
    func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// The ring starts full and empties clockwise from the top, as in Maxi (mirrored, because iOS's own goes the other way).
struct TimerRing: View {
    let state: TimerState
    let done: Bool
    let tint: Color
    let track: Color
    var line: CGFloat = 5
    var icon: CGFloat = 17
    var body: some View {
        ZStack {
            if let end = state.end, !done, !drawing {
                ProgressView(timerInterval: end.addingTimeInterval(-state.total)...end, countsDown: true,
                             label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.circular).tint(tint).scaleEffect(x: -1, y: 1)
            } else {
                Circle().stroke(track, lineWidth: line).padding(line / 2)
                Circle().trim(from: 0, to: done ? 1 : max(0, min(1, state.left / max(1, state.total))))
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90)).padding(line / 2)
                    .scaleEffect(x: -1, y: 1)
            }
            if icon > 0 {
                Image(systemName: done ? "checkmark" : state.end == nil && !drawing ? "pause.fill" : state.icon)
                    .font(.system(size: icon, weight: .semibold)).foregroundStyle(tint)
            }
        }
    }
    /// app/widget-shots can't draw a running ring, so its pictures use a still one.
    private var drawing: Bool {
        #if WIDGET_RENDER
        return true
        #else
        return false
        #endif
    }
}

/// 24:13, counting down by itself while running.
struct TimerClock: View {
    let state: TimerState
    let done: Bool
    var body: some View {
        #if WIDGET_RENDER
        Text(state.clock(done ? 0 : state.left))
        #else
        if done { Text("0:00") }
        else if let end = state.end { Text(timerInterval: end.addingTimeInterval(-state.total)...end, countsDown: true, showsHours: false) }
        else { Text(state.clock(state.left)) }
        #endif
    }
}

/// The Lock Screen card.
struct TimerCard: View {
    @Environment(\.colorScheme) private var scheme
    let state: TimerState
    let done: Bool
    var body: some View {
        HStack(spacing: 14) {
            TimerRing(state: state, done: done, tint: state.tint, track: state.color("soft", scheme).opacity(0.22))
                .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(done ? state.doneTitle() : state.name).font(.system(size: 13, weight: .bold)).foregroundStyle(state.color("acc", scheme))
                Text(done ? state.doneText() : state.subject.isEmpty ? (state.isFocus ? "Focus time" : "Rest up") : state.subject)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(state.color("ink", scheme)).lineLimit(done ? 2 : 1)
                if !done {
                    Text(state.end.map { "Until " + $0.formatted(date: .omitted, time: .shortened) } ?? "Paused")
                        .font(.system(size: 13)).foregroundStyle(state.color("soft", scheme))
                }
            }
            Spacer(minLength: 4)
            if !done {
                TimerClock(state: state, done: done)
                    .font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(state.color("head", scheme)).multilineTextAlignment(.trailing).lineLimit(1)
                    .frame(width: 112, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        #if !WIDGET_RENDER
        .activityBackgroundTint(state.color("paper", scheme))
        .activitySystemActionForegroundColor(state.color("ink", scheme))
        #endif
    }
}

#if !WIDGET_RENDER
struct MaxiTimerLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MaxiTimerAttributes.self) { context in
            TimerCard(state: context.state, done: context.isStale && context.state.end != nil)
                .widgetURL(URL(string: "maxi://timer"))
        } dynamicIsland: { context in
            let s = context.state, done = context.isStale && s.end != nil
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimerRing(state: s, done: done, tint: s.islandTint, track: .white.opacity(0.2)).frame(width: 46, height: 46).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(done ? s.doneTitle() : s.name).font(.system(size: 13, weight: .bold)).foregroundStyle(s.islandTint)
                        Text(done ? s.doneText() : s.subject.isEmpty ? (s.isFocus ? "Focus time" : "Rest up") : s.subject)
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !done {
                        TimerClock(state: s, done: done).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.white).multilineTextAlignment(.trailing).frame(width: 88, alignment: .trailing).padding(.trailing, 4)
                    }
                }
            } compactLeading: {
                Image(systemName: done ? "checkmark" : s.end == nil ? "pause.fill" : s.icon).foregroundStyle(s.islandTint)
            } compactTrailing: {
                TimerClock(state: s, done: done).monospacedDigit().foregroundStyle(s.islandTint)
                    .multilineTextAlignment(.trailing).frame(width: 46, alignment: .trailing)
            } minimal: {
                TimerRing(state: s, done: done, tint: s.islandTint, track: .white.opacity(0.2), line: 3, icon: 0)
            }
            .widgetURL(URL(string: "maxi://timer"))
            .keylineTint(s.islandTint)
        }
    }
}
#endif

// MARK: - The timer widget (Home Screen, small and medium)

struct PomoEntry: TimelineEntry {
    let date: Date
    let pomo: MaxiPomo
}

struct PomoProvider: TimelineProvider {
    func placeholder(in context: Context) -> PomoEntry { PomoEntry(date: Date(), pomo: MaxiPomo()) }
    func getSnapshot(in context: Context, completion: @escaping (PomoEntry) -> Void) { completion(PomoEntry(date: Date(), pomo: .load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PomoEntry>) -> Void) {
        let now = Date(), p = MaxiPomo.load(), cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        completion(Timeline(entries: Self.times(p, now, midnight).map { PomoEntry(date: $0, pomo: p) }, policy: .after(max(midnight, now.addingTimeInterval(60)))))
    }

    /// The digits count by themselves; the ring moves with each entry, about 60 times a round.
    static func times(_ p: MaxiPomo, _ now: Date, _ midnight: Date) -> [Date] {
        var out: Set<Date> = [now, midnight]
        if p.run {
            let step = max(15, p.tot / 60)
            var t = p.endDate.addingTimeInterval(-step)
            while t > now { out.insert(t); t = t.addingTimeInterval(-step) }
            for t in [p.endDate, p.endDate.addingTimeInterval(3600)] where t > now { out.insert(t) }
        }
        return out.sorted()
    }
}

struct PomoView: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: PomoEntry
    let family: WidgetFamily
    let pal: Palette

    var body: some View {
        let (phase, p) = entry.pomo.phase(entry.date)
        let focus = p.m == "focus"
        let tint = Color(hex: focus ? "#7c4dff" : "#12a08a")!
        let mins = Int(p.tot / 60), rest = focus ? "\(mins) min focus" : "\(mins) min break"
        let title = phase == .done ? (focus ? "Break's over!" : "Time's up!") : phase == .paused ? "Paused" : focus ? "Focus" : p.m == "long" ? "Long break" : "Short break"
        let what = phase == .done ? rest : focus ? (p.s.isEmpty ? "Focus time" : p.s) : "Rest up"
        if family == .systemMedium {
            HStack(spacing: 18) {
                ring(phase, p, tint, line: 11, digits: 29).aspectRatio(1, contentMode: .fit).frame(maxWidth: 122, maxHeight: 122)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(tint).frame(height: 16)
                    Text(what).font(.system(size: 17, weight: .bold)).foregroundStyle(pal.ink).lineLimit(1).frame(height: 21)
                    Text(phase == .running ? "Until " + p.endDate.formatted(date: .omitted, time: .shortened)
                         : phase == .paused ? (focus ? "Pick up where you left off" : "Break on hold") : phase == .done ? "Ready when you are" : "\(mins) minute\(mins == 1 ? "" : "s")")
                        .font(.system(size: 12)).foregroundStyle(pal.soft).lineLimit(1).frame(height: 17)
                    Spacer(minLength: 2)
                    Text(today(p)).font(.system(size: 11.5)).foregroundStyle(pal.soft).lineLimit(1).minimumScaleFactor(0.8).frame(height: 15)
                    Button(intent: TimerTapIntent(start: phase != .running)) {
                        HStack(spacing: 6) {
                            Image(systemName: phase == .running ? "pause.fill" : "play.fill").font(.system(size: 12, weight: .bold))
                            Text(phase == .running ? "Pause" : phase == .paused ? "Resume" : focus ? "Start focus" : "Start break").font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(face(tint)).frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
                        .background { Capsule().fill(back(tint)) }.contentShape(Capsule())
                    }
                    .buttonStyle(.plain).padding(.top, 7)
                }
            }
        } else {
            VStack(spacing: 0) {
                ring(phase, p, tint, line: 8, digits: 22).aspectRatio(1, contentMode: .fit).frame(maxWidth: 88, maxHeight: 88)
                Spacer(minLength: 2)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8).frame(height: 14)
                        Text(what).font(.system(size: 12, weight: .semibold)).foregroundStyle(pal.ink).lineLimit(1).frame(height: 15)
                    }
                    Spacer(minLength: 0)
                    Button(intent: TimerTapIntent(start: phase != .running)) {
                        Image(systemName: phase == .running ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(face(tint)).frame(width: 32, height: 32)
                            .background { Circle().fill(back(tint)) }.contentShape(Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(phase == .running ? "Pause" : "Start")
                }
            }
        }
    }

    // On a tinted Home Screen everything is one color, so a solid button would hide its own icon.
    private func face(_ tint: Color) -> Color { mode == .fullColor ? .white : pal.ink }
    private func back(_ tint: Color) -> Color { mode == .fullColor ? tint : tint.opacity(0.25) }

    private func today(_ p: MaxiPomo) -> String {
        guard p.n > 0, p.day == MaxiPomo.dayKey(entry.date) else { return "No sessions yet today" }
        return "\(p.n) session\(p.n == 1 ? "" : "s") today · \(Int(p.min.rounded())) min"
    }

    @ViewBuilder private func ring(_ phase: MaxiPomo.Phase, _ p: MaxiPomo, _ tint: Color, line: CGFloat, digits: CGFloat) -> some View {
        let left = phase == .running ? max(0, p.endDate.timeIntervalSince(entry.date)) : p.left
        ZStack {
            Circle().stroke(pal.soft.opacity(0.22), lineWidth: line).padding(line / 2)
            Circle().trim(from: 0, to: phase == .done ? 1 : max(0, min(1, left / max(1, p.tot))))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90)).padding(line / 2)
                .scaleEffect(x: -1, y: 1).widgetAccentable()
            Group {
                if phase == .done { Image(systemName: "checkmark").foregroundStyle(tint) }
                else if phase == .running && !still { Text(timerInterval: p.endDate.addingTimeInterval(-p.tot)...p.endDate, countsDown: true, showsHours: false) }
                else { Text(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60)) }
            }
            .font(.system(size: digits, weight: .heavy)).monospacedDigit().foregroundStyle(pal.ink)
            .multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, line + 5)
        }
    }
    /// app/widget-shots can't draw running digits.
    private var still: Bool {
        #if WIDGET_RENDER
        return true
        #else
        return false
        #endif
    }
}

struct PomoWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: PomoEntry
    var body: some View {
        let pal = Palette(loadPayload()?.th)
        PomoView(entry: entry, family: family, pal: pal)
            .widgetURL(URL(string: "maxi://timer"))
            .containerBackground(for: .widget) { pal.paper }
    }
}

struct TimerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MaxiPomo.kind, provider: PomoProvider()) { PomoWidgetView(entry: $0) }
            .configurationDisplayName("Focus timer").description("Start and pause a round without opening Maxi.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
