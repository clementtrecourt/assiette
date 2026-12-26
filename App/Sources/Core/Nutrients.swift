import Foundation

/// Nutrients tracked by the app. Raw values are the OpenNutrition keys and the
/// column names in the bundled `foods.sqlite` (see tools/build_db.py — keep in sync).
/// All values are stored per 100 g (or per 100 ml for liquids).
enum NutrientKey: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case calories
    case protein
    case carbohydrates
    case totalFat = "total_fat"
    case saturatedFats = "saturated_fats"
    case monounsaturatedFats = "monounsaturated_fats"
    case polyunsaturatedFats = "polyunsaturated_fats"
    case transFats = "trans_fats"
    case cholesterol
    case dietaryFiber = "dietary_fiber"
    case totalSugars = "total_sugars"
    case addedSugars = "added_sugars"
    case sodium
    case potassium
    case calcium
    case iron
    case magnesium
    case zinc
    case phosphorus
    case vitaminA = "vitamin_a"
    case vitaminC = "vitamin_c"
    case vitaminD = "vitamin_d"
    case vitaminE = "vitamin_e"
    case vitaminK = "vitamin_k"
    case thiamin
    case riboflavin
    case niacin
    case vitaminB6 = "vitamin_b6"
    case folate = "folate_dfe"
    case vitaminB12 = "vitamin_b12"
    case omega3 = "omega_3"
    case caffeine
    case alcohol = "ethyl_alcohol"
    case water

    var id: String { rawValue }

    enum Group: String, CaseIterable, Sendable {
        case energy, macros, fats, carbs, minerals, vitamins, other

        var label: String {
            switch self {
            case .energy: "Énergie"
            case .macros: "Macronutriments"
            case .fats: "Lipides"
            case .carbs: "Glucides"
            case .minerals: "Minéraux"
            case .vitamins: "Vitamines"
            case .other: "Autres"
            }
        }
    }

    /// French display name.
    var label: String {
        switch self {
        case .calories: "Calories"
        case .protein: "Protéines"
        case .carbohydrates: "Glucides"
        case .totalFat: "Lipides"
        case .saturatedFats: "Acides gras saturés"
        case .monounsaturatedFats: "Acides gras mono-insaturés"
        case .polyunsaturatedFats: "Acides gras polyinsaturés"
        case .transFats: "Acides gras trans"
        case .cholesterol: "Cholestérol"
        case .dietaryFiber: "Fibres"
        case .totalSugars: "Sucres"
        case .addedSugars: "Sucres ajoutés"
        case .sodium: "Sodium"
        case .potassium: "Potassium"
        case .calcium: "Calcium"
        case .iron: "Fer"
        case .magnesium: "Magnésium"
        case .zinc: "Zinc"
        case .phosphorus: "Phosphore"
        case .vitaminA: "Vitamine A"
        case .vitaminC: "Vitamine C"
        case .vitaminD: "Vitamine D"
        case .vitaminE: "Vitamine E"
        case .vitaminK: "Vitamine K"
        case .thiamin: "Vitamine B1 (thiamine)"
        case .riboflavin: "Vitamine B2 (riboflavine)"
        case .niacin: "Vitamine B3 (niacine)"
        case .vitaminB6: "Vitamine B6"
        case .folate: "Vitamine B9 (folates)"
        case .vitaminB12: "Vitamine B12"
        case .omega3: "Oméga-3"
        case .caffeine: "Caféine"
        case .alcohol: "Alcool"
        case .water: "Eau"
        }
    }

    /// Short label for compact UI (macro rings, chips).
    var shortLabel: String {
        switch self {
        case .calories: "kcal"
        case .protein: "Prot."
        case .carbohydrates: "Gluc."
        case .totalFat: "Lip."
        case .dietaryFiber: "Fibres"
        case .totalSugars: "Sucres"
        default: label
        }
    }

    /// Unit of the stored value.
    var unit: String {
        switch self {
        case .calories: "kcal"
        case .protein, .carbohydrates, .totalFat, .saturatedFats, .monounsaturatedFats,
             .polyunsaturatedFats, .transFats, .dietaryFiber, .totalSugars, .addedSugars,
             .omega3, .alcohol, .water:
            "g"
        case .cholesterol, .sodium, .potassium, .calcium, .iron, .magnesium, .zinc,
             .phosphorus, .vitaminC, .vitaminE, .thiamin, .riboflavin, .niacin, .vitaminB6,
             .caffeine:
            "mg"
        case .vitaminA, .vitaminD, .vitaminK, .folate, .vitaminB12:
            "µg"
        }
    }

    var group: Group {
        switch self {
        case .calories: .energy
        case .protein, .carbohydrates, .totalFat: .macros
        case .saturatedFats, .monounsaturatedFats, .polyunsaturatedFats, .transFats,
             .cholesterol, .omega3:
            .fats
        case .dietaryFiber, .totalSugars, .addedSugars: .carbs
        case .sodium, .potassium, .calcium, .iron, .magnesium, .zinc, .phosphorus: .minerals
        case .vitaminA, .vitaminC, .vitaminD, .vitaminE, .vitaminK, .thiamin, .riboflavin,
             .niacin, .vitaminB6, .folate, .vitaminB12:
            .vitamins
        case .caffeine, .alcohol, .water: .other
        }
    }

    /// Adult reference daily intake (EU/FDA style), in `unit`. nil = no reference.
    var dailyReference: Double? {
        switch self {
        case .calories: 2000
        case .protein: 50
        case .carbohydrates: 260
        case .totalFat: 70
        case .saturatedFats: 20
        case .dietaryFiber: 30
        case .totalSugars: 90
        case .addedSugars: 50
        case .cholesterol: 300
        case .sodium: 2300
        case .potassium: 3500
        case .calcium: 1000
        case .iron: 14
        case .magnesium: 375
        case .zinc: 10
        case .phosphorus: 700
        case .vitaminA: 800
        case .vitaminC: 80
        case .vitaminD: 15
        case .vitaminE: 12
        case .vitaminK: 75
        case .thiamin: 1.1
        case .riboflavin: 1.4
        case .niacin: 16
        case .vitaminB6: 1.4
        case .folate: 400
        case .vitaminB12: 2.5
        case .caffeine: 400
        default: nil
        }
    }

    /// The four headline nutrients.
    static let macros: [NutrientKey] = [.protein, .carbohydrates, .totalFat]
}

