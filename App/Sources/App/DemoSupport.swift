import Foundation
import SwiftData
import SwiftUI

/// Demo mode used by CI to take simulator screenshots of every screen.
/// Launch arguments:
///   -demo                 seed a realistic profile + 30 days of journal/weights (fresh store only)
///   -startTab <name>      today | progress (Accueil) | program | profile
///   -startSheet <name>    search | scan | quickadd | detail | add   (presented from the journal)
///                         wizard | wizard-summary                 (presented from Programme)
///   -startRoute <name>    expenditure | weight | goal | balance  (pushed on Accueil)
///   -startTool <name>     solver | week | roadmap | …         (any `AppTool`)
///   -specialDay           make today a special day
///   -updateBanner         show the "new version" banner with a fake build
///   -gallery <regex>      walk through every screen in one launch (see `DemoGallery`)
enum DemoSupport {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static var isDemo: Bool { arguments.contains("-demo") }

    /// `-throwaway`: nothing is kept from one launch to the next, so that a robot always starts from
    /// the same journal and settings.
    static var isThrowaway: Bool {
        #if DEBUG
        arguments.contains("-throwaway")
        #else
        false
        #endif
    }

    /// Arguments of the screen shown by `DemoGallery`, in place of the launch ones.
    static var overrides: [String: String] = [:]

    static func value(after flag: String) -> String? {
        if let value = overrides[flag] { return value }
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static var startTab: AppTab? {
        switch value(after: "-startTab") {
        case "today": .today
        case "progress", "dashboard": .progress
        case "program": .program
        case "profile": .profile
        default: nil
        }
    }

    static var startSheet: String? { value(after: "-startSheet") }

    /// Page of Accueil's header carousel shown at launch (`-heroPage 1|2`).
    static var heroPage: Int? { value(after: "-heroPage").flatMap(Int.init) }

    /// Dashboard detail screen pushed at launch (`-startRoute expenditure|weight|goal|balance`).
    static var startRoute: DashboardRoute? {
        switch value(after: "-startRoute") {
        case "expenditure": .expenditure
        case "weight": .weightTrend
        case "goal": .goal
        case "balance": .energyBalance
        case "nutrients": .nutrients
        case "weights": .weights
        default: nil
        }
    }

    /// `-morning`: pretends it is 7:30, before today's weigh-in and breakfast.
    static var isMorning: Bool { arguments.contains("-morning") }

    /// The time the suggestions are made for.
    static var now: Date {
        guard isMorning else { return .now }
        return Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: .now) ?? .now
    }

    /// `-showWidget`: draws the foods widget over the app, since CI cannot place one on a home screen.
    static var showsWidget: Bool { arguments.contains("-showWidget") }

    /// Keypad opened at launch (`-keypad food|entry|day`).
    static var keypad: String? { value(after: "-keypad") }

    /// Planning tool opened at launch (`-startTool solver|week|roadmap|…`).
    static var startTool: AppTool? { value(after: "-startTool").flatMap(AppTool.init(rawValue:)) }

    /// A food used for the "detail" / "add" demo sheets.
    static var sampleItem: FoodItem {
        FoodDatabase.shared.search("chicken breast cooked", limit: 1).first?.item
            ?? FoodItem(source: .quickAdd, ref: nil, name: "Poulet grillé", brand: nil, kind: .everyday,
                        servingLabel: "3 oz", servingGrams: 85, packageGrams: nil, isLiquid: false,
                        ean: nil, per100: NutrientValues([.calories: 165, .protein: 31, .totalFat: 3.6]))
    }

    private struct Planned {
        let query: String
        let grams: Double
        let hour: Int
        let minute: Int
        let meal: Meal
    }

    private static let dayPlan: [Planned] = [
        Planned(query: "rolled oats", grams: 60, hour: 7, minute: 45, meal: .breakfast),
        Planned(query: "banana", grams: 118, hour: 7, minute: 46, meal: .breakfast),
        Planned(query: "reduced fat milk", grams: 150, hour: 7, minute: 47, meal: .breakfast),
        Planned(query: "chicken breast cooked", grams: 150, hour: 12, minute: 50, meal: .lunch),
        Planned(query: "basmati rice cooked", grams: 200, hour: 12, minute: 51, meal: .lunch),
        Planned(query: "skyr plain", grams: 150, hour: 16, minute: 15, meal: .snack),
        Planned(query: "almonds", grams: 30, hour: 16, minute: 16, meal: .snack),
        Planned(query: "atlantic salmon cooked", grams: 160, hour: 20, minute: 10, meal: .dinner),
        Planned(query: "sweet potato baked", grams: 200, hour: 20, minute: 11, meal: .dinner),
        Planned(query: "broccoli steamed", grams: 120, hour: 20, minute: 12, meal: .dinner),
    ]

    @MainActor
    private static func clearToday(_ context: ModelContext) {
        let today = Date.now.startOfDay
        for weight in (try? context.fetch(FetchDescriptor<WeightEntry>())) ?? [] where weight.date >= today { context.delete(weight) }
        for entry in (try? context.fetch(FetchDescriptor<JournalEntry>())) ?? [] where entry.day >= today { context.delete(entry) }
        try? context.save()
    }

    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        guard isDemo else { return }
        // The plan is kept between launches: without the argument the day is a normal one again.
        let isSpecial = arguments.contains("-specialDay")
        if isSpecial || !PlanStore.shared.plan.specialDays.isEmpty {
            SpecialDays.set(isSpecial ? EngineSpecialDay.defaultKcal : nil, on: .now, profile: UserProfile.current(in: context))
        }
        // After the seeding below: the first launch must be a morning too.
        defer { if isMorning { clearToday(context) } }
        let existing = (try? context.fetchCount(FetchDescriptor<JournalEntry>())) ?? 0
        guard existing == 0 else { return }

