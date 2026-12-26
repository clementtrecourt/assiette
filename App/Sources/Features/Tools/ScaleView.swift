import Charts
import SwiftData
import SwiftUI

/// Puts each jump of the scale next to this person's usual noise. No cause is named: over the
/// data this was designed on, sodium and carbs did not predict the next morning's weight.
struct ScaleView: View {
    private struct Point: Identifiable {
        var day: Date
        var kg: Double
        var average: Double?
        var id: Date { day }
    }

    @Query private var weights: [WeightEntry]
    @State private var selected: Date?

    init() {
        let start = Date.now.startOfDay.adding(days: -200)
        _weights = Query(filter: #Predicate<WeightEntry> { $0.date >= start }, sort: \WeightEntry.date)
    }

    var body: some View {
        let byDay = ToolWeights.byDay(weights)
        let today = Date.now.startOfDay
        let points = (0..<21).reversed().compactMap { offset -> Point? in
            let day = today.adding(days: -offset).startOfDay
            return byDay[day].map { Point(day: day, kg: $0, average: EngineRoadmap.weekAverage(byDay, endingOn: day)) }
        }
        let shown = points.min { a, b in
            guard let selected else { return a.day > b.day }
            return abs(a.day.timeIntervalSince(selected)) < abs(b.day.timeIntervalSince(selected))
        }
        ToolPage(title: AppTool.scale.title) {
            if let shown {
                ToolCard {
                    VStack(spacing: 0) {
                        InfoRow(label: CoachingFormat.capitalized(CoachingFormat.weekdayDay(shown.day)),
                                value: "\(Formatters.number(shown.kg, maxFractionDigits: 2)) kg")
                        if let average = shown.average {
                            InfoRow(label: "Moyenne 7 jours", value: "\(Formatters.number(average, maxFractionDigits: 2)) kg", color: Theme.weight)
                        }
                    }
                }
                ToolCard { chart(points, shown: shown) }
                verdict(shown, byDay: byDay)
                ToolNote("Glissez sur la courbe pour choisir un jour.")
            } else {
                ToolVerdict(title: "Aucune pesée récente", detail: "Pesez-vous le matin, à jeun, pour remplir cette page.")
            }
        }
    }

    private func chart(_ points: [Point], shown: Point) -> some View {
        let values = points.flatMap { [$0.kg, $0.average ?? $0.kg] }
        let low = (values.min() ?? 0) - 0.4, high = (values.max() ?? 1) + 0.4
        return Chart {
            ForEach(points) { point in
                if let average = point.average {
                    LineMark(x: .value("Jour", point.day), y: .value("Moyenne", average))
                        .foregroundStyle(Theme.weight)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                }
            }
            ForEach(points) { point in
                PointMark(x: .value("Jour", point.day), y: .value("Pesée", point.kg))
                    .symbolSize(point.day == shown.day ? 110 : 30)
                    .foregroundStyle(point.day == shown.day ? Theme.textPrimary : Theme.textTertiary)
            }
        }
        .chartYScale(domain: low...high)
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Formatters.locale)).foregroundStyle(Theme.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine().foregroundStyle(Theme.separator)
                AxisValueLabel().foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(height: 200)
        .sensoryFeedback(.selection, trigger: shown.day)
    }

    @ViewBuilder
    private func verdict(_ point: Point, byDay: [Date: Double]) -> some View {
        let before = point.day.adding(days: -1).startOfDay
        if let previous = byDay[before] {
            let change = point.kg - previous
            let title = "\(CoachingFormat.signed(change, digits: 2)) kg depuis la veille"
            if let reading = EngineScaleNoise.read(change, among: EngineScaleNoise.changes(byDay)) {
                let word = switch reading.verdict {
                case .usual: "Banal chez vous"
                case .large: "Un gros saut, déjà vu souvent"
                case .rare: "Un saut rare"
                }
                let trend = point.average.flatMap { now in
                    EngineRoadmap.weekAverage(byDay, endingOn: before).map { " La moyenne 7 jours a bougé de \(CoachingFormat.signed(now - $0, digits: 2)) kg : c'est elle qui compte." }
                } ?? ""
                ToolVerdict(title: title, detail: "\(word) : un écart au moins aussi grand est arrivé \(reading.count) fois sur \(reading.total).\(trend)")
            } else {
                ToolVerdict(title: title, detail: "Encore quelques semaines de pesées pour savoir si c'est habituel chez vous.")
            }
        } else {
            ToolVerdict(title: "Pas de comparaison", detail: "Il manque la pesée de la veille.")
        }
    }
}