extension NutrientKey {
    /// Position in `allCases`: cases without values are numbered in declaration order.
    var index: Int { Int(unsafeBitCast(self, to: UInt8.self)) }
}

/// A sparse bag of nutrient amounts. Missing key = unknown (not zero).
///
/// One slot per nutrient, NaN when unknown: the screens add up hundreds of these at each change of the
/// journal, and a dictionary of strings made that the slowest part.
struct NutrientValues: Hashable, Sendable {
    private var amounts: [Double]

    private static let unknown = [Double](repeating: .nan, count: NutrientKey.allCases.count)

    init(_ values: [NutrientKey: Double] = [:]) {
        amounts = Self.unknown
        for (key, value) in values { amounts[key.index] = value }
    }

    subscript(_ key: NutrientKey) -> Double? {
        get {
            let amount = amounts[key.index]
            return amount.isNaN ? nil : amount
        }
        set { amounts[key.index] = newValue ?? .nan }
    }

    /// Value or 0 when unknown.
    func value(_ key: NutrientKey) -> Double {
        let amount = amounts[key.index]
        return amount.isNaN ? 0 : amount
    }

    var calories: Double { value(.calories) }
    var protein: Double { value(.protein) }
    var carbs: Double { value(.carbohydrates) }
    var fat: Double { value(.totalFat) }

    var isEmpty: Bool { amounts.allSatisfy(\.isNaN) }
    var knownKeys: [NutrientKey] { NutrientKey.allCases.filter { !amounts[$0.index].isNaN } }

