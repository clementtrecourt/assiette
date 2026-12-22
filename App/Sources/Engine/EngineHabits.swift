import Foundation

/// What the journal already knows: the usual breakfast, and names for unnamed quick adds.
enum EngineHabits {
    struct Logged: Equatable, Sendable {
        var key: String
        var grams: Double
    }

    struct Suggestion: Equatable, Sendable {
        var key: String
        var grams: Double
        /// Often enough to be ticked from the start.
        var isUsual: Bool
    }

    static let window = 10
    static let usualShare = 0.4
    static let possibleShare = 0.2

    /// - Parameter days: one array per logged day, oldest first, only the meal of interest.
    ///   Days without that meal count: a food eaten twice in ten days is not a habit.
    static func usualMeal(_ days: [[Logged]], limit: Int = 6) -> [Suggestion] {
        let recent = days.suffix(window)
        guard recent.count >= 4 else { return [] }
        var seen: [String: (days: Int, grams: Double, order: Int)] = [:]
        var order = 0
        for day in recent {
            for (key, foods) in Dictionary(grouping: day, by: \.key) {
                let grams = foods.last?.grams ?? 0
                order += 1
                seen[key] = ((seen[key]?.days ?? 0) + 1, grams, order)
            }
        }
        let total = Double(recent.count)
        return seen
            .filter { Double($0.value.days) / total >= possibleShare && $0.value.grams > 0 }
            .sorted { ($0.value.days, $1.key) > ($1.value.days, $0.key) }
            .prefix(limit)
            .map { Suggestion(key: $0.key, grams: $0.value.grams, isUsual: Double($0.value.days) / total >= usualShare) }
    }

    /// Plausible names for a quick add, from where its calories come from. Only offered: the user picks.
    static func names(carbs: Double, protein: Double, fat: Double) -> [String] {
        let total = carbs * 4 + protein * 4 + fat * 9
        guard total > 0 else { return ["Plat préparé", "Resto", "Dessert"] }
        let g = carbs * 4 / total, p = protein * 4 / total, l = fat * 9 / total
        if p >= 0.5, l < 0.2 { return ["Shaker", "Poisson", "Poulet"] }
        if g < 0.15 { return ["Viande", "Poulet", "Œufs"] }
        if g >= 0.55, p >= 0.15 { return ["Riz poulet", "Pâtes poulet", "Sandwich"] }
        if g >= 0.75 { return ["Riz", "Pâtes", "Pain"] }
        if l >= 0.35, p >= 0.15 { return ["Burger frites", "Plat en sauce", "Pizza"] }
        if l >= 0.3 { return ["Dessert", "Viennoiserie", "Plat préparé"] }
        return ["Plat préparé", "Resto", "Sandwich"]
    }
}

/// Spreads the extra calories of planned party days over the days that follow.
enum EngineFeast {
    enum Mode: String, CaseIterable, Sendable { case none, light, full }

    static let lightPerDay = 150.0
    static let spreadDays = 5

    struct Plan: Equatable, Sendable {
        /// Target of each of the following days, in order.
        var following: [Double]
        /// Calories left uncompensated.
        var rest: Double
        /// Lasting effect on the weight, at 7,700 kcal per kg.
        var kg: Double { max(0, rest) / 7700 }
    }

    static func plan(feasts: [(kcal: Double, base: Double)], following: [Double], mode: Mode, floor: Double) -> Plan {
        let extra = max(0, feasts.reduce(0) { $0 + $1.kcal - $1.base })
        guard !following.isEmpty else { return Plan(following: [], rest: extra) }
        let perDay = extra / Double(following.count)
        let cut: Double
        switch mode {
        case .none: cut = 0
        case .light: cut = min(lightPerDay, perDay)
        case .full: cut = perDay
        }
        let targets = following.map { max(min(floor, $0), ($0 - cut).rounded()) }
        let taken = zip(following, targets).reduce(0) { $0 + $1.0 - $1.1 }
        return Plan(following: targets, rest: max(0, extra - taken))
    }
}

/// The one decision of the weekly review.
enum EngineReview {
    enum Decision: Equatable, Sendable {
        case noPhase
        /// Too early in the phase: water and food volume hide the real change.
        case wait(until: Date)
        case keep
        /// Off the planned rate only because of one or two very high days.
        case keepFixPeaks
        case add(Int)
        case remove(Int)
    }

    static let settlingDays = 21
    static let step = 100

    /// - Parameters:
    ///   - rate: measured kg per week.
    ///   - peakSurplus: calories the highest days put above their targets, over the whole week.
    ///   - surplus: calories of the whole week above its targets.
    static func decide(phase: RoadmapPhase?, today: Date, rate: Double?, surplus: Double, peakSurplus: Double,
                       zone: TimeZone = .current) -> Decision {
        guard let phase, let start = EngineDayKey.date(phase.start, zone: zone) else { return .noPhase }
        let settled = EngineDayKey.adding(settlingDays, to: start, zone: zone)
        if today < settled { return .wait(until: settled) }
        guard let rate else { return .keep }
        let slow = min(phase.slowRate, phase.fastRate), fast = max(phase.slowRate, phase.fastRate)
        let tolerance = 0.03
        if rate > fast + tolerance {
            return surplus > 0 && peakSurplus >= surplus * 0.7 ? .keepFixPeaks : .remove(step)
        }
        if rate < slow - tolerance { return .add(step) }
        return .keep
    }
}
