import Foundation

/// Runs a background load, one at a time. Requests made while it runs are answered by a single other
/// load at the end of it, so that digits typed quickly never queue up.
@MainActor
final class LatestLoad<Value: Sendable> {
    private let start: @MainActor () -> Task<Value, Never>
    private let publish: @MainActor (Value) -> Void
    private var running: Task<Value, Never>?
    private var requests = 0

    init(start: @escaping @MainActor () -> Task<Value, Never>, publish: @escaping @MainActor (Value) -> Void) {
        self.start = start
        self.publish = publish
    }

    @discardableResult
    func request() -> Task<Value, Never> {
        requests += 1
        if let running { return running }
        // Started here rather than in the task below: at launch the main thread is busy.
        let first = start(), request = requests
        let task = Task {
            var answered = request
            var value = await first.value
            while answered != requests {
                answered = requests
                value = await start().value
            }
            running = nil
            publish(value)
            return value
        }
        running = task
        return task
    }
}
