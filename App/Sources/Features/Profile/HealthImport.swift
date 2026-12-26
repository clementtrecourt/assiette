import HealthKit
import SwiftData
import SwiftUI

/// Reads past data from Apple Health: weigh-ins and daily nutrition totals written by MacroFactor
/// or any other app. The trend weight and the expenditure estimate then start from the whole
/// history instead of from the first day logged in Assiette. Also reads recovery data
/// (`HealthRecovery`) for the server's weekly review. Read-only: nothing is written to Health.
@MainActor
enum HealthImport {
    static let enabledKey = "health.enabled"
    static let lastSyncKey = "health.lastSync"
    static let statusKey = "health.status"
    private static let weightAnchorKey = "health.weightAnchor"
    /// Bumped when new types are read: iOS only asks for types never asked before, so an
    /// already connected phone must request again once to see the new ones.
    static let readVersionKey = "health.readVersion"
    static let readVersion = 2

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let store = HKHealthStore()
    private static let massType = HKQuantityType(.bodyMass)

    struct Summary {
        var newWeights: Int
        var nutritionDays: Int
        var recoveryDays: Int?
    }

    /// Shows the Health permission sheet (only once: iOS never tells whether reading was allowed).
    static func requestAccess() async throws {
        var types: Set<HKObjectType> = [massType]
        for item in HealthNutrition.types { types.insert(item.type) }
        types.formUnion(HealthRecovery.readTypes)
        try await store.requestAuthorization(toShare: [], read: types)
        UserDefaults.standard.set(readVersion, forKey: readVersionKey)
    }

    /// Imports the new weigh-ins and replaces the daily nutrition totals.
    @discardableResult
    static func sync(context: ModelContext) async throws -> Summary {
        let weights = try await importWeights(context: context)
        if context.hasChanges { try context.save() }
        let days = try await HealthNutrition.sync(from: store, into: context.container)
        // Only now that the weigh-ins are saved can the next sync start after them.
        if let anchor = weights.anchor,
           let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
        {
            UserDefaults.standard.set(data, forKey: weightAnchorKey)
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastSyncKey)
        CoachingStore.shared.refresh()
        // Recovery is extra context for the server: a failure there must not stop the weigh-ins.
        let recovery = try? await HealthRecovery.sync(store: store)
        return Summary(newWeights: weights.added, nutritionDays: days, recoveryDays: recovery)
    }

    /// Stops syncing. Already imported data stays.
    static func disconnect() {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: enabledKey)
        defaults.removeObject(forKey: statusKey)
        defaults.removeObject(forKey: lastSyncKey)
        resetWeightAnchor()
    }

    /// The next sync reads every weigh-in again (already known ones are skipped).
    static func resetWeightAnchor() {
        UserDefaults.standard.removeObject(forKey: weightAnchorKey)
    }

    // MARK: Weigh-ins

    /// Adds the Health weigh-ins not seen yet. A reading equal (to 10 g) to one already saved the
    /// same day is skipped, so manual entries and backups are not duplicated. Weigh-ins deleted in
    /// Assiette are not imported again (the query only returns samples newer than the anchor).
    private static func importWeights(context: ModelContext) async throws -> (added: Int, anchor: HKQueryAnchor?) {
        let saved = UserDefaults.standard.data(forKey: weightAnchorKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }
        let query = HKAnchoredObjectQueryDescriptor(predicates: [.quantitySample(type: massType)], anchor: saved)
        let result = try await query.result(for: store)
        guard !result.addedSamples.isEmpty else { return (0, result.newAnchor) }

        let calendar = Calendar.current
        func key(_ date: Date, _ kg: Double) -> String {
            "\(calendar.startOfDay(for: date).timeIntervalSinceReferenceDate)|\(Int((kg * 100).rounded()))"
        }
        var known = Set(try context.fetch(FetchDescriptor<WeightEntry>()).map { key($0.date, $0.kg) })
        let ownBundle = Bundle.main.bundleIdentifier
        var added = 0
        for sample in result.addedSamples where sample.sourceRevision.source.bundleIdentifier != ownBundle {
            let kg = (sample.quantity.doubleValue(for: .gramUnit(with: .kilo)) * 100).rounded() / 100
            guard kg >= 20, kg <= 400, known.insert(key(sample.startDate, kg)).inserted else { continue }
            context.insert(WeightEntry(date: sample.startDate, kg: kg))
            added += 1
        }
        return (added, result.newAnchor)
    }
}

/// Daily nutrition totals. Not tied to the main thread: years of days are read again each time the app
/// opens.
private enum HealthNutrition {
    static let types: [(type: HKQuantityType, unit: HKUnit)] = [
        (HKQuantityType(.dietaryEnergyConsumed), .kilocalorie()),
        (HKQuantityType(.dietaryProtein), .gram()),
        (HKQuantityType(.dietaryCarbohydrates), .gram()),
        (HKQuantityType(.dietaryFatTotal), .gram()),
    ]
    /// How far back the totals are read.
    private static let historyYears = 5

