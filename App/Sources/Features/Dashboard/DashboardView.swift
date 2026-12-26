import SwiftData
import SwiftUI

// CONTRACT (used by RootView): DashboardView() — the "Accueil" tab root (owns its NavigationStack).

/// "Accueil" tab: calorie ring, G/P/L bars, then Tendances, Nutrition du jour, Mesures and
/// Régularité cards. The floating search bar is added below by RootView.
struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @State private var path: [DashboardRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            DashboardContent(today: appState.today)
                .id(appState.today)
                .navigationTitle("Accueil")
                .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: path.isEmpty) { _, isEmpty in
            // Detail screens hide the floating search bar (RootView), as on the reference.
            appState.dashboardDetailShown = !isEmpty
        }
        .task {
            if let route = DemoSupport.startRoute, path.isEmpty {
                try? await Task.sleep(for: .seconds(1.5)) // let the demo data and snapshot settle
                path = [route]
            }
        }
    }
}

/// Queries of `today`, summed up in one `DashboardDigest`. The journal query is built in `init` so only
/// the last 30 days are fetched (today's totals + the regularity grid).
private struct DashboardContent: View {
    let today: Date

    @Query private var profiles: [UserProfile]
    @Query private var recentEntries: [JournalEntry]
    @Query(DashboardContent.latestWeights) private var weights: [WeightEntry]
    @Query(sort: \CoachingCheckIn.date) private var checkIns: [CoachingCheckIn]
    @Environment(\.weekdayCalorieTargets) private var overrides
    @AppStorage(HealthImport.lastSyncKey) private var healthSync = 0.0
    @State private var coaching = CoachingStore.shared

    /// Enough for the 30-day grid with two weigh-ins a day; the engine reads the whole history.
    private static var latestWeights: FetchDescriptor<WeightEntry> {
        var descriptor = FetchDescriptor<WeightEntry>(sortBy: [SortDescriptor(\WeightEntry.date, order: .reverse)])
        descriptor.fetchLimit = 60
        return descriptor
    }

    init(today: Date) {
        self.today = today
        let start = today.adding(days: -(DashboardDigest.regularityDays - 1)).startOfDay
        _recentEntries = Query(filter: #Predicate<JournalEntry> { entry in
            entry.day >= start
        })
    }

    var body: some View {
        let digest = DashboardDigest(today: today, profile: profiles.first, entries: recentEntries, weights: weights.reversed(),
                                     checkIns: checkIns, overrides: overrides, snapshot: coaching.snapshot)
        DashboardPage(digest: digest, entries: recentEntries)
            .task(id: "\(digest.engineKey)|\(checkIns.count)|\(healthSync)") { coaching.refresh() }
    }
}

private struct DashboardPage: View {
    let digest: DashboardDigest
    let entries: [JournalEntry]

    @Environment(AppState.self) private var appState
    @AppStorage("dashboard.showRemaining") private var showRemaining = true
    @AppStorage("dashboard.balanceExpenditure") private var balanceAgainstExpenditure = true
    /// Page of the header carousel (0 ring, 1 week, 2 energy balance).
    @State private var heroPage: Int? = 0
    @State private var weekSelection = Date.now.startOfDay
    @State private var showingAddWeight = false
    /// Opening animation of the ring and the trend cards (replayed each time Accueil shows,
    /// except when coming back from a detail screen).
    @State private var revealed = false
    @State private var returningFromDetail = false
    @State private var lastOpening = Date.distantPast
    @Environment(\.scenePhase) private var scenePhase

    private var today: Date { digest.today }
    private var profile: UserProfile? { digest.profile }
    private var snapshot: CoachingSnapshot { digest.snapshot }
    private var weights: [WeightEntry] { digest.weights }

