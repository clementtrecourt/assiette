import Foundation

/// A day eaten freely without logging it: it counts as one rough, large estimate, and the extra is
/// taken off the very next days, as fast as `lowestShare` allows. A rough figure misleads the
/// expenditure estimate less than a blank or half-logged day.
enum EngineSpecialDay {
    static let defaultKcal = 4000
    static let step = 250
    static let allowedKcal = 2000...8000
    /// A corrected day keeps at least this share of the usual target: low enough to be
    /// done in a few days, high enough to keep training.
    static let lowestShare = 0.725

    struct Day: Equatable, Sendable {
        /// The day's target before any correction.
        var base: Double
        /// Estimate when the day is special, nil otherwise.
        var estimate: Double?
        /// Planned party day: its raised target is left alone.
        var isFeast = false
    }

    /// Whole calories to take off each of `days` (consecutive, from today).
    /// - Parameters:
    ///   - owed: extra of the special days before today, minus what was already taken off.
    ///   - usual: the program's daily target. Every corrected day stops at the same low, so a day
    ///     already planned under it is not cut again.
    static func cuts(_ days: [Day], owed: Double, usual: Double, floor: Double) -> [Int] {
        var owed = max(0, owed)
        let lowest = max(floor, (usual * lowestShare).rounded(.up))
        return days.map { day in
            if let estimate = day.estimate {
                owed += max(0, estimate - day.base)
                return 0
            }
            guard !day.isFeast else { return 0 }
            let cut = min(owed, day.base - lowest).rounded()
            guard cut > 0 else { return 0 }
            owed -= cut
            return Int(cut)
        }
    }
}
