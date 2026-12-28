import WidgetKit
import SwiftUI

// Maxi's Home Screen and Lock Screen widgets: Today, Next 7 days, To-dos left, Countdown.
// The app (index.html, widSync()) saves the next days of events and open to-dos, plus the streak, today's
// habits, upcoming exams and the theme colors, as JSON in the shared app group; this only reads it.
// Tapping opens that day in Maxi (maxi://day/YYYY-MM-DD).
// Row heights are fixed and every layout counts them against the space it has, so nothing gets cut off.

private let appGroup = "group.com.maxicalendar.app"
private let coral = Color(red: 1.0, green: 0.353, blue: 0.235)   // #ff5a3c
private let cobalt = Color(red: 0.141, green: 0.263, blue: 0.788) // #2443c9

// MARK: - Data saved by the app

struct WEvent: Decodable, Hashable {
    let t: String
    let s: Double
    let e: Double
    let c: String
    let due: Int?
    let ad: Int?
    let x: Int?
    var start: Date { Date(timeIntervalSince1970: s / 1000) }
    var end: Date { Date(timeIntervalSince1970: e / 1000) }
    var isDue: Bool { (due ?? 0) == 1 }
    var allDay: Bool { (ad ?? 0) == 1 }
    var crossed: Bool { (x ?? 0) == 1 }
    var color: Color { Color(hex: c) ?? cobalt }
}

struct WTodo: Decodable, Hashable {
    let t: String
    let p: Int?
    var pinned: Bool { (p ?? 0) == 1 }
}

struct WDay: Decodable {
    let k: String
    let ev: [WEvent]
    let td: [WTodo]
    let tn: Int
    var hb: [String]? = nil // that day's habits (missing for the first day, which has them in WPayload.hb)
}

/// The streak: days in a row with study or focus time, and the last day that counted.
/// `n` is what it's for ("Study", "Focus" or a habit's name, h = 1).
struct WStreak: Decodable { let cur: Int; let last: String?; var n: String? = nil; var h: Int? = nil }
/// A habit for one day (WPayload.hk).
struct WHabit: Decodable { let t: String; let d: Int }
/// What to count down to: the one picked in Settings > Widgets first, then the next exams. `w` is a short word for it.
struct WExam: Decodable { let t: String; let s: Double; let c: String; var w: String? = nil }
/// Theme colors, each [light, dark].
struct WTheme: Decodable { let paper: [String]; let ink: [String]; let soft: [String]; let head: [String]; let acc: [String] }

/// Everything but `days` is optional, so a copy saved by an older version of the app still loads.
struct WPayload: Decodable {
    let v: Int
    let days: [WDay]
    var st: WStreak? = nil
    var hk: String? = nil
    var hb: [WHabit]? = nil
    var done: Int? = nil
    var ex: [WExam]? = nil
    var th: WTheme? = nil
}

private func loadPayload() -> WPayload? {
    guard let raw = UserDefaults(suiteName: appGroup)?.string(forKey: "widget"),
          let data = raw.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(WPayload.self, from: data)
}

private let keyFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

private func dayKey(_ d: Date) -> String { keyFormatter.string(from: d) }

// MARK: - Timeline

struct DayPlan {
    let offset: Int
    let date: Date
    let events: [WEvent]
    let todos: [WTodo]
    let todoCount: Int
    var name: String { offset == 0 ? "Today" : offset == 1 ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide)) }
    var short: String { offset == 1 ? "Tomorrow" : date.formatted(.dateTime.weekday(.abbreviated)) }
    var url: URL { URL(string: "maxi://day/" + dayKey(date))! }
}

struct MaxiEntry: TimelineEntry {
    let date: Date
    let payload: WPayload?
    let sample: Bool

    var today: WDay? { payload?.days.first { $0.k == dayKey(date) } }

    /// Due earlier today and still not crossed off.
    func overdue(_ ev: WEvent) -> Bool { ev.isDue && !ev.allDay && ev.start <= date }

    /// What's still ahead today: all-day items, timed events that haven't ended, then anything overdue.
    var upcoming: [WEvent] {
        guard let d = today else { return [] }
        return d.ev.filter { ev in
            if ev.isDue { return !ev.crossed }
            return ev.end > date
        }.sorted { a, b in
            func rank(_ ev: WEvent) -> Int { ev.allDay ? 0 : overdue(ev) ? 2 : 1 }
            return rank(a) == rank(b) ? a.start < b.start : rank(a) < rank(b)
        }
    }
    /// The same with timed ones first, for when there isn't room for everything: a holiday or a bill shouldn't hide the next shift.
    var soonest: [WEvent] { upcoming.filter { !$0.allDay && !overdue($0) } + upcoming.filter { $0.allDay } + upcoming.filter { overdue($0) } }

