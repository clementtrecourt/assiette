import Foundation

/// A journal entry as plain values: safe to keep, to compare and to pass between threads, unlike the
/// SwiftData object it is read from.
struct LoggedFood: Identifiable, Equatable, Sendable {
    let id: UUID
    /// Start of the day.
    let day: Date
    let time: Date
    let meal: Meal
    let item: FoodItem
    let grams: Double

    var kcal: Double { item.per100.calories * grams / 100 }

    init(_ entry: JournalEntry) {
        id = entry.id
        day = entry.day
        time = entry.createdAt
        meal = entry.meal
        item = entry.item
        grams = entry.grams
    }
}
