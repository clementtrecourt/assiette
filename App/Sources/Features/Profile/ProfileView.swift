import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Profil" tab: header (avatar, member since) and two groups of rows (Général, Réglages des
/// fonctions) opening the settings pages. Layout measured on the reference "More" screen.
struct ProfileView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]

    var body: some View {
        NavigationStack {
            Group {
                if let profile = profiles.first {
                    ProfileHome(profile: profile)
                        .navigationDestination(for: ProfilePage.self) { page in
                            ProfilePageView(profile: profile, page: page)
                                .toolbar(.visible, for: .navigationBar)
                        }
                } else {
                    ProgressView()
                        .tint(Theme.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.background.ignoresSafeArea())
                        .task { _ = UserProfile.current(in: modelContext) }
                }
            }
            .navigationTitle("Profil")
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// Settings pages of the Profil tab.
enum ProfilePage: Hashable {
    case account, integrations, dashboard, journal, program, foods, data, about

    var title: String {
        switch self {
        case .account: "Compte"
        case .integrations: "Intégrations"
        case .dashboard: "Accueil"
        case .journal: "Journal"
        case .program: "Programme"
        case .foods: "Aliments et recettes"
        case .data: "Données"
        case .about: "À propos"
        }
    }
}

/// One settings page.
struct ProfilePageView: View {
    let profile: UserProfile
    let page: ProfilePage

    var body: some View {
        switch page {
        case .foods: CustomFoodsListView(pickContext: nil)
        case .about: ProfileAboutView()
        case .dashboard, .journal: ProfileFeatureSettingsView(page: page)
        case .integrations: ProfileIntegrationsView()
        case .data: ProfileDataView()
        case .account, .program: ProfileSettingsForm(profile: profile, page: page)
        }
    }
}

/// Profil root: raised header (PROFIL, avatar with initials, member since), then grouped rows.
private struct ProfileHome: View {
    let profile: UserProfile
    @AppStorage(ProfileSettingsForm.nameKey) private var displayName = ""
    @Environment(\.openURL) private var openURL

    private var initials: String {
        let words = displayName.split(separator: " ").prefix(2)
        if words.count >= 2 { return words.compactMap(\.first).map(String.init).joined().uppercased() }
        return String(displayName.prefix(2)).uppercased()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Aligned pair: PROFIL caps 46 pt under the status bar, band ends 16 pt under
                // the 64 pt avatar (same band end as before).
                header
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                    // Full-bleed raised band (content keeps the 16 pt inset).
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raised)
                ProfileGroupTitle("Général")
                ProfileGroup {
                    ProfileNavRow(title: "Compte", systemImage: "person.crop.circle", value: .account)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "Intégrations", systemImage: "arrow.triangle.2.circlepath", value: .integrations)
                    ProfileGroupDivider()
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        ProfileRowLabel(title: "Langue", systemImage: "globe", accessory: "arrow.up.right.square")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Ouvre les réglages iOS de l'app")
                }
                ProfileGroupTitle("Réglages des fonctions")
                ProfileGroup {
                    ProfileNavRow(title: "Accueil", systemImage: "square.grid.2x2.fill", value: .dashboard)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "Journal", systemImage: "fork.knife", value: .journal)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "Programme", systemImage: "circle.grid.3x3.circle", value: .program)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "Aliments et recettes", systemImage: "takeoutbag.and.cup.and.straw.fill",
                                  value: .foods)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "Données", systemImage: "externaldrive.fill", value: .data)
                    ProfileGroupDivider()
                    ProfileNavRow(title: "À propos", systemImage: "info.circle.fill", value: .about)
                }
                AttributionFooter(includeOpenFoodFacts: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            // Status bar strip in the header color (ShapeStyle backgrounds fill the safe area).
            Color.clear.frame(height: 0).background(Theme.raised)
        }
    }

    private var header: some View {
        // Measured on the reference "More" header: title, avatar 18 pt below, 17 pt bottom margin.
        VStack(alignment: .leading, spacing: 18) {
            Text("PROFIL")
                .font(Theme.screenTitle())
                .tracking(Theme.screenTitleTracking)
                .foregroundStyle(Theme.textPrimary)
                .frame(height: 34)
                // Reference: the title sits ~4 pt higher than the 18 pt avatar gap implies.
                .offset(y: -4)
                .accessibilityAddTraits(.isHeader)
            NavigationLink(value: ProfilePage.account) {
                HStack(spacing: 24) {
                    Group {
                        if initials.isEmpty {
                            Image(systemName: "person.fill")
                                .font(.system(size: 30, weight: .semibold))
                        } else {
                            // MF: "CL" 38 × 17 pt, i.e. the title face at ~23 pt.
                            Text(initials)
                                .font(Theme.screenTitle(23))
                                .tracking(Theme.screenTitleTracking)
                        }
                    }
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 64, height: 64)
                    .background(Theme.accent, in: Circle())
                    // MF: "member since" cap 23 pt under the name cap; the bottom padding keeps
                    // the name where it was.
                    VStack(alignment: .leading, spacing: 0) {
                        // MF: name ~18.5-19 pt next to the 16 pt "member since" line.
                        Text(displayName.isEmpty ? "\(profile.sex.label), \(profile.age) ans" : displayName)
                            .font(Theme.font(19, .regular, relativeTo: .title3))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text("Membre depuis le \(profile.createdAt.formatted(.dateTime.day().month(.wide).year()))")
                            .font(Theme.font(16, .regular, relativeTo: .callout))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.bottom, 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct ProfileGroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        SectionTitle(title)
            .padding(.horizontal, 16)
            .padding(.top, 30)
            // MF: card top 33-34 pt under the heading cap.
            .padding(.bottom, 13)
    }
}

/// Rounded raised group of rows (16 pt side margins).
struct ProfileGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding(.horizontal, 16)
    }
}

