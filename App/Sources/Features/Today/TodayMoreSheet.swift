import SwiftUI

/// Action picked in the journal's "Plus" sheet, run by the journal once the sheet has closed.
enum TodayMoreAction: Equatable {
    case nutrients
    /// Stop counting this day, or count it again.
    case special
    /// Copy the previous day (nil = whole day) into this day.
    case copy(Meal?)
    /// Save the day (nil) or one meal as a recipe.
    case recipe(Meal?)
    case clear
}

/// Journal "⋮" sheet, as on the reference: list of day actions then two display toggles
/// (hide food details, hide empty hours).
struct TodayMoreSheet: View {
    let isToday: Bool
    let hasEntries: Bool
    let isSpecial: Bool
    /// Meals logged this day (recipe options).
    let meals: [Meal]
    let onAction: (TodayMoreAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("today.headerShowsConsumed") private var showsConsumed = false
    @AppStorage("today.hideFoodDetails") private var hideFoodDetails = false
    @AppStorage("today.hideEmptyHours") private var hideEmptyHours = false
    @AppStorage("today.hideSuggestions") private var hideSuggestions = false

    var body: some View {
        VStack(spacing: 0) {
            InsightSheetHeader(title: "Plus") { dismiss() }
            row(isSpecial ? "Compter à nouveau ce jour" : "Journée spéciale, je ne compte pas",
                icon: isSpecial ? "arrow.uturn.backward" : "party.popper.fill") { onAction(.special) }
            PanelDivider()
            row("Nutriments du jour", icon: "doc.text.fill") { onAction(.nutrients) }
            PanelDivider()
            Menu {
                Button("Toute la journée") { onAction(.copy(nil)) }
                ForEach(Meal.allCases) { meal in
                    Button(meal.label) { onAction(.copy(meal)) }
                }
            } label: {
                PanelRow(title: isToday ? "Copier depuis hier" : "Copier depuis la veille", systemImage: "doc.on.doc.fill")
            }
            PanelDivider()
            Menu {
                if meals.count > 1 {
                    Button("Toute la journée") { onAction(.recipe(nil)) }
                }
                ForEach(meals) { meal in
                    Button(meal.label) { onAction(.recipe(meal)) }
                }
            } label: {
                PanelRow(title: "Enregistrer comme recette", systemImage: "book.fill")
            }
            .disabled(!hasEntries)
            .opacity(hasEntries ? 1 : 0.4)
            PanelDivider()
            row("Vider la journée", icon: "trash.fill") { onAction(.clear) }
                .disabled(!hasEntries)
                .opacity(hasEntries ? 1 : 0.4)
            PanelDivider()
            toggleRow("Afficher le mangé, pas le restant", icon: "fork.knife", isOn: $showsConsumed)
            PanelDivider()
            toggleRow("Masquer les détails", icon: "chevron.up.circle.fill", isOn: $hideFoodDetails)
            PanelDivider()
            toggleRow("Masquer les heures vides", icon: "hourglass", isOn: $hideEmptyHours)
            PanelDivider()
            toggleRow("Masquer les suggestions", icon: "wand.and.stars", isOn: $hideSuggestions)
            Spacer(minLength: 0)
        }
        .tint(Theme.textPrimary)
        .toggleStyle(AppToggleStyle())
        .appSheet([.height(590)])
    }

    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PanelRow(title: title, systemImage: icon)
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 30)
            Toggle(title, isOn: isOn.animation(.quick))
                .font(Theme.row)
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }
}
