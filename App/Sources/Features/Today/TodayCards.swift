import SwiftData
import SwiftUI

// MARK: - Hairline

/// 1 pt horizontal rule (`Theme.separator` by default).
struct TodayHairline: View {
    var color: Color = Theme.separator

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(height: Theme.hairline)
            .accessibilityHidden(true)
    }
}

// MARK: - Round icon button label

// MARK: - Pinned macro header

/// Pinned header: 4 equal columns kcal / G / P / L (DESIGN.md macro order), each with the
/// remaining (or consumed) value and a 5 pt bar in the macro color.
struct TodayMacroHeader: View {
    let totals: NutrientValues
    let targets: TodayTargets
    let showsConsumed: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            TodayMacroHeaderColumn(key: .calories, consumed: totals.calories,
                                   target: targets.calories, showsConsumed: showsConsumed)
            ForEach(Theme.macroOrder) { key in
                TodayMacroHeaderColumn(key: key, consumed: totals.value(key),
                                       target: Self.target(for: key, in: targets),
                                       showsConsumed: showsConsumed)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityHint(showsConsumed ? "Touchez pour afficher le restant" : "Touchez pour afficher le consommé")
    }

    static func target(for key: NutrientKey, in targets: TodayTargets) -> Double {
        switch key {
        case .calories: targets.calories
        case .carbohydrates: targets.carbs
        case .protein: targets.protein
        case .totalFat: targets.fat
        default: 0
        }
    }
}

/// One header column: "G 165" (or "1 251 kcal") + a 5 pt bar right under it. Remaining mode: the bar shows the
/// remaining share, anchored on the trailing edge; consumed mode: the eaten share from the left.
struct TodayMacroHeaderColumn: View {
    let key: NutrientKey
    let consumed: Double
    let target: Double
    let showsConsumed: Bool

    private var isCalories: Bool { key == .calories }
    private var color: Color { Theme.color(for: key) }
    private var remaining: Double { target - consumed }
    private var displayed: Double { showsConsumed ? consumed : remaining }
    private var isNegative: Bool { !showsConsumed && remaining.rounded() < 0 }

    private var fraction: Double {
        guard target > 0 else { return 0 }
        let value = showsConsumed ? consumed / target : remaining / target
        return min(max(value, 0), 1)
    }

    private var barColor: Color {
        if showsConsumed, target > 0, consumed > target * 1.05 { return Theme.overTarget }
        return color
    }