/// Separator starting under the row labels.
struct ProfileGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.raised2)
            .frame(height: 1)
            .padding(.leading, 66)
    }
}

/// Row: 24 pt white icon, 17 pt label, trailing chevron (or external-link icon), 63 pt high
/// (MF: 64 pt pitch with the 1 pt divider).
struct ProfileRowLabel: View {
    let title: String
    let systemImage: String
    var accessory: String? = "chevron.right"
    var color: Color = Theme.textPrimary

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 66)
            Text(title)
                .font(Theme.font(17, .regular, relativeTo: .body))
                .foregroundStyle(color)
            Spacer(minLength: 8)
            if let accessory {
                Image(systemName: accessory)
                    .font(.system(size: accessory == "chevron.right" ? 15 : 18, weight: .semibold))
                    // Reference: dim accessory (#484848 on the #1F1F1F card), 28 pt from the card edge.
                    .foregroundStyle(Color.white.opacity(0.2))
                    .padding(.trailing, 28)
            }
        }
        .frame(minHeight: 63)
        .contentShape(Rectangle())
    }
}

struct ProfileNavRow: View {
    let title: String
    let systemImage: String
    let value: ProfilePage

    var body: some View {
        NavigationLink(value: value) {
            ProfileRowLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

/// "Compte" and "Programme" pages.
private struct ProfileSettingsForm: View {
    private enum Flow: String, Identifiable {
        case goal, program
        var id: Self { self }
    }

    @Environment(\.modelContext) private var modelContext
    let profile: UserProfile
    let page: ProfilePage

    static let nameKey = "profile.displayName"
    @AppStorage(nameKey) private var displayName = ""
    @AppStorage(CoachingSettings.collaborativeKey) private var collaborative = false
    @State private var flow: Flow?

    private static let currentYear = Calendar.current.component(.year, from: .now)
    private static let years: [Int] = Array((currentYear - 100)...(currentYear - 10)).reversed()

    /// Binding for personal info. Until the first weekly check-in the starting expenditure still
    /// comes from the formula (`initialExpenditure == nil`), so the coach refreshes the targets;
    /// afterwards the adaptive estimate no longer depends on these fields.
    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: { newValue in
                profile[keyPath: keyPath] = newValue
                if profile.initialExpenditure == nil {
                    CoachingService.refreshTargets(profile: profile, context: modelContext)
                }
            }
        )
    }

    /// Plain binding (no recompute).
    private func plain<T>(_ keyPath: ReferenceWritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: { profile[keyPath: keyPath] = $0 }
        )
    }

