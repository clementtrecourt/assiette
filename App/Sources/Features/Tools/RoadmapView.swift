import Charts
import SwiftData
import SwiftUI

/// The long-term plan: phases, 7-day average weight, projection and the date a decision is due.
struct RoadmapView: View {
    private struct Measured: Identifiable {
        var date: Date
        var kg: Double
        var id: Date { date }
    }

    @Query private var weights: [WeightEntry]
    @State private var store = PlanStore.shared
    @State private var usesMeasuredRate = false
    @State private var isEditing = false
    @State private var showsScale = false

    init() {
        let start = Date.now.startOfDay.adding(days: -60)
        _weights = Query(filter: #Predicate<WeightEntry> { $0.date >= start }, sort: \WeightEntry.date)
    }

    var body: some View {
        let today = Date.now.startOfDay
        let plan = store.plan
        let byDay = ToolWeights.byDay(weights)
        let average = EngineRoadmap.weekAverage(byDay, endingOn: today)
            ?? EngineRoadmap.weekAverage(byDay, endingOn: today.adding(days: -1).startOfDay)
        let rate = EngineRoadmap.measuredRate(byDay, on: today)
        ToolPage(title: AppTool.roadmap.title) {
            if plan.phases.isEmpty {
                ToolVerdict(title: "Aucun plan", detail: "Ajoutez vos phases (prise, sèche, maintien) avec leurs dates et le rythme visé.")
            } else if let average {
                let projection = EngineRoadmap.project(phases: plan.phases, from: today, kg: average, ceilingKg: plan.ceilingKg,
                                                       measuredRate: usesMeasuredRate ? rate : nil)
                figures(average: average, rate: rate)
                ToolCard { chart(projection, byDay: byDay, today: today) }
                if rate != nil {
                    ToolSegments(options: [(false, "Rythme prévu"), (true, "Rythme mesuré")], selection: $usesMeasuredRate)
                }
                verdict(projection, today: today)
            } else {
                ToolVerdict(title: "Il manque des pesées", detail: "Il faut au moins 3 pesées sur 7 jours pour tracer la suite.")
            }
            if !plan.phases.isEmpty { phases(today) }
            HStack(spacing: 8) {
                Button { isEditing = true } label: { CoachingChipLabel(title: "Modifier le plan", systemImage: "pencil") }
                Button { showsScale = true } label: { CoachingChipLabel(title: "Ma balance", systemImage: "scalemass") }
            }
            .buttonStyle(.plain)
            ToolNote("Projection en ligne droite depuis la moyenne des 7 derniers jours. L'eau et le sel font varier le rythme mesuré, surtout après un gros repas.")
        }
        .slideCover(isPresented: $isEditing) { RoadmapEditor() }
        .slideCover(isPresented: $showsScale) { ScaleView() }
    }

    private func figures(average: Double, rate: Double?) -> some View {
        ToolCard {
            VStack(spacing: 0) {
                ToolRow(label: "Moyenne 7 jours", value: "\(Formatters.number(average, maxFractionDigits: 2)) kg", color: Theme.weight)
                if let rate { ToolRow(label: "Sur une semaine", value: "\(CoachingFormat.signed(rate, digits: 2)) kg") }
                if let ceiling = store.plan.ceilingKg { ToolRow(label: "Plafond de prise", value: CoachingFormat.kg(ceiling)) }
            }
        }
    }

    private func chart(_ projection: EngineRoadmap.Projection, byDay: [Date: Double], today: Date) -> some View {
        let measured = (0...28).reversed().compactMap { offset -> Measured? in
            let day = today.adding(days: -offset).startOfDay
            return EngineRoadmap.weekAverage(byDay, endingOn: day).map { Measured(date: day, kg: $0) }
        }
        // One point a week is enough for straight lines.
        let points = projection.points.enumerated().filter { $0.offset % 3 == 0 || $0.offset == projection.points.count - 1 }.map(\.element)
        var values = measured.map(\.kg) + points.flatMap { [$0.low, $0.high] }
        values += [store.plan.ceilingKg, store.plan.goalLowKg, store.plan.goalHighKg].compactMap { $0 }
        let low = (values.min() ?? 0) - 0.5, high = (values.max() ?? 1) + 0.5
        return Chart {
            ForEach(points, id: \.date) { point in
                AreaMark(x: .value("Jour", point.date), yStart: .value("Bas", point.low), yEnd: .value("Haut", point.high))
                    .foregroundStyle(Theme.weight.opacity(0.35))
            }
            ForEach(points, id: \.date) { point in
                LineMark(x: .value("Jour", point.date), y: .value("Haut", point.high), series: .value("Série", "haut"))
                    .foregroundStyle(Theme.weight.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(measured) { point in
                LineMark(x: .value("Jour", point.date), y: .value("Poids", point.kg), series: .value("Série", "poids"))
                    .foregroundStyle(Theme.weight)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
            if let ceiling = store.plan.ceilingKg {
                RuleMark(y: .value("Plafond", ceiling))
                    .foregroundStyle(Theme.fat)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            if let last = projection.points.last, let goal = store.plan.goalHighKg {
                RuleMark(x: .value("Fin", last.date), yStart: .value("Cible", store.plan.goalLowKg ?? goal - 0.3), yEnd: .value("Cible", goal))
                    .foregroundStyle(Theme.good)
                    .lineStyle(StrokeStyle(lineWidth: 6, lineCap: .round))
            }
        }
        .chartYScale(domain: low...high)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) {
                AxisValueLabel(format: .dateTime.month(.abbreviated).locale(Formatters.locale))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) {
                AxisGridLine().foregroundStyle(Theme.separator)
                AxisValueLabel().foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(height: 210)
        .accessibilityLabel("Poids moyen et projection du plan")
    }

    @ViewBuilder
    private func verdict(_ projection: EngineRoadmap.Projection, today: Date) -> some View {
        if let first = projection.ceilingEarliest, let ceiling = store.plan.ceilingKg {
            let early = projection.gainEnd.map { EngineDayKey.days(from: first, to: $0) } ?? 0
            let when = projection.ceilingLatest.map { $0 == first ? "vers le \(Formatters.shortDate(first))"
                : "entre le \(Formatters.shortDate(first)) et le \(Formatters.shortDate($0))" }
                ?? "au plus tôt le \(Formatters.shortDate(first))"
            ToolVerdict(title: "Plafond atteint \(when)",
                        detail: early > 7
                            ? "\(CoachingFormat.kg(ceiling)) arrive jusqu'à \(early / 7) semaines avant la fin de la prise. Ensuite, le plan passe en maintien."
                            : "\(CoachingFormat.kg(ceiling)) arrive à la fin de la prise, comme prévu.",
                        color: early > 7 ? Theme.fat : Theme.good)
        } else if store.plan.ceilingKg != nil, store.plan.phase(on: today)?.isGain == true {
            ToolVerdict(title: "Sous le plafond", detail: "À ce rythme, la prise se termine avant de l'atteindre.", color: Theme.good)
        }
        if let end = projection.points.last {
            let range = "\(Formatters.number(end.low, maxFractionDigits: 1)) à \(CoachingFormat.kg(end.high))"
            let goal = store.plan.goalHighKg.map { high in
                " Cible : \(Formatters.number(store.plan.goalLowKg ?? high, maxFractionDigits: 1)) à \(CoachingFormat.kg(high))."
            } ?? ""
            ToolVerdict(title: "Arrivée le \(Formatters.shortDate(end.date))", detail: "Environ \(range).\(goal)")
        }
    }

    private func phases(_ today: Date) -> some View {
        let current = store.plan.phase(on: today)?.id
        return ToolCard {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.plan.phases.sorted { $0.start < $1.start }) { phase in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(phase.name).font(Theme.headline)
                            Text([phase.start, phase.end].compactMap { EngineDayKey.date($0) }.map(CoachingFormat.dayYear).joined(separator: " – "))
                                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Text(Formatters.kcal(Double(phase.kcal))).monospacedDigit()
                    }
                    .foregroundStyle(phase.id == current ? Theme.textPrimary : Theme.textSecondary)
                }
            }
        }
    }
}

/// Phases, ceiling and goal of the plan.
private struct RoadmapEditor: View {
    private struct Draft: Identifiable {
        var id = UUID()
        var name = "Prise"
        var start = Date.now.startOfDay
        var end = Date.now.startOfDay.adding(days: 56)
        var kcal = ""
        var slow = ""
        var fast = ""

        init() {}

        init(_ phase: RoadmapPhase) {
            id = phase.id
            name = phase.name
            start = EngineDayKey.date(phase.start) ?? .now
            end = EngineDayKey.date(phase.end) ?? .now
            kcal = String(phase.kcal)
            slow = CustomFoodsNumber.text(phase.slowRate)
            fast = CustomFoodsNumber.text(phase.fastRate)
        }

        var phase: RoadmapPhase? {
            guard let kcal = CustomFoodsNumber.parse(kcal), (800...10000).contains(kcal), start <= end,
                  let slow = RoadmapEditor.signed(slow), let fast = RoadmapEditor.signed(fast) else { return nil }
            return RoadmapPhase(id: id, name: name.isEmpty ? "Phase" : name, start: EngineDayKey.string(start),
                                end: EngineDayKey.string(end), kcal: Int(kcal), slowRate: slow, fastRate: fast)
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var store = PlanStore.shared
    @State private var drafts: [Draft] = []
    @State private var ceiling = ""
    @State private var goalLow = ""
    @State private var goalHigh = ""

    /// Accepts the typographic minus and the plain hyphen.
    static func signed(_ text: String) -> Double? {
        CustomFoodsNumber.parse(text.replacingOccurrences(of: "−", with: "-"))
    }

    private var phases: [RoadmapPhase]? {
        let phases = drafts.compactMap(\.phase).sorted { $0.start < $1.start }
        guard phases.count == drafts.count else { return nil }
        for (a, b) in zip(phases, phases.dropFirst()) where a.end >= b.start { return nil }
        return phases
    }

    var body: some View {
        ToolPage(title: "Mon plan") {
            ForEach($drafts) { $draft in
                ToolCard {
                    VStack(spacing: 10) {
                        HStack {
                            TextField("Nom", text: $draft.name).font(Theme.headline)
                            Button { drafts.removeAll { $0.id == draft.id } } label: { Image(systemName: "trash").frame(width: 36, height: 36) }
                                .foregroundStyle(Theme.textTertiary)
                                .accessibilityLabel("Supprimer \(draft.name)")
                        }
                        DatePicker("Du", selection: $draft.start, displayedComponents: .date)
                        DatePicker("Au", selection: $draft.end, in: draft.start..., displayedComponents: .date)
                        ToolNumberField(label: "Calories", unit: "kcal", text: $draft.kcal)
                        rateField("Rythme lent", $draft.slow)
                        rateField("Rythme rapide", $draft.fast)
                    }
                    .tint(Theme.calories)
                }
            }
            Button {
                var draft = Draft()
                if let last = drafts.map(\.end).max() {
                    draft.start = last.adding(days: 1)
                    draft.end = last.adding(days: 57)
                }
                drafts.append(draft)
            } label: { CoachingChipLabel(title: "Ajouter une phase", systemImage: "plus") }
                .buttonStyle(.plain)
            ToolCard {
                VStack(spacing: 10) {
                    ToolNumberField(label: "Plafond de prise", unit: "kg", text: $ceiling)
                    ToolNumberField(label: "Cible, de", unit: "kg", text: $goalLow)
                    ToolNumberField(label: "à", unit: "kg", text: $goalHigh)
                }
            }
            ToolNote(phases == nil ? "Complétez chaque phase. Deux phases ne peuvent pas se chevaucher."
                     : "Rythmes en kg par semaine, négatifs pour une perte (exemple : -0,4). Le plan sert à la projection : il ne change pas vos objectifs du jour.")
        } footer: {
            ToolButton(title: "Enregistrer", isEnabled: phases != nil, action: save)
        }
        .onAppear(perform: load)
    }

    private func rateField(_ label: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0,15", text: text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .font(Theme.font(18, .bold, relativeTo: .title3))
                .frame(maxWidth: 90)
                .accessibilityLabel(label)
            Text("kg/sem").foregroundStyle(Theme.textTertiary)
        }
    }

    private func load() {
        guard drafts.isEmpty else { return }
        let plan = store.plan
        drafts = plan.phases.sorted { $0.start < $1.start }.map { Draft($0) }
        ceiling = plan.ceilingKg.map { CustomFoodsNumber.text($0) } ?? ""
        goalLow = plan.goalLowKg.map { CustomFoodsNumber.text($0) } ?? ""
        goalHigh = plan.goalHighKg.map { CustomFoodsNumber.text($0) } ?? ""
    }

    private func save() {
        guard let phases else { return }
        var plan = store.plan
        plan.phases = phases
        plan.ceilingKg = ProgressWeightSync.parseKg(ceiling)
        plan.goalLowKg = ProgressWeightSync.parseKg(goalLow)
        plan.goalHighKg = ProgressWeightSync.parseKg(goalHigh)
        store.plan = plan
        dismiss()
    }
}
