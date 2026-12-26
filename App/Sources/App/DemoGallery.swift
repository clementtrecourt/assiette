#if DEBUG
import SwiftData
import SwiftUI
import UIKit

/// `-gallery <regex>`: shows every screen one after the other in a single launch, so that CI
/// photographs all of them without paying for a cold start each time (tools/screenshots.sh).
/// Handshake through the app's Documents folder: the app writes the screen's name in `shown.txt`,
/// waits for the same name in `next.txt`, scrolls down or moves on, and ends with `done`.
struct DemoGallery: View {
    private enum Content {
        /// The real app, driven by the same arguments as a launch (`-startTab program`…).
        case app([String: String])
        case pushed(AnyView)
        case page(AnyView)
        case sheet(AnyView)
    }

    private struct Page {
        var name: String
        var content: Content
        init(_ name: String, _ content: Content) { self.name = name; self.content = content }
    }

    static var pattern: String? { DemoSupport.value(after: "-gallery") }
    private static let maxScrolls = 3

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var page: Page?
    @State private var path: [Int] = []
    @State private var showsSheet = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if let page { content(page).id(page.name) }
        }
        .task { await run() }
    }

    @ViewBuilder
    private func content(_ page: Page) -> some View {
        switch page.content {
        case .app: RootView()
        case .page(let view): view
        case .pushed(let view):
            NavigationStack(path: $path) {
                Color.clear
                    .navigationTitle("Profil")
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: Int.self) { _ in view.toolbar(.visible, for: .navigationBar) }
            }
        case .sheet(let view):
            Theme.background.sheet(isPresented: $showsSheet) { view }
        }
    }

    private func run() async {
        try? FileManager.default.removeItem(at: Self.file("next.txt"))
        DemoSupport.seedIfNeeded(context)
        seedExtras()
        for page in pages() where page.name.range(of: Self.pattern ?? ".", options: .regularExpression) != nil {
            await clear()
            if case .app(let arguments) = page.content {
                DemoSupport.overrides = arguments
                appState.selectedTab = DemoSupport.startTab ?? .progress
            }
            self.page = page
            path = []
            try? await Task.sleep(for: .milliseconds(100))
            if case .pushed = page.content { path = [0] }
            if case .sheet = page.content { showsSheet = true }
            var wait = 1.8
            if case .app(let arguments) = page.content { wait = arguments.count > 1 ? 4.5 : 2.2 }
            try? await Task.sleep(for: .seconds(wait))
            await photograph(page.name)
            for index in 1...Self.maxScrolls {
                SlideCoverMotion.endEditing()
                try? await Task.sleep(for: .milliseconds(350))
                guard Self.scroll() else { break }
                try? await Task.sleep(for: .milliseconds(450))
                await photograph("\(page.name)-bas\(index)")
            }
        }
        await photograph("done")
    }

    /// Closes whatever the previous screen left open.
    private func clear() async {
        DemoSupport.overrides = [:]
        appState.addFlow = nil
        appState.tool = nil
        appState.showingShortcuts = false
        appState.showingCheckIn = false
        appState.keypad = nil
        appState.undo = nil
        SlideCoverMotion.endEditing()
        if showsSheet {
            showsSheet = false
            try? await Task.sleep(for: .milliseconds(700))
        }
        try? await Task.sleep(for: .milliseconds(300))
        Self.root?.dismiss(animated: false)
        page = nil
        try? await Task.sleep(for: .milliseconds(200))
    }

    private static func file(_ name: String) -> URL { URL.documentsDirectory.appending(path: name) }

    private func photograph(_ name: String) async {
        try? Data(name.utf8).write(to: Self.file("shown.txt"), options: .atomic)
        while (try? String(contentsOf: Self.file("next.txt"), encoding: .utf8)) != name {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    // MARK: Scrolling

    private static var root: UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
    }

    /// Moves the front screen's main list down by most of its height; false once at the end.
    private static func scroll() -> Bool {
        var front = root
        while let next = front?.presentedViewController { front = next }
        guard let view = front?.view, let list = mainScroll(in: view) else { return false }
        let bottom = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        guard bottom - list.contentOffset.y > 40 else { return false }
        let visible = list.bounds.height - list.adjustedContentInset.top - list.adjustedContentInset.bottom
        list.setContentOffset(CGPoint(x: 0, y: min(bottom, list.contentOffset.y + visible * 0.8)), animated: false)
        return true
    }

    private static func mainScroll(in view: UIView) -> UIScrollView? {
        guard !view.isHidden, view.alpha > 0 else { return nil }
        if let list = view as? UIScrollView, list.bounds.width > 300, list.bounds.height > 200,
           list.contentSize.height > list.bounds.height { return list }
        for child in view.subviews.reversed() {
            if let found = mainScroll(in: child) { return found }
        }
        return nil
    }

    // MARK: Screens

    private func seedExtras() {
        guard (try? context.fetchCount(FetchDescriptor<CustomFood>())) == 0 else { return }
        let granola = CustomFood(name: "Granola maison", brand: "Maison",
                                 per100: NutrientValues([.calories: 452, .carbohydrates: 58, .protein: 11, .totalFat: 18, .dietaryFiber: 7]))
        granola.servingLabel = "1 bol"
        granola.servingGrams = 60
        let yogurt = CustomFood(name: "Yaourt grec 2 %", brand: "Fage",
                                per100: NutrientValues([.calories: 73, .carbohydrates: 3.8, .protein: 9.9, .totalFat: 2]))
        let pasta = NutrientValues([.calories: 158, .carbohydrates: 31, .protein: 5.8, .totalFat: 0.9])
        let sauce = NutrientValues([.calories: 112, .carbohydrates: 6, .protein: 8.4, .totalFat: 6.1])
        let recipe = CustomFood(name: "Pâtes bolognaise",
                                per100: NutrientValues([.calories: 139, .carbohydrates: 20.5, .protein: 6.9, .totalFat: 3.1]))
        recipe.ingredients = [RecipeIngredient(name: "Pâtes cuites", grams: 600, per100: pasta),
                              RecipeIngredient(name: "Sauce bolognaise", grams: 420, per100: sauce)]
        recipe.totalGrams = 1020
        recipe.servingLabel = "1 assiette"
        recipe.servingGrams = 340
        [granola, yogurt, recipe].forEach(context.insert)
        context.insert(ExceptionPeriod(start: .now.adding(days: -60), end: .now.adding(days: -52), note: "Vacances"))
        for (days, kcal) in [(1, 2200.0), (8, 2260), (15, 2310)] {
            let checkIn = CoachingCheckIn(date: Date.now.startOfDay.adding(days: -days), kindRaw: "weekly")
            checkIn.expenditure = kcal + 500
            checkIn.calorieTarget = kcal
            checkIn.goalRaw = WeightGoal.lose.rawValue
            context.insert(checkIn)
        }
        try? context.save()
    }

    private func pages() -> [Page] {
        let profile = UserProfile.current(in: context)
        let foods = (try? context.fetch(FetchDescriptor<CustomFood>())) ?? []
        let food = foods.first { !$0.isRecipe }
        let recipe = foods.first(where: \.isRecipe)
        let entry = (try? context.fetch(FetchDescriptor<JournalEntry>()))?.first
        let exception = (try? context.fetch(FetchDescriptor<ExceptionPeriod>()))?.first
        let item = DemoSupport.sampleItem
        func settings(_ page: ProfilePage) -> Content { .pushed(AnyView(ProfilePageView(profile: profile, page: page))) }

        var pages = [
            Page("01-journal", .app(["-startTab": "today"])),
            Page("02-recherche", .app(["-startTab": "today", "-startSheet": "search"])),
            Page("04-ajout-quantite", .app(["-startTab": "today", "-startSheet": "add"])),
            Page("04b-ajout-quantite-panneau", .app(["-startTab": "today", "-startSheet": "addflow-entry"])),
            Page("05-ajout-rapide", .app(["-startTab": "today", "-startSheet": "quickadd"])),
            Page("06-scanner", .app(["-startTab": "today", "-startSheet": "scan"])),
            Page("06b-ajout-ia", .page(AnyView(AddFlowView(request: AddFlowRequest(context: .now, mode: .ai))))),
            Page("06c-ajout-recettes", .page(AnyView(AddFlowView(request: AddFlowRequest(context: .now, mode: .recipes))))),
            Page("07-accueil", .app(["-startTab": "progress"])),
            Page("07-accueil-semaine", .app(["-startTab": "progress", "-heroPage": "1"])),
            Page("07-accueil-bilan", .app(["-startTab": "progress", "-heroPage": "2"])),
            Page("07a-depense", .app(["-startTab": "progress", "-startRoute": "expenditure"])),
            Page("07b-poids-tendance", .app(["-startTab": "progress", "-startRoute": "weight"])),
            Page("07c-objectif", .app(["-startTab": "progress", "-startRoute": "goal"])),
            Page("07d-bilan", .app(["-startTab": "progress", "-startRoute": "balance"])),
            Page("07e-nutriments-accueil", .app(["-startTab": "progress", "-startRoute": "nutrients"])),
            Page("07f-pesees", .app(["-startTab": "progress", "-startRoute": "weights"])),
            Page("08-profil", .app(["-startTab": "profile"])),
            Page("08a-compte", settings(.account)),
            Page("08b-reglage-accueil", settings(.dashboard)),
            Page("08c-reglage-journal", settings(.journal)),
            Page("08d-reglage-programme", settings(.program)),
            Page("08e-aliments", settings(.foods)),
            Page("08f-donnees", settings(.data)),
            Page("08f-integrations", settings(.integrations)),
            Page("08g-a-propos", settings(.about)),
            Page("08h-synchronisation", .pushed(AnyView(NutritionSyncSettings()))),
            Page("08i-apple-sante", .pushed(AnyView(HealthImportSettings()))),
            Page("08j-export", .pushed(AnyView(ProfileExportView()))),
            Page("09-programme", .app(["-startTab": "program"])),
            Page("10-programme-regime", .page(AnyView(ProgramWizardView(profile: profile, entry: .edit)))),
            Page("10b-nouveau-programme", .page(AnyView(ProgramWizardView(profile: profile, entry: .new)))),
            Page("11-programme-pret", .page(AnyView(ProgramWizardView(profile: profile, entry: .edit, showSummary: true)))),
            Page("12-objectif-intro", .page(AnyView(GoalFlowView(profile: profile, isNew: true)))),
            Page("13-objectif-rythme", .page(AnyView(GoalFlowView(profile: profile, isNew: false, initialPage: .target)))),
            Page("14-bilan-semaine", .page(AnyView(CoachingCheckInView(profile: profile)))),
            Page("15-objectifs-base", .sheet(AnyView(CoachingTargetsEditor(profile: profile)))),
            Page("16-objectifs-jour", .sheet(AnyView(WeekdayTargetsEditor(profile: profile)))),
            Page("17-exception", .sheet(AnyView(CoachingExceptionEditor(period: exception)))),
            Page("30-saisie-accueil", .app(["-startTab": "progress", "-keypad": "food"])),
            Page("31-saisie-journal", .app(["-startTab": "today", "-keypad": "entry"])),
            Page("32-saisie-objectif", .app(["-startTab": "program", "-keypad": "day"])),
            Page("34-menu", .app(["-startTab": "today", "-startSheet": "more"])),
            Page("40-raccourcis", .sheet(AnyView(AddShortcutsSheet()))),
            Page("41-eau", .sheet(AnyView(AddWaterSheet()))),
            Page("42-pesee", .sheet(AnyView(ProgressAddWeightSheet(initialKg: 78.7)))),
            Page("43-choisir-jour", .sheet(AnyView(TodayDatePickerSheet()))),
            Page("44-icone", .sheet(AnyView(FoodIconPickerSheet(item: item)))),
            Page("45-fiche-aliment", .pushed(AnyView(FoodDetailView(item: item, context: .now)))),
            Page("46-choisir-aliment", .sheet(AnyView(ToolFoodPicker { _ in }))),
            Page("48-saisir-code", .sheet(AnyView(ScanManualEntrySheet { _ in }))),
            Page("47-cle-claude", .page(AnyView(ClaudeKeySheet()))),
            Page("50-aliment-nouveau", .page(AnyView(CustomFoodEditor(food: nil)))),
            Page("51-aliment-modifier", .page(AnyView(CustomFoodEditor(food: food)))),
            Page("52-recette-nouvelle", .page(AnyView(RecipeEditor(recipe: nil)))),
            Page("53-recette-modifier", .page(AnyView(RecipeEditor(recipe: recipe)))),
            Page("60-bienvenue", .page(AnyView(OnboardingView()))),
        ]
        if let entry {
            pages.append(Page("04c-modifier-entree", .page(AnyView(AddEntrySheet(editing: entry)))))
        }
        for tool in AppTool.allCases {
            pages.append(Page("20-outil-\(tool.rawValue)", .page(AnyView(tool.page))))
        }
        return pages.sorted { $0.name < $1.name }
    }
}
#endif
