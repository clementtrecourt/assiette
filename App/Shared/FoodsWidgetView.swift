import AppIntents
import SwiftUI
import WidgetKit

/// Runs in the widget's process, app closed: it only leaves a file for the app to collect.
struct LogFromWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "Noter un aliment du widget"
    static var isDiscoverable = false

    @Parameter(title: "Aliment") var key: String

    init() {}
    init(key: String) { self.key = key }

    func perform() async throws -> some IntentResult {
        if let food = WidgetFeed.read()?.foods[key] { try WidgetTap.cycle(food) }
        // The system redraws the widget that was touched, not the one that shows what is left.
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Foods usually eaten at this hour, one tap each, under what is left of the day.
struct FoodsWidgetView: View {
    let feed: WidgetFeed?
    let taps: [WidgetTap]
    let date: Date
    let rows: Int

    private static let green = Color(red: 0.36, green: 0.73, blue: 0.53)

    private func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "fr_FR")))
    }

    var body: some View {
        if let feed, case let foods = feed.foods(at: date, limit: rows * 4), !foods.isEmpty {
            VStack(spacing: 7) {
                header(feed.left(at: date, taps: taps))
                // Rows share the height, which differs from one iPhone to the next.
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(0..<4, id: \.self) { column in
                            if row * 4 + column < foods.count { tile(foods[row * 4 + column]) } else { Color.clear }
                        }
                    }
                }
            }
        } else {
            Label("Ouvrez Assiette une fois pour remplir ce widget", systemImage: "fork.knife")
                .font(.caption)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ left: WidgetFeed.Amounts?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if let left {
                Text(text(abs(left.kcal))).font(.system(size: 18, weight: .bold))
                    + Text(left.kcal >= 0 ? " kcal restantes" : " kcal en trop").font(.system(size: 12))
                Spacer(minLength: 4)
                Text("G \(text(left.carbs))  P \(text(left.protein))  L \(text(left.fat))").font(.system(size: 12, weight: .medium))
            } else {
                Text("Assiette").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(.white)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func tile(_ food: WidgetFeed.Food) -> some View {
        let grams = WidgetTap.pending(food.key, in: taps, now: date)?.grams
        let shown = "\(text(grams ?? food.quantities.first ?? 0)) \(food.unit)"
        return Button(intent: LogFromWidgetIntent(key: food.key)) {
            VStack(spacing: 1) {
                if let url = WidgetFeed.iconURL(food.icon), let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 25, height: 25)
                } else {
                    Text(food.name.prefix(4)).font(.system(size: 11, weight: .medium)).frame(height: 25)
                }
                Text(shown).font(.system(size: 12, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(grams == nil ? .white : .black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(grams == nil ? Color.white.opacity(0.13) : Self.green, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(grams == nil ? "Noter \(food.name), \(shown)" : "\(food.name) noté, \(shown). Toucher pour changer")
    }
}
