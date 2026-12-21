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
        ("two-medium", .two, .systemMedium, CGSize(width: 338, height: 158)),
        ("week-medium", .week, .systemMedium, CGSize(width: 338, height: 158)),
        ("week-large", .week, .systemLarge, CGSize(width: 338, height: 354)),
        ("lock-next", .today, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-week", .week, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-exam-wide", .exam, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-streak-wide", .streak, .accessoryRectangular, CGSize(width: 160, height: 72)),
        ("lock-streak", .streak, .accessoryCircular, CGSize(width: 72, height: 72)),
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
    print("done")
}
MainActor.assumeIsolated { renderAll() }
