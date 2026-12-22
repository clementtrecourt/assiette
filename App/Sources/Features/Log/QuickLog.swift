import Foundation
import SwiftData
import UIKit

/// One-tap logging, shared by Accueil, the search, the scanner and the journal. Entries are
/// looked up by id each time: one may have been deleted elsewhere since it was logged.
@MainActor
enum QuickLog {
    static func entry(_ id: UUID, in context: ModelContext) -> JournalEntry? {
        try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.id == id })).first
    }

    @discardableResult
    static func add(_ item: FoodItem, grams: Double, at place: LogContext, in context: ModelContext) -> UUID {
        let entry = JournalEntry(item: item, grams: grams, day: place.day, meal: place.meal, at: place.time)
        context.insert(entry)
        try? context.save()
        remember(grams, for: item)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return entry.id
    }

    static func setGrams(_ grams: Double, of id: UUID, in context: ModelContext) {
        guard let entry = entry(id, in: context) else { return }
        entry.grams = grams
        try? context.save()
        remember(grams, for: entry.item)
    }

    static func delete(_ ids: [UUID], in context: ModelContext) {
        for id in ids {
            if let entry = entry(id, in: context) { context.delete(entry) }
        }
        try? context.save()
    }

    /// Same key as the quantity screen, which proposes it next time.
    private static func remember(_ grams: Double, for item: FoodItem) {
        guard item.source != .quickAdd else { return }
        UserDefaults.standard.set(grams, forKey: "lastGrams.\(item.id)")
    }

    static func summary(_ item: FoodItem, grams: Double) -> String {
        "\(item.name) · \(Formatters.number(grams, maxFractionDigits: 0)) \(item.unitSymbol)"
    }
}