    var body: some View {
        Form {
            Group {
                if page == .account {
                    nameSection
                    personalSection
                } else {
                    programSection
                    targetsSection
                    otherTargetsSection
                }
            }
            .formRow()
        }
        .appForm()
        .navigationTitle(page.title)
        .toolbar { KeyboardToolbar { ProfileKeyboard.dismiss() } }
        .slideCover(item: $flow) { flow in
            switch flow {
            case .goal: GoalFlowView(profile: profile, isNew: false)
            case .program: ProgramWizardView(profile: profile, entry: .edit)
            }
        }
    }

    // MARK: - Compte

    private var bmi: Double {
        let m = profile.heightCm / 100
        return m > 0 ? profile.weightKg / (m * m) : 0
    }

    private var nameSection: some View {
        Section {
            TextField("Prénom ou pseudo", text: $displayName)
                .textContentType(.givenName)
                .submitLabel(.done)
        } header: {
            FormHeader("Nom affiché")
        }
    }

    private var personalSection: some View {
        Section {
            Picker("Sexe", selection: binding(\.sex)) {
                ForEach(Sex.allCases) { Text($0.label).tag($0) }
            }
            Picker("Année de naissance", selection: binding(\.birthYear)) {
                ForEach(yearOptions, id: \.self) { Text(String($0)).tag($0) }
            }
            ProfileNumberField("Taille", value: binding(\.heightCm), unit: "cm", maxFractionDigits: 0)
            ProfileNumberField("Poids", value: binding(\.weightKg), unit: "kg", maxFractionDigits: 1)
            Picker("Activité", selection: binding(\.activity)) {
                ForEach(ActivityLevel.allCases) { Text($0.label).tag($0) }
            }
            InfoRow(label: "IMC", value: Formatters.number(bmi, maxFractionDigits: 1))
        } header: {
            FormHeader("Mes informations")
        } footer: {
            FormFooter("\(profile.activity.detail). Enregistrez vos pesées avec le bouton + pour suivre votre évolution.")
        }
    }

    private var yearOptions: [Int] {
        Self.years.contains(profile.birthYear) ? Self.years : ([profile.birthYear] + Self.years).sorted(by: >)
    }

    // MARK: - Programme

    private var mode: CoachingMode { CoachingMode.current(profile: profile, collaborative: collaborative) }

    private var goalSummary: String {
        guard profile.goal != .maintain else { return CoachingFormat.goalShort(profile.goal) }
        return "\(CoachingFormat.goalShort(profile.goal)) · \(Formatters.number(profile.effectiveRatePercent, maxFractionDigits: 2)) %/sem."
    }

    /// The same two flows as on the Programme tab.
    private var programSection: some View {
        Section {
            flowRow("Objectif", value: goalSummary, opens: .goal)
            flowRow("Programme", value: mode.label, opens: .program)
            if mode != .manual {
                Picker("Jour du bilan", selection: plain(\.checkInWeekday)) {
                    ForEach(CoachingFormat.mondayFirstWeekdays, id: \.self) { day in
                        Text(CoachingFormat.capitalized(CoachingFormat.weekdayName(day))).tag(day)
                    }
                }
            }
        } header: {
            FormHeader("Réglages")
        }
    }

