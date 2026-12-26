import SwiftData
import SwiftUI
import UIKit
import WidgetKit

/// Moves what was logged from the widget into the journal.
@MainActor
enum WidgetInbox {
    /// Returns the ids of the new entries, for the undo.
    @discardableResult
    static func collect(into context: ModelContext) -> [UUID] {
        let taps = WidgetTap.all()
        guard !taps.isEmpty else { return [] }
        let start = Date.now.startOfDay.adding(days: -60)
        let past = (try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))) ?? []
        let foods = FoodHistory(past), feed = WidgetFeed.read()
        var added: [UUID] = []
        for tap in taps where QuickLog.entry(tap.id, in: context) == nil {
            // The food may have left the journal since the widget was drawn: the widget still knows it.
            guard let item = foods.item(tap.key) ?? feed?.foods[tap.key].map(Self.item) else { continue }
            let entry = JournalEntry(item: QuickLog.current(item, in: context), grams: tap.grams, day: tap.time, meal: .suggested(for: tap.time), at: tap.time)
            entry.id = tap.id
            context.insert(entry)
            added.append(tap.id)
        }
        // Only once they are safely in the journal.
        guard (try? context.save()) != nil else { return [] }
        for tap in taps { tap.remove() }
        return added
    }

    private static func item(_ food: WidgetFeed.Food) -> FoodItem {
        let parts = food.key.split(separator: ":", maxSplits: 1).map(String.init)
        return FoodItem(source: parts.first.flatMap(FoodSource.init(rawValue:)) ?? .quickAdd, ref: parts.count > 1 ? parts[1] : nil,
                        name: food.name, isLiquid: food.unit == "ml",
                        per100: NutrientValues([.calories: food.per100.kcal, .carbohydrates: food.per100.carbs,
                                                .protein: food.per100.protein, .totalFat: food.per100.fat]))
    }
}

/// Keeps the widgets up to date. Reads nothing in builds without them.
struct WidgetFeedModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.background { if WidgetFeed.container != nil { WidgetFeedUpdater() } }
    }
}

private struct WidgetFeedUpdater: View {
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Query private var entries: [JournalEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]

    init() {
        let start = Date.now.startOfDay.adding(days: -30)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start })
    }

    /// Changes with the journal, the targets and the day.
    private var signature: String {
        let target = profiles.first?.targets(on: .now, overrides: overrides)
        let macros = ([.calories] + Theme.macroOrder).map { String(target?.value($0) ?? 0) }.joined(separator: ",")
        let today = Date.now.startOfDay
        let eaten = entries.filter { $0.day >= today }.reduce(0) { $0 + $1.per100.calories * $1.grams }
        return "\(entries.count)|\(entries.reduce(0) { $0 + $1.grams })|\(eaten)|\(macros)|\(EngineDayKey.string(.now))"
    }

    var body: some View {
        Color.clear.task(id: signature) {
            // Digits typed one after the other make one update.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let profile = profiles.first else { return }
            let feed = await WidgetFeedBuilder.make(profile: profile, entries: entries, overrides: overrides)
            guard !Task.isCancelled, feed != WidgetFeed.read(), feed.write() else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

@MainActor
enum WidgetFeedBuilder {
    private static func amounts(_ values: NutrientValues) -> WidgetFeed.Amounts {
        .init(kcal: values.calories, carbs: values.carbs, protein: values.protein, fat: values.fat)
    }

    /// Without any screen: background refresh.
    static func refresh(_ context: ModelContext) async {
        guard WidgetFeed.container != nil,
              let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return }
        let start = Date.now.startOfDay.adding(days: -30)
        guard let entries = try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start })),
              let overrides = try? RemainingToday.overrides(profile: profile, entries: entries, context: context) else { return }
        let feed = await make(profile: profile, entries: entries, overrides: overrides)
        if feed != WidgetFeed.read(), feed.write() { WidgetCenter.shared.reloadAllTimelines() }
    }

    static func make(profile: UserProfile, entries: [JournalEntry], overrides: WeekdayCalorieTargets, now: Date = .now) async -> WidgetFeed {
        let remaining = RemainingToday(profile: profile, entries: entries, overrides: overrides)
        var feed = WidgetFeed(day: now.startOfDay, target: remaining.target.calories, left: amounts(remaining.left),
                              nextDay: amounts(profile.targets(on: now.adding(days: 1), overrides: overrides)))
        let foods = FoodHistory(entries)
        // Ranked as for a day without anything logged yet: the slots also serve tomorrow.
        let past = foods.logs.filter { $0.time < now.startOfDay }
        feed.slots = WidgetFeed.slotHours.map { hour in
            // The middle of the slot stands for all of it.
            let time = Calendar.current.date(bySettingHour: hour, minute: 59, second: 0, of: now) ?? now
            return .init(hour: hour, keys: Array(EngineSuggestions.rank(past, now: time).prefix(20)))
        }
        for key in Set(feed.slots.flatMap(\.keys)) {
            guard let item = foods.item(key) else { continue }
            feed.foods[key] = .init(key: key, name: item.name, unit: item.unitSymbol, quantities: foods.quantities(key),
                                    per100: amounts(item.per100), icon: await icon(item))
        }
        return feed
    }

    /// Draws the food's icon once into the shared folder and returns its file name.
    private static func icon(_ item: FoodItem) async -> String {
        // A new choice of icon makes a new file.
        let choice = FoodIconOverrides.shared.icon(for: item.id) ?? "auto"
        let name = "\(item.id)-\(choice)".map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }.map(String.init).joined().prefix(120) + ".png"
        guard let url = WidgetFeed.iconURL(String(name)), !FileManager.default.fileExists(atPath: url.path) else { return String(name) }
        // Offline with an illustration not downloaded yet: no file, tried again at the next update.
        if let image = await FoodIconLoader.shared.image(for: item, choice: FoodIconOverrides.shared.icon(for: item.id), pixelSide: 90),
           let data = image.pngData() {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return String(name)
    }
}

