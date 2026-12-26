import SwiftData
import SwiftUI
import UIKit

private enum RecipeEditorField: Hashable {
    case name, servings, servingLabel, cookedWeight
}

/// Create or edit a recipe (a `CustomFood` with ingredients). Own NavigationStack.
struct RecipeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.slideCover) private var slideCover

    private let recipe: CustomFood?
    private let onSaved: ((CustomFood) -> Void)?

    @State private var name: String
    @State private var servingsText: String
    @State private var servingLabel: String
    @State private var cookedWeightText: String
    @State private var ingredients: [RecipeIngredient]
    @State private var showPicker = false
    @State private var editingIngredient: RecipeIngredient?
    @State private var showDeleteConfirm = false
    @State private var showValidation = false
    @State private var addedTick = 0
    @FocusState private var focused: RecipeEditorField?

    init(recipe: CustomFood?, onSaved: ((CustomFood) -> Void)? = nil) {
        self.onSaved = onSaved
        self.recipe = recipe
        if let recipe {
            let items = recipe.ingredients
            let raw = items.reduce(0) { $0 + $1.grams }
            let total = recipe.totalGrams ?? raw
            var servings = 1.0
            if let serving = recipe.servingGrams, serving > 0, total > 0 {
                servings = max(1, (total / serving * 10).rounded() / 10)
            }
            _name = State(initialValue: recipe.name)
            _servingsText = State(initialValue: CustomFoodsNumber.text(servings, maxFractionDigits: 1))
            _servingLabel = State(initialValue: recipe.servingLabel ?? "1 portion")
            let cookedDiffers = recipe.totalGrams.map { abs($0 - raw) > 0.5 } ?? false
            _cookedWeightText = State(initialValue: cookedDiffers ? CustomFoodsNumber.text(total, maxFractionDigits: 0) : "")
            _ingredients = State(initialValue: items)
        } else {
            _name = State(initialValue: "")
            _servingsText = State(initialValue: "1")
            _servingLabel = State(initialValue: "1 portion")
            _cookedWeightText = State(initialValue: "")
            _ingredients = State(initialValue: [])
        }
    }

    // MARK: - Derived

    private var isEditing: Bool { recipe != nil }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var rawGrams: Double { ingredients.reduce(0) { $0 + $1.grams } }

    private var cookedWeight: Double? {
        guard let v = CustomFoodsNumber.parse(cookedWeightText), v > 0 else { return nil }
        return v
    }

    private var totalGrams: Double { cookedWeight ?? rawGrams }

    private var servings: Double {
        guard let v = CustomFoodsNumber.parse(servingsText), v > 0 else { return 1 }
        return v
    }

    private var totals: NutrientValues {
        NutrientValues.sum(ingredients.map { $0.per100.forGrams($0.grams) })
    }

    private var canSave: Bool { !trimmedName.isEmpty && !ingredients.isEmpty && totalGrams > 0 }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    infoSection
                    ingredientsSection
                    weightSection
                    if !ingredients.isEmpty { totalsSection }
                    if isEditing {
                        Section {
                            Button("Supprimer la recette", role: .destructive) { showDeleteConfirm = true }
                                .foregroundStyle(Theme.overTarget)
                        }
                    }
                }
                .formRow()
                Section { AttributionFooter() }
                    .listRowBackground(Color.clear)
            }
            .appForm()
            .navigationTitle(isEditing ? "Modifier la recette" : "Nouvelle recette")
            .toolbar { EditorToolbar(canSave: !(trimmedName.isEmpty && ingredients.isEmpty), onCancel: { dismiss() }, onSave: save) }
            .keyboardBar { focused = nil }
            .task {
                // Keyboard first: a new recipe starts with its name.
                guard !isEditing, name.isEmpty else { return }
                await SlideCoverMotion.untilSettled(slideCover)
                await openKeyboard { focused = .name } isUp: { focused != nil }
            }
            .slideCover(isPresented: $showPicker) {
                RecipeIngredientPicker(excludedID: recipe?.id) { ingredient in
                    withAnimation { ingredients.append(ingredient) }
                    addedTick += 1
                }
            }
            .sheet(item: $editingIngredient) { ingredient in
                NavigationStack {
                    RecipeIngredientAmountView(
                        name: ingredient.name,
                        per100: ingredient.per100,
                        servingGrams: nil,
                        servingLabel: nil,
                        unitSymbol: "g",
                        initialGrams: ingredient.grams,
                        confirmTitle: "Enregistrer",
                        showsCancel: true
                    ) { grams in
                        if let index = ingredients.firstIndex(where: { $0.id == ingredient.id }) {
                            ingredients[index].grams = grams
                        }
                        editingIngredient = nil
                    }
                }
                .appSheet([.large], background: Theme.background)
            }
            .sensoryFeedback(.success, trigger: addedTick)
            .confirmationDialog("Supprimer cette recette ?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { deleteRecipe() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Les entrées déjà enregistrées dans le journal sont conservées.")
            }
        }
    }

    // MARK: - Sections

    private var infoSection: some View {
        Section {
            TextField("Nom de la recette (obligatoire)", text: $name)
                .focused($focused, equals: .name)
                .textInputAutocapitalization(.sentences)
            HStack(spacing: 12) {
                FieldRow("Portions") {
                    TextField("1", text: $servingsText)
                        .focused($focused, equals: .servings)
                        .keyboardType(.decimalPad)
                }
                Stepper("Nombre de portions", onIncrement: {
                    servingsText = CustomFoodsNumber.text((servings + 1).rounded(.down), maxFractionDigits: 1)
                }, onDecrement: {
                    let next = max(1, (servings - 1).rounded(.up))
                    servingsText = CustomFoodsNumber.text(next, maxFractionDigits: 1)
                })
                .labelsHidden()
            }
            TextField("Libellé d'une portion (ex. 1 part, 1 bol)", text: $servingLabel)
                .focused($focused, equals: .servingLabel)
        } header: {
            FormHeader("Recette")
        } footer: {
            if showValidation && trimmedName.isEmpty {
                FormFooter("Le nom est obligatoire.", color: Theme.overTarget)
            }
        }
    }

    private var ingredientsSection: some View {
        Section {
            if ingredients.isEmpty {
                Text("Ajoutez les ingrédients et leur quantité crue.")
                    .foregroundStyle(Theme.textTertiary)
            } else {
                ForEach(ingredients) { ingredient in
                    Button {
                        editingIngredient = ingredient
                    } label: {
                        RecipeIngredientRow(ingredient: ingredient)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    withAnimation { ingredients.remove(atOffsets: offsets) }
                }
                .onMove { source, destination in
                    ingredients.move(fromOffsets: source, toOffset: destination)
                }
            }
            Button {
                focused = nil
                showPicker = true
            } label: {
                Label("Ajouter un ingrédient", systemImage: "plus")
                    .font(Theme.font(16, .medium, relativeTo: .body))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } header: {
            FormHeader(
                "Ingrédients",
                trailing: ingredients.isEmpty ? nil : "\(Formatters.number(rawGrams, maxFractionDigits: 0)) g"
            )
        } footer: {
            if showValidation && ingredients.isEmpty {
                FormFooter("Ajoutez au moins un ingrédient.", color: Theme.overTarget)
            } else if !ingredients.isEmpty {
                FormFooter("Touchez un ingrédient pour modifier sa quantité, balayez pour le supprimer.")
            }
        }
    }

    private var weightSection: some View {
        Section {
            FieldRow("Poids total cuit", unit: "g") {
                TextField(Formatters.number(rawGrams, maxFractionDigits: 0), text: $cookedWeightText)
                    .focused($focused, equals: .cookedWeight)
                    .keyboardType(.decimalPad)
            }
            if cookedWeight != nil {
                Button("Utiliser la somme des ingrédients") {
                    cookedWeightText = ""
                }
            }
        } header: {
            FormHeader("Cuisson")
        } footer: {
            FormFooter("Facultatif. La cuisson fait varier le poids (évaporation, absorption d'eau) : pesez le plat fini pour des valeurs pour 100 g exactes. Par défaut : somme des ingrédients.")
        }
    }

    private var totalsSection: some View {
        let sum = totals
        let total = totalGrams
        let perServingGrams = total / servings
        return Section {
            summaryBlock(
                "Par portion · \(CustomFoodsText.nilIfBlank(servingLabel) ?? "1 portion") (\(Formatters.number(perServingGrams, maxFractionDigits: 0)) g)",
                values: sum.scaled(by: 1 / servings)
            )
            if total > 0 {
                summaryBlock("Pour 100 g", values: sum.scaled(by: 100 / total))
            }
            InfoRow(label: "Recette entière", value: "\(Formatters.kcal(sum.calories)) · \(CoachingFormat.grams(total))")
        } header: {
            FormHeader("Valeurs nutritionnelles")
        }
    }

    private func summaryBlock(_ title: String, values: NutrientValues) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.callout)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            CustomFoodsMacroSummary(values: values)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Actions

    private func save() {
        guard canSave else {
            showValidation = true
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        let total = totalGrams
        let per100 = totals.scaled(by: 100 / total)
        let target: CustomFood
        if let recipe {
            target = recipe
            target.name = trimmedName
            target.per100 = per100
        } else {
            target = CustomFood(name: trimmedName, per100: per100)
            modelContext.insert(target)
        }
        target.ingredients = ingredients
        target.totalGrams = total
        target.servingGrams = total / servings
        target.servingLabel = CustomFoodsText.nilIfBlank(servingLabel) ?? "1 portion"
        target.isLiquid = false
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onSaved?(target)
        dismiss()
    }

    private func deleteRecipe() {
        guard let recipe else { return }
        modelContext.delete(recipe)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        dismiss()
    }
}

// MARK: - Ingredient row

private struct RecipeIngredientRow: View {
    let ingredient: RecipeIngredient

    var body: some View {
        FoodRowView(item: FoodItem(source: .custom, ref: nil, name: ingredient.name, per100: ingredient.per100),
                    grams: ingredient.grams)
    }
}

// MARK: - Ingredient picker (self-contained search sheet)

private struct RecipeIngredientPicker: View {
    let excludedID: UUID?
    let onAdd: (RecipeIngredient) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomFood.createdAt, order: .reverse) private var customFoods: [CustomFood]

    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var isSearching = false
    @State private var selected: FoodItem?
    @FocusState private var isSearchFocused: Bool
    @Environment(\.slideCover) private var slideCover

    init(excludedID: UUID?, onAdd: @escaping (RecipeIngredient) -> Void) {
        self.excludedID = excludedID
        self.onAdd = onAdd
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matchingCustom: [FoodItem] {
        let q = trimmedQuery
        let available = customFoods.filter { $0.id != excludedID }
        let filtered = q.isEmpty ? available : available.filter { CustomFoodsText.matches(q, name: $0.name, brand: $0.brand) }
        return filtered.prefix(q.isEmpty ? 30 : 10).map(\.item)
    }

    var body: some View {
        NavigationStack {
            List {
                let custom = matchingCustom
                Group {
                    if !custom.isEmpty {
                        Section {
                            ForEach(custom) { resultButton($0) }
                        } header: {
                            FormHeader("Mes aliments et recettes")
                        }
                    }
                    if !trimmedQuery.isEmpty {
                        if !FoodDatabase.shared.isAvailable {
                            Section {
                                Label(FoodDatabase.shared.openError ?? "Base d'aliments indisponible.", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } else if !results.isEmpty {
                            Section {
                                ForEach(results) { resultButton($0) }
                            } header: {
                                FormHeader("Résultats", trailing: "\(results.count)")
                            }
                        }
                    }
                }
                .formRow()

                Group {
                    if !trimmedQuery.isEmpty, results.isEmpty, custom.isEmpty, !isSearching {
                        ThemedUnavailableView.search(text: trimmedQuery)
                    } else if trimmedQuery.isEmpty, custom.isEmpty {
                        ThemedUnavailableView(title: "Rechercher un ingrédient", systemImage: "magnifyingglass",
                                              description: "Tapez le nom d'un aliment, par exemple « riz basmati » ou « poulet ».")
                    }
                    AttributionFooter()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .appForm()
            .searchHeader("Aliment, plat, marque…", text: $query, isFocused: $isSearchFocused)
            .navigationTitle("Ajouter un ingrédient")
            .toolbar { EditorToolbar(cancelTitle: "Fermer", onCancel: { dismiss() }) }
            .task {
                await SlideCoverMotion.untilSettled(slideCover)
                await openKeyboard { isSearchFocused = true } isUp: { isSearchFocused }
            }
            .task(id: trimmedQuery) {
                await runSearch(trimmedQuery)
            }
            .navigationDestination(item: $selected) { item in
                RecipeIngredientAmountView(
                    name: item.name,
                    per100: item.per100,
                    servingGrams: item.servingGrams,
                    servingLabel: item.servingLabel,
                    unitSymbol: item.unitSymbol,
                    initialGrams: item.servingGrams ?? 100,
                    confirmTitle: "Ajouter",
                    showsCancel: false
                ) { grams in
                    onAdd(RecipeIngredient(name: ingredientName(item), grams: grams, per100: item.per100))
                    dismiss()
                }
            }
        }
    }

    private func resultButton(_ item: FoodItem) -> some View {
        Button {
            selected = item
        } label: {
            FoodRowView(item: item, grams: 100)
                .equatable()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ingredientName(_ item: FoodItem) -> String {
        if let brand = item.brand, !brand.isEmpty, !item.name.localizedCaseInsensitiveContains(brand) {
            return "\(item.name) (\(brand))"
        }
        return item.name
    }

    private func runSearch(_ text: String) async {
        guard !text.isEmpty, FoodDatabase.shared.isAvailable else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        // Debounce: a newer query cancels this task.
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !Task.isCancelled else { return }
        let foods = await FoodDatabase.shared.searchAsync(text, limit: 40)
        guard !Task.isCancelled else { return }
        results = foods.map(\.item)
        isSearching = false
    }
}

// MARK: - Amount entry

private struct RecipeAmountChip: Hashable, Identifiable {
    let label: String
    let grams: Double
    var id: String { "\(label)|\(grams)" }
}

private struct RecipeIngredientAmountView: View {
    let name: String
    let per100: NutrientValues
    let servingGrams: Double?
    let servingLabel: String?
    let unitSymbol: String
    let confirmTitle: String
    let showsCancel: Bool
    let onConfirm: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var gramsText: String
    @FocusState private var fieldFocused: Bool

    init(name: String, per100: NutrientValues, servingGrams: Double?, servingLabel: String?,
         unitSymbol: String, initialGrams: Double, confirmTitle: String, showsCancel: Bool,
         onConfirm: @escaping (Double) -> Void) {
        self.name = name
        self.per100 = per100
        self.servingGrams = servingGrams
        self.servingLabel = servingLabel
        self.unitSymbol = unitSymbol
        self.confirmTitle = confirmTitle
        self.showsCancel = showsCancel
        self.onConfirm = onConfirm
        _gramsText = State(initialValue: CustomFoodsNumber.text(initialGrams, maxFractionDigits: 1))
    }

    private var grams: Double? {
        guard let v = CustomFoodsNumber.parse(gramsText), v > 0 else { return nil }
        return v
    }

    private var chips: [RecipeAmountChip] {
        var out: [RecipeAmountChip] = []
        if let servingGrams, servingGrams > 0 {
            let label = servingLabel ?? "1 portion"
            out.append(RecipeAmountChip(label: label, grams: servingGrams))
        }
        for g in [50.0, 100, 150, 200, 250] {
            if let servingGrams, abs(servingGrams - g) < 0.001 { continue }
            out.append(RecipeAmountChip(label: "\(Formatters.number(g, maxFractionDigits: 0)) \(unitSymbol)", grams: g))
        }
        return out
    }

    var body: some View {
        Form {
            Group {
                Section {
                    FieldRow("Quantité", unit: unitSymbol) {
                        TextField("100", text: $gramsText)
                            .focused($fieldFocused)
                            .keyboardType(.decimalPad)
                    }
                    chipsRow
                } header: {
                    FormHeader(name)
                } footer: {
                    FormFooter("Quantité crue, telle qu'utilisée dans la recette.")
                }

                Section {
                    CustomFoodsMacroSummary(values: per100.forGrams(grams ?? 0))
                        .padding(.vertical, 6)
                }
            }
            .formRow()
        }
        .appForm()
        .navigationTitle("Quantité")
        .toolbar {
            EditorToolbar(saveTitle: confirmTitle, canSave: grams != nil, onCancel: showsCancel ? { dismiss() } : nil, onSave: confirm)
        }
        .task { await openKeyboard { fieldFocused = true } isUp: { fieldFocused } }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chips) { chip in
                    Chip(title: chip.label, isSelected: isSelected(chip)) {
                        gramsText = CustomFoodsNumber.text(chip.grams, maxFractionDigits: 1)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func isSelected(_ chip: RecipeAmountChip) -> Bool {
        guard let grams else { return false }
        return abs(grams - chip.grams) < 0.05
    }

    private func confirm() {
        guard let grams else { return }
        onConfirm(grams)
    }
}
