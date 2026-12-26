import SwiftUI

/// Calorie hero: "Mangé" | ring with the remaining (or eaten) kcal | "Objectif".
struct DashboardHero: View {
    let consumed: Double
    let target: Double
    /// Part of `target` that comes from the week's balance.
    var carry = 0.0
    let showRemaining: Bool
    /// Estimate of a special day. The user chose not to count it: nothing is left nor exceeded.
    var estimate: Double?
    /// Opening animation: the ring fills when this turns true (see `DashboardCalorieRing`).
    var revealed = true

    private var isOver: Bool { estimate == nil && target > 0 && consumed > target }
    private var excess: Double { max(consumed - target, 0) }
    private var remaining: Double { max(target - consumed, 0) }

    /// Ring fill: remaining share in "Restant" mode, eaten share in "Mangé" mode, full when over.
    private var progress: Double {
        guard target > 0, estimate == nil else { return 0 }
        if isOver { return 1 }
        return showRemaining ? remaining / target : consumed / target
    }

    var body: some View {
        // Reference: the three captions (Mangé / Restant / Objectif) sit on one line, so the
        // sides are 8.5 pt lower than the ring's centre.
        HStack(alignment: .center, spacing: 4) {
            leadingSide
                .frame(maxWidth: .infinity)
                .offset(y: 8.5)
            DashboardCalorieRing(progress: progress, isOver: isOver, revealed: revealed) {
                center
            }
            DashboardHeroSide(caption: "Objectif", value: target, color: Theme.textPrimary)
                // Under the caption, out of the layout: the ring row keeps its reference position.
                .overlay(alignment: .bottom) {
                    if CarryLabel.isShown(carry) {
                        CarryLabel(target: target, carry: carry, size: 13).fixedSize().offset(y: 21)
                    }
                }
                .frame(maxWidth: .infinity)
                .offset(y: 8.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var leadingSide: some View {
        if estimate != nil {
            DashboardHeroSide(caption: "Noté", value: consumed, color: Theme.textPrimary)
        } else if showRemaining {
            DashboardHeroSide(caption: "Mangé", value: consumed, color: Theme.textPrimary)
        } else if isOver {
            DashboardHeroSide(caption: "En trop", value: excess, color: Theme.overTarget)
        } else {
            DashboardHeroSide(caption: "Restant", value: remaining, color: Theme.textPrimary)
        }
    }

    private var center: some View {
        let caption: String
        let value: Double
        let color: Color
        if let estimate {
            caption = "kcal estimées"
            value = estimate
            color = Theme.textPrimary
        } else if showRemaining {
            caption = isOver ? "En trop" : "Restant"
            value = isOver ? excess : remaining
            color = isOver ? Theme.overTarget : Theme.textPrimary
        } else {
            caption = "Mangé"
            value = consumed
            color = isOver ? Theme.overTarget : Theme.textPrimary
        }
        // MF (aligned pair): 26 pt digits whose centre is 5.5 pt above the ring's, caption cap
        // ~11 pt under them.
        return VStack(spacing: -4) {
            Text(Formatters.number(value, maxFractionDigits: 0))
                .font(Theme.font(36, .bold, relativeTo: .largeTitle))
                .tracking(-1)
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(caption)
                .font(Theme.font(16, .regular, relativeTo: .callout))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(width: 128)
        .offset(y: 2.5)
    }

    private var accessibilityText: String {
        if let estimate { return "Journée spéciale, environ \(Formatters.kcal(estimate)), \(Formatters.kcal(consumed)) notées" }
        let eaten = "Mangé \(Formatters.kcal(consumed))"
        let goal = "objectif \(Formatters.kcal(target))"
            + (CarryLabel.isShown(carry) ? ", dont \(CoachingFormat.signed(carry)) de report" : "")
        let rest = isOver ? "\(Formatters.kcal(excess)) en trop" : "\(Formatters.kcal(remaining)) restantes"
        return "\(eaten), \(goal), \(rest)"
    }
}

/// Tiny uppercase caption ("RESTANT", "MANGÉ", "OBJECTIF").
struct DashboardCapsLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(Theme.font(10, .bold, relativeTo: .caption2))
            .tracking(0.9)
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
    }
}

private struct DashboardHeroSide: View {
    let caption: String
    let value: Double
    let color: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(Formatters.number(value, maxFractionDigits: 0))
                .font(Theme.font(22, .bold, relativeTo: .title3))
                .tracking(-0.3)
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(Theme.font(16, .regular, relativeTo: .callout))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

// MARK: - Ring

/// The foreground and track use the same 270-degree arc, open at the bottom.
struct DashboardCalorieRing<Center: View>: View {
    let progress: Double
    let isOver: Bool
    /// Opening animation (reference recording): the arc grows from its right end with a
    /// critically damped spring (ω ≈ 4 rad/s: 6 % at 0.1 s, 59 % at 0.5 s, 99 % at 1.2 s).
    var revealed = true
    @ViewBuilder let center: () -> Center

    var body: some View {
        let fraction = revealed ? CGFloat(min(max(progress, 0), 1)) : 0
        let stroke = StrokeStyle(lineWidth: 5, lineCap: .round)
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Theme.track, style: stroke)
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0.75 * (1 - fraction), to: 0.75)
                .stroke(isOver ? Theme.overTarget : Theme.calories, style: stroke)
                .rotationEffect(.degrees(135))
                .opacity(fraction > 0 ? 1 : 0)
            center()
        }
        // MF: 175 pt outer arc (170 pt circle + 5 pt stroke); the 184 pt frame keeps the layout.
        .padding(7)
        .frame(width: 184, height: 184)
        .animation(.spring(response: 1.55, dampingFraction: 1), value: revealed)
    }
}