    /// Open to-dos. Pinned ones carry over from the days before, in case Maxi hasn't been opened since.
    private var carried: [WTodo] {
        guard let days = payload?.days, let i = days.firstIndex(where: { $0.k == dayKey(date) }) else { return [] }
        return days[..<i].flatMap { $0.td }.filter { $0.pinned }
    }
    var todos: [WTodo] { carried + (today?.td ?? []) }
    var todoCount: Int { carried.count + (today?.tn ?? 0) }

    private func offset(_ i: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: date)) ?? date
    }

    /// The day `i` days from today, with what's left on it.
    func plan(_ i: Int) -> DayPlan {
        let d = offset(i), day = payload?.days.first { $0.k == dayKey(d) }
        // an overnight shift belongs to the day it starts, not also to the next one
        let ahead = (day?.ev ?? []).filter { !$0.crossed && ($0.allDay || $0.start >= d) }
        return DayPlan(offset: i, date: d, events: i == 0 ? upcoming : ahead,
                       todos: i == 0 ? todos : day?.td ?? [], todoCount: i == 0 ? todoCount : day?.tn ?? 0)
    }

    /// Everything after today, in order.
    var later: [(DayPlan, WEvent)] { (1..<7).flatMap { i in let p = plan(i); return p.events.map { (p, $0) } } }

    /// What's next for the Lock Screen, each with its day ("" for today). Overdue items are left to the bigger widgets.
    var lineup: [(WEvent, String)] { soonest.filter { !overdue($0) }.map { ($0, "") } + later.map { ($0.1, $0.0.short + " ") } }

    /// 0 once a whole day has been missed.
    var streak: Int {
        guard let st = payload?.st, let last = st.last, last >= dayKey(offset(-1)) else { return 0 }
        return st.cur
    }
    var streakName: String { payload?.st?.n ?? "Study" }
    /// "5-day study streak", or "5-day streak: Gym" for a habit.
    var streakText: String {
        payload?.st?.h == 1 ? "\(streak)-day streak: \(streakName)" : "\(streak)-day \(streakName.lowercased()) streak"
    }
    var habits: [WHabit] { payload?.hk == dayKey(date) ? payload?.hb ?? [] : (today?.hb ?? []).map { WHabit(t: $0, d: 0) } }

    /// The next exam and how many days away it is.
    var exam: (WExam, Int)? {
        guard let x = payload?.ex?.first(where: { $0.s / 1000 > date.timeIntervalSince1970 }) else { return nil }
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: offset(0), to: cal.startOfDay(for: Date(timeIntervalSince1970: x.s / 1000))).day ?? 0
        return (x, n)
    }

    /// Made-up plans for the widget gallery.
    static let preview: MaxiEntry = {
        let cal = Calendar.current, now = Date(), t0 = cal.startOfDay(for: now)
        func ev(_ t: String, _ day: Int, _ h: Double, _ len: Double, _ c: String, due: Bool = false) -> WEvent {
            let s = (cal.date(byAdding: .day, value: day, to: t0) ?? t0).addingTimeInterval(h * 3600).timeIntervalSince1970 * 1000
            return WEvent(t: t, s: s, e: s + len * 3_600_000, c: c, due: due ? 1 : 0, ad: 0, x: 0)
        }
        let plans: [[WEvent]] = [
            [ev("Biology lecture", 0, 22, 1, "#7c4dff"), ev("Essay 2: Rhetorical Analysis", 0, 23.9, 0, "#2443c9", due: true)],
            [ev("Shift at work", 1, 9, 6, "#ff5a3c"), ev("Study group", 1, 18, 1.5, "#7c4dff")],
            [ev("Chem lab", 2, 13, 2, "#159a8c")],
            [ev("Bio exam", 3, 10, 1, "#7c4dff"), ev("Gym", 3, 17, 1, "#e0a100")],
            [ev("Shift at work", 4, 9, 6, "#ff5a3c")], [], [ev("Volunteering", 6, 10, 3, "#159a8c")]
        ]
        let days = plans.enumerated().map { i, e in
            WDay(k: dayKey(cal.date(byAdding: .day, value: i, to: t0) ?? t0), ev: e,
                 td: i == 0 ? [WTodo(t: "Email my advisor", p: 1), WTodo(t: "Grocery run", p: 0)] : [], tn: i == 0 ? 2 : 0)
        }
        return MaxiEntry(date: now, payload: WPayload(v: 2, days: days, st: WStreak(cur: 5, last: dayKey(now), n: "Study", h: 0), hk: dayKey(now),
            hb: [WHabit(t: "Drink water", d: 1), WHabit(t: "Read 10 pages", d: 0)], done: 1,
            ex: [WExam(t: "Bio exam", s: plans[3][0].s, c: "#7c4dff", w: "Exam")]), sample: true)
    }()
}