    private func flowRow(_ title: String, value: String, opens target: Flow) -> some View {
        Button { flow = target } label: {
            HStack(spacing: 10) {
                Text(title)
                Spacer(minLength: 8)
                Text(value)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.2))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var targetsSection: some View {
        Section {
            InfoRow(label: "Calories", value: Formatters.kcal(profile.calorieTarget), dot: Theme.calories)
            ForEach(Theme.macroOrder, id: \.self) { key in
                InfoRow(label: key.label, value: CoachingFormat.grams(macroTarget(key)), dot: Theme.color(for: key))
            }
            ProfileMacroSplitView(protein: profile.proteinTarget, carbs: profile.carbsTarget, fat: profile.fatTarget)
        } header: {
            FormHeader("Objectifs de base")
        } footer: {
            FormFooter(targetsFooter)
        }
    }

    private var otherTargetsSection: some View {
        Section {
            ProfileNumberField("Fibres", value: plain(\.fiberTarget), unit: "g", maxFractionDigits: 0, dot: Theme.fiber)
            ProfileNumberField("Eau", value: plain(\.waterTargetMl), unit: "ml", maxFractionDigits: 0, dot: Theme.water)
        } header: {
            FormHeader("Fibres et eau")
        }
    }

    private func macroTarget(_ key: NutrientKey) -> Double {
        switch key {
        case .carbohydrates: return profile.carbsTarget
        case .protein: return profile.proteinTarget
        default: return profile.fatTarget
        }
    }

    private var targetsFooter: String {
        switch mode {
        case .manual:
            return "Objectifs manuels : ils ne changent pas automatiquement. Modifiez-les dans Programme."
        case .coached, .collaborative:
            let next = CoachingFormat.weekdayDay(CoachingService.nextCheckInDate(profile: profile))
            var text = "Mis à jour par le bilan hebdomadaire (prochain : \(next))."
            if profile.initialExpenditure == nil {
                let t = GoalCalculator.targets(for: profile)
                text += " Dépense de départ : \(Formatters.kcal(t.tdee)) (formule de Mifflin-St Jeor), affinée ensuite avec vos repas et vos pesées."
            }
            return text
        }
    }
}

/// Settings page made of the same rows as the Profil root.
private struct ProfileRowsPage<Content: View>: View {
    let page: ProfilePage
    let note: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ProfileGroup { content }
                ToolNote(note)
                    .padding(.horizontal, 16)
            }
            .padding(.vertical, 16)
        }
        .background(Theme.background.ignoresSafeArea())
        .buttonStyle(.plain)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Where data comes from and goes to.
private struct ProfileIntegrationsView: View {
    var body: some View {
        ProfileRowsPage(page: .integrations, note: "Apple Santé apporte vos pesées et votre historique. La synchronisation envoie vos données vers votre propre serveur, seulement si vous l'activez.") {
            NavigationLink { HealthImportSettings() } label: {
                ProfileRowLabel(title: "Apple Santé", systemImage: "heart.fill")
            }
            ProfileGroupDivider()
            NavigationLink { NutritionSyncSettings() } label: {
                ProfileRowLabel(title: "Synchronisation serveur", systemImage: "server.rack")
            }
        }
    }
}