// MARK: - Macro bars

/// G / P / L columns: colored dot + label, 5 pt bar, "80 / 156 g" (or remaining grams).
struct DashboardMacroBars: View {
    let totals: NutrientValues
    let targets: DashboardTargets
    let showRemaining: Bool

    var body: some View {
        // Reference: 92 pt bars, 37 pt apart.
        HStack(alignment: .top, spacing: 36) {
            ForEach(Theme.macroOrder, id: \.self) { key in
                column(key)
            }
        }
    }

    private func column(_ key: NutrientKey) -> some View {
        let eaten = totals.value(key)
        let target = targets.value(for: key)
        let isOver = target > 0 && eaten > target
        let color = Theme.color(for: key)
        let fraction: Double
        if isOver {
            fraction = 1
        } else if target > 0 {
            fraction = showRemaining ? (target - eaten) / target : eaten / target
        } else {
            fraction = 0
        }
        let main: Text
        if isOver {
            let shown = showRemaining
                ? "+" + Formatters.number(eaten - target, maxFractionDigits: 0)
                : Formatters.number(eaten, maxFractionDigits: 0)
            main = Text(shown).foregroundColor(Theme.overTarget)
        } else {
            let shown = showRemaining ? target - eaten : eaten
            main = Text(Formatters.number(shown, maxFractionDigits: 0)).foregroundColor(Theme.textPrimary)
        }
        let rest = Text(" / \(Formatters.number(target, maxFractionDigits: 0))g").foregroundColor(Theme.textPrimary)
        let status = isOver
            ? "\(Formatters.number(eaten - target, maxFractionDigits: 0)) g en trop"
            : (showRemaining ? "\(Formatters.number(target - eaten, maxFractionDigits: 0)) g restants"
                             : "\(Formatters.number(eaten, maxFractionDigits: 0)) g mangés")

        // Reference: label → bar 14 pt, bar → values 14 pt (centres).
        return VStack(spacing: 1) {
            // MF: 14 pt labels and values.
            Text(key.label)
                .font(Theme.font(14, .regular, relativeTo: .subheadline))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            DashboardBar(fraction: fraction, color: isOver ? Theme.overTarget : color,
                         fromTrailing: showRemaining)
            (main + rest)
                .font(Theme.font(14, .regular, relativeTo: .subheadline))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(key.label) : \(status), objectif \(Formatters.number(target, maxFractionDigits: 0)) g")
    }
}

// MARK: - Mode picker

/// "Mangé / Restant" segmented control (selected = white fill, near-black text).
struct DashboardModePicker: View {
    @Binding var showRemaining: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment("Mangé", selected: !showRemaining) { showRemaining = false }
            segment("Restant", selected: showRemaining) { showRemaining = true }
        }
        // Selected capsule nearly fills the 40 pt track (reference: 1 pt inset).
        .padding(1)
        .background(Theme.raised2, in: Capsule())
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.quick) { action() }
        } label: {
            // Reference: 40 pt tall, ~97 pt segments, 15 pt regular text (white when idle).
            Text(title)
                .font(Theme.font(15, .regular, relativeTo: .subheadline))
                .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
                .frame(width: 100, height: 38)
                .background(
                    Capsule()
                        .fill(selected ? Theme.accent : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
