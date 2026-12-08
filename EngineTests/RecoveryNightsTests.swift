import Foundation
import XCTest
@testable import AssietteEngine

final class RecoveryNightsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func segment(_ from: Date, _ to: Date, _ kind: SleepSegment.Kind, _ source: String = "watch") -> SleepSegment {
        SleepSegment(start: from, end: to, kind: kind, source: source)
    }

    func testNightGoesToTheMorningItEndsAndCountsStagesOnce() {
        let nights = RecoveryNights.nights([
            segment(at(7, 22, 30), at(8, 7), .inBed),
            segment(at(7, 23), at(8, 1), .core),
            segment(at(8, 1), at(8, 2), .deep),
            segment(at(8, 2), at(8, 2, 15), .awake),
            segment(at(8, 2, 15), at(8, 6, 45), .rem),
        ], calendar: calendar)
        XCTAssertEqual(nights.count, 1)
        let night = nights[0]
        XCTAssertEqual(night.day, calendar.startOfDay(for: at(8, 12)))
        XCTAssertEqual(night.asleepMinutes, 120 + 60 + 270)
        XCTAssertEqual(night.deepMinutes, 60)
        XCTAssertEqual(night.awakeMinutes, 15)
        XCTAssertEqual(night.inBedMinutes, 510)
        XCTAssertEqual(night.start, at(7, 23))
        XCTAssertEqual(night.end, at(8, 6, 45))
    }

    func testOverlappingSourcesAreNotAddedAndStagedSourceWins() {
        let nights = RecoveryNights.nights([
            segment(at(7, 23), at(8, 6), .core, "watch"),
            segment(at(7, 22), at(8, 7, 30), .asleep, "phone"),
        ], calendar: calendar)
        XCTAssertEqual(nights.map(\.asleepMinutes), [420])
    }

    func testNapsAreLeftOutAndAfterMidnightStartsStayOnTheSameMorning() {
        let nights = RecoveryNights.nights([
            segment(at(8, 14), at(8, 15), .asleep),
            segment(at(9, 1, 30), at(9, 8), .asleep),
        ], calendar: calendar)
        XCTAssertEqual(nights.map(\.day), [calendar.startOfDay(for: at(9, 12))])
        XCTAssertEqual(nights.first?.asleepMinutes, 390)
    }

    func testNightlyMeansOnlyUseSamplesInsideTheNight() {
        let night = RecoveryNights.nights([segment(at(7, 23), at(8, 7), .asleep)], calendar: calendar)
        let means = RecoveryNights.nightlyMeans(
            [(at(8, 3), 40), (at(8, 5), 60), (at(8, 18), 20)], nights: night)
        XCTAssertEqual(means[night[0].day], 50)
    }

    func testMergeReplacesRecentDaysAndKeepsOlderOnes() {
        var old = RecoveryDay(day: calendar.startOfDay(for: at(1, 12)))
        old.steps = 1000
        var stale = RecoveryDay(day: calendar.startOfDay(for: at(6, 12)))
        stale.steps = 2000
        var fresh = RecoveryDay(day: calendar.startOfDay(for: at(6, 12)))
        fresh.steps = 9000
        let empty = RecoveryDay(day: calendar.startOfDay(for: at(7, 12)))
        let merged = RecoveryNights.merge([old, stale], [fresh, empty], since: calendar.startOfDay(for: at(5, 12)))
        XCTAssertEqual(merged.map(\.steps), [1000, 9000])
    }
}