struct MaxiProvider: TimelineProvider {
    func placeholder(in context: Context) -> MaxiEntry { .preview }

    func getSnapshot(in context: Context, completion: @escaping (MaxiEntry) -> Void) {
        let p = loadPayload()
        completion(context.isPreview && p == nil ? .preview : MaxiEntry(date: Date(), payload: p, sample: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MaxiEntry>) -> Void) {
        let now = Date()
        let p = loadPayload()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        // a new entry whenever an event starts or ends, or something comes due, so "next up" moves along on its own
        var times: Set<Date> = [now, midnight]
        for day in p?.days ?? [] {
            for ev in day.ev where !ev.allDay {
                for t in ev.isDue ? [ev.start] : [ev.start, ev.end] where t > now && t < midnight.addingTimeInterval(86400) { times.insert(t) }
            }
        }
        let entries = times.sorted().prefix(40).map { MaxiEntry(date: $0, payload: p, sample: false) }
        let last = entries.last?.date ?? midnight
        completion(Timeline(entries: Array(entries), policy: .after(max(last, midnight))))
    }
}

// MARK: - Views

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// The person's Maxi theme (cobalt until the app has saved one).
struct Palette {
    let paper, ink, soft, head, acc: Color
    init(_ t: WTheme?) {
        func pick(_ v: [String]?, _ light: String, _ dark: String) -> Color {
            let l = UIColor(Color(hex: v?.first ?? light) ?? Color(hex: light)!), d = UIColor(Color(hex: v?.last ?? dark) ?? Color(hex: dark)!)
            return Color(UIColor { $0.userInterfaceStyle == .dark ? d : l })
        }
        paper = pick(t?.paper, "#ffffff", "#171923")
        ink = pick(t?.ink, "#1b1d29", "#e8e9f1")
        soft = pick(t?.soft, "#5d6275", "#a2a6b8")
        head = pick(t?.head, "#2443c9", "#8ea4ff")
        acc = pick(t?.acc, "#ff5a3c", "#ff5a3c")
    }
}

private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

private func timeText(_ ev: WEvent, now: Date? = nil) -> String {
    if ev.allDay { return "All day" }
    if ev.isDue { return (now.map { ev.start <= $0 } ?? false ? "Was due " : "Due ") + clock(ev.start) }
    if let now, ev.start <= now, ev.end > now { return "Now until " + clock(ev.end) }
    return clock(ev.start)
}

private func daysAway(_ n: Int) -> String { n <= 0 ? "today" : n == 1 ? "tomorrow" : "in \(n) days" }

private let rowH: CGFloat = 29, lineH: CGFloat = 17, headH: CGFloat = 16, gap: CGFloat = 6

/// How many rows of height `h` (with the usual gap before each) fit in `space`.
private func fit(_ space: CGFloat, _ h: CGFloat) -> Int { max(0, Int((space + 0.5) / (h + gap))) }

/// The gap between rows once `left` is shared out over `n` of them, so a widget doesn't end in a blank strip.
private func spread(_ left: CGFloat, _ n: Int) -> CGFloat { gap + min(5, max(0, left) / CGFloat(max(1, n))) }

struct EventRow: View {
    let ev: WEvent
    let when: String
    let pal: Palette
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(ev.color).frame(width: 4, height: 27).widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                Text(ev.t).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.ink).lineLimit(1)
                Text(when).font(.system(size: 11)).foregroundStyle(pal.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: rowH)
    }
}

/// An event on a single line, with its time at the right edge. For the large widget.
struct WideRow: View {
    let ev: WEvent
    let when: String
    let pal: Palette
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(ev.color).frame(width: 4, height: 15).widgetAccentable()
            Text(ev.t).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.ink).lineLimit(1)
            Spacer(minLength: 6)
            Text(when).font(.system(size: 11)).foregroundStyle(pal.soft).fixedSize()
        }
        .frame(height: lineH)
    }
}

struct DateHeader: View {
    let entry: MaxiEntry
    let pal: Palette
    var more = 0
    var body: some View {
        HStack(spacing: 5) {
            Text(entry.date.formatted(.dateTime.weekday(.wide))).foregroundStyle(pal.acc).widgetAccentable()
            Text(entry.date.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(pal.ink)
            Spacer(minLength: 0)
            if more > 0 { Text("+\(more)").font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.soft) }
        }
        .font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
        .frame(height: headH)
    }
}

