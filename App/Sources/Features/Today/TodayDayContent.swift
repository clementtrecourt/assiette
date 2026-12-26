import SwiftData
import SwiftUI

/// Daily targets read from the profile, with sensible defaults when no profile exists yet.
struct TodayTargets {
    var calories: Double = 2000
    var protein: Double = 120
    var carbs: Double = 220
    var fat: Double = 70
    var fiber: Double = 30
    var water: Double = 2000

    /// Targets of `day` (weekly calorie distribution applied).
    init(profile: UserProfile?, day: Date = .now, overrides: WeekdayCalorieTargets = .current) {
        guard let profile else { return }
        let t = profile.targets(on: day, overrides: overrides)
        calories = t.calories
        protein = t.protein
        carbs = t.carbs
        fat = t.fat
        fiber = profile.fiberTarget
        water = profile.waterTargetMl
    }
}

/// Local sheet destination (adding goes through `appState.presentAdd`). The id is captured at
/// creation so it never reads a model that may have been deleted while the sheet was open.
private struct TodaySheet: Identifiable {
    enum Kind {
        case edit(JournalEntry)
        case detail(FoodItem, LogContext)
        case add(FoodItem, LogContext)
    }

    let id: String
    let kind: Kind

    static func edit(_ entry: JournalEntry) -> TodaySheet {
        TodaySheet(id: "edit-\(entry.id.uuidString)", kind: .edit(entry))
    }

    static func detail(_ item: FoodItem, _ context: LogContext) -> TodaySheet {
        TodaySheet(id: "detail-\(item.id)", kind: .detail(item, context))
    }

    static func add(_ item: FoodItem, _ context: LogContext) -> TodaySheet {
        TodaySheet(id: "add-\(item.id)", kind: .add(item, context))
    }
}

private extension View {
    /// Horizontal swipe on the pinned header: previous or next day.
    func daySwipe(_ onShift: @escaping (Int) -> Void) -> some View {
        gesture(DragGesture(minimumDistance: 30).onEnded { value in
            let dx = value.translation.width
            let dy = value.translation.height
            guard abs(dx) > 60, abs(dx) > abs(dy) * 1.5 else { return }
            onShift(dx < 0 ? 1 : -1)
        })
    }

    /// Full-bleed, separator-less List row on the app background.
    func todayListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.background)
    }

    /// Timeline List row: its background draws the vertical line through the hour pills
    /// (in the row background, so it does not move with swipe actions).
    func todayTimelineRow(top: Bool = true, bottom: Bool = true) -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(TodayTimelineLine(top: top, bottom: bottom))
    }
}

/// Pinned remaining header. Owns the "remaining ↔ consumed" toggle so tapping it re-renders
/// only the header, not the whole timeline list. Horizontal swipe changes the day.
private struct TodayPinnedHeader: View {
    let totals: NutrientValues
    let targets: TodayTargets
    let carry: Double
    let onShiftDay: (Int) -> Void
    let onShowWeek: () -> Void

    @AppStorage("today.headerShowsConsumed") private var showsConsumed = false

    var body: some View {
        // MF: page dots 10 pt under the bars, header ends 9 pt under the dots.
        VStack(spacing: 10) {
            TodayMacroHeader(totals: totals, targets: targets, showsConsumed: showsConsumed)
            modeLine
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    if CarryLabel.isShown(carry) {
                        Button(action: onShowWeek) {
                            CarryLabel(target: targets.calories, carry: carry)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.quick) { showsConsumed.toggle() }
        }
        .daySwipe(onShiftDay)
        .sensoryFeedback(.selection, trigger: showsConsumed)
    }

    /// "Restant" / "Mangé" caption + two page dots showing the current mode.
    private var modeLine: some View {
        HStack(spacing: 4) {
            dot(on: !showsConsumed)
            dot(on: showsConsumed)
        }
        .accessibilityHidden(true)
    }

    private func dot(on: Bool) -> some View {
        Capsule()
            .fill(on ? Theme.textSecondary : Theme.separatorStrong)
            .frame(width: 6, height: 6)
    }
}

/// Content of one journal day: title bar, pinned remaining header and the hourly timeline.
/// The query is built from `day` in the initializer, so a new day re-creates it.
struct TodayDayContent: View {
    let day: Date

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Environment(\.scenePhase) private var scenePhase

