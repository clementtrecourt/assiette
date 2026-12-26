import SwiftData
import SwiftUI
import UIKit

/// Logging straight from Accueil: the morning weigh-in, the usual breakfast, then the foods likely
/// to be eaten now. One tap logs, a slide sets another quantity; "Annuler" takes it back.
struct DashboardLogger: View {
    private struct Row: Identifiable {
        var item: FoodItem
        var quantities: [Double]
        var id: String { item.id }
    }

    /// Food logged from here, by its quantity as just typed: the store follows a moment later.
    private struct Logged {
        var id: UUID
        var grams: Double
    }

    let digest: DashboardDigest
    /// Calories left today.
    let left: Double

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [Row] = []
    @State private var usualBreakfast: [UsualBreakfast.Food] = []
    /// Since the app came to the front, by food id.
    @State private var logged: [String: Logged] = [:]
    /// Hour the foods on screen were chosen for.
    @State private var rankedHour = 0

    /// Two rows of four fit above the search bar; the third shows after a short scroll.
    private static let tiles = 12

    /// The foods must not move while one of them is being typed. The weigh-in does not hold them:
    /// it opens with the page in the morning, when they are still those of the evening before.
    private var isTypingFood: Bool { appState.keypad.map { $0.id != WeighInCard.keypadID } ?? false }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if UsualBreakfast.isPending(isLogged: digest.hasBreakfast, now: DemoSupport.now) { breakfast }
            if !rows.isEmpty {
                Text("Vos habitudes vers \(rankedHour) h")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.bottom, -4)
                grid
            }
            if Calendar.current.component(.hour, from: DemoSupport.now) >= 16, left >= 250 { solver }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeighInCard(weights: digest.weights)
            suggestions
        }
        .onAppear { if rows.isEmpty { refresh() } }
        .onChange(of: digest.loggedDays) { _, _ in if rows.isEmpty { refresh() } }
        .onChange(of: digest.pastKcal, initial: true) { _, _ in refreshBreakfast() }
        .onChange(of: digest.totals) { _, _ in followJournal() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !isTypingFood else { return }
            logged = [:]
            refresh()
            refreshBreakfast()
        }
        .task {
            // The foods follow the clock while the app stays open, but never move under a finger.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, !isTypingFood, appState.sliding == nil, appState.undo == nil,
                      Calendar.current.component(.hour, from: DemoSupport.now) != rankedHour else { continue }
                logged = [:]
                withAnimation(.quick) { refresh() }
            }
        }
        .task {
            // CI screenshots: -keypad food types a short quantity on the first row.
            guard DemoSupport.keypad == "food" else { return }
            try? await Task.sleep(for: .seconds(2))
            guard let row = rows.first else { return }
            type(row)
            if var session = appState.keypad {
                session.digits = "14"
                appState.keypad = session
                session.onChange("14", false)
            }
        }
    }

    // MARK: Foods

    private func refresh() {
        let foods = FoodHistory(HomeStore.shared.history)
        rankedHour = Calendar.current.component(.hour, from: DemoSupport.now)
        rows = EngineSuggestions.rank(foods.logs, now: DemoSupport.now).prefix(Self.tiles).compactMap { key in
            foods.item(key).map { Row(item: $0, quantities: foods.quantities(key)) }
        }
    }

    /// Made of past days only.
    private func refreshBreakfast() {
        guard Meal.suggested(for: DemoSupport.now) == .breakfast else { return }
        usualBreakfast = UsualBreakfast.foods(from: HomeStore.shared.history, today: DemoSupport.now).filter(\.isOn)
    }

    /// Entries changed or deleted from another screen since. Not while a quantity is typed here, which
    /// is ahead of the store.
    private func followJournal() {
        guard !logged.isEmpty, !isTypingFood else { return }
        let today = HomeStore.shared.history.reversed().prefix { $0.day >= digest.today }
        logged = logged.compactMapValues { known in
            today.first { $0.id == known.id }.map { Logged(id: $0.id, grams: $0.grams) }
        }
    }

    /// Tap: the last quantity. Press and slide up or down: another one. Press and hold: keypad.
    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(rows) { row in
                tile(row).id("food:\(row.id)")
            }
        }
    }

    private func tile(_ row: Row) -> some View {
        let grams = logged[row.id]?.grams
        let usual = row.quantities.first ?? row.item.defaultGrams
        let isTyping = appState.keypad?.id == "food:\(row.id)"
        return VStack(spacing: 2) {
            FoodIconView(item: row.item, size: 32)
            Text(row.item.name)
                .font(Theme.font(12, .regular, relativeTo: .caption))
                .lineLimit(1)
            Text("\(Formatters.number(grams ?? usual, maxFractionDigits: 0)) \(row.item.unitSymbol)")
                .font(Theme.font(15, .bold, relativeTo: .body))
                .monospacedDigit()
                .foregroundStyle(grams == nil ? Theme.textPrimary : Theme.good)
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity)
        .frame(height: 88)
        .background(grams == nil ? Theme.raised : Theme.hex(0x22302A), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isTyping ? Theme.textPrimary : (grams == nil ? .clear : Theme.good), lineWidth: 1.5)
        }
        .slideQuantity(axis: .vertical, food: row.item, current: grams, usual: usual, magnets: row.quantities, left: left,
                       onTap: { tap(row, usual: usual) }, onCommit: { set(row, grams: $0) }, onHold: { type(row) })
        .accessibilityLabel("\(row.item.name), \(Formatters.number(grams ?? usual, maxFractionDigits: 0)) \(row.item.unitSymbol)\(grams == nil ? "" : ", noté")")
        .accessibilityHint(grams == nil ? "Noter" : "Retirer")
    }

    private func tap(_ row: Row, usual: Double) {
        if let known = logged[row.id] {
            appState.closeKeypad()
            QuickLog.delete([known.id], in: modelContext)
            logged[row.id] = nil
            appState.undo = nil
        } else {
            set(row, grams: usual)
        }
    }

    private func set(_ row: Row, grams: Double) {
        appState.closeKeypad()
        let id: UUID
        if let known = logged[row.id], QuickLog.entry(known.id, in: modelContext) != nil {
            id = known.id
            QuickLog.setGrams(grams, of: id, in: modelContext)
        } else {
            id = QuickLog.add(row.item, grams: grams, at: .now, in: modelContext)
        }
        logged[row.id] = Logged(id: id, grams: grams)
        notice(row, grams: grams, id: id)
    }

    private func notice(_ row: Row, grams: Double, id: UUID) {
        let context = modelContext
        withAnimation(.quick) {
            appState.undo = UndoNotice(text: QuickLog.summary(row.item, grams: grams)) {
                QuickLog.delete([id], in: context)
                logged[row.id] = nil
            }
        }
    }

    /// Another quantity: logged from the first digit, corrected by the next ones.
    private func type(_ row: Row) {
        appState.undo = nil
        // Deleted from the journal since: the digits make a new entry.
        if let known = logged[row.id], QuickLog.entry(known.id, in: modelContext) == nil { logged[row.id] = nil }
        let current = logged[row.id]?.grams
        appState.openKeypad(.grams(id: "food:\(row.id)", name: row.item.name, unit: row.item.unitSymbol,
                                   usual: row.quantities.first ?? row.item.defaultGrams, current: current) { grams in
            if let known = logged[row.id] {
                if let value = grams ?? current {
                    logged[row.id]?.grams = value
                    QuickLog.setGrams(value, of: known.id, in: modelContext)
                } else {
                    QuickLog.delete([known.id], in: modelContext)
                    logged[row.id] = nil
                }
            } else if let grams {
                logged[row.id] = Logged(id: QuickLog.add(row.item, grams: grams, at: .now, in: modelContext), grams: grams)
            }
        })
    }

    // MARK: Breakfast and dinner

    @ViewBuilder
    private var breakfast: some View {
        let foods = usualBreakfast
        if !foods.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button { appState.tool = .breakfast } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(AppTool.breakfast.title).font(Theme.headline)
                            Text(foods.map { "\($0.item.name) \(Formatters.number($0.grams, maxFractionDigits: 0))" }.joined(separator: " · "))
                                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        Text("Modifier").font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button("Noter · \(Formatters.kcal(foods.reduce(0) { $0 + $1.kcal }))") {
                    let context = modelContext
                    // Two quick taps: the second comes before this card has left the screen.
                    guard UsualBreakfast.isStillPending(in: context) else { return }
                    let ids = UsualBreakfast.log(foods, in: context)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.quick) {
                        appState.undo = UndoNotice(text: "Petit-déj noté") { QuickLog.delete(ids, in: context) }
                    }
                }
                .buttonStyle(AppButtonStyle())
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(14)
            .themedCard()
        }
    }

    private var solver: some View {
        Button { appState.tool = .solver } label: {
            HStack(spacing: 12) {
                Image(systemName: AppTool.solver.symbol).foregroundStyle(AppTool.solver.color)
                Text(AppTool.solver.title).font(Theme.headline)
                Spacer(minLength: 4)
                Text(Formatters.kcal(left)).font(Theme.callout).monospacedDigit().foregroundStyle(Theme.textSecondary)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textQuaternary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(14)
            .themedCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Morning weigh-in: the keypad opens on its own, three digits, saved on its own. The number shows
/// in the keypad (`WeighInPanel`); this card is the way back to it after "Plus tard".
struct WeighInCard: View {
    static let keypadID = "weight"
    private static let skippedKey = "weighIn.skippedDay"

    /// Latest ones, oldest first.
    let weights: [ProgressChartPoint]
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WeighInCard.skippedKey) private var skippedDay = ""

    private var today: String { EngineDayKey.string(.now) }
    private var isTyping: Bool { appState.keypad?.id == Self.keypadID }

    /// Only for someone who weighs in regularly, in the morning, until today's weight is known
    /// (typed here or read from Apple Health).
    static func isDue(_ weights: [ProgressChartPoint], now: Date) -> Bool {
        guard (4..<11).contains(Calendar.current.component(.hour, from: now)) else { return false }
        let recent = weights.filter { $0.date >= now.startOfDay.adding(days: -14) }
        return recent.count >= 3 && !recent.contains { Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    var body: some View {
        // Saved a moment ago: the store does not know it yet.
        let isDue = !appState.hasJustWeighedIn && Self.isDue(weights, now: DemoSupport.now)
        // A stack, not a Group: the handlers below must live while there is no card to show.
        VStack(spacing: 0) {
            if isDue, !isTyping { card }
        }
        .onAppear { openIfNeeded(isDue) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { openIfNeeded(isDue) } }
        .onChange(of: isDue) { _, due in
            // Due after the page appeared: data still loading, or a new day with the app left open.
            if due { openIfNeeded(true) }
            // Weight arrived from Apple Health while the keypad was waiting.
            if !due, isTyping { appState.closeKeypad() }
        }
    }

    private var card: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Text("Votre poids ce matin").font(Theme.headline)
                Spacer(minLength: 4)
                Text("Noter").font(Theme.callout).foregroundStyle(Theme.textSecondary)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textQuaternary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(14)
            .themedCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 10)
    }

    private func openIfNeeded(_ isDue: Bool) {
        guard isDue, skippedDay != today, appState.keypad == nil, appState.selectedTab == .progress,
              appState.tool == nil, appState.addFlow == nil else { return }
        open()
    }

    private func open() {
        guard !isTyping, let last = weights.last?.value else { return }
        appState.openKeypad(KeypadSession(id: Self.keypadID, maxDigits: 5, closeTitle: "Plus tard",
                                          panel: { AnyView(WeighInPanel(digits: $0, last: last)) }, onChange: { _, _ in },
                                          onClose: { skippedDay = today }))
    }
}

/// The weight being typed, right above the keys.
struct WeighInPanel: View {
    let digits: String
    let last: Double
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let reading = EngineTyping.weight(digits, last: last)
        let text = reading?.text ?? "\(Int(last / 10))–,––"
        VStack(spacing: 4) {
            Text("Votre poids ce matin").font(Theme.callout).foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                        Text(String(character)).foregroundStyle(character == "–" ? Theme.textQuaternary : Theme.textPrimary)
                    }
                }
                .font(Theme.font(38, .bold, relativeTo: .largeTitle))
                Text("kg").font(Theme.title).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reading?.kg.map { "\(Formatters.number($0, maxFractionDigits: 2)) kilos" } ?? "Poids à saisir")
            if reading?.needsConfirmation == true, let kg = reading?.kg {
                Text("Plus de 2 kg d'écart avec la dernière pesée.").font(Theme.caption).foregroundStyle(Theme.fat)
                Button("Oui, enregistrer \(Formatters.number(kg, maxFractionDigits: 2)) kg") { save(kg) }
                    .buttonStyle(AppButtonStyle())
            } else {
                Text("Dernière pesée : \(Formatters.number(last, maxFractionDigits: 2)) kg. Les trois derniers chiffres suffisent.")
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        // Saved after a short pause: a fourth digit still changes how the first three read.
        .task(id: digits) {
            guard let reading, let kg = reading.kg, !reading.needsConfirmation else { return }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { save(kg) }
        }
    }

    private func save(_ kg: Double) {
        // The panel stays on screen while the keypad slides away: a second tap must not save twice.
        guard appState.keypad?.id == WeighInCard.keypadID else { return }
        let entry = WeightEntry(date: .now, kg: kg)
        let context = modelContext
        context.insert(entry)
        ProgressWeightSync.syncProfileWeight(in: context)
        appState.hasJustWeighedIn = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        appState.closeKeypad()
        withAnimation(.quick) {
            appState.undo = UndoNotice(text: "Pesée enregistrée · \(Formatters.number(kg, maxFractionDigits: 2)) kg") {
                context.delete(entry)
                ProgressWeightSync.syncProfileWeight(in: context)
                Task {
                    await HomeStore.shared.refresh().value
                    appState.hasJustWeighedIn = false
                }
            }
        }
    }
}
