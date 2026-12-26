import SwiftUI
import UIKit

// The app's one set of building blocks. A screen picks from here; it does not draw its own button,
// section title, form row or chip (DESIGN.md, "Building blocks").

// MARK: - Buttons

/// The only filled buttons: white, grey, or grey with red text. `large` is the pinned button of a
/// full page, `regular` the one inside a card or a panel.
struct AppButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    enum Size { case large, regular }

    var kind: Kind = .primary
    var size: Size = .regular
    var fillsWidth = true
    @Environment(\.isEnabled) private var isEnabled

    private var foreground: Color {
        guard isEnabled else { return Theme.textTertiary }
        switch kind {
        case .primary: return Theme.onAccent
        case .secondary: return Theme.textPrimary
        case .destructive: return Theme.overTarget
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
        configuration.label
            .font(Theme.font(size == .large ? 18 : 16, .medium, relativeTo: .body))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: size == .large ? 56 : 48)
            .background(isEnabled && kind == .primary ? Theme.accent : Theme.raised2, in: shape)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}

/// White button pinned at the bottom of a page, above the keyboard.
struct PinnedButton: View {
    let title: String
    var isEnabled = true
    var background: Color = Theme.background
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(AppButtonStyle(size: .large))
            .disabled(!isEnabled)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(background.ignoresSafeArea(edges: .bottom))
    }
}

/// Round grey button of a page header (close, options…).
struct RoundIcon: View {
    let systemName: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(Theme.textPrimary)
            .frame(width: size, height: size)
            .background(Theme.raised2, in: Circle())
            .contentShape(Circle())
    }
}

struct CloseButton: View {
    var size: CGFloat = 40
    let action: () -> Void

    var body: some View {
        Button(action: action) { RoundIcon(systemName: "xmark", size: size) }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer")
    }
}

// MARK: - Titles

/// Section title, the same on every page: 20 pt semibold, with an optional trailing value.
struct SectionTitle: View {
    let title: String
    var trailing: String?

    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(Theme.font(20, .semibold, relativeTo: .title3))
                .tracking(-0.3)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(Theme.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .textCase(nil)
    }
}

/// `SectionTitle` as a list section header, lined up with the edge of the card below.
struct FormHeader: View {
    let title: String
    var trailing: String?

    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        SectionTitle(title, trailing: trailing)
            .listRowInsets(EdgeInsets(top: 14, leading: 0, bottom: 12, trailing: 0))
    }
}

/// Explanation under a list section.
struct FormFooter: View {
    let text: String
    var color: Color

    init(_ text: String, color: Color = Theme.textTertiary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(Theme.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 0, trailing: 2))
    }
}

// MARK: - Rows

/// "● Label ........ value unit" with an editable value. Tapping anywhere types in the field.
struct FieldRow<Field: View>: View {
    private let title: String
    private let unit: String?
    private let unitWidth: CGFloat?
    private let dot: Color?
    private let field: Field
    @FocusState private var isFocused: Bool

    init(_ title: String, unit: String? = nil, unitWidth: CGFloat? = nil, dot: Color? = nil,
         @ViewBuilder field: () -> Field) {
        self.title = title
        self.unit = unit
        self.unitWidth = unitWidth
        self.dot = dot
        self.field = field()
    }

    var body: some View {
        HStack(spacing: 6) {
            RowLabel(title, dot: dot)
            Spacer(minLength: 8)
            field
                .multilineTextAlignment(.trailing)
                .font(Theme.font(16, .medium, relativeTo: .body))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 60, maxWidth: 130)
                .focused($isFocused)
                .accessibilityLabel(title)
            if let unit {
                Text(unit)
                    .font(Theme.callout)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: unitWidth, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}

/// "● Label ........ value", read only.
struct InfoRow: View {
    let label: String
    let value: String
    var color: Color = Theme.textPrimary
    var dot: Color?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            RowLabel(label, dot: dot, color: dot == nil ? Theme.textSecondary : Theme.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.font(16, .medium, relativeTo: .body))
                .foregroundStyle(color)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

private struct RowLabel: View {
    let title: String
    let dot: Color?
    let color: Color

    init(_ title: String, dot: Color?, color: Color = Theme.textPrimary) {
        self.title = title
        self.dot = dot
        self.color = color
    }

    var body: some View {
        HStack(spacing: 10) {
            if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
            Text(title)
                .font(Theme.row)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// Row of a bottom panel: icon, title, optional detail on the right.
struct PanelRow: View {
    let title: String
    let systemImage: String
    var color: Color = Theme.textPrimary
    var detail: String?

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 30)
            Text(title)
                .font(Theme.row)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(Theme.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .contentShape(Rectangle())
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.separatorStrong)
            .frame(height: Theme.hairline)
            .padding(.leading, 64)
    }
}

// MARK: - Choices

/// Selectable capsule: white when selected, grey otherwise.
struct Chip: View {
    let title: String
    var systemImage: String?
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(Theme.font(14, .medium, relativeTo: .subheadline))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Theme.onAccent : Theme.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(isSelected ? Theme.accent : Theme.raised2, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Every switch of the app is green when on.
struct AppToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Theme.good)
            .sensoryFeedback(.selection, trigger: configuration.isOn)
    }
}

/// Capsule search field of the pages that filter a list.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 12) {
            Image("Glyph-loupe")
                .resizable().frame(width: 18, height: 18)
                .foregroundStyle(Theme.textPrimary)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(Theme.textTertiary))
                .font(Theme.row)
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .frame(maxHeight: .infinity)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 44)
        .background(Theme.searchField, in: Capsule())
    }
}

