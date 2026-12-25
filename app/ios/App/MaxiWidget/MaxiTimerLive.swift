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

/// The ring empties as the round goes on.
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
                    .progressViewStyle(.circular).tint(tint)
            } else {
                Circle().stroke(track, lineWidth: line).padding(line / 2)
                Circle().trim(from: 0, to: done ? 1 : max(0, min(1, state.left / max(1, state.total))))
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90)).padding(line / 2)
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
