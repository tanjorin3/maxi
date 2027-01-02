import UIKit
import Capacitor
import WidgetKit
import ActivityKit
import UserNotifications

/// Registers Maxi's own small plugin with the web page (index.html calls it as Capacitor.Plugins.MaxiWidget).
class MaxiBridgeViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(MaxiWidgetPlugin())
        if let bridge { MaxiNotes.shared.attach(bridge) }
    }
}

/// Saves the planner summary the page builds (next 7 days of events and open to-dos) where the
/// Home Screen widget can read it, then asks the widget to redraw. Nothing leaves the device.
@objc(MaxiWidgetPlugin)
public class MaxiWidgetPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MaxiWidgetPlugin"
    public let jsName = "MaxiWidget"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "set", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clock", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "taps", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "tapsDone", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "timer", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "timerEnd", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "pomo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "pomoGet", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openSettings", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "badge", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "seen", returnType: CAPPluginReturnPromise)
    ]

    static let appGroup = "group.com.maxicalendar.app"

    /// Listens for the Apple Pencil's double tap and squeeze, which web pages can't hear.
    override public func load() {
        // Start or Pause was tapped on the timer widget while Maxi is running
        NotificationCenter.default.addObserver(forName: .maxiTimerTapped, object: nil, queue: .main) { [weak self] _ in
            self?.bridge?.webView?.evaluateJavaScript("window.maxiTimer&&window.maxiTimer()", completionHandler: nil)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let web = self.bridge?.webView else { return }
            let pencil = UIPencilInteraction()
            pencil.delegate = self
            web.addInteraction(pencil)
        }
    }

    /// Tells the page (window.maxiPencil in index.html), following what the person chose in Settings > Apple Pencil.
    @MainActor fileprivate func pencil(_ action: UIPencilPreferredAction) {
        guard action != .ignore else { return }
        let what = action == .switchPrevious ? "previous" : "eraser"
        bridge?.webView?.evaluateJavaScript("window.maxiPencil&&window.maxiPencil('\(what)')", completionHandler: nil)
    }

    @objc func set(_ call: CAPPluginCall) {
        guard let data = call.getString("data"), data.count < 200_000 else {
            call.reject("No data")
            return
        }
        guard let store = UserDefaults(suiteName: Self.appGroup) else {
            call.reject("App group unavailable")
            return
        }
        store.set(data, forKey: "widget")
        for key in ["h24", "dm"] { if let on = call.getBool(key) { store.set(on, forKey: key) } } // how times and dates are written (MaxiFormat)
        WidgetCenter.shared.reloadAllTimelines()
        call.resolve()
    }

    /// How this iPhone or iPad writes times and dates. Web pages can't see the 24-hour switch in iOS Settings, so the page asks here.
    @objc func clock(_ call: CAPPluginCall) {
        let hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h a"
        let day = DateFormatter.dateFormat(fromTemplate: "MMMd", options: 0, locale: .current) ?? "MMM d"
        let dayFirst = (day.firstIndex(of: "d") ?? day.endIndex) < (day.firstIndex(of: "M") ?? day.endIndex)
        call.resolve(["h24": !hour.contains("a"), "dm": dayFirst])
    }

    /// To-dos and habits checked off on a widget since Maxi was last open (WidgetTap in MaxiWidget.swift), as JSON.
    @objc func taps(_ call: CAPPluginCall) {
        call.resolve(["data": UserDefaults(suiteName: Self.appGroup)?.string(forKey: "widgetTaps") ?? "[]"])
    }

    /// Forgets the ones the page has saved in the planner: everything tapped up to `at` (ms).
    @objc func tapsDone(_ call: CAPPluginCall) {
        let at = call.getDouble("at") ?? 0
        if let store = UserDefaults(suiteName: Self.appGroup), let data = store.string(forKey: "widgetTaps")?.data(using: .utf8),
           let all = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            let rest = all.filter { (($0["at"] as? NSNumber)?.doubleValue ?? 0) > at }
            if rest.isEmpty { store.removeObject(forKey: "widgetTaps") }
            else if let out = try? JSONSerialization.data(withJSONObject: rest) { store.set(String(data: out, encoding: .utf8), forKey: "widgetTaps") }
        }
        call.resolve()
    }

    /// Starts the focus timer on the Lock Screen, or updates the one that's there (pause, resume, new colors).
    @objc func timer(_ call: CAPPluginCall) {
        guard #available(iOS 16.2, *) else {
            call.resolve()
            return
        }
        let end = call.getDouble("end") ?? 0, run = call.getBool("run") ?? false
        let theme = (call.getString("theme") ?? "").data(using: .utf8).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        let state = MaxiTimerAttributes.ContentState(
            mode: call.getString("mode") ?? "focus",
            subject: String((call.getString("subject") ?? "").prefix(60)),
            end: run && end > 0 ? Date(timeIntervalSince1970: end / 1000) : nil,
            left: max(0, call.getDouble("left") ?? 0),
            total: max(1, call.getDouble("total") ?? 1500),
            theme: theme)
        Task { @MainActor in
            await MaxiTimerLock.show(state)
            call.resolve()
        }
    }

    /// Takes the timer off the Lock Screen.
    @objc func timerEnd(_ call: CAPPluginCall) {
        guard #available(iOS 16.2, *) else {
            call.resolve()
            return
        }
        Task { @MainActor in
            await MaxiTimerLock.hide()
            call.resolve()
        }
    }

    /// Keeps the timer widget's copy in step with the page. Refused (stale) while a tap on the widget is waiting that the page hasn't taken over yet.
    @objc func pomo(_ call: CAPPluginCall) {
        guard let data = call.getString("data"), data.count < 20_000, let store = UserDefaults(suiteName: Self.appGroup) else {
            call.reject("No data")
            return
        }
        let old = MaxiPomo.load()
        if old.by == "wid", old.at > call.getDouble("seen") ?? 0 {
            call.resolve(["stale": true])
            return
        }
        store.set(data, forKey: MaxiPomo.key)
        WidgetCenter.shared.reloadTimelines(ofKind: MaxiPomo.kind)
        call.resolve(["stale": false])
    }

    @objc func pomoGet(_ call: CAPPluginCall) {
        call.resolve(["data": UserDefaults(suiteName: Self.appGroup)?.string(forKey: MaxiPomo.key) ?? "null"])
    }

    /// The number on the app icon (new things in Circles).
    @objc func badge(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().setBadgeCount(max(0, call.getInt("n") ?? 0)) { _ in call.resolve() }
    }

    /// Clears notifications about a conversation or planner that's now open.
    @objc func seen(_ call: CAPPluginCall) {
        let thread = call.getString("t") ?? "", center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { all in
            let ids = all.map(\.request).filter { !thread.isEmpty && $0.content.threadIdentifier == thread }.map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
            call.resolve()
        }
    }

    /// Opens Maxi's notification settings in the iOS Settings app.
    @objc func openSettings(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            call.resolve()
        }
    }
}

