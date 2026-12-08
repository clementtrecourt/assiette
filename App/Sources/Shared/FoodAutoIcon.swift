import Foundation

/// Icon for a food name that neither the dataset nor `FoodEmojiMatcher` covers (most scanned
/// products, quick adds, recipes): the best icon among the generic database foods matching the
/// name, i.e. the first suggestion of the icon picker. Each name is searched once; answers are
/// kept in UserDefaults and dropped when the app build changes, since a new database or search
/// can find better ones.
actor FoodAutoIcon {
    static let shared = FoodAutoIcon()

    /// Bundled Fluent Emoji shown when nothing matches, while loading and offline.
    nonisolated static let generic = "fork_and_knife_with_plate"

    enum Choice: Equatable, Sendable {
        case emoji(String)
        case illustration(String)
    }

    private static let defaultsKey = "food.autoIcons"
    private static let buildKey = "food.autoIcons.build"
    private static let capacity = 3000

    private let defaults: UserDefaults
    private var answers: [String: String]
    private var inFlight: [String: Task<Choice?, Never>] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        if defaults.string(forKey: Self.buildKey) == build {
            answers = defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
        } else {
            answers = [:]
            defaults.removeObject(forKey: Self.defaultsKey)
            defaults.set(build, forKey: Self.buildKey)
        }
    }

    func icon(for name: String) async -> Choice? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        if let stored = answers[key] { return Self.decode(stored) }
        if let task = inFlight[key] { return await task.value }
        let task = Task.detached(priority: .utility) {
            Self.pick(FoodDatabase.shared.search(key, kinds: [.everyday, .prepared, .restaurant], limit: 40))
        }
        inFlight[key] = task
        let choice = await task.value
        inFlight[key] = nil
        if answers.count >= Self.capacity { answers.removeAll() }
        answers[key] = Self.encode(choice)
        defaults.set(answers, forKey: Self.defaultsKey)
        return choice
    }

    /// First food, in search order, with a bundled emoji or an illustration (emoji preferred
    /// on the same food, as `FoodIconView` does).
    nonisolated static func pick(_ foods: [Food]) -> Choice? {
        for food in foods {
            if let emoji = food.fluent, FoodEmojiMatcher.hasAsset(emoji) { return .emoji(emoji) }
            if let icon = food.icon, !icon.isEmpty { return .illustration(icon) }
        }
        return nil
    }

    private static func encode(_ choice: Choice?) -> String {
        switch choice {
        case .emoji(let name): "e:" + name
        case .illustration(let name): "i:" + name
        case nil: ""
        }
    }

    private static func decode(_ value: String) -> Choice? {
        if value.hasPrefix("e:") { return .emoji(String(value.dropFirst(2))) }
        if value.hasPrefix("i:") { return .illustration(String(value.dropFirst(2))) }
        return nil
    }
}
