import Foundation

/// Last value decoded from a blob kept in UserDefaults. The screens ask for the settings many times
/// per render; the bytes tell when they changed.
final class DecodeMemo<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var last: (data: Data, value: Value)?

    func value(_ data: Data, decode: (Data) -> Value?) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        if let last, last.data == data { return last.value }
        guard let value = decode(data) else { return nil }
        last = (data, value)
        return value
    }
}
