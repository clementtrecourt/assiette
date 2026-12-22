import Foundation

/// What the lock screen shows, written by the app and read by the widget through the app group.
/// Compiled in both targets.
struct WidgetFeed: Codable, Equatable {
    static let group = "group.app.assiette.ios"
    static let kind = "AssietteRemaining"

    var day: Date
    var target: Double
    var kcal: Double
    var carbs: Double
    var protein: Double
    var fat: Double

    /// nil in builds signed without the app group: the app then simply has no widget to feed.
    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "widget.json")
    }

    static func read() -> WidgetFeed? {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WidgetFeed.self, from: $0) }
    }

    /// Returns false when there is nowhere to write.
    func write() -> Bool {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }
}
