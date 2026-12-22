import SwiftUI
import WidgetKit

private struct RemainingEntry: TimelineEntry {
    var date: Date
    var feed: WidgetFeed?
}

private struct RemainingProvider: TimelineProvider {
    private static let sample = WidgetFeed(day: .now, target: 2200, kcal: 850, carbs: 95, protein: 48, fat: 22)

    func placeholder(in context: Context) -> RemainingEntry { RemainingEntry(date: .now, feed: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (RemainingEntry) -> Void) {
        completion(RemainingEntry(date: .now, feed: context.isPreview ? Self.sample : current(.now)))
    }

    /// The app reloads the widget after each change; at midnight yesterday's figures are dropped.
    func getTimeline(in context: Context, completion: @escaping (Timeline<RemainingEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        completion(Timeline(entries: [RemainingEntry(date: now, feed: current(now)), RemainingEntry(date: midnight, feed: nil)],
                            policy: .after(midnight)))
    }

    private func current(_ now: Date) -> WidgetFeed? {
        WidgetFeed.read().flatMap { Calendar.current.isDate($0.day, inSameDayAs: now) ? $0 : nil }
    }
}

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
            if let feed = entry.feed {
                if family == .accessoryCircular {
                    Gauge(value: min(max(feed.kcal, 0), feed.target), in: 0...max(feed.target, 1)) { Text("kcal") } currentValueLabel: {
                        Text(text(feed.kcal)).minimumScaleFactor(0.5)
                    }
                    .gaugeStyle(.accessoryCircular)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(feed.kcal >= 0 ? "Restant" : "En trop").font(.caption).foregroundStyle(.secondary)
                        Text("\(text(abs(feed.kcal))) kcal").font(.title3.bold()).minimumScaleFactor(0.7)
                        Text("G \(text(feed.carbs))  P \(text(feed.protein))  L \(text(feed.fat))").font(.caption).minimumScaleFactor(0.7)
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
struct AssietteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetFeed.kind, provider: RemainingProvider()) { RemainingView(entry: $0) }
            .configurationDisplayName("Reste du jour")
            .description("Calories et macros restantes, avec l'accès direct au repas à noter.")
            .supportedFamilies([.accessoryRectangular, .accessoryCircular, .systemSmall])
    }
}
