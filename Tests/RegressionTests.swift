import SwiftData
import XCTest
@testable import Assiette

/// Defects that put wrong numbers in the journal or lost data without a word.
@MainActor
final class RegressionTests: XCTestCase {
    private var savedDefaults: [String: Any?] = [:]
    private var savedPlan = AssiettePlan()
    private let keys = [ProgramPreferences.storageKey, WeekdayCalorieTargets.storageKey, CoachingSettings.collaborativeKey]

    override func setUp() async throws {
        for key in keys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        savedPlan = PlanStore.shared.plan
    }

    override func tearDown() async throws {
        for (key, value) in savedDefaults { UserDefaults.standard.set(value, forKey: key) }
        PlanStore.shared.plan = savedPlan
    }

    private func store() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models),
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    // MARK: The engine

    /// Accueil does not run the engine again when food is logged today.
    func testTodaysFoodDoesNotChangeTheEngine() throws {
        let context = try store(), today = Date.now.startOfDay
        let profile = UserProfile.current(in: context)
        let food = FoodItem(source: .custom, ref: "a", name: "Riz", per100: NutrientValues([.calories: 130]))
        for offset in 1...20 {
            context.insert(JournalEntry(item: food, grams: 1800, day: today.adding(days: -offset), meal: .lunch))
            context.insert(WeightEntry(date: today.adding(days: -offset).addingTimeInterval(7 * 3600), kg: 75 + Double(offset % 3) / 10))
        }
        let before = CoachingService.snapshot(profile: profile, context: context)
        context.insert(JournalEntry(item: food, grams: 900, day: today, meal: .lunch))
        XCTAssertEqual(CoachingService.snapshot(profile: profile, context: context), before)
        XCTAssertEqual(before.scale.count, 20)
        context.insert(JournalEntry(item: food, grams: 900, day: today.adding(days: -1), meal: .dinner))
        XCTAssertNotEqual(CoachingService.snapshot(profile: profile, context: context), before)
    }

    // MARK: The right day

    func testFoodGoesToTodayAfterMidnightAndFromTheOtherTabs() throws {
        let state = AppState()
        let evening = state.today, morning = evening.adding(days: 1).addingTimeInterval(7 * 3600)
        state.selectedTab = .today
        state.rollOver(now: morning)
        XCTAssertEqual(state.selectedDay, morning.startOfDay, "the journal left on today follows midnight")

        state.selectedDay = evening.adding(days: -5).startOfDay
        state.rollOver(now: morning.addingTimeInterval(3600))
        XCTAssertEqual(state.selectedDay, evening.adding(days: -5).startOfDay, "a day being read stays on screen")
        XCTAssertEqual(state.addTabContext.day, state.selectedDay)
        state.selectedTab = .progress
        XCTAssertEqual(state.addTabContext.day, Date.now.startOfDay, "Accueil always adds to today")
        state.rollOver(now: morning, returnsToToday: true)
        XCTAssertEqual(state.selectedDay, morning.startOfDay)
    }

    // MARK: Targets

    /// A check-in on Wednesday must not turn two days eaten on target into an excess.
    func testANewTargetDoesNotRewriteThePastDaysOfTheWeek() throws {
        let monday = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        let profile = UserProfile()
        profile.calorieTarget = 2300
        func checkIn(_ day: Date, _ kcal: Double) -> CoachingCheckIn {
            let row = CoachingCheckIn(date: day, kindRaw: "weekly")
            row.calorieTarget = kcal
            return row
        }
        let history = TargetHistory([checkIn(monday.adding(days: 2), 2300), checkIn(monday.adding(days: -5), 2500)])
        let week = WeekBalance.week(of: monday, eaten: [monday: 2500, monday.adding(days: 1).startOfDay: 2500], profile: profile,
                                    targets: WeekdayCalorieTargets(), history: history, special: [:], today: monday.adding(days: 2))
        XCTAssertEqual(week.map(\.base), [2500, 2500, 2300, 2300, 2300, 2300, 2300])
        XCTAssertEqual(week[2].result.target, 2300)
    }

    func testPastDaysKeepTheirHighAndLowTargets() throws {
        let monday = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        var preferences = ProgramPreferences()
        preferences.distribution = .shift
        preferences.highDays = [5, 6]
        preferences.shiftPercent = 20
        let profile = UserProfile()
        profile.calorieTarget = 2600
        let before = CoachingCheckIn(date: monday.adding(days: -7), kindRaw: "weekly")
        before.calorieTarget = 2500
        let now = CoachingCheckIn(date: monday.adding(days: 2), kindRaw: "weekly")
        now.calorieTarget = 2600
        let history = TargetHistory([before, now])
        XCTAssertEqual(history.calories(on: monday, profile: profile, preferences: preferences, overrides: WeekdayCalorieTargets()),
                       preferences.weekCalories(average: 2500)[0])
        XCTAssertEqual(history.calories(on: monday.adding(days: 5), profile: profile, preferences: preferences, overrides: WeekdayCalorieTargets()),
                       preferences.weekCalories(average: 2600)[5])
    }

    func testANewGoalInTheSameDirectionStartsFromZero() throws {
        let profile = UserProfile()
        profile.goal = .lose
        profile.targetWeightKg = 75
        let old = CoachingCheckIn(date: Date.now.adding(days: -200), kindRaw: "program")
        old.goalRaw = WeightGoal.lose.rawValue
        old.trendKg = 90
        var snapshot = CoachingSnapshot()
        snapshot.trendKg = 80
        let start = AssiettePlan.GoalStart(day: EngineDayKey.string(.now), kg: 80, goal: WeightGoal.lose.rawValue)
        let progress = try XCTUnwrap(DashboardGoalProgress.compute(profile: profile, checkIns: [old], weights: [], snapshot: snapshot, goalStart: start))
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.distance(from: 74), 0, "past the goal, nothing is left")
        XCTAssertEqual(progress.distance(from: 77), 2)
    }

    /// Going from one quantity to the next must not lose the way back.
    func testLeavingTheKeypadForSomethingElseStillOffersToUndo() {
        let state = AppState()
        var left: [String] = []
        for id in ["a", "b"] {
            var session = KeypadSession(id: id, label: { _, _ in "" }, onChange: { _, _ in })
            session.onLeave = { left.append(id) }
            state.openKeypad(session)
        }
        XCTAssertEqual(left, ["a"])
        state.closeKeypad()
        XCTAssertEqual(left, ["a", "b"])
    }

    func testCountdownAnnouncesTheDayTheCheckInIsReallyDue() throws {
        // Friday 11 January 2030, check-in done by hand, usual day Monday.
        let friday = try XCTUnwrap(EngineDayKey.date("2030-01-11"))
        let profile = UserProfile()
        profile.hasCompletedOnboarding = true
        profile.manualTargets = false
        profile.checkInWeekday = 2
        profile.lastCheckInDate = friday
        for offset in 1...7 {
            let day = friday.adding(days: offset)
            let due = day.adding(days: CoachingService.daysUntilCheckIn(profile: profile, today: day))
            XCTAssertTrue(CoachingService.isCheckInDue(profile: profile, today: due), "announced on \(EngineDayKey.string(due))")
        }
    }

    func testChangesAreNotNamedAfterALongerPeriodThanTheHistory() {
        XCTAssertEqual(InsightChange.table((0..<31).map(Double.init)).map(\.days), [3, 7, 14, 30])
        XCTAssertEqual(InsightChange.table([80, 79.5]).map(\.days), [3])
    }

    // MARK: Personal foods

    func testACorrectedRecipeIsLoggedWithItsNewValues() throws {
        let context = try store()
        let recipe = CustomFood(name: "Pâtes", per100: NutrientValues([.calories: 100]))
        context.insert(recipe)
        let old = recipe.item
        let first = QuickLog.add(old, grams: 100, at: .now, in: context)
        recipe.per100 = NutrientValues([.calories: 150])
        let second = QuickLog.add(old, grams: 100, at: .now, in: context)
        XCTAssertEqual(QuickLog.entry(first, in: context)?.nutrients.calories, 100, "what was eaten does not change")
        XCTAssertEqual(QuickLog.entry(second, in: context)?.nutrients.calories, 150)
        UserDefaults.standard.removeObject(forKey: "lastGrams.\(old.id)")
    }

    func testDeletedEntryComesBackAsItWas() throws {
        let context = try store()
        let item = FoodItem(source: .openNutrition, ref: "1", name: "Riz", per100: NutrientValues([.calories: 130]))
        let time = Date.now.adding(days: -1)
        let entry = JournalEntry(item: item, grams: 80, day: time, meal: .dinner, at: time)
        context.insert(entry)
        let undo = QuickLog.remove(entry, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 0)
        undo.action()
        let back = try XCTUnwrap(context.fetch(FetchDescriptor<JournalEntry>()).first)
        XCTAssertEqual([back.grams, back.createdAt.timeIntervalSince(time)], [80, 0])
        XCTAssertEqual(back.meal, .dinner)
        XCTAssertEqual(back.day, time.startOfDay)
    }

    // MARK: Backups

    func testMergingTheSameBackupTwiceAddsNothing() throws {
        let context = try store()
        for offset in 0..<20 {
            let date = Date(timeIntervalSince1970: 1_800_000_000 + Double(offset) * 86_400.37)
            context.insert(WeightEntry(date: date, kg: 72.4))
            let water = WaterEntry(day: date, ml: 250)
            water.createdAt = date
            context.insert(water)
        }
        try context.save()
        let backup = try ProfileBackupService.decode(ProfileBackupService.encode(ProfileBackupService.makeBackup(context: context)))
        let result = try ProfileBackupService.importBackup(backup, mode: .merge, context: context)
        XCTAssertEqual([result.weights, result.water], [0, 0])
    }

    func testMergingAddsWhatThePlanLacksAndKeepsTheRest() throws {
        var mine = AssiettePlan(), other = AssiettePlan()
        mine.waists = [.init(day: "2030-01-07", cm: 80)]
        other.waists = [.init(day: "2030-01-07", cm: 99), .init(day: "2030-01-14", cm: 81)]
        other.pots = [.init(name: "Casserole", grams: 760)]
        let merged = mine.adding(other)
        XCTAssertEqual(merged.waists.map(\.cm), [80, 81])
        XCTAssertEqual(merged.pots.count, 1)
        XCTAssertEqual(merged.adding(other), merged)
    }

    /// A mistyped section used to come out empty, and erased that section on the phone.
    func testAReplacementWithABrokenSectionIsRefused() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = Data(#"{"version":1,"app":"Assiette","checkIns":[{"date":"2030-01-07T00:00:00Z","expenditure":"beaucoup"}]}"#.utf8)
        XCTAssertNoThrow(try decoder.decode(ProfileBackup.self, from: json), "old files stay readable")
        decoder.userInfo[ProfileBackup.isStrict] = true
        XCTAssertThrowsError(try decoder.decode(ProfileBackup.self, from: json))
    }
}