    var body: some View {
        ScrollViewReader { proxy in
            page.onKeypadChange { id in
                guard let id else { return }
                Task { @MainActor in
                    // Once the keypad has taken its place.
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.quick) { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    // Spacing measured on the reference: title → ring 18 pt, arc end → macro
                    // labels ≈ 26 pt, values → toggle 33 pt, toggle → end of the header 15 pt.
                    // Carousel of three pages (reference: Daily Nutrition, Weekly Nutrition,
                    // Energy Balance), swiped horizontally; the toggle under it follows the page.
                    VStack(spacing: 0) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 0) {
                                dailyPage
                                    .padding(.horizontal, 16)
                                    .containerRelativeFrame(.horizontal)
                                    .id(0)
                                weekPage
                                    .padding(.horizontal, 16)
                                    .containerRelativeFrame(.horizontal)
                                    .id(1)
                                balancePage
                                    .padding(.horizontal, 16)
                                    .containerRelativeFrame(.horizontal)
                                    .id(2)
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $heroPage)
                        Group {
                            if (heroPage ?? 0) == 2 {
                                DashboardPageToggle(first: "Dépense", second: "Objectif",
                                                    secondSelected: Binding(get: { !balanceAgainstExpenditure },
                                                                            set: { balanceAgainstExpenditure = !$0 }))
                            } else {
                                DashboardModePicker(showRemaining: $showRemaining)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        // Reference: the week outline (tallest page, its bottom edge inside the
                        // page) ends ~18 pt above the 40 pt toggle (same centre as the old 44 pt).
                        .padding(.top, 13)
                    }
                    .padding(.horizontal, -16)
                    // Aligned pair: page title caps 32 pt under the ACCUEIL caps; the toggle and
                    // the end of the raised panel stay where they were.
                    .padding(.top, 12)
                    .padding(.bottom, 15)
                }
                .padding(.horizontal, 16)
                .background(Theme.raised.ignoresSafeArea(edges: .top))
                .padding(.horizontal, -16)

                DashboardPageDots(count: 3, current: heroPage ?? 0)
                    .frame(maxWidth: .infinity)
                    // MF: dots 17-18 pt under the raised panel.
                    .padding(.top, 18)
                DashboardLogger(entries: entries, weights: weights, pastKcal: digest.pastKcal,
                                left: digest.targets.calories - max(digest.totals.calories, digest.specialKcal ?? 0))
                    .padding(.top, 16)
                // Below the first screen: built when scrolled to. The foods above stay out of it, they
                // remember what was logged.
                LazyVStack(alignment: .leading, spacing: 28) {
                    trendsSection
                    nutritionSection
                    DashboardTools()
                    measuresSection
                    regularitySection
                }
                // Dots 4 pt lower: heading kept in place (cap 26 pt under the dots).
                .padding(.top, 16)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            // Status bar strip in the header color (ShapeStyle backgrounds fill the safe area).
            Color.clear.frame(height: 0).background(Theme.raised)
        }
        .navigationDestination(for: DashboardRoute.self) { route in
            destination(route)
                .onAppear { returningFromDetail = true }
        }
        .sheet(isPresented: $showingAddWeight) {
            ProgressAddWeightSheet(initialKg: weights.last?.kg ?? profile?.weightKg)
        }
        .onAppear {
            if returningFromDetail {
                returningFromDetail = false
            } else {
                playOpening()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && appState.selectedTab == .progress && !appState.dashboardDetailShown {
                playOpening()
            }
        }
        .task {
            // CI screenshots: -heroPage 1|2 scrolls the header carousel once laid out.
            guard let page = DemoSupport.heroPage else { return }
            try? await Task.sleep(for: .seconds(1))
            withAnimation(.none) { heroPage = page }
        }
        .sensoryFeedback(.selection, trigger: showRemaining)
    }

    // MARK: Carousel pages

    private var dailyPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(digest.specialKcal == nil ? "Nutrition du jour" : "Journée spéciale")
                .font(Theme.title)
            DashboardHero(consumed: digest.totals.calories, target: digest.targets.calories, carry: digest.carry,
                          showRemaining: showRemaining, estimate: digest.specialKcal.flatMap { $0 > 0 ? $0 : nil }, revealed: revealed)
                .padding(.top, 16)
                .contentShape(Rectangle())
                .onTapGesture { appState.tool = .week }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Ouvre le détail de la semaine")
            DashboardMacroBars(totals: digest.totals, targets: digest.targets, showRemaining: showRemaining)
                .padding(.horizontal, 4)
                .padding(.top, -7)
        }
    }

