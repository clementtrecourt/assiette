import SwiftData
import SwiftUI
import UIKit

/// The usual breakfast, from the last ten logged days.
@MainActor
enum UsualBreakfast {
    struct Food: Identifiable {
        var item: FoodItem
        var grams: Double
        var isOn: Bool
        var id: String { item.id }
        var kcal: Double { item.per100.calories * grams / 100 }
    }

    static func foods(from entries: [JournalEntry], today: Date = .now) -> [Food] {
        foods(from: entries.map(LoggedFood.init), today: today)
    }

    static func foods(from history: [LoggedFood], today: Date = .now) -> [Food] {
        let today = today.startOfDay
        let past = history.filter { $0.day < today }.sorted { $0.time < $1.time }
        let days = Dictionary(grouping: past) { $0.day.startOfDay }.sorted { $0.key < $1.key }
        let meals = days.map { _, entries in
            entries.filter { $0.meal == .breakfast && $0.item.source != .quickAdd }
                .map { EngineHabits.Logged(key: $0.item.id, grams: $0.grams) }
        }
        let latest = Dictionary(past.map { ($0.item.id, $0.item) }) { _, new in new }
        return EngineHabits.usualMeal(meals).compactMap { suggestion in
            latest[suggestion.key].map { Food(item: $0, grams: suggestion.grams, isOn: suggestion.isUsual) }
        }
    }

    static func isPending(isLogged: Bool, now: Date = .now) -> Bool {
        Meal.suggested(for: now) == .breakfast && !isLogged
    }

    /// Same question, asked to the store itself rather than to what is on screen.
    static func isStillPending(in context: ModelContext, now: Date = DemoSupport.now) -> Bool {
        let today = now.startOfDay
        let breakfast = Meal.breakfast.rawValue
        let logged = FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= today && $0.mealRaw == breakfast })
        return isPending(isLogged: ((try? context.fetchCount(logged)) ?? 0) > 0, now: now)
    }

    /// Returns the ids of the new entries, for the undo.
    @discardableResult
    static func log(_ foods: [Food], in context: ModelContext) -> [UUID] {
        let entries = foods.filter { $0.grams > 0 }.map {
            JournalEntry(item: QuickLog.current($0.item, in: context), grams: $0.grams, day: .now, meal: .breakfast)
        }
        for entry in entries { context.insert(entry) }
        try? context.save()
        return entries.map(\.id)
    }
}

struct BreakfastView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var entries: [JournalEntry]
    @State private var foods: [UsualBreakfast.Food] = []
    /// Set by the first tap: a second one may already be on its way when the page starts to leave.
    @State private var isSaved = false

    init() {
        let start = Date.now.startOfDay.adding(days: -21)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start })
    }

    var body: some View {
        let selected = foods.filter(\.isOn)
        ToolPage(title: AppTool.breakfast.title) {
            if foods.isEmpty {
                ToolVerdict(title: "Pas encore d'habitude", detail: "Notez quelques petits-déjeuners et la liste se remplira seule.")
            } else {
                ToolCard {
                    VStack(spacing: 14) { ForEach($foods) { row($0) } }
                }
                ToolNote("Aliments pris au moins 2 matins sur 10, avec la dernière quantité. Ceux pris 4 matins sur 10 sont déjà cochés.")
            }
        } footer: {
            PinnedButton(title: selected.isEmpty ? "Choisissez un aliment"
                       : "Noter \(ProfileBackup.plural(selected.count, "aliment", "aliments")) · \(Formatters.kcal(selected.reduce(0) { $0 + $1.kcal }))",
                       isEnabled: !selected.isEmpty) {
                guard !isSaved else { return }
                isSaved = true
                UsualBreakfast.log(selected, in: modelContext)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
        .onAppear { if foods.isEmpty { foods = UsualBreakfast.foods(from: entries) } }
    }

    private func row(_ food: Binding<UsualBreakfast.Food>) -> some View {
        let value = food.wrappedValue
        let step: Double = value.grams <= 20 ? 1 : 5
        return HStack(spacing: 10) {
            Button { food.wrappedValue.isOn.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: value.isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(value.isOn ? Theme.textPrimary : Theme.textQuaternary)
                    FoodIconView(item: value.item, size: 34).opacity(value.isOn ? 1 : 0.45)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(value.item.name).lineLimit(1)
                        Text("\(Formatters.number(value.grams, maxFractionDigits: 0)) \(value.item.unitSymbol) · \(Formatters.kcal(value.kcal))")
                            .font(Theme.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(value.isOn ? .isSelected : [])
            Stepper("Quantité de \(value.item.name)", value: food.grams, in: step...2000, step: step)
                .labelsHidden()
        }
    }
}
