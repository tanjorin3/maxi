import WidgetKit
import SwiftUI
import AppIntents

// Maxi's Home Screen and Lock Screen widgets: Today, Next 7 days, To-dos left, Countdown (the focus timer is in MaxiTimerLive.swift).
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
    var i: String? = nil // its id, and the day it was written on
    var d: String? = nil
    var pinned: Bool { (p ?? 0) == 1 }
}

struct WDay: Decodable {
    let k: String
    let ev: [WEvent]
    let td: [WTodo]
    let tn: Int
    var hb: [String]? = nil // that day's habits (missing for the first day, which has them in WPayload.hb)
    var hi: [String]? = nil // their ids, in the same order
}

/// The streak: days in a row with study or focus time, and the last day that counted.
/// `n` is what it's for ("Study", "Focus" or a habit's name, h = 1).
struct WStreak: Decodable { let cur: Int; let last: String?; var n: String? = nil; var h: Int? = nil; var i: String? = nil }
/// A habit for one day (WPayload.hk).
struct WHabit: Decodable { let t: String; let d: Int; var i: String? = nil }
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

func loadPayload() -> WPayload? {
    guard let raw = UserDefaults(suiteName: appGroup)?.string(forKey: "widget"),
          let data = raw.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(WPayload.self, from: data)
}

// MARK: - Checking things off

/// Something checked off (or back on) from a widget. The widget can't change the planner itself, so these wait in the
/// app group and Maxi takes them in the next time it's open (index.html, widTaps()); until then they're drawn on top.
struct WidgetTap: Codable, Hashable {
    let k: String  // "t" to-do, "h" habit
    let i: String  // its id ("" for an old to-do without one, found by its text)
    let d: String  // the to-do's own day, or the habit's day
    let t: String  // the to-do's text
    let n: String  // the day it was tapped
    let on: Bool
    var at: Double = 0 // when, in ms
    func same(_ o: WidgetTap) -> Bool { k == o.k && i == o.i && d == o.d && (!i.isEmpty || t == o.t) }
}

private let tapKey = "widgetTaps"
private func loadTaps() -> [WidgetTap] {
    guard let data = UserDefaults(suiteName: appGroup)?.string(forKey: tapKey)?.data(using: .utf8) else { return [] }
    return (try? JSONDecoder().decode([WidgetTap].self, from: data)) ?? []
}

