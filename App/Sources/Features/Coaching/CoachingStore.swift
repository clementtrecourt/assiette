import Foundation
import Observation
import SwiftData

/// The engine's results for the screens. Reading years of weigh-ins takes far longer than the maths, so
/// it is done away from the main thread, once for all the screens.
@Observable
@MainActor
final class CoachingStore {
    static let shared = CoachingStore()

    private(set) var snapshot = CoachingSnapshot()

    @ObservationIgnored private var loading: Task<CoachingSnapshot, Never>?
    @ObservationIgnored private var requests = 0

    /// Requests made while a load is running are answered by one more load at the end of it.
    @discardableResult
    func refresh() -> Task<CoachingSnapshot, Never> {
        requests += 1
        if let loading { return loading }
        let request = requests, first = Self.load()
        let task = Task {
            var answered = request
            var fresh = await first.value
            while answered != requests {
                answered = requests
                fresh = await Self.load().value
            }
            // Same results: the screens have nothing to draw again.
            if fresh != snapshot { snapshot = fresh }
            loading = nil
            return fresh
        }
        loading = task
        return task
    }

    /// The results with everything `context` knows, even what it has not saved yet: the background only
    /// reads what is in the store.
    func current(_ context: ModelContext) async -> CoachingSnapshot {
        if context.hasChanges { try? context.save() }
        return await refresh().value
    }

    private static func load() -> Task<CoachingSnapshot, Never> {
        Task.detached(priority: .userInitiated) {
            let context = ModelContext(AssietteStore.container)
            let profiles = FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])
            guard let profile = try? context.fetch(profiles).first else { return CoachingSnapshot() }
            return CoachingService.snapshot(profile: profile, context: context)
        }
    }
}