    @Query private var entries: [JournalEntry]
    @Query private var profiles: [UserProfile]

    @State private var sheet: TodaySheet?
    @State private var showClearDialog = false
    @State private var recipeMeal: Meal?
    @State private var recipeName = ""
    @State private var showRecipeAlert = false
    @State private var showNutrients = false
    @State private var toast: String?
    @State private var successTick = 0
    @State private var impactTick = 0
    @State private var plan = PlanStore.shared
    @State private var didRunDemoSheet = false
    @State private var showDatePicker = false
    @State private var showsEarlyHours = false
    @State private var showMore = false
    /// Action chosen in the "Plus" sheet, run once the sheet has closed (one sheet at a time).
    @State private var pendingMoreAction: TodayMoreAction?
    /// Food being dragged by its handle, the finger and the hour under it.
    @State private var drag: (id: UUID, y: CGFloat, hour: Int)?
    @State private var hourFrames = TodayHourFrames()
    /// Foods pencilled in for the rest of the day, until logged or hidden.
    @State private var ghosts: [TodayGhost] = []
    @AppStorage("today.hideSuggestions") private var hideSuggestions = false
    @AppStorage("today.hideEmptyHours") private var hideEmptyHours = false
    /// Current clock hour, refreshed at every hour change (current-hour pill).
    @State private var nowHour = Calendar.current.component(.hour, from: .now)

    /// Hour shown first by default (earlier hours appear if they have entries).
    private static let defaultFirstHour = 6

    init(day: Date) {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.adding(days: 1)
        self.day = start
        _entries = Query(
            filter: #Predicate<JournalEntry> { entry in
                entry.day >= start && entry.day < end
            },
            sort: \JournalEntry.createdAt
        )
        _profiles = Query(sort: \UserProfile.createdAt)
    }

    private var targets: TodayTargets { TodayTargets(profile: profiles.first, day: day, overrides: overrides) }

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// Estimated calories when the day is special.
    private var specialKcal: Int? { plan.plan.specialDays[EngineDayKey.string(day)] }

    private var currentHour: Int? { isToday ? nowHour : nil }

    private func firstHour(_ buckets: TodayHourBuckets) -> Int {
        if showsEarlyHours { return 0 }
        var first = Self.defaultFirstHour
        if let earliest = buckets.earliestHour { first = min(first, earliest) }
        if let currentHour { first = min(first, currentHour) }
        return first
    }