        let profile = UserProfile.current(in: context)
        profile.hasCompletedOnboarding = true
        profile.sex = .male
        profile.birthYear = 1994
        profile.heightCm = 180
        profile.weightKg = 82
        profile.activity = .moderate
        profile.goal = .lose
        profile.weeklyRateKg = 0.5
        profile.targetWeightKg = 78
        // Coached program like the reference: last check-in yesterday, next one in a few days.
        profile.manualTargets = false
        profile.lastCheckInDate = Date.now.startOfDay.adding(days: -1)
        profile.checkInWeekday = (Calendar.current.component(.weekday, from: .now) + 4) % 7 + 1
        profile.calorieTarget = 2200
        profile.proteinTarget = 150
        profile.carbsTarget = 240
        profile.fatTarget = 70

        let items: [FoodItem?] = dayPlan.map { FoodDatabase.shared.search($0.query, limit: 1).first?.item }
        let cal = Calendar.current
        let today = Date.now.startOfDay
        // Screenshots must show a few meals even early in the day: pretend it is at least 17:00.
        let nowMinutes = max(cal.component(.hour, from: .now) * 60 + cal.component(.minute, from: .now), 17 * 60)

        for offset in 0..<30 {
            let day = today.adding(days: -offset)
            for (index, plan) in dayPlan.enumerated() {
                guard let item = items[index] else { continue }
                // Today: only what has "already been eaten" (dinner left empty for screenshots).
                if offset == 0 && (plan.meal == .dinner || plan.hour * 60 + plan.minute > nowMinutes) { continue }
                // Some variety across days.
                if offset % 3 == 1 && plan.meal == .snack { continue }
                let factor = 1 + Double((offset * 7 + index * 3) % 5 - 2) * 0.08
                let entry = JournalEntry(item: item, grams: (plan.grams * factor).rounded(), day: day, meal: plan.meal)
                entry.createdAt = cal.date(bySettingHour: plan.hour, minute: plan.minute, second: 0, of: day) ?? day
                context.insert(entry)
            }
            let kg = 82 - Double(30 - offset) * 0.11 + sin(Double(offset)) * 0.3
            context.insert(WeightEntry(date: cal.date(bySettingHour: 7, minute: 30, second: 0, of: day) ?? day,
                                       kg: (kg * 10).rounded() / 10))
            for _ in 0..<(offset == 0 ? 5 : 8) { context.insert(WaterEntry(day: day, ml: 250)) }
        }
        for (offset, carbs) in [(2, 180.0), (3, 180), (5, 20)] {
            let values = NutrientValues([.calories: carbs * 4 + 300, .carbohydrates: carbs, .protein: 60, .totalFat: 7])
            let meal = FoodItem(source: .quickAdd, ref: nil, name: NamingView.unnamed, per100: values)
            context.insert(JournalEntry(item: meal, grams: 100, day: today.adding(days: -offset), meal: .dinner))
        }
        var plan = AssiettePlan()
        plan.carrySince = EngineDayKey.string(today.adding(days: -14))
        plan.phases = [
            RoadmapPhase(name: "Sèche", start: EngineDayKey.string(today.adding(days: -30)),
                         end: EngineDayKey.string(today.adding(days: 40)), kcal: 2200, slowRate: -0.4, fastRate: -0.6),
            RoadmapPhase(name: "Prise lente", start: EngineDayKey.string(today.adding(days: 41)),
                         end: EngineDayKey.string(today.adding(days: 150)), kcal: 2800, slowRate: 0.15, fastRate: 0.3),
        ]
        plan.ceilingKg = 80
        plan.goalLowKg = 79
        plan.goalHighKg = 80
        plan.waists = [.init(day: EngineDayKey.string(today.adding(days: -21)), cm: 86),
                       .init(day: EngineDayKey.string(today.adding(days: -7)), cm: 84.8)]
        plan.pots = [.init(name: "Grande casserole", grams: 760)]
        plan.batches = [.init(name: "Riz basmati", cookedOn: EngineDayKey.string(today), cookedGrams: 1060,
                              per100: NutrientValues([.calories: 132, .carbohydrates: 28.5, .protein: 2.7, .totalFat: 0.3]))]
        PlanStore.shared.plan = plan
        // Initials avatar on the Profil header, like the reference.
        UserDefaults.standard.set("Alex Martin", forKey: "profile.displayName")
        // Favorites row of the search tab (reference shows four).
        for index in [0, 3, 5, 6] {
            if let item = items[index] { context.insert(FavoriteFood(item: item)) }
        }
        try? context.save()
    }
}

/// The widget at its real size (iPhone Pro, medium and large) with one food already logged.
struct DemoWidgetPreview: View {
    @State private var feed: WidgetFeed?

    var body: some View {
        VStack(spacing: 24) {
            card(rows: 2, height: 170)
            card(rows: 5, height: 382)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.2, green: 0.28, blue: 0.38).ignoresSafeArea())
        .task {
            // The feed is written about a second after the journal is seeded.
            while feed == nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                feed = WidgetFeed.read()
            }
            guard let feed, let food = feed.foods(at: .now, limit: 1).first else { return }
            if WidgetTap.all().isEmpty { try? WidgetTap.cycle(food) }
            self.feed = feed
        }
    }

    private func card(rows: Int, height: CGFloat) -> some View {
        FoodsWidgetView(feed: feed, taps: feed == nil ? [] : WidgetTap.all(), date: .now, rows: rows)
            .padding(16)
            .frame(width: 364, height: height)
            .background(Color(red: 0.08, green: 0.08, blue: 0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
