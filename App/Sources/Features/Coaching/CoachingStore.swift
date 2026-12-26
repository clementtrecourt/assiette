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

    @ObservationIgnored private lazy var load = LatestLoad<CoachingSnapshot>(
        start: { Self.read() },
        publish: { [unowned self] fresh in
            // Same results: the screens have nothing to draw again.
            guard fresh != snapshot else { return }
            snapshot = fresh
            HomeStore.shared.refresh()
        })

    @discardableResult
    func refresh() -> Task<CoachingSnapshot, Never> { load.request() }

    /// The results with everything `context` knows, even what it has not saved yet: the background only
    /// reads what is in the store.
    func current(_ context: ModelContext) async -> CoachingSnapshot {
        if context.hasChanges { try? context.save() }
        return await refresh().value
    }

    private static func read() -> Task<CoachingSnapshot, Never> {
        Task.detached(priority: .userInitiated) {
            let context = ModelContext(AssietteStore.container)
            let profiles = FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])
            guard let profile = try? context.fetch(profiles).first else { return CoachingSnapshot() }
            return CoachingService.snapshot(profile: profile, context: context)
        }
    }
}
