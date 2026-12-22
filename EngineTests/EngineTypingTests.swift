import XCTest
@testable import AssietteEngine

final class EngineTypingTests: XCTestCase {
    func testThreeDigitsAreEnough() {
        XCTAssertEqual(EngineTyping.weight("225", last: 73.6), .init(text: "72,25", kg: 72.25, needsConfirmation: false))
        XCTAssertEqual(EngineTyping.weight("995", last: 70.1), .init(text: "69,95", kg: 69.95, needsConfirmation: false))
        XCTAssertEqual(EngineTyping.weight("010", last: 79.9), .init(text: "80,10", kg: 80.1, needsConfirmation: false))
        XCTAssertEqual(EngineTyping.weight("525", last: 104.8), .init(text: "105,25", kg: 105.25, needsConfirmation: false))
    }

    func testTypingEveryDigitAlsoWorks() {
        XCTAssertEqual(EngineTyping.weight("7", last: 73.6)?.text, "7–,––")
        XCTAssertEqual(EngineTyping.weight("722", last: 73.6), .init(text: "72,2–", kg: nil, needsConfirmation: false))
        XCTAssertEqual(EngineTyping.weight("7225", last: 73.6)?.kg, 72.25)
        // 77.2 could be both: the fourth digit settles it.
        XCTAssertEqual(EngineTyping.weight("772", last: 77.5)?.kg, 77.72)
        XCTAssertEqual(EngineTyping.weight("7725", last: 77.5)?.kg, 77.25)
        XCTAssertEqual(EngineTyping.weight("10525", last: 104.8)?.kg, 105.25)
    }

    func testPartialAndFarReadings() {
        XCTAssertEqual(EngineTyping.weight("22", last: 73.6), .init(text: "72,2–", kg: nil, needsConfirmation: false))
        XCTAssertEqual(EngineTyping.weight("8125", last: 73.6)?.needsConfirmation, true)
        XCTAssertEqual(EngineTyping.weight("125", last: 73.6)?.needsConfirmation, true)
        XCTAssertNil(EngineTyping.weight("", last: 73.6))
        XCTAssertNil(EngineTyping.weight("225", last: 0))
    }

    /// Any realistic day-to-day change must be read back exactly.
    func testEveryReadingWithinToleranceRoundTrips() {
        for last in stride(from: 45.0, through: 130, by: 0.35) {
            for change in stride(from: -2.0, through: 2, by: 0.05) {
                let cents = Int(((last + change) * 100).rounded())
                let digits = String(format: "%03d", cents % 1000)
                let read = EngineTyping.weight(digits, last: last)
                if let kg = read?.kg { XCTAssertEqual(kg, Double(cents) / 100, accuracy: 1e-9, "\(digits) after \(last)") }
                let full = EngineTyping.weight(String(cents), last: last)
                XCTAssertEqual(full?.kg ?? 0, Double(cents) / 100, accuracy: 1e-9, "\(cents) after \(last)")
            }
        }
    }

    func testLeftOutZeros() {
        XCTAssertEqual(EngineTyping.grams("47", usual: 470), 470)
        XCTAssertEqual(EngineTyping.grams("470", usual: 470), 470)
        XCTAssertEqual(EngineTyping.grams("14", usual: 94), 140)
        XCTAssertEqual(EngineTyping.grams("95", usual: 80), 95)
        XCTAssertEqual(EngineTyping.grams("12", usual: 10), 12)
        XCTAssertEqual(EngineTyping.grams("4", usual: 470), 4)
        XCTAssertEqual(EngineTyping.grams("", usual: 470), 0)
        XCTAssertEqual(EngineTyping.dailyCalories("24", usual: 2620), 2400)
        XCTAssertEqual(EngineTyping.dailyCalories("262", usual: 2620), 2620)
        XCTAssertEqual(EngineTyping.dailyCalories("1850", usual: 2620), 1850)
    }

    func testSuggestionsFollowHourHabitAndPreviousFood() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2030, month: 1, day: day, hour: hour, minute: minute))!
        }
        var logs: [EngineSuggestions.Log] = []
        for day in 1...6 {
            logs.append(.init(key: "oats", time: at(day, 7), grams: 80))
            logs.append(.init(key: "rice", time: at(day, 19), grams: Double(200 + day % 2 * 100)))
            logs.append(.init(key: "chicken", time: at(day, 19, 5), grams: 150))
        }
        XCTAssertEqual(EngineSuggestions.rank(logs, now: at(7, 7), calendar: calendar).first, "oats")
        XCTAssertNotEqual(EngineSuggestions.rank(logs, now: at(7, 19), calendar: calendar).first, "oats")
        logs.append(.init(key: "rice", time: at(7, 19), grams: 300))
        XCTAssertEqual(EngineSuggestions.rank(logs, now: at(7, 19, 1), calendar: calendar).first, "chicken")
        XCTAssertEqual(EngineSuggestions.quantities(logs, of: "rice"), [300, 200])
        XCTAssertTrue(EngineSuggestions.rank([], now: at(7, 7), calendar: calendar).isEmpty)
    }
}