struct CheckOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Check off in Maxi"
    static let isDiscoverable = false
    @Parameter(title: "Item") var item: String
    init() {}
    init(_ tap: WidgetTap) { item = (try? JSONEncoder().encode(tap)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

    func perform() async throws -> some IntentResult {
        if var tap = item.data(using: .utf8).flatMap({ try? JSONDecoder().decode(WidgetTap.self, from: $0) }) {
            tap.at = Date().timeIntervalSince1970 * 1000
            let all = loadTaps().filter { !$0.same(tap) } + [tap]
            if let data = try? JSONEncoder().encode(Array(all.suffix(200))) {
                UserDefaults(suiteName: appGroup)?.set(String(data: data, encoding: .utf8), forKey: tapKey)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
        return .result()
    }
}

/// A to-do or habit as the widgets show it, with what's been tapped on them since Maxi was last open.
struct Check {
    let text: String
    var pinned = false
    let done: Bool
    let sunk: Bool // done long enough ago to sit below the open ones
    let tap: WidgetTap // what a tap on it saves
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
    let todoCount: Int
    var name: String { offset == 0 ? "Today" : offset == 1 ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide)) }
    var short: String { offset == 1 ? "Tomorrow" : date.formatted(.dateTime.weekday(.abbreviated)) }
    var url: URL { URL(string: "maxi://day/" + dayKey(date))! }
}

private let settle: Double = 5 // seconds

struct MaxiEntry: TimelineEntry {
    let date: Date
    let payload: WPayload?
    let sample: Bool
    var taps: [WidgetTap] = []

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

    /// A tapped item stays where it was for a few seconds, so nothing jumps under the finger, then sinks.
    private func sunk(_ tap: WidgetTap?) -> Bool { tap.map { $0.at / 1000 + settle <= date.timeIntervalSince1970 } ?? true }

    /// Today's to-dos, open ones first. Pinned ones carry over from the days before, in case Maxi hasn't been opened since.
    var checks: [Check] {
        guard let days = payload?.days, let i = days.firstIndex(where: { $0.k == dayKey(date) }) else { return [] }
        let today = dayKey(date)
        let rows = days[..<i].flatMap { d in d.td.filter { $0.pinned }.map { (d.k, $0, true) } } + days[i].td.map { (days[i].k, $0, false) }
        let all: [Check] = rows.compactMap { k, x, old in
            let key = WidgetTap(k: "t", i: x.i ?? "", d: x.d ?? k, t: x.t, n: today, on: true)
            let tap = taps.first { $0.same(key) }, done = tap?.on ?? false
            if old && done && tap?.n != today { return nil }
            return Check(text: x.t, pinned: x.pinned, done: done, sunk: done && sunk(tap),
                         tap: WidgetTap(k: key.k, i: key.i, d: key.d, t: key.t, n: today, on: !done))
        }
        return all.filter { !$0.sunk } + all.filter { $0.sunk }
    }
    /// How many are still open, including any past the first few that `checks` has.
    var todoCount: Int { checks.filter { !$0.done }.count + max(0, (today?.tn ?? 0) - (today?.td.count ?? 0)) }

    var habits: [Check] {
        let k = dayKey(date), ids = today?.hi ?? []
        let list = payload?.hk == k ? payload?.hb ?? [] : (today?.hb ?? []).enumerated().map { WHabit(t: $1, d: 0, i: $0 < ids.count ? ids[$0] : nil) }
        let all = list.map { h in
            let key = WidgetTap(k: "h", i: h.i ?? "", d: k, t: h.t, n: k, on: true)
            let tap = taps.first { $0.same(key) }, done = tap?.on ?? (h.d == 1)
            return Check(text: h.t, done: done, sunk: done && sunk(tap), tap: WidgetTap(k: key.k, i: key.i, d: k, t: h.t, n: k, on: !done))
        }
        return all.filter { !$0.sunk } + all.filter { $0.sunk }
    }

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
                       todoCount: i == 0 ? todoCount : day?.tn ?? 0)
    }

    /// Everything on a day, ended or not. An overnight shift from the day before counts only while it's still on.
    func wholeDay(_ i: Int) -> [WEvent] {
        let d = offset(i)
        return (payload?.days.first { $0.k == dayKey(d) }?.ev ?? []).filter { !$0.crossed && ($0.allDay || $0.start >= d || (i == 0 && $0.end > date)) }
    }

    /// Everything after today, in order.
    var later: [(DayPlan, WEvent)] { (1..<7).flatMap { i in let p = plan(i); return p.events.map { (p, $0) } } }

    /// What's next for the Lock Screen, each with its day ("" for today). Overdue items are left to the bigger widgets.
    var lineup: [(WEvent, String)] { soonest.filter { !overdue($0) }.map { ($0, "") } + later.map { ($0.1, $0.0.short + " ") } }

    /// 0 once a whole day has been missed.
    var streak: Int {
        guard let st = payload?.st else { return 0 }
        var cur = st.cur, last = st.last ?? ""
        func before(_ k: String) -> String {
            keyFormatter.date(from: k).flatMap { Calendar.current.date(byAdding: .day, value: -1, to: $0) }.map(dayKey) ?? ""
        }
        // a habit's streak moves along when it's checked off right on the widget
        if st.h == 1, let i = st.i {
            for t in taps.filter({ $0.k == "h" && $0.i == i }).sorted(by: { $0.d < $1.d }) {
                if t.on, t.d > last { cur = last >= before(t.d) ? cur + 1 : 1; last = t.d }
                else if !t.on, t.d == last { cur = max(0, cur - 1); last = before(t.d) }
            }
        }
        return last >= dayKey(offset(-1)) ? cur : 0
    }
    var streakName: String { payload?.st?.n ?? "Study" }
    /// "5-day study streak", or "5-day streak: Gym" for a habit.
    var streakText: String {
        payload?.st?.h == 1 ? "\(streak)-day streak: \(streakName)" : "\(streak)-day \(streakName.lowercased()) streak"
    }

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
        completion(context.isPreview && p == nil ? .preview : MaxiEntry(date: Date(), payload: p, sample: false, taps: loadTaps()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MaxiEntry>) -> Void) {
        let now = Date()
        let p = loadPayload(), taps = loadTaps()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        // a new entry whenever an event starts or ends, or something comes due, so "next up" moves along on its own
        var times: Set<Date> = [now, midnight]
        for day in p?.days ?? [] {
            for ev in day.ev where !ev.allDay {
                for t in ev.isDue ? [ev.start] : [ev.start, ev.end] where t > now && t < midnight.addingTimeInterval(86400) { times.insert(t) }
            }
        }
        // once more when something just checked off sinks below the rest
        for t in taps where t.on {
            let at = Date(timeIntervalSince1970: t.at / 1000 + settle)
            if at > now { times.insert(at) }
        }
        // the big iPad one has a line for the time
        if context.family == .systemExtraLarge {
            for t in stride(from: now.timeIntervalSince1970 + 1200, to: midnight.timeIntervalSince1970, by: 1200) { times.insert(Date(timeIntervalSince1970: t)) }
        }
        let entries = times.sorted().prefix(100).map { MaxiEntry(date: $0, payload: p, sample: false, taps: taps) }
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
    var struck = false
    var tap: WidgetTap? = nil // set on what can be checked off
}

