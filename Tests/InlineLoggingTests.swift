import SwiftData
import XCTest
@testable import Assiette

@MainActor
final class InlineLoggingTests: XCTestCase {
    private let rice = FoodItem(source: .openNutrition, ref: "1", name: "Riz cuit", per100: NutrientValues([.calories: 130]))

    private func store() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models),
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "lastGrams.\(rice.id)")
    }

    /// Digits are written at the first pause: leaving earlier must not lose them, nor write them twice
    /// or in another food.
    func testDigitsStillWaitingAreWrittenWhenTheKeypadLeaves() {
        var written: [String] = []
        let state = AppState()
        state.openKeypad(KeypadSession(id: "a", onChange: { _, _ in }, onLeave: { written.append("left a") }))
        KeypadWriter.write("a") { written.append("a 1") }
        KeypadWriter.write("a") { written.append("a 15") }
        XCTAssertEqual(written, [], "nothing at each digit")
        state.closeKeypad()
        KeypadWriter.flush()
        XCTAssertEqual(written, ["a 15", "left a"])
        KeypadWriter.write("b") { written.append("b 2") }
        KeypadWriter.write("c") { written.append("c 3") }
        XCTAssertEqual(written.last, "b 2", "another food: the first one is written before")
        KeypadWriter.flush()
        XCTAssertEqual(written.last, "c 3")
    }

    /// The docked keypad writes to the journal what was typed: what stays must be the last reading.
    func testTypingOnTheKeypadCorrectsTheEntry() throws {
        let context = try store()
        let id = QuickLog.add(rice, grams: 470, at: .now, in: context)
        let session = KeypadSession.grams(id: "food", name: "Riz cuit", unit: "g", usual: 470, current: 470) { grams in
            QuickLog.setGrams(grams ?? 470, of: id, in: context)
        }
        session.onChange("3", false)
        session.onChange("38", false)
        XCTAssertEqual(QuickLog.entry(id, in: context)?.grams, 380)
        XCTAssertEqual(session.label("38", false), "Riz cuit : 380 g")
        XCTAssertEqual(session.alternative("38", false), "Non, 38 g")
        session.onChange("38", true)
        XCTAssertEqual(QuickLog.entry(id, in: context)?.grams, 38)
        XCTAssertNil(session.alternative("380", false))
        session.onChange("", false)
        XCTAssertEqual(QuickLog.entry(id, in: context)?.grams, 470, "erasing everything restores the quantity")
    }

    func testUndoRemovesOnlyItsEntryAndSurvivesADeletedOne() throws {
        let context = try store()
        let first = QuickLog.add(rice, grams: 100, at: .now, in: context)
        let second = QuickLog.add(rice, grams: 200, at: .now, in: context)
        QuickLog.delete([first], in: context)
        QuickLog.delete([first], in: context)
        QuickLog.setGrams(300, of: first, in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<JournalEntry>()).map(\.id), [second])
    }

    func testWeighInIsOnlyAskedInTheMorningToRegularUsers() throws {
        let day = try XCTUnwrap(EngineDayKey.date("2030-01-10"))
        let morning = day.addingTimeInterval(7.5 * 3600)
        let past = (1...3).map { ProgressChartPoint(date: day.adding(days: -$0).addingTimeInterval(7 * 3600), value: 72) }
        XCTAssertTrue(WeighInCard.isDue(past, now: morning))
        XCTAssertFalse(WeighInCard.isDue(past, now: day.addingTimeInterval(15 * 3600)))
        XCTAssertFalse(WeighInCard.isDue(Array(past.prefix(2)), now: morning))
        XCTAssertFalse(WeighInCard.isDue(past + [ProgressChartPoint(date: morning, value: 72)], now: morning))
    }

    func testBreakfastUndoIdsMatchTheEntries() throws {
        let context = try store()
        let ids = UsualBreakfast.log([.init(item: rice, grams: 80, isOn: true), .init(item: rice, grams: 0, isOn: true)], in: context)
        XCTAssertEqual(ids.count, 1)
        QuickLog.delete(ids, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 0)
    }

    func testDraggedCardFindsTheSlotUnderTheFinger() {
        let frames = TodayHourFrames()
        for (hour, top) in [(7, 100.0), (8, 152), (12, 300)] { frames.set(top, for: hour) }
        XCTAssertEqual(frames.hour(at: 160), 8)
        XCTAssertEqual(frames.hour(at: 290), 8)
        XCTAssertEqual(frames.hour(at: 20), 7)
        frames.set(nil, for: 8)
        XCTAssertEqual(frames.hour(at: 160), 7)
    }
}
