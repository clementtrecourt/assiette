import Foundation
import Observation
import SwiftData

/// What the main screens show of the journal, as plain values read in the background after each save.
///
/// A `@Query` reads all its rows again, on the main thread, each time anything is saved, even for a
/// hidden tab: with five of them, one digit typed cost several frames. Here one background read serves
/// every screen, and a value that did not change redraws nothing.
@Observable
@MainActor
final class HomeStore {
    static let shared = HomeStore()

    /// Food logged over the last 60 days (and at least the last 150 entries), oldest first.
    private(set) var history: [LoggedFood] = []
    /// Latest first, with the values a personal food has now.
    private(set) var favorites: [FoodItem] = []
    /// Personal foods and recipes, by name.
    private(set) var customFoods: [FoodItem] = []
    /// Accueil; nil until the first read is over.
    private(set) var digest: DashboardDigest?
    /// The first read is over.
    private(set) var isReady = false
    /// Weekly balance per day (start of day).
    private(set) var carry: [Date: Double] = [:]
    /// Quick adds still waiting for a name.
    private(set) var unnamedCount = 0

    struct Reading: Sendable {
        var history: [LoggedFood] = []
        var favorites: [FoodItem] = []
        var customFoods: [FoodItem] = []
        var digest: DashboardDigest
        var carry: [Date: Double] = [:]
        var unnamedCount = 0
    }

    @ObservationIgnored private var engineKey: String?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private lazy var load = LatestLoad<Reading>(
        start: {
            let snapshot = CoachingStore.shared.snapshot
            return Task.detached(priority: .userInitiated) { Self.read(ModelContext(AssietteStore.container), snapshot: snapshot) }
        },
        publish: { [unowned self] in publish($0) })

    /// First read, then one after each save, wherever it comes from.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { _ = HomeStore.shared.refresh() }
        }
        refresh()
    }

    /// For what is not saved with SwiftData: settings, plan, a new day.
    @discardableResult
    func refresh() -> Task<Reading, Never> { load.request() }

    private func publish(_ new: Reading) {
        if new.history != history { history = new.history }
        if new.favorites != favorites { favorites = new.favorites }
        if new.customFoods != customFoods { customFoods = new.customFoods }
        if new.carry != carry { carry = new.carry }
        if new.unnamedCount != unnamedCount { unnamedCount = new.unnamedCount }
        if new.digest != digest { digest = new.digest }
        if !isReady { isReady = true }
        // The engine reads years of history: only when one of its inputs changed. The launch starts it
        // on its own.
        if let engineKey, engineKey != new.digest.engineKey { CoachingStore.shared.refresh() }
        engineKey = new.digest.engineKey
    }

    // MARK: Reading, on the thread of `context`

    nonisolated static func read(_ context: ModelContext, snapshot: CoachingSnapshot, today: Date = .now.startOfDay) -> Reading {
        let start = today.adding(days: -60)
        var recent = FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }, sortBy: [SortDescriptor(\.createdAt)])
        var entries = (try? context.fetch(recent)) ?? []
        if entries.count < 150 {
            recent = FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            recent.fetchLimit = 150
            let latest = ((try? context.fetch(recent)) ?? []).filter { $0.day < start }
            entries = latest.reversed() + entries
        }
        // Enough for the 30-day grid with two weigh-ins a day; the engine reads them all.
        var weighIns = FetchDescriptor<WeightEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        weighIns.fetchLimit = 60
        let weights = ((try? context.fetch(weighIns)) ?? []).reversed().map { ProgressChartPoint(date: $0.date, value: $0.kg) }
        let profile = (try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])))?.first
        let checkIns = (try? context.fetch(FetchDescriptor<CoachingCheckIn>(sortBy: [SortDescriptor(\.date)]))) ?? []
        let customs = ((try? context.fetch(FetchDescriptor<CustomFood>(sortBy: [SortDescriptor(\.name)]))) ?? []).map(\.item)
        let current = Dictionary(customs.map { ($0.id, $0) }) { first, _ in first }
        let favorites = (try? context.fetch(FetchDescriptor<FavoriteFood>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []

        let plan = AssiettePlan.stored()
        var targets = WeekdayCalorieTargets.current
        let carry = WeekBalance.carry(entries: entries, checkIns: checkIns, profile: profile, targets: targets, plan: plan, today: today)
        targets.carry = carry
        let unnamed = entries.filter { $0.sourceRaw == FoodSource.quickAdd.rawValue && $0.name == NamingView.unnamed && $0.day >= start }
        return Reading(history: entries.map(LoggedFood.init), favorites: favorites.map { current[$0.key] ?? $0.item }, customFoods: customs,
                       digest: DashboardDigest(today: today, profile: profile, entries: entries, weights: weights, checkIns: checkIns,
                                               overrides: targets, plan: plan, snapshot: snapshot),
                       carry: carry, unnamedCount: unnamed.count)
    }
}
