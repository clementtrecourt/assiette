import Foundation
import Observation

/// Everything the planning tools store besides the journal: weekly balance, dated targets
/// (parties), long-term phases, waist, cooking pots. One JSON value, saved in UserDefaults and
/// carried by backups and the server archive. Days are "yyyy-MM-dd" (`EngineDayKey`).
struct AssiettePlan: Codable, Equatable, Sendable {
    struct Waist: Codable, Equatable, Identifiable, Sendable {
        var day: String
        var cm: Double
        var id: String { day }
    }

    struct Pot: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        /// Weight of the empty pot.
        var grams: Double
    }

    /// Something cooked once and eaten over several meals. What is left is the cooked weight minus
    /// the journal entries that point to `id`, so editing or deleting an entry corrects it.
    struct Batch: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        var cookedOn: String
        var cookedGrams: Double
        var per100: NutrientValues
        var isFinished = false

        var item: FoodItem {
            FoodItem(source: .custom, ref: id.uuidString, name: name, per100: per100)
        }
    }

    /// Where the current goal starts from. The program history cannot tell: two losses in a row look
    /// like a single one there.
    struct GoalStart: Codable, Equatable, Sendable {
        var day: String
        var kg: Double
        /// `WeightGoal` raw value.
        var goal: String
    }

    var goalStart: GoalStart?
    var carryEnabled = true
    /// First day of the first week that uses the balance: older days keep the target they had.
    var carrySince: String?
    var datedTargets: [String: Int] = [:]
    /// Days eaten without logging, with their estimated calories.
    var specialDays: [String: Int] = [:]
    /// Calories taken off the days after a special day (`SpecialDays.corrected`).
    var corrections: [String: Int] = [:]
    var phases: [RoadmapPhase] = []
    var ceilingKg: Double?
    /// Waist gain, in cm since the first measurement of the phase, that ends a gain.
    var waistLimitCm: Double = 2.5
    var goalLowKg: Double?
    var goalHighKg: Double?
    var waists: [Waist] = []
    var pots: [Pot] = []
    var batches: [Batch] = []

    init() {}

    /// Lenient, so a field added later (or missing from a server edit) never drops the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        goalStart = try? c.decodeIfPresent(GoalStart.self, forKey: .goalStart)
        carryEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .carryEnabled)) ?? true
        carrySince = try? c.decodeIfPresent(String.self, forKey: .carrySince)
        datedTargets = (try? c.decodeIfPresent([String: Int].self, forKey: .datedTargets)) ?? [:]
        specialDays = (try? c.decodeIfPresent([String: Int].self, forKey: .specialDays)) ?? [:]
        corrections = (try? c.decodeIfPresent([String: Int].self, forKey: .corrections)) ?? [:]
        phases = (try? c.decodeIfPresent([RoadmapPhase].self, forKey: .phases)) ?? []
        ceilingKg = try? c.decodeIfPresent(Double.self, forKey: .ceilingKg)
        waistLimitCm = (try? c.decodeIfPresent(Double.self, forKey: .waistLimitCm)) ?? 2.5
        goalLowKg = try? c.decodeIfPresent(Double.self, forKey: .goalLowKg)
        goalHighKg = try? c.decodeIfPresent(Double.self, forKey: .goalHighKg)
        waists = (try? c.decodeIfPresent([Waist].self, forKey: .waists)) ?? []
        pots = (try? c.decodeIfPresent([Pot].self, forKey: .pots)) ?? []
        batches = (try? c.decodeIfPresent([Batch].self, forKey: .batches)) ?? []
    }

    func phase(on day: Date) -> RoadmapPhase? {
        let key = EngineDayKey.string(day)
        return phases.first { $0.start <= key && key <= $0.end }
    }

    /// First waist measurement of the current phase (or the oldest one) and the latest.
    func waistChange(on day: Date = .now) -> (first: Waist, last: Waist)? {
        let sorted = waists.sorted { $0.day < $1.day }
        guard let last = sorted.last else { return nil }
        let start = phase(on: day)?.start ?? ""
        return (sorted.first { $0.day >= start } ?? last, last)
    }

    /// The balance starts with the current week when the plan has no start yet.
    func started(on today: Date) -> AssiettePlan {
        guard carrySince == nil else { return self }
        var plan = self
        plan.carrySince = EngineDayKey.string(today.startOfDay.adding(days: -CoachingFormat.mondayIndex(of: today)))
        return plan
    }

    /// Adds what `other` knows and this plan does not (merged backup): nothing already here changes.
    func adding(_ other: AssiettePlan) -> AssiettePlan {
        var plan = self
        plan.waists = (waists + other.waists.filter { new in !waists.contains { $0.day == new.day } }).sorted { $0.day < $1.day }
        plan.pots += other.pots.filter { new in !pots.contains { $0.id == new.id } }
        plan.batches += other.batches.filter { new in !batches.contains { $0.id == new.id } }
        plan.datedTargets.merge(other.datedTargets) { mine, _ in mine }
        plan.specialDays.merge(other.specialDays) { mine, _ in mine }
        if phases.isEmpty {
            plan.phases = other.phases
            plan.ceilingKg = ceilingKg ?? other.ceilingKg
            plan.goalLowKg = goalLowKg ?? other.goalLowKg
            plan.goalHighKg = goalHighKg ?? other.goalHighKg
        }
        return plan
    }

    static let storageKey = "plan.data"

    private static let memo = DecodeMemo<AssiettePlan>()

    static func stored(_ defaults: UserDefaults = .standard) -> AssiettePlan {
        defaults.data(forKey: storageKey).flatMap { data in
            memo.value(data) { try? JSONDecoder().decode(AssiettePlan.self, from: $0) }
        } ?? AssiettePlan()
    }
}

/// Live copy of the plan for the screens. Every change is saved at once.
@Observable
@MainActor
final class PlanStore {
    static let shared = PlanStore()

    var plan: AssiettePlan {
        didSet {
            guard plan != oldValue else { return }
            save()
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, today: Date = .now) {
        self.defaults = defaults
        let stored = AssiettePlan.stored(defaults)
        let started = stored.started(on: today)
        plan = started
        // `didSet` does not run here, and a start that is not saved would move every week.
        if started != stored { write(started) }
    }

    /// Takes a restored plan, which may come from before the balance had a start.
    func replace(with plan: AssiettePlan, today: Date = .now) {
        self.plan = plan.started(on: today)
    }

    func reset(today: Date = .now) {
        plan = AssiettePlan().started(on: today)
    }

    private func save() {
        write(plan)
        NotificationCenter.default.post(name: NutritionSync.syncNow, object: nil)
    }

    private func write(_ plan: AssiettePlan) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(plan) else { return }
        defaults.set(data, forKey: AssiettePlan.storageKey)
    }
}
