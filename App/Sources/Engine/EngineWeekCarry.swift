import Foundation

/// Running calorie balance of one week, Monday to Sunday: what was not eaten one day is added to
/// the next days, what was eaten on top is taken off. Every week starts again from zero.
enum EngineWeekCarry {
    struct Day: Equatable, Sendable {
        /// The day's own target, before any carry.
        var base: Double
        /// Calories logged that day; nil or 0 when nothing was logged.
        var eaten: Double?
    }

    enum Status: Equatable, Sendable {
        case counted
        /// Nothing logged: the balance goes through the day unchanged.
        case empty
        /// So little logged that the journal is unfinished rather than the day very light.
        case incomplete
    }

    struct Result: Equatable, Sendable {
        /// Added to (or taken off) the day's target.
        var carry: Double
        /// The target to follow that day.
        var target: Double
        var status: Status
        /// Balance once the day is over.
        var balanceAfter: Double
    }

    /// Under this share of its target a day counts as unfinished. Without it, a forgotten evening
    /// would hand out more than a thousand kcal the next day.
    static let incompleteShare = 0.4

    /// - Parameters:
    ///   - days: consecutive days starting on Monday.
    ///   - floor: lowest target ever shown. What it holds back stays in the balance.
    static func run(_ days: [Day], floor: Double) -> [Result] {
        var balance = 0.0
        return days.map { day in
            let target = max(min(floor, day.base), day.base + balance)
            let carry = target - day.base
            let status: Status
            if let eaten = day.eaten, eaten > 0 {
                status = eaten < day.base * incompleteShare ? .incomplete : .counted
            } else {
                status = .empty
            }
            if status == .counted, let eaten = day.eaten { balance += day.base - eaten }
            return Result(carry: carry, target: target, status: status, balanceAfter: balance)
        }
    }
}
