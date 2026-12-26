import SwiftData
import SwiftUI
import UIKit

@main
struct AssietteApp: App {
    @State private var appState = AppState()

    private static var isRunningTests: Bool { AssietteStore.isRunningTests }

    init() {
        if DemoSupport.isThrowaway, let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        if DemoSupport.showsWidget { WidgetFeed.container = FileManager.default.temporaryDirectory.appending(path: "widget-demo") }
        Theme.registerFonts()
        Self.configureTabBarAppearance()
        Self.configureNavigationBarAppearance()
        if !Self.isRunningTests {
            Self.prewarmFoodDatabase()
            // At once, beside the launch: Accueil finds its numbers ready.
            CoachingStore.shared.refresh()
            HomeStore.shared.start()
        }
    }

    /// Opens the bundled SQLite file, pages in the FTS index, builds the French lexicon
    /// tables and caches the food count (thread-safe) in the background, so the first search (and the
    /// search sheet's hint text, which reads `count`) do not pay for it on the main thread.
    private static func prewarmFoodDatabase() {
        Task.detached(priority: .utility) {
            let database = FoodDatabase.shared
            guard database.isAvailable else { return }
            // "a" is a stop word (no SQL would run): use a real word that also goes
            // through the lexicon ("pomme" → apple).
            _ = database.search("pomme", limit: 1)
            _ = database.count
        }
    }

    /// Tab bar: opaque app background, hairline on top, selected item textPrimary, others
    /// textTertiary, DM Sans labels. UIKit appearance so the unselected color applies too.
    private static func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(Theme.raised)
        appearance.shadowColor = UIColor(Theme.tabBarLine)
        // No highlight behind the selected tab (the reference only changes the colors).
        appearance.selectionIndicatorTintColor = .clear
        appearance.selectionIndicatorImage = UIImage()

        let normal = UIColor(Theme.textTertiary)
        let selected = UIColor(Theme.textPrimary)
        var normalAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: normal]
        var selectedAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: selected]
        // Reference tab bar: 12 pt regular labels; the selected tab only turns white (its stems
        // measure the same ~1 pt as the idle ones).
        if let regular = UIFont(name: "DMSans-Regular", size: 12) {
            normalAttributes[.font] = regular
            selectedAttributes[.font] = regular
        }
        let itemAppearances = [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance,
        ]
        for item in itemAppearances {
            item.normal.iconColor = normal
            item.normal.titleTextAttributes = normalAttributes
            item.normal.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: 1)
            item.selected.titlePositionAdjustment = item.normal.titlePositionAdjustment
            item.selected.iconColor = selected
            item.selected.titleTextAttributes = selectedAttributes
        }
        // Reference: label centre 42 pt below the top hairline (icons are lowered by RootTabIcon).
        let stackedTitleOffset = UIOffset(horizontal: 0, vertical: 1.5)
        appearance.stackedLayoutAppearance.normal.titlePositionAdjustment = stackedTitleOffset
        appearance.stackedLayoutAppearance.selected.titlePositionAdjustment = stackedTitleOffset
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().selectionIndicatorImage = UIImage()
    }

    /// Navigation bars look like the headers of the main tabs: raised band without a hairline,
    /// centered 18 pt regular title, plain bold chevron (UIKit appearance, since SwiftUI's
    /// `navigationTitle` otherwise uses SF and a transparent bar).
    private static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(Theme.raised)
        appearance.shadowColor = .clear
        var title: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(Theme.textPrimary)]
        if let font = UIFont(name: "DMSans-Regular", size: 18) {
            title[.font] = UIFontMetrics(forTextStyle: .headline).scaledFont(for: font)
        }
        appearance.titleTextAttributes = title
        let chevron = UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.5, weight: .bold))
        appearance.setBackIndicatorImage(chevron, transitionMaskImage: chevron)
        let back = UIBarButtonItemAppearance(style: .plain)
        back.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]
        back.highlighted.titleTextAttributes = [.foregroundColor: UIColor.clear]
        appearance.backButtonAppearance = back

        let navigationBar = UINavigationBar.appearance()
        navigationBar.standardAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            root
                .modifier(NutritionSyncModifier())
                .modifier(HealthSyncModifier())
                .modifier(WidgetFeedModifier())
                .modifier(WeekBalanceModifier())
                .environment(appState)
                .environment(\.locale, Formatters.locale)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .toggleStyle(AppToggleStyle())
        }
        .modelContainer(AssietteStore.container)
        .backgroundTask(.appRefresh(NutritionSync.refreshTaskID)) { await NutritionSync.backgroundRefresh() }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if DemoGallery.pattern != nil { DemoGallery() } else { RootView() }
        #else
        RootView()
        #endif
    }
}

