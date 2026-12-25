import Foundation

/// A day eaten freely without logging it: it counts as one rough, large estimate, and the extra is
/// taken off the next two days, then forgotten: a short effort is kept, a long one is not. A rough
/// figure misleads the expenditure estimate less than a blank or half-logged day.
enum EngineSpecialDay {
    static let defaultKcal = 4000
    static let step = 250
    static let allowedKcal = 2000...8000
    /// Corrected days after the last special day. What they cannot take back is dropped.
    static let correctedDays = 2
    /// A corrected day keeps at least this share of the usual target.
    static let lowestShare = 0.515

    struct Day: Equatable, Sendable {
        /// The day's target before any correction.
        var base: Double
        /// Estimate when the day is special, nil otherwise.
        var estimate: Double?
        /// Planned party day: its raised target is left alone.
        var isFeast = false
        /// For a day already over: what was really taken off it.
        var taken: Double?
    }

    /// Whole calories to take off each of `days` (consecutive, from the oldest special day that
    /// still matters).
    /// - Parameter usual: the program's daily target. Every corrected day stops at the same low, so a
    ///   day already planned under it is not cut again.
    static func cuts(_ days: [Day], usual: Double, floor: Double) -> [Int] {
        var owed = 0.0
        var daysLeft = 0
        let lowest = max(floor, (usual * lowestShare).rounded(.up))
        return days.map { day in
            if let estimate = day.estimate {
                owed += max(0, estimate - day.base)
                daysLeft = correctedDays
                return 0
            }
            let cut = day.taken ?? (day.isFeast ? 0 : min(owed, day.base - lowest).rounded())
            guard cut > 0, daysLeft > 0 else { return 0 }
            daysLeft -= 1
            owed = daysLeft == 0 ? 0 : max(0, owed - cut)
            return Int(cut)
        }
    }
}
