import SwiftUI

/// Number parsing / formatting for editable text fields (French decimal comma accepted).
enum CustomFoodsNumber {
    /// Parses "12,5", "12.5", "1 234,5". Returns nil for empty or invalid text.
    static func parse(_ text: String) -> Double? {
        let cleaned = text
            .filter { !$0.isWhitespace }
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// Text suitable for an editable field: no grouping separator, French decimal comma.
    static func text(_ value: Double, maxFractionDigits: Int = 2) -> String {
        value.formatted(
            .number
                .precision(.fractionLength(0...maxFractionDigits))
                .grouping(.never)
                .locale(Formatters.locale)
        )
    }
}

/// Small text helpers shared by the custom foods screens.
enum CustomFoodsText {
    /// Lowercased, accent-folded.
    static func fold(_ text: String) -> String {
        text.lowercased().folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    /// True when every word of `query` appears in the name or brand (accent-insensitive).
    static func matches(_ query: String, name: String, brand: String?) -> Bool {
        let words = fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = fold(name + " " + (brand ?? ""))
        return words.allSatisfy { haystack.contains($0) }
    }

    /// Trimmed text, or nil when blank.
    static func nilIfBlank(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// "148 kcal · 18 G · 2 P · 7 L" of a form, as four columns: the macros with their share of energy.
struct CustomFoodsMacroSummary: View {
    let values: NutrientValues

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            column("kcal", Formatters.number(values.calories, maxFractionDigits: 0), key: .calories, share: 1)
            ForEach(Theme.macroOrder, id: \.self) { key in
                let grams = values.value(key)
                column(Theme.letter(for: key), "\(Formatters.number(grams, maxFractionDigits: grams < 10 ? 1 : 0)) g", key: key,
                       share: values.calories > 0 ? min(grams * (key == .totalFat ? 9 : 4) / values.calories, 1) : 0)
            }
        }
    }

    private func column(_ name: String, _ value: String, key: NutrientKey, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value)
                .font(Theme.font(17, .bold, relativeTo: .headline))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            ProgressBar(value: share, total: 1, color: Theme.color(for: key), height: 4)
            Text(key == .calories ? name : "\(name) · \(Formatters.percent(share))")
                .font(Theme.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