extension MaxiEntry {
    func todoLines(_ pal: Palette) -> [GlanceLine] {
        checks.enumerated().map { i, c in
            GlanceLine(id: i, icon: c.done ? "checkmark.circle.fill" : c.pinned ? "pin.circle" : "circle", text: c.text,
                       tint: c.done ? pal.head : c.pinned ? pal.acc : pal.soft, faded: c.done, struck: c.done, tap: c.tap)
        }
    }
    /// The countdown, the streak and today's habits.
    func extraLines(_ pal: Palette) -> [GlanceLine] {
        var out: [GlanceLine] = []
        if let (x, n) = exam { out.append(GlanceLine(id: 0, icon: "hourglass.bottomhalf.filled", text: "\(n <= 0 ? "Today" : n == 1 ? "Tomorrow" : "\(n) days"): \(x.t)", tint: pal.head)) }
        if streak > 0 { out.append(GlanceLine(id: 1, icon: "flame.fill", text: streakText, tint: pal.acc)) }
        for (i, h) in habits.enumerated() {
            out.append(GlanceLine(id: 2 + i, icon: h.done ? "checkmark.square.fill" : "square", text: h.text, tint: pal.head, faded: h.done, tap: h.tap.i.isEmpty ? nil : h.tap))
        }
        return out
    }
}

