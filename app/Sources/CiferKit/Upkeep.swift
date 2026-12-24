import Foundation

/// How old the Linux, the browser and Tor inside the app are. The build writes down the day it fetched them.
/// Nobody is asked whether there is something newer: the question alone would tell somebody that ciferOS runs here.
public enum Upkeep {
    /// "3 weeks", when it is time to update. The browser is repaired about every two weeks.
    public static func due(since day: String?, now: Date = .now) -> String? {
        guard let day, let then = try? Date(day, strategy: .iso8601.year().month().day()) else { return nil }
        let days = Int(now.timeIntervalSince(then) / 86400)
        return days < 14 ? nil : days < 63 ? "\(days / 7) weeks" : "\(days / 30) months"
    }
}