/// Export, import and erase.
private struct ProfileDataView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var showImporter = false
    @State private var pendingBackup: ProfileBackup?
    @State private var showImportChoice = false
    @State private var showEraseConfirm = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?
    @State private var successTrigger = 0
    @State private var warningTrigger = 0

    var body: some View {
        ProfileRowsPage(page: .data, note: "Vos données restent sur cet appareil, sauf si vous activez la synchronisation vers votre serveur ou partagez un export.") {
            NavigationLink { ProfileExportView() } label: {
                ProfileRowLabel(title: "Exporter mes données", systemImage: "square.and.arrow.up")
            }
            ProfileGroupDivider()
            Button { showImporter = true } label: {
                ProfileRowLabel(title: "Importer une sauvegarde", systemImage: "square.and.arrow.down")
            }
            ProfileGroupDivider()
            Button {
                warningTrigger += 1
                showEraseConfirm = true
            } label: {
                ProfileRowLabel(title: "Effacer toutes les données", systemImage: "trash.fill", accessory: nil,
                                color: Theme.overTarget)
            }
        }
        .backupImporter(isPresented: $showImporter) { result in
            handleImport(result)
        }
        .confirmationDialog("Importer la sauvegarde", isPresented: $showImportChoice,
                            titleVisibility: .visible, presenting: pendingBackup) { backup in
            Button("Fusionner avec mes données") { runImport(backup, mode: .merge) }
            Button("Remplacer toutes mes données", role: .destructive) { runImport(backup, mode: .replace) }
            Button("Annuler", role: .cancel) { pendingBackup = nil }
        } message: { backup in
            Text("Contenu : \(backup.contentSummary).\n\nFusionner ajoute les éléments absents et conserve votre profil. Remplacer efface vos données actuelles.")
        }
        .confirmationDialog("Effacer toutes les données ?", isPresented: $showEraseConfirm,
                            titleVisibility: .visible) {
            Button("Tout effacer", role: .destructive) { eraseAll() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Journal, pesées, eau, aliments personnels, favoris, historique du programme et profil seront supprimés définitivement. Pensez à exporter une sauvegarde avant.")
        }
        .alert(alertTitle, isPresented: Binding(get: { alertMessage != nil },
                                                set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .sensoryFeedback(.success, trigger: successTrigger)
        .sensoryFeedback(.warning, trigger: warningTrigger)
    }

    // MARK: - Actions

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let backup = try ProfileBackupService.readBackup(at: url)
                if backup.isEmpty {
                    alertTitle = "Sauvegarde vide"
                    alertMessage = "Ce fichier ne contient aucune donnée à importer."
                    return
                }
                pendingBackup = backup
                // Let the document picker finish dismissing before presenting the dialog.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showImportChoice = true
                }
            } catch {
                alertTitle = "Import impossible"
                alertMessage = error.localizedDescription
            }
        case .failure(let error):
            alertTitle = "Import impossible"
            alertMessage = error.localizedDescription
        }
    }

    private func runImport(_ backup: ProfileBackup, mode: ProfileImportMode) {
        pendingBackup = nil
        do {
            let result = try ProfileBackupService.importBackup(backup, mode: mode, context: modelContext)
            successTrigger += 1
            alertTitle = "Import terminé"
            alertMessage = result.summary
        } catch {
            alertTitle = "Import impossible"
            alertMessage = error.localizedDescription
        }
    }

    private func eraseAll() {
        do {
            try ProfileBackupService.eraseEverything(context: modelContext)
            successTrigger += 1
        } catch {
            alertTitle = "Erreur"
            alertMessage = error.localizedDescription
        }
    }
}

/// "Accueil" / "Journal" feature settings: the display toggles those screens already store
/// (same `@AppStorage` keys, so changes show up there immediately).
private struct ProfileFeatureSettingsView: View {
    let page: ProfilePage

    @AppStorage("dashboard.showRemaining") private var dashboardShowsRemaining = true
    @AppStorage("dashboard.balanceExpenditure") private var balanceAgainstExpenditure = true
    @AppStorage("today.headerShowsConsumed") private var journalShowsConsumed = false
    @AppStorage("today.hideFoodDetails") private var hideFoodDetails = false
    @AppStorage("today.hideEmptyHours") private var hideEmptyHours = false
    @AppStorage("today.hideSuggestions") private var hideSuggestions = false

    var body: some View {
        Form {
            Section {
                if page == .dashboard {
                    Toggle("Afficher le restant", isOn: $dashboardShowsRemaining)
                    Toggle("Comparer à la dépense", isOn: $balanceAgainstExpenditure)
                } else {
                    Toggle("Afficher le consommé", isOn: $journalShowsConsumed)
                    Toggle("Masquer les détails", isOn: $hideFoodDetails)
                    Toggle("Masquer les heures vides", isOn: $hideEmptyHours)
                    Toggle("Masquer les suggestions", isOn: $hideSuggestions)
                }
            } header: {
                FormHeader("Affichage")
            } footer: {
                FormFooter(page == .dashboard
                    ? "Le restant montre ce qu'il reste à manger plutôt que ce qui a été mangé. Le bilan énergétique est comparé à votre dépense estimée, ou sinon à votre objectif."
                    : "Le bandeau du journal montre le consommé plutôt que le restant. Masquer les détails n'affiche que le nom des aliments.")
            }
            .formRow()
        }
        .appForm()
        .navigationTitle(page.title)
    }
}
