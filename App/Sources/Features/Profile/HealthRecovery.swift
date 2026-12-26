import Foundation
import HealthKit

/// Recovery data read from Apple Health (sleep, HRV, resting heart rate, activity) for the
/// server's weekly fatigue check. Kept in a JSON file rather than SwiftData: it is a cache of
/// Health that is re-read at any time, never edited in the app, and only sent with the archive.
/// Not tied to the main thread: this runs each time the app opens.
enum HealthRecovery {
    /// Read on the first sync; later syncs re-read only the last days (Health edits them late).
    private static let historyDays = 365
    private static let refreshDays = 7

    private static let sleepType = HKCategoryType(.sleepAnalysis)
    private static let hrvType = HKQuantityType(.heartRateVariabilitySDNN)
    private static let perMinute = HKUnit.count().unitDivided(by: .minute())

    private enum Field { case hrv, restingHeartRate, steps, activeKcal, respiratoryRate, wristTemperature, vo2Max }
    private static let dailyTypes: [(field: Field, type: HKQuantityType, unit: HKUnit, sum: Bool)] = [
        (.hrv, hrvType, .secondUnit(with: .milli), false),
        (.restingHeartRate, HKQuantityType(.restingHeartRate), perMinute, false),
        (.steps, HKQuantityType(.stepCount), .count(), true),
        (.activeKcal, HKQuantityType(.activeEnergyBurned), .kilocalorie(), true),
        (.respiratoryRate, HKQuantityType(.respiratoryRate), perMinute, false),
        (.wristTemperature, HKQuantityType(.appleSleepingWristTemperature), .degreeCelsius(), false),
        (.vo2Max, HKQuantityType(.vo2Max), HKUnit(from: "ml/kg*min"), false),
    ]

    static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [sleepType]
        for item in dailyTypes { types.insert(item.type) }
        return types
    }

    // MARK: Store

    private static var fileURL: URL {
        URL.applicationSupportDirectory.appending(path: "recovery-days.json")
    }

    static func stored() -> [RecoveryDay] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([RecoveryDay].self, from: data)) ?? []
    }

    private static func save(_ days: [RecoveryDay]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(days).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func erase() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Import

    /// Re-reads the recent days and returns how many days are stored.
    @discardableResult
    static func sync(store: HKHealthStore) async throws -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let previous = stored()
        let since = previous.last.map { min($0.day, today).adding(days: -refreshDays) } ?? today.adding(days: -historyDays)
        // The night ending on `since` starts the evening before.
        let range = HKQuery.predicateForSamples(withStart: since.adding(days: -1), end: today.adding(days: 1))

        var days: [Date: RecoveryDay] = [:]
        func update(_ day: Date, _ change: (inout RecoveryDay) -> Void) {
            var row = days[day] ?? RecoveryDay(day: day)
            change(&row)
            days[day] = row
        }

        let nights = try await sleepNights(range: range, store: store, calendar: calendar)
        for night in nights {
            update(night.day) {
                $0.sleepMinutes = night.asleepMinutes
                $0.inBedMinutes = night.inBedMinutes
                $0.awakeMinutes = night.awakeMinutes
                $0.coreMinutes = night.coreMinutes
                $0.deepMinutes = night.deepMinutes
                $0.remMinutes = night.remMinutes
                $0.sleepStart = night.start
                $0.sleepEnd = night.end
            }
        }

        let hrv = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: hrvType, predicate: range)], sortDescriptors: []
        ).result(for: store)
        let hrvSamples = hrv.map { (date: $0.startDate, value: $0.quantity.doubleValue(for: .secondUnit(with: .milli))) }
        for (day, mean) in RecoveryNights.nightlyMeans(hrvSamples, nights: nights) {
            update(day) { $0.hrvNightMs = (mean * 10).rounded() / 10 }
        }

        for item in dailyTypes {
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: item.type, predicate: range),
                options: item.sum ? .cumulativeSum : .discreteAverage,
                anchorDate: since, intervalComponents: DateComponents(day: 1))
            for statistics in try await query.result(for: store).statistics() {
                guard let quantity = item.sum ? statistics.sumQuantity() : statistics.averageQuantity() else { continue }
                let value = (quantity.doubleValue(for: item.unit) * 100).rounded() / 100
                update(calendar.startOfDay(for: statistics.startDate)) {
                    switch item.field {
                    case .hrv: $0.hrvMs = value
                    case .restingHeartRate: $0.restingHeartRate = value
                    case .steps: $0.steps = value.rounded()
                    case .activeKcal: $0.activeKcal = value.rounded()
                    case .respiratoryRate: $0.respiratoryRate = value
                    case .wristTemperature: $0.wristTemperatureC = value
                    case .vo2Max: $0.vo2Max = value
                    }
                }
            }
        }

        let merged = RecoveryNights.merge(previous, Array(days.values), since: since)
        try save(merged)
        return merged.count
    }

    private static func sleepNights(range: NSPredicate, store: HKHealthStore, calendar: Calendar) async throws -> [SleepNight] {
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: range)], sortDescriptors: []
        ).result(for: store)
        let segments: [SleepSegment] = samples.compactMap { sample in
            guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { return nil }
            let kind: SleepSegment.Kind
            switch value {
            case .inBed: kind = .inBed
            case .asleepUnspecified: kind = .asleep
            case .asleepCore: kind = .core
            case .asleepDeep: kind = .deep
            case .asleepREM: kind = .rem
            case .awake: kind = .awake
            default: return nil
            }
            return SleepSegment(start: sample.startDate, end: sample.endDate, kind: kind,
                                source: sample.sourceRevision.source.bundleIdentifier)
        }
        return RecoveryNights.nights(segments, calendar: calendar)
    }
}
