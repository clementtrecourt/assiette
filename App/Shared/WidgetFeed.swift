import Foundation

/// What the widget shows and what is logged from it, exchanged with the app through files in the
/// app group. Compiled in both targets.
struct WidgetFeed: Codable, Equatable {
    struct Amounts: Codable, Equatable {
        var kcal = 0.0, carbs = 0.0, protein = 0.0, fat = 0.0
    }

    struct Food: Codable, Equatable {
        /// `FoodItem.id`
        var key: String
        var name: String
        var unit: String
        /// Last distinct quantities, latest first.
        var quantities: [Double]
        var per100: Amounts
        /// PNG in the icons folder.
        var icon: String
    }

    /// Foods usually eaten around an hour of the day.
    struct Slot: Codable, Equatable {
        var hour: Int
        var keys: [String]
    }

    static let kind = "AssietteRemaining"
    static let foodsKind = "AssietteFoods"
    /// Hours at which the suggestions change. The widget moves on by itself, app closed.
    static let slotHours = [0, 6, 9, 11, 13, 15, 17, 19, 21]

    /// Day `left` is about.
    var day: Date
    var target: Double
    var left: Amounts
    /// Full targets of the next day, for the first meals before the app is opened.
    var nextDay: Amounts
    var foods: [String: Food] = [:]
    var slots: [Slot] = []

    // MARK: Files

    /// nil in builds signed without an app group: there is then no widget to feed.
    static var container: URL? = {
        for group in groups {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        }
        return nil
    }()

    /// Re-signing tools may rename the group: the provisioning profile inside the bundle has the
    /// real name, for the app and for the widget alike.
    private static var groups: [String] {
        let standard = "group.app.assiette.ios"
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return [standard] }
        return provisionedGroups(data) + [standard]
    }

    /// The profile is a signed envelope around a plain XML property list.
    static func provisionedGroups(_ profile: Data) -> [String] {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil),
              let entitlements = (plist as? [String: Any])?["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        // A wildcard cannot be opened by name.
        return groups.filter { !$0.contains("*") }.sorted()
    }

    private static func url(_ path: String) -> URL? { container?.appending(path: path) }

    static func read() -> WidgetFeed? {
        url("widget.json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WidgetFeed.self, from: $0) }
    }

    /// Returns false when there is nowhere to write.
    func write() -> Bool {
        guard let url = Self.url("widget.json"), let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    static func iconURL(_ name: String) -> URL? { url("icons/\(name)") }

    // MARK: Reading

    func foods(at date: Date, limit: Int, calendar: Calendar = .current) -> [Food] {
        let hour = calendar.component(.hour, from: date)
        let slot = slots.filter { $0.hour <= hour }.max { $0.hour < $1.hour } ?? slots.first
        return (slot?.keys ?? []).prefix(limit).compactMap { foods[$0] }
    }

    /// What is left at `date`, foods logged from the widget included. nil once the app has not been
    /// opened for more than a day: the figures would be made up.
    func left(at date: Date, taps: [WidgetTap], calendar: Calendar = .current) -> Amounts? {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? -1
        guard days == 0 || days == 1 else { return nil }
        var result = days == 0 ? left : nextDay
        for tap in taps where calendar.isDate(tap.time, inSameDayAs: date) {
            guard let per100 = foods[tap.key]?.per100 else { continue }
            result.kcal -= per100.kcal * tap.grams / 100
            result.carbs -= per100.carbs * tap.grams / 100
            result.protein -= per100.protein * tap.grams / 100
            result.fat -= per100.fat * tap.grams / 100
        }
        return result
    }
}

/// A food logged from the widget, waiting for the app to put it in the journal. One file each, so
/// the widget and the app never rewrite the same one.
struct WidgetTap: Codable, Equatable, Identifiable {
    /// Also the id of the journal entry: collecting the same file twice cannot log it twice.
    var id = UUID()
    var key: String
    var grams: Double
    var time: Date

    /// Within this delay another tap on the same food changes its quantity.
    static let correctionDelay: TimeInterval = 600

    private static var folder: URL? { WidgetFeed.container?.appending(path: "taps", directoryHint: .isDirectory) }
    private var file: URL? { Self.folder?.appending(path: "\(id.uuidString).json") }

    static func all() -> [WidgetTap] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { try? JSONDecoder().decode(WidgetTap.self, from: Data(contentsOf: $0)) }.sorted { $0.time < $1.time }
    }

    func save() throws {
        guard let folder = Self.folder, let file else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove() {
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// First tap: the last quantity. Next ones: the quantities before it, then nothing.
    static func cycle(_ food: WidgetFeed.Food, now: Date = .now) throws {
        guard let first = food.quantities.first else { return }
        guard var tap = pending(food.key, in: all(), now: now) else {
            return try WidgetTap(key: food.key, grams: first, time: now).save()
        }
        let index = food.quantities.firstIndex { abs($0 - tap.grams) < 0.5 } ?? food.quantities.count
        if index + 1 < food.quantities.count {
            tap.grams = food.quantities[index + 1]
            try tap.save()
        } else {
            tap.remove()
        }
    }

    static func pending(_ key: String, in taps: [WidgetTap], now: Date) -> WidgetTap? {
        taps.last { $0.key == key && now.timeIntervalSince($0.time) < correctionDelay }
    }
}
