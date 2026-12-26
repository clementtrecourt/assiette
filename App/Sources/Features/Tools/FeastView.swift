import SwiftUI
import SwiftData
import UIKit

/// Plans party days: raises their target and, if wanted, spreads the extra over the next days.
struct FeastView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var store = PlanStore.shared
    @State private var start = Date.now.startOfDay
    @State private var count = 1
    @State private var kcal = 3400.0
    @State private var mode = EngineFeast.Mode.light

    /// Plain targets: a day already planned must not feed its own plan again.
    private func base(_ day: Date) -> Double {
        var plain = overrides
        plain.carry = [:]
        plain.corrections = [:]
        plain.dated = [:]
        return profiles.first?.targets(on: day, overrides: plain).calories ?? 2000
    }

    private var feasts: [Date] { (0..<count).map { start.adding(days: $0).startOfDay } }
    private var following: [Date] { (0..<EngineFeast.spreadDays).map { start.adding(days: count + $0).startOfDay } }

    private var plan: EngineFeast.Plan {
        EngineFeast.plan(feasts: feasts.map { (kcal: kcal, base: base($0)) }, following: following.map(base),
                         mode: mode, floor: ProgramPreferences.current.floor.kcal)
    }

    private var upcoming: [(day: Date, kcal: Int)] {
        store.plan.datedTargets
            .compactMap { key, kcal in EngineDayKey.date(key).map { (day: $0, kcal: kcal) } }
            .filter { $0.day >= Date.now.startOfDay }
            .sorted { $0.day < $1.day }
    }

    var body: some View {
        let plan = plan
        ToolPage(title: AppTool.feast.title) {
            ToolCard {
                VStack(spacing: 12) {
                    DatePicker("Premier jour", selection: $start, in: Date.now.startOfDay..., displayedComponents: .date)
                        .tint(Theme.calories)
                    Stepper("Durée : \(ProfileBackup.plural(count, "jour", "jours"))", value: $count, in: 1...4)
                    HStack {
                        Text("Par jour de fête")
                        Spacer()
                        Text(Formatters.kcal(kcal)).font(Theme.headline).monospacedDigit()
                    }
                    Slider(value: $kcal, in: 2000...6000, step: 50)
                        .tint(Theme.textPrimary)
                        .accessibilityLabel("Calories par jour de fête")
                }
            }
            bars(plan)
            ToolSegments(options: [(EngineFeast.Mode.none, "Rien"), (.light, "Léger"), (.full, "Tout")], selection: $mode)
            ToolCard {
                VStack(alignment: .leading, spacing: 0) {
                    InfoRow(label: "Les \(EngineFeast.spreadDays) jours suivants",
                            value: "\(Formatters.kcal(plan.following.first ?? 0)) / jour")
                    InfoRow(label: "Effet durable sur le poids", value: "+\(Formatters.number(plan.kg, maxFractionDigits: 2)) kg")
                    ToolNote("La balance montera bien plus le lendemain : c'est surtout de l'eau et du sel.")
                }
            }
            if !upcoming.isEmpty { planned }
        } footer: {
            PinnedButton(title: "Programmer ces jours", action: save)
        }
    }

    private func bars(_ plan: EngineFeast.Plan) -> some View {
        var values: [(Date, Double, Color)] = feasts.map { ($0, kcal, Theme.fat) }
        for (day, value) in zip(following, plan.following) {
            values.append((day, value, value < base(day) ? Theme.good : Theme.textQuaternary))
        }
        let top = max(values.map(\.1).max() ?? 1, 1)
        return ToolCard {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(values, id: \.0) { day, value, color in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(color)
                            .frame(height: 100 * value / top)
                        Text(CoachingFormat.dayLetters[CoachingFormat.mondayIndex(of: day)])
                            .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(CoachingFormat.weekdayDay(day)) : \(Formatters.kcal(value))")
                }
            }
            .frame(height: 124, alignment: .bottom)
        }
    }

    private var planned: some View {
        ToolCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Déjà programmé").font(Theme.headline)
                ForEach(upcoming, id: \.day) { item in
                    InfoRow(label: CoachingFormat.capitalized(CoachingFormat.shortWeekdayDay(item.day)),
                            value: Formatters.kcal(Double(item.kcal)))
                }
                Button("Tout annuler", role: .destructive) {
                    for item in upcoming { store.plan.datedTargets[EngineDayKey.string(item.day)] = nil }
                }
                .font(Theme.headline)
                .foregroundStyle(Theme.overTarget)
                .padding(.top, 6)
            }
        }
    }

    private func save() {
        var dated = store.plan.datedTargets
        for day in feasts { dated[EngineDayKey.string(day)] = Int(kcal) }
        for (day, value) in zip(following, plan.following) {
            let key = EngineDayKey.string(day)
            // Another party already planned on one of the next days stays as it is.
            if let planned = dated[key], Double(planned) > base(day) { continue }
            dated[key] = mode == .none ? nil : Int(value)
        }
        // Past days keep their target: the weekly balance and the review still read them.
        let oldest = EngineDayKey.string(Date.now.startOfDay.adding(days: -60))
        var updated = store.plan
        updated.datedTargets = dated.filter { $0.key >= oldest }
        store.plan = profiles.first.map { SpecialDays.corrected(updated, profile: $0) } ?? updated
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