/// One small line: a to-do, a habit, the streak or the next exam.
struct GlanceLine: Identifiable {
    let id: Int
    let icon: String
    let text: String
    let tint: Color
    var faded = false
}

extension MaxiEntry {
    func todoLines(_ pal: Palette) -> [GlanceLine] {
        todos.enumerated().map { i, t in GlanceLine(id: i, icon: t.pinned ? "pin.circle" : "circle", text: t.t, tint: t.pinned ? pal.acc : pal.soft) }
    }
    private func extras(_ pal: Palette) -> [(String, String, Color, Bool)] {
        var out: [(String, String, Color, Bool)] = []
        if let (x, n) = exam { out.append(("hourglass.bottomhalf.filled", "\(n <= 0 ? "Today" : n == 1 ? "Tomorrow" : "\(n) days"): \(x.t)", pal.head, false)) }
        if streak > 0 { out.append(("flame.fill", streakText, pal.acc, false)) }
        out += habits.sorted { $0.d < $1.d }.map { ($0.d == 1 ? "checkmark.square.fill" : "square", $0.t, pal.head, $0.d == 1) }
        return out
    }
    /// The countdown, the streak and today's habits.
    func extraLines(_ pal: Palette) -> [GlanceLine] {
        extras(pal).enumerated().map { GlanceLine(id: $0.offset, icon: $0.element.0, text: $0.element.1, tint: $0.element.2, faded: $0.element.3) }
    }
}

struct GlanceRow: View {
    let line: GlanceLine
    let pal: Palette
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: line.icon).font(.system(size: 12)).foregroundStyle(line.tint).frame(width: 14).widgetAccentable()
            Text(line.text).font(.system(size: 13)).foregroundStyle(line.faded ? pal.soft : pal.ink).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: lineH)
    }
}

struct SectionHead: View {
    let text: String
    let color: Color
    var more = 0
    let pal: Palette
    var body: some View {
        HStack(spacing: 5) {
            Text(text).font(.system(size: 13, weight: .bold)).foregroundStyle(color).lineLimit(1).widgetAccentable()
            Spacer(minLength: 0)
            if more > 0 { Text("+\(more)").font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.soft) }
        }
        .frame(height: headH)
    }
}

/// A small name and a thin line, so what's below isn't mistaken for today ("Tomorrow") or for a to-do ("Keep going").
struct DayRule: View {
    let text: String
    let pal: Palette
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 10, weight: .bold)).foregroundStyle(pal.head).fixedSize().widgetAccentable()
            Rectangle().fill(pal.soft.opacity(0.25)).frame(height: 1)
        }
        .frame(height: dayRuleH)
    }
}
private let dayRuleH: CGFloat = 11

/// Today's events, topped up with later days when today is quiet, each under its own day label.
/// `tight` puts the later ones on a single line. Space left over is shared out between the rows.
struct UpNext: View {
    let entry: MaxiEntry
    let pal: Palette
    let space: CGFloat
    var tight = false

    private struct Later { let id: Int; let ev: WEvent; let day: String?; let url: URL; let tight: Bool }

    /// The later rows that fit, and the space still left after them.
    private func later(_ used: CGFloat) -> ([Later], CGFloat) {
        var left = space - used, day = 0, out: [Later] = []
        for (p, ev) in entry.later {
            let new = p.offset != day, rule = new ? dayRuleH + gap : 0
            let line = tight || left + 0.5 < rowH + gap + rule, cost = (line ? lineH : rowH) + gap + rule
            if left + 0.5 < cost { break }
            left -= cost
            day = p.offset
            out.append(Later(id: out.count, ev: ev, day: new ? p.name : nil, url: p.url, tight: line))
        }
        return (out, left)
    }

    var body: some View {
        let rows = max(1, fit(space, rowH))
        let now = entry.upcoming.count > rows ? Array(entry.soonest.prefix(rows)) : entry.upcoming
        let (next, left) = later(CGFloat(now.count) * (rowH + gap))
        VStack(alignment: .leading, spacing: spread(left, now.count + next.count + next.filter { $0.day != nil }.count - 1)) {
            ForEach(Array(now.enumerated()), id: \.offset) { EventRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal) }
            ForEach(next, id: \.id) { x in
                if let day = x.day { DayRule(text: day, pal: pal) }
                Link(destination: x.url) {
                    if x.tight { WideRow(ev: x.ev, when: timeText(x.ev), pal: pal) } else { EventRow(ev: x.ev, when: timeText(x.ev), pal: pal) }
                }
            }
            if entry.payload == nil {
                Text("Open Maxi once to see your plans here.").font(.system(size: 13)).foregroundStyle(pal.soft)
            } else if now.isEmpty && entry.later.isEmpty {
                Text("Nothing planned this week").font(.system(size: 13)).foregroundStyle(pal.soft)
            }
        }
    }
}

