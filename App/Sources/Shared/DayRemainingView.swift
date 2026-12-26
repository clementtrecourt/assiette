import SwiftData
import SwiftUI

/// Fast plain-value lookup for a day's totals and targets, backed by `HomeStore` so hot screens
/// (`DayRemainingView`, `AddEntrySheet`, `FoodDetailView`) never run `@Query` on the main thread.
@MainActor
enum DayNutritionLookup {
    struct TargetKey: Equatable {
        let day: Date
        let digestToday: Date?
        let overrides: WeekdayCalorieTargets
    }

    static func nutrientTargets(_ targets: DashboardTargets) -> NutrientValues {
        NutrientValues([
            .calories: targets.calories,
            .protein: targets.protein,
            .carbohydrates: targets.carbs,
            .totalFat: targets.fat,
            .dietaryFiber: targets.fiber,
        ])
    }

    static func cachedTotals(for day: Date, in home: HomeStore) -> NutrientValues? {
        guard let digest = home.digest else { return nil }
        if digest.today == day { return digest.totals }
        if let weekDay = digest.week.first(where: { $0.date == day }) { return weekDay.totals }
        guard home.isReady, day >= digest.today.adding(days: -60) else { return nil }
        var sum = NutrientValues()
        for entry in home.history where entry.day == day {
            sum += entry.item.per100.forGrams(entry.grams)
        }
        return sum
    }

    static func cachedTargets(for day: Date, in home: HomeStore) -> NutrientValues? {
        guard let digest = home.digest else { return nil }
        if digest.today == day { return nutrientTargets(digest.targets) }
        if let weekDay = digest.week.first(where: { $0.date == day }) { return nutrientTargets(weekDay.targets) }
        return nil
    }

    /// One-off SwiftData fetch used only for days outside `HomeStore`'s cached window or before first load.
    static func fetchTotals(for day: Date, in context: ModelContext) -> NutrientValues {
        let descriptor = FetchDescriptor<JournalEntry>(predicate: #Predicate<JournalEntry> { $0.day == day })
        let entries = (try? context.fetch(descriptor)) ?? []
        return NutrientValues.sum(entries.map { $0.nutrients })
    }

    static func fetchTargets(for day: Date, overrides: WeekdayCalorieTargets, in context: ModelContext) -> NutrientValues? {
        let descriptor = FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\UserProfile.createdAt)])
        return (try? context.fetch(descriptor))?.first?.targets(on: day, overrides: overrides)
    }
}

/// What is left for a day (kcal, G, P, L): value + 4 pt bar holding the remaining share of the
/// target (MacroFactor's "left" header). Shown above every screen that adds or edits a food.
///
/// `pending` previews the food being added (or the edited entry's new values, `replacing` being
/// its current ones): the values already count it, and the part of the bar it uses is drawn in
/// a lighter tint, so the effect of the quantity typed is visible before logging.
struct DayRemainingView: View {
    enum Layout {
        /// 2 × 2 (kcal, G / P, L), next to the add sheet buttons.
        case grid
        /// One row of 4, full width.
        case row
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.weekdayCalorieTargets) private var overrides
    @State private var home = HomeStore.shared
    @State private var fallbackEaten: NutrientValues?
    @State private var fallbackTargets: NutrientValues?

    private let day: Date
    private let pending: NutrientValues?
    private let replacing: NutrientValues?
    private let layout: Layout

    /// - Parameters:
    ///   - pending: nutrients of the food being added / the edited entry's new quantity.
    ///   - replacing: current nutrients of the edited entry (already in the day's total), when it
    ///     belongs to `day`.
    init(day: Date, pending: NutrientValues? = nil, replacing: NutrientValues? = nil, layout: Layout = .grid) {
        let start = Calendar.current.startOfDay(for: day)
        self.day = start
        self.pending = pending
        self.replacing = replacing
        self.layout = layout
    }

    private struct Cell {
        let key: NutrientKey
        let target: Double
        /// Left before the pending food.
        let before: Double
        /// Left once the pending food is counted.
        let after: Double
    }

    private struct FallbackKey: Equatable {
        let day: Date
        let digestToday: Date?
        let isReady: Bool
        let historyCount: Int
        let overrides: WeekdayCalorieTargets
    }

    private var fallbackKey: FallbackKey {
        FallbackKey(
            day: day,
            digestToday: home.digest?.today,
            isReady: home.isReady,
            historyCount: home.history.count,
            overrides: overrides
        )
    }

