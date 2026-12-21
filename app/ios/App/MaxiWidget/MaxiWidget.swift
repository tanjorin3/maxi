import WidgetKit
import SwiftUI

// Maxi's Home Screen and Lock Screen widget.
// The app (index.html, widSync()) saves the next 7 days of events and open to-dos as JSON in the
// shared app group; this only reads it. Tapping the widget opens that day in Maxi (maxi://day/YYYY-MM-DD).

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

struct WPayload: Decodable {
    let v: Int
    let days: [WDay]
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

    /// The next day after today that has something on it, for when today is clear.
    var nextDay: (Date, [WEvent])? {
        guard let p = payload else { return nil }
        let cal = Calendar.current
        for i in 1..<7 {
            guard let d = cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: date)) else { continue }
            if let day = p.days.first(where: { $0.k == dayKey(d) }) {
                let evs = day.ev.filter { !$0.crossed }
                if !evs.isEmpty { return (d, evs) }
            }
        }
        return nil
    }

    static let preview = MaxiEntry(date: Date(), payload: WPayload(v: 1, days: [
        WDay(k: dayKey(Date()), ev: [
            WEvent(t: "Biology lecture", s: Date().addingTimeInterval(1800).timeIntervalSince1970 * 1000,
                   e: Date().addingTimeInterval(7200).timeIntervalSince1970 * 1000, c: "#7c4dff", due: 0, ad: 0, x: 0),
            WEvent(t: "Shift at work", s: Date().addingTimeInterval(14400).timeIntervalSince1970 * 1000,
                   e: Date().addingTimeInterval(28800).timeIntervalSince1970 * 1000, c: "#ff5a3c", due: 0, ad: 0, x: 0),
            WEvent(t: "Essay due", s: Date().addingTimeInterval(36000).timeIntervalSince1970 * 1000,
                   e: Date().addingTimeInterval(36000).timeIntervalSince1970 * 1000, c: "#2443c9", due: 1, ad: 0, x: 0)
        ], td: [WTodo(t: "Email my advisor", p: 1), WTodo(t: "Grocery run", p: 0)], tn: 2)
    ]), sample: true)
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

private func timeText(_ ev: WEvent) -> String {
    if ev.allDay { return "All day" }
    let t = ev.start.formatted(date: .omitted, time: .shortened)
    return ev.isDue ? "Due " + t : t
}

struct EventRow: View {
    let ev: WEvent
    var compact = false
    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(ev.color).frame(width: 4, height: compact ? 26 : 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(ev.t).font(.system(size: compact ? 13 : 14, weight: .semibold)).lineLimit(1)
                    .strikethrough(ev.crossed)
                Text(timeText(ev)).font(.system(size: compact ? 11 : 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

struct DateHeader: View {
    let date: Date
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(date.formatted(.dateTime.weekday(.wide))).font(.system(size: 13, weight: .bold)).foregroundStyle(coral)
            Text(date.formatted(.dateTime.month(.abbreviated).day())).font(.system(size: 13, weight: .bold))
            Spacer(minLength: 0)
        }
    }
}

struct TodoLine: View {
    let todo: WTodo
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: todo.pinned ? "pin.circle" : "circle").font(.system(size: 12)).foregroundStyle(todo.pinned ? coral : .secondary)
            Text(todo.t).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

struct EmptyNote: View {
    let entry: MaxiEntry
    var body: some View {
        if entry.payload == nil {
            Text("Open Maxi once to see your plans here.").font(.system(size: 13)).foregroundStyle(.secondary)
        } else if let nd = entry.nextDay, let first = nd.1.first {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing else today").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(nd.0.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 12, weight: .bold)).foregroundStyle(coral)
                EventRow(ev: first, compact: true)
            }
        } else {
            Text("Nothing else today").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}

struct SmallView: View {
    let entry: MaxiEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DateHeader(date: entry.date)
            if let next = entry.upcoming.first {
                Text(next.start <= entry.date && !next.isDue && !next.allDay ? "Now" : "Next up")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                EventRow(ev: next)
                if entry.upcoming.count > 1 {
                    Text("+\(entry.upcoming.count - 1) more today").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else {
                EmptyNote(entry: entry)
            }
            Spacer(minLength: 0)
            if let n = entry.today?.tn, n > 0 {
                Label("\(n) to-do\(n == 1 ? "" : "s")", systemImage: "checkmark.circle")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(cobalt)
            }
        }
    }
}

struct ListView: View {
    let entry: MaxiEntry
    let maxEvents: Int
    let maxTodos: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DateHeader(date: entry.date)
            if entry.upcoming.isEmpty {
                EmptyNote(entry: entry)
            } else {
                ForEach(entry.upcoming.prefix(maxEvents), id: \.self) { EventRow(ev: $0, compact: maxEvents < 4) }
                if entry.upcoming.count > maxEvents {
                    Text("+\(entry.upcoming.count - maxEvents) more").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if let d = entry.today, d.tn > 0, maxTodos > 0 {
                Text("To-do").font(.system(size: 12, weight: .bold)).foregroundStyle(cobalt).padding(.top, 2)
                ForEach(d.td.prefix(maxTodos), id: \.self) { TodoLine(todo: $0) }
                if d.tn > maxTodos {
                    Text("+\(d.tn - maxTodos) more").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct MediumView: View {
    let entry: MaxiEntry
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ListView(entry: entry, maxEvents: 3, maxTodos: 0)
            if let d = entry.today, d.tn > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("To-do").font(.system(size: 13, weight: .bold)).foregroundStyle(cobalt)
                    ForEach(d.td.prefix(4), id: \.self) { TodoLine(todo: $0) }
                    if d.tn > 4 { Text("+\(d.tn - 4) more").font(.system(size: 11)).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct LockView: View {
    let entry: MaxiEntry
    var body: some View {
        if let next = entry.upcoming.first {
            VStack(alignment: .leading, spacing: 1) {
                Text(next.t).font(.headline).lineLimit(1).widgetAccentable()
                Text(timeText(next)).font(.caption).lineLimit(1)
                if let n = entry.today?.tn, n > 0 { Text("\(n) to-do\(n == 1 ? "" : "s")").font(.caption2).lineLimit(1) }
            }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text("Maxi").font(.headline).widgetAccentable()
                Text("Nothing else today").font(.caption)
            }
        }
    }
}

struct MaxiWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: MaxiEntry
    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallView(entry: entry)
            case .systemMedium: MediumView(entry: entry)
            case .systemLarge, .systemExtraLarge: ListView(entry: entry, maxEvents: 6, maxTodos: 5)
            case .accessoryInline:
                if let next = entry.upcoming.first { Text("\(timeText(next)) \(next.t)") } else { Text("Nothing else today") }
            case .accessoryRectangular: LockView(entry: entry)
            default: SmallView(entry: entry)
            }
        }
        .widgetURL(URL(string: "maxi://day/" + dayKey(entry.date)))
        .containerBackground(for: .widget) { Color(UIColor.systemBackground) }
    }
}

@main
struct MaxiWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MaxiToday", provider: MaxiProvider()) { entry in
            MaxiWidgetView(entry: entry)
        }
        .configurationDisplayName("Today in Maxi")
        .description("What's next today, and your to-dos.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}