/// The one store of the app, shared with the shortcuts (Siri, action button) so that what they log
/// shows up at once in the open screens.
enum AssietteStore {
    /// Unit tests run inside the app: keep their launches on a throwaway in-memory store.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Schema(AppSchema.models),
                                      configurations: ModelConfiguration(isStoredInMemoryOnly: isRunningTests || DemoSupport.isThrowaway))
        } catch {
            fatalError("Assiette store unavailable: \(error)")
        }
    }()
}

/// Tabs: Accueil · Journal · + · Programme · Profil. The central "+" tab never stays selected:
/// it opens the add sheet (long press: shortcuts). The main tabs show the floating search bar above the tab bar.
struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @State private var didSetUpDemo = false
    @State private var lastRealTab: AppTab = .progress
    @State private var checkInPrompted = false
    @State private var leftAt: Date?
    private static let staleAfter: TimeInterval = 600
    @State private var updates = UpdateChecker()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var appState = appState
        TabView(selection: $appState.selectedTab) {
            // Stacked: an inset would not reach the scroll view of the navigation stack.
            VStack(spacing: 0) {
                if let update = updates.available, !appState.dashboardDetailShown {
                    UpdateBanner(update: update, onUpdate: openFeather, onDismiss: {
                        withAnimation { updates.dismiss() }
                    })
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                DashboardView()
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !appState.dashboardDetailShown { AddDock() }
                    }
            }
                .tabItem { Label { Text("Accueil") } icon: { Image(uiImage: RootTabIcon.image(appState.selectedTab == .progress ? "Glyph-accueil-active" : "Glyph-accueil")) } }
                .tag(AppTab.progress)

            TodayView()
                .safeAreaInset(edge: .bottom, spacing: 0) { AddDock() }
                .tabItem { Label { Text("Journal") } icon: { Image(uiImage: RootTabIcon.image(appState.selectedTab == .today ? "Glyph-journal-active" : "Glyph-journal")) } }
                .tag(AppTab.today)

            Color.clear
                .tabItem { Image(uiImage: RootTabPlusImage.image).renderingMode(.original) }
                .tag(AppTab.add)

            ProgramView()
                .safeAreaInset(edge: .bottom, spacing: 0) { AddDock() }
                .tabItem { Label { Text("Programme") } icon: { Image(uiImage: RootTabIcon.image(appState.selectedTab == .program ? "Glyph-programme-active" : "Glyph-programme")) } }
                .tag(AppTab.program)

            ProfileView()
                .tabItem { Label { Text("Profil") } icon: { Image(uiImage: RootTabIcon.image(appState.selectedTab == .profile ? "Glyph-profil-active" : "Glyph-profil")) } }
                .tag(AppTab.profile)
        }
        .tint(Theme.textPrimary)
        // Reference tab bar is ~7 pt taller (top hairline 90 pt above the screen bottom; items
        // keep their place under it): raises the bar's top edge and the floating search bar.
        .background(RootTabBarExtraHeight(extra: 7) { appState.showingShortcuts = true })
        .animation(.easeOut(duration: 0.25), value: updates.available)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { KeypadWriter.flush() }
            if phase == .background { leftAt = .now }
            if phase == .active {
                appState.rollOver()
                collectWidgetLogs()
            }
            // Back after a while: the add sheet left open belongs to another meal.
            if phase == .active, let leftAt, Date.now.timeIntervalSince(leftAt) > Self.staleAfter {
                appState.addFlow = nil
                appState.showingShortcuts = false
                appState.rollOver(returnsToToday: true)
            }
            // Opening the control centre also makes the app inactive, then active again.
            if phase == .active { leftAt = nil }
            guard phase == .active, !DemoSupport.isDemo else { return }
            Task { await updates.checkIfStale() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // A number field is entered to change the number: what is typed replaces it.
            guard let field = note.object as? UITextField, [.decimalPad, .numberPad].contains(field.keyboardType) else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            appState.rollOver()
        }
        .onChange(of: appState.selectedTab) { _, newValue in
            if newValue == .add {
                // Straight to the search; a long press on "+" shows the shortcuts.
                appState.selectedTab = lastRealTab
                appState.presentAdd(.search)
            } else {
                if newValue != lastRealTab { appState.closeKeypad() }
                lastRealTab = newValue
            }
        }
        .sheet(isPresented: $appState.showingShortcuts) {
            AddShortcutsSheet()
        }
        .slideCover(item: $appState.addFlow) { request in
            AddFlowView(request: request)
        }
        .slideCover(isPresented: $appState.showingCheckIn) {
            RootCheckIn()
        }
        .overlay(alignment: .top) { RootSlideReadout() }
        .overlay { if DemoSupport.showsWidget { DemoWidgetPreview() } }
        .slideCover(item: $appState.tool) { $0.page }
        .onOpenURL { url in
            if url.isFileURL { appState.openedFile = url; return }
            guard let tool = AppTool(url: url) else { return }
            appState.showingShortcuts = false
            appState.tool = tool
        }
        .task {
            guard !didSetUpDemo else { return }
            didSetUpDemo = true
            await DemoSupport.seedIfNeeded(modelContext)
            #if PERF
            await PerfBench.runIfAsked(appState, modelContext)
            #endif
            collectWidgetLogs()
            if let tab = DemoSupport.startTab {
                appState.selectedTab = tab
            }
            promptCheckInIfDue()
            if let tool = DemoSupport.startTool { appState.tool = tool }
            if DemoSupport.isDemo {
                if DemoSupport.arguments.contains("-updateBanner") { updates.showDemo() }
            } else {
                await updates.checkIfStale()
            }
        }
        .modifier(RootProfileModifier())
    }

    /// Feather holds the signing certificate and the source: it re-signs and installs the new
    /// build. Without Feather, fall back to the release page.
    private func openFeather() {
        openURL(UpdateChecker.featherURL) { accepted in
            if !accepted { openURL(UpdateChecker.releasePage) }
        }
    }

    /// Journal entries made from the widget since the app was last open.
    private func collectWidgetLogs() {
        let context = modelContext
        let ids = WidgetInbox.collect(into: context)
        guard !ids.isEmpty else { return }
        appState.undo = UndoNotice(text: ids.count == 1 ? "1 aliment noté depuis le widget" : "\(ids.count) aliments notés depuis le widget") {
            QuickLog.delete(ids, in: context)
        }
    }

    /// Opens the weekly check-in once per launch when it is due.
    private func promptCheckInIfDue() {
        guard !checkInPrompted, let profile = try? modelContext.fetch(FetchDescriptor<UserProfile>()).first,
              CoachingService.isCheckInDue(profile: profile) else { return }
        checkInPrompted = true
        appState.showingCheckIn = true
    }
}

