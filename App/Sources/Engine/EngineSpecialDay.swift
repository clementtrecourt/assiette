import Foundation

/// A day eaten freely without logging it: it counts as one rough, large estimate, and the extra is
/// taken off the next days in small steps. A rough figure misleads the expenditure estimate less
/// than a blank or half-logged day.
enum EngineSpecialDay {
    static let defaultKcal = 4000
    static let step = 250
    static let allowedKcal = 2000...8000
    /// Most ever taken off one day.
    static let maxCut = 250.0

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
    ///   - usual: the program's daily target. No day goes under it by more than `maxCut`, so a day
    ///     already planned low is not cut twice.
    static func cuts(_ days: [Day], owed: Double, usual: Double, floor: Double) -> [Int] {
        var owed = max(0, owed)
        return days.map { day in
            if let estimate = day.estimate {
                owed += max(0, estimate - day.base)
                return 0
            }
            guard !day.isFeast else { return 0 }
            let cut = min(owed, maxCut, day.base - max(floor, usual - maxCut)).rounded()
            guard cut > 0 else { return 0 }
            owed -= cut
            return Int(cut)
        }
    }
}