    var body: some View {
        // Reference: bar top 14 pt under the value cap.
        VStack(alignment: .leading, spacing: 1.5) {
            valueLine
            TodayMacroBar(fraction: fraction, fromTrailing: !showsConsumed, color: barColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var valueLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isCalories {
                Image(systemName: "flame.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            } else {
                // MF: ~12.5 pt labels (digit height 8.7 pt).
                Text(Theme.letter(for: key))
                    .font(Theme.font(12.5, .bold, relativeTo: .footnote))
                    .foregroundStyle(Theme.textPrimary)
            }
            (Text(Formatters.number(displayed, maxFractionDigits: 0))
                .foregroundColor(isNegative ? Theme.overTarget : Theme.textPrimary)
             + Text(showsConsumed ? (isCalories ? " kcal" : " g") : " rest.")
                .foregroundColor(Theme.textPrimary))
                .font(Theme.font(12.5, .regular, relativeTo: .footnote))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var accessibilityText: String {
        let unit = isCalories ? "kcal" : "g"
        let name = isCalories ? "Calories" : key.label
        let c = Formatters.number(consumed, maxFractionDigits: 0)
        let t = Formatters.number(target, maxFractionDigits: 0)
        let r = Formatters.number(remaining, maxFractionDigits: 0)
        return "\(name) : \(c) sur \(t) \(unit), reste \(r)"
    }
}

/// 5 pt track + fill; `fromTrailing` anchors the fill on the right (remaining share).
private struct TodayMacroBar: View {
    let fraction: Double
    let fromTrailing: Bool
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: fromTrailing ? .trailing : .leading) {
                Rectangle().fill(Theme.track)
                Rectangle()
                    .fill(color)
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 5)
        .animation(.quick, value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: - Time helpers

enum TodayTimeFormat {
    /// "7:45", "12:05".
    static func short(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        return "\(hour):" + (minute < 10 ? "0\(minute)" : "\(minute)")
    }

    /// Timeline pill label: "07:00", "13:00".
    static func hour(_ hour: Int) -> String {
        (hour < 10 ? "0\(hour)" : "\(hour)") + ":00"
    }
}

enum TodayTimelineMetrics {
    static let leading: CGFloat = 16
    /// Space between the screen's trailing edge and the hour pills.
    static let pillTrailing: CGFloat = 6
    static let pillWidth: CGFloat = 58
    static let pillHeight: CGFloat = 25
    /// Distance from the trailing edge to the vertical line (center of the pills).
    static let lineCenterTrailing: CGFloat = pillTrailing + pillWidth / 2
    /// Food cards stop before the pill column.
    static let cardTrailing: CGFloat = pillTrailing + pillWidth + 6
    /// Reference: 52 pt pitch between empty hour slots (MF frame: 07:00 → 16:00 in 468 pt).
    static let hourRowHeight: CGFloat = 52
    static let addSize: CGFloat = 25
    static let cardIconSize: CGFloat = 40
    static let cardRadius: CGFloat = 13
}

// MARK: - Timeline model

/// Entries of one day grouped by the hour of `createdAt` (Calendar.current), with totals.
/// Built once per body evaluation.
struct TodayHourBuckets {
    private(set) var entriesByHour: [Int: [JournalEntry]] = [:]
    private(set) var totalsByHour: [Int: NutrientValues] = [:]
    private(set) var earliestHour: Int?

    init(entries: [JournalEntry]) {
        let calendar = Calendar.current
        for entry in entries {
            let hour = calendar.component(.hour, from: entry.createdAt)
            entriesByHour[hour, default: []].append(entry)
        }
        for (hour, list) in entriesByHour {
            let sorted = list.sorted { $0.createdAt < $1.createdAt }
            entriesByHour[hour] = sorted
            totalsByHour[hour] = NutrientValues.sum(sorted.map(\.nutrients))
        }
        earliestHour = entriesByHour.keys.min()
    }

    func entries(at hour: Int) -> [JournalEntry] { entriesByHour[hour] ?? [] }
}

// MARK: - Timeline rows

/// Row background drawing the vertical line through the pills. `top`/`bottom` draw the upper /
/// lower half, so the line can start and end on a pill's center.
struct TodayTimelineLine: View {
    var top = true
    var bottom = true

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Rectangle().fill(top ? Theme.separatorStrong : Color.clear)
                Rectangle().fill(bottom ? Theme.separatorStrong : Color.clear)
            }
            .frame(width: 1)
            .padding(.trailing, TodayTimelineMetrics.lineCenterTrailing - 0.5)
        }
        .background(Theme.background)
        .accessibilityHidden(true)
    }
}

/// Hour slot: per-hour totals chips (when the hour has entries), round "+" and the hour pill.
struct TodayHourRow: View {
    let hour: Int
    let isNow: Bool
    let totals: NutrientValues?
    /// A food is being dragged over this slot.
    var isTarget = false
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let totals {
                TodayHourChips(totals: totals)
                    .layoutPriority(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                addButton
                TodayHourPill(hour: hour, isNow: isNow)
            }
        }
        .padding(.leading, TodayTimelineMetrics.leading)
        .padding(.trailing, TodayTimelineMetrics.pillTrailing)
        .frame(height: TodayTimelineMetrics.hourRowHeight)
        .background(isTarget ? Theme.calories.opacity(0.22) : .clear)
        .accessibilityElement(children: .contain)
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: TodayTimelineMetrics.addSize, height: TodayTimelineMetrics.addSize)
                .background(Circle().fill(Theme.raised2))
                .padding(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ajouter un aliment à \(TodayTimeFormat.hour(hour))")
    }
}

/// "07:00" capsule on the line; the current hour has a white dot (neutral fill, no outline).
struct TodayHourPill: View {
    let hour: Int
    let isNow: Bool

    var body: some View {
        HStack(spacing: 3) {
            if isNow {
                Circle()
                    .fill(Theme.textPrimary)
                    .frame(width: 5, height: 5)
            }
            Text(TodayTimeFormat.hour(hour))
                .font(Theme.font(14, .regular, relativeTo: .footnote))
                .monospacedDigit()
                .foregroundStyle(isNow ? Theme.textPrimary : Theme.textBody)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: TodayTimelineMetrics.pillWidth, height: TodayTimelineMetrics.pillHeight)
        .background(Capsule().fill(Theme.raised2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isNow ? "\(TodayTimeFormat.hour(hour)), heure actuelle" : TodayTimeFormat.hour(hour))
    }
}

/// Per-hour totals: flame + kcal, then G / P / L in small round badges.
struct TodayHourChips: View {
    let totals: NutrientValues