struct TodaySmall: View {
    let entry: MaxiEntry
    let pal: Palette
    var body: some View {
        GeometryReader { g in
            let todos = entry.todoCount, foot = todos > 0 || entry.streak > 0
            let space = g.size.height - headH - (foot ? lineH + gap : 0), rows = max(1, fit(space, rowH))
            VStack(alignment: .leading, spacing: gap) {
                DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - rows)
                UpNext(entry: entry, pal: pal, space: space)
                Spacer(minLength: 0).padding(.top, -gap) // no extra gap of its own
                if foot {
                    Group {
                        if todos > 0 { Label("\(todos) to-do\(todos == 1 ? "" : "s")", systemImage: "checkmark.circle").foregroundStyle(pal.head) }
                        else { Label(entry.streakText, systemImage: "flame.fill").foregroundStyle(pal.acc) }
                    }
                    .labelStyle(TightLabel()).font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(height: lineH)
                }
            }
        }
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon; configuration.title } }
}

struct TodayMedium: View {
    let entry: MaxiEntry
    let pal: Palette
    var body: some View {
        GeometryReader { g in
            let space = g.size.height - headH, rows = max(1, fit(space, rowH))
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: gap) {
                    DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - rows)
                    UpNext(entry: entry, pal: pal, space: space, tight: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if entry.todoCount > 0 || !entry.extraLines(pal).isEmpty {
                    side(space).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// To-dos, then the countdown, streak and habits under their own label.
    private func side(_ space: CGFloat) -> some View {
        let todos = Array(entry.todoLines(pal).prefix(fit(space, lineH)))
        var left = space - CGFloat(todos.count) * (lineH + gap)
        let rule = todos.isEmpty ? 0 : dayRuleH + gap
        let extras = Array(entry.extraLines(pal).prefix(fit(left - rule, lineH)))
        if !extras.isEmpty { left -= rule + CGFloat(extras.count) * (lineH + gap) }
        let split = !todos.isEmpty && !extras.isEmpty
        return VStack(alignment: .leading, spacing: spread(left, todos.count + extras.count + (split ? 1 : 0))) {
            SectionHead(text: todos.isEmpty ? "Keep going" : "To-do", color: pal.head, more: entry.todoCount - todos.count, pal: pal)
            ForEach(todos) { GlanceRow(line: $0, pal: pal) }
            if split { DayRule(text: "Keep going", pal: pal) }
            ForEach(extras) { GlanceRow(line: $0, pal: pal) }
        }
    }
}

/// Today, to-dos, then the days after for as long as there's room; streak, exam and habits along the bottom.
struct TodayLarge: View {
    let entry: MaxiEntry
    let pal: Palette

    private let ruleH: CGFloat = 5 // room above a day's name for the line that separates it
    private struct Plan {
        var ev = 0, td = 0, later: [(DayPlan, Int)] = [], left: CGFloat = 0
        /// Rows under the header, headings included.
        var rows: Int { max(1, ev) + (td > 0 ? td + 1 : 0) + later.reduce(0) { $0 + $1.1 + 1 } }
    }

    private func plan(_ height: CGFloat, foot: Int) -> Plan {
        var p = Plan(), left = height - headH - (foot > 0 ? CGFloat(foot) * (lineH + gap) + gap : 0)
        let evs = entry.upcoming.count, tds = entry.todos.count
        func take(_ h: CGFloat) -> Bool { if left + 0.5 < h + gap { return false }; left -= h + gap; return true }
        if evs == 0 { _ = take(lineH) }
        while p.ev < min(evs, 5), take(lineH) { p.ev += 1 }
        if tds > 0, take(headH + gap + lineH) { p.td = 1; while p.td < min(tds, 3), take(lineH) { p.td += 1 } }
        while p.ev < evs, take(lineH) { p.ev += 1 }
        while p.td > 0, p.td < tds, take(lineH) { p.td += 1 }
        p.left = left
        if p.ev < evs || p.td < tds { return p }
        for i in 1..<7 {
            let d = entry.plan(i)
            if d.events.isEmpty { continue }
            guard take(ruleH + headH + gap + lineH) else { break }
            var n = 1
            while n < d.events.count, take(lineH) { n += 1 }
            p.later.append((d, n))
            p.left = left
        }
        return p
    }

    var body: some View {
        GeometryReader { g in
            let extras = Array(entry.extraLines(pal).prefix(4)), foot = (extras.count + 1) / 2
            let p = plan(g.size.height, foot: foot), todos = entry.todoCount, space = spread(p.left, p.rows + 1)
            VStack(alignment: .leading, spacing: space) {
                DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - p.ev)
                if entry.payload == nil {
                    Text("Open Maxi once to see your plans here.").font(.system(size: 13)).foregroundStyle(pal.soft)
                } else if entry.upcoming.isEmpty {
                    Text("Nothing else today").font(.system(size: 13)).foregroundStyle(pal.soft).frame(height: lineH)
                }
                ForEach(Array((p.ev < entry.upcoming.count ? entry.soonest : entry.upcoming).prefix(p.ev).enumerated()), id: \.offset) {
                    WideRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal)
                }
                if p.td > 0 {
                    SectionHead(text: "To-do", color: pal.head, more: todos - p.td, pal: pal)
                    ForEach(entry.todoLines(pal).prefix(p.td)) { GlanceRow(line: $0, pal: pal) }
                }
                ForEach(p.later, id: \.0.offset) { d, n in
                    Link(destination: d.url) {
                        VStack(alignment: .leading, spacing: space) {
                            SectionHead(text: d.name, color: pal.acc, more: d.events.count - n, pal: pal).padding(.top, ruleH)
                                .overlay(alignment: .top) { Rectangle().fill(pal.soft.opacity(0.22)).frame(height: 1) }
                            ForEach(Array(d.events.prefix(n).enumerated()), id: \.offset) { WideRow(ev: $0.element, when: timeText($0.element), pal: pal) }
                        }
                    }
                }
                Spacer(minLength: 0).padding(.top, -space)
                if foot > 0 {
                    VStack(spacing: gap) {
                        ForEach(0..<foot, id: \.self) { r in
                            HStack(spacing: 12) {
                                GlanceRow(line: extras[r * 2], pal: pal).frame(maxWidth: .infinity)
                                if r * 2 + 1 < extras.count { GlanceRow(line: extras[r * 2 + 1], pal: pal).frame(maxWidth: .infinity) }
                            }
                        }
                    }
                    .padding(.top, gap)
                    .overlay(alignment: .top) { Rectangle().fill(pal.soft.opacity(0.25)).frame(height: 1) }
                }
            }
        }
    }
}

struct WeekMedium: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: MaxiEntry
    let pal: Palette
    private let chipH: CGFloat = 16
    private func lineHeight(_ lines: Int) -> CGFloat { lines == 1 ? chipH : CGFloat(lines) * 11 + 4 }
    var body: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<7, id: \.self) { i in column(entry.plan(i), g.size.height) }
            }
        }
    }

    private func column(_ d: DayPlan, _ height: CGFloat) -> some View {
        // 12 weekday + 24 date + gaps, then chips 3 apart; the last slot becomes "+n" when there's more
        let slots = max(1, Int((height - 42 + 3) / (chipH + 3))), all = d.events.count + (d.todoCount > 0 ? 1 : 0)
        let shown = all > slots ? slots - 1 : d.events.count
        // names get two or three lines on days with room for it
        let room = height - 42 + 3 - (d.todoCount > 0 ? chipH + 3 : 0)
        let lines = [3, 2].first { CGFloat(d.events.count) * (lineHeight($0) + 3) <= room } ?? 1
        return Link(destination: d.url) {
            VStack(spacing: 3) {
                Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(pal.soft).frame(height: 12)
                Text(d.date.formatted(.dateTime.day())).font(.system(size: 14, weight: .bold))
                    .foregroundStyle(d.offset == 0 && mode == .fullColor ? pal.paper : pal.ink).frame(width: 24, height: 24)
                    // on a tinted or clear Home Screen every color turns white, so the circle goes see-through there
                    .background { if d.offset == 0 { Circle().fill(pal.head.opacity(mode == .fullColor ? 1 : 0.3)) } }
                ForEach(Array(d.events.prefix(shown).enumerated()), id: \.offset) { chip($0.element.t, $0.element.color, lines: lines) }
                if all > slots {
                    Text("+\(d.events.count - shown)").font(.system(size: 10, weight: .semibold)).foregroundStyle(pal.soft).frame(height: chipH)
                } else if d.todoCount > 0 {
                    HStack(spacing: 2) { Image(systemName: "checkmark.circle"); Text("\(d.todoCount)") }
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(pal.head).frame(height: chipH)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func chip(_ t: String, _ c: Color, lines: Int) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(c).frame(width: 2.5).widgetAccentable()
            Text(t).font(.system(size: 9, weight: .semibold)).foregroundStyle(pal.ink).lineLimit(lines)
                .fixedSize(horizontal: lines == 1, vertical: false).padding(.leading, 2.5)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).frame(height: lineHeight(lines))
        .background(c.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 3.5))
    }
}