    var body: some View {
        // Computed once per evaluation and passed down (NutrientValues decoding is memoized
        // in Core, so each entry's JSON is decoded at most once overall).
        let totals = NutrientValues.sum(entries.map(\.nutrients))
        let buckets = TodayHourBuckets(entries: entries)
        let targets = self.targets

        ScrollViewReader { proxy in
            timeline(buckets: buckets)
                .task(id: day) {
                    // Let the List lay out its rows before scrolling.
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled else { return }
                    scrollToInitialHour(proxy)
                }
                .onChange(of: appState.keypad?.id) { _, id in
                    guard let entry = entries.first(where: { Self.keypadID($0) == id }) else { return }
                    let target = entry.persistentModelID
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        withAnimation(.quick) { proxy.scrollTo(target, anchor: .center) }
                    }
                }
        }
        .overlay { dragLabel }
        .safeAreaInset(edge: .top, spacing: 0) {
            pinnedTop(totals: totals, targets: targets)
        }
        .overlay(alignment: .bottom) {
            toastView
        }
        .navigationDestination(isPresented: $showNutrients) {
            DashboardNutrientsView(totals: totals, targets: DashboardTargets(profile: profiles.first, day: day, overrides: overrides),
                                   entryCount: entries.count, day: day)
        }
        .slideCover(item: $sheet) { destination in
            sheetContent(destination)
        }
        .sheet(isPresented: $showDatePicker) {
            TodayDatePickerSheet()
        }
        .sheet(isPresented: $showMore, onDismiss: runPendingMoreAction) {
            TodayMoreSheet(isToday: isToday, hasEntries: !entries.isEmpty, isSpecial: specialKcal != nil, meals: mealsPresent) { action in
                pendingMoreAction = action
                showMore = false
            }
        }
        .confirmationDialog(
            "Supprimer tous les aliments de ce jour ?",
            isPresented: $showClearDialog,
            titleVisibility: .visible
        ) {
            Button("Tout supprimer", role: .destructive) { clearDay() }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Enregistrer comme recette", isPresented: $showRecipeAlert) {
            TextField("Nom de la recette", text: $recipeName)
            Button("Annuler", role: .cancel) { recipeMeal = nil }
            Button("Enregistrer") {
                saveRecipe(meal: recipeMeal, name: recipeName)
                recipeMeal = nil
            }
        } message: {
            Text("Les aliments seront regroupés en une recette réutilisable dans « Mes aliments ».")
        }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.quick) { toast = nil }
        }
        .task {
            await trackCurrentHour()
        }
        .task(id: "\(day.timeIntervalSince1970)|\(nowHour)|\(hideSuggestions)|\(scenePhase == .active)") {
            refreshGhosts()
        }
        .task {
            await presentDemoSheetIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshNowHour() }
        }
        .onChange(of: day) { _, _ in
            showsEarlyHours = false
        }
        .sensoryFeedback(.success, trigger: successTick)
        .sensoryFeedback(.impact(weight: .light), trigger: impactTick)
    }

    // MARK: - Layout pieces

    /// Title bar + pinned header; the background extends under the status bar so the
    /// scrolling timeline never shows through.
    private func pinnedTop(totals: NutrientValues, targets: TodayTargets) -> some View {
        VStack(spacing: 0) {
            TodayTitleBar(day: day,
                          onShiftDay: shiftDay,
                          onPickDate: { showDatePicker = true },
                          onToday: goToToday) {
                moreMenu
            }
            // MF (aligned pair): round buttons centred 24 pt under the status bar.
            .padding(.top, 4)
            if let specialKcal {
                SpecialDayBanner(day: day, kcal: specialKcal) { setSpecial($0) }
                    .daySwipe(shiftDay)
            } else {
                TodayPinnedHeader(totals: totals, targets: targets, carry: overrides.carry(on: day), onShiftDay: shiftDay,
                                  onShowWeek: { appState.tool = .week })
            }
            TodayHairline()
        }
        .background(Theme.raised.ignoresSafeArea(edges: .top))
    }

    private func timeline(buckets: TodayHourBuckets) -> some View {
        let first = firstHour(buckets)
        let current = currentHour
        return List {
            if first > 0 {
                TodayEarlyHoursRow(firstHour: first) {
                    withAnimation(.quick) { showsEarlyHours = true }
                }
                .todayListRow()
            }
            let hours = (first..<24).filter { hour in
                !hideEmptyHours || hour == current || !buckets.entries(at: hour).isEmpty || !ghosts(at: hour).isEmpty
            }
            ForEach(hours, id: \.self) { hour in
                let hourEntries = buckets.entries(at: hour)
                TodayHourRow(hour: hour,
                             isNow: hour == current,
                             totals: hourEntries.isEmpty ? nil : buckets.totalsByHour[hour],
                             isTarget: drag?.hour == hour) {
                    add(at: hour)
                }
                .background {
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { hourFrames.set(geo.frame(in: .global).minY, for: hour) }
                            .onChange(of: geo.frame(in: .global).minY) { _, top in hourFrames.set(top, for: hour) }
                            .onDisappear { hourFrames.set(nil, for: hour) }
                    }
                }
                .background(TodayTimelineLine(top: hour != hours.first, bottom: hour != hours.last || !hourEntries.isEmpty || !ghosts(at: hour).isEmpty))
                .todayListRow()
                .id(Self.hourID(hour))
                ForEach(hourEntries, id: \.persistentModelID) { entry in
                    entryRow(entry)
                }
                ForEach(ghosts(at: hour)) { ghost in
                    ghostRow(ghost)
                }
            }
            nutrientsRow
            AttributionFooter(includeOpenFoodFacts: entries.contains { $0.sourceRaw == FoodSource.openFoodFacts.rawValue })
                .padding(.top, 12)
                .todayListRow()
            Color.clear
                .frame(height: 12)
                .todayListRow()
                .accessibilityHidden(true)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .themedBackground()
    }

    private static func hourID(_ hour: Int) -> String { "today-hour-\(hour)" }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast)
                .font(Theme.font(14, .medium, relativeTo: .subheadline))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.raised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Theme.separatorStrong, lineWidth: 1)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { withAnimation(.quick) { self.toast = nil } }
        }
    }

    @ViewBuilder
    private func sheetContent(_ destination: TodaySheet) -> some View {
        switch destination.kind {
        case .edit(let entry):
            AddEntrySheet(editing: entry)
        case .detail(let item, let context):
            NavigationStack {
                FoodDetailView(item: item, context: context)
            }
        case .add(let item, let context):
            AddEntrySheet(item: item, context: context)
        }
    }

    // MARK: - Suggestions

    private func refreshGhosts() {
        guard isToday, !hideSuggestions else { ghosts = []; return }
        let start = day.adding(days: -30)
        let past = (try? modelContext.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))) ?? []
        ghosts = TodayGhost.make(from: past, now: .now)
    }

    /// A ghost leaves once its food is in the journal around its hour.
    private func ghosts(at hour: Int) -> [TodayGhost] {
        guard isToday, specialKcal == nil else { return [] }
        return ghosts.filter { ghost in
            ghost.hour == hour && !entries.contains {
                $0.ref == ghost.item.ref && $0.sourceRaw == ghost.item.source.rawValue
                    && abs(Calendar.current.component(.hour, from: $0.createdAt) - hour) <= 2
            }
        }
    }

    private func ghostRow(_ ghost: TodayGhost) -> some View {
        let calories = NutrientValues.sum(entries.map(\.nutrients)).calories
        return TodayGhostCard(ghost: ghost)
            .slideQuantity(axis: .horizontal, food: ghost.item, current: nil, usual: ghost.grams, magnets: ghost.quantities,
                           left: targets.calories - calories,
                           onTap: { confirm(ghost, grams: ghost.grams) },
                           onCommit: { confirm(ghost, grams: $0) },
                           onHold: nil)
            .accessibilityLabel("Suggestion : \(ghost.item.name), \(Formatters.number(ghost.grams, maxFractionDigits: 0)) \(ghost.item.unitSymbol)")
            .accessibilityHint("Noter à \(TodayTimeFormat.hour(ghost.hour))")
            .padding(.leading, TodayTimelineMetrics.leading)
            .padding(.trailing, TodayTimelineMetrics.cardTrailing)
            .padding(.bottom, 6)
            .todayTimelineRow()
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                    withAnimation(.quick) { ghosts.removeAll { $0.id == ghost.id } }
                } label: {
                    Label("Masquer", systemImage: "eye.slash")
                }
                .tint(Theme.textQuaternary)
            }
    }

    private func confirm(_ ghost: TodayGhost, grams: Double) {
        var place = LogContext.slot(day: day, hour: ghost.hour)
        if ghost.hour == currentHour { place.time = nil }
        let context = modelContext
        withAnimation(.quick) {
            let id = QuickLog.add(ghost.item, grams: grams, at: place, in: context)
            appState.undo = UndoNotice(text: QuickLog.summary(ghost.item, grams: grams)) { QuickLog.delete([id], in: context) }
        }
    }

    // MARK: - Entry rows

    private func entryRow(_ entry: JournalEntry) -> some View {
        Button {
            sheet = .edit(entry)
        } label: {
            TodayEntryCard(entry: entry)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            TodayEntryControls(entry: entry, isEditing: appState.keypad?.id == Self.keypadID(entry),
                               onQuantity: { editQuantity(entry) },
                               onSlide: { slideQuantity(entry, to: $0) },
                               left: targets.calories - NutrientValues.sum(entries.map(\.nutrients)).calories,
                               onDrag: { dragged(entry, to: $0) })
        }
        .opacity(drag?.id == entry.id ? 0.4 : 1)
        .contentShape(.contextMenuPreview,
                      RoundedRectangle(cornerRadius: TodayTimelineMetrics.cardRadius, style: .continuous))
        .contextMenu {
            entryContextMenu(entry)
        }
        .padding(.leading, TodayTimelineMetrics.leading)
        .padding(.trailing, TodayTimelineMetrics.cardTrailing)
        .padding(.bottom, 6)
        .todayTimelineRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                delete(entry)
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
            .tint(.red)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                duplicate(entry)
            } label: {
                Label("Dupliquer", systemImage: "plus.square.on.square")
            }
            // Not Theme.accent: the system draws the swipe label in white.
            .tint(Theme.textTertiary)
        }
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: JournalEntry) -> some View {
        Button {
            sheet = .edit(entry)
        } label: {
            Label("Modifier", systemImage: "pencil")
        }
        Button {
            duplicate(entry)
        } label: {
            Label("Dupliquer", systemImage: "plus.square.on.square")
        }
        if !isToday {
            Button {
                copyToToday(entry)
            } label: {
                Label("Copier vers aujourd'hui", systemImage: "calendar.badge.plus")
            }
        }
        Menu {
            let entryHour = Calendar.current.component(.hour, from: entry.createdAt)
            ForEach(0..<24, id: \.self) { hour in
                if hour != entryHour {
                    Button(TodayTimeFormat.hour(hour)) {
                        move(entry, toHour: hour)
                    }
                }
            }
        } label: {
            Label("Changer l'heure", systemImage: "clock.arrow.circlepath")
        }
        Divider()
        Button(role: .destructive) {
            delete(entry)
        } label: {
            Label("Supprimer", systemImage: "trash")
        }
    }

    // MARK: - Below the timeline

    private var nutrientsRow: some View {
        Button {
            showNutrients = true
        } label: {
            TodayNutrientsLinkLabel()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .todayListRow()
    }

    // MARK: - "…" day menu

    private var mealsPresent: [Meal] {
        Meal.allCases.filter { meal in entries.contains { $0.mealRaw == meal.rawValue } }
    }

    private var moreMenu: some View {
        Button {
            showMore = true
        } label: {
            RoundIcon(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Options du jour")
    }

    private func runPendingMoreAction() {
        guard let action = pendingMoreAction else { return }
        pendingMoreAction = nil
        switch action {
        case .nutrients: showNutrients = true
        case .special: toggleSpecial()
        case .copy(let meal): copyFromPreviousDay(meal: meal)
        case .recipe(let meal): askRecipe(meal: meal)
        case .clear: showClearDialog = true
        }
    }

    // MARK: - Special day

    private func setSpecial(_ kcal: Int?) {
        guard let profile = profiles.first else { return }
        SpecialDays.set(kcal, on: day, profile: profile)
    }

    private func toggleSpecial() {
        let before = specialKcal
        withAnimation(.quick) {
            setSpecial(before == nil ? EngineSpecialDay.defaultKcal : nil)
            appState.undo = UndoNotice(text: before == nil ? "Journée spéciale" : "Journée comptée à nouveau") { setSpecial(before) }
        }
        successTick += 1
    }

    // MARK: - Day navigation & clock

    private func goToToday() {
        let today = Date.now.startOfDay
        guard today != appState.selectedDay else { return }
        withAnimation(.quick) {
            appState.selectedDay = today
        }
    }

    private func shiftDay(_ delta: Int) {
        withAnimation(.quick) {
            appState.selectedDay = day.adding(days: delta).startOfDay
        }
    }

    private func refreshNowHour() {
        let hour = Calendar.current.component(.hour, from: .now)
        if hour != nowHour { nowHour = hour }
    }

    /// Keeps `nowHour` in sync with the clock: wakes up just after each hour change.
    private func trackCurrentHour() async {
        let calendar = Calendar.current
        while !Task.isCancelled {
            refreshNowHour()
            let now = Date.now
            let next = calendar.nextDate(after: now,
                                         matching: DateComponents(minute: 0, second: 0),
                                         matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
            let delay = max(next.timeIntervalSince(now), 1) + 0.5
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    /// Today: the current hour (one hour of context above it); another day: its first entry.
    private func scrollToInitialHour(_ proxy: ScrollViewProxy) {
        let buckets = TodayHourBuckets(entries: entries)
        let first = firstHour(buckets)
        let target: Int
        if let currentHour {
            target = max(first, currentHour - 1)
        } else {
            target = max(first, buckets.earliestHour ?? first)
        }
        proxy.scrollTo(Self.hourID(target), anchor: .top)
    }

    // MARK: - Actions

    /// "+" of an hour slot. The current hour of today logs "now" (time nil) so the food lands
    /// after what is already logged in that hour; other slots log at hh:00.
    private func add(at hour: Int) {
        var context = LogContext.slot(day: day, hour: hour)
        if hour == currentHour {
            context.time = nil
        }
        appState.presentAdd(.search, context: context)
    }

    /// `date`'s time of day (h, min, s) on `targetDay`.
    private func sameTime(of date: Date, on targetDay: Date, hour: Int? = nil) -> Date {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let start = calendar.startOfDay(for: targetDay)
        let h = hour ?? parts.hour ?? 0
        let m = parts.minute ?? 0
        let s = parts.second ?? 0
        return calendar.date(bySettingHour: h, minute: m, second: s, of: start)
            ?? start.addingTimeInterval(TimeInterval(h * 3600 + m * 60 + s))
    }

    private static func keypadID(_ entry: JournalEntry) -> String { "entry:\(entry.id.uuidString)" }

    /// Quantity corrected in place, applied while typing.
    private func editQuantity(_ entry: JournalEntry) {
        let before = entry.grams, id = entry.id, context = modelContext
        appState.undo = nil
        var session = KeypadSession.grams(id: Self.keypadID(entry), name: entry.name, unit: entry.isLiquid ? "ml" : "g",
                                          usual: before, current: before) { grams in
            QuickLog.setGrams(grams ?? before, of: id, in: context)
        }
        session.onLeave = { offerQuantityBack(id, before: before) }
        appState.openKeypad(session)
    }

    private func slideQuantity(_ entry: JournalEntry, to grams: Double) {
        let before = entry.grams, id = entry.id
        QuickLog.setGrams(grams, of: id, in: modelContext)
        offerQuantityBack(id, before: before)
    }

    private func offerQuantityBack(_ id: UUID, before: Double) {
        let context = modelContext
        guard let entry = QuickLog.entry(id, in: context), entry.grams != before else { return }
        withAnimation(.quick) {
            appState.undo = UndoNotice(text: QuickLog.summary(entry.item, grams: entry.grams)) {
                QuickLog.setGrams(before, of: id, in: context)
            }
        }
    }

    private func dragged(_ entry: JournalEntry, to y: CGFloat?) {
        if let y {
            guard let hour = hourFrames.hour(at: y) else { return }
            if hour != drag?.hour { UISelectionFeedbackGenerator().selectionChanged() }
            drag = (entry.id, y, hour)
        } else {
            let hour = drag?.hour
            drag = nil
            if let hour, hour != Calendar.current.component(.hour, from: entry.createdAt) { move(entry, toHour: hour) }
        }
    }

    /// Hour under the finger, just above it.
    @ViewBuilder
    private var dragLabel: some View {
        if let drag {
            GeometryReader { geo in
                Text(TodayTimeFormat.hour(drag.hour))
                    .font(Theme.font(18, .bold, relativeTo: .headline))
                    .monospacedDigit()
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Theme.accent, in: Capsule())
                    .position(x: geo.size.width / 2, y: drag.y - geo.frame(in: .global).minY - 44)
            }
            .allowsHitTesting(false)
        }
    }

    private func delete(_ entry: JournalEntry) {
        appState.closeKeypad()
        withAnimation { appState.undo = QuickLog.remove(entry, in: modelContext) }
        impactTick += 1
    }

    /// Copy right after the original, in the same hour.
    private func duplicate(_ entry: JournalEntry) {
        let time = sameTime(of: entry.createdAt, on: day).addingTimeInterval(1)
        let copy = JournalEntry(item: entry.item, grams: entry.grams, day: day, meal: entry.meal, at: time)
        let id = copy.id, context = modelContext
        withAnimation {
            context.insert(copy)
            try? context.save()
            appState.undo = UndoNotice(text: "\(entry.name) dupliqué") { QuickLog.delete([id], in: context) }
        }
        successTick += 1
    }

    private func copyToToday(_ entry: JournalEntry) {
        let copy = JournalEntry(item: entry.item, grams: entry.grams, day: Date.now.startOfDay,
                                meal: Meal.suggested(), at: nil)
        let id = copy.id, context = modelContext
        context.insert(copy)
        try? context.save()
        successTick += 1
        withAnimation(.quick) {
            appState.undo = UndoNotice(text: "\(entry.name) ajouté à aujourd'hui") { QuickLog.delete([id], in: context) }
        }
    }

    /// Moves an entry to another hour of its day (keeps the minutes); the meal follows the time.
    private func move(_ entry: JournalEntry, toHour hour: Int) {
        let time = sameTime(of: entry.createdAt, on: entry.day, hour: hour)
        let before = (time: entry.createdAt, meal: entry.meal), id = entry.id, context = modelContext
        withAnimation {
            entry.createdAt = time
            entry.meal = Meal.suggested(for: time)
            try? context.save()
            appState.undo = UndoNotice(text: "\(entry.name) à \(TodayTimeFormat.hour(hour))") {
                guard let entry = QuickLog.entry(id, in: context) else { return }
                entry.createdAt = before.time
                entry.meal = before.meal
                try? context.save()
            }
        }
        impactTick += 1
    }

    private func clearDay() {
        appState.closeKeypad()
        withAnimation {
            let undos = entries.map { QuickLog.remove($0, in: modelContext) }
            appState.undo = UndoNotice(text: "Journée vidée") { undos.forEach { $0.action() } }
        }
        impactTick += 1
    }

    private func copyFromPreviousDay(meal: Meal?) {
        let start = day.adding(days: -1).startOfDay
        let end = day
        let descriptor = FetchDescriptor<JournalEntry>(
            predicate: #Predicate<JournalEntry> { entry in
                entry.day >= start && entry.day < end
            },
            sortBy: [SortDescriptor(\JournalEntry.createdAt)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let previous = meal.map { target in all.filter { $0.mealRaw == target.rawValue } } ?? all
        guard !previous.isEmpty else {
            if let meal {
                showToast("Aucun aliment pour « \(meal.label) » la veille")
            } else {
                showToast("Aucun aliment la veille")
            }
            return
        }
        let context = modelContext
        // Same time of day as the day before, so the copy lands in the same hour.
        let copies = previous.map {
            JournalEntry(item: $0.item, grams: $0.grams, day: day, meal: $0.meal, at: sameTime(of: $0.createdAt, on: day))
        }
        let ids = copies.map(\.id)
        withAnimation {
            copies.forEach(context.insert)
            try? context.save()
            appState.undo = UndoNotice(text: ids.count == 1 ? "1 aliment copié" : "\(ids.count) aliments copiés") {
                QuickLog.delete(ids, in: context)
            }
        }
        successTick += 1
    }

    private func defaultRecipeName(meal: Meal?) -> String {
        let label = meal?.label ?? "Journée"
        return "\(label) du \(Formatters.shortDate(day))"
    }

    private func askRecipe(meal: Meal?) {
        recipeMeal = meal
        recipeName = defaultRecipeName(meal: meal)
        showRecipeAlert = true
    }

    private func saveRecipe(meal: Meal?, name: String) {
        let selected = meal.map { target in entries.filter { $0.mealRaw == target.rawValue } } ?? entries
        let ingredients = selected.map {
            RecipeIngredient(name: $0.name, grams: $0.grams, per100: $0.per100)
        }
        let totalGrams = ingredients.reduce(0) { $0 + $1.grams }
        guard !ingredients.isEmpty, totalGrams > 0 else { return }
        let sum = NutrientValues.sum(selected.map(\.nutrients))
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? defaultRecipeName(meal: meal) : trimmed

        let recipe = CustomFood(name: finalName, per100: sum.scaled(by: 100 / totalGrams))
        recipe.ingredients = ingredients
        recipe.totalGrams = totalGrams
        recipe.servingGrams = totalGrams
        recipe.servingLabel = "1 portion"
        modelContext.insert(recipe)
        try? modelContext.save()
        successTick += 1
        showToast("Recette « \(finalName) » enregistrée")
    }

    private func showToast(_ message: String) {
        withAnimation(.quick) { toast = message }
    }

    // MARK: - CI demo mode

    /// Presents the sheet requested with `-startSheet` once, for CI screenshots.
    private func presentDemoSheetIfNeeded() async {
        guard !didRunDemoSheet else { return }
        didRunDemoSheet = true
        if DemoSupport.keypad == "entry" {
            try? await Task.sleep(for: .seconds(2))
            if let entry = entries.first { editQuantity(entry) }
        }
        guard let name = DemoSupport.startSheet else { return }
        try? await Task.sleep(for: .milliseconds(500))
        let context = LogContext(day: appState.selectedDay, meal: Meal.suggested())
        switch name {
        case "search": appState.presentAdd(.search, context: context)
        case "scan": appState.presentAdd(.scan, context: context)
        case "quickadd": appState.presentAdd(.quick, context: context)
        case "addflow-entry": appState.presentAdd(.search, context: context)
        case "detail": sheet = .detail(DemoSupport.sampleItem, context)
        case "more": showMore = true
        case "add": sheet = .add(DemoSupport.sampleItem, context)
        default: break
        }
    }
}
