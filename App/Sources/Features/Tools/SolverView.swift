import SwiftData
import SwiftUI
import UIKit

/// Picks the quantities of a meal so the day ends on its targets (`EngineMealSolver`).
struct SolverView: View {
    private struct Choice: Identifiable {
        var item: FoodItem
        var food: EngineMealSolver.Food
        var id: String { item.id }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Query private var entries: [JournalEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var choices: [Choice] = []
    @State private var isPicking = false
    @State private var didLoad = false
    /// Set by the first tap: a second one may already be on its way when the page starts to leave.
    @State private var isSaved = false

    init() {
        let start = Date.now.startOfDay.adding(days: -30)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start }, sort: \JournalEntry.createdAt)
    }

    private static func macros(_ values: NutrientValues) -> EngineMealSolver.Macros {
        .init(kcal: values.calories, carbs: values.carbs, protein: values.protein, fat: values.fat)
    }

    private var targets: EngineMealSolver.Macros {
        Self.macros(profiles.first?.targets(on: .now, overrides: overrides) ?? NutrientValues())
    }

    private var eaten: EngineMealSolver.Macros {
        let today = Date.now.startOfDay
        return Self.macros(NutrientValues.sum(entries.filter { $0.day.startOfDay == today }.map(\.nutrients)))
    }

    private var left: EngineMealSolver.Macros { targets + eaten.scaled(-1) }

    var body: some View {
        let targets = targets
        let after = eaten + EngineMealSolver.total(choices.map(\.food))
        ToolPage(title: AppTool.solver.title) {
            if left.kcal < 50 {
                ToolVerdict(title: "Votre journée est bouclée", detail: "Il ne reste presque rien à répartir aujourd'hui.")
            }
            totals(after, targets)
            if !choices.isEmpty {
                ToolCard {
                    VStack(spacing: 12) {
                        ForEach($choices) { $choice in
                            row($choice)
                            if choice.id != choices.last?.id { Divider().overlay(Theme.separator) }
                        }
                    }
                }
            }
            Button { isPicking = true } label: {
                CoachingChipLabel(title: "Ajouter un aliment", systemImage: "plus")
            }
            .buttonStyle(.plain)
            ToolNote("Bougez un curseur : la quantité est fixée et les autres se recalculent. Les quantités partent de ce que vous mangez d'habitude.")
        } footer: {
            PinnedButton(title: buttonTitle(after, targets), isEnabled: choices.contains { $0.food.grams > 0 }, action: log)
        }
        .onAppear(perform: load)
        .sheet(isPresented: $isPicking) {
            ToolFoodPicker { add($0) }
        }
    }

    private func totals(_ after: EngineMealSolver.Macros, _ targets: EngineMealSolver.Macros) -> some View {
        ToolCard {
            HStack(alignment: .top, spacing: 12) {
                total("kcal", after.kcal, targets.kcal, Theme.calories)
                total("G", after.carbs, targets.carbs, Theme.carbs)
                total("P", after.protein, targets.protein, Theme.protein)
                total("L", after.fat, targets.fat, Theme.fat)
            }
        }
    }

    private func total(_ name: String, _ value: Double, _ target: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Formatters.number(value, maxFractionDigits: 0))
                .font(Theme.font(17, .bold, relativeTo: .headline))
                .contentTransition(.numericText())
            ProgressBar(value: value, total: target, color: color, height: 4)
            Text("\(name) / \(Formatters.number(target, maxFractionDigits: 0))")
                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ choice: Binding<Choice>) -> some View {
        let value = choice.wrappedValue
        return VStack(spacing: 2) {
            HStack(spacing: 10) {
                FoodIconView(item: value.item, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value.item.name).lineLimit(1)
                    Text("\(Formatters.number(value.food.grams, maxFractionDigits: 0)) \(value.item.unitSymbol) · \(Formatters.kcal(value.food.per100.kcal * value.food.grams / 100))")
                        .font(Theme.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
                Spacer(minLength: 4)
                if value.food.isLocked {
                    Button {
                        choice.wrappedValue.food.isLocked = false
                        solve()
                    } label: { Image(systemName: "lock.fill").frame(width: 36, height: 36) }
                    .accessibilityLabel("Libérer la quantité de \(value.item.name)")
                }
                Button {
                    choices.removeAll { $0.id == value.id }
                    solve()
                } label: { Image(systemName: "minus.circle").frame(width: 36, height: 36) }
                .foregroundStyle(Theme.textTertiary)
                .accessibilityLabel("Retirer \(value.item.name)")
            }
            .buttonStyle(.plain)
            Slider(value: Binding(get: { value.food.grams }, set: { grams in
                guard grams != choice.wrappedValue.food.grams else { return }
                choice.wrappedValue.food.grams = grams
                choice.wrappedValue.food.isLocked = true
                solve()
            }), in: 0...value.food.maximum, step: value.food.step)
            .tint(Theme.textPrimary)
            .accessibilityLabel("Quantité de \(value.item.name)")
        }
    }

    /// Says what the plate misses rather than hiding it behind a calorie total that fits.
    private func buttonTitle(_ after: EngineMealSolver.Macros, _ targets: EngineMealSolver.Macros) -> String {
        let kcal = after.kcal - targets.kcal
        if abs(kcal) > max(30, targets.kcal * 0.02) {
            return kcal < 0 ? "Noter, il manque \(Formatters.kcal(-kcal))" : "Noter, \(Formatters.kcal(kcal)) en trop"
        }
        let gaps = [("G", after.carbs - targets.carbs, 30.0), ("P", after.protein - targets.protein, 12), ("L", after.fat - targets.fat, 8)]
            .filter { abs($0.1) > $0.2 }
            .map { "\($0.0) \(CoachingFormat.signed($0.1))" }
        return gaps.isEmpty ? "Noter ce repas" : "Noter malgré \(gaps.joined(separator: ", ")) g"
    }

    private func solve() {
        let solved = EngineMealSolver.solve(choices.map(\.food), target: left)
        for i in choices.indices { choices[i].food = solved[i] }
    }

    private func add(_ item: FoodItem) {
        guard !choices.contains(where: { $0.id == item.id }) else { return }
        let last = entries.last { $0.item.id == item.id }?.grams
        choices.append(Choice(item: item, food: EngineMealSolver.food(per100: Self.macros(item.per100), usual: last ?? item.defaultGrams)))
        solve()
    }

    /// Starts from the four foods most often logged at this meal over the last month.
    private func load() {
        guard !didLoad else { return }
        didLoad = true
        let today = Date.now.startOfDay
        let meal = Meal.suggested() == .breakfast ? Meal.lunch : (Meal.suggested() == .lunch ? .lunch : .dinner)
        let logged = entries.filter { $0.source != .quickAdd && $0.meal == meal && $0.day < today }
        let groups = Dictionary(grouping: logged) { $0.item.id }
        let usual = groups.values
            .sorted { ($0.count, $0[0].name) > ($1.count, $1[0].name) }
            .prefix(4)
            .compactMap(\.last)
        choices = usual.map { entry in
            let item = QuickLog.current(entry.item, in: modelContext)
            return Choice(item: item, food: EngineMealSolver.food(per100: Self.macros(item.per100), usual: entry.grams))
        }
        solve()
    }

    private func log() {
        guard !isSaved else { return }
        isSaved = true
        for choice in choices where choice.food.grams > 0 {
            modelContext.insert(JournalEntry(item: choice.item, grams: choice.food.grams, day: .now, meal: .suggested()))
        }
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
