import Foundation

/// What the journal says about each food: when, how much, and how it was last logged.
struct FoodHistory: Sendable {
    let logs: [EngineSuggestions.Log]
    private let latest: [String: FoodItem]

    /// Quick adds are left out: they are whole meals without a weight.
    init(_ history: [LoggedFood]) {
        let foods = history.filter { $0.item.source != .quickAdd }.sorted { $0.time < $1.time }
        logs = foods.map { .init(key: $0.item.id, time: $0.time, grams: $0.grams) }
        latest = Dictionary(foods.map { ($0.item.id, $0.item) }) { _, new in new }
    }

    init(_ entries: [JournalEntry]) { self.init(entries.map(LoggedFood.init)) }

    func item(_ key: String) -> FoodItem? { latest[key] }

    func quantities(_ key: String) -> [Double] { EngineSuggestions.quantities(logs, of: key) }
}
