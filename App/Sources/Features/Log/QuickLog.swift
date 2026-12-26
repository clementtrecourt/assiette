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

    /// The food as it is now: favourites, recent foods and habits carry the values it had when it was
    /// last logged, and a personal food or recipe may have been corrected since.
    static func current(_ item: FoodItem, in context: ModelContext) -> FoodItem {
        customFood(of: item, in: context)?.item ?? item
    }

    static func customFood(of item: FoodItem, in context: ModelContext) -> CustomFood? {
        guard item.source == .custom, let id = item.ref.flatMap(UUID.init(uuidString:)) else { return nil }
        return try? context.fetch(FetchDescriptor<CustomFood>(predicate: #Predicate { $0.id == id })).first
    }

    /// Deletes one entry and returns how to bring it back.
    static func remove(_ entry: JournalEntry, in context: ModelContext) -> UndoNotice {
        let item = entry.item, grams = entry.grams, day = entry.day, meal = entry.meal, time = entry.createdAt
        context.delete(entry)
        try? context.save()
        return UndoNotice(text: "Supprimé : \(item.name)") {
            context.insert(JournalEntry(item: item, grams: grams, day: day, meal: meal, at: time))
            try? context.save()
        }
    }

    @discardableResult
    static func add(_ item: FoodItem, grams: Double, at place: LogContext, in context: ModelContext) -> UUID {
        let entry = JournalEntry(item: current(item, in: context), grams: grams, day: place.day, meal: place.meal, at: place.time)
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
        guard entry.source != .quickAdd else { return }
        // Avoid decoding `entry.item` (which decodes per100 JSON) on every keypad digit.
        UserDefaults.standard.set(grams, forKey: "lastGrams.\(entry.source.rawValue):\(entry.ref ?? entry.name)")
    }

    static func delete(_ ids: [UUID], in context: ModelContext) {
        for id in ids {
            if let entry = entry(id, in: context) { context.delete(entry) }
        }
        try? context.save()
    }

    /// Quantity proposed for a food: the last one, else a serving (or 100 g).
    static func usualGrams(of item: FoodItem) -> Double {
        let last = UserDefaults.standard.double(forKey: "lastGrams.\(item.id)")
        return last > 0 ? last : item.defaultGrams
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
