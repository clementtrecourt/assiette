import Foundation

/// Reads the short numbers typed on the inline keypad, using what the person usually enters.
enum EngineTyping {
    struct Weight: Equatable, Sendable {
        /// "72,2–": what is known so far, "–" for the digits still missing.
        var text: String
        /// Known once enough digits are typed.
        var kg: Double?
        /// Too far from the last reading to be saved without asking.
        var needsConfirmation: Bool
    }

    /// Largest change since the last reading saved without asking.
    static let weightTolerance = 2.0

    /// Three digits are enough: after 73.60, "225" can only be 72.25. Typing every digit works too.
    static func weight(_ digits: String, last: Double) -> Weight? {
        guard let first = digits.first?.wholeNumberValue, last >= 20, last < 400 else { return nil }
        let tens = Int(last / 10)
        // Digits of a weight typed in full, two decimals included.
        // Judged on the first digit: around 100 kg the next weight may be on either side.
        let fullLength = last >= 90 && (1...3).contains(first) ? 5 : 4
        let missing: Character = "–"
        func padded(_ length: Int, _ filler: Character) -> String {
            String(digits.prefix(length)) + String(repeating: String(filler), count: max(0, length - digits.count))
        }
        let short = Double(padded(3, "0"))! / 100
        let nearest = (tens - 1...tens + 1).map { Double($0 * 10) + short }.min { abs($0 - last) < abs($1 - last) }!
        // Same first digit as the last weight, and the short reading would be far off.
        let startsInFull = first == String(tens).first?.wholeNumberValue && abs(nearest - last) > weightTolerance

        func result(_ whole: String, _ kg: Double?) -> Weight {
            Weight(text: whole.dropLast(2) + "," + whole.suffix(2), kg: kg,
                   needsConfirmation: kg.map { abs($0 - last) > weightTolerance + 1e-9 } ?? false)
        }
        if digits.count > 3 || startsInFull {
            let kg = digits.count >= fullLength ? Double(digits.prefix(fullLength)).map { $0 / 100 } : nil
            return result(padded(fullLength, missing), kg)
        }
        let kg = (nearest * 100).rounded() / 100
        return result(String(Int(kg / 10 + 1e-9)) + padded(3, missing), digits.count == 3 ? kg : nil)
    }

    /// The reading of `digits` with zeros left out that is nearest to the usual value, on a ratio scale.
    private static func nearest(_ digits: String, usual: Double, factors: [Double]) -> Double {
        guard let value = Double(digits), value > 0 else { return 0 }
        guard usual > 0 else { return value }
        return factors.map { value * $0 }.min { abs(log($0 / usual)) < abs(log($1 / usual)) } ?? value
    }

    /// "47" is 470 g of a food usually eaten by 400 g, and 47 g of one eaten by 50 g. One digit alone
    /// is never stretched: it is about to be followed by another.
    static func grams(_ digits: String, usual: Double) -> Double {
        nearest(digits, usual: usual, factors: digits.count > 1 ? [1, 10] : [1])
    }

    /// Step of the slide gesture for a food usually eaten by `usual` grams.
    static func slideStep(usual: Double) -> Double { usual <= 20 ? 1 : (usual <= 60 ? 5 : 10) }

    /// Quantity under a finger that pressed a food and slid.
    /// - Parameters:
    ///   - along: distance in points on the main axis (positive = more): whole steps, faster when far.
    ///   - across: distance on the other axis, for single grams.
    ///   - magnets: quantities already used for this food. The slide stops on them when it passes near.
    static func slide(from base: Double, usual: Double, along: Double, across: Double, magnets: [Double] = []) -> Double {
        let step = slideStep(usual: usual)
        func count(_ distance: Double, dead: Double, unit: Double, power: Double) -> Double {
            let steps = pow(max(0, abs(distance) - dead) / unit, power).rounded(.down)
            return distance < 0 ? -steps : steps
        }
        let coarse = count(along, dead: 6, unit: 9, power: 1.25), fine = count(across, dead: 26, unit: 9, power: 1)
        guard coarse != 0 || fine != 0 else { return base }
        var grams = coarse == 0 ? base : (base / step).rounded() * step + coarse * step
        if coarse != 0, fine == 0, let magnet = magnets.min(by: { abs($0 - grams) < abs($1 - grams) }),
           magnet != base, abs(magnet - grams) < step * 0.75 {
            grams = magnet
        }
        return min(max(step == 1 ? 1 : 5, grams + fine), 5000)
    }

    /// "24" or "240" is 2,400 kcal for a daily target near 2,600.
    static func dailyCalories(_ digits: String, usual: Double) -> Double {
        nearest(digits, usual: usual, factors: digits.count > 1 && digits.count < 4 ? [1, 10, 100] : [1])
    }
}

