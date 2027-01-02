import ActivityKit
import AppIntents
import Foundation
import UserNotifications
import WidgetKit

/// The focus timer on the Lock Screen and in the Dynamic Island. Compiled into both the app (MaxiBridge.swift
/// starts and updates it) and the widget (MaxiTimerLive.swift draws it), so the two always agree on what it carries.
@available(iOS 16.1, *) // the app still runs on iOS 16.0
struct MaxiTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "focus", "short" or "long"
        var mode: String
        /// What the person is working on, or empty.
        var subject: String
        /// When this round ends, or nil while paused.
        var end: Date?
        /// Seconds left while paused.
        var left: Double
        /// Seconds in the whole round.
        var total: Double
        /// The widgets' colors (paper, ink, soft, head, acc), each [light, dark].
        var theme: [String: [String]]
    }
}

@available(iOS 16.2, *)
enum MaxiTimerLock {
    /// Starts the timer on the Lock Screen, or updates the one that's there.
    static func show(_ state: MaxiTimerAttributes.ContentState) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: state.end)
        let live = Activity<MaxiTimerAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let first = live.first {
            await first.update(content)
            for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        } else {
            _ = try? Activity.request(attributes: MaxiTimerAttributes(), content: content, pushType: nil)
        }
    }

    static func hide() async {
        for a in Activity<MaxiTimerAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}

// MARK: - The timer widget's copy of the timer

/// The timer as the page last had it (tmData() in index.html), kept in the app group so the widget can show it and its button can
/// start and pause it while Maxi is closed. What the button did is marked by = "wid" until the page has taken it over (tmPull()).
struct MaxiPomo: Codable {
    /// A focus round that ended without the page, for it to log. `end` in ms, `min` minutes.
    struct Round: Codable { var end: Double; var min: Double; var sub: String }
    var m = "focus"        // "focus", "short" or "long"
    var tot = 1500.0       // seconds in this round
    var left = 1500.0      // seconds left while not running
    var end = 0.0          // when it ends, in ms, while running
    var run = false
    var count = 0          // focus rounds so far; every 4th is followed by a long break
    var sub = ""           // what's picked in the page's list
    var s = ""             // its name, empty for general focus
    var lens = ["focus": 25.0, "short": 5.0, "long": 15.0] // minutes
    var day = ""           // the day n and min are about
    var n = 0              // focus sessions that day
    var min = 0.0          // and their minutes
    var on = true          // the Lock Screen timer and its alert are switched on in Maxi
    var by = "app"
    var at = 0.0           // when the widget's button was last tapped, in ms
    var log: [Round] = []

    enum Phase { case ready, running, paused, done }

    static let group = "group.com.maxicalendar.app", key = "pomo", kind = "MaxiTimer"
    static func load() -> MaxiPomo {
        UserDefaults(suiteName: group)?.string(forKey: key)?.data(using: .utf8).flatMap { try? JSONDecoder().decode(MaxiPomo.self, from: $0) } ?? MaxiPomo()
    }
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.group)?.set(String(data: data, encoding: .utf8), forKey: Self.key)
    }

    static func dayKey(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    var endDate: Date { Date(timeIntervalSince1970: end / 1000) }
    func ended(_ now: Date) -> Bool { run && endDate <= now }
    func minutes(_ mode: String) -> Double { Swift.max(1, lens[mode] ?? (mode == "focus" ? 25 : mode == "long" ? 15 : 5)) }

    /// The round that follows, waiting to be started; a focus round that just ended is counted, like finish() in the page.
    func next() -> MaxiPomo {
        var p = self
        if m == "focus" {
            let k = Self.dayKey(endDate)
            if p.day != k { p.day = k; p.n = 0; p.min = 0 }
            p.n += 1
            p.min += tot / 60
            p.count += 1
            p.log = Array((p.log + [Round(end: end, min: (tot / 6).rounded() / 10, sub: sub)]).suffix(50))
            p.m = p.count % 4 == 0 ? "long" : "short"
        } else { p.m = "focus" }
        p.tot = p.minutes(p.m) * 60
        p.left = p.tot
        p.run = false
        p.end = 0
        return p
    }

    /// What to show at a moment. "Time's up" stays for an hour, then the next round is simply ready.
    func phase(_ now: Date) -> (Phase, MaxiPomo) {
        if ended(now) { return (now < endDate.addingTimeInterval(3600) ? .done : .ready, next()) }
        if run { return (.running, self) }
        return (left < tot - 0.5 ? .paused : .ready, self)
    }

    /// The button. `start` is what it said, so a tap on a widget that's a moment behind never does the opposite.
    mutating func tap(start: Bool, now: Date) -> Bool {
        let over = ended(now)
        if start {
            if run && !over { return false }
            if over { self = next() }
            run = true
            end = ((now.timeIntervalSince1970 + Swift.max(1, left)) * 1000).rounded()
        } else {
            guard run, !over else { return false }
            left = endDate.timeIntervalSince(now)
            run = false
            end = 0
        }
        by = "wid"
        at = (now.timeIntervalSince1970 * 1000).rounded()
        return true
    }

    /// The alert at the end, in the same words as tmText() in the page.
    func alert() -> (title: String, body: String) {
        func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
        if m != "focus" { return ("Break's over! 💪", s.isEmpty ? "Ready for another round?" : "Ready to get back to \(s)?") }
        let mins = num(tot / 60), rest = num(minutes((count + 1) % 4 == 0 ? "long" : "short"))
        return ("Time's up! 🎉", "\(mins) minute\(mins == "1" ? "" : "s") of \(s.isEmpty ? "focus" : s) done — take a \(rest) minute break")
    }
}