    var body: some View {
        let cells = makeCells()
        Group {
            switch layout {
            case .grid:
                Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 4.5) {
                    GridRow {
                        cellView(cells[0])
                        cellView(cells[1])
                    }
                    GridRow {
                        cellView(cells[2])
                        cellView(cells[3])
                    }
                }
            case .row:
                HStack(alignment: .top, spacing: 12) {
                    ForEach(cells, id: \.key) { cellView($0) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(cells))
        .task(id: fallbackKey) {
            if DayNutritionLookup.cachedTotals(for: day, in: home) == nil {
                fallbackEaten = DayNutritionLookup.fetchTotals(for: day, in: modelContext)
            } else if fallbackEaten != nil {
                fallbackEaten = nil
            }
            if DayNutritionLookup.cachedTargets(for: day, in: home) == nil {
                fallbackTargets = DayNutritionLookup.fetchTargets(for: day, overrides: overrides, in: modelContext)
            } else if fallbackTargets != nil {
                fallbackTargets = nil
            }
        }
    }

    /// kcal, G, P, L (the grid reads kcal G / P L).
    private func makeCells() -> [Cell] {
        let eaten = DayNutritionLookup.cachedTotals(for: day, in: home) ?? fallbackEaten ?? NutrientValues()
        let targets = DayNutritionLookup.cachedTargets(for: day, in: home) ?? fallbackTargets
        return ([NutrientKey.calories] + Theme.macroOrder).map { key in
            let target = targets?.value(key) ?? 0
            let before = target - eaten.value(key)
            let after = before + (replacing?.value(key) ?? 0) - (pending?.value(key) ?? 0)
            return Cell(key: key, target: target, before: before, after: after)
        }
    }

    private func cellView(_ cell: Cell) -> some View {
        let unit = cell.key == .calories ? " rest." : " \(Theme.letter(for: cell.key)) rest."
        let color = Theme.color(for: cell.key)
        // MF grid: 4 pt bar ~3 pt under the digits, 24 pt row pitch.
        let isGrid = layout == .grid
        return VStack(alignment: .leading, spacing: isGrid ? 0 : 3) {
            HStack(spacing: 0) {
                Text(cell.target > 0 ? FoodRowView.formatInt(cell.after) : "—")
                    .foregroundStyle(cell.after < 0 ? Theme.overTarget : Theme.textPrimary)
                    .contentTransition(.numericText())
                Text(unit)
                    .foregroundStyle(Theme.textPrimary)
            }
            .font(Theme.font(12, .regular, relativeTo: .footnote))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            GeometryReader { geo in
                ZStack(alignment: .trailing) {
                    Rectangle().fill(Theme.track)
                    // What the pending food uses, then what is still left after it.
                    Rectangle()
                        .fill(color.opacity(0.35))
                        .frame(width: geo.size.width * fraction(max(cell.before, cell.after), of: cell.target))
                    Rectangle()
                        .fill(color)
                        .frame(width: geo.size.width * fraction(min(cell.before, cell.after), of: cell.target))
                }
            }
            .frame(height: isGrid ? 4 : 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy(duration: 0.2), value: cell.after)
    }

    private func fraction(_ remaining: Double, of target: Double) -> Double {
        target > 0 ? min(max(remaining / target, 0), 1) : 0
    }

    private func accessibilityText(_ cells: [Cell]) -> String {
        guard cells.contains(where: { $0.target > 0 }) else { return "Restant du jour" }
        let parts = cells.map { cell -> String in
            let unit = cell.key == .calories ? "kcal" : "g"
            return "\(cell.key.label) \(Formatters.number(cell.after, maxFractionDigits: 0)) \(unit)"
        }
        let prefix = pending == nil ? "Restant du jour" : "Restant du jour avec cet aliment"
        return "\(prefix) : " + parts.joined(separator: ", ")
    }
}

/// Nutrients of the food currently open in `AddEntrySheet` (embedded in the add flow), so the
/// add sheet header can preview what will be left. nil when no quantity screen is open.
struct AddEntryPendingKey: PreferenceKey {
    static let defaultValue: AddEntryPending? = nil

    static func reduce(value: inout AddEntryPending?, nextValue: () -> AddEntryPending?) {
        value = nextValue() ?? value
    }
}

struct AddEntryPending: Equatable, Sendable {
    var day: Date
    var nutrients: NutrientValues
}
