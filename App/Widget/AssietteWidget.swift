import SwiftUI
import WidgetKit

private struct RemainingEntry: TimelineEntry {
    var date: Date
    var target = 0.0
    var left: WidgetFeed.Amounts?
}

private struct RemainingProvider: TimelineProvider {
    private static let sample = WidgetFeed(day: .now, target: 2200, left: .init(kcal: 850, carbs: 95, protein: 48, fat: 22), nextDay: .init(kcal: 2200))

    func placeholder(in context: Context) -> RemainingEntry { RemainingEntry(date: .now, target: Self.sample.target, left: Self.sample.left) }

    func getSnapshot(in context: Context, completion: @escaping (RemainingEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(.now))
    }

    /// The app reloads the widget after each change; at midnight it moves on to the next day.
    func getTimeline(in context: Context, completion: @escaping (Timeline<RemainingEntry>) -> Void) {
        let midnight = WidgetTimes.midnight(after: .now)
        completion(Timeline(entries: [entry(.now), entry(midnight)], policy: .after(midnight)))
    }

    private func entry(_ date: Date) -> RemainingEntry {
        let feed = WidgetFeed.read()
        return RemainingEntry(date: date, target: feed.map { Calendar.current.isDate($0.day, inSameDayAs: date) ? $0.target : $0.nextDay.kcal } ?? 0,
                              left: feed?.left(at: date, taps: WidgetTap.all()))
    }
}

private enum WidgetTimes {
    static func midnight(after date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date.addingTimeInterval(86400)
    }

    /// Now, then each hour the suggestions change, over a day.
    static func slots(from date: Date) -> [Date] {
        let calendar = Calendar.current
        let days = [calendar.startOfDay(for: date), midnight(after: date)]
        let hours = days.flatMap { day in
            WidgetFeed.slotHours.compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day) }
        }
        return [date] + hours.filter { $0 > date && $0 < date.addingTimeInterval(86400) }
    }
}

// MARK: - Foods

private struct FoodsEntry: TimelineEntry {
    var date: Date
    var feed: WidgetFeed?
    var taps: [WidgetTap] = []
}

private struct FoodsProvider: TimelineProvider {
    func placeholder(in context: Context) -> FoodsEntry { FoodsEntry(date: .now, feed: WidgetFeed.read()) }

    func getSnapshot(in context: Context, completion: @escaping (FoodsEntry) -> Void) {
        completion(FoodsEntry(date: .now, feed: WidgetFeed.read(), taps: WidgetTap.all()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FoodsEntry>) -> Void) {
        let feed = WidgetFeed.read(), taps = WidgetTap.all(), now = Date.now
        var dates = WidgetTimes.slots(from: now)
        // A logged tile turns back to normal once its quantity can no longer be changed.
        dates += taps.map { $0.time.addingTimeInterval(WidgetTap.correctionDelay) }.filter { $0 > now }
        completion(Timeline(entries: dates.sorted().map { FoodsEntry(date: $0, feed: feed, taps: taps) }, policy: .atEnd))
    }
}

private struct FoodsView: View {
    let entry: FoodsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        FoodsWidgetView(feed: entry.feed, taps: entry.taps, date: entry.date, rows: family == .systemLarge ? 5 : 2)
            .containerBackground(for: .widget) { Color(red: 0.08, green: 0.08, blue: 0.08) }
            .environment(\.colorScheme, .dark)
            .widgetURL(URL(string: "assiette://solver"))
    }
}

struct FoodsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetFeed.foodsKind, provider: FoodsProvider()) { FoodsView(entry: $0) }
            .configurationDisplayName("À noter")
            .description("Vos aliments habituels à cette heure. Une touche note, une autre change la quantité.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - Remaining

private struct RemainingView: View {
    let entry: RemainingEntry
    @Environment(\.widgetFamily) private var family

    private func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "fr_FR"))) }

    /// Morning: breakfast. Afterwards: finish the day.
    private var link: URL? {
        URL(string: Calendar.current.component(.hour, from: entry.date) < 11 ? "assiette://breakfast" : "assiette://solver")
    }

    var body: some View {
        Group {
            if let left = entry.left {
                if family == .accessoryCircular {
                    Gauge(value: min(max(left.kcal, 0), max(entry.target, 1)), in: 0...max(entry.target, 1)) { Text("kcal") } currentValueLabel: {
                        Text(text(left.kcal)).minimumScaleFactor(0.5)
                    }
                    .gaugeStyle(.accessoryCircular)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(left.kcal >= 0 ? "Restant" : "En trop").font(.caption).foregroundStyle(.secondary)
                        Text("\(text(abs(left.kcal))) kcal").font(.title3.bold()).minimumScaleFactor(0.7)
                        Text("G \(text(left.carbs))  P \(text(left.protein))  L \(text(left.fat))").font(.caption).minimumScaleFactor(0.7)
                    }
                    .lineLimit(1)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Label("Ouvrir Assiette", systemImage: "fork.knife").font(.caption)
            }
        }
        .containerBackground(for: .widget) { Color(red: 0.08, green: 0.08, blue: 0.08) }
        .environment(\.colorScheme, .dark)
        .widgetURL(link)
    }
}

@main
struct AssietteWidgets: WidgetBundle {
    var body: some Widget {
        FoodsWidget()
        AssietteWidget()
    }
}

struct AssietteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetFeed.kind, provider: RemainingProvider()) { RemainingView(entry: $0) }
            .configurationDisplayName("Reste du jour")
            .description("Calories et macros restantes, avec l'accès direct au repas à noter.")
            .supportedFamilies([.accessoryRectangular, .accessoryCircular, .systemSmall])
    }
}