// MARK: - Pages

extension View {
    /// Settings and editor pages: grouped raised cards on the page background, 16 pt margins.
    func appForm() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(18)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 52)
            .scrollDismissesKeyboard(.interactively)
            .themedBackground()
            .font(Theme.row)
            .foregroundStyle(Theme.textPrimary)
            .tint(Theme.textPrimary)
            .toggleStyle(AppToggleStyle())
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Search field pinned under the navigation bar.
    func searchHeader(_ prompt: String, text: Binding<String>, isFocused: FocusState<Bool>.Binding) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            SearchField(prompt: prompt, text: text)
                .focused(isFocused)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(Theme.raised)
        }
    }

    /// Row of an `appForm`.
    func formRow() -> some View {
        listRowBackground(Theme.raised)
            .listRowSeparatorTint(Theme.raised2)
    }

    /// Bottom sheet: grabber, rounded top. Lists of actions are raised, editors keep the page color.
    func appSheet(_ detents: Set<PresentationDetent>, background: Color = Theme.raised) -> some View {
        presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationBackground(background)
            .presentationCornerRadius(22)
    }
}

/// Navigation bar of an editor: leave on the left, save on the right.
struct EditorToolbar: ToolbarContent {
    var cancelTitle = "Annuler"
    var saveTitle = "Enregistrer"
    var canSave = true
    var onCancel: (() -> Void)?
    var onSave: (() -> Void)?

    var body: some ToolbarContent {
        if let onCancel {
            ToolbarItem(placement: .cancellationAction) {
                Button(cancelTitle, action: onCancel)
                    .font(Theme.row)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        if let onSave {
            ToolbarItem(placement: .confirmationAction) {
                Button(saveTitle, action: onSave)
                    .font(Theme.font(16, .medium, relativeTo: .body))
                    .foregroundStyle(canSave ? Theme.textPrimary : Theme.textQuaternary)
                    .disabled(!canSave)
            }
        }
    }
}

/// Bar above a number pad, which has no return key: next field when there is one, then done.
/// Drawn by the page: a toolbar item placed on the keyboard does not show up in a sheet.
private struct KeyboardBar: ViewModifier {
    let onNext: (() -> Void)?
    let doneTitle: String
    let onDone: () -> Void
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isShown {
                    HStack(spacing: 24) {
                        Spacer()
                        if let onNext {
                            Button("Suivant", action: onNext).foregroundStyle(Theme.textSecondary)
                        }
                        Button(doneTitle, action: onDone).foregroundStyle(Theme.textPrimary)
                    }
                    .font(Theme.font(16, .medium, relativeTo: .body))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .frame(height: 46)
                    .background(Theme.raised)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isShown = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isShown = false }
    }
}

extension View {
    func keyboardBar(onNext: (() -> Void)? = nil, doneTitle: String = "OK", onDone: @escaping () -> Void) -> some View {
        modifier(KeyboardBar(onNext: onNext, doneTitle: doneTitle, onDone: onDone))
    }
}

/// The keyboard that comes up by itself. iOS drops the request, without a word, when the field is
/// not ready to take it (a page still settling on a busy phone): asks again until it is taken.
@MainActor
func openKeyboard(_ request: () -> Void, isUp: () -> Bool) async {
    for _ in 0..<8 {
        if isUp() || Task.isCancelled { return }
        request()
        try? await Task.sleep(for: .milliseconds(250))
    }
}

// MARK: - Keypad

/// Listens to the docked keypad apart from the page, which must not be worked out again at each digit.
private struct KeypadListener: ViewModifier {
    let action: (String?) -> Void
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content.onChange(of: appState.keypad?.id) { _, id in action(id) }
    }
}

extension View {
    /// Runs when the keypad opens for something (its id) or closes (nil).
    func onKeypadChange(_ action: @escaping (String?) -> Void) -> some View { modifier(KeypadListener(action: action)) }
}
