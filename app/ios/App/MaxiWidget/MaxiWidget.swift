import WidgetKit
import SwiftUI

// Maxi's Home Screen and Lock Screen widgets: Today, Next 2 days, Next 7 days, Streak, To-dos left, Countdown.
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
}

/// The streak: days in a row with study or focus time, and the last day that counted.
/// `n` is what it's for ("Study", "Focus" or a habit's name, h = 1), `d` the days that counted out of the last 7.
struct WStreak: Decodable { let cur: Int; let last: String?; var n: String? = nil; var h: Int? = nil; var d: [String]? = nil }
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

    /// What's still ahead today: timed events that haven't ended, and due items not crossed off.
    var upcoming: [WEvent] {
        guard let d = today else { return [] }
        return d.ev.filter { ev in
            if ev.isDue { return !ev.crossed }
            return ev.end > date
        }.sorted { a, b in
            if a.allDay != b.allDay { return a.allDay }
            return a.start < b.start
        }
    }

    private func offset(_ i: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: date)) ?? date
    }

    /// The day `i` days from today, with what's left on it.
    func plan(_ i: Int) -> DayPlan {
        let d = offset(i), day = payload?.days.first { $0.k == dayKey(d) }
        return DayPlan(offset: i, date: d, events: i == 0 ? upcoming : (day?.ev ?? []).filter { !$0.crossed },
                       todos: day?.td ?? [], todoCount: day?.tn ?? 0)
    }

    /// Everything after today, in order.
    var later: [(DayPlan, WEvent)] { (1..<7).flatMap { i in let p = plan(i); return p.events.map { (p, $0) } } }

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
    /// The last 7 days ending today, and whether each counted.
    var streakDays: [(Date, Bool)] {
        (-6...0).map { i in let d = offset(i); return (d, payload?.st?.d?.contains(dayKey(d)) ?? false) }
    }
    var streakToday: Bool { payload?.st?.last == dayKey(date) }
    var habits: [WHabit] { payload?.hk == dayKey(date) ? payload?.hb ?? [] : [] }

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
        return MaxiEntry(date: now, payload: WPayload(v: 2, days: days, st: WStreak(cur: 5, last: dayKey(now), n: "Study", h: 0, d: (0..<5).map { dayKey(cal.date(byAdding: .day, value: -$0, to: t0) ?? t0) }), hk: dayKey(now),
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
        // a new entry whenever an event starts or ends today, so "next up" moves along on its own
        var times: Set<Date> = [now, midnight]
        for day in p?.days ?? [] {
            for ev in day.ev where !ev.isDue {
                for t in [ev.start, ev.end] where t > now && t < midnight.addingTimeInterval(86400) { times.insert(t) }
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
    if ev.isDue { return "Due " + clock(ev.start) }
    if let now, ev.start <= now, ev.end > now { return "Now until " + clock(ev.end) }
    return clock(ev.start)
}

private func daysAway(_ n: Int) -> String { n <= 0 ? "today" : n == 1 ? "tomorrow" : "in \(n) days" }

private let rowH: CGFloat = 29, lineH: CGFloat = 17, headH: CGFloat = 16, gap: CGFloat = 6

/// How many rows of height `h` (with the usual gap before each) fit in `space`.
private func fit(_ space: CGFloat, _ h: CGFloat) -> Int { max(0, Int((space + 0.5) / (h + gap))) }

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
    /// Lines to fill a column: open to-dos first, then habits, the streak and the next exam.
    func glance(_ pal: Palette) -> [GlanceLine] {
        var out: [(String, String, Color, Bool)] = (today?.td ?? []).map { ($0.pinned ? "pin.circle" : "circle", $0.t, $0.pinned ? pal.acc : pal.soft, false) }
        out += extras(pal)
        return out.enumerated().map { GlanceLine(id: $0.offset, icon: $0.element.0, text: $0.element.1, tint: $0.element.2, faded: $0.element.3) }
    }
    private func extras(_ pal: Palette) -> [(String, String, Color, Bool)] {
        var out: [(String, String, Color, Bool)] = []
        if let (x, n) = exam { out.append(("hourglass.bottomhalf.filled", "\(n <= 0 ? "Today" : n == 1 ? "Tomorrow" : "\(n) days"): \(x.t)", pal.head, false)) }
        if streak > 0 { out.append(("flame.fill", streakText, pal.acc, false)) }
        out += habits.sorted { $0.d < $1.d }.map { ($0.d == 1 ? "checkmark.square.fill" : "square", $0.t, pal.head, $0.d == 1) }
        return out
    }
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

/// "Tomorrow" and a thin line, so what's below isn't mistaken for today.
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
/// `tight` puts the later ones on a single line.
struct UpNext: View {
    let entry: MaxiEntry
    let pal: Palette
    let space: CGFloat
    var tight = false

    private struct Later { let id: Int; let ev: WEvent; let day: String? }

    private func later(_ used: CGFloat) -> [Later] {
        var left = space - used, day = 0, out: [Later] = []
        for (p, ev) in entry.later {
            let new = p.offset != day, cost = (tight ? lineH : rowH) + gap + (new ? dayRuleH + gap : 0)
            if left + 0.5 < cost { break }
            left -= cost
            day = p.offset
            out.append(Later(id: out.count, ev: ev, day: new ? p.name : nil))
        }
        return out
    }

    var body: some View {
        let now = Array(entry.upcoming.prefix(max(1, fit(space, rowH))))
        let next = later(CGFloat(now.count) * (rowH + gap))
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(now.enumerated()), id: \.offset) { EventRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal) }
            ForEach(next, id: \.id) { x in
                if let day = x.day { DayRule(text: day, pal: pal) }
                if tight { WideRow(ev: x.ev, when: timeText(x.ev), pal: pal) } else { EventRow(ev: x.ev, when: timeText(x.ev), pal: pal) }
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
            let todos = entry.today?.tn ?? 0, foot = todos > 0 || entry.streak > 0
            let space = g.size.height - headH - (foot ? lineH + gap : 0), rows = max(1, fit(space, rowH))
            VStack(alignment: .leading, spacing: gap) {
                DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - rows)
                UpNext(entry: entry, pal: pal, space: space)
                Spacer(minLength: 0)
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
            let rows = max(1, fit(g.size.height - headH, rowH)), lines = entry.glance(pal)
            let n = min(lines.count, fit(g.size.height - headH, lineH)), todos = entry.today?.tn ?? 0
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: gap) {
                    DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - rows)
                    UpNext(entry: entry, pal: pal, space: g.size.height - headH, tight: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if n > 0 {
                    VStack(alignment: .leading, spacing: gap) {
                        SectionHead(text: todos > 0 ? "To-do" : "Keep going", color: pal.head, more: todos - n, pal: pal)
                        ForEach(lines.prefix(n)) { GlanceRow(line: $0, pal: pal) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Today, to-dos, then the days after for as long as there's room; streak, exam and habits along the bottom.
struct TodayLarge: View {
    let entry: MaxiEntry
    let pal: Palette

    private let ruleH: CGFloat = 5 // room above a day's name for the line that separates it
    private struct Plan { var ev = 0; var td = 0; var later: [(DayPlan, Int)] = [] }

    private func plan(_ height: CGFloat, foot: Int) -> Plan {
        var p = Plan(), left = height - headH - (foot > 0 ? CGFloat(foot) * (lineH + gap) + gap : 0)
        let evs = entry.upcoming.count, tds = entry.today?.td.count ?? 0
        func take(_ h: CGFloat) -> Bool { if left + 0.5 < h + gap { return false }; left -= h + gap; return true }
        if evs == 0 { _ = take(lineH) }
        while p.ev < min(evs, 5), take(lineH) { p.ev += 1 }
        if tds > 0, take(headH + gap + lineH) { p.td = 1; while p.td < min(tds, 3), take(lineH) { p.td += 1 } }
        while p.ev < evs, take(lineH) { p.ev += 1 }
        while p.td > 0, p.td < tds, take(lineH) { p.td += 1 }
        if p.ev < evs || p.td < tds { return p }
        for i in 1..<7 {
            let d = entry.plan(i)
            if d.events.isEmpty { continue }
            guard take(ruleH + headH + gap + lineH) else { break }
            var n = 1
            while n < d.events.count, take(lineH) { n += 1 }
            p.later.append((d, n))
        }
        return p
    }

    var body: some View {
        GeometryReader { g in
            let extras = Array(entry.extraLines(pal).prefix(4)), foot = (extras.count + 1) / 2
            let p = plan(g.size.height, foot: foot), todos = entry.today?.tn ?? 0
            VStack(alignment: .leading, spacing: gap) {
                DateHeader(entry: entry, pal: pal, more: entry.upcoming.count - p.ev)
                if entry.payload == nil {
                    Text("Open Maxi once to see your plans here.").font(.system(size: 13)).foregroundStyle(pal.soft)
                } else if entry.upcoming.isEmpty {
                    Text("Nothing else today").font(.system(size: 13)).foregroundStyle(pal.soft).frame(height: lineH)
                }
                ForEach(Array(entry.upcoming.prefix(p.ev).enumerated()), id: \.offset) {
                    WideRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal)
                }
                if p.td > 0 {
                    SectionHead(text: "To-do", color: pal.head, more: todos - p.td, pal: pal)
                    ForEach(entry.glance(pal).prefix(p.td)) { GlanceRow(line: $0, pal: pal) }
                }
                ForEach(p.later, id: \.0.offset) { d, n in
                    SectionHead(text: d.name, color: pal.acc, more: d.events.count - n, pal: pal).padding(.top, ruleH)
                        .overlay(alignment: .top) { Rectangle().fill(pal.soft.opacity(0.22)).frame(height: 1) }
                    ForEach(Array(d.events.prefix(n).enumerated()), id: \.offset) { WideRow(ev: $0.element, when: timeText($0.element), pal: pal) }
                }
                Spacer(minLength: 0)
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

struct TwoDays: View {
    let entry: MaxiEntry
    let pal: Palette
    var body: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: 12) {
                column(entry.plan(0), g.size.height)
                Rectangle().fill(pal.soft.opacity(0.25)).frame(width: 1)
                column(entry.plan(1), g.size.height)
            }
        }
    }

    private func column(_ d: DayPlan, _ height: CGFloat) -> some View {
        let n = min(d.events.count, fit(height - headH, rowH))
        let left = height - headH - CGFloat(n) * (rowH + gap)
        let t = min(d.todos.count, fit(left, lineH))
        return Link(destination: d.url) {
            VStack(alignment: .leading, spacing: gap) {
                HStack(spacing: 5) {
                    Text(d.name).foregroundStyle(d.offset == 0 ? pal.acc : pal.head).widgetAccentable()
                    Text(d.date.formatted(.dateTime.day())).foregroundStyle(pal.ink)
                    Spacer(minLength: 0)
                    if d.events.count > n { Text("+\(d.events.count - n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.soft) }
                }
                .font(.system(size: 13, weight: .bold)).lineLimit(1).frame(height: headH)
                ForEach(Array(d.events.prefix(n).enumerated()), id: \.offset) {
                    EventRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal)
                }
                ForEach(Array(d.todos.prefix(t).enumerated()), id: \.offset) { i, x in
                    GlanceRow(line: GlanceLine(id: i, icon: x.pinned ? "pin.circle" : "circle", text: x.t, tint: x.pinned ? pal.acc : pal.soft), pal: pal)
                }
                if n == 0 && t == 0 {
                    Label(d.offset == 0 ? "Nothing else today" : "All clear", systemImage: d.offset == 0 ? "moon.stars" : "sun.max")
                        .font(.system(size: 13)).foregroundStyle(pal.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct WeekMedium: View {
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
                    .foregroundStyle(d.offset == 0 ? pal.paper : pal.ink).frame(width: 24, height: 24)
                    .background { if d.offset == 0 { Circle().fill(pal.head) } }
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
                            Text(timeText(ev)).font(.system(size: 11)).foregroundStyle(pal.soft).fixedSize()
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
        let all: [(WEvent, String)] = entry.upcoming.map { ($0, "") } + entry.later.map { ($0.1, $0.0.short + " ") }
        VStack(alignment: .leading, spacing: 1) {
            if let (ev, day) = all.first {
                let live = day.isEmpty && !ev.isDue && !ev.allDay && ev.start <= entry.date && ev.end > entry.date
                Text(ev.t).font(.headline).lineLimit(1).widgetAccentable()
                if live {
                    Text("Until " + clock(ev.end)).font(.caption).lineLimit(1)
                    ProgressView(timerInterval: ev.start...ev.end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.linear)
                } else {
                    Text(day + timeText(ev)).font(.caption).lineLimit(1)
                    if all.count > 1 {
                        Text((all[1].1.isEmpty ? "Then \(timeText(all[1].0)) " : all[1].1.trimmingCharacters(in: .whitespaces) + ": ") + all[1].0.t).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Maxi").font(.headline).widgetAccentable()
                Text(entry.payload == nil ? "Open Maxi to start" : "Nothing planned this week").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Seven bars, taller for busier days.
struct LockWeek: View {
    let entry: MaxiEntry
    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<7, id: \.self) { i in
                let d = entry.plan(i), n = min(5, d.events.count)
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

struct LockStreak: View {
    let entry: MaxiEntry
    let family: WidgetFamily
    var body: some View {
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill").font(.system(size: 13)).widgetAccentable()
                        Text(entry.payload?.st?.h == 1 ? entry.streakName : entry.streakName + " streak").font(.headline).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(entry.streak)").font(.system(size: 17, weight: .bold, design: .rounded))
                    }
                    HStack(spacing: 0) {
                        ForEach(Array(entry.streakDays.enumerated()), id: \.offset) { i, x in
                            VStack(spacing: 2) {
                                Image(systemName: x.1 ? "checkmark.circle.fill" : "circle").font(.system(size: 14)).opacity(x.1 ? 1 : 0.4).widgetAccentable(x.1)
                                Text(x.0.formatted(.dateTime.weekday(.narrow))).font(.system(size: 10, weight: i == 6 ? .heavy : .medium)).opacity(i == 6 ? 1 : 0.7)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: -1) {
                        Image(systemName: entry.streakToday ? "flame.fill" : "flame").font(.system(size: 13)).widgetAccentable()
                        Text("\(entry.streak)").font(.system(size: 21, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                        Text(entry.streakName).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: 46)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(entry.streakText)
    }
}

struct LockTodos: View {
    let entry: MaxiEntry
    var body: some View {
        let open = entry.today?.tn ?? 0, done = entry.payload?.hk == dayKey(entry.date) ? entry.payload?.done ?? 0 : 0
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

enum MaxiKind { case today, two, week, streak, todos, exam }

/// The drawing for one widget and size, without the system background.
struct MaxiContent: View {
    let kind: MaxiKind
    let family: WidgetFamily
    let entry: MaxiEntry
    var body: some View {
        let pal = Palette(entry.payload?.th)
        switch (kind, family) {
        case (.today, .accessoryInline):
            if let ev = entry.upcoming.first { Text("\(timeText(ev)) · \(ev.t)") }
            else if let x = entry.later.first { Text("\(x.0.short) \(timeText(x.1)) · \(x.1.t)") }
            else { Text("Nothing planned") }
        case (.today, .accessoryRectangular): LockNext(entry: entry)
        case (.today, .systemMedium): TodayMedium(entry: entry, pal: pal)
        case (.today, .systemLarge): TodayLarge(entry: entry, pal: pal)
        case (.today, _): TodaySmall(entry: entry, pal: pal)
        case (.two, _): TwoDays(entry: entry, pal: pal)
        case (.week, .accessoryRectangular): LockWeek(entry: entry)
        case (.week, .systemLarge): WeekLarge(entry: entry, pal: pal)
        case (.week, _): WeekMedium(entry: entry, pal: pal)
        case (.streak, _): LockStreak(entry: entry, family: family)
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
            .widgetURL(URL(string: "maxi://day/" + dayKey(entry.date)))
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
struct TwoDaysWidget: Widget {
    var body: some WidgetConfiguration { make("MaxiTwoDays", .two, "Next 2 days", "Today and tomorrow, side by side.", [.systemMedium]) }
}
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        make("MaxiWeek", .week, "Next 7 days", "Your week at a glance, starting today.", [.systemMedium, .systemLarge, .accessoryRectangular])
    }
}
struct StreakWidget: Widget {
    var body: some WidgetConfiguration { make("MaxiStreak", .streak, "Streak", "Study days in a row, or a habit you pick in Maxi's Settings.", [.accessoryCircular, .accessoryRectangular]) }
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
        TwoDaysWidget()
        WeekWidget()
        StreakWidget()
        TodosWidget()
        ExamWidget()
    }
}
#endif