struct GlanceRow: View {
    let line: GlanceLine
    let pal: Palette
    var body: some View {
        if let tap = line.tap {
            // a tap anywhere on the row checks it off, or back on
            Button(intent: CheckOffIntent(tap)) { row.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else { row }
    }

    private var row: some View {
        HStack(spacing: 6) {
            Image(systemName: line.icon).font(.system(size: 12)).foregroundStyle(line.tint).frame(width: 14).widgetAccentable()
            Text(line.text).font(.system(size: 13)).strikethrough(line.struck).foregroundStyle(line.faded ? pal.soft : pal.ink).lineLimit(1)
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

/// A small name and a thin line, so what's below isn't mistaken for today ("Tomorrow") or for a to-do ("Keep working on").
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
                if !entry.checks.isEmpty || !entry.extraLines(pal).isEmpty {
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
            SectionHead(text: todos.isEmpty ? "Keep working on" : "To-do", color: pal.head, more: entry.todoCount - todos.filter { !$0.struck }.count, pal: pal)
            ForEach(todos) { GlanceRow(line: $0, pal: pal) }
            if split { DayRule(text: "Keep working on", pal: pal) }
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
        let evs = entry.upcoming.count, tds = entry.checks.count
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
                    let lines = entry.todoLines(pal).prefix(p.td)
                    SectionHead(text: "To-do", color: pal.head, more: todos - lines.filter { !$0.struck }.count, pal: pal)
                    ForEach(lines) { GlanceRow(line: $0, pal: pal) }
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

/// iPad's extra-large size: today on the left, the week by the hour on the right.
struct WeekHuge: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: MaxiEntry
    let pal: Palette
    private let chipH: CGFloat = 15, labelW: CGFloat = 32

    var body: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: 16) {
                left(g.size.height).frame(width: min(230, g.size.width * 0.29), alignment: .leading)
                Rectangle().fill(pal.soft.opacity(0.25)).frame(width: 1)
                week(g.size.height)
            }
        }
    }

    // MARK: today

    private func left(_ height: CGFloat) -> some View {
        let todos = entry.todoLines(pal), extras = entry.extraLines(pal), events = entry.upcoming
        var left = height - headH, ev = 0, td = 0, ex = 0
        func take(_ h: CGFloat) -> Bool { if left + 0.5 < h + gap { return false }; left -= h + gap; return true }
        if events.isEmpty { _ = take(lineH) }
        while ev < min(events.count, 3), take(rowH) { ev += 1 }
        if !todos.isEmpty, take(headH + gap + lineH) { td = 1; while td < min(todos.count, 2), take(lineH) { td += 1 } }
        if !extras.isEmpty, take(dayRuleH + gap + lineH) { ex = 1; while ex < min(extras.count, 3), take(lineH) { ex += 1 } }
        while td > 0, td < todos.count, take(lineH) { td += 1 }
        while ex > 0, ex < extras.count, take(lineH) { ex += 1 }
        while ev < events.count, take(rowH) { ev += 1 }
        let shown = ev < events.count ? Array(entry.soonest.prefix(ev)) : events, lines = Array(todos.prefix(td))
        let rows = max(1, ev) + (td > 0 ? td + 1 : 0) + (ex > 0 ? ex + 1 : 0)
        return VStack(alignment: .leading, spacing: spread(left, rows)) {
            DateHeader(entry: entry, pal: pal, more: events.count - ev)
            if entry.payload == nil {
                Text("Open Maxi once to see your plans here.").font(.system(size: 13)).foregroundStyle(pal.soft)
            } else if events.isEmpty {
                Text("Nothing else today").font(.system(size: 13)).foregroundStyle(pal.soft).frame(height: lineH)
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { EventRow(ev: $0.element, when: timeText($0.element, now: entry.date), pal: pal) }
            if td > 0 {
                SectionHead(text: "To-do", color: pal.head, more: entry.todoCount - lines.filter { !$0.struck }.count, pal: pal)
                ForEach(lines) { GlanceRow(line: $0, pal: pal) }
            }
            if ex > 0 {
                DayRule(text: "Keep working on", pal: pal)
                ForEach(extras.prefix(ex)) { GlanceRow(line: $0, pal: pal) }
            }
        }
    }

    // MARK: week

    /// A timed event as hours of its day, sharing the width with any that overlap it.
    private struct Block { let ev: WEvent; let from: Double; let to: Double; var lane = 0; var lanes = 1 }
    private struct Day { let plan: DayPlan; let chips: [WEvent]; let blocks: [Block] }

    private func day(_ i: Int) -> Day {
        let plan = entry.plan(i), t0 = Calendar.current.startOfDay(for: plan.date), all = entry.wholeDay(i)
        var out: [Block] = [], group = 0, ends: [Double] = []
        func close() { for j in group..<out.count { out[j].lanes = max(1, ends.count) }; group = out.count; ends = [] }
        for ev in all.filter({ !$0.isDue && !$0.allDay }).sorted(by: { $0.start < $1.start }) {
            let from = max(0, ev.start.timeIntervalSince(t0) / 3600), to = min(24, max(from + 0.5, ev.end.timeIntervalSince(t0) / 3600))
            if let last = ends.max(), last <= from { close() }
            let lane = ends.firstIndex { $0 <= from } ?? ends.count
            if lane == ends.count { ends.append(to) } else { ends[lane] = to }
            out.append(Block(ev: ev, from: from, to: to, lane: lane))
        }
        close()
        return Day(plan: plan, chips: all.filter { $0.isDue || $0.allDay }, blocks: out)
    }

    private func week(_ height: CGFloat) -> some View {
        let days = (0..<7).map { day($0) }, blocks = days.flatMap { $0.blocks }
        let lo = min(8, blocks.map { $0.from.rounded(.down) }.min() ?? 8), hi = max(20, blocks.map { $0.to.rounded(.up) }.max() ?? 20)
        let chips = min(2, days.map { $0.chips.count }.max() ?? 0), top = 40 + CGFloat(chips) * (chipH + 2) + 6
        let hour = max(1, height - top) / CGFloat(hi - lo)
        let marks = Array(stride(from: 0, through: 24, by: 4)).filter { Double($0) >= lo && Double($0) < hi }
        return HStack(alignment: .top, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ForEach(marks, id: \.self) { h in
                    Text(hourName(h)).font(.system(size: 9)).foregroundStyle(pal.soft).lineLimit(1).fixedSize().frame(height: 10)
                        .offset(y: top + CGFloat(Double(h) - lo) * hour - 5)
                }
            }
            .frame(width: labelW, height: height, alignment: .topTrailing)
            ForEach(days, id: \.plan.offset) { d in
                Link(destination: d.plan.url) { column(d, height, top: top, lo: lo, hour: hour, marks: marks) }
            }
        }
    }

    private func hourName(_ h: Int) -> String {
        (Calendar.current.date(bySettingHour: h % 24, minute: 0, second: 0, of: entry.date) ?? entry.date).formatted(.dateTime.hour())
    }

    private func column(_ d: Day, _ height: CGFloat, top: CGFloat, lo: Double, hour: CGFloat, marks: [Int]) -> some View {
        let today = d.plan.offset == 0, full = mode == .fullColor, shown = d.chips.count > 2 ? 1 : d.chips.count
        let y: (Double) -> CGFloat = { top + CGFloat(max(0, $0 - lo)) * hour }
        return GeometryReader { g in
            ZStack(alignment: .topLeading) {
                if today { RoundedRectangle(cornerRadius: 8).fill(pal.head.opacity(0.06)) }
                ForEach(marks, id: \.self) { h in Rectangle().fill(pal.soft.opacity(0.18)).frame(height: 1).offset(y: y(Double(h))) }
                VStack(spacing: 2) {
                    Text(d.plan.date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10, weight: .semibold)).foregroundStyle(pal.soft).frame(height: 12)
                    Text(d.plan.date.formatted(.dateTime.day())).font(.system(size: 14, weight: .bold))
                        .foregroundStyle(today && full ? pal.paper : pal.ink).frame(width: 24, height: 24)
                        .background { if today { Circle().fill(pal.head.opacity(full ? 1 : 0.3)) } }
                    ForEach(Array(d.chips.prefix(shown).enumerated()), id: \.offset) { _, ev in
                        label(ev, lines: 1).frame(height: chipH).background(ev.color.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 3.5))
                    }
                    if d.chips.count > shown {
                        Text("+\(d.chips.count - shown)").font(.system(size: 10, weight: .semibold)).foregroundStyle(pal.soft).frame(height: chipH)
                    }
                }
                .frame(width: g.size.width)
                ForEach(Array(d.blocks.enumerated()), id: \.offset) { _, b in
                    let w = g.size.width / CGFloat(b.lanes), h = y(b.to) - y(b.from) - 1
                    if h > 3 {
                        label(b.ev, lines: max(1, Int((h - 2) / 11.5)), top: true)
                            .frame(width: max(1, w - 1), height: h, alignment: .topLeading)
                            .background(b.ev.color.opacity(0.2)).background(pal.paper).clipShape(RoundedRectangle(cornerRadius: 4))
                            .opacity(today && b.ev.end <= entry.date ? 0.5 : 1)
                            .offset(x: CGFloat(b.lane) * w, y: y(b.from))
                    }
                }
                if today {
                    let now = entry.date.timeIntervalSince(Calendar.current.startOfDay(for: entry.date)) / 3600
                    if now >= lo { Rectangle().fill(pal.acc).frame(height: 1.5).offset(y: min(height - 1.5, y(now))).widgetAccentable() }
                }
            }
        }
        .frame(maxWidth: .infinity).frame(height: height)
    }

    private func label(_ ev: WEvent, lines: Int, top: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(ev.color).frame(width: 2.5).widgetAccentable()
            // never more lines than words, so a long word isn't split in two
            Text(ev.t).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(pal.ink)
                .lineLimit(min(lines, max(1, ev.t.split(separator: " ").count))).minimumScaleFactor(0.85)
                .padding(.leading, 3).padding(.top, top ? 1 : 0)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: top ? .topLeading : .leading)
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
        let open = entry.todoCount, done = (entry.payload?.hk == dayKey(entry.date) ? entry.payload?.done ?? 0 : 0) + entry.checks.filter { $0.done }.count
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
        case (.week, .systemExtraLarge): WeekHuge(entry: entry, pal: pal)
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
        make("MaxiToday", .today, "Today in Maxi", "What's next, with to-dos and habits you can check off.",
             [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        make("MaxiWeek", .week, "Next 7 days", "Your week at a glance, starting today.", [.systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular])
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
        TimerWidget()
        MaxiTimerLive()
    }
}
#endif
