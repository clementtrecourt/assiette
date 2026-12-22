import SwiftData
import SwiftUI
import UIKit

/// Logging straight from Accueil: the morning weigh-in, the usual breakfast, then the foods likely
/// to be eaten now with their last quantities. One tap logs; "Annuler" takes it back.
struct DashboardLogger: View {
    private struct Row: Identifiable {
        var item: FoodItem
        var quantities: [Double]
        var id: String { item.id }
    }

    /// Entries of the last 30 days.
    let entries: [JournalEntry]
    let weights: [WeightEntry]
    /// Calories left today.
    let left: Double

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [Row] = []
    /// Foods logged from here since the app came to the front (food id → entry).
    @State private var logged: [String: UUID] = [:]

    private static let firstRows = 6
    private static let maxRows = 9

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WeighInCard(weights: weights)
            if UsualBreakfast.isPending(entries, now: DemoSupport.now) { breakfast }
            if !rows.isEmpty {
                DashboardSectionHeader(title: "À noter")
                    .padding(.top, 6)
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        rowView(row)
                            .id("food:\(row.id)")
                        if row.id != rows.last?.id {
                            Rectangle().fill(Theme.separator).frame(height: Theme.hairline).padding(.leading, 52)
                        }
                    }
                }
                .themedCard()
            }
            if Calendar.current.component(.hour, from: DemoSupport.now) >= 16, left >= 250 { solver }
        }
        .onAppear { if rows.isEmpty { refresh() } }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, appState.keypad == nil else { return }
            logged = [:]
            refresh()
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

    private static func logs(_ entries: [JournalEntry]) -> [EngineSuggestions.Log] {
        entries.filter { $0.sourceRaw != FoodSource.quickAdd.rawValue }
            .sorted { $0.createdAt < $1.createdAt }
            .map { .init(key: $0.item.id, time: $0.createdAt, grams: $0.grams) }
    }

    /// Rows for `keys`, with each food as it was last logged.
    private func makeRows(_ keys: [String], logs: [EngineSuggestions.Log]) -> [Row] {
        let latest = Dictionary(entries.map { ($0.item.id, $0) }) { $0.createdAt > $1.createdAt ? $0 : $1 }
        return keys.compactMap { key in
            latest[key].map { Row(item: $0.item, quantities: EngineSuggestions.quantities(logs, of: key)) }
        }
    }

    private func refresh() {
        let logs = Self.logs(entries)
        rows = makeRows(Array(EngineSuggestions.rank(logs, now: DemoSupport.now).prefix(Self.firstRows)), logs: logs)
    }

    /// Adds the foods that usually follow under the others: rows already on screen never move, a
    /// second tap must land where the eye is.
    private func appendFollowing(_ item: FoodItem, grams: Double) {
        guard rows.count < Self.maxRows else { return }
        let logs = Self.logs(entries) + [.init(key: item.id, time: .now, grams: grams)]
        let shown = Set(rows.map(\.id))
        let next = EngineSuggestions.rank(logs, now: .now).filter { !shown.contains($0) }.prefix(1)
        withAnimation(.quick) { rows += makeRows(Array(next), logs: logs) }
    }

    private func currentEntry(_ row: Row) -> JournalEntry? {
        logged[row.id].flatMap { id in entries.first { $0.id == id } }
    }

    private func rowView(_ row: Row) -> some View {
        let grams = currentEntry(row)?.grams
        let known = row.quantities.contains { quantity in grams.map { abs($0 - quantity) < 0.5 } ?? true }
        // A quantity typed by hand takes the first place.
        let quantities = known ? row.quantities : [grams ?? 0] + row.quantities.prefix(2)
        return HStack(spacing: 6) {
            Button { type(row) } label: {
                HStack(spacing: 10) {
                    FoodIconView(item: row.item, size: 30)
                    Text(row.item.name)
                        .font(Theme.font(15, .regular, relativeTo: .subheadline))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Saisir une autre quantité")
            ForEach(quantities, id: \.self) { quantity in
                let isOn = grams.map { abs($0 - quantity) < 0.5 } ?? false
                Button { tap(row, quantity: quantity, isOn: isOn) } label: {
                    Text(Formatters.number(quantity, maxFractionDigits: 0))
                        .font(Theme.font(15, .semibold, relativeTo: .subheadline))
                        .monospacedDigit()
                        .foregroundStyle(isOn ? Theme.onAccent : Theme.textPrimary)
                        .frame(minWidth: 48)
                        .frame(height: 38)
                        .background(isOn ? Theme.good : Theme.raised2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        // 44 pt target.
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(isOn ? "Retirer" : "Noter") \(row.item.name), \(Formatters.number(quantity, maxFractionDigits: 0)) \(row.item.unitSymbol)")
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(appState.keypad?.id == "food:\(row.id)" ? Theme.raised2.opacity(0.5) : .clear)
    }

    private func tap(_ row: Row, quantity: Double, isOn: Bool) {
        appState.closeKeypad()
        if isOn, let id = logged[row.id] {
            QuickLog.delete([id], in: modelContext)
            logged[row.id] = nil
            appState.undo = nil
        } else if let id = logged[row.id], currentEntry(row) != nil {
            QuickLog.setGrams(quantity, of: id, in: modelContext)
            notice(row, grams: quantity, id: id)
        } else {
            log(row, grams: quantity)
        }
    }

    private func log(_ row: Row, grams: Double) {
        let id = QuickLog.add(row.item, grams: grams, at: .now, in: modelContext)
        logged[row.id] = id
        notice(row, grams: grams, id: id)
        appendFollowing(row.item, grams: grams)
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
        let current = currentEntry(row)?.grams
        appState.openKeypad(.grams(id: "food:\(row.id)", name: row.item.name, unit: row.item.unitSymbol,
                                   usual: row.quantities.first ?? row.item.defaultGrams, current: current) { grams in
            if let id = logged[row.id] {
                if let value = grams ?? current {
                    QuickLog.setGrams(value, of: id, in: modelContext)
                } else {
                    QuickLog.delete([id], in: modelContext)
                    logged[row.id] = nil
                }
            } else if let grams {
                logged[row.id] = QuickLog.add(row.item, grams: grams, at: .now, in: modelContext)
            }
        })
    }

    // MARK: Breakfast and dinner

    @ViewBuilder
    private var breakfast: some View {
        let foods = UsualBreakfast.foods(from: entries, today: DemoSupport.now).filter(\.isOn)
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
                    let ids = UsualBreakfast.log(foods, in: context)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.quick) {
                        appState.undo = UndoNotice(text: "Petit-déj noté") { QuickLog.delete(ids, in: context) }
                    }
                }
                .buttonStyle(ProfilePrimaryButtonStyle())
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

/// Morning weigh-in with the keypad already open: three digits, saved on its own.
struct WeighInCard: View {
    static let keypadID = "weight"
    private static let skippedKey = "weighIn.skippedDay"

    let weights: [WeightEntry]
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WeighInCard.skippedKey) private var skippedDay = ""

    private var today: String { EngineDayKey.string(.now) }
    private var isTyping: Bool { appState.keypad?.id == Self.keypadID }
    private var digits: String { isTyping ? appState.keypad?.digits ?? "" : "" }

    /// Only for someone who weighs in regularly, in the morning, until today's weight is known
    /// (typed here or read from Apple Health).
    static func isDue(_ weights: [WeightEntry], now: Date) -> Bool {
        guard (4..<11).contains(Calendar.current.component(.hour, from: now)) else { return false }
        let recent = weights.filter { $0.date >= now.startOfDay.adding(days: -14) }
        return recent.count >= 3 && !recent.contains { Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    var body: some View {
        let isDue = Self.isDue(weights, now: DemoSupport.now)
        Group {
            if isDue, let last = weights.last?.kg { card(last: last) }
        }
        .onAppear { openIfNeeded(isDue) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { openIfNeeded(isDue) } }
        // Weight arrived from Apple Health while the keypad was waiting.
        .onChange(of: isDue) { _, due in if !due, isTyping { appState.closeKeypad() } }
    }

    private func card(last: Double) -> some View {
        let reading = EngineTyping.weight(digits, last: last)
        let text = reading?.text ?? "\(Int(last / 10))–,––"
        return VStack(spacing: 6) {
            Text("Votre poids ce matin").font(Theme.callout).foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                        Text(String(character)).foregroundStyle(character == "–" ? Theme.textQuaternary : Theme.textPrimary)
                    }
                }
                .font(Theme.font(38, .bold, relativeTo: .largeTitle))
                .monospacedDigit()
                Text("kg").font(Theme.title).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reading?.kg.map { "\(Formatters.number($0, maxFractionDigits: 2)) kilos" } ?? "Poids à saisir")
            if reading?.needsConfirmation == true, let kg = reading?.kg {
                Text("Plus de 2 kg d'écart avec la dernière pesée.").font(Theme.caption).foregroundStyle(Theme.fat)
                Button("Oui, enregistrer \(Formatters.number(kg, maxFractionDigits: 2)) kg") { save(kg) }
                    .buttonStyle(ProfilePrimaryButtonStyle())
            } else {
                Text("Dernière pesée : \(Formatters.number(last, maxFractionDigits: 2)) kg. Les trois derniers chiffres suffisent.")
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .padding(14)
        .themedCard()
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .id(Self.keypadID)
        // Saved after a short pause: a fourth digit still changes how the first three read.
        .task(id: digits) {
            guard let reading, let kg = reading.kg, !reading.needsConfirmation else { return }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { save(kg) }
        }
    }

    private func openIfNeeded(_ isDue: Bool) {
        guard isDue, skippedDay != today, appState.keypad == nil, appState.selectedTab == .progress,
              appState.tool == nil, appState.addFlow == nil else { return }
        open()
    }

    private func open() {
        guard !isTyping else { return }
        appState.openKeypad(KeypadSession(id: Self.keypadID, maxDigits: 5, closeTitle: "Plus tard",
                                          label: { _, _ in "Pesée" }, onChange: { _, _ in },
                                          onClose: { skippedDay = today }))
    }

    private func save(_ kg: Double) {
        let entry = WeightEntry(date: .now, kg: kg)
        let context = modelContext
        context.insert(entry)
        ProgressWeightSync.syncProfileWeight(in: context)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        appState.closeKeypad()
        withAnimation(.quick) {
            appState.undo = UndoNotice(text: "Pesée enregistrée · \(Formatters.number(kg, maxFractionDigits: 2)) kg") {
                context.delete(entry)
                ProgressWeightSync.syncProfileWeight(in: context)
            }
        }
    }
}
