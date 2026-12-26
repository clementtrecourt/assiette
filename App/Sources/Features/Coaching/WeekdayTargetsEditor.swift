import SwiftUI

struct WeekdayTargetsEditor: View {
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weekdayCalorieTargets) private var overrides
    /// Only write fields the user touched; another weekday may have changed during editing.
    @State private var edits: [Int: String] = [:]
    @FocusState private var focusedDay: Int?

    private var valid: Bool {
        edits.values.allSatisfy { $0.isEmpty || Int($0).map(WeekdayCalorieTargets.allowedCalories.contains) == true }
    }

    private var next: (() -> Void)? {
        guard let focusedDay, focusedDay < 7 else { return nil }
        return { self.focusedDay = focusedDay + 1 }
    }

    var body: some View {
        let base = ProgramPreferences.current.weekCalories(average: profile.calorieTarget)
        NavigationStack {
            Form {
                Section {
                    ForEach(1...7, id: \.self) { day in
                        FieldRow(CoachingFormat.capitalized(CoachingFormat.weekdayName(CoachingFormat.mondayFirstWeekdays[day - 1])),
                                 unit: "kcal") {
                            TextField(CoachingFormat.kcalNumber(base[day - 1]), text: Binding(
                                get: { edits[day] ?? overrides.values[day].map(String.init) ?? "" },
                                set: { edits[day] = $0 }
                            ))
                            .keyboardType(.numberPad)
                            .focused($focusedDay, equals: day)
                        }
                    }
                } footer: {
                    FormFooter("Saisissez entre 800 et 10 000 kcal. Laissez un champ vide pour suivre le programme (valeur en gris). Un objectif saisi se répète chaque semaine, même après un bilan, sans modifier les autres jours.")
                }
                .formRow()
            }
            .appForm()
            .navigationTitle("Objectifs par jour")
            .toolbar {
                EditorToolbar(canSave: valid, onCancel: { dismiss() }, onSave: save)
                KeyboardToolbar(onNext: next) { focusedDay = nil }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                focusedDay = CoachingFormat.mondayIndex(of: .now) + 1
            }
        }
        .appSheet([.large], background: Theme.background)
    }

    private func save() {
        guard valid else { return }
        for (day, text) in edits {
            WeekdayCalorieTargets.set(Int(text), forISOWeekday: day)
        }
        dismiss()
    }
}
