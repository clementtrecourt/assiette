import SwiftData
import SwiftUI

/// Base calorie and G / P / L targets (before weekday distribution or overrides).
/// The calorie field has the keyboard on appear; macros follow the calories until one is edited.
struct CoachingTargetsEditor: View {
    enum Field: Hashable { case calories, carbs, protein, fat }

    let profile: UserProfile

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var caloriesText: String
    @State private var carbsText: String
    @State private var proteinText: String
    @State private var fatText: String
    @State private var autoSplit = true
    @FocusState private var focus: Field?

    init(profile: UserProfile) {
        self.profile = profile
        _caloriesText = State(initialValue: CoachingFormat.fieldText(profile.calorieTarget, digits: 0))
        _carbsText = State(initialValue: CoachingFormat.fieldText(profile.carbsTarget, digits: 0))
        _proteinText = State(initialValue: CoachingFormat.fieldText(profile.proteinTarget, digits: 0))
        _fatText = State(initialValue: CoachingFormat.fieldText(profile.fatTarget, digits: 0))
    }

    private var calories: Double? { CoachingFormat.parse(caloriesText) }
    private var isValid: Bool { (calories ?? 0) >= 500 }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        FieldRow("Calories", unit: "kcal", dot: Theme.calories) {
                            TextField("0", text: $caloriesText).focused($focus, equals: .calories)
                        }
                    } footer: {
                        FormFooter("Objectif de base : \(Formatters.kcal(profile.calorieTarget)), avant la répartition par jour.")
                    }

                    Section {
                        ForEach(Theme.macroOrder, id: \.self) { key in
                            FieldRow(key.label, unit: "g", dot: Theme.color(for: key)) {
                                TextField("0", text: text(for: key)).focused($focus, equals: field(for: key))
                            }
                        }
                        if !autoSplit {
                            Button {
                                autoSplit = true
                                resplit()
                            } label: {
                                Label("Répartir automatiquement", systemImage: "arrow.counterclockwise")
                            }
                        }
                    } header: {
                        FormHeader("Macros")
                    } footer: {
                        FormFooter(footer)
                    }
                }
                .formRow()
            }
            .keyboardType(.decimalPad)
            .appForm()
            .navigationTitle("Objectifs de base")
            .toolbar { EditorToolbar(canSave: isValid, onCancel: { dismiss() }, onSave: save) }
            .keyboardBar(onNext: next, doneTitle: "Enregistrer", onDone: save)
            .onChange(of: caloriesText) {
                if autoSplit { resplit() }
            }
            .onChange(of: carbsText) { stopAutoSplit(.carbs) }
            .onChange(of: proteinText) { stopAutoSplit(.protein) }
            .onChange(of: fatText) { stopAutoSplit(.fat) }
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                await openKeyboard { focus = .calories } isUp: { focus != nil }
            }
        }
        .appSheet([.large], background: Theme.background)
    }

    /// Next field of the number pad (nil on the last one).
    private var next: (() -> Void)? {
        let order: [Field] = [.calories, .carbs, .protein, .fat]
        guard let focus, let index = order.firstIndex(of: focus), index + 1 < order.count else { return nil }
        return { self.focus = order[index + 1] }
    }

    private func field(for key: NutrientKey) -> Field {
        switch key {
        case .carbohydrates: .carbs
        case .protein: .protein
        default: .fat
        }
    }

    private func text(for key: NutrientKey) -> Binding<String> {
        switch key {
        case .carbohydrates: $carbsText
        case .protein: $proteinText
        default: $fatText
        }
    }

    private var footer: String {
        let macroKcal = (CoachingFormat.parse(carbsText) ?? 0) * 4 + (CoachingFormat.parse(proteinText) ?? 0) * 4
            + (CoachingFormat.parse(fatText) ?? 0) * 9
        var text = autoSplit
            ? "Les macros suivent les calories (protéines selon votre poids, lipides 25 %)."
            : "Macros saisies à la main."
        if let calories, abs(macroKcal - calories) > 50 {
            text += " Elles totalisent \(Formatters.kcal(macroKcal))."
        }
        if !profile.manualTargets {
            text += " Le prochain bilan recalculera le programme."
        }
        return text
    }

    /// A macro typed by the user (focused field) stops the automatic split.
    private func stopAutoSplit(_ field: Field) {
        if focus == field { autoSplit = false }
    }

    private func resplit() {
        guard let calories else { return }
        let proposal = CoachingService.proposal(calories: calories, weightKg: profile.weightKg, goal: profile.goal)
        carbsText = CoachingFormat.fieldText(proposal.carbs, digits: 0)
        proteinText = CoachingFormat.fieldText(proposal.protein, digits: 0)
        fatText = CoachingFormat.fieldText(proposal.fat, digits: 0)
    }

    private func save() {
        guard let calories, isValid else { return }
        let proposal = CoachingProposal(
            calories: calories.rounded(),
            carbs: (CoachingFormat.parse(carbsText) ?? profile.carbsTarget).rounded(),
            protein: (CoachingFormat.parse(proteinText) ?? profile.proteinTarget).rounded(),
            fat: (CoachingFormat.parse(fatText) ?? profile.fatTarget).rounded())
        let snapshot = CoachingService.snapshot(profile: profile, context: modelContext)
        CoachingService.apply(proposal, snapshot: snapshot, profile: profile, context: modelContext, kind: "program")
        dismiss()
    }
}