    /// Brings the `HealthDay` rows in line with Health's daily sums (Health merges overlapping sources).
    /// Returns the number of days with calories.
    static func sync(from store: HKHealthStore, into container: ModelContainer) async throws -> Int {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: .now).adding(days: 1)
        guard let start = calendar.date(byAdding: .year, value: -historyYears, to: end) else { return 0 }
        let range = HKQuery.predicateForSamples(withStart: start, end: end)

        var totals: [Date: [Double?]] = [:]
        for (index, item) in types.enumerated() {
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: item.type, predicate: range),
                options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
            let collection = try await query.result(for: store)
            for statistics in collection.statistics() {
                guard let sum = statistics.sumQuantity() else { continue }
                let day = calendar.startOfDay(for: statistics.startDate)
                totals[day, default: Array(repeating: nil, count: types.count)][index] = sum.doubleValue(for: item.unit).rounded()
            }
        }
        return try write(totals, into: ModelContext(container))
    }

    private static func write(_ totals: [Date: [Double?]], into context: ModelContext) throws -> Int {
        var existing: [Date: HealthDay] = [:]
        for row in try context.fetch(FetchDescriptor<HealthDay>()) {
            if existing[row.day] != nil { context.delete(row) } else { existing[row.day] = row }
        }
        var count = 0
        for (day, values) in totals {
            guard let kcal = values[0], kcal > 0 else { continue }
            count += 1
            let known = existing.removeValue(forKey: day)
            // Left alone when nothing changed: each save sends everything to the server again.
            if let known, [known.kcal, known.protein, known.carbs, known.fat] == values { continue }
            let row = known ?? HealthDay(day: day, kcal: kcal)
            if known == nil { context.insert(row) }
            row.kcal = kcal
            row.protein = values[1]
            row.carbs = values[2]
            row.fat = values[3]
        }
        // Health answers with nothing at all, and no error, when reading is not allowed: only what lies
        // inside the period it knows about can be called stale.
        if let first = totals.keys.min() {
            for stale in existing.values where stale.day >= first { context.delete(stale) }
        }
        if context.hasChanges { try context.save() }
        return count
    }
}

/// Syncs Apple Health each time the app comes to the foreground, once connected.
struct HealthSyncModifier: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @AppStorage(HealthImport.enabledKey) private var enabled = false
    @AppStorage(HealthImport.statusKey) private var status = ""

    func body(content: Content) -> some View {
        content.task(id: enabled && phase == .active) {
            guard enabled, phase == .active, !DemoSupport.isDemo, HealthImport.isAvailable else { return }
            do {
                if UserDefaults.standard.integer(forKey: HealthImport.readVersionKey) < HealthImport.readVersion {
                    try await HealthImport.requestAccess()
                }
                try await HealthImport.sync(context: context)
                status = ""
            } catch {
                status = error.localizedDescription
            }
        }
    }
}

