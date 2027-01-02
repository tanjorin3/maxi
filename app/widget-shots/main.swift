// Draws every Maxi widget to PNG inside the iOS Simulator (see .github/workflows/widgets.yml).
// Usage: render <out folder> <name.json>...   Each is drawn as of 2:40 PM on its first day.
import SwiftUI
import WidgetKit

@MainActor func renderAll() {
    let args = CommandLine.arguments, out = args[1]
    let shots: [(String, MaxiKind, WidgetFamily, CGSize)] = [
        ("today-small", .today, .systemSmall, CGSize(width: 158, height: 158)),
        ("today-medium", .today, .systemMedium, CGSize(width: 338, height: 158)),
        ("today-medium-se", .today, .systemMedium, CGSize(width: 321, height: 148)),
        ("today-large", .today, .systemLarge, CGSize(width: 338, height: 354)),
        ("week-medium", .week, .systemMedium, CGSize(width: 338, height: 158)),
        ("week-large", .week, .systemLarge, CGSize(width: 338, height: 354)),
        ("week-ipad", .week, .systemExtraLarge, CGSize(width: 716, height: 344)),
        ("lock-next", .today, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-week", .week, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-exam-wide", .exam, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-todos", .todos, .accessoryCircular, CGSize(width: 72, height: 72)),
        ("lock-exam", .exam, .accessoryCircular, CGSize(width: 72, height: 72)),
    ]
    let cal = Calendar.current
    for file in args.dropFirst(2) {
        guard let data = FileManager.default.contents(atPath: file), let p = try? JSONDecoder().decode(WPayload.self, from: data) else {
            print("CANNOT READ \(file)"); exit(1)
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let now = (cal.date(byAdding: .minute, value: 14 * 60 + 40, to: f.date(from: p.days[0].k)!))!
        let entry = MaxiEntry(date: now, payload: p, sample: false)
        let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        // "h24" and "dm" in the file, like the app saves them (MaxiFormat)
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], store = UserDefaults(suiteName: MaxiPomo.group)
        for key in ["h24", "dm"] { if let on = raw?[key] as? Bool { store?.set(on, forKey: key) } else { store?.removeObject(forKey: key) } }
        for (id, kind, family, size) in shots {
            let lock = id.hasPrefix("lock")
            for scheme in lock ? [ColorScheme.dark] : [.light, .dark] {
                let view = MaxiContent(kind: kind, family: family, entry: entry)
                    .padding(lock ? 0 : 16).frame(width: size.width, height: size.height)
                    .background { if !lock { Palette(p.th).paper } }
                    .foregroundStyle(lock ? Color.white : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: lock ? 0 : 23, style: .continuous))
                    .environment(\.colorScheme, scheme)
                let r = ImageRenderer(content: view)
                r.scale = 3
                guard let png = r.uiImage?.pngData() else { print("NO IMAGE \(id)"); continue }
                try! png.write(to: URL(fileURLWithPath: "\(out)/\(name)-\(id)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }
    // the focus timer's Lock Screen card, in the theme of the last file and in plain colors
    let th = args.last.flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? JSONDecoder().decode(WPayload.self, from: $0) }?.th
    let theme = th.map { ["paper": $0.paper, "ink": $0.ink, "soft": $0.soft, "head": $0.head, "acc": $0.acc] } ?? [:]
    let end = Date(timeIntervalSince1970: 1_798_156_800)
    let timers: [(String, TimerState, Bool)] = [
        ("focus", TimerState(mode: "focus", subject: "Pharmacology exam", end: end, left: 1093, total: 1500, theme: theme), false),
        ("paused", TimerState(mode: "focus", subject: "Pharmacology exam", end: nil, left: 1093, total: 1500, theme: theme), false),
        ("break", TimerState(mode: "short", subject: "", end: end, left: 200, total: 300, theme: theme), false),
        ("done", TimerState(mode: "focus", subject: "Pharmacology exam", end: end, left: 0, total: 1500, theme: theme), true),
    ]
    for (id, state, done) in timers {
        for scheme in [ColorScheme.light, .dark] {
            let r = ImageRenderer(content: TimerCard(state: state, done: done).frame(width: 370)
                .background(state.color("paper", scheme)).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .environment(\.colorScheme, scheme))
            r.scale = 3
            if let png = r.uiImage?.pngData() { try! png.write(to: URL(fileURLWithPath: "\(out)/timer-\(id)-\(scheme == .dark ? "dark" : "light").png")) }
        }
    }
    // the timer widget
    var ready = MaxiPomo(); ready.s = "Bio exam"; ready.day = MaxiPomo.dayKey(end); ready.n = 2; ready.min = 50
    var running = ready; running.run = true; running.end = (end.timeIntervalSince1970 + 1112) * 1000
    var paused = ready; paused.left = 1112
    var over = ready; over.run = true; over.end = end.timeIntervalSince1970 * 1000
    for (id, p) in [("ready", ready), ("running", running), ("paused", paused), ("done", over)] {
        for (size, family, w) in [("small", WidgetFamily.systemSmall, 158.0), ("medium", .systemMedium, 338.0)] {
            for scheme in [ColorScheme.light, .dark] {
                let r = ImageRenderer(content: PomoView(entry: PomoEntry(date: end, pomo: p), family: family, pal: Palette(th))
                    .padding(16).frame(width: w, height: 158).background(Palette(th).paper)
                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous)).environment(\.colorScheme, scheme))
                r.scale = 3
                if let png = r.uiImage?.pngData() { try! png.write(to: URL(fileURLWithPath: "\(out)/pomo-\(size)-\(id)-\(scheme == .dark ? "dark" : "light").png")) }
            }
        }
    }
    print("done")
}
MainActor.assumeIsolated { renderAll() }
