import SwiftData
import SwiftUI
import UIKit

/// Food cooked in one go: weigh the full pot once, then log portions until it is empty.
struct PotsView: View {
    @Query private var entries: [JournalEntry]
    @State private var store = PlanStore.shared
    @State private var isCreating = false

    init() {
        let custom = FoodSource.custom.rawValue
        let start = Date.now.startOfDay.adding(days: -30)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.sourceRaw == custom && $0.day >= start })
    }

    static func left(_ batch: AssiettePlan.Batch, entries: [JournalEntry]) -> Double {
        let id = batch.id.uuidString
        return max(0, batch.cookedGrams - entries.filter { $0.ref == id }.reduce(0) { $0 + $1.grams })
    }

    var body: some View {
        let open = store.plan.batches.filter { !$0.isFinished }
        ToolPage(title: AppTool.pots.title) {
            if open.isEmpty {
                ToolVerdict(title: "Rien au frigo", detail: "Cuisinez une fois, pesez la casserole pleine, puis servez-vous plusieurs jours.")
            }
            ForEach(open) { batch in
                PotCard(batch: batch, left: Self.left(batch, entries: entries)) {
                    if let i = store.plan.batches.firstIndex(where: { $0.id == batch.id }) {
                        store.plan.batches[i].isFinished = true
                    }
                }
            }
        } footer: {
            PinnedButton(title: "Nouvelle marmite") { isCreating = true }
        }
        .slideCover(isPresented: $isCreating) { PotEditor() }
    }
}

private struct PotCard: View {
    let batch: AssiettePlan.Batch
    let left: Double
    let onFinish: () -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var portion = 0.0

    var body: some View {
        let grams = min(portion, left)
        let maximum = max(10, (left / 10).rounded(.up) * 10)
        ToolCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    FoodIconView(item: batch.item, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(batch.name).font(Theme.headline)
                        Text("Reste \(CoachingFormat.grams(left)) sur \(CoachingFormat.grams(batch.cookedGrams)) · \(Formatters.kcal(batch.per100.calories)) / 100 g")
                            .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 4)
                    Menu {
                        Button("Marmite terminée", systemImage: "checkmark", action: onFinish)
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }
                    .accessibilityLabel("Options de \(batch.name)")
                }
                ProgressBar(value: left, total: batch.cookedGrams, color: Theme.carbs)
                if left >= 1 {
                    HStack {
                        Text("Ma portion").foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(CoachingFormat.grams(grams)) · \(Formatters.kcal(batch.per100.calories * grams / 100))").font(Theme.headline)
                    }
                    Slider(value: $portion, in: 0...maximum, step: 10)
                        .tint(Theme.textPrimary)
                        .accessibilityLabel("Portion de \(batch.name)")
                    Button("Servir") {
                        modelContext.insert(JournalEntry(item: batch.item, grams: grams, day: .now, meal: .suggested()))
                        try? modelContext.save()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    .buttonStyle(AppButtonStyle())
                    .disabled(grams < 1)
                } else {
                    Button("Marmite vide, la ranger", action: onFinish).buttonStyle(AppButtonStyle())
                }
            }
            .monospacedDigit()
        }
        .onAppear { if portion == 0 { portion = min((batch.cookedGrams / 30).rounded() * 10, maximum) } }
    }
}

private struct PotEditor: View {
    private struct Ingredient: Identifiable {
        let id = UUID()
        var item: FoodItem
        var grams = ""
    }

    @Environment(\.dismiss) private var dismiss
    @State private var store = PlanStore.shared
    @State private var name = ""
    @State private var ingredients: [Ingredient] = []
    @State private var fullWeight = ""
    @State private var potID: UUID?
    @State private var isPicking = false
    @State private var isAddingPot = false
    @State private var potName = ""
    @State private var potGrams = ""
    @FocusState private var focused: UUID?