    var body: some View {
        HStack(spacing: 0) {
            chip(value: totals.calories) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
            }
            ForEach(Theme.macroOrder) { key in
                chip(value: totals.value(key)) {
                    Text(Theme.letter(for: key))
                        .font(Theme.font(12, .bold, relativeTo: .caption2))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func chip<Badge: View>(value: Double, @ViewBuilder badge: () -> Badge) -> some View {
        HStack(spacing: 7) {
            badge()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.raised2))
            Text(Formatters.number(value, maxFractionDigits: 0))
                .font(Theme.font(16, .regular, relativeTo: .callout))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .fixedSize()
        }
        .frame(minWidth: 66, alignment: .leading)
    }

    private var accessibilityText: String {
        let macros = Theme.macroOrder
            .map { "\($0.label) \(Formatters.number(totals.value($0), maxFractionDigits: 0)) g" }
            .joined(separator: ", ")
        return "\(Formatters.kcal(totals.calories)), \(macros)"
    }
}

/// Food card: icon tile, name, "kcal · G · P · L · quantity", round edit button (visual: the
/// whole card opens the edit sheet).
struct TodayEntryCard: View {
    /// Room kept at the trailing edge for `TodayEntryControls`, drawn over the card.
    static let controlsWidth: CGFloat = 92

    let entry: JournalEntry
    /// "Masquer les détails" (journal "Plus" sheet): name only.
    @AppStorage("today.hideFoodDetails") private var hideDetails = false

    var body: some View {
        let nutrients = entry.nutrients
        HStack(spacing: 11) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(Theme.font(16, .regular, relativeTo: .callout))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if !hideDetails {
                    detailText(nutrients)
                        .font(Theme.font(15, .regular, relativeTo: .subheadline))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, Self.controlsWidth)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: TodayTimelineMetrics.cardRadius, style: .continuous)
                .fill(Theme.raised)
        )
        .contentShape(RoundedRectangle(cornerRadius: TodayTimelineMetrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.name), \(entry.quantityDescription), \(Formatters.kcal(nutrients.calories))")
        .accessibilityHint("Modifier")
    }

    private var icon: some View {
        // openNutrition entries resolve their icon from the bundled database (ref = food id).
        FoodIconView(icon: nil,
                     foodId: entry.source == .openNutrition ? entry.ref.flatMap { Int64($0) } : nil,
                     size: TodayTimelineMetrics.cardIconSize,
                     name: entry.name,
                     overrideKey: "\(entry.source.rawValue):\(entry.ref ?? entry.name)") // == FoodItem.id
    }

    private func detailText(_ nutrients: NutrientValues) -> Text {
        // "263🔥  0G  53P  6L  •  174 g" (G / P / L order).
        let kcal = Text(Formatters.number(nutrients.calories, maxFractionDigits: 0))
            + Text(Image(systemName: "flame.fill")).font(.system(size: 11, weight: .semibold))
        let macros = Theme.macroOrder
            .map { "\(Formatters.number(nutrients.value($0), maxFractionDigits: 0))\(Theme.letter(for: $0))" }
            .joined(separator: "  ")
        return (kcal + Text("  " + macros)).foregroundStyle(Theme.textBody)
    }
}

/// Quantity (tap: keypad) and handle (drag: another hour) over a food card.
struct TodayEntryControls: View {
    let entry: JournalEntry
    let keypadID: String
    let onQuantity: () -> Void
    let onSlide: (Double) -> Void
    /// Calories left today, for the readout.
    let left: Double
    /// Finger position in global coordinates, then nil when released.
    let onDrag: (CGFloat?) -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        let isEditing = appState.keypad?.id == keypadID
        HStack(spacing: 0) {
            if entry.source != .quickAdd {
                Group {
                    Text("\(Formatters.number(entry.grams, maxFractionDigits: 0)) \(entry.isLiquid ? "ml" : "g")")
                        .font(Theme.font(14, .semibold, relativeTo: .subheadline))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isEditing ? Theme.onAccent : Theme.textPrimary)
                        .padding(.horizontal, 6)
                        .frame(height: 32)
                        .frame(minWidth: 46)
                        .background(isEditing ? Theme.accent : Theme.raised2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .slideQuantity(axis: .horizontal, food: entry.item, current: entry.grams, usual: entry.grams, magnets: [], left: left,
                               onTap: onQuantity, onCommit: onSlide, onHold: onQuantity)
                .accessibilityLabel("Changer la quantité de \(entry.name), \(Formatters.number(entry.grams, maxFractionDigits: 0)) grammes")
            }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 34)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { onDrag($0.location.y) }
                        .onEnded { _ in onDrag(nil) }
                )
                // The same action stays in the card's menu ("Changer l'heure").
                .accessibilityHidden(true)
        }
        .frame(maxWidth: TodayEntryCard.controlsWidth, alignment: .trailing)
    }
}

