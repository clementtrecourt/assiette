import Foundation

/// One stretch of the long-term plan. Days are "yyyy-MM-dd" so they never move with the time zone.
struct RoadmapPhase: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    /// First and last day, both included.
    var start: String
    var end: String
    var kcal: Int
    /// Planned weekly change of the 7-day average weight, in kg (negative = loss).
    var slowRate: Double
    var fastRate: Double

    var isGain: Bool { slowRate + fastRate > 0 }
}

enum EngineDayKey {
    /// Gregorian whatever calendar the phone uses.
    private static let gregorian = Calendar(identifier: .gregorian)

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = gregorian
        guard calendar.timeZone != zone else { return calendar }
        calendar.timeZone = zone
        return calendar
    }

    static func string(_ date: Date, zone: TimeZone = .current) -> String {
        let p = calendar(zone).dateComponents([.year, .month, .day], from: date)
        func padded(_ number: Int?, _ length: Int) -> String {
            let digits = String(number ?? 0)
            return String(repeating: "0", count: max(0, length - digits.count)) + digits
        }
        return "\(padded(p.year, 4))-\(padded(p.month, 2))-\(padded(p.day, 2))"
    }

    static func date(_ key: String, zone: TimeZone = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let calendar = calendar(zone)
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              string(date, zone: zone) == key else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func days(from: Date, to: Date, zone: TimeZone = .current) -> Int {
        let calendar = calendar(zone)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }

    static func adding(_ days: Int, to date: Date, zone: TimeZone = .current) -> Date {
        calendar(zone).date(byAdding: .day, value: days, to: date) ?? date
    }
}

enum EngineRoadmap {
    struct Point: Equatable, Sendable {
        var date: Date
        var low: Double
        var high: Double
    }

    struct Projection: Equatable, Sendable {
        var points: [Point] = []
        /// First days the fast and the slow path touch the ceiling during a gain.
        var ceilingEarliest: Date?
        var ceilingLatest: Date?
        /// When that gain was supposed to end.
        var gainEnd: Date?
    }

    /// Straight-line projection from today's 7-day average. Once the ceiling is reached during a
    /// gain, the weight is held there until the next phase, which is what the plan asks for.
    /// - Parameter measuredRate: replaces the planned rate of the current phase (kg/week).
    static func project(phases: [RoadmapPhase], from today: Date, kg: Double, ceilingKg: Double?,
                        measuredRate: Double? = nil, zone: TimeZone = .current) -> Projection {
        let ranges = phases.compactMap { phase -> (phase: RoadmapPhase, start: Date, end: Date)? in
            guard let start = EngineDayKey.date(phase.start, zone: zone),
                  let end = EngineDayKey.date(phase.end, zone: zone), start <= end else { return nil }
            return (phase, start, end)
        }.sorted { $0.start < $1.start }
        guard let last = ranges.map(\.end).max(), last >= today else { return Projection() }

        var projection = Projection(points: [Point(date: today, low: kg, high: kg)])
        var low = kg, high = kg
        var day = today
        while day < last {
            day = EngineDayKey.adding(1, to: day, zone: zone)
            if let range = ranges.first(where: { $0.start <= day && day <= $0.end }) {
                let isCurrent = range.start <= today
                let rates = isCurrent && measuredRate != nil
                    ? (measuredRate!, measuredRate!)
                    : (min(range.phase.slowRate, range.phase.fastRate), max(range.phase.slowRate, range.phase.fastRate))
                low += rates.0 / 7
                high += rates.1 / 7
                if let ceilingKg, range.phase.isGain {
                    if high >= ceilingKg - 1e-9 {
                        high = max(ceilingKg, min(high, kg))
                        if projection.ceilingEarliest == nil { projection.ceilingEarliest = day; projection.gainEnd = range.end }
                    }
                    if low >= ceilingKg - 1e-9 {
                        low = max(ceilingKg, min(low, kg))
                        if projection.ceilingLatest == nil { projection.ceilingLatest = day }
                    }
                }
            }
            projection.points.append(Point(date: day, low: low, high: high))
        }
        return projection
    }

    /// Mean of the readings of the 7 days ending on `day` (nil under 3 readings: too noisy).
    static func weekAverage(_ weights: [Date: Double], endingOn day: Date, zone: TimeZone = .current) -> Double? {
        let values = (0..<7).compactMap { weights[EngineDayKey.adding(-$0, to: day, zone: zone)] }
        return values.count >= 3 ? values.reduce(0, +) / Double(values.count) : nil
    }

    /// Change of the 7-day average over the last 7 days, i.e. the measured kg per week.
    static func measuredRate(_ weights: [Date: Double], on day: Date, zone: TimeZone = .current) -> Double? {
        guard let now = weekAverage(weights, endingOn: day, zone: zone),
              let before = weekAverage(weights, endingOn: EngineDayKey.adding(-7, to: day, zone: zone), zone: zone)
        else { return nil }
        return now - before
    }
}

/// How unusual a day-to-day jump of the scale is for this person.
enum EngineScaleNoise {
    enum Verdict: Equatable, Sendable { case usual, large, rare }

    struct Reading: Equatable, Sendable {
        /// Past jumps at least as large, out of `total`.
        var count: Int
        var total: Int
        var verdict: Verdict
    }

    /// Absolute changes between consecutive days that both have a reading.
    static func changes(_ weights: [Date: Double], zone: TimeZone = .current) -> [Double] {
        weights.compactMap { day, kg in
            weights[EngineDayKey.adding(-1, to: day, zone: zone)].map { abs(kg - $0) }
        }
    }

    /// nil under 20 known jumps: nothing to compare with yet.
    static func read(_ change: Double, among changes: [Double]) -> Reading? {
        guard changes.count >= 20 else { return nil }
        let count = changes.filter { $0 >= abs(change) - 1e-6 }.count
        let share = Double(count) / Double(changes.count)
        return Reading(count: count, total: changes.count, verdict: share > 0.3 ? .usual : (share > 0.1 ? .large : .rare))
    }
}
