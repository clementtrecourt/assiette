import SwiftUI
import UIKit

/// What the keypad still has to write. "150" would otherwise be saved as 1, 15, then 150, and every
/// screen worked out three times: the keys answer at once, the journal follows at the first pause.
@MainActor
enum KeypadWriter {
    static let pause = 0.25
    private static var waiting: (id: String, write: () -> Void)?
    private static var timer: Task<Void, Never>?

    static func write(_ id: String, _ write: @escaping () -> Void) {
        if waiting?.id != id { flush() }
        waiting = (id, write)
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(pause))
            if !Task.isCancelled { flush() }
        }
    }

    /// Before anything that ends the typing or reads what was typed.
    static func flush() {
        timer?.cancel()
        timer = nil
        guard let last = waiting else { return }
        waiting = nil
        last.write()
    }
}

/// A number being typed on the keypad docked at the bottom of a screen. What is typed applies through
/// `onChange` at the first pause: there is no validation step, only a way back.
struct KeypadSession {
    /// What is being edited ("weight", "food:…", "entry:…", "day:3"), for the screens to highlight.
    let id: String
    var digits = ""
    /// The user refused the zeros added to a short number.
    var isLiteral = false
    var maxDigits = 4
    var closeTitle = "OK"
    /// Line above the keys, from the digits and `isLiteral`.
    var label: (String, Bool) -> String = { _, _ in "" }
    /// Takes the place of that line when the number needs more room. The keypad covers half the
    /// page: what is typed shows here, never only in the page underneath.
    var panel: ((String) -> AnyView)?
    /// Title of the button that switches between the guessed and the literal number (nil = no guess).
    var alternative: (String, Bool) -> String? = { _, _ in nil }
    var onChange: (String, Bool) -> Void
    var onClose: () -> Void = {}
    /// The keypad goes away, by its own key or because something else takes its place.
    var onLeave: () -> Void = {}

    /// Session on a quantity in grams. `onGrams` gets nil when everything is erased.
    static func grams(id: String, name: String, unit: String, usual: Double, current: Double?,
                      onGrams: @escaping (Double?) -> Void) -> KeypadSession {
        let read = { (digits: String, literal: Bool) -> Double in
            literal ? Double(digits) ?? 0 : EngineTyping.grams(digits, usual: usual)
        }
        let text = { (value: Double) in "\(Formatters.number(value, maxFractionDigits: 0)) \(unit)" }
        return KeypadSession(
            id: id,
            label: { digits, literal in
                guard !digits.isEmpty else { return current.map { "\(name) : \(text($0))" } ?? "\(name) : quelle quantité ?" }
                return "\(name) : \(text(read(digits, literal)))"
            },
            alternative: { digits, literal in
                guard let typed = Double(digits), typed > 0, EngineTyping.grams(digits, usual: usual) != typed else { return nil }
                return literal ? "Remettre \(text(EngineTyping.grams(digits, usual: usual)))" : "Non, \(text(typed))"
            },
            onChange: { digits, literal in
                let value = read(digits, literal)
                onGrams(value > 0 ? value : nil)
            })
    }
}

/// Something done without confirmation, and how to take it back.
struct UndoNotice: Identifiable {
    let id = UUID()
    var text: String
    var action: () -> Void
}

/// "Riz cuit noté · 611 kcal   Annuler", above the search bar for a few seconds.
struct UndoStrip: View {
    @Binding var notice: UndoNotice?
    /// Longer for the robot, whose machine may need that long to find the button.
    private static let duration = DemoSupport.isThrowaway ? 60.0 : 8.0

    var body: some View {
        if let notice {
            HStack(spacing: 10) {
                Text(notice.text)
                    .font(Theme.font(14, .regular, relativeTo: .subheadline))
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Annuler") {
                    KeypadWriter.flush()
                    notice.action()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.quick) { self.notice = nil }
                }
                .font(Theme.font(14, .bold, relativeTo: .subheadline))
                .foregroundStyle(Theme.good)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 16)
            .background(Theme.hex(0x22302A))
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: notice.id) {
                try? await Task.sleep(for: .seconds(Self.duration))
                guard !Task.isCancelled else { return }
                withAnimation(.quick) { self.notice = nil }
            }
        }
    }
}

/// Numeric keypad docked at the bottom, ready at once (no system keyboard).
struct DockKeypad: View {
    @Binding var session: KeypadSession?
    private static let keyImpact = UIImpactFeedbackGenerator(style: .light)

    var body: some View {
        if let session {
            VStack(spacing: 6) {
                if let panel = session.panel { panel(session.digits) } else { line(session) }
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(1...3, id: \.self) { column in digit(row * 3 + column) }
                    }
                }
                HStack(spacing: 6) {
                    key(accessibility: session.closeTitle, isSide: true, action: close) {
                        Text(session.closeTitle).font(Theme.font(16, .medium, relativeTo: .body))
                    }
                    digit(0)
                    key(accessibility: "Effacer", isSide: true) {
                        var next = session
                        next.digits = String(next.digits.dropLast())
                        next.isLiteral = false
                        apply(next)
                    } label: {
                        Image(systemName: "delete.left.fill").font(.system(size: 18, weight: .semibold))
                    }
                }
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(8)
            .background(Theme.raised)
            .overlay(alignment: .top) { Rectangle().fill(Theme.separator).frame(height: Theme.hairline) }
            .transition(.move(edge: .bottom))
            // Closed from the page rather than by its own key.
            .onDisappear { KeypadWriter.flush() }
        }
    }

    private func line(_ session: KeypadSession) -> some View {
        HStack(spacing: 10) {
            Text(session.label(session.digits, session.isLiteral))
                .font(Theme.font(15, .medium, relativeTo: .body))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let title = session.alternative(session.digits, session.isLiteral) {
                Button(title) {
                    var next = session
                    next.isLiteral.toggle()
                    apply(next)
                }
                .font(Theme.font(14, .bold, relativeTo: .subheadline))
                .foregroundStyle(Theme.good)
                .buttonStyle(.plain)
            }
        }
        .frame(height: 30)
        .padding(.horizontal, 6)
    }

    private func digit(_ value: Int) -> some View {
        key(accessibility: String(value), isSide: false) { press(value) } label: {
            Text(String(value)).font(Theme.font(22, .regular, relativeTo: .title2))
        }
    }

    private func press(_ value: Int) {
        guard var next = session, next.digits.count < next.maxDigits else { return }
        next.digits += String(value)
        next.isLiteral = false
        apply(next)
    }

    private func apply(_ next: KeypadSession) {
        session = next
        KeypadWriter.write(next.id) { next.onChange(next.digits, next.isLiteral) }
    }

    private func close() {
        KeypadWriter.flush()
        let closing = session
        withAnimation(.quick) { session = nil }
        closing?.onClose()
        closing?.onLeave()
    }

    private func key<Label: View>(accessibility: String, isSide: Bool, action: @escaping () -> Void,
                                  @ViewBuilder label: () -> Label) -> some View {
        Button {
            Self.keyImpact.impactOccurred(intensity: 0.6)
            Self.keyImpact.prepare()
            action()
        } label: {
            label()
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(isSide ? AddEntryPanel.sideKey : AddEntryPanel.digitKey,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(DockKeyStyle())
        .accessibilityLabel(accessibility)
    }
}

private struct DockKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Bottom of the main tabs: undo strip, then the keypad while a number is typed, else the search bar.
struct AddDock: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        VStack(spacing: 0) {
            UndoStrip(notice: $appState.undo)
            if appState.keypad != nil {
                DockKeypad(session: $appState.keypad)
            } else {
                AddSearchBar()
            }
        }
    }
}