struct WeekLarge: View {
    let entry: MaxiEntry
    let pal: Palette
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                if i > 0 { Rectangle().fill(pal.soft.opacity(0.2)).frame(height: 1) }
                row(entry.plan(i))
            }
        }
    }

    private func row(_ d: DayPlan) -> some View {
        let n = min(2, d.events.count), more = d.events.count - n
        return Link(destination: d.url) {
            HStack(spacing: 10) {
                VStack(spacing: 0) {
                    Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(d.offset == 0 ? pal.acc : pal.soft)
                    Text(d.date.formatted(.dateTime.day())).font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(d.offset == 0 ? pal.acc : pal.ink)
                }
                .frame(width: 30).widgetAccentable(d.offset == 0)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(d.events.prefix(n).enumerated()), id: \.offset) { _, ev in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5).fill(ev.color).frame(width: 3, height: 13).widgetAccentable()
                            Text(ev.t).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(timeText(ev, now: d.offset == 0 ? entry.date : nil)).font(.system(size: 11)).foregroundStyle(pal.soft).fixedSize()
                        }
                    }
                    if n == 0 { Text(d.offset == 0 ? "Nothing else today" : "Free").font(.system(size: 13)).foregroundStyle(pal.soft) }
                }
                if more > 0 || d.todoCount > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        if more > 0 { Text("+\(more)").foregroundStyle(pal.soft) }
                        if d.todoCount > 0 {
                            HStack(spacing: 2) { Image(systemName: "checkmark.circle"); Text("\(d.todoCount)") }.foregroundStyle(pal.head)
                        }
                    }
                    .font(.system(size: 11, weight: .semibold)).fixedSize()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Lock Screen

