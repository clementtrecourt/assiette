import Observation
import SwiftData
import SwiftUI
import UIKit

/// Search mode of the add flow: search the OpenNutrition database (French words are
/// translated) and the user's own foods. With an empty query: Favoris (one tap logs),
/// "Choix de 09:00" (foods usually logged around this hour) and Derniers.
/// Tapping a row opens the quantity sheet (`AddEntrySheet`); the round "+" logs the usual quantity
/// at once and leaves the keypad ready to correct it. The page stays open for the next food.
///
/// `FoodSearchView(context:isSheet:)` is the standalone version (place it inside a
/// NavigationStack: navigation title, "Fermer" and meal menu). `AddFlowView` embeds it with
/// `FoodSearchView(embeddedIn:onLogged:onQuickAdd:)` (no navigation bar).
struct FoodSearchView: View {
    @Environment(\.addFlowOpenItem) private var addFlowOpenItem
    let isSheet: Bool
    private let isEmbedded: Bool
    private let onLogged: (() -> Void)?
    private let onQuickAdd: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.slideCover) private var slideCover

    /// Bumped by the add flow after "Continuer": empties the field for the next food.
    private let restarts: Int
    /// Bumped when the quantity screen is left without logging: the keyboard comes back if it was up.
    private let returns: Int

    private let initialContext: LogContext
    @State private var context: LogContext
    @State private var controller: SearchController
    @State private var activeSheet: SearchSheet?
    @State private var dismissAfterSheet = false
    @State private var refocusAfterSheet = false
    @State private var loggedCount = 0
    @State private var keypad: KeypadSession?
    @State private var undo: UndoNotice?

    init(context: LogContext, isSheet: Bool) {
        self.init(context: context, isSheet: isSheet, isEmbedded: false, onLogged: nil, onQuickAdd: nil)
    }

    /// Embedded in the add sheet: no navigation bar; `onLogged` closes the sheet,
    /// `onQuickAdd` switches to the quick add mode.
    init(embeddedIn context: LogContext, restarts: Int = 0, returns: Int = 0,
         onLogged: @escaping () -> Void, onQuickAdd: @escaping () -> Void) {
        self.init(context: context, isSheet: true, isEmbedded: true, restarts: restarts, returns: returns,
                  onLogged: onLogged, onQuickAdd: onQuickAdd)
    }

    private init(context: LogContext, isSheet: Bool, isEmbedded: Bool, restarts: Int = 0, returns: Int = 0,
                 onLogged: (() -> Void)?, onQuickAdd: (() -> Void)?) {
        self.initialContext = context
        self.isSheet = isSheet
        self.isEmbedded = isEmbedded
        self.restarts = restarts
        self.returns = returns
        self.onLogged = onLogged
        self.onQuickAdd = onQuickAdd
        _context = State(initialValue: context)
        let hour = Calendar.current.component(.hour, from: context.time ?? .now)
        _controller = State(initialValue: SearchController(hour: hour))
    }

    private var contextHour: Int {
        Calendar.current.component(.hour, from: context.time ?? .now)
    }

    // MARK: Body

    var body: some View {
        Group {
            if isEmbedded {
                mainContent
            } else {
                mainContent
                    .navigationTitle(isSheet ? "Ajouter un aliment" : "Ajouter")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { toolbarContent }
            }
        }
        .background {
            SearchHomeSync(hour: contextHour) { history, favorites, customs, hour in
                controller.syncHistory(history: history, favorites: favorites, customFoods: customs, hour: hour)
            }
        }
        .onAppear {
            wireCallbacks()
            controller.syncFromHomeStore(hour: contextHour)
        }
        .onDisappear {
            controller.cancelSearch()
        }
        .task {
            if !HomeStore.shared.isReady {
                _ = await HomeStore.shared.refresh().value
                controller.syncFromHomeStore(hour: contextHour)
            }
        }
        .task {
            // Keyboard first: the field is focused as soon as the page is in place.
            await SlideCoverMotion.untilSettled(slideCover)
            await focusSearch()
        }
        .onChange(of: initialContext) { _, newValue in
            context = newValue
            controller.syncFromHomeStore(hour: contextHour)
        }
        .onChange(of: returns) { _, _ in
            controller.adapter.refreshAllVisibleIcons()
            guard refocusAfterSheet else { return }
            refocusAfterSheet = false
            refocus()
        }
        .onChange(of: restarts) { _, _ in
            refocusAfterSheet = false
            controller.setQuery("")
            refocus()
        }
        .slideCover(item: $activeSheet, onDismiss: sheetDismissed) { sheet in
            sheetContent(sheet)
        }
        .sensoryFeedback(.success, trigger: loggedCount)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            SearchResultsTableView(adapter: controller.adapter)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.raised)
                .overlay {
                    SearchNoResultsOverlay(controller: controller) {
                        if let onQuickAdd {
                            onQuickAdd()
                        } else {
                            controller.blur()
                            activeSheet = .quickAdd
                        }
                    }
                }
            SearchBottomBar(
                controller: controller,
                undo: $undo,
                keypad: $keypad,
                onSubmit: submit,
                onFocusBegin: { keypad = nil },
                onDone: {
                    controller.blur()
                    keypad = nil
                    finishAfterLogging()
                }
            )
        }
        .background(Theme.raised)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: SearchSheet) -> some View {
        switch sheet {
        case .quickAdd:
            QuickAddSheet(context: context, onLogged: {
                if isSheet { dismissAfterSheet = true }
            })
        case .add(let item):
            AddEntrySheet(item: item, context: context, onLogged: {
                loggedCount += 1
                dismissAfterSheet = true
            })
        }
    }

    // MARK: Toolbar (standalone only)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSheet {
            ToolbarItem(placement: .cancellationAction) {
                Button("Fermer") { dismiss() }
                    .font(Theme.font(15, .regular, relativeTo: .body))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            mealMenu
        }
    }

    private var mealMenu: some View {
        Menu {
            Section(Formatters.dayTitle(context.day)) {
                Picker("Repas", selection: $context.meal) {
                    ForEach(Meal.allCases) { meal in
                        Label(meal.label, systemImage: meal.systemImage).tag(meal)
                    }
                }
            }
        } label: {
            Label(context.meal.label, systemImage: context.meal.systemImage)
                .labelStyle(.titleAndIcon)
                .font(Theme.font(14, .medium, relativeTo: .subheadline))
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityLabel("Repas : \(context.meal.label)")
    }

    // MARK: Actions

    private func wireCallbacks() {
        controller.adapter.onOpen = { item in open(item) }
        controller.adapter.onToggle = { item, grams in toggle(item, grams: grams) }
        controller.adapter.onLogFavorite = { item, grams in log(item, grams: grams) }
        controller.adapter.onRemoveFavorite = { item in removeFavorite(item) }
    }

    private func open(_ item: FoodItem) {
        refocusAfterSheet = controller.isFirstResponder
        controller.blur()
        if let addFlowOpenItem {
            addFlowOpenItem(item)
            return
        }
        activeSheet = .add(item)
    }

    private func toggle(_ item: FoodItem, grams: Double) {
        KeypadWriter.flush()
        if let entry = controller.loggedEntry(for: item.id) {
            QuickLog.delete([entry.entryID], in: modelContext)
            controller.unmarkLogged(itemID: item.id)
            keypad = nil
            undo = nil
        } else {
            log(item, grams: grams)
        }
    }

    private func removeFavorite(_ item: FoodItem) {
        let key = item.id
        let existing = (try? modelContext.fetch(FetchDescriptor<FavoriteFood>(predicate: #Predicate { $0.key == key }))) ?? []
        for favorite in existing { modelContext.delete(favorite) }
        try? modelContext.save()
        controller.removeFavoriteOptimistically(itemID: key)
    }

    private func submit() {
        if let first = controller.firstDisplayedResult() {
            open(first)
        }
    }

    /// Logs one food at the context time. The field empties for the next one, and the keypad takes
    /// the place of the keyboard to correct the quantity.
    private func log(_ item: FoodItem, grams: Double) {
        // The digits still waiting belong to the food before.
        KeypadWriter.flush()
        let context = modelContext
        let id = QuickLog.add(item, grams: grams, at: self.context, in: context)
        let typed = controller.query
        let wasTyping = controller.isFirstResponder
        controller.didLog(item: item, entryID: id, grams: grams)
        controller.blur()
        withAnimation(.quick) {
            undo = UndoNotice(text: item.source == .quickAdd ? "\(item.name) noté" : QuickLog.summary(item, grams: grams)) {
                QuickLog.delete([id], in: context)
                controller.unmarkLogged(itemID: item.id)
                keypad = nil
                // Back to the search as it was, unless another one has begun.
                guard controller.query.isEmpty, !typed.isEmpty else { return }
                controller.setQuery(typed, immediate: true)
                if wasTyping { refocus() }
            }
            // A quick add has no weight to correct.
            keypad = item.source == .quickAdd ? nil : KeypadSession.grams(
                id: "food:\(item.id)",
                name: item.name,
                unit: item.unitSymbol,
                usual: grams,
                current: grams
            ) { value in
                undo = nil
                let next = value ?? grams
                controller.updateLoggedGrams(itemID: item.id, grams: next)
                QuickLog.setGrams(next, of: id, in: context)
            }
        }
    }

    /// Once the field is enabled again: it was disabled under the quantity screen.
    private func refocus() {
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            await focusSearch()
        }
    }

    /// Unless the keypad or a page has taken over in the meantime.
    private func focusSearch() async {
        await openKeyboard {
            controller.focusNow()
        } isUp: {
            controller.isFirstResponder || keypad != nil || activeSheet != nil
        }
    }

    private func finishAfterLogging() {
        if let onLogged {
            onLogged()
        } else if isSheet {
            dismiss()
        }
    }

    private func sheetDismissed() {
        controller.syncFromHomeStore(hour: contextHour)
        controller.adapter.refreshAllVisibleIcons()
        if dismissAfterSheet {
            dismissAfterSheet = false
            finishAfterLogging()
        } else if refocusAfterSheet {
            refocusAfterSheet = false
            controller.focusNow()
        }
    }
}

// MARK: - Isolated subviews (prevent typing from invalidating the whole page)

/// Zero-size observer of `HomeStore` so `FoodSearchView.body` never subscribes to store updates.
private struct SearchHomeSync: View {
    let hour: Int
    let onChange: ([LoggedFood], [FoodItem], [FoodItem], Int) -> Void
    @State private var home = HomeStore.shared

    var body: some View {
        let history = home.history
        let favorites = home.favorites
        let customs = home.customFoods
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: history) { _, new in onChange(new, home.favorites, home.customFoods, hour) }
            .onChange(of: favorites) { _, new in onChange(home.history, new, home.customFoods, hour) }
            .onChange(of: customs) { _, new in onChange(home.history, home.favorites, new, hour) }
            .onChange(of: hour) { _, new in onChange(home.history, home.favorites, home.customFoods, new) }
    }
}

/// Only observes `controller.emptyResultText`, so normal typing never invalidates the overlay.
private struct SearchNoResultsOverlay: View {
    let controller: SearchController
    let onQuickAdd: () -> Void

    var body: some View {
        if let text = controller.emptyResultText {
            ContentUnavailableView {
                Label("Aucun résultat", systemImage: "magnifyingglass")
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
            } description: {
                Text("Aucun aliment ne correspond à « \(text) ». Essayez un autre mot, en français ou en anglais.")
                    .font(Theme.callout)
                    .foregroundStyle(Theme.textSecondary)
            } actions: {
                Button(action: onQuickAdd) {
                    CoachingChipLabel(title: "Ajout rapide", systemImage: "bolt")
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Bottom bar: undo strip, optional kind filter chips, search capsule, "Terminé" button, and docked keypad.
private struct SearchBottomBar: View {
    let controller: SearchController
    @Binding var undo: UndoNotice?
    @Binding var keypad: KeypadSession?
    let onSubmit: () -> Void
    let onFocusBegin: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            UndoStrip(notice: $undo)
            if controller.hasQuery {
                SearchFilterChipsRow(controller: controller)
            }
            HStack(spacing: 8) {
                SearchInputCapsule(
                    controller: controller,
                    onSubmit: onSubmit,
                    onFocusBegin: onFocusBegin
                )
                Button(action: onDone) {
                    Text("Terminé")
                        .font(Theme.font(16, .medium, relativeTo: .body))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 18)
                        .frame(height: 49)
                        .background(Theme.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            DockKeypad(session: $keypad)
        }
        .padding(.top, undo == nil ? 10 : 0)
        .padding(.bottom, keypad == nil ? 10 : 0)
        .frame(maxWidth: .infinity)
        .background {
            Theme.raised.ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

private struct SearchFilterChipsRow: View {
    let controller: SearchController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(SearchKindFilter.allCases) { option in
                    Chip(title: option.label, systemImage: option.systemImage,
                         isSelected: controller.filter == option) {
                        controller.setFilter(option)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: controller.filter)
    }
}

private struct SearchInputCapsule: View {
    let controller: SearchController
    let onSubmit: () -> Void
    let onFocusBegin: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // MF: white glyph, 1.7 pt stroke.
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            SearchTextFieldView(
                onBind: { field in controller.bindTextField(field) },
                onTextChange: { text in controller.updateQuery(text) },
                onFocusChange: { focused in
                    controller.setFocused(focused)
                    if focused { onFocusBegin() }
                },
                onSubmit: onSubmit
            )
            .frame(maxHeight: .infinity)
            if controller.hasQuery {
                Button {
                    controller.setQuery("")
                    controller.focusNow()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.textQuaternary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 49)
        .background(Theme.raised, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(controller.isFocused ? Theme.textPrimary : Theme.separatorStrong,
                              lineWidth: controller.isFocused ? 3 : 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { controller.focusNow() }
    }
}

// MARK: - Search controller & history cache

@Observable
@MainActor
private final class SearchController {
    /// Minimal SwiftUI-observed flags; normal keystrokes mutate none of these.
    private(set) var hasQuery = false
    private(set) var isFocused = false
    private(set) var filter: SearchKindFilter = .all
    private(set) var emptyResultText: String?

    @ObservationIgnored let adapter = SearchTableAdapter()
    @ObservationIgnored private(set) var query = ""
    @ObservationIgnored private var results: [FoodItem] = []
    @ObservationIgnored private var customResults: [FoodItem] = []
    @ObservationIgnored private var searchedText = ""
    @ObservationIgnored private var isSearching = false
    @ObservationIgnored private var showingSearchRows = false
    @ObservationIgnored private var logged: [String: LoggedSearchEntry] = [:]
    @ObservationIgnored private var snapshot: SearchHistorySnapshot
    @ObservationIgnored private var appliedSnapshotVersion = -1
    @ObservationIgnored private var hour: Int
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var iconPrefetchTask: Task<Void, Never>?
    @ObservationIgnored private weak var textField: UITextField?

    init(hour: Int) {
        self.hour = hour
        let home = HomeStore.shared
        let initial = SearchHistoryCache.shared.snapshot(
            history: home.history,
            favorites: home.favorites,
            customFoods: home.customFoods,
            hour: hour
        )
        self.snapshot = initial.snapshot
        self.appliedSnapshotVersion = initial.version
        rebuildRows(scrollToTop: false)
        prefetchHistoryIcons()
    }

    var isFirstResponder: Bool { textField?.isFirstResponder == true }

    func bindTextField(_ field: UITextField) {
        if textField !== field {
            textField = field
            if field.text != query { field.text = query }
        }
    }

    func focusNow() {
        textField?.becomeFirstResponder()
    }

    func blur() {
        textField?.resignFirstResponder()
    }

    func setFocused(_ focused: Bool) {
        if isFocused != focused { isFocused = focused }
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        iconPrefetchTask?.cancel()
        iconPrefetchTask = nil
    }

    func syncFromHomeStore(hour: Int) {
        let home = HomeStore.shared
        syncHistory(history: home.history, favorites: home.favorites, customFoods: home.customFoods, hour: hour)
    }

    func syncHistory(history: [LoggedFood], favorites: [FoodItem], customFoods: [FoodItem], hour: Int) {
        self.hour = hour
        let next = SearchHistoryCache.shared.snapshot(
            history: history,
            favorites: favorites,
            customFoods: customFoods,
            hour: hour
        )
        guard next.version != appliedSnapshotVersion else { return }
        appliedSnapshotVersion = next.version
        var fresh = next.snapshot
        // Preserve usual grams already computed for the current search results.
        for (k, v) in snapshot.usualGrams where fresh.usualGrams[k] == nil {
            fresh.usualGrams[k] = v
        }
        snapshot = fresh
        if !searchedText.isEmpty {
            customResults = Self.matchingCustomFoods(
                for: searchedText,
                filter: filter,
                indexed: snapshot.indexedCustomFoods
            )
            updateEmptyResultFlag(for: trimmedQuery)
        }
        rebuildRows(scrollToTop: false)
        prefetchHistoryIcons()
    }

    func setQuery(_ newQuery: String, immediate: Bool = false) {
        if textField?.text != newQuery { textField?.text = newQuery }
        updateQuery(newQuery, immediate: immediate)
    }

    func updateQuery(_ newQuery: String, immediate: Bool = false) {
        query = newQuery
        let trimmed = trimmedQuery
        let nonEmpty = !trimmed.isEmpty
        if hasQuery != nonEmpty { hasQuery = nonEmpty }

        guard nonEmpty else {
            searchTask?.cancel()
            searchTask = nil
            isSearching = false
            showingSearchRows = false
            let hadResults = !searchedText.isEmpty || !results.isEmpty || !customResults.isEmpty
            results = []
            customResults = []
            searchedText = ""
            if emptyResultText != nil { emptyResultText = nil }
            if hadResults { rebuildRows(scrollToTop: true) }
            return
        }

        if !showingSearchRows {
            showingSearchRows = true
            isSearching = true
            if emptyResultText != nil { emptyResultText = nil }
            rebuildRows(scrollToTop: true)
        }
        scheduleSearch(text: trimmed, filter: filter, immediate: immediate)
    }

    func setFilter(_ newFilter: SearchKindFilter) {
        guard newFilter != filter else { return }
        filter = newFilter
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else { return }
        scheduleSearch(text: trimmed, filter: newFilter, immediate: true)
    }

    func loggedEntry(for itemID: String) -> LoggedSearchEntry? {
        logged[itemID]
    }

    func didLog(item: FoodItem, entryID: UUID, grams: Double) {
        logged[item.id] = LoggedSearchEntry(entryID: entryID, grams: grams)
        snapshot.usualGrams[item.id] = grams
        snapshot.lastLoggedGrams[item.id] = grams
        // Keep the just-logged food visible in "Derniers" immediately while HomeStore refreshes.
        let inFrequent = snapshot.frequentItems.contains { $0.id == item.id }
        if !inFrequent {
            snapshot.recentItems.removeAll { $0.id == item.id }
            snapshot.recentItems.insert(item, at: 0)
            if snapshot.recentItems.count > 20 { snapshot.recentItems.removeLast() }
        }
        let wasSearching = showingSearchRows
        searchTask?.cancel()
        searchTask = nil
        query = ""
        if textField?.text != "" { textField?.text = "" }
        if hasQuery { hasQuery = false }
        isSearching = false
        showingSearchRows = false
        results = []
        customResults = []
        searchedText = ""
        if emptyResultText != nil { emptyResultText = nil }
        rebuildRows(scrollToTop: wasSearching)
    }

    func updateLoggedGrams(itemID: String, grams: Double) {
        guard var entry = logged[itemID] else { return }
        entry.grams = grams
        logged[itemID] = entry
        snapshot.usualGrams[itemID] = grams
        snapshot.lastLoggedGrams[itemID] = grams
        rebuildRows(scrollToTop: false)
    }

    func unmarkLogged(itemID: String) {
        logged[itemID] = nil
        rebuildRows(scrollToTop: false)
    }

    func removeFavoriteOptimistically(itemID: String) {
        snapshot.favoriteItems.removeAll { $0.id == itemID }
        rebuildRows(scrollToTop: false)
    }

    func firstDisplayedResult() -> FoodItem? {
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty, searchedText == trimmed else { return nil }
        return customResults.first ?? results.first
    }

    // MARK: Private

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func usualGrams(for item: FoodItem) -> Double {
        if let cached = snapshot.usualGrams[item.id] { return cached }
        return SearchHistoryCache.computeUsualGrams(for: item, recent: snapshot.lastLoggedGrams)
    }

    private func scheduleSearch(text: String, filter: SearchKindFilter, immediate: Bool) {
        searchTask?.cancel()
        let history = snapshot.loggedFoodCounts
        let indexedCustom = snapshot.indexedCustomFoods
        let kinds = filter.kinds
        let currentFilter = filter
        let shouldDebounce = !immediate && text != searchedText

        searchTask = Task { @MainActor [weak self] in
            if shouldDebounce {
                try? await Task.sleep(nanoseconds: 45_000_000)
                if Task.isCancelled { return }
            }
            let (found, custom) = await Task.detached(priority: .userInitiated) { () -> ([FoodItem], [FoodItem]) in
                let dbResults: [FoodItem]
                if FoodDatabase.shared.isAvailable {
                    dbResults = FoodDatabase.shared.search(text, kinds: kinds, limit: 60, history: history).map { $0.item }
                } else {
                    dbResults = []
                }
                let customMatches = Self.matchingCustomFoods(for: text, filter: currentFilter, indexed: indexedCustom)
                return (dbResults, customMatches)
            }.value
            guard !Task.isCancelled, let self else { return }

            let recent = self.snapshot.lastLoggedGrams
            for item in found where self.snapshot.usualGrams[item.id] == nil {
                self.snapshot.usualGrams[item.id] = SearchHistoryCache.computeUsualGrams(for: item, recent: recent)
            }
            for item in custom where self.snapshot.usualGrams[item.id] == nil {
                self.snapshot.usualGrams[item.id] = SearchHistoryCache.computeUsualGrams(for: item, recent: recent)
            }

            self.results = found
            self.customResults = custom
            self.searchedText = text
            self.isSearching = false
            self.updateEmptyResultFlag(for: text)
            self.rebuildRows(scrollToTop: true)
        }
    }

    private func updateEmptyResultFlag(for text: String) {
        let next: String? = (!text.isEmpty && !isSearching && searchedText == text
            && results.isEmpty && customResults.isEmpty) ? text : nil
        if emptyResultText != next { emptyResultText = next }
    }

    private func rebuildRows(scrollToTop: Bool) {
        var rows: [SearchTableRow] = []
        if !FoodDatabase.shared.isAvailable {
            rows.append(.databaseError(
                message: FoodDatabase.shared.openError
                    ?? "La base OpenNutrition n'a pas pu être ouverte. Vos aliments personnels restent disponibles."
            ))
        }

        if !showingSearchRows {
            if !snapshot.favoriteItems.isEmpty {
                rows.append(.header(title: "Favoris", count: nil, isLoading: false, bottomPadding: 1))
                let favs = snapshot.favoriteItems.map { ($0, usualGrams(for: $0)) }
                rows.append(.favorites(items: favs))
            }
            if !snapshot.frequentItems.isEmpty {
                rows.append(.header(title: "Choix de \(String(format: "%02d", hour)):00",
                                    count: nil, isLoading: false, bottomPadding: 0))
                appendFoodRows(snapshot.frequentItems, highlightWords: [], to: &rows)
            }
            if !snapshot.recentItems.isEmpty {
                rows.append(.header(title: "Derniers", count: nil, isLoading: false, bottomPadding: 0))
                appendFoodRows(snapshot.recentItems, highlightWords: [], to: &rows)
            }
            if snapshot.favoriteItems.isEmpty && snapshot.frequentItems.isEmpty && snapshot.recentItems.isEmpty {
                rows.append(.emptyHint(message: Self.databaseHint))
            }
        } else {
            let highlightWords = SearchTableStyle.highlightWords(for: searchedText)
            if !customResults.isEmpty {
                rows.append(.header(title: "Mes aliments", count: nil, isLoading: false, bottomPadding: 0))
                appendFoodRows(customResults, highlightWords: highlightWords, to: &rows)
            }
            if FoodDatabase.shared.isAvailable {
                rows.append(.header(title: "Résultats",
                                    count: isSearching ? nil : (results.isEmpty ? nil : results.count),
                                    isLoading: isSearching,
                                    bottomPadding: 0))
                appendFoodRows(results, highlightWords: highlightWords, to: &rows)
            }
        }

        rows.append(.attribution)
        adapter.update(rows: rows, scrollToTop: scrollToTop)
    }

    private func appendFoodRows(_ items: [FoodItem], highlightWords: [String], to rows: inout [SearchTableRow]) {
        let lastIndex = items.count - 1
        for (index, item) in items.enumerated() {
            let entry = logged[item.id]
            let grams = entry?.grams ?? usualGrams(for: item)
            rows.append(.food(
                item: item,
                grams: grams,
                highlightWords: highlightWords,
                isChecked: entry != nil,
                showsSeparator: index < lastIndex
            ))
        }
    }

    private func prefetchHistoryIcons() {
        var ids: [Int64] = []
        func collect(_ items: [FoodItem]) {
            for item in items where item.source == .openNutrition && item.fluent == nil && item.icon == nil {
                if let ref = item.ref, let id = Int64(ref), FoodIconLoader.cachedIconNames(forFoodId: id) == nil {
                    ids.append(id)
                }
            }
        }
        collect(snapshot.favoriteItems)
        collect(snapshot.frequentItems)
        collect(snapshot.recentItems)
        guard !ids.isEmpty else { return }
        iconPrefetchTask?.cancel()
        iconPrefetchTask = Task { @MainActor [weak self] in
            let changed = await FoodIconLoader.shared.prefetchIconNames(forFoodIds: ids)
            guard changed, !Task.isCancelled, let self else { return }
            self.adapter.refreshVisibleIcons()
        }
    }

    private static var databaseHint: String {
        let count = FoodDatabase.shared.isAvailable ? FoodDatabase.shared.count : 0
        if count > 0 {
            return "Plus de \(Formatters.number(Double(count / 1000 * 1000), maxFractionDigits: 0)) aliments, en français ou en anglais : « poulet », « yaourt grec », « banana »…"
        }
        return "Tapez le nom d'un aliment, en français ou en anglais."
    }

    nonisolated private static func matchingCustomFoods(
        for text: String,
        filter: SearchKindFilter,
        indexed: [IndexedCustomFood]
    ) -> [FoodItem] {
        guard filter == .all, !text.isEmpty, !indexed.isEmpty else { return [] }
        let words = FoodDatabase.tokens(of: text)
            .filter { !FrenchFoodLexicon.stopWords.contains($0) }
        guard !words.isEmpty else { return [] }
        var matches: [FoodItem] = []
        for entry in indexed {
            if words.allSatisfy({ entry.haystack.contains($0) }) {
                matches.append(entry.item)
                if matches.count >= 10 { break }
            }
        }
        return matches
    }
}

/// Process-wide cache of derived search history (favorites, frequent at hour, recents, history
/// counts, indexed custom foods) so reopening the search page does zero recomputation when
/// `HomeStore` has not changed. Keeps only plain value types, never SwiftData objects.
@MainActor
private final class SearchHistoryCache {
    static let shared = SearchHistoryCache()

    private var lastHistory: [LoggedFood] = []
    private var lastFavorites: [FoodItem] = []
    private var lastCustomFoods: [FoodItem] = []
    private var lastHour = -1
    private var version = 0
    private var cached = SearchHistorySnapshot()

    private static func sameStorage<T>(_ a: [T], _ b: [T]) -> Bool {
        a.count == b.count
            && a.withUnsafeBufferPointer { $0.baseAddress } == b.withUnsafeBufferPointer { $0.baseAddress }
    }

    func snapshot(history: [LoggedFood], favorites: [FoodItem], customFoods: [FoodItem],
                  hour: Int) -> (snapshot: SearchHistorySnapshot, version: Int) {
        if hour == lastHour,
           Self.sameStorage(history, lastHistory),
           Self.sameStorage(favorites, lastFavorites),
           Self.sameStorage(customFoods, lastCustomFoods) {
            return (cached, version)
        }

        var customByRef: [String: FoodItem] = [:]
        customByRef.reserveCapacity(customFoods.count)
        for item in customFoods {
            if let ref = item.ref, customByRef[ref] == nil { customByRef[ref] = item }
        }
        func currentItem(_ item: FoodItem) -> FoodItem {
            guard item.source == .custom, let ref = item.ref else { return item }
            return customByRef[ref] ?? item
        }

        let calendar = Calendar.current
        let cutoff = calendar.startOfDay(for: .now).addingTimeInterval(-30 * 86_400)
        var lastGrams: [String: Double] = [:]
        lastGrams.reserveCapacity(min(history.count, 64))
        var days: [String: Set<Date>] = [:]
        var latestByHour: [String: FoodItem] = [:]
        var counts: [Int64: Int] = [:]

        // `HomeStore.history` is oldest-first; walk in reverse for newest-first order.
        var recentSeenCount = 0
        for entry in history.reversed() {
            let key = entry.item.id
            if recentSeenCount < 150 {
                if lastGrams[key] == nil { lastGrams[key] = entry.grams }
                if entry.item.source == .openNutrition, let id = entry.item.ref.flatMap({ Int64($0) }),
                   counts[id] == nil, entry.time < cutoff {
                    counts[id] = 1
                }
                recentSeenCount += 1
            }
            guard entry.time >= cutoff else { continue }
            if entry.item.source == .openNutrition, let id = entry.item.ref.flatMap({ Int64($0) }) {
                counts[id, default: 0] += 1
            }
            let entryHour = calendar.component(.hour, from: entry.time)
            let difference = abs(entryHour - hour)
            guard min(difference, 24 - difference) <= 2 else { continue }
            days[key, default: []].insert(entry.day)
            if latestByHour[key] == nil { latestByHour[key] = entry.item }
        }

        let ranked = days
            .filter { $0.value.count >= 2 }
            .sorted { lhs, rhs in
                if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                return lhs.key < rhs.key
            }
        let frequent = ranked.prefix(5).compactMap { latestByHour[$0.key].map(currentItem) }

        var seen = Set(frequent.map(\.id))
        var recents: [FoodItem] = []
        recents.reserveCapacity(20)
        for entry in history.reversed().prefix(150) {
            let key = entry.item.id
            guard seen.insert(key).inserted else { continue }
            recents.append(currentItem(entry.item))
            if recents.count >= 20 { break }
        }

        let indexedCustom = customFoods.map { item in
            IndexedCustomFood(
                item: item,
                haystack: FoodDatabase.tokens(of: item.name + " " + (item.brand ?? "")).joined(separator: " ")
            )
        }

        var usual: [String: Double] = [:]
        func resolveUsual(_ item: FoodItem) {
            guard usual[item.id] == nil else { return }
            usual[item.id] = Self.computeUsualGrams(for: item, recent: lastGrams)
        }
        for item in favorites { resolveUsual(item) }
        for item in frequent { resolveUsual(item) }
        for item in recents { resolveUsual(item) }

        let built = SearchHistorySnapshot(
            lastLoggedGrams: lastGrams,
            favoriteItems: favorites,
            frequentItems: frequent,
            recentItems: recents,
            loggedFoodCounts: counts,
            indexedCustomFoods: indexedCustom,
            usualGrams: usual
        )
        lastHistory = history
        lastFavorites = favorites
        lastCustomFoods = customFoods
        lastHour = hour
        version &+= 1
        cached = built
        return (built, version)
    }

    static func computeUsualGrams(for item: FoodItem, recent: [String: Double]) -> Double {
        if item.source == .quickAdd { return 100 }
        if let remembered = UserDefaults.standard.object(forKey: "lastGrams.\(item.id)") as? Double,
           remembered > 0 {
            return remembered
        }
        if let grams = recent[item.id], grams > 0 { return grams }
        return item.defaultGrams
    }
}

// MARK: - Private helpers

private struct LoggedSearchEntry {
    let entryID: UUID
    var grams: Double
}

private struct IndexedCustomFood: Sendable {
    let item: FoodItem
    let haystack: String
}

private struct SearchHistorySnapshot {
    var lastLoggedGrams: [String: Double] = [:]
    var favoriteItems: [FoodItem] = []
    var frequentItems: [FoodItem] = []
    var recentItems: [FoodItem] = []
    var loggedFoodCounts: [Int64: Int] = [:]
    var indexedCustomFoods: [IndexedCustomFood] = []
    var usualGrams: [String: Double] = [:]
}

private enum SearchKindFilter: String, CaseIterable, Identifiable, Sendable {
    case all, everyday, prepared, restaurant, grocery

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "Tous"
        case .everyday: "Aliments"
        case .prepared: "Plats"
        case .restaurant: "Restaurants"
        case .grocery: "Marques"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "square.grid.2x2"
        case .everyday: FoodKind.everyday.systemImage
        case .prepared: FoodKind.prepared.systemImage
        case .restaurant: FoodKind.restaurant.systemImage
        case .grocery: FoodKind.grocery.systemImage
        }
    }

    var kinds: Set<FoodKind>? {
        switch self {
        case .all: nil
        case .everyday: [.everyday]
        case .prepared: [.prepared]
        case .restaurant: [.restaurant]
        case .grocery: [.grocery]
        }
    }
}

private enum SearchSheet: Identifiable {
    case quickAdd
    case add(FoodItem)

    var id: String {
        switch self {
        case .quickAdd: "quickAdd"
        case .add(let item): "add:\(item.id)"
        }
    }
}

/// Trailing round "+" of a row; white with a check when the row is selected.
struct SearchCheckCircle: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark" : "plus")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(isOn ? Theme.onAccent : Theme.textPrimary)
            .frame(width: 28, height: 28)
            .background {
                Circle().fill(isOn ? Theme.accent : Theme.raised2)
            }
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.18), value: isOn)
    }
}