/// Profil › Intégrations › Apple Santé.
struct HealthImportSettings: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @AppStorage(HealthImport.enabledKey) private var enabled = false
    @AppStorage(HealthImport.lastSyncKey) private var lastSync = 0.0
    @AppStorage(HealthImport.statusKey) private var status = ""

    /// Read again after each sync: it writes from the background, which a query may miss on iOS 17.
    @State private var healthDays: [Date] = []
    @State private var weightCount = 0
    @State private var syncing = false
    @State private var lastSummary: HealthImport.Summary?
    @State private var engineExpenditure: Double?
    @State private var anchorKcal: Double?
    @State private var recoveryCount = HealthRecovery.stored().count

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        Form {
            Group {
                Section {
                    if !HealthImport.isAvailable {
                        Text("Santé n’est pas disponible sur cet appareil.").foregroundStyle(Theme.textSecondary)
                    } else if enabled {
                        Button(syncing ? "Synchronisation…" : "Synchroniser maintenant") { Task { await sync() } }
                            .disabled(syncing)
                        Button("Déconnecter", role: .destructive) { HealthImport.disconnect() }
                            .foregroundStyle(Theme.overTarget)
                    } else {
                        Button("Connecter Apple Santé") { Task { await connect() } }
                            .disabled(syncing)
                    }
                } header: {
                    FormHeader("Connexion")
                } footer: {
                    FormFooter("\(statusText)\n\nAssiette lit vos pesées et vos totaux nutritionnels quotidiens enregistrés dans Santé, par exemple par MacroFactor. Ils servent à la tendance de poids et au calcul de la dépense. Un jour noté dans Assiette remplace celui de Santé. Assiette lit aussi le sommeil, la VFC, la fréquence cardiaque au repos et l’activité, envoyés avec l’archive au serveur personnel pour le bilan de récupération. Rien n’est écrit dans Santé.")
                }

                if enabled || !healthDays.isEmpty {
                    Section {
                        InfoRow(label: "Jours de repas", value: "\(healthDays.count)")
                        InfoRow(label: "Jours de récupération", value: "\(recoveryCount)")
                        InfoRow(label: "Pesées dans Assiette", value: "\(weightCount)")
                        if let range = importedRange { InfoRow(label: "Période", value: range) }
                    } header: {
                        FormHeader("Données importées")
                    }
                }

                if let profile {
                    expenditureSection(profile)
                }
            }
            .formRow()
        }
        .appForm()
        .keyboardBar { ProfileKeyboard.dismiss() }
        .navigationTitle("Apple Santé")
        .task(id: "\(lastSync)|\(profile?.expenditureAnchorKcal ?? 0)") {
            await refreshEstimate()
        }
    }

    // MARK: Expenditure anchor

    @ViewBuilder
    private func expenditureSection(_ profile: UserProfile) -> some View {
        Section {
            InfoRow(label: "Estimation d’Assiette", value: engineExpenditure.map { Formatters.kcal($0) } ?? "–")
            ProfileNumberField("Dépense MacroFactor", value: $anchorKcal, unit: "kcal", maxFractionDigits: 0,
                               placeholder: "2400")
            Button("Repartir de cette dépense aujourd’hui") { applyAnchor(profile) }
                .foregroundStyle((1000...6000).contains(anchorKcal ?? 0) ? Theme.textPrimary : Theme.textQuaternary)
                .disabled(!(1000...6000).contains(anchorKcal ?? 0))
            if let kcal = profile.expenditureAnchorKcal, let date = profile.expenditureAnchorDate {
                InfoRow(label: "Recalée le \(date.formatted(.dateTime.day().month()))", value: Formatters.kcal(kcal))
                Button("Annuler le recalage", role: .destructive) {
                    profile.expenditureAnchorKcal = nil
                    profile.expenditureAnchorDate = nil
                    try? context.save()
                }
                .foregroundStyle(Theme.overTarget)
            }
        } header: {
            FormHeader("Dépense")
        } footer: {
            FormFooter("Santé ne contient pas la dépense calculée par MacroFactor. Assiette la recalcule avec le même principe à partir de l’historique, avec un écart possible d’une centaine de kcal. Pour garder exactement celle de MacroFactor, saisissez la valeur affichée aujourd’hui dans MacroFactor : Assiette repart de ce chiffre et l’ajuste ensuite avec vos repas et vos pesées.")
        }
    }

    private func applyAnchor(_ profile: UserProfile) {
        guard let kcal = anchorKcal else { return }
        profile.expenditureAnchorKcal = kcal.rounded()
        profile.expenditureAnchorDate = Calendar.current.startOfDay(for: .now)
        try? context.save()
        anchorKcal = nil
        Task { await refreshEstimate() }
    }

    private func refreshEstimate() async {
        healthDays = ((try? context.fetch(FetchDescriptor<HealthDay>())) ?? []).map(\.day)
        weightCount = (try? context.fetchCount(FetchDescriptor<WeightEntry>())) ?? 0
        guard profile != nil else { return }
        let snapshot = await CoachingStore.shared.current(context)
        engineExpenditure = snapshot.isEmpty ? nil : snapshot.expenditure
    }

    // MARK: Sync

    private var importedRange: String? {
        guard let first = healthDays.min(), let last = healthDays.max() else { return nil }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    private var statusText: String {
        if !status.isEmpty { return "Erreur : \(status)" }
        guard enabled else { return "La synchronisation se refait à chaque ouverture de l’app." }
        var text = lastSync > 0
            ? "Dernière synchronisation : \(Date(timeIntervalSince1970: lastSync).formatted(date: .abbreviated, time: .shortened))."
            : "Pas encore synchronisé."
        if let lastSummary {
            text += " \(lastSummary.newWeights) nouvelle\(lastSummary.newWeights > 1 ? "s" : "") pesée\(lastSummary.newWeights > 1 ? "s" : ""), \(lastSummary.nutritionDays) jour\(lastSummary.nutritionDays > 1 ? "s" : "") de repas."
            if lastSummary.newWeights == 0, lastSummary.nutritionDays == 0 {
                text += " Si rien n’arrive, autorisez la lecture dans Réglages › Santé › Accès aux données et appareils › Assiette."
            }
        }
        return text
    }

    private func connect() async {
        syncing = true
        defer { syncing = false }
        do {
            try await HealthImport.requestAccess()
            enabled = true
            status = ""
        } catch {
            status = error.localizedDescription
            return
        }
        await runSync()
    }

    private func sync() async {
        syncing = true
        defer { syncing = false }
        await runSync()
    }

    private func runSync() async {
        do {
            lastSummary = try await HealthImport.sync(context: context)
            recoveryCount = HealthRecovery.stored().count
            status = ""
        } catch {
            status = error.localizedDescription
        }
        await refreshEstimate()
    }
}