/// What depends on the profile. Apart from `RootView`: this query runs again at each save, and the root
/// would then hand every tab its views once more.
private struct RootProfileModifier: ViewModifier {
    @Query private var profiles: [UserProfile]

    func body(content: Content) -> some View {
        let isReady = profiles.first?.hasCompletedOnboarding ?? false
        content
            .modifier(OpenedBackupModifier(isReady: isReady))
            .slideCover(isPresented: Binding(get: { !isReady }, set: { _ in })) {
                OnboardingView()
            }
    }
}

private struct RootCheckIn: View {
    @Query private var profiles: [UserProfile]

    var body: some View {
        if let profile = profiles.first { CoachingCheckInView(profile: profile) }
    }
}

/// Follows the finger on its own, without working out the tabs again at each step.
private struct RootSlideReadout: View {
    @Environment(AppState.self) private var appState

    var body: some View { SlideReadoutView(readout: appState.sliding) }
}

/// Tab glyphs lowered 4 pt (8 pt transparent band on top), to sit where the reference's icons do.
private enum RootTabIcon {
    private static var cache: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage {
        if let cached = cache[name] { return cached }
        guard let base = UIImage(named: name) else { return UIImage() }
        let top: CGFloat = 8
        let size = CGSize(width: base.size.width, height: base.size.height + top)
        let padded = UIGraphicsImageRenderer(size: size).image { _ in
            base.draw(in: CGRect(origin: CGPoint(x: 0, y: top), size: base.size))
        }.withRenderingMode(.alwaysTemplate)
        cache[name] = padded
        return padded
    }
}