extension FoodIconLoader {
    /// Same choice of icon as `FoodIconView`, as a plain image.
    func image(for item: FoodItem, choice: String?, pixelSide: Int) async -> UIImage? {
        if let choice {
            if let illustration = FoodIconOverrides.illustration(choice) { return await image(name: illustration, pixelSide: pixelSide) }
            if let emoji = Self.emoji(choice, pixelSide: pixelSide) { return emoji }
        }
        if let emoji = item.fluent.flatMap({ Self.emoji($0, pixelSide: pixelSide) }) { return emoji }
        var illustration = item.icon
        if item.source == .openNutrition {
            if illustration == nil, let id = item.ref.flatMap({ Int64($0) }) {
                let names = await iconNames(forFoodId: id)
                if let emoji = names.fluent.flatMap({ Self.emoji($0, pixelSide: pixelSide) }) { return emoji }
                illustration = names.icon
            }
        } else if let emoji = FoodEmojiMatcher.match(name: item.name).flatMap({ Self.emoji($0, pixelSide: pixelSide) }) {
            return emoji
        }
        if illustration == nil {
            switch await FoodAutoIcon.shared.icon(for: item.name) {
            case .emoji(let name): return Self.emoji(name, pixelSide: pixelSide)
            case .illustration(let name): illustration = name
            case nil: return Self.emoji(FoodAutoIcon.generic, pixelSide: pixelSide)
            }
        }
        guard let illustration else { return nil }
        return await image(name: illustration, pixelSide: pixelSide)
    }

    private static func emoji(_ name: String, pixelSide: Int) -> UIImage? {
        guard FoodEmojiMatcher.hasAsset(name), let source = UIImage(named: FoodEmojiMatcher.assetName(name)) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: pixelSide, height: pixelSide)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in source.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// Whether the widget can work on this phone, which depends on how the IPA was signed.
enum WidgetStatus {
    static var text: String {
        let plugins = (try? FileManager.default.contentsOfDirectory(atPath: Bundle.main.builtInPlugInsURL?.path ?? "")) ?? []
        guard plugins.contains(where: { $0.hasSuffix(".appex") }) else { return "Absent de cette version" }
        return WidgetFeed.container == nil ? "Bloqué par la signature" : "Prêt"
    }
}