extension MaxiWidgetPlugin: UIPencilInteractionDelegate {
    public func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        pencil(UIPencilInteraction.preferredTapAction)
    }

    @available(iOS 17.5, *)
    public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        pencil(UIPencilInteraction.preferredTapAction)
    }

    @available(iOS 17.5, *)
    public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { pencil(UIPencilInteraction.preferredSqueezeAction) }
    }
}

/// The Done and Snooze buttons on reminders. They work without opening Maxi: Done is kept with the widgets' check-offs until the page
/// is open (widTaps in index.html), and Snooze brings back a quiet copy. Everything else goes to Capacitor as usual.
class MaxiNotes: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MaxiNotes()
    private weak var bridge: CAPBridgeProtocol?
    private var held: [UNNotificationResponse] = [] // a tap that started Maxi, until the page's side is ready

    /// Before launch finishes, or iOS drops a button pressed while Maxi was closed.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let done = UNNotificationAction(identifier: "done", title: "Done"), all = UNNotificationAction(identifier: "done", title: "All done")
        func snooze(_ minutes: Int) -> UNNotificationAction {
            UNNotificationAction(identifier: "snooze\(minutes)", title: minutes == 60 ? "Snooze 1 hour" : "Snooze \(minutes) minutes")
        }
        let tonight = UNNotificationAction(identifier: "tonight", title: "Remind me tonight")
        let sets: [String: [UNNotificationAction]] = [
            "mxEv5": [snooze(5)], "mxEv30": [snooze(30)],
            "mxDone": [done], "mxDone5": [done, snooze(5)], "mxDone30": [done, snooze(30)],
            "mxDue": [done, snooze(60), tonight], "mxDueM": [all, snooze(60), tonight],
            "mxDueE": [done, snooze(60)], "mxDueEM": [all, snooze(60)]
        ]
        center.setNotificationCategories(Set(sets.map { UNNotificationCategory(identifier: $0.key, actions: $0.value, intentIdentifiers: []) }))
    }

    /// Capacitor makes itself the one who hears about notifications; Maxi goes first and passes them on.
    func attach(_ bridge: CAPBridgeProtocol) {
        self.bridge = bridge
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let waiting = held
        held = []
        for response in waiting { bridge.notificationRouter.userNotificationCenter(center, didReceive: response) {} }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.content.interruptionLevel == .passive { completionHandler([.list]) } // quiet ones never pop up, in Maxi either
        else if let router = bridge?.notificationRouter { router.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler) }
        else { completionHandler([.banner, .list, .sound]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content, action = response.actionIdentifier
        if action == "done" {
            let extra = content.userInfo["cap_extra"] as? [String: Any]
            crossOff(extra?["x"] as? [String] ?? [])
            completionHandler()
        } else if action == "tonight" || action.hasPrefix("snooze") {
            var wait = (Double(action.dropFirst(6)) ?? 60) * 60
            if action == "tonight", let seven = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) {
                wait = max(3600, seven.timeIntervalSinceNow)
            }
            center.add(later(content, wait, keepButtons: action == "snooze60" || action == "tonight")) { _ in completionHandler() }
        } else if let router = bridge?.notificationRouter {
            router.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
        } else {
            held.append(response)
            completionHandler()
        }
    }

    /// The same notification again after a while, without a sound or a pop-up. Its number (1000000 and up) keeps the page from replacing it.
    private func later(_ content: UNNotificationContent, _ wait: TimeInterval, keepButtons: Bool) -> UNNotificationRequest {
        let copy = (content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        if let text = (content.userInfo["cap_extra"] as? [String: Any])?["sn"] as? String { copy.body = text }
        copy.interruptionLevel = .passive
        copy.sound = nil
        if !keepButtons { copy.categoryIdentifier = copy.categoryIdentifier.hasPrefix("mxDone") ? "mxDone" : "" }
        let id = 1_000_000 + Int(Date().timeIntervalSince1970) % 100_000_000
        return UNNotificationRequest(identifier: String(id), content: copy, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false))
    }

    /// Same shape as WidgetTap in MaxiWidget.swift; k "x" crosses a due item off.
    private func crossOff(_ items: [String]) {
        guard !items.isEmpty, let store = UserDefaults(suiteName: MaxiWidgetPlugin.appGroup) else { return }
        let old = store.string(forKey: "widgetTaps")?.data(using: .utf8).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]] } ?? []
        let at = Date().timeIntervalSince1970 * 1000
        let new: [[String: Any]] = items.compactMap { item in
            let part = item.split(separator: "|").map(String.init)
            return part.count == 2 ? ["k": "x", "i": part[0], "d": part[1], "t": "", "n": part[1], "on": true, "at": at] : nil
        }
        if let data = try? JSONSerialization.data(withJSONObject: Array((old + new).suffix(200))) { store.set(String(data: data, encoding: .utf8), forKey: "widgetTaps") }
        DispatchQueue.main.async { [weak self] in
            self?.bridge?.webView?.evaluateJavaScript("window.maxiTaps&&window.maxiTaps()", completionHandler: nil)
        }
    }
}