/// What's on now (with a bar that fills as it goes) or next, and what comes after it.
struct LockNext: View {
    let entry: MaxiEntry
    var body: some View {
        let all = entry.lineup
        VStack(alignment: .leading, spacing: 1) {
            if let (ev, day) = all.first {
                Text(ev.t).font(.headline).lineLimit(1).widgetAccentable()
                Text(day + timeText(ev, now: day.isEmpty ? entry.date : nil)).font(.caption).lineLimit(1)
                if day.isEmpty && !ev.isDue && !ev.allDay && ev.start <= entry.date {
                    ProgressView(timerInterval: ev.start...ev.end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.linear)
                }
                if all.count > 1 { Text(then(all[1])).font(.caption2).lineLimit(1).foregroundStyle(.secondary) }
            } else {
                Text("Maxi").font(.headline).widgetAccentable()
                Text(entry.payload == nil ? "Open Maxi to start" : "Nothing planned this week").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Then 6:00 PM Gym", or "Tomorrow: Shift at work".
    private func then(_ x: (WEvent, String)) -> String {
        if !x.1.isEmpty { return x.1.trimmingCharacters(in: .whitespaces) + ": " + x.0.t }
        return x.0.allDay ? "Today: " + x.0.t : "Then " + timeText(x.0, now: entry.date) + " " + x.0.t
    }
}

/// Seven bars, taller for busier days. All-day events (holidays) don't make a day busy; all-day due items do.
struct LockWeek: View {
    let entry: MaxiEntry
    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<7, id: \.self) { i in
                let d = entry.plan(i), n = min(5, d.events.filter { !$0.allDay || $0.isDue }.count)
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    VStack(spacing: 2) {
                        ForEach(0..<max(1, n), id: \.self) { _ in
                            Capsule().frame(height: 5).opacity(n == 0 ? 0.25 : 1)
                        }
                    }
                    .widgetAccentable()
                    Text(d.date.formatted(.dateTime.weekday(.narrow))).font(.system(size: 11, weight: i == 0 ? .heavy : .medium))
                        .opacity(i == 0 ? 1 : 0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct LockTodos: View {
    let entry: MaxiEntry
    var body: some View {
        let open = entry.todoCount, done = entry.payload?.hk == dayKey(entry.date) ? entry.payload?.done ?? 0 : 0
        Gauge(value: Double(open + done == 0 ? 1 : done), in: 0...Double(max(1, open + done))) { EmptyView() } currentValueLabel: {
            if open == 0 { Image(systemName: "checkmark").font(.system(size: 18, weight: .bold)) }
            else { VStack(spacing: -2) { Text("\(open)").font(.system(size: 19, weight: .bold, design: .rounded)); Text("to do").font(.system(size: 9, weight: .semibold)) } }
        }
        .gaugeStyle(.accessoryCircularCapacity).widgetAccentable()
        .accessibilityElement(children: .ignore).accessibilityLabel("\(open) to-dos left")
    }
}

struct LockExam: View {
    let entry: MaxiEntry
    let family: WidgetFamily
    var body: some View {
        if family == .accessoryRectangular {
            HStack(spacing: 8) {
                Image(systemName: "hourglass.bottomhalf.filled").font(.system(size: 22)).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    if let (x, n) = entry.exam {
                        Text(x.t).font(.headline).lineLimit(1)
                        Text(daysAway(n).prefix(1).uppercased() + daysAway(n).dropFirst()).font(.caption)
                        if n > 1 {
                            Text(Date(timeIntervalSince1970: x.s / 1000).formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                .font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                        }
                    } else { Text("Nothing to count down to").font(.caption) }
                }
                Spacer(minLength: 0)
            }
        } else {
            ZStack {
                AccessoryWidgetBackground()
                if let (x, n) = entry.exam {
                    VStack(spacing: -1) {
                        // its own name when that fits the circle
                        Text(x.t.count <= 10 ? x.t : x.w ?? "Exam").font(.system(size: 10, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: 50)
                        Text(n <= 0 ? "Today" : "\(n)").font(.system(size: n <= 0 ? 14 : 21, weight: .bold, design: .rounded)).widgetAccentable()
                        if n > 0 { Text(n == 1 ? "day" : "days").font(.system(size: 10, weight: .semibold)) }
                    }
                } else { Image(systemName: "hourglass.bottomhalf.filled").font(.system(size: 20)) }
            }
        }
    }
}

// MARK: - Widgets

enum MaxiKind { case today, week, todos, exam }

/// The drawing for one widget and size, without the system background.
struct MaxiContent: View {
    let kind: MaxiKind
    let family: WidgetFamily
    let entry: MaxiEntry
    var body: some View {
        let pal = Palette(entry.payload?.th)
        switch (kind, family) {
        case (.today, .accessoryInline):
            if let (ev, day) = entry.lineup.first { Text("\(day)\(timeText(ev, now: day.isEmpty ? entry.date : nil)) · \(ev.t)") }
            else { Text("Nothing planned") }
        case (.today, .accessoryRectangular): LockNext(entry: entry)
        case (.today, .systemMedium): TodayMedium(entry: entry, pal: pal)
        case (.today, .systemLarge): TodayLarge(entry: entry, pal: pal)
        case (.today, _): TodaySmall(entry: entry, pal: pal)
        case (.week, .accessoryRectangular): LockWeek(entry: entry)
        case (.week, .systemLarge): WeekLarge(entry: entry, pal: pal)
        case (.week, _): WeekMedium(entry: entry, pal: pal)
        case (.todos, _): LockTodos(entry: entry)
        case (.exam, _): LockExam(entry: entry, family: family)
        }
    }
}

struct MaxiWidgetView: View {
    @Environment(\.widgetFamily) var family
    let kind: MaxiKind
    let entry: MaxiEntry
    var body: some View {
        MaxiContent(kind: kind, family: family, entry: entry)
            .widgetURL(URL(string: "maxi://day/" + dayKey(kind == .exam ? entry.exam.map { Date(timeIntervalSince1970: $0.0.s / 1000) } ?? entry.date : entry.date)))
            .containerBackground(for: .widget) { Palette(entry.payload?.th).paper }
    }
}

private func make(_ id: String, _ kind: MaxiKind, _ name: LocalizedStringKey, _ about: LocalizedStringKey, _ sizes: [WidgetFamily]) -> some WidgetConfiguration {
    StaticConfiguration(kind: id, provider: MaxiProvider()) { MaxiWidgetView(kind: kind, entry: $0) }
        .configurationDisplayName(name).description(about).supportedFamilies(sizes)
}

// "MaxiToday" is the first version's id: keep it, or widgets already on people's screens go blank.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        make("MaxiToday", .today, "Today in Maxi", "What's next, and your to-dos.",
             [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        make("MaxiWeek", .week, "Next 7 days", "Your week at a glance, starting today.", [.systemMedium, .systemLarge, .accessoryRectangular])
    }
}
struct TodosWidget: Widget {
    var body: some WidgetConfiguration { make("MaxiTodos", .todos, "To-dos left", "A ring that fills as you check things off.", [.accessoryCircular]) }
}
struct ExamWidget: Widget {
    var body: some WidgetConfiguration { make("MaxiExam", .exam, "Countdown", "Days until your next exam, or anything you pick in Maxi.", [.accessoryCircular, .accessoryRectangular]) }
}

#if !WIDGET_RENDER // app/widget-shots draws these views without the widget system
@main
struct MaxiWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        WeekWidget()
        TodosWidget()
        ExamWidget()
        MaxiTimerLive()
    }
}
#endif
