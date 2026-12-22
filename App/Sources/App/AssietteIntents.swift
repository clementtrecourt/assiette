import AppIntents
import SwiftData
import SwiftUI
import WidgetKit

/// Keeps the widget's figures up to date. Does nothing in builds without the widget.
struct WidgetFeedModifier: ViewModifier {
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Query private var entries: [JournalEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var written: WidgetFeed?

    init() {
        let start = Date.now.startOfDay.adding(days: -1)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start })
    }

    private var feed: WidgetFeed? {
        guard let profile = profiles.first else { return nil }
        return .init(remaining: RemainingToday(profile: profile, entries: entries, overrides: overrides))
    }

    func body(content: Content) -> some View {
        content.task(id: feed) {
            guard let feed, feed != written, feed.write() else { return }
            written = feed
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetFeed.kind)
        }
    }
}

/// What is left to eat today, weekly balance included.
@MainActor
struct RemainingToday {
    var target: NutrientValues
    var left: NutrientValues

    init(profile: UserProfile, entries: [JournalEntry], overrides: WeekdayCalorieTargets) {
        let today = Date.now.startOfDay
        target = profile.targets(on: today, overrides: overrides)
        let eaten = NutrientValues.sum(entries.filter { $0.day.startOfDay == today }.map(\.nutrients))
        left = target + eaten.scaled(by: -1)
    }

    /// For the shortcuts, which run without any screen.
    init?(context: ModelContext) throws {
        guard let profile = try context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return nil }
        let start = Date.now.startOfDay.adding(days: -7)
        let entries = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))
        var overrides = WeekdayCalorieTargets.current
        if PlanStore.shared.plan.carryEnabled, let since = PlanStore.shared.plan.carrySince, since <= EngineDayKey.string(.now) {
            for day in WeekBalance.week(of: .now, eaten: WeekBalance.eaten(entries), profile: profile, targets: overrides) {
                overrides.carry[day.date] = day.result.carry
            }
        }
        self.init(profile: profile, entries: entries, overrides: overrides)
    }
}

private extension WidgetFeed {
    @MainActor
    init(remaining: RemainingToday) {
        self.init(day: Date.now.startOfDay, target: remaining.target.calories.rounded(), kcal: remaining.left.calories.rounded(),
                  carbs: remaining.left.carbs.rounded(), protein: remaining.left.protein.rounded(), fat: remaining.left.fat.rounded())
    }
}

struct RemainingIntent: AppIntent {
    static var title: LocalizedStringResource = "Reste du jour"
    static var description = IntentDescription("Donne les calories et les macros restantes aujourd'hui.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let left = try RemainingToday(context: AssietteStore.container.mainContext)?.left else {
            return .result(dialog: "Ouvrez Assiette une première fois.")
        }
        let number = { (value: Double) in Formatters.number(value, maxFractionDigits: 0) }
        return .result(dialog: "Il reste \(number(left.calories)) kilocalories : \(number(left.carbs)) grammes de glucides, \(number(left.protein)) de protéines et \(number(left.fat)) de lipides.")
    }
}

struct LogBreakfastIntent: AppIntent {
    static var title: LocalizedStringResource = "Noter mon petit-déj habituel"
    static var description = IntentDescription("Note en une fois les aliments habituels du matin.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = AssietteStore.container.mainContext
        let start = Date.now.startOfDay.adding(days: -21)
        let entries = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))
        let today = Date.now.startOfDay
        // Asking twice must not log breakfast twice.
        if entries.contains(where: { $0.day.startOfDay == today && $0.meal == .breakfast }) {
            return .result(dialog: "Un petit-déj est déjà noté aujourd'hui.")
        }
        let foods = UsualBreakfast.foods(from: entries).filter(\.isOn)
        guard !foods.isEmpty else { return .result(dialog: "Pas encore assez de petits-déj notés pour connaître votre habitude.") }
        UsualBreakfast.log(foods, in: context)
        let kcal = Formatters.number(foods.reduce(0) { $0 + $1.kcal }, maxFractionDigits: 0)
        return .result(dialog: "Noté : \(foods.map(\.item.name).joined(separator: ", ")). \(kcal) kilocalories.")
    }
}

struct AssietteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogBreakfastIntent(), phrases: ["Noter mon petit-déj dans \(.applicationName)"],
                    shortTitle: "Petit-déj habituel", systemImageName: "sunrise")
        AppShortcut(intent: RemainingIntent(), phrases: ["Combien il me reste dans \(.applicationName)"],
                    shortTitle: "Reste du jour", systemImageName: "flame")
    }
}
