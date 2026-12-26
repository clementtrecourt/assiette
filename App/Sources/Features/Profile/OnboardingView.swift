import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// First-launch setup, presented full screen until `UserProfile.hasCompletedOnboarding`.
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState

    private enum Step: Int, CaseIterable {
        case welcome, sex, birthYear, height, weight, activity, goal, summary
    }

    @State private var step: Step = .welcome
    @State private var forward = true

    @State private var sex: Sex = .male
    @State private var birthYear: Int = 1995
    @State private var heightCm: Int = 175
    @State private var weightWhole: Int = 75
    @State private var weightTenth: Int = 0
    @State private var activity: ActivityLevel = .moderate
    @State private var goal: WeightGoal = .maintain
    /// Weekly rate in % of body weight (the coach works in %; kg shown next to it).
    @State private var weeklyRatePercent: Double = 0.5
    @State private var hasTargetWeight = false
    @State private var targetWeightKg: Double = 70

    @State private var customizeTargets = false
    @State private var calories: Double = 2000
    @State private var protein: Double = 120
    @State private var carbs: Double = 220
    @State private var fat: Double = 70
    @State private var fiber: Double = 30
    @State private var waterMl: Double = 2000
    /// Last computed values: the fields only follow the calculation while they still hold them.
    @State private var computedFiber: Double = 30
    @State private var computedWaterMl: Double = 2000

    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var finishTrigger = 0
    @State private var selectionTrigger = 0

    private static let currentYear = Calendar.current.component(.year, from: .now)
    private static let years: [Int] = Array((currentYear - 100)...(currentYear - 10)).reversed()
    /// Weekly rates in % of body weight.
    private static let rates: [Double] = [0.25, 0.5, 0.75, 1.0]

    private var weightKg: Double { Double(weightWhole) + Double(weightTenth) / 10 }
    private var weeklyRateKg: Double { weeklyRatePercent * weightKg / 100 }
    private var age: Int { max(0, Self.currentYear - birthYear) }

    private var computed: GoalCalculator.Targets {
        GoalCalculator.targets(sex: sex, weightKg: weightKg, heightCm: Double(heightCm), age: age,
                               activity: activity, goal: goal, weeklyRateKg: weeklyRateKg)
    }

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome {
                header
            }
            ZStack {
                content
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            footer
        }
        .background(Theme.raised.ignoresSafeArea())
        .foregroundStyle(Theme.textPrimary)
        .tint(Theme.accent)
        .sensoryFeedback(.selection, trigger: selectionTrigger)
        .sensoryFeedback(.success, trigger: finishTrigger)
        .backupImporter(isPresented: $showImporter) { result in
            restore(result)
        }
        .onChange(of: appState.openedFile, initial: true) { _, url in
            guard let url else { return }
            appState.openedFile = nil
            restore(.success(url))
        }
        .alert("Erreur", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .interactiveDismissDisabled()
    }

    // MARK: - Chrome

    private var header: some View {
        GoalFlowHeader(title: "Configuration", progress: Double(step.rawValue) / Double(Step.allCases.count - 1)) {
            go(to: Step(rawValue: step.rawValue - 1) ?? .welcome)
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            PinnedButton(title: primaryTitle, background: Theme.raised, action: advance)
            if step == .welcome {
                Button("Restaurer une sauvegarde") { showImporter = true }
                    .font(Theme.font(16, .medium, relativeTo: .body))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(height: 44)
            }
        }
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Commencer"
        case .summary: return "Terminer"
        default: return "Continuer"
        }
    }

    private func go(to newStep: Step) {
        forward = newStep.rawValue > step.rawValue
        if newStep == .summary { refreshComputedTargets() }
        withAnimation(.quick) { step = newStep }
    }

    private func advance() {
        ProfileKeyboard.dismiss()
        if step == .summary {
            finish()
        } else if let next = Step(rawValue: step.rawValue + 1) {
            go(to: next)
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcomeStep
        case .sex: sexStep
        case .birthYear: birthYearStep
        case .height: heightStep
        case .weight: weightStep
        case .activity: activityStep
        case .goal: goalStep
        case .summary: summaryStep
        }
    }

    private var welcomeStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "fork.knife")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 76, height: 76)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.top, 48)
                VStack(spacing: 8) {
                    Text("ASSIETTE")
                        .font(Theme.screenTitle(30))
                        .tracking(Theme.screenTitleTracking)
                    Text("Suivez vos repas, vos calories et vos macronutriments, simplement et en privé.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 0) {
                    featureRow("magnifyingglass", "Plus de 300 000 aliments",
                               "Base de données ouverte OpenNutrition, disponible hors ligne.")
                    hairline
                    featureRow("barcode.viewfinder", "Scan de code-barres",
                               "Retrouvez un produit en un instant.")
                    hairline
                    featureRow("lock.shield", "Vos données restent sur l'appareil",
                               "Aucun compte, aucun serveur. Exportez quand vous voulez.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { hairline }
                .overlay(alignment: .bottom) { hairline }
                Text("Quelques questions pour calculer vos objectifs quotidiens.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
        }
    }

    /// 1 pt `Theme.separator` line.
    private var hairline: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(height: Theme.hairline)
    }

    private func featureRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(Theme.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 14)
    }

    private func stepTitle(_ title: String, _ subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowQuestion(title)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.row)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 24)
        .padding(.horizontal, 16)
    }

    private var sexStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                stepTitle("Vous êtes…", "Utilisé pour estimer votre métabolisme de base.")
                VStack(spacing: 14) {
                    ForEach(Sex.allCases) { option in
                        ProgramWizardOptionCard(symbol: "person.fill", title: option.label, detail: nil,
                                                isSelected: sex == option) {
                            sex = option
                            selectionTrigger += 1
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var birthYearStep: some View {
        VStack(spacing: 16) {
            stepTitle("Votre année de naissance", "\(age) ans")
            Picker("Année de naissance", selection: $birthYear) {
                ForEach(Self.years, id: \.self) { year in
                    Text(String(year)).tag(year)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .padding(.horizontal, 16)
            Spacer()
        }
    }

    private var heightStep: some View {
        VStack(spacing: 16) {
            stepTitle("Votre taille")
            Text("\(heightCm) cm")
                .font(Theme.font(48, .bold, relativeTo: .largeTitle))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
            Picker("Taille", selection: $heightCm) {
                ForEach(120...220, id: \.self) { cm in
                    Text("\(cm) cm").tag(cm)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .padding(.horizontal, 16)
            Spacer()
        }
    }

    private var weightStep: some View {
        VStack(spacing: 16) {
            stepTitle("Votre poids actuel", "Il sera enregistré comme première pesée.")
            Text("\(Formatters.number(weightKg, maxFractionDigits: 1)) kg")
                .font(Theme.font(48, .bold, relativeTo: .largeTitle))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
            HStack(spacing: 0) {
                Picker("Kilogrammes", selection: $weightWhole) {
                    ForEach(30...250, id: \.self) { kg in
                        Text(String(kg)).tag(kg)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: 120)
                .clipped()
                Text(",").font(Theme.font(22, .bold, relativeTo: .title2))
                Picker("Décimale", selection: $weightTenth) {
                    ForEach(0...9, id: \.self) { d in
                        Text(String(d)).tag(d)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: 80)
                .clipped()
                Text("kg").font(Theme.title).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 16)
            Spacer()
        }
    }

    private var activityStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                stepTitle("Votre niveau d'activité", "En dehors du sport ponctuel, sur une semaine typique.")
                VStack(spacing: 14) {
                    ForEach(ActivityLevel.allCases) { option in
                        ProgramWizardOptionCard(symbol: activitySymbol(option), title: option.label, detail: option.detail,
                                                isSelected: activity == option) {
                            activity = option
                            selectionTrigger += 1
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 16)
        }
    }

    private func activitySymbol(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return "chair.lounge"
        case .light: return "figure.walk"
        case .moderate: return "figure.run"
        case .active: return "figure.strengthtraining.traditional"
        case .veryActive: return "flame"
        }
    }

    private var goalStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                stepTitle("Votre objectif")
                VStack(spacing: 14) {
                    ForEach(WeightGoal.allCases) { option in
                        ProgramWizardOptionCard(symbol: GoalFlowView.symbol(option), title: GoalFlowView.title(option), detail: nil,
                                                isSelected: goal == option) {
                            withAnimation(.quick) { goal = option }
                            selectionTrigger += 1
                        }
                    }
                }
                .padding(.horizontal, 16)

                if goal != .maintain {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(goal == .lose ? "Perte par semaine (% du poids)" : "Prise par semaine (% du poids)")
                                .font(Theme.headline)
                            ToolSegments(options: Self.rates.map { ($0, "\(Formatters.number($0, maxFractionDigits: 2)) %") },
                                         selection: $weeklyRatePercent)
                            Text(rateHint)
                                .font(Theme.caption)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        hairline
                        Toggle("Définir un poids cible", isOn: $hasTargetWeight.animation())
                            .font(Theme.headline)
                        if hasTargetWeight {
                            Stepper(value: $targetWeightKg, in: goal == .lose ? 30...max(30, weightKg - 0.5) : min(250, weightKg + 0.5)...250, step: 0.5) {
                                Text("\(Formatters.number(targetWeightKg, maxFractionDigits: 1)) kg")
                                    .font(Theme.font(20, .medium, relativeTo: .title3))
                                    .monospacedDigit()
                            }
                            if let weeks = weeksToTarget {
                                Text("Environ \(weeks) semaines à ce rythme.")
                                    .font(Theme.caption)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                    .padding(.top, 20)
                    .overlay(alignment: .top) { hairline }
                    .padding(.horizontal, 16)
                    .transition(.opacity)
                }
            }
            .padding(.bottom, 16)
        }
        .onChange(of: goal) { proposeTarget() }
        .onAppear {
            // Back from a corrected weight, the target may be on the wrong side of it.
            if goal == .lose ? targetWeightKg >= weightKg : targetWeightKg <= weightKg { proposeTarget() }
        }
    }

    /// A sensible target weight in the chosen direction.
    private func proposeTarget() {
        if goal == .lose { targetWeightKg = max(30, (weightKg - 5).rounded()) }
        if goal == .gain { targetWeightKg = min(250, (weightKg + 5).rounded()) }
    }

    private var rateHint: String {
        let delta = weeklyRateKg * GoalCalculator.kcalPerKg / 7
        let sign = goal == .lose ? "−" : "+"
        let kg = Formatters.number(weeklyRateKg, maxFractionDigits: 2)
        return "Environ \(kg) kg par semaine, soit \(sign)\(Formatters.kcal(delta)) par jour. 0,5 % du poids par semaine est un bon rythme."
    }

    private var weeksToTarget: Int? {
        guard hasTargetWeight, weeklyRateKg > 0 else { return nil }
        let diff = goal == .lose ? weightKg - targetWeightKg : targetWeightKg - weightKg
        guard diff > 0 else { return nil }
        return Int((diff / weeklyRateKg).rounded(.up))
    }

    private var summaryStep: some View {
        Form {
            Group {
                Section {
                    VStack(spacing: 4) {
                        Text("Votre objectif quotidien")
                            .font(Theme.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Text(Formatters.kcal(calories))
                            .font(Theme.font(44, .bold, relativeTo: .largeTitle))
                            .monospacedDigit()
                        Text("Métabolisme de base \(Formatters.kcal(computed.bmr)) · Dépense estimée \(Formatters.kcal(computed.tdee))")
                            .font(Theme.caption)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textTertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    ProfileMacroSplitView(protein: protein, carbs: carbs, fat: fat)
                }

                Section {
                    Toggle("Ajuster moi-même", isOn: $customizeTargets)
                    if customizeTargets {
                        ProfileNumberField("Calories", value: $calories, unit: "kcal", maxFractionDigits: 0, dot: Theme.calories)
                        ProfileNumberField("Glucides", value: $carbs, unit: "g", maxFractionDigits: 0, dot: Theme.carbs)
                        ProfileNumberField("Protéines", value: $protein, unit: "g", maxFractionDigits: 0, dot: Theme.protein)
                        ProfileNumberField("Lipides", value: $fat, unit: "g", maxFractionDigits: 0, dot: Theme.fat)
                    } else {
                        InfoRow(label: "Glucides", value: CoachingFormat.grams(carbs), dot: Theme.carbs)
                        InfoRow(label: "Protéines", value: CoachingFormat.grams(protein), dot: Theme.protein)
                        InfoRow(label: "Lipides", value: CoachingFormat.grams(fat), dot: Theme.fat)
                    }
                    ProfileNumberField("Fibres", value: $fiber, unit: "g", maxFractionDigits: 0, dot: Theme.fiber)
                    ProfileNumberField("Eau", value: $waterMl, unit: "ml", maxFractionDigits: 0, dot: Theme.water)
                } header: {
                    FormHeader("Objectifs")
                } footer: {
                    FormFooter(customizeTargets
                         ? "Mode manuel : vos objectifs ne seront pas ajustés par le bilan hebdomadaire. Vous pourrez changer de mode dans Programme."
                         : "Point de départ calculé avec la formule de Mifflin-St Jeor. Chaque semaine, le bilan les ajuste selon vos repas et vos pesées.")
                }
            }
            .formRow()
        }
        .appForm()
        .onChange(of: customizeTargets) {
            if !customizeTargets { refreshComputedTargets() }
        }
        .keyboardBar { ProfileKeyboard.dismiss() }
    }

    private func refreshComputedTargets() {
        guard !customizeTargets else { return }
        let t = computed
        calories = t.calories
        protein = t.protein
        carbs = t.carbs
        fat = t.fat
        let newFiber = GoalCalculator.fiberTarget(calories: t.calories), newWater = GoalCalculator.waterTarget(weightKg: weightKg)
        if fiber == computedFiber { fiber = newFiber }
        if waterMl == computedWaterMl { waterMl = newWater }
        computedFiber = newFiber
        computedWaterMl = newWater
    }

    // MARK: - Finish / restore

    private func finish() {
        let profile = UserProfile.current(in: modelContext)
        profile.sex = sex
        profile.birthYear = birthYear
        profile.heightCm = Double(heightCm)
        profile.weightKg = weightKg
        profile.activity = activity
        profile.goal = goal
        profile.weeklyRateKg = weeklyRateKg
        profile.weeklyRatePercent = weightKg > 0 ? weeklyRateKg / weightKg * 100 : weeklyRatePercent
        profile.targetWeightKg = (goal != .maintain && hasTargetWeight) ? targetWeightKg : nil
        // First check-in one week from today, on today's weekday.
        let today = Calendar.current.startOfDay(for: .now)
        profile.lastCheckInDate = today
        profile.checkInWeekday = Calendar.current.component(.weekday, from: today)
        profile.manualTargets = customizeTargets
        if customizeTargets {
            profile.calorieTarget = calories
            profile.proteinTarget = protein
            profile.carbsTarget = carbs
            profile.fatTarget = fat
        } else {
            GoalCalculator.apply(to: profile)
        }
        profile.fiberTarget = fiber
        profile.waterTargetMl = waterMl
        modelContext.insert(WeightEntry(date: .now, kg: weightKg))
        // Start of the goal history (Programme tab).
        let start = CoachingCheckIn(date: today, kindRaw: "program")
        start.expenditure = computed.tdee
        start.trendKg = weightKg
        start.scaleKg = weightKg
        start.goalRaw = goal.rawValue
        start.ratePercent = profile.weeklyRatePercent
        start.calorieTarget = profile.calorieTarget
        start.carbsTarget = profile.carbsTarget
        start.proteinTarget = profile.proteinTarget
        start.fatTarget = profile.fatTarget
        modelContext.insert(start)
        profile.hasCompletedOnboarding = true
        try? modelContext.save()
        finishTrigger += 1
    }

    private func restore(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let backup = try ProfileBackupService.readBackup(at: url)
                guard backup.profile != nil else {
                    try ProfileBackupService.importBackup(backup, mode: .replace, context: modelContext)
                    errorMessage = "Données restaurées, mais la sauvegarde ne contient pas de profil : terminez la configuration."
                    return
                }
                try ProfileBackupService.importBackup(backup, mode: .replace, context: modelContext)
                finishTrigger += 1
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}