    static func == (lhs: NutrientValues, rhs: NutrientValues) -> Bool {
        zip(lhs.amounts, rhs.amounts).allSatisfy { $0 == $1 || ($0.isNaN && $1.isNaN) }
    }

    func hash(into hasher: inout Hasher) {
        for amount in amounts { hasher.combine(amount.isNaN ? nil : amount) }
    }

    /// Multiply every value by `factor` (e.g. grams / 100 to go from per-100g to a portion).
    func scaled(by factor: Double) -> NutrientValues {
        var copy = self
        for index in copy.amounts.indices { copy.amounts[index] *= factor }
        return copy
    }

    /// Per-100 g values -> amounts for `grams`.
    func forGrams(_ grams: Double) -> NutrientValues { scaled(by: grams / 100) }

    static func + (lhs: NutrientValues, rhs: NutrientValues) -> NutrientValues {
        var result = lhs
        result += rhs
        return result
    }

    static func += (lhs: inout NutrientValues, rhs: NutrientValues) {
        for index in lhs.amounts.indices where !rhs.amounts[index].isNaN {
            lhs.amounts[index] = lhs.amounts[index].isNaN ? rhs.amounts[index] : lhs.amounts[index] + rhs.amounts[index]
        }
    }

    static func sum<S: Sequence>(_ values: S) -> NutrientValues where S.Element == NutrientValues {
        values.reduce(into: NutrientValues()) { $0 += $1 }
    }

    // MARK: Data round-trip (used by SwiftData models)

    /// Raw value of the key -> amount, the stored form.
    private var named: [String: Double] {
        Dictionary(uniqueKeysWithValues: knownKeys.map { ($0.rawValue, amounts[$0.index]) })
    }

    private init(named: [String: Double]) {
        amounts = Self.unknown
        for (name, amount) in named {
            if let key = NutrientKey(rawValue: name) { amounts[key.index] = amount }
        }
    }

    /// JSON encoding (sorted keys so identical values give identical bytes and share one
    /// decode-cache slot). The result is also seeded into the decode cache.
    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let encoded = try? encoder.encode(named) else { return Data() }
        NutrientValuesDecodeCache.shared.insert(self, for: encoded)
        return encoded
    }

    /// Decodes JSON produced by `data`. Decoding is memoized by content: SwiftData models
    /// (JournalEntry.per100, .nutrients…) call this on every access, many times per render,
    /// and JSONDecoder is by far the most expensive part of that path.
    init(data: Data?) {
        guard let data, !data.isEmpty else {
            self.init()
            return
        }
        if let cached = NutrientValuesDecodeCache.shared.lookup(data) {
            self = cached
            return
        }
        self.init(named: (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:])
        NutrientValuesDecodeCache.shared.insert(self, for: data)
    }
}

/// Backups, recipes and the server archive hold `{"storage": {"calories": 52, …}}`.
extension NutrientValues: Codable {
    private enum CodingKeys: String, CodingKey { case storage }

    init(from decoder: Decoder) throws {
        self.init(named: try decoder.container(keyedBy: CodingKeys.self).decode([String: Double].self, forKey: .storage))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(named, forKey: .storage)
    }
}

/// Thread-safe memo of decoded nutrient JSON blobs, keyed by the raw bytes (so it can never
/// return stale values: a changed blob is a different key). Bounded; flushed when full.
final class NutrientValuesDecodeCache: @unchecked Sendable {
    static let shared = NutrientValuesDecodeCache()

    private let lock = NSLock()
    private var storage: [Data: NutrientValues] = [:]
    private let limit = 4096

    func lookup(_ data: Data) -> NutrientValues? {
        lock.lock()
        defer { lock.unlock() }
        return storage[data]
    }

    func insert(_ values: NutrientValues, for data: Data) {
        lock.lock()
        defer { lock.unlock() }
        if storage.count >= limit { storage.removeAll(keepingCapacity: true) }
        storage[data] = values
    }
}
