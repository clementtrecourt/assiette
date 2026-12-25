import XCTest
@testable import AssietteEngine

final class EnginePlanningTests: XCTestCase {
    private let zone = TimeZone(identifier: "Europe/Paris")!
    private func day(_ key: String) -> Date { EngineDayKey.date(key, zone: zone)! }

    // MARK: Weekly balance

    private func carry(_ eaten: [Double?], base: Double = 2000) -> [EngineWeekCarry.Result] {
        EngineWeekCarry.run(eaten.map { .init(base: base, eaten: $0) }, floor: 1200)
    }

    func testWhatIsNotEatenIsAddedToTheNextDay() {
        let week = carry([1800, nil])
        XCTAssertEqual(week.map(\.target), [2000, 2200])
        XCTAssertEqual(week[1].carry, 200)
    }

    func testBalanceRunsOverTheWholeWeek() {
        // +200, then 100 over the raised target, then exactly on target.
        XCTAssertEqual(carry([1800, 2300, 1900, nil]).map(\.target), [2000, 2200, 1900, 2000])
        // Eating the raised target settles it.
        XCTAssertEqual(carry([1800, 2200, nil]).map(\.target), [2000, 2200, 2000])
    }

    func testEmptyAndUnfinishedDaysAreIgnored() {
        let week = carry([1800, nil, 300, nil])
        XCTAssertEqual(week.map(\.target), [2000, 2200, 2200, 2200])
        XCTAssertEqual(week.map(\.status), [.counted, .empty, .incomplete, .empty])
    }

    func testFloorHoldsBackTheRestForLater() {
        let week = carry([3800, 1200, nil])
        XCTAssertEqual(week[1].target, 1200)
        // 1,800 over, 800 given back on Tuesday, 1,000 still to give back.
        XCTAssertEqual(week[1].balanceAfter, -1000)
        XCTAssertEqual(week[2].target, 1200)
    }

    func testABaseUnderTheFloorIsKept() {
        XCTAssertEqual(carry([nil], base: 1000).first?.target, 1000)
    }

    // MARK: Meal solver

    private typealias M = EngineMealSolver.Macros
    private let rice = M(kcal: 130, carbs: 28.2, protein: 2.7, fat: 0.3)
    private let chicken = M(kcal: 141, carbs: 0, protein: 30, fat: 2)
    private let corn = M(kcal: 86, carbs: 19, protein: 3.2, fat: 1.3)
    private let oil = M(kcal: 884, carbs: 0, protein: 0, fat: 100)

    private func dinner() -> [EngineMealSolver.Food] {
        [(rice, 300.0), (chicken, 150), (corn, 140), (oil, 10)].map { EngineMealSolver.food(per100: $0.0, usual: $0.1) }
    }

    func testSolverReachesTheTarget() {
        let target = M(kcal: 1100, carbs: 150, protein: 60, fat: 25)
        let foods = EngineMealSolver.solve(dinner(), target: target)
        let total = EngineMealSolver.total(foods)
        XCTAssertEqual(total.kcal, 1100, accuracy: 25)
        XCTAssertEqual(total.protein, 60, accuracy: 6)
        XCTAssertEqual(total.fat, 25, accuracy: 6)
        for food in foods {
            XCTAssertEqual(food.grams.truncatingRemainder(dividingBy: food.step), 0)
            XCTAssertTrue((0...food.maximum).contains(food.grams))
        }
    }

    func testLockedFoodIsLeftAlone() {
        var foods = dinner()
        foods[0].grams = 120
        foods[0].isLocked = true
        let solved = EngineMealSolver.solve(foods, target: M(kcal: 800, carbs: 90, protein: 60, fat: 20))
        XCTAssertEqual(solved[0].grams, 120)
        XCTAssertNotEqual(solved[1].grams + solved[2].grams + solved[3].grams, 300)
    }

    func testNothingLeftGivesNothing() {
        let total = EngineMealSolver.total(EngineMealSolver.solve(dinner(), target: M()))
        XCTAssertEqual(total.kcal, 0, accuracy: 30)
    }