    private var weekPage: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Nutrition de la semaine")
                .font(Theme.title)
            DashboardWeekPage(days: digest.week, showRemaining: showRemaining, selected: $weekSelection)
        }
    }

    private var balancePage: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Bilan énergétique")
                .font(Theme.title)
            DashboardBalancePage(days: digest.balance, againstExpenditure: balanceAgainstExpenditure)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("ACCUEIL")
                .font(Theme.screenTitle())
                .tracking(Theme.screenTitleTracking)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Menu {
                Picker("Affichage", selection: $showRemaining) {
                    Text("Mangé").tag(false)
                    Text("Restant").tag(true)
                }
                Button("Raccourcis", systemImage: "plus.circle") { appState.showingShortcuts = true }
            } label: {
                Image("Glyph-reglage")
                    .frame(width: 40, height: 40)
                    .background(Theme.raised2, in: Circle())
            }
            .accessibilityLabel("Affichage de la nutrition")
        }
        .padding(.top, 4)
        .padding(.bottom, 4)

    }

    // MARK: Tendances

    private var trendsSection: some View {
        let lastWeek = Array(snapshot.last(7))
        let expenditures = lastWeek.map(\.expenditure)
        let trend = lastWeek.compactMap(\.smoothedTrendKg)
        // MF: days after the last weigh-in (trend carried forward) end the line as squares.
        let weighed = digest.weighedDays.suffix(lastWeek.count).map { $0 }
        let lastWeighed = weighed.lastIndex(of: true) ?? -1
        let trendCarried = lastWeek.indices.compactMap { index in
            lastWeek[index].smoothedTrendKg.map { _ in index > lastWeighed }
        }
        let balance = DashboardData.balancePoints(snapshot: snapshot, count: 7, today: today,
                                                  todayIntake: digest.totals.calories)
        let averageBalance = snapshot.averageBalance(lastDays: 7)

        return VStack(alignment: .leading, spacing: 12) {
            DashboardSectionHeader(title: "Analyses et tendances")
            LazyVGrid(columns: DashboardGrid.columns, spacing: DashboardGrid.spacing) {
                NavigationLink(value: DashboardRoute.expenditure) {
                    DashboardCard(title: "Dépense", subtitle: "7 derniers jours",
                                  value: DashboardFormat.kcalNumber(snapshot.isEmpty ? nil : snapshot.expenditure),
                                  unit: "kcal") {
                        DashboardSparkline(values: expenditures, color: Theme.expenditure,
                                           style: .markers, holding: lastWeek.map(\.isHolding),
                                           minimumSpan: 60, band: true, revealed: revealed)
                    }
                }
                NavigationLink(value: DashboardRoute.weightTrend) {
                    DashboardCard(title: "Poids tendance", subtitle: "7 derniers jours",
                                  value: snapshot.trendKg.map { Formatters.number($0, maxFractionDigits: 1) } ?? "–",
                                  unit: "kg") {
                        DashboardSparkline(values: trend, color: Theme.weight, style: .markers,
                                           holding: trendCarried, minimumSpan: 0.6, revealed: revealed)
                    }
                }
                NavigationLink(value: DashboardRoute.goal) {
                    goalCard
                }
                NavigationLink(value: DashboardRoute.energyBalance) {
                    DashboardCard(title: "Bilan énergétique", subtitle: "7 derniers jours",
                                  value: averageBalance.map { Formatters.number(abs($0), maxFractionDigits: 0) } ?? "–",
                                  unit: averageBalance.map { $0 < 0 ? "kcal déficit" : "kcal surplus" } ?? "") {
                        DashboardBalanceBars(points: balance)
                    }
                }
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }

    private var goalCard: some View {
        let goal = digest.goal
        let subtitle: String
        if let goal {
            let days = max(InsightCalendar.days(from: goal.startDate, to: today), 0)
            subtitle = days == 0 ? "aujourd'hui" : (days == 1 ? "dernier jour" : "\(days) derniers jours")
        } else if profile?.goal == .maintain {
            subtitle = "maintien"
        } else {
            subtitle = "aucun poids visé"
        }
        return DashboardCard(title: "Objectif", subtitle: subtitle,
                             value: goal.map { Formatters.number($0.fraction * 100, maxFractionDigits: 0) } ?? "–",
                             unit: goal == nil ? "" : "%") {
            DashboardMeter(fraction: goal?.fraction ?? 0, color: Theme.good)
        }
    }

    // MARK: Nutrition du jour

    private var nutritionSection: some View {
        let keys: [NutrientKey] = [.calories] + Theme.macroOrder + [.dietaryFiber, .potassium]
        return VStack(alignment: .leading, spacing: 12) {
            DashboardSectionHeader(title: "Nutrition du jour") {
                NavigationLink(value: DashboardRoute.nutrients) {
                    DashboardSeeAllLabel()
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: DashboardGrid.columns, spacing: DashboardGrid.spacing) {
                ForEach(keys, id: \.self) { key in
                    NavigationLink(value: DashboardRoute.nutrients) {
                        DashboardNutrientCard(key: key, amount: digest.totals[key],
                                              target: digest.targets.value(for: key))
                    }
                }
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }

    // MARK: Mesures

    private var measuresSection: some View {
        let lastWeighIns = weights.suffix(7).map(\.kg)
        let latest = weights.last
        return VStack(alignment: .leading, spacing: 12) {
            DashboardSectionHeader(title: "Mesures") {
                NavigationLink(value: DashboardRoute.weights) {
                    DashboardSeeAllLabel()
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: DashboardGrid.columns, spacing: DashboardGrid.spacing) {
                NavigationLink(value: DashboardRoute.weights) {
                    DashboardCard(title: "Pesées",
                                  subtitle: weights.count >= 7 ? "7 dernières" : (weights.isEmpty ? "aucune pesée" : "dernières pesées"),
                                  value: latest.map { Formatters.number($0.kg, maxFractionDigits: 1) } ?? "–",
                                  unit: latest == nil ? "" : "kg") {
                        DashboardSparkline(values: lastWeighIns, color: Theme.weight, style: .dots, minimumSpan: 0.6)
                    }
                }
                Button {
                    showingAddWeight = true
                } label: {
                    DashboardCard(title: "Nouvelle pesée",
                                  subtitle: latest.map { "dernière : \(Formatters.dayTitle($0.date).lowercased())" } ?? "à jeun, le matin",
                                  value: "Ajouter", accessory: "plus") {
                        Image(systemName: "scalemass")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.weight)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised2))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityLabel("Ajouter une pesée")
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }

    // MARK: Régularité

    private var regularitySection: some View {
        let count = DashboardDigest.regularityDays
        let weighIns = digest.weighedDays, logged = digest.loggedDays

        return VStack(alignment: .leading, spacing: 12) {
            DashboardSectionHeader(title: "Régularité")
            LazyVGrid(columns: DashboardGrid.columns, spacing: DashboardGrid.spacing) {
                NavigationLink(value: DashboardRoute.weights) {
                    DashboardCard(title: "Pesées", subtitle: "30 derniers jours",
                                  value: "\(weighIns.filter { $0 }.count)", unit: "/ \(count)",
                                  visualHeight: 48) {
                        DashboardDotGrid(filled: weighIns, color: Theme.weight)
                    }
                }
                Button {
                    appState.selectedDay = today
                    appState.selectedTab = .today
                } label: {
                    DashboardCard(title: "Journal", subtitle: "30 derniers jours",
                                  value: "\(logged.filter { $0 }.count)", unit: "/ \(count)",
                                  visualHeight: 48) {
                        DashboardDotGrid(filled: logged, color: Theme.calories)
                    }
                }
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }

    // MARK: Navigation

    @ViewBuilder
    private func destination(_ route: DashboardRoute) -> some View {
        switch route {
        case .expenditure:
            DashboardExpenditureDetail(snapshot: snapshot, today: today)
        case .weightTrend:
            DashboardWeightTrendDetail(snapshot: snapshot, targetKg: profile?.targetWeightKg, today: today)
        case .goal:
            DashboardGoalDetail(progress: digest.goal, snapshot: snapshot, latestKg: weights.last?.kg,
                                goal: profile?.goal ?? .maintain, weeklyRateKg: weeklyRateKg, today: today)
        case .energyBalance:
            DashboardEnergyBalanceDetail(snapshot: snapshot, todayIntake: digest.totals.calories, today: today,
                                         target: digest.calorieTarget)
        case .nutrients:
            DashboardNutrientsView(totals: digest.totals, targets: digest.targets, entryCount: digest.entryCount)
        case .weights:
            ProgressWeightHistoryView()
        }
    }

    /// Planned weekly change of the current goal (kg, positive).
    private var weeklyRateKg: Double {
        guard let profile, profile.goal != .maintain else { return 0 }
        return CoachingService.weeklyKg(ratePercent: profile.effectiveRatePercent,
                                        weightKg: snapshot.trendKg ?? profile.weightKg)
    }

    /// Empties the ring and the trend lines at once, then lets them fill 0.27 s later
    /// (delay measured on the reference between the page appearing and the ring starting).
    private func playOpening() {
        // Launch fires both onAppear and scene activation: play once.
        guard Date.now.timeIntervalSince(lastOpening) > 1 else { return }
        lastOpening = .now
        var reset = Transaction(animation: nil)
        reset.disablesAnimations = true
        withTransaction(reset) { revealed = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(270))
            revealed = true
        }
    }
}

// MARK: - Nutrient card

/// "Nutrition du jour" tile: meter with a target tick (the target sits at 80 % of the width),
/// % of target for energy and macros, amount + recommended zone for fibre and potassium.
private struct DashboardNutrientCard: View {
    let key: NutrientKey
    let amount: Double?
    let target: Double

    /// Width of the meter = 125 % of the target, so the tick sits at 80 %.
    private static let scale = 1.25

    private var usesZone: Bool { key == .dietaryFiber || key == .potassium }

    private var color: Color {
        switch key {
        case .dietaryFiber: Theme.good
        case .potassium: Theme.textSecondary
        default: Theme.color(for: key)
        }
    }

    var body: some View {
        let value = amount ?? 0
        let ratio = target > 0 ? value / target : 0
        let isOver = !usesZone && ratio > 1.05
        let tick = 1 / Self.scale
        let valueText: String
        let unit: String
        if usesZone {
            valueText = amount.map { Formatters.number($0, maxFractionDigits: $0 < 10 ? 1 : 0) } ?? "–"
            unit = amount == nil ? "" : key.unit
        } else {
            valueText = Formatters.number(ratio * 100, maxFractionDigits: 0)
            unit = "%"
        }
        return DashboardCard(title: key.label, subtitle: "aujourd'hui", value: valueText, unit: unit,
                             valueColor: isOver ? Theme.overTarget : Theme.textPrimary,
                             visualHeight: 22) {
            DashboardMeter(fraction: min(ratio, Self.scale) / Self.scale,
                           color: isOver ? Theme.overTarget : color,
                           tick: target > 0 ? tick : nil,
                           zoneStart: usesZone ? tick : nil)
        }
    }
}
