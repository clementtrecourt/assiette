import Foundation

/// What the journal says about each food: when, how much, and how it was last logged.
struct FoodHistory {
    let logs: [EngineSuggestions.Log]
    private let latest: [String: JournalEntry]

    /// Quick adds are left out: they are whole meals without a weight.
    init(_ entries: [JournalEntry]) {
        let foods = entries.filter { $0.sourceRaw != FoodSource.quickAdd.rawValue }.sorted { $0.createdAt < $1.createdAt }
        logs = foods.map { .init(key: Self.key($0), time: $0.createdAt, grams: $0.grams) }
        latest = Dictionary(foods.map { (Self.key($0), $0) }) { _, new in new }
    }

    /// Same value as `entry.item.id`, without decoding the entry.
    static func key(_ entry: JournalEntry) -> String { "\(entry.sourceRaw):\(entry.ref ?? entry.name)" }

    func item(_ key: String) -> FoodItem? { latest[key]?.item }

    func quantities(_ key: String) -> [Double] { EngineSuggestions.quantities(logs, of: key) }
}