    func testSolverIsFastEnoughForASlider() {
        let foods = (0..<8).map { EngineMealSolver.food(per100: [rice, chicken, corn, oil][$0 % 4], usual: 100) }
        let start = Date()
        _ = EngineMealSolver.solve(foods, target: M(kcal: 1500, carbs: 200, protein: 80, fat: 30))
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5) // debug build; far less in release
    }

    // MARK: Roadmap

    private var phases: [RoadmapPhase] {
        [RoadmapPhase(name: "Prise", start: "2030-01-01", end: "2030-03-31", kcal: 2600, slowRate: 0.1, fastRate: 0.2),
         RoadmapPhase(name: "Sèche", start: "2030-04-01", end: "2030-04-28", kcal: 2000, slowRate: -0.4, fastRate: -0.5)]
    }

    func testDayKeysRoundTripAcrossDaylightSaving() {
        for key in ["2030-03-30", "2030-03-31", "2030-04-01", "2030-10-27", "2028-02-29"] {
            XCTAssertEqual(EngineDayKey.string(day(key), zone: zone), key)
        }
        XCTAssertNil(EngineDayKey.date("2030-02-30", zone: zone))
        XCTAssertNil(EngineDayKey.date("demain", zone: zone))
        XCTAssertEqual(EngineDayKey.days(from: day("2030-03-30"), to: day("2030-04-01"), zone: zone), 2)
    }

    func testProjectionStopsAtTheCeilingThenCuts() throws {
        let p = EngineRoadmap.project(phases: phases, from: day("2030-01-08"), kg: 80, ceilingKg: 81, zone: zone)
        XCTAssertEqual(p.ceilingEarliest, day("2030-02-12")) // 1 kg at 0.2 kg/week = 35 days
        XCTAssertEqual(p.ceilingLatest, day("2030-03-19"))   // 1 kg at 0.1 kg/week = 70 days
        XCTAssertEqual(p.gainEnd, day("2030-03-31"))
        let end = try XCTUnwrap(p.points.last)
        XCTAssertEqual(end.date, day("2030-04-28"))
        XCTAssertEqual(end.high, 81 - 1.6, accuracy: 1e-6)
        XCTAssertEqual(end.low, 81 - 2, accuracy: 1e-6)
    }

    func testMeasuredRateOnlyReplacesTheCurrentPhase() throws {
        let p = EngineRoadmap.project(phases: phases, from: day("2030-01-08"), kg: 80, ceilingKg: 81, measuredRate: 0.7, zone: zone)
        XCTAssertEqual(p.ceilingEarliest, day("2030-01-18"))
        XCTAssertEqual(p.ceilingEarliest, p.ceilingLatest)
        XCTAssertEqual(try XCTUnwrap(p.points.last).high, 79.4, accuracy: 1e-6)
    }

    func testProjectionAlreadyAboveTheCeilingDoesNotJumpDown() {
        let p = EngineRoadmap.project(phases: phases, from: day("2030-01-08"), kg: 82, ceilingKg: 81, zone: zone)
        XCTAssertEqual(p.points[1].high, 82, accuracy: 1e-6)
        XCTAssertEqual(p.points[1].low, 82, accuracy: 1e-6)
    }

    func testFinishedPlanHasNoProjection() {
        XCTAssertTrue(EngineRoadmap.project(phases: phases, from: day("2031-01-01"), kg: 80, ceilingKg: nil, zone: zone).points.isEmpty)
    }

    func testMeasuredRateComparesSevenDayAverages() throws {
        var weights: [Date: Double] = [:]
        for i in 0..<14 { weights[EngineDayKey.adding(-i, to: day("2030-01-14"), zone: zone)] = 80 - Double(i) * 0.1 }
        XCTAssertEqual(try XCTUnwrap(EngineRoadmap.measuredRate(weights, on: day("2030-01-14"), zone: zone)), 0.7, accuracy: 1e-9)
        XCTAssertNil(EngineRoadmap.measuredRate(weights, on: day("2030-01-08"), zone: zone))
    }

    // MARK: Scale noise

    func testJumpIsComparedWithPastJumps() throws {
        let changes = (1...100).map { Double($0) / 50 }
        XCTAssertEqual(EngineScaleNoise.read(0.5, among: changes)?.verdict, .usual)
        XCTAssertEqual(EngineScaleNoise.read(-1.6, among: changes)?.verdict, .large)
        XCTAssertEqual(try XCTUnwrap(EngineScaleNoise.read(1.96, among: changes)), .init(count: 3, total: 100, verdict: .rare))
        XCTAssertNil(EngineScaleNoise.read(1, among: [0.1, 0.2]))
    }

    func testChangesSkipMissingDays() {
        let weights = [day("2030-01-01"): 80.0, day("2030-01-02"): 80.5, day("2030-01-04"): 79]
        XCTAssertEqual(EngineScaleNoise.changes(weights, zone: zone), [0.5])
    }

    // MARK: Habits

    func testUsualMealKeepsFrequentFoodsWithTheirLastQuantity() {
        let days: [[EngineHabits.Logged]] = (0..<10).map { i in
            var foods = [EngineHabits.Logged(key: "oats", grams: 60 + Double(i))]
            if i % 2 == 0 { foods.append(.init(key: "banana", grams: 94)) }
            if i < 2 { foods.append(.init(key: "jam", grams: 20)) }
            if i == 9 { foods.append(.init(key: "crepe", grams: 80)) }
            return foods
        }
        XCTAssertEqual(EngineHabits.usualMeal(days), [
            .init(key: "oats", grams: 69, isUsual: true),
            .init(key: "banana", grams: 94, isUsual: true),
            .init(key: "jam", grams: 20, isUsual: false),
        ])
        XCTAssertTrue(EngineHabits.usualMeal(Array(days.prefix(3))).isEmpty)
    }

    func testQuickAddNamesFollowTheMacros() {
        XCTAssertEqual(EngineHabits.names(carbs: 210, protein: 78, fat: 7).first, "Riz poulet")
        XCTAssertEqual(EngineHabits.names(carbs: 3, protein: 25, fat: 19).first, "Viande")
        XCTAssertEqual(EngineHabits.names(carbs: 130, protein: 60, fat: 84).first, "Burger frites")
        XCTAssertFalse(EngineHabits.names(carbs: 0, protein: 0, fat: 0).isEmpty)
    }

    // MARK: Feasts

    func testFeastModes() {
        let feasts = [(kcal: 3000.0, base: 2000.0), (kcal: 3000, base: 2000)]
        let next = Array(repeating: 2000.0, count: 5)
        let none = EngineFeast.plan(feasts: feasts, following: next, mode: .none, floor: 1200)
        XCTAssertEqual(none.following, next)
        XCTAssertEqual(none.rest, 2000)
        let light = EngineFeast.plan(feasts: feasts, following: next, mode: .light, floor: 1200)
        XCTAssertEqual(light.following, Array(repeating: 1850, count: 5))
        XCTAssertEqual(light.rest, 1250)
        let full = EngineFeast.plan(feasts: feasts, following: next, mode: .full, floor: 1200)
        XCTAssertEqual(full.following, Array(repeating: 1600, count: 5))
        XCTAssertEqual(full.kg, 0)
        XCTAssertEqual(EngineFeast.plan(feasts: feasts, following: [1300], mode: .full, floor: 1200).following, [1200])
    }

    // MARK: Special days

    private func cuts(_ days: [EngineSpecialDay.Day]) -> [Int] {
        EngineSpecialDay.cuts(days, usual: 2000, floor: 1000)
    }

    func testSpecialDayIsTakenOffTheNextTwoDaysThenForgotten() {
        let after = Array(repeating: EngineSpecialDay.Day(base: 2000), count: 4)
        XCTAssertEqual(cuts([.init(base: 2000, estimate: 3400)] + after), [0, 970, 430, 0, 0])
        XCTAssertEqual(cuts([.init(base: 2000, estimate: 5000)] + after), [0, 970, 970, 0, 0])
    }

    func testTwoFeastsInARowAreFollowedByTwoCorrectedDays() {
        let days: [EngineSpecialDay.Day] = [.init(base: 2900, estimate: 4750, isFeast: true), .init(base: 2900, estimate: 4250, isFeast: true),
                                            .init(base: 2350), .init(base: 2350), .init(base: 2620)]
        XCTAssertEqual(EngineSpecialDay.cuts(days, usual: 2620, floor: 1200), [0, 0, 1000, 1000, 0])
    }

    /// Days already over keep their correction, and one that had none does not use up a day.
    func testPastDaysCountWithWhatWasReallyTakenOff() {
        let special = EngineSpecialDay.Day(base: 2000, estimate: 5000)
        XCTAssertEqual(cuts([special, .init(base: 2000, taken: 500), .init(base: 2000), .init(base: 2000)]), [0, 500, 970, 0])
        XCTAssertEqual(cuts([special, .init(base: 2000, taken: 500), .init(base: 2000, taken: 500), .init(base: 2000)]), [0, 500, 500, 0])
        XCTAssertEqual(cuts([special, .init(base: 2000, taken: 0), .init(base: 2000), .init(base: 2000)]), [0, 0, 970, 970])
    }

    func testFeastsLowDaysAndSpecialDaysAreNotCut() {
        let days: [EngineSpecialDay.Day] = [.init(base: 2000, estimate: 2300), .init(base: 3000, isFeast: true), .init(base: 1000),
                                            .init(base: 2000, estimate: 3200), .init(base: 1900), .init(base: 2000)]
        XCTAssertEqual(cuts(days), [0, 0, 0, 0, 870, 630])
    }

    func testSpecialDayKeepsTheFloorAndNeverAddsCalories() {
        XCTAssertEqual(EngineSpecialDay.cuts([.init(base: 1300, estimate: 2200), .init(base: 1300), .init(base: 1100)], usual: 1300, floor: 1200), [0, 100, 0])
        XCTAssertEqual(cuts([.init(base: 2000)]), [0])
        XCTAssertEqual(cuts([.init(base: 2500, estimate: 2000), .init(base: 2000)]), [0, 0])
    }

    // MARK: Review

    func testReviewDecision() {
        let phase = phases[0]
        func decide(_ rate: Double?, surplus: Double = 0, peak: Double = 0, on key: String = "2030-02-04") -> EngineReview.Decision {
            EngineReview.decide(phase: phase, today: day(key), rate: rate, surplus: surplus, peakSurplus: peak, zone: zone)
        }
        XCTAssertEqual(decide(0.7, on: "2030-01-10"), .wait(until: day("2030-01-22")))
        XCTAssertEqual(decide(0.15), .keep)
        XCTAssertEqual(decide(0.4), .remove(100))
        XCTAssertEqual(decide(0.4, surplus: 1200, peak: 1200), .keepFixPeaks)
        XCTAssertEqual(decide(0.0), .add(100))
        XCTAssertEqual(decide(nil), .keep)
        XCTAssertEqual(EngineReview.decide(phase: nil, today: day("2030-02-04"), rate: 1, surplus: 0, peakSurplus: 0, zone: zone), .noPhase)
    }
}