/// Food expected later today (or now), not eaten yet.
struct TodayGhost: Identifiable, Equatable {
    var item: FoodItem
    var grams: Double
    var quantities: [Double]
    var hour: Int
    var id: String { "\(hour)-\(item.id)" }

    static func make(from entries: [JournalEntry], now: Date) -> [TodayGhost] {
        make(from: entries.map(LoggedFood.init), now: now)
    }

    static func make(from history: [LoggedFood], now: Date) -> [TodayGhost] {
        let foods = FoodHistory(history)
        return EngineSuggestions.ghosts(foods.logs, now: now).compactMap { ghost in
            guard let item = foods.item(ghost.key), let grams = foods.quantities(ghost.key).first else { return nil }
            return TodayGhost(item: item, grams: grams, quantities: foods.quantities(ghost.key), hour: ghost.hour)
        }
    }
}

/// Dashed card of a suggestion: a tap confirms it.
struct TodayGhostCard: View {
    let ghost: TodayGhost

    var body: some View {
        HStack(spacing: 11) {
            FoodIconView(item: ghost.item, size: 32).opacity(0.55)
            Text(ghost.item.name)
                .font(Theme.font(15, .regular, relativeTo: .callout))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(Formatters.number(ghost.grams, maxFractionDigits: 0)) \(ghost.item.unitSymbol)")
                .font(Theme.font(14, .semibold, relativeTo: .subheadline))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .overlay {
            RoundedRectangle(cornerRadius: TodayTimelineMetrics.cardRadius, style: .continuous)
                .strokeBorder(Theme.textQuaternary, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        }
        .contentShape(Rectangle())
    }
}

/// Food being dragged by its handle, the finger and the hour under it. The timeline only follows the
/// hour, the label follows the finger.
@Observable
final class TodayDrag {
    private(set) var id: UUID?
    private(set) var y: CGFloat = 0
    private(set) var hour: Int?

    func move(_ id: UUID, y: CGFloat, hour: Int) {
        self.y = y
        if self.id != id { self.id = id }
        if self.hour != hour { self.hour = hour }
    }

    func end() {
        id = nil
        hour = nil
    }
}

/// Hour under the finger, just above it.
struct TodayDragLabel: View {
    let drag: TodayDrag

    var body: some View {
        if let hour = drag.hour {
            GeometryReader { geo in
                Text(TodayTimeFormat.hour(hour))
                    .font(Theme.font(18, .bold, relativeTo: .headline))
                    .monospacedDigit()
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Theme.accent, in: Capsule())
                    .position(x: geo.size.width / 2, y: drag.y - geo.frame(in: .global).minY - 44)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Where the hour slots on screen are, so a dragged card knows which one it is over.
final class TodayHourFrames {
    private var tops: [Int: CGFloat] = [:]

    func set(_ top: CGFloat?, for hour: Int) { tops[hour] = top }

    /// Last slot starting above `y`; the first one when the finger is higher.
    func hour(at y: CGFloat) -> Int? {
        let sorted = tops.sorted { $0.value < $1.value }
        return (sorted.last { $0.value <= y } ?? sorted.first)?.key
    }
}

/// Small row above the timeline revealing the night hours (00:00 to the first shown hour).
struct TodayEarlyHoursRow: View {
    let firstHour: Int
    let onShow: () -> Void

    var body: some View {
        Button(action: onShow) {
            HStack(spacing: 6) {
                Image(systemName: "moon")
                    .font(.system(size: 11, weight: .semibold))
                Text("Afficher \(TodayTimeFormat.hour(0)) – \(TodayTimeFormat.hour(max(firstHour - 1, 0)))")
                    .font(Theme.font(12, .medium, relativeTo: .caption))
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textTertiary)
            .padding(.leading, TodayTimelineMetrics.leading)
            .padding(.trailing, TodayTimelineMetrics.cardTrailing)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Below the timeline

/// Row linking to the day's micronutrients.
struct TodayNutrientsLinkLabel: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text("Nutriments du jour")
                .font(Theme.font(14, .medium, relativeTo: .subheadline))
                .foregroundStyle(Theme.textBody)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .themedCard(radius: TodayTimelineMetrics.cardRadius)
        .contentShape(Rectangle())
    }
}
