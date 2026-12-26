import SwiftData
import SwiftUI

private enum CustomFoodsSegment: String, CaseIterable, Identifiable {
    case foods, recipes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .foods: "Aliments"
        case .recipes: "Recettes"
        }
    }
}

private enum CustomFoodsSheet: Identifiable {
    case newFood
    case newRecipe
    case edit(CustomFood)
    case log(FoodItem)

    var id: String {
        switch self {
        case .newFood: "new-food"
        case .newRecipe: "new-recipe"
        case .edit(let food): "edit-\(food.id.uuidString)"
        case .log(let item): "log-\(item.id)"
        }
    }
}

/// "Mes aliments & recettes": user-created foods and recipes. Pushed view (no NavigationStack).
/// When `pickContext` is non-nil, tapping an item logs it (AddEntrySheet) and a pencil edits it.
struct CustomFoodsListView: View {
    let pickContext: LogContext?
    /// Called after the log sheet closed following a successful log (picking mode).
    let onLogged: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomFood.createdAt, order: .reverse) private var allFoods: [CustomFood]

    @State private var segment: CustomFoodsSegment = .foods
    @State private var didChooseSegment = false
    @State private var undo: UndoNotice?
    /// Foods logged with "+" since the page opened (food id → entry).
    @State private var logged: [UUID: UUID] = [:]
    @State private var searchText = ""
    @State private var sheet: CustomFoodsSheet?
    @State private var loggedTick = 0
    @State private var deleteTick = 0
    @State private var didLog = false
    /// Cached filtered rows so scrolling and unrelated state changes skip re-sorting and folding.
    @State private var displayedFoods: [CustomFood] = []

    init(pickContext: LogContext?, onLogged: (() -> Void)? = nil) {
        self.pickContext = pickContext
        self.onLogged = onLogged
    }

    private var isPicking: Bool { pickContext != nil }

    private var filterKey: CustomFoodsFilterKey {
        CustomFoodsFilterKey(
            segment: segment,
            query: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            count: allFoods.count,
            firstID: allFoods.first?.id,
            firstName: allFoods.first?.name
        )
    }

    private func refreshDisplayedFoods() {
        let inSegment = allFoods
            .filter { segment == .recipes ? $0.isRecipe : !$0.isRecipe }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        displayedFoods = query.isEmpty
            ? inSegment
            : inSegment.filter { CustomFoodsText.matches(query, name: $0.name, brand: $0.brand) }
    }

    var body: some View {
        let foods = displayedFoods
        List {
            if foods.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(foods) { food in
                        row(for: food)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    delete(food)
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                contextMenu(for: food)
                            }
                    }
                } footer: {
                    if let pickContext {
                        FormFooter("Touchez un élément pour l'ajouter à « \(pickContext.meal.label) ». Appui long pour le modifier.")
                    }
                }
                .formRow()
            }
        }
        .appForm()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 12) {
                SearchField(prompt: segment == .recipes ? "Rechercher une recette" : "Rechercher un aliment", text: $searchText)
                ToolSegments(options: CustomFoodsSegment.allCases.map { ($0, $0.label) }, selection: $segment)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(Theme.raised)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { UndoStrip(notice: $undo) }
        .navigationTitle("Aliments et recettes")
        .onAppear {
            // Opened from the "Recettes" tab: show them first, when there are any.
            if !didChooseSegment {
                didChooseSegment = true
                if isPicking, allFoods.contains(where: \.isRecipe) { segment = .recipes }
            }
            refreshDisplayedFoods()
        }
        .onChange(of: filterKey) { _, _ in refreshDisplayedFoods() }
        .animation(.default, value: segment)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        sheet = .newFood
                    } label: {
                        Label("Nouvel aliment", systemImage: "carrot")
                    }
                    Button {
                        sheet = .newRecipe
                    } label: {
                        Label("Nouvelle recette", systemImage: "frying.pan")
                    }
                } label: {
                    Label("Ajouter", systemImage: "plus")
                }
            }
        }
        .slideCover(item: $sheet, onDismiss: {
            refreshDisplayedFoods()
            if didLog {
                didLog = false
                onLogged?()
            }
        }) { item in
            sheetContent(item)
        }
        .sensoryFeedback(.success, trigger: loggedTick)
        .sensoryFeedback(.impact(weight: .medium), trigger: deleteTick)
    }

    // MARK: - Rows

    /// The row every food list uses, for one serving when known. While picking, "+" logs it at once,
    /// as in the search.
    private func row(for food: CustomFood) -> some View {
        let item = food.item
        return HStack(spacing: 0) {
            Button {
                sheet = isPicking ? .log(item) : .edit(food)
            } label: {
                FoodRowView(item: item, grams: isPicking ? QuickLog.usualGrams(of: item) : nil)
                    .equatable()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            if isPicking {
                Button { toggle(food) } label: { SearchCheckCircle(isOn: logged[food.id] != nil) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(logged[food.id] == nil ? "Noter \(food.name)" : "Retirer \(food.name)")
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in FoodRowView.textLeading }
    }

    private func toggle(_ food: CustomFood) {
        let id = food.id, context = modelContext
        if let entry = logged[id] {
            QuickLog.delete([entry], in: context)
            logged[id] = nil
            undo = nil
            return
        }
        let item = food.item, grams = QuickLog.usualGrams(of: item)
        let entry = QuickLog.add(item, grams: grams, at: pickContext ?? .now, in: context)
        logged[id] = entry
        withAnimation(.quick) {
            undo = UndoNotice(text: QuickLog.summary(item, grams: grams)) {
                QuickLog.delete([entry], in: context)
                logged[id] = nil
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for food: CustomFood) -> some View {
        if isPicking {
            Button {
                sheet = .log(food.item)
            } label: {
                Label("Ajouter au journal", systemImage: "plus.circle")
            }
        }
        Button {
            sheet = .edit(food)
        } label: {
            Label("Modifier", systemImage: "pencil")
        }
        Button {
            duplicate(food)
        } label: {
            Label("Dupliquer", systemImage: "plus.square.on.square")
        }
        Divider()
        Button(role: .destructive) {
            delete(food)
        } label: {
            Label("Supprimer", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            ThemedUnavailableView.search(text: query)
        } else if segment == .recipes {
            ContentUnavailableView {
                emptyTitle("Aucune recette", systemImage: "frying.pan")
            } description: {
                emptyDescription("Composez vos plats à partir d'ingrédients pour les ajouter en une fois au journal.")
            } actions: {
                Button("Nouvelle recette") { sheet = .newRecipe }
                    .buttonStyle(AppButtonStyle(fillsWidth: false))
            }
        } else {
            ContentUnavailableView {
                emptyTitle("Aucun aliment", systemImage: "carrot")
            } description: {
                emptyDescription("Créez vos propres aliments à partir de leur étiquette nutritionnelle.")
            } actions: {
                Button("Nouvel aliment") { sheet = .newFood }
                    .buttonStyle(AppButtonStyle(fillsWidth: false))
            }
        }
    }

    private func emptyTitle(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title)
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func emptyDescription(_ text: String) -> some View {
        Text(text)
            .font(Theme.callout)
            .foregroundStyle(Theme.textSecondary)
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetContent(_ item: CustomFoodsSheet) -> some View {
        switch item {
        case .newFood:
            CustomFoodEditor(food: nil)
        case .newRecipe:
            RecipeEditor(recipe: nil)
        case .edit(let food):
            if food.isRecipe {
                RecipeEditor(recipe: food)
            } else {
                CustomFoodEditor(food: food)
            }
        case .log(let foodItem):
            AddEntrySheet(item: foodItem, context: pickContext ?? LogContext.now, onLogged: {
                loggedTick += 1
                didLog = true
            })
        }
    }

    // MARK: - Actions

    private func delete(_ food: CustomFood) {
        let copy = food.copy(), context = modelContext
        withAnimation {
            context.delete(food)
            try? context.save()
            undo = UndoNotice(text: "Supprimé : \(copy.name)") {
                context.insert(copy)
                try? context.save()
            }
        }
        deleteTick += 1
    }

    private func duplicate(_ food: CustomFood) {
        let copy = food.copy()
        copy.id = UUID()
        copy.createdAt = .now
        copy.name = "\(food.name) (copie)"
        copy.ean = nil
        withAnimation {
            modelContext.insert(copy)
            try? modelContext.save()
        }
    }
}

private struct CustomFoodsFilterKey: Equatable {
    let segment: CustomFoodsSegment
    let query: String
    let count: Int
    let firstID: UUID?
    let firstName: String?
}