/// Makes the UIKit tab bar under SwiftUI's TabView `extra` pt taller: an additional bottom safe
/// area on the UITabBarController grows the bar (its items stay in the top 49 pt) and the tabs'
/// content, hence the floating search bar inset, ends that much higher.
/// Also listens for a long press on the central "+".
private struct RootTabBarExtraHeight: UIViewControllerRepresentable {
    let extra: CGFloat
    let onLongPressAdd: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(extra: extra, onLongPressAdd: onLongPressAdd)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.extra = extra
        controller.onLongPressAdd = onLongPressAdd
        controller.apply()
    }

    final class Controller: UIViewController {
        var extra: CGFloat
        var onLongPressAdd: () -> Void
        private weak var longPress: UILongPressGestureRecognizer?
        private weak var tabController: UITabBarController?

        init(extra: CGFloat, onLongPressAdd: @escaping () -> Void) {
            self.extra = extra
            self.onLongPressAdd = onLongPressAdd
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        func apply() {
            if tabController == nil {
                tabController = tabBarController ?? view.window?.rootViewController.flatMap(Self.findTabController(in:))
            }
            if let tabController, longPress == nil {
                let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
                recognizer.minimumPressDuration = 0.35
                tabController.tabBar.addGestureRecognizer(recognizer)
                longPress = recognizer
            }
            guard let tabController, tabController.additionalSafeAreaInsets.bottom != extra else { return }
            tabController.additionalSafeAreaInsets.bottom = extra
        }

        /// The "+" is the middle one of five tabs.
        @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let bar = recognizer.view else { return }
            let position = recognizer.location(in: bar).x / max(bar.bounds.width, 1)
            guard (0.4...0.6).contains(position) else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLongPressAdd()
        }

        private static func findTabController(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let found = findTabController(in: child) { return found }
            }
            return nil
        }
    }
}

/// The white rounded "+" of the central tab (drawn once, rendered in original colors).
private enum RootTabPlusImage {
    static let image: UIImage = {
        // Reference: 41 pt white disc, centre 26.5 pt below the top hairline, thin 2 pt plus,
        // 15 pt wide. 3 pt transparent band on top lowers the disc slightly.
        let disc: CGFloat = 43, top: CGFloat = 3
        let size = CGSize(width: disc, height: disc + top)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(x: 0, y: top, width: disc, height: disc).insetBy(dx: 1, dy: 1)
            UIColor(Theme.accent).setFill()
            UIBezierPath(ovalIn: rect).fill()
            let c = disc / 2, cy = top + disc / 2
            let plus = UIBezierPath()
            plus.move(to: CGPoint(x: c, y: cy - 7.5)); plus.addLine(to: CGPoint(x: c, y: cy + 7.5))
            plus.move(to: CGPoint(x: c - 7.5, y: cy)); plus.addLine(to: CGPoint(x: c + 7.5, y: cy))
            plus.lineWidth = 2
            plus.lineCapStyle = .round
            UIColor(Theme.onAccent).setStroke()
            plus.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }()
}