extension Notification.Name { static let maxiTimerTapped = Notification.Name("maxiTimerTapped") }

/// Start and Pause on the timer widget. Being a LiveActivityIntent in both the app and the widget, iOS runs it inside the app
/// (in the background, without opening it), which is what lets it put the timer on the Lock Screen and schedule the alert.
@available(iOS 17.0, *)
struct TimerTapIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or pause the focus timer"
    static let isDiscoverable = false
    @Parameter(title: "Start") var start: Bool
    init() {}
    init(start: Bool) { self.start = start }

    func perform() async throws -> some IntentResult {
        var p = MaxiPomo.load()
        if p.tap(start: start, now: Date()) {
            p.save()
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ["900"]) // the page's number for this alert
            if p.on {
                await MaxiTimerLock.show(.init(mode: p.m, subject: String(p.s.prefix(60)), end: p.run ? p.endDate : nil,
                                               left: p.run ? 0 : p.left, total: p.tot, theme: Self.theme()))
                if p.run, await center.notificationSettings().authorizationStatus == .authorized {
                    let c = UNMutableNotificationContent(), words = p.alert()
                    c.title = words.title
                    c.body = words.body
                    c.sound = .default
                    c.userInfo = ["cap_extra": ["go": "timer"]]
                    let wait = Swift.max(1, p.endDate.timeIntervalSinceNow)
                    try? await center.add(UNNotificationRequest(identifier: "900", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
                }
            }
            NotificationCenter.default.post(name: .maxiTimerTapped, object: nil)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: MaxiPomo.kind)
        return .result()
    }

    /// The widgets' colors, from the copy the page saved for them.
    private static func theme() -> [String: [String]] {
        struct Saved: Decodable { let th: [String: [String]]? }
        return UserDefaults(suiteName: MaxiPomo.group)?.string(forKey: "widget")?.data(using: .utf8)
            .flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }?.th ?? [:]
    }
}

/// How this person writes times and dates: Settings > Clock and Dates in Maxi, saved by the app with the widgets' copy.
/// Until Maxi has been opened once with this version, it's the phone's own way.
enum MaxiFormat {
    private static func flag(_ key: String) -> Bool? { UserDefaults(suiteName: MaxiPomo.group)?.object(forKey: key) as? Bool }
    private static func text(_ d: Date, _ format: String, fixed: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = fixed ? Locale(identifier: "en_US_POSIX") : .current // fixed: the phone's own 24-hour switch doesn't change it
        f.dateFormat = format
        return f.string(from: d)
    }
    /// "5:00 PM" or "17:00"
    static func time(_ d: Date) -> String {
        guard let h24 = flag("h24") else { return d.formatted(date: .omitted, time: .shortened) }
        return text(d, h24 ? "HH:mm" : "h:mm a", fixed: true)
    }
    /// "5 PM" or "17:00"
    static func hour(_ d: Date) -> String {
        guard let h24 = flag("h24") else { return d.formatted(.dateTime.hour()) }
        return text(d, h24 ? "HH:mm" : "h a", fixed: true)
    }
    /// "Dec 8" or "8 Dec"
    static func day(_ d: Date) -> String {
        guard let first = flag("dm") else { return d.formatted(.dateTime.month(.abbreviated).day()) }
        return text(d, first ? "d MMM" : "MMM d")
    }
    /// "Tuesday, Dec 8" or "Tuesday, 8 Dec"
    static func longDay(_ d: Date) -> String {
        guard let first = flag("dm") else { return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) }
        return text(d, first ? "EEEE, d MMM" : "EEEE, MMM d")
    }
}
