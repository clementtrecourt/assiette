import SwiftData
import XCTest
@testable import Assiette

@MainActor
final class PlanningToolsTests: XCTestCase {
    private func store() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models),
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func profile() -> UserProfile {
        let profile = UserProfile()
        profile.calorieTarget = 2000
        profile.proteinTarget = 150
        profile.carbsTarget = 200
        profile.fatTarget = 60
        return profile
    }

    /// The whole path of the weekly balance: journal → balance → the target every screen reads.
    func testMondayLeftoverRaisesTuesdaysTarget() throws {
        let saved = UserDefaults.standard.data(forKey: ProgramPreferences.storageKey)
        defer { UserDefaults.standard.set(saved, forKey: ProgramPreferences.storageKey) }
        UserDefaults.standard.removeObject(forKey: ProgramPreferences.storageKey)
        let monday = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        let tuesday = monday.adding(days: 1)
        let profile = profile()
        var targets = WeekdayCalorieTargets()
        let week = WeekBalance.week(of: tuesday, eaten: [monday: 1800], profile: profile, targets: targets, history: TargetHistory([]), today: tuesday)
        XCTAssertEqual(week.map(\.result.target), [2000, 2200, 2000, 2000, 2000, 2000, 2000])
        for day in week { targets.carry[day.date] = day.result.carry }

        let day = profile.targets(on: tuesday.addingTimeInterval(3600 * 15), overrides: targets)
        XCTAssertEqual(day.calories, 2200)
        XCTAssertEqual(day.protein, 150)
        XCTAssertEqual(day.fat, 60)
        XCTAssertEqual(day.carbs, 250) // carbs absorb the 200 kcal
    }

    /// Special day → corrections → the targets every screen reads, then back to normal.
    func testSpecialDayLowersTheNextDaysAndCanBeUndone() throws {
        let saved = [ProgramPreferences.storageKey, WeekdayCalorieTargets.storageKey].map { ($0, UserDefaults.standard.data(forKey: $0)) }
        defer { for (key, data) in saved { UserDefaults.standard.set(data, forKey: key) } }
        for (key, _) in saved { UserDefaults.standard.removeObject(forKey: key) }
        let suite = "special-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monday = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        let store = PlanStore(defaults: defaults, today: monday)
        let profile = profile()

        SpecialDays.set(3000, on: monday, profile: profile, store: store, today: monday)
        XCTAssertEqual(store.plan.corrections, ["2030-01-08": 800, "2030-01-09": 200])
        let targets = WeekdayCalorieTargets(data: nil, plan: AssiettePlan.stored(defaults))
        let tuesday = profile.targets(on: monday.adding(days: 1), overrides: targets)
        XCTAssertEqual(tuesday.calories, 1200)
        XCTAssertEqual(tuesday.protein, 150)

        // The balance leaves the day out: it must not be corrected twice.
        let week = WeekBalance.week(of: monday, eaten: [monday: 900], profile: profile, targets: targets, history: TargetHistory([]),
                                    special: store.plan.specialDays, today: monday.adding(days: 1))
        XCTAssertEqual(week[0].eaten, 3000)
        XCTAssertEqual(week[1].result.target, 1200)

        // Changed two days later: what was already taken off counts.
        SpecialDays.set(3100, on: monday, profile: profile, store: store, today: monday.adding(days: 2))
        XCTAssertEqual(store.plan.corrections, ["2030-01-08": 800, "2030-01-09": 300])

        SpecialDays.set(nil, on: monday, profile: profile, store: store, today: monday)
        XCTAssertTrue(store.plan.specialDays.isEmpty)
        XCTAssertTrue(store.plan.corrections.isEmpty)
    }

    func testDatedTargetWinsOverTheWeekday() throws {
        let day = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        let weekdays = try JSONEncoder().encode([1: 1700])
        let targets = WeekdayCalorieTargets(data: weekdays, dated: ["2030-01-07": 3400, "2030-01-08": 5])
        XCTAssertEqual(targets.calories(on: day), 3400)
        XCTAssertEqual(targets.calories(on: day.adding(days: 7)), 1700)
        XCTAssertNil(targets.calories(on: day.adding(days: 1)), "an absurd value is dropped")
    }

    func testBackupCarriesThePlanAndAnOldArchiveKeepsIt() throws {
        let previous = PlanStore.shared.plan
        defer { PlanStore.shared.plan = previous }
        var plan = AssiettePlan()
        plan.carrySince = "2030-01-07"
        plan.datedTargets = ["2030-12-25": 3400]
        plan.specialDays = ["2030-12-24": 4000]
        plan.corrections = ["2030-12-26": 250]
        plan.phases = [RoadmapPhase(name: "Prise", start: "2030-01-01", end: "2030-03-01", kcal: 2600, slowRate: 0.1, fastRate: 0.2)]
        plan.ceilingKg = 80
        plan.waists = [.init(day: "2030-01-07", cm: 80)]
        plan.pots = [.init(name: "Casserole", grams: 760)]
        plan.batches = [.init(name: "Riz", cookedOn: "2030-01-07", cookedGrams: 1000, per100: NutrientValues([.calories: 130]))]
        PlanStore.shared.plan = plan
        let context = try store()
        let decoded = try ProfileBackupService.decode(ProfileBackupService.encode(ProfileBackupService.makeBackup(context: context)))
        XCTAssertEqual(decoded.plan, plan)

        var old = decoded
        old.plan = nil
        try ProfileBackupService.importBackup(old, mode: .replace, context: context)
        XCTAssertEqual(PlanStore.shared.plan, plan)

        var edited = decoded
        edited.plan?.ceilingKg = 81
        try ProfileBackupService.importBackup(edited, mode: .replace, context: context)
        XCTAssertEqual(PlanStore.shared.plan.ceilingKg, 81)
        XCTAssertEqual(AssiettePlan.stored().ceilingKg, 81)
    }

    /// Without a start the balance stays off with nothing on screen to say so.
    func testBalanceAlwaysHasAStart() throws {
        let suite = "plan-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let thursday = try XCTUnwrap(EngineDayKey.date("2030-01-10"))
        let nextWeek = thursday.adding(days: 7)
        let store = PlanStore(defaults: defaults, today: thursday)
        XCTAssertEqual(store.plan.carrySince, "2030-01-07")
        XCTAssertEqual(AssiettePlan.stored(defaults).carrySince, "2030-01-07")
        XCTAssertEqual(PlanStore(defaults: defaults, today: nextWeek).plan.carrySince, "2030-01-07", "the start never moves")

        store.replace(with: AssiettePlan(), today: nextWeek)
        XCTAssertEqual(store.plan.carrySince, "2030-01-14", "a restored plan without a start gets one")
        XCTAssertEqual(AssiettePlan.stored(defaults).carrySince, "2030-01-14")
        store.reset(today: thursday)
        XCTAssertEqual(store.plan.carrySince, "2030-01-07")
    }

    func testPlanWithMissingFieldsStillDecodes() throws {
        let plan = try JSONDecoder().decode(AssiettePlan.self, from: Data(#"{"ceilingKg":80,"waists":"oops"}"#.utf8))
        XCTAssertEqual(plan.ceilingKg, 80)
        XCTAssertTrue(plan.carryEnabled)
        XCTAssertTrue(plan.waists.isEmpty)
    }

    func testPotEmptiesWithItsJournalEntries() {
        let batch = AssiettePlan.Batch(name: "Riz", cookedOn: "2030-01-07", cookedGrams: 1000, per100: NutrientValues([.calories: 130]))
        let portion = JournalEntry(item: batch.item, grams: 400, day: .now, meal: .dinner)
        let other = JournalEntry(item: FoodItem(source: .custom, ref: UUID().uuidString, name: "Autre", per100: NutrientValues()), grams: 300, day: .now, meal: .dinner)
        XCTAssertEqual(PotsView.left(batch, entries: [portion, other]), 600)
        portion.grams = 1200
        XCTAssertEqual(PotsView.left(batch, entries: [portion]), 0)
    }

    func testUsualBreakfastComesFromTheJournal() {
        let oats = FoodItem(source: .openNutrition, ref: "1", name: "Avoine", per100: NutrientValues([.calories: 370]))
        let today = Date.now.startOfDay
        let entries = (1...6).map { JournalEntry(item: oats, grams: 60 + Double($0), day: today.adding(days: -$0), meal: .breakfast) }
        let foods = UsualBreakfast.foods(from: entries)
        XCTAssertEqual(foods.map(\.id), ["openNutrition:1"])
        XCTAssertEqual(foods.first?.grams, 61, "yesterday's quantity")
        XCTAssertEqual(foods.first?.isOn, true)
    }

    func testSyncReplyWithAndWithoutTraining() throws {
        let decode = { (json: String) in try JSONDecoder().decode(NutritionSync.Reply.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{"command":null,"training":[{"monday":"2030-01-07","sessions":5,"volume":58000.5}]}"#).training,
                       [TrainingWeek(monday: "2030-01-07", sessions: 5, volume: 58000.5)])
        XCTAssertNil(try decode(#"{"command":null}"#).training)
    }

    func testToolLinks() {
        XCTAssertEqual(AppTool(url: URL(string: "assiette://solver")!), .solver)
        XCTAssertNil(AppTool(url: URL(string: "assiette://unknown")!))
        XCTAssertNil(AppTool(url: URL(string: "https://solver")!))
    }
}
