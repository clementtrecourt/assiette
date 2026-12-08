import Foundation

/// One day of recovery data read from Apple Health. `day` is the start of the local day; the
/// sleep fields describe the night that ended that morning. Every metric is optional: a watch
/// left on the charger, or a phone without a watch, simply leaves fields empty.
struct RecoveryDay: Codable, Equatable, Sendable {
    var day: Date
    var sleepMinutes: Double?
    var inBedMinutes: Double?
    var awakeMinutes: Double?
    var coreMinutes: Double?
    var deepMinutes: Double?
    var remMinutes: Double?
    var sleepStart: Date?
    var sleepEnd: Date?
    /// Mean of the day's SDNN samples (ms).
    var hrvMs: Double?
    /// Mean of the SDNN samples taken between `sleepStart` and `sleepEnd` (ms).
    var hrvNightMs: Double?
    var restingHeartRate: Double?
    var steps: Double?
    var activeKcal: Double?
    var respiratoryRate: Double?
    /// Absolute sleeping wrist temperature (°C); compare it with its own baseline.
    var wristTemperatureC: Double?
    var vo2Max: Double?

    init(day: Date) { self.day = day }

    var isEmpty: Bool { self == RecoveryDay(day: day) }
}

/// A sleep analysis sample, independent of HealthKit so the night logic is testable on Linux.
struct SleepSegment: Equatable, Sendable {
    enum Kind: Sendable { case inBed, asleep, core, deep, rem, awake }
    var start: Date
    var end: Date
    var kind: Kind
    /// Writing app or device. Several sources record the same night; only one is counted.
    var source: String
}

struct SleepNight: Equatable, Sendable {
    var day: Date
    var asleepMinutes: Double
    var inBedMinutes: Double?
    var awakeMinutes: Double?
    var coreMinutes: Double?
    var deepMinutes: Double?
    var remMinutes: Double?
    var start: Date
    var end: Date
}

enum RecoveryNights {
    /// Groups segments into nights. A night belongs to the day it ends on: a segment counts for
    /// the local day of `start + 12 h`, so 23:00 and 02:00 both land on the next morning.
    /// Segments starting between 12:00 and 18:00 are naps and are left out.
    /// Overlapping sources (watch, phone, third-party apps) would double count, so each night
    /// keeps the one source with the most staged sleep, or the most sleep when none has stages.
    static func nights(_ segments: [SleepSegment], calendar: Calendar = .current) -> [SleepNight] {
        var grouped: [Date: [String: [SleepSegment]]] = [:]
        for segment in segments where segment.end > segment.start {
            let hour = calendar.component(.hour, from: segment.start)
            if (12..<18).contains(hour) { continue }
            let day = calendar.startOfDay(for: segment.start.addingTimeInterval(12 * 3600))
            grouped[day, default: [:]][segment.source, default: []].append(segment)
        }
        return grouped.compactMap { day, sources in
            let candidates = sources.values.compactMap { night(day, $0) }
            return candidates.max { a, b in
                let staged = (a.staged, b.staged)
                return staged.0 != staged.1 ? staged.0 < staged.1 : a.night.asleepMinutes < b.night.asleepMinutes
            }?.night
        }.sorted { $0.day < $1.day }
    }

    private static func night(_ day: Date, _ segments: [SleepSegment]) -> (night: SleepNight, staged: Double)? {
        let asleep = segments.filter { [.asleep, .core, .deep, .rem].contains($0.kind) }
        guard let start = asleep.map(\.start).min(), let end = asleep.map(\.end).max() else { return nil }
        func sum(_ kind: SleepSegment.Kind) -> Double? {
            let parts = segments.filter { $0.kind == kind }
            return parts.isEmpty ? nil : unionMinutes(parts)
        }
        let core = sum(.core), deep = sum(.deep), rem = sum(.rem)
        let night = SleepNight(day: day, asleepMinutes: unionMinutes(asleep), inBedMinutes: sum(.inBed),
                               awakeMinutes: sum(.awake), coreMinutes: core, deepMinutes: deep, remMinutes: rem,
                               start: start, end: end)
        return (night, (core ?? 0) + (deep ?? 0) + (rem ?? 0))
    }

    /// Minutes covered by the union of the segments (overlaps counted once).
    static func unionMinutes(_ segments: [SleepSegment]) -> Double {
        var total = 0.0
        var current: (start: Date, end: Date)?
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            if let open = current, segment.start <= open.end {
                current = (open.start, max(open.end, segment.end))
            } else {
                if let open = current { total += open.end.timeIntervalSince(open.start) }
                current = (segment.start, segment.end)
            }
        }
        if let open = current { total += open.end.timeIntervalSince(open.start) }
        return (total / 60).rounded()
    }

    /// Mean of the samples taken during each night, keyed by night day.
    static func nightlyMeans(_ samples: [(date: Date, value: Double)], nights: [SleepNight]) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for night in nights {
            let values = samples.filter { $0.date >= night.start && $0.date <= night.end }.map(\.value)
            if !values.isEmpty { result[night.day] = values.reduce(0, +) / Double(values.count) }
        }
        return result
    }

    /// Replaces the days from `since` on with `fresh` and keeps the older ones.
    static func merge(_ stored: [RecoveryDay], _ fresh: [RecoveryDay], since: Date) -> [RecoveryDay] {
        (stored.filter { $0.day < since } + fresh.filter { $0.day >= since && !$0.isEmpty })
            .sorted { $0.day < $1.day }
    }
}
