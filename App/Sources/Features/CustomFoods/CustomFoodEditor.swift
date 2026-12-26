import SwiftData
import SwiftUI
import UIKit

/// Whether the typed nutrition values are per 100 g/ml or per serving.
private enum CustomFoodBasis: String, CaseIterable, Identifiable {
    case per100, perServing
    var id: String { rawValue }
}

private enum CustomFoodField: Hashable {
    case name, brand, barcode, servingLabel, servingGrams, salt
    case nutrient(NutrientKey)
}

/// Create or edit a user food. Sheet content with its own NavigationStack.
struct CustomFoodEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.slideCover) private var slideCover

    private let food: CustomFood?
    private let onSaved: ((CustomFood) -> Void)?
    /// Values not editable here (e.g. vitamins from Open Food Facts) are preserved.
    private let baseValues: NutrientValues

    @State private var name: String
    @State private var brand: String
    @State private var barcode: String
    @State private var isLiquid: Bool
    @State private var servingLabel: String
    @State private var servingGramsText: String
    @State private var basis: CustomFoodBasis = .per100
    @State private var texts: [NutrientKey: String]
    @State private var saltText: String
    @State private var showExtras: Bool
    @State private var showDeleteConfirm = false
    @State private var showValidation = false
    @FocusState private var focused: CustomFoodField?

    private static let mainKeys: [NutrientKey] = [.calories] + Theme.macroOrder
    private static let extraKeys: [NutrientKey] = [
        .dietaryFiber, .totalSugars, .addedSugars, .saturatedFats, .monounsaturatedFats,
        .polyunsaturatedFats, .transFats, .cholesterol, .potassium, .calcium, .iron,
        .vitaminC, .caffeine, .alcohol,
    ]

    init(food: CustomFood?, prefill: FoodItem? = nil, barcode: String? = nil, onSaved: ((CustomFood) -> Void)? = nil) {
        self.onSaved = onSaved
        self.food = food
        let values: NutrientValues
        if let food {
            values = food.per100
            _name = State(initialValue: food.name)
            _brand = State(initialValue: food.brand ?? "")
            _barcode = State(initialValue: barcode ?? food.ean ?? "")
            _isLiquid = State(initialValue: food.isLiquid)
            _servingLabel = State(initialValue: food.servingLabel ?? "")
            _servingGramsText = State(initialValue: food.servingGrams.map { CustomFoodsNumber.text($0, maxFractionDigits: 1) } ?? "")
        } else if let prefill {
            values = prefill.per100
            _name = State(initialValue: prefill.name)
            _brand = State(initialValue: prefill.brand ?? "")
            _barcode = State(initialValue: barcode ?? prefill.ean ?? "")
            _isLiquid = State(initialValue: prefill.isLiquid)
            _servingLabel = State(initialValue: prefill.servingLabel ?? "")
            _servingGramsText = State(initialValue: prefill.servingGrams.map { CustomFoodsNumber.text($0, maxFractionDigits: 1) } ?? "")
        } else {
            values = NutrientValues()
            _name = State(initialValue: "")
            _brand = State(initialValue: "")
            _barcode = State(initialValue: barcode ?? "")
            _isLiquid = State(initialValue: false)
            _servingLabel = State(initialValue: "")
            _servingGramsText = State(initialValue: "")
        }
        self.baseValues = values

        var initialTexts: [NutrientKey: String] = [:]
        for key in CustomFoodEditor.mainKeys + CustomFoodEditor.extraKeys {
            if let v = values[key] {
                initialTexts[key] = CustomFoodsNumber.text(v, maxFractionDigits: 2)
            }
        }
        _texts = State(initialValue: initialTexts)
        // Sodium (mg) → salt (g): salt = sodium × 2.5 / 1000.
        _saltText = State(initialValue: values[.sodium].map { CustomFoodsNumber.text($0 / 400, maxFractionDigits: 2) } ?? "")
        let hasExtras = CustomFoodEditor.extraKeys.contains { values[$0] != nil } || values[.sodium] != nil
        _showExtras = State(initialValue: hasExtras)
    }

    // MARK: - Derived

    private var isEditing: Bool { food != nil }
    private var unit: String { isLiquid ? "ml" : "g" }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var servingGrams: Double? {
        guard let v = CustomFoodsNumber.parse(servingGramsText), v > 0 else { return nil }
        return v
    }

    private var caloriesValue: Double? { CustomFoodsNumber.parse(texts[.calories] ?? "") }

    private var basisNeedsServing: Bool { basis == .perServing && servingGrams == nil }

    private var canSave: Bool {
        !trimmedName.isEmpty && caloriesValue != nil && !basisNeedsServing
    }

    /// Per 100 g/ml values built from the form.
    private var computedPer100: NutrientValues {
        var values = baseValues
        let factor: Double
        if basis == .perServing, let servingGrams {
            factor = 100 / servingGrams
        } else {
            factor = 1
        }
        for key in CustomFoodEditor.mainKeys + CustomFoodEditor.extraKeys {
            if let v = CustomFoodsNumber.parse(texts[key] ?? ""), v >= 0 {
                values[key] = v * factor
            } else {
                values[key] = nil
            }
        }
        if let salt = CustomFoodsNumber.parse(saltText), salt >= 0 {
            values[.sodium] = salt * 400 * factor
        } else {
            values[.sodium] = nil
        }
        return values
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    identitySection
                    nutritionSection
                    servingSection
                    extrasSection
                    previewSection
                    if isEditing {
                        Section {
                            Button("Supprimer l'aliment", role: .destructive) { showDeleteConfirm = true }
                                .foregroundStyle(Theme.overTarget)
                        }
                    }
                }
                .formRow()
            }
            .appForm()
            .navigationTitle(isEditing ? "Modifier l'aliment" : "Nouvel aliment")
            .toolbar { EditorToolbar(canSave: !trimmedName.isEmpty, onCancel: { dismiss() }, onSave: save) }
            .keyboardBar(onNext: next) { focused = nil }
            .task {
                // Keyboard first: a new food starts with its name.
                guard !isEditing, name.isEmpty else { return }
                await SlideCoverMotion.untilSettled(slideCover)
                await openKeyboard { focused = .name } isUp: { focused != nil }
            }
            .onChange(of: basis) { oldValue, newValue in
                convertTexts(from: oldValue, to: newValue)
            }
            .confirmationDialog("Supprimer cet aliment ?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { deleteFood() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Les entrées déjà enregistrées dans le journal sont conservées.")
            }
        }
    }

    // MARK: - Sections

    /// Field after the focused one, in reading order: a number pad has no return key.
    private var next: (() -> Void)? {
        let order: [CustomFoodField] = [.name, .brand, .barcode] + Self.mainKeys.map(CustomFoodField.nutrient)
            + [.servingLabel, .servingGrams] + (showExtras ? Self.extraKeys.map(CustomFoodField.nutrient) + [.salt] : [])
        guard let focused, let index = order.firstIndex(of: focused), index + 1 < order.count else { return nil }
        return { self.focused = order[index + 1] }
    }

    private var identitySection: some View {
        Section {
            TextField("Nom (obligatoire)", text: $name)
                .focused($focused, equals: .name)
                .textInputAutocapitalization(.sentences)
                .submitLabel(.next)
                .onSubmit { focused = .brand }
            TextField("Marque (facultatif)", text: $brand)
                .focused($focused, equals: .brand)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { focused = .nutrient(.calories) }
            TextField("Code-barres (facultatif)", text: $barcode)
                .focused($focused, equals: .barcode)
                .keyboardType(.numberPad)
                .monospacedDigit()
            Toggle("Liquide (valeurs en ml)", isOn: $isLiquid)
        } header: {
            FormHeader("Aliment")
        } footer: {
            if showValidation && trimmedName.isEmpty {
                FormFooter("Le nom est obligatoire.", color: Theme.overTarget)
            }
        }
    }

    private var servingSection: some View {
        Section {
            TextField("Libellé (ex. 1 pot, 1 tranche)", text: $servingLabel)
                .focused($focused, equals: .servingLabel)
                .submitLabel(.next)
                .onSubmit { focused = .servingGrams }
            FieldRow("Quantité", unit: unit, unitWidth: 34) {
                TextField("—", text: $servingGramsText)
                    .focused($focused, equals: .servingGrams)
                    .keyboardType(.decimalPad)
            }
        } header: {
            FormHeader("Portion")
        } footer: {
            FormFooter("Facultatif. Permet d'ajouter l'aliment au journal en nombre de portions.")
        }
    }

    private var nutritionSection: some View {
        Section {
            ToolSegments(options: [(CustomFoodBasis.per100, "Pour 100 \(unit)"), (.perServing, "Par portion")], selection: $basis)
                .listRowSeparator(.hidden)
            ForEach(Self.mainKeys, id: \.self) { key in
                nutrientRow(key, color: Theme.color(for: key))
            }
        } header: {
            FormHeader("Valeurs nutritionnelles")
        } footer: {
            if basisNeedsServing {
                FormFooter("Indiquez la quantité d'une portion pour saisir les valeurs par portion.", color: Theme.overTarget)
            } else if showValidation && caloriesValue == nil {
                FormFooter("Les calories sont obligatoires.", color: Theme.overTarget)
            } else if basis == .perServing, let servingGrams {
                FormFooter("Valeurs pour une portion de \(Formatters.number(servingGrams)) \(unit), converties automatiquement pour 100 \(unit).")
            } else {
                FormFooter("Calories obligatoires. Laissez vide une valeur inconnue.")
            }
        }
    }

    private var extrasSection: some View {
        Section {
            DisclosureGroup("Plus de nutriments", isExpanded: $showExtras) {
                ForEach(Self.extraKeys, id: \.self) { key in
                    nutrientRow(key, color: key == .dietaryFiber ? Theme.fiber : Theme.textQuaternary)
                }
                FieldRow("Sel", unit: "g", unitWidth: 34, dot: Theme.textQuaternary) {
                    TextField("—", text: $saltText)
                        .focused($focused, equals: .salt)
                        .keyboardType(.decimalPad)
                }
            }
            .tint(Theme.textTertiary)
        } footer: {
            if showExtras {
                FormFooter("Le sel est converti en sodium (1 g de sel = 400 mg de sodium).")
            }
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        if caloriesValue != nil, !basisNeedsServing {
            let per100 = computedPer100
            Section {
                summaryBlock("Pour 100 \(unit)", values: per100)
                if let servingGrams {
                    summaryBlock(servingTitle(servingGrams), values: per100.forGrams(servingGrams))
                }
                if let warning = energyWarning(per100) {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.fat)
                }
            } header: {
                FormHeader("Aperçu")
            }
        }
    }

    // MARK: - Rows

    private func summaryBlock(_ title: String, values: NutrientValues) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.callout)
                .foregroundStyle(Theme.textSecondary)
            CustomFoodsMacroSummary(values: values)
        }
        .padding(.vertical, 6)
    }

    private func nutrientRow(_ key: NutrientKey, color: Color) -> some View {
        FieldRow(key.label, unit: key.unit, unitWidth: 34, dot: color) {
            TextField("—", text: textBinding(for: key))
                .focused($focused, equals: .nutrient(key))
                .keyboardType(.decimalPad)
        }
    }

    private func textBinding(for key: NutrientKey) -> Binding<String> {
        Binding(
            get: { texts[key] ?? "" },
            set: { texts[key] = $0 }
        )
    }

    private func servingTitle(_ grams: Double) -> String {
        let label = CustomFoodsText.nilIfBlank(servingLabel) ?? "1 portion"
        return "\(label) (\(Formatters.number(grams)) \(unit))"
    }

    /// Flags obviously inconsistent labels: energy from macros far from the typed kcal.
    private func energyWarning(_ values: NutrientValues) -> String? {
        guard values[.protein] != nil, values[.carbohydrates] != nil, values[.totalFat] != nil else { return nil }
        let fromMacros = values.protein * 4 + values.carbs * 4 + values.fat * 9 + values.value(.alcohol) * 7
        let kcal = values.calories
        guard max(kcal, fromMacros) > 40 else { return nil }
        if abs(kcal - fromMacros) / max(kcal, fromMacros) > 0.25 {
            return "Les macronutriments correspondent à environ \(Formatters.kcal(fromMacros)) pour 100 \(unit). Vérifiez les valeurs."
        }
        if values.protein + values.carbs + values.fat > 101 {
            return "La somme des macronutriments dépasse 100 \(unit)."
        }
        return nil
    }

    // MARK: - Actions

    /// Keeps the meaning of already typed values when switching between per 100 and per serving.
    private func convertTexts(from old: CustomFoodBasis, to new: CustomFoodBasis) {
        guard old != new, let servingGrams else { return }
        let factor = new == .perServing ? servingGrams / 100 : 100 / servingGrams
        for (key, text) in texts {
            if let v = CustomFoodsNumber.parse(text) {
                texts[key] = CustomFoodsNumber.text(v * factor, maxFractionDigits: 2)
            }
        }
        if let salt = CustomFoodsNumber.parse(saltText) {
            saltText = CustomFoodsNumber.text(salt * factor, maxFractionDigits: 2)
        }
    }

    private func save() {
        guard canSave else {
            showValidation = true
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        let values = computedPer100
        let target: CustomFood
        if let food {
            target = food
            target.name = trimmedName
            target.brand = CustomFoodsText.nilIfBlank(brand)
            target.per100 = values
        } else {
            target = CustomFood(name: trimmedName, brand: CustomFoodsText.nilIfBlank(brand), per100: values)
            modelContext.insert(target)
        }
        let digits = barcode.filter(\.isNumber)
        target.ean = digits.isEmpty ? nil : digits
        target.isLiquid = isLiquid
        target.servingGrams = servingGrams
        target.servingLabel = servingGrams == nil ? nil : (CustomFoodsText.nilIfBlank(servingLabel) ?? "1 portion")
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onSaved?(target)
        dismiss()
    }

    private func deleteFood() {
        guard let food else { return }
        modelContext.delete(food)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        dismiss()
    }
}
