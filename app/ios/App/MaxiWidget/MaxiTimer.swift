import ActivityKit
import Foundation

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
