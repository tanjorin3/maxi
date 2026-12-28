import UIKit
import Capacitor
import WidgetKit
import ActivityKit

/// Registers Maxi's own small plugin with the web page (index.html calls it as Capacitor.Plugins.MaxiWidget).
class MaxiBridgeViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(MaxiWidgetPlugin())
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
        CAPPluginMethod(name: "taps", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "tapsDone", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "timer", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "timerEnd", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openSettings", returnType: CAPPluginReturnPromise)
    ]

    static let appGroup = "group.com.maxicalendar.app"

    /// Listens for the Apple Pencil's double tap and squeeze, which web pages can't hear.
    override public func load() {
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
        WidgetCenter.shared.reloadAllTimelines()
        call.resolve()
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
        guard #available(iOS 16.2, *), ActivityAuthorizationInfo().areActivitiesEnabled else {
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
        let content = ActivityContent(state: state, staleDate: state.end)
        Task { @MainActor in
            let live = Activity<MaxiTimerAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
            if let first = live.first {
                await first.update(content)
                for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            } else {
                _ = try? Activity.request(attributes: MaxiTimerAttributes(), content: content, pushType: nil)
            }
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
            for a in Activity<MaxiTimerAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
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
