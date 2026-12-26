import SwiftUI
import UIKit

struct SlideReadout: Equatable {
    var name: String
    var quantity: String
    var kcal: Double
    var left: Double
}

/// The number being set by a slide, at the top of the screen where the finger does not hide it.
struct SlideReadoutView: View {
    let readout: SlideReadout?

    var body: some View {
        if let readout {
            VStack(spacing: 0) {
                Text(readout.name).font(Theme.font(15, .medium, relativeTo: .subheadline)).lineLimit(1)
                Text(readout.quantity)
                    .font(Theme.font(46, .bold, relativeTo: .largeTitle))
                    .tracking(-1)
                    .contentTransition(.numericText())
                Text("\(Formatters.kcal(readout.kcal)) · \(readout.left >= 0 ? "restera" : "dépasse de") \(Formatters.number(abs(readout.left), maxFractionDigits: 0))")
                    .font(Theme.font(14, .regular, relativeTo: .subheadline))
            }
            .monospacedDigit()
            .foregroundStyle(Theme.onAccent)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

extension View {
    /// Tap, or press then slide to choose a quantity. A finger that moves before the press is
    /// recognised still scrolls the page.
    func slideQuantity(axis: Axis, food: FoodItem, current: Double?, usual: Double, magnets: [Double], left: Double,
                       onTap: @escaping () -> Void, onCommit: @escaping (Double) -> Void, onHold: (() -> Void)?) -> some View {
        modifier(SlideQuantityModifier(axis: axis, food: food, current: current, usual: usual, magnets: magnets, left: left,
                                       onTap: onTap, onCommit: onCommit, onHold: onHold))
    }
}

private struct SlideQuantityModifier: ViewModifier {
    let axis: Axis
    let food: FoodItem
    let current: Double?
    let usual: Double
    let magnets: [Double]
    let left: Double
    let onTap: () -> Void
    let onCommit: (Double) -> Void
    let onHold: (() -> Void)?

    @Environment(AppState.self) private var appState
    @State private var isPressed = false

    private static let pressImpact = UIImpactFeedbackGenerator(style: .light)
    private static let selectionFeedback = UISelectionFeedbackGenerator()

    private func grams(_ move: CGSize) -> Double {
        // Up and right mean more.
        let along = axis == .vertical ? -move.height : move.width
        // On a horizontal slide the finger drifts up and down: no fine tuning there.
        let across = axis == .vertical ? move.width : 0
        return EngineTyping.slide(from: current ?? usual, usual: usual, along: along, across: across, magnets: magnets)
    }

    private func show(_ grams: Double) {
        let kcal = food.per100.calories * grams / 100
        let next = SlideReadout(name: food.name,
                                quantity: "\(Formatters.number(grams, maxFractionDigits: 0)) \(food.unitSymbol)", kcal: kcal,
                                left: left + food.per100.calories * (current ?? 0) / 100 - kcal)
        guard next != appState.sliding else { return }
        if appState.sliding != nil {
            Self.selectionFeedback.selectionChanged()
            Self.selectionFeedback.prepare()
        }
        appState.sliding = next
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed ? 1.05 : 1)
            .animation(.quick, value: isPressed)
            .overlay {
                SlideTouch(onTap: onTap,
                           onBegan: {
                               isPressed = true
                               Self.pressImpact.impactOccurred()
                               Self.selectionFeedback.prepare()
                               show(current ?? usual)
                           },
                           onMoved: { show(grams($0)) },
                           onEnded: { move, wasHeld in
                               isPressed = false
                               appState.sliding = nil
                               guard let move else { return }
                               let value = grams(move)
                               if value != (current ?? usual) {
                                   onCommit(value)
                               } else if hypot(move.width, move.height) < 6 {
                                   if wasHeld, let onHold { onHold() } else { onTap() }
                               }
                           })
                .accessibilityHidden(true)
            }
            .onDisappear { if isPressed { appState.sliding = nil } }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap() }
            .accessibilityAdjustableAction { direction in
                let step = EngineTyping.slideStep(usual: usual)
                onCommit(max(step, (current ?? usual) + (direction == .increment ? step : -step)))
            }
    }
}

/// UIKit recognisers rather than SwiftUI gestures: inside a scroll view or a list, a press that
/// becomes a slide must win over scrolling, and scrolling must win over everything else.
private struct SlideTouch: UIViewRepresentable {
    var onTap: () -> Void
    var onBegan: () -> Void
    var onMoved: (CGSize) -> Void
    /// Translation (nil when interrupted), and whether the finger stayed down for long.
    var onEnded: (CGSize?, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressed))
        press.minimumPressDuration = 0.18
        press.allowableMovement = 8
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject {
        private static let holdDuration: TimeInterval = 0.6

        var parent: SlideTouch
        private var start = CGPoint.zero
        private var began = Date.distantPast

        init(_ parent: SlideTouch) { self.parent = parent }

        @objc func tapped() { parent.onTap() }

        @objc func pressed(_ recognizer: UILongPressGestureRecognizer) {
            // In the window: the view itself is scaled while pressed.
            let point = recognizer.location(in: nil)
            let move = CGSize(width: point.x - start.x, height: point.y - start.y)
            switch recognizer.state {
            case .began:
                start = point
                began = .now
                parent.onBegan()
            case .changed: parent.onMoved(move)
            case .ended: parent.onEnded(move, Date.now.timeIntervalSince(began) >= Self.holdDuration)
            case .cancelled, .failed: parent.onEnded(nil, false)
            default: break
            }
        }
    }
}