    private var total: NutrientValues {
        NutrientValues.sum(ingredients.map { $0.item.per100.forGrams(CustomFoodsNumber.parse($0.grams) ?? 0) })
    }

    private var tare: Double { store.plan.pots.first { $0.id == potID }?.grams ?? 0 }

    private var cooked: Double? {
        CustomFoodsNumber.parse(fullWeight).map { $0 - tare }.flatMap { $0 >= 1 ? $0 : nil }
    }

    private var isValid: Bool {
        cooked != nil && !ingredients.isEmpty && ingredients.allSatisfy { (CustomFoodsNumber.parse($0.grams) ?? 0) > 0 }
    }

    var body: some View {
        ToolPage(title: "Nouvelle marmite") {
            ToolCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("1. Ce que vous y mettez").font(Theme.headline)
                    ForEach($ingredients) { $ingredient in
                        HStack(spacing: 10) {
                            FoodIconView(item: ingredient.item, size: 30)
                            FieldRow(ingredient.item.name, unit: "g") { TextField("0", text: $ingredient.grams).keyboardType(.decimalPad) }
                                .focused($focused, equals: ingredient.id)
                                .lineLimit(1)
                        }
                    }
                    Button { isPicking = true } label: {
                        CoachingChipLabel(title: "Ajouter un aliment", systemImage: "plus")
                    }
                    .buttonStyle(.plain)
                    ToolNote("Si vous pesez cru, choisissez l'aliment cru.")
                }
            }
            ToolCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("2. La casserole pleine, une fois cuite").font(Theme.headline)
                    FieldRow("Sur la balance", unit: "g") { TextField("0", text: $fullWeight).keyboardType(.decimalPad) }
                    HStack {
                        Text("Casserole")
                        Spacer()
                        Menu {
                            Button("Aucune (0 g)") { potID = nil }
                            ForEach(store.plan.pots) { pot in
                                Button("\(pot.name) (\(CoachingFormat.grams(pot.grams)))") { potID = pot.id }
                            }
                            Button("Ajouter une casserole…", systemImage: "plus") {
                                potName = ""
                                potGrams = ""
                                isAddingPot = true
                            }
                        } label: {
                            Text(store.plan.pots.first { $0.id == potID }?.name ?? "Aucune").font(Theme.headline)
                        }
                    }
                    if let cooked {
                        InfoRow(label: "Contenu cuit", value: CoachingFormat.grams(cooked))
                        InfoRow(label: "Soit", value: "\(Formatters.kcal(total.calories * 100 / cooked)) / 100 g")
                    }
                }
            }
            ToolCard {
                TextField("Nom (facultatif)", text: $name).submitLabel(.done)
            }
        } footer: {
            PinnedButton(title: "Enregistrer la marmite", isEnabled: isValid, action: save)
        }
        .sheet(isPresented: $isPicking) {
            ToolFoodPicker { item in
                let ingredient = Ingredient(item: item)
                ingredients.append(ingredient)
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    focused = ingredient.id
                }
            }
        }
        .alert("Nouvelle casserole", isPresented: $isAddingPot) {
            TextField("Nom", text: $potName)
            TextField("Poids vide (g)", text: $potGrams).keyboardType(.decimalPad)
            Button("Annuler", role: .cancel) {}
            Button("Ajouter") {
                guard let grams = CustomFoodsNumber.parse(potGrams), grams > 0 else { return }
                let pot = AssiettePlan.Pot(name: CustomFoodsText.nilIfBlank(potName) ?? "Casserole", grams: grams)
                store.plan.pots.append(pot)
                potID = pot.id
            }
        }
    }

    private func save() {
        guard let cooked, isValid else { return }
        let title = CustomFoodsText.nilIfBlank(name) ?? ingredients.prefix(2).map(\.item.name).joined(separator: " + ")
        store.plan.batches.append(.init(name: title, cookedOn: EngineDayKey.string(.now), cookedGrams: cooked,
                                        per100: total.scaled(by: 100 / cooked)))
        dismiss()
    }
}
