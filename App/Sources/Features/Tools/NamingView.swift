import SwiftData
import SwiftUI
import UIKit

/// Unnamed quick adds, grouped when identical. Naming one renames its entries and keeps the meal
/// as a food, so the search finds it again.
struct NamingView: View {
    static let unnamed = "Ajout rapide"

    private struct Group: Identifiable {
        var id: String
        var entries: [JournalEntry]
        var values: NutrientValues
    }

    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [JournalEntry]
    @Query private var customFoods: [CustomFood]
    @State private var typing: Group?
    @State private var typedName = ""
    @State private var toast: String?

    init() {
        let start = Date.now.startOfDay.adding(days: -60)
        let quick = FoodSource.quickAdd.rawValue
        let name = Self.unnamed
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start && $0.sourceRaw == quick && $0.name == name },
                         sort: \JournalEntry.createdAt, order: .reverse)
    }

    private var groups: [Group] {
        var order: [String] = []
        var byKey: [String: [JournalEntry]] = [:]
        for entry in entries {
            let n = entry.nutrients
            let key = [n.calories, n.carbs, n.protein, n.fat].map { String(Int($0.rounded())) }.joined(separator: "|")
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(entry)
        }
        return order.map { Group(id: $0, entries: byKey[$0]!, values: byKey[$0]![0].nutrients) }
    }

    var body: some View {
        let groups = groups
        ToolPage(title: AppTool.naming.title) {
            if let toast {
                Text(toast).font(Theme.callout).foregroundStyle(Theme.good)
            }
            if groups.isEmpty {
                ToolVerdict(title: "Tout est nommé", detail: "Les ajouts rapides sans nom des 60 derniers jours apparaîtront ici.")
            }
            ForEach(groups) { card($0) }
            if !groups.isEmpty {
                ToolNote("Les noms proposés viennent seulement des macros. Choisissez le bon ou écrivez le vôtre.")
            }
        }
        .alert("Nom du repas", isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } })) {
            TextField("Nom", text: $typedName)
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") {
                if let typing, let name = CustomFoodsText.nilIfBlank(typedName) { rename(typing, to: name) }
            }
        }
    }

    private func card(_ group: Group) -> some View {
        let v = group.values
        let number = { (x: Double) in Formatters.number(x, maxFractionDigits: 0) }
        return ToolCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(number(v.calories)) kcal · G \(number(v.carbs)) · P \(number(v.protein)) · L \(number(v.fat))")
                        .font(Theme.headline).monospacedDigit()
                    Text(dates(group)).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EngineHabits.names(carbs: v.carbs, protein: v.protein, fat: v.fat), id: \.self) { name in
                            CustomFoodsChip(title: name, isSelected: false) { rename(group, to: name) }
                        }
                        CustomFoodsChip(title: "Autre…", isSelected: false) {
                            typedName = ""
                            typing = group
                        }
                    }
                }
            }
        }
    }

    private func dates(_ group: Group) -> String {
        let days = group.entries.prefix(3).map { Formatters.shortDate($0.day) }.joined(separator: ", ")
        return group.entries.count == 1 ? days : "\(group.entries.count) fois : \(days)\(group.entries.count > 3 ? "…" : "")"
    }

    private func rename(_ group: Group, to name: String) {
        // Two meals called "Riz poulet" with different calories must stay apart in the search.
        let taken = customFoods.contains { CustomFoodsText.fold($0.name) == CustomFoodsText.fold(name) }
        let final = taken ? "\(name) \(Formatters.number(group.values.calories, maxFractionDigits: 0)) kcal" : name
        for entry in group.entries { entry.name = final }
        if !customFoods.contains(where: { CustomFoodsText.fold($0.name) == CustomFoodsText.fold(final) }) {
            let food = CustomFood(name: final, per100: group.values)
            food.servingGrams = 100
            food.servingLabel = "1 repas"
            modelContext.insert(food)
        }
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.quick) { toast = "« \(final) » se retrouve maintenant dans la recherche." }
    }
}