/// Foods likely to be logged next, from the journal.
enum EngineSuggestions {
    struct Log: Equatable, Sendable {
        var key: String
        var time: Date
        var grams: Double
    }

    static let window = 30.0

    /// Most likely first. Recent days count more, close hours count much more (replayed on a real
    /// journal, the hour alone lifts the first four guesses from 41 % to 55 % right), a food that usually
    /// follows the last one logged today gets a push, and one already logged today steps back.
    /// - Parameter logs: oldest first.
    static func rank(_ logs: [Log], now: Date, calendar: Calendar = .current) -> [String] {
        let today = calendar.startOfDay(for: now)
        func hour(_ date: Date) -> Double {
            let p = calendar.dateComponents([.hour, .minute], from: date)
            return Double(p.hour ?? 0) + Double(p.minute ?? 0) / 60
        }
        let nowHour = hour(now)
        var score: [String: Double] = [:]
        var loggedToday = Set<String>()
        for log in logs where log.time <= now || calendar.isDate(log.time, inSameDayAs: now) {
            let age = today.timeIntervalSince(calendar.startOfDay(for: log.time)) / 86_400
            guard age <= window else { continue }
            if age < 0.5 { loggedToday.insert(log.key) }
            let gap = abs(hour(log.time) - nowHour)
            let distance = min(gap, 24 - gap)
            score[log.key, default: 0] += pow(0.93, age) * (distance <= 1.5 ? 1 : (distance <= 3 ? 0.45 : 0.15))
        }
        if let last = logs.last, calendar.isDate(last.time, inSameDayAs: now) {
            var follows: [String: Double] = [:]
            for (a, b) in zip(logs, logs.dropFirst()) where a.key == last.key && calendar.isDate(a.time, inSameDayAs: b.time) {
                follows[b.key, default: 0] += 1
            }
            let total = follows.values.reduce(0, +)
            for (key, count) in follows { score[key, default: 0] += 3 * count / (total + 1) }
        }
        for key in loggedToday { score[key, default: 0] *= 0.35 }
        return score.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    struct Ghost: Equatable, Sendable {
        var key: String
        /// Hour of the day it is expected at.
        var hour: Int
    }

    /// Foods to pencil in the rest of today's journal: the likely ones for now, then firm habits
    /// of the coming hours.
    static func ghosts(_ logs: [Log], now: Date, calendar: Calendar = .current, nowLimit: Int = 6, laterLimit: Int = 4) -> [Ghost] {
        let hourNow = calendar.component(.hour, from: now)
        func hour(_ log: Log) -> Int { calendar.component(.hour, from: log.time) }
        let past = logs.filter { !calendar.isDate($0.time, inSameDayAs: now) && now.timeIntervalSince($0.time) <= window * 86_400 }
        // Seen around this hour: otherwise the ranking, which always has an order, would pencil in
        // breakfast at midnight.
        let around = Set(past.filter { abs(hour($0) - hourNow) <= 2 }.map(\.key))
        let current = rank(logs, now: now, calendar: calendar).filter(around.contains).prefix(nowLimit)
        let days = Set(past.map { calendar.startOfDay(for: $0.time) }).sorted().suffix(10)
        guard days.count >= 4, let first = days.first else { return current.map { Ghost(key: $0, hour: hourNow) } }
        let later = Dictionary(grouping: past.filter { $0.time >= first && hour($0) > hourNow + 2 && !current.contains($0.key) }, by: \.key)
            .compactMap { key, logs -> (ghost: Ghost, days: Int)? in
                let count = Set(logs.map { calendar.startOfDay(for: $0.time) }).count
                guard Double(count) >= Double(days.count) * 0.4 else { return nil }
                return (Ghost(key: key, hour: logs.map(hour).sorted()[logs.count / 2]), count)
            }
            .sorted { ($0.days, $1.ghost.key) > ($1.days, $0.ghost.key) }
            .prefix(laterLimit)
        return current.map { Ghost(key: $0, hour: hourNow) } + later.map(\.ghost).sorted { ($0.hour, $0.key) < ($1.hour, $1.key) }
    }

    /// Last distinct quantities of a food, latest first.
    static func quantities(_ logs: [Log], of key: String, limit: Int = 3) -> [Double] {
        var result: [Double] = []
        for log in logs.reversed() where log.key == key && log.grams > 0 {
            if !result.contains(where: { abs($0 - log.grams) < 0.5 }) { result.append(log.grams) }
            if result.count == limit { break }
        }
        return result
    }
}
