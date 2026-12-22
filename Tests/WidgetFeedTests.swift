import SwiftData
import XCTest
@testable import Assiette

@MainActor
final class WidgetFeedTests: XCTestCase {
    private let rice = WidgetFeed.Food(key: "openNutrition:1", name: "Riz", unit: "g", quantities: [470, 200],
                                       per100: .init(kcal: 130, carbs: 28, protein: 3, fat: 0), icon: "")

    override func setUp() {
        WidgetFeed.container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() {
        if let folder = WidgetFeed.container { try? FileManager.default.removeItem(at: folder) }
        WidgetFeed.container = nil
    }

    func testTapsGoThroughTheQuantitiesThenTakeTheFoodBack() throws {
        let now = Date.now
        try WidgetTap.cycle(rice, now: now)
        XCTAssertEqual(WidgetTap.all().map(\.grams), [470])
        try WidgetTap.cycle(rice, now: now.addingTimeInterval(5))
        XCTAssertEqual(WidgetTap.all().map(\.grams), [200])
        try WidgetTap.cycle(rice, now: now.addingTimeInterval(10))
        XCTAssertTrue(WidgetTap.all().isEmpty)
        // Long after, the same food is another serving.
        try WidgetTap.cycle(rice, now: now)
        try WidgetTap.cycle(rice, now: now.addingTimeInterval(WidgetTap.correctionDelay + 1))
        XCTAssertEqual(WidgetTap.all().map(\.grams), [470, 470])
    }

    func testCollectingPutsEachTapOnceInTheJournal() throws {
        let context = ModelContext(try ModelContainer(for: Schema(AppSchema.models),
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let item = FoodItem(source: .openNutrition, ref: "1", name: "Riz", per100: NutrientValues([.calories: 130]))
        context.insert(JournalEntry(item: item, grams: 300, day: Date.now.adding(days: -1), meal: .dinner))
        try context.save()
        let time = Date.now.addingTimeInterval(-3600)
        let tap = WidgetTap(key: "openNutrition:1", grams: 470, time: time)
        try tap.save()
        XCTAssertEqual(WidgetInbox.collect(into: context), [tap.id])
        let entry = try XCTUnwrap(QuickLog.entry(tap.id, in: context))
        XCTAssertEqual(entry.grams, 470)
        XCTAssertEqual(entry.createdAt.timeIntervalSince(time), 0, accuracy: 1)
        XCTAssertTrue(WidgetTap.all().isEmpty)
        // The app was stopped before it could remove the file: no second entry.
        try tap.save()
        XCTAssertTrue(WidgetInbox.collect(into: context).isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 2)
    }

    func testFiguresFollowTheDayAndStopWhenTooOld() throws {
        let day = try XCTUnwrap(EngineDayKey.date("2030-01-07"))
        var feed = WidgetFeed(day: day, target: 2000, left: .init(kcal: 800), nextDay: .init(kcal: 2000))
        feed.foods = [rice.key: rice]
        feed.slots = [.init(hour: 6, keys: []), .init(hour: 19, keys: [rice.key, "gone"])]
        let evening = day.addingTimeInterval(20 * 3600)
        let tap = WidgetTap(key: rice.key, grams: 100, time: evening)
        XCTAssertEqual(feed.left(at: evening, taps: [tap])?.kcal, 670)
        XCTAssertEqual(feed.left(at: evening.addingTimeInterval(86_400), taps: [tap])?.kcal, 2000)
        XCTAssertNil(feed.left(at: evening.addingTimeInterval(3 * 86_400), taps: []))
        XCTAssertEqual(feed.foods(at: evening, limit: 8).map(\.key), [rice.key])
        XCTAssertTrue(feed.foods(at: day.addingTimeInterval(8 * 3600), limit: 8).isEmpty)
    }

    func testGroupIsReadFromTheProvisioningProfile() {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>\
            <key>com.apple.security.application-groups</key><array><string>group.app.assiette.ios.ABC</string><string>group.*</string></array>\
            </dict></dict></plist>
            """
        XCTAssertEqual(WidgetFeed.provisionedGroups(Data([0x30, 0x82, 0xFF]) + Data(plist.utf8) + Data([0, 1])), ["group.app.assiette.ios.ABC"])
        XCTAssertTrue(WidgetFeed.provisionedGroups(Data("nothing".utf8)).isEmpty)
    }

    func testGhostsComeFromTheJournal() {
        let item = FoodItem(source: .openNutrition, ref: "1", name: "Riz", per100: NutrientValues([.calories: 130]))
        let noon = Date.now.startOfDay.addingTimeInterval(12 * 3600)
        let entries = (1...5).map {
            JournalEntry(item: item, grams: 100 + Double($0), day: noon.adding(days: -$0), meal: .lunch, at: noon.adding(days: -$0))
        }
        let ghosts = TodayGhost.make(from: entries, now: noon)
        XCTAssertEqual(ghosts.map(\.hour), [12])
        XCTAssertEqual(ghosts.first?.grams, 101)
    }
}
