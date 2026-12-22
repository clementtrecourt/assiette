import XCTest
@testable import AssietteEngine

/// These run on the main thread each time Accueil or the journal opens.
final class EngineSpeedTests: XCTestCase {
    func testSuggestionsStayInstantOnAFullMonth() {
        let now = Date()
        var logs: [EngineSuggestions.Log] = []
        for i in 0..<600 {
            let time = now.addingTimeInterval(Double(i - 600) * 4300)
            logs.append(EngineSuggestions.Log(key: "food\(i * 7 % 90)", time: time, grams: Double(50 + i % 40)))
        }
        func milliseconds(_ body: () -> Void) -> Double {
            let start = Date(); body(); return Date().timeIntervalSince(start) * 1000
        }
        let rank = milliseconds { _ = EngineSuggestions.rank(logs, now: now) }
        let ghosts = milliseconds { _ = EngineSuggestions.ghosts(logs, now: now) }
        print("600 aliments: classement \(rank) ms, fantomes \(ghosts) ms")
        XCTAssertLessThan(rank, 150)
        XCTAssertLessThan(ghosts, 300)
    }
}
