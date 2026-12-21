import UIKit
import Capacitor
import WidgetKit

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
        CAPPluginMethod(name: "set", returnType: CAPPluginReturnPromise)
    ]

    static let appGroup = "group.com.maxicalendar.app"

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
}
