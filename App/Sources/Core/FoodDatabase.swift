import Foundation
import SQLite3

/// Read-only access to the bundled OpenNutrition database (`foods.sqlite`, built by
/// tools/build_db.py). Thread-safe: every call is serialized on an internal lock, so it
/// can be used from any task. Queries are fast (< 20 ms) but prefer calling from a
/// background task (`Task.detached` or an `async` wrapper) for search-as-you-type.
final class FoodDatabase: @unchecked Sendable {
    static let shared = FoodDatabase()

    private var db: OpaquePointer?
    private let lock = NSLock()
    /// Dedicated read-only connection for point lookups (`food(id:)`, `food(barcode:)`) so icon
    /// loading never contends with search-as-you-type on `lock`.
    private var lookupDB: OpaquePointer?
    private let lookupLock = NSLock()

    /// nil when the database could not be opened (e.g. resource missing in a dev build).
    private(set) var openError: String?

    private static let nutrientColumns = NutrientKey.allCases.map(\.rawValue)
    private static let baseColumns =
        "f.id, f.ext_id, f.name, f.brand, f.type, f.ean, f.serving_unit, f.serving_qty, "
        + "f.serving_g, f.is_liquid, f.package_g, "
        + nutrientColumns.map { "f.\($0)" }.joined(separator: ", ")
    /// Column index of `icon` in `selectColumns` (always present: NULL on older databases).
    private static let iconColumn = Int32(11 + nutrientColumns.count)
    /// Column index of `fluent` (Fluent Emoji name), right after `icon`; NULL on older databases.
    private static let fluentColumn = iconColumn + 1

    /// SELECT list shared by every query. Databases built before the `icon` / `fluent`
    /// columns existed get `NULL` instead, so the layout (and `readFood`) never changes.
    private let selectColumns: String
    /// `f.icon, f.fluent` (or `NULL` on older databases) for lightweight icon lookups.
    private let iconColumns: String
    /// `f.name_en, f.staple` (dataset name and staple rank of the foods renamed in French),
    /// or `NULL, 0` on databases built before those columns existed.
    private let stapleColumns: String
    /// True when the database has separate `food_generic_fts` and `food_grocery_fts` tables
    /// (schema 5+); older databases fall back to the single `food_fts` table.
    private let hasSplitFTS: Bool

    /// Small in-memory cache for `food(id:)` (journal rows, icon lookups). Thread-safe.
    private let foodCache: NSCache<NSNumber, FoodDatabaseCachedFood> = {
        let cache = NSCache<NSNumber, FoodDatabaseCachedFood>()
        cache.countLimit = 1000
        return cache
    }()

    init(url: URL? = Bundle.main.url(forResource: "foods", withExtension: "sqlite")) {
        guard let url else {
            openError = "Base d'aliments introuvable dans l'application."
            selectColumns = Self.baseColumns + ", NULL, NULL"
            iconColumns = "NULL, NULL"
            stapleColumns = "NULL, 0"
            hasSplitFTS = false
            return
        }
        var handle: OpaquePointer?
        let uri = "file:\(url.path)?immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        var hasIcon = false
        var hasFluent = false
        var hasStaple = false
        var splitFTS = false
        if sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let handle {
            db = handle
            // Memory-map the read-only immutable database to avoid read() syscalls and page copies.
            sqlite3_exec(handle, "PRAGMA mmap_size = 134217728", nil, nil, nil)
            hasIcon = Self.hasColumn("icon", table: "food", in: handle)
            hasFluent = Self.hasColumn("fluent", table: "food", in: handle)
            hasStaple = Self.hasColumn("name_en", table: "food", in: handle)
                && Self.hasColumn("staple", table: "food", in: handle)
            splitFTS = Self.hasTable("food_generic_fts", in: handle)
                && Self.hasTable("food_grocery_fts", in: handle)
            var second: OpaquePointer?
            if sqlite3_open_v2(uri, &second, flags, nil) == SQLITE_OK, let second {
                sqlite3_exec(second, "PRAGMA mmap_size = 134217728", nil, nil, nil)
                lookupDB = second
            } else {
                sqlite3_close(second)
            }
        } else {
            openError = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite open failed"
            sqlite3_close(handle)
        }
        iconColumns = (hasIcon ? "f.icon" : "NULL") + ", " + (hasFluent ? "f.fluent" : "NULL")
        selectColumns = Self.baseColumns + ", " + iconColumns
        stapleColumns = hasStaple ? "f.name_en, f.staple" : "NULL, 0"
        hasSplitFTS = splitFTS
    }

    private static func hasTable(_ table: String, in db: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
                                 -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, table, -1, Self.transient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// `PRAGMA table_info` check, run once at open time.
    private static func hasColumn(_ column: String, table: String, in db: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(stmt, 1), String(cString: name) == column {
                return true
            }
        }
        return false
    }

    deinit {
        sqlite3_close(lookupDB)
        sqlite3_close(db)
    }

    var isAvailable: Bool { db != nil }

    /// Cached `count`, guarded by `lock` (filled outside `query`, which takes the lock itself).
    private var cachedCount: Int?

    /// Pre-tokenized generic candidates (`type IN (0, 1, 2)`, ~13k rows), loaded once on first
    /// search so typing never joins the 96 MB `food` table or re-tokenizes generic names.
    private var genericCandidates: [Int64: PreparsedCandidate]?
    private let genericLoadLock = NSLock()

    private func loadGenericCandidates() -> [Int64: PreparsedCandidate] {
        genericLoadLock.lock()
        defer { genericLoadLock.unlock() }
        if let cached = genericCandidates { return cached }
        let rows = (try? query(
            "SELECT f.id, f.name, f.brand, f.type, \(stapleColumns) FROM food f WHERE f.type IN (0,1,2)",
            bind: [], Self.readCandidate
        )) ?? []
        var map: [Int64: PreparsedCandidate] = [:]
        map.reserveCapacity(rows.count)
        for row in rows {
            map[row.id] = PreparsedCandidate(row)
        }
        // A failed read must not empty the search for good.
        if !map.isEmpty { genericCandidates = map }
        return map
    }

    /// Number of foods in the database. Safe to read from any thread (the launch prewarm
    /// task and the search sheet may read it concurrently).
    var count: Int {
        lock.lock()
        let cached = cachedCount
        lock.unlock()
        if let cached { return cached }
        let value = (try? query("SELECT count(*) FROM food", bind: []) { sqlite3_column_int64($0, 0) })
            .flatMap(\.first).map(Int.init) ?? 0
        lock.lock()
        cachedCount = value
        lock.unlock()
        return value
    }

    /// Dataset version string, e.g. "OpenNutrition 2025.1".
    lazy var datasetVersion: String = {
        (try? query("SELECT value FROM meta WHERE key='dataset'", bind: []) {
            String(cString: sqlite3_column_text($0, 0))
        })?.first ?? "OpenNutrition"
    }()

    // MARK: - Public API

    /// Full-text search, accent-insensitive; the last word is prefix-matched (search as you
    /// type). French compound names are rewritten ("pommes de terre" -> "potato") and French
    /// words expanded with English equivalents via `FrenchFoodLexicon`, since the dataset is
    /// in English. Ranking (`SearchRanking`): foods whose name matches every word
    /// first, whole words before prefixes, names starting with the query and with few other
    /// words, staples (foods renamed in French) and generic foods before brands.
    /// - Parameter history: food id -> number of times the user logged it; those foods are
    ///   ranked first when they match.
    func search(_ text: String, kinds: Set<FoodKind>? = nil, limit: Int = 60,
                history: [Int64: Int] = [:]) -> [Food] {
        let rewritten = FrenchFoodLexicon.rewritingPhrases(text)
        let typed = Self.searchTerms(for: text)
        // A last word coming from a rewritten phrase is complete ("jambon blanc" -> "ham",
        // which must not match "Hamburger").
        let terms = rewritten == typed.map(\.word).joined(separator: " ")
            ? typed
            : Self.searchTerms(for: rewritten, lastWordIsComplete: typed.last?.word != Self.tokens(of: rewritten).last)
        guard let strict = Self.ftsQuery(terms), limit > 0 else { return [] }
        let allowed = kinds.flatMap { $0.isEmpty ? nil : $0 } ?? Set(FoodKind.allCases)
        let typeList = { (kinds: [FoodKind]) in kinds.map { String($0.rawValue) }.sorted().joined(separator: ",") }
        let allGeneric: Set<FoodKind> = [.everyday, .prepared, .restaurant]
        let generic = allowed.subtracting([.grocery])
        let genericMap = (!generic.isEmpty && hasSplitFTS) ? loadGenericCandidates() : nil
        let ranking = SearchRanking(terms: terms, typedTerms: typed)

        var preparsed: [Int64: PreparsedCandidate] = [:]
        preparsed.reserveCapacity(512)
        var groceryCandidates: [Int64: SearchCandidate] = [:]
        var match = strict
        @discardableResult
        func collectGrocery(_ sql: String) -> Int {
            let rows = (try? query(sql, bind: [.text(match)], Self.readCandidate)) ?? []
            for row in rows { groceryCandidates[row.id] = row }
            return rows.count
        }
        func collectAll() {
            let isSingleLetter = terms.count == 1 && terms[0].word.count == 1
            if hasSplitFTS {
                var genericCount = 0
                if !generic.isEmpty, let genericMap {
                    let rowids = (try? query(
                        "SELECT rowid FROM food_generic_fts WHERE food_generic_fts MATCH ? LIMIT 6000",
                        bind: [.text(match)], { sqlite3_column_int64($0, 0) }
                    )) ?? []
                    genericCount = rowids.count
                    if generic == allGeneric {
                        for id in rowids {
                            if let item = genericMap[id] { preparsed[id] = item }
                        }
                    } else {
                        for id in rowids {
                            if let item = genericMap[id], generic.contains(item.kind) { preparsed[id] = item }
                        }
                    }
                }
                if allowed.contains(.grocery), !isSingleLetter || allowed == [.grocery] {
                    collectGrocery(
                        "SELECT f.id, f.name, f.brand, f.type, \(stapleColumns) "
                        + "FROM (SELECT rowid FROM food_grocery_fts WHERE food_grocery_fts MATCH ? "
                        + "ORDER BY bm25(food_grocery_fts, 10.0, 1.0) LIMIT 400) m "
                        + "JOIN food f ON f.id = m.rowid"
                    )
                }
                if !history.isEmpty {
                    let missing = history.keys.filter { preparsed[$0] == nil && groceryCandidates[$0] == nil }
                        .sorted().prefix(500)
                    if !missing.isEmpty {
                        let ids = missing.map(String.init).joined(separator: ",")
                        if !generic.isEmpty, genericCount >= 6000, let genericMap {
                            let rowids = (try? query(
                                "SELECT rowid FROM food_generic_fts WHERE food_generic_fts MATCH ? AND rowid IN (\(ids))",
                                bind: [.text(match)], { sqlite3_column_int64($0, 0) }
                            )) ?? []
                            for id in rowids {
                                if let item = genericMap[id], generic.contains(item.kind) { preparsed[id] = item }
                            }
                        }
                        if allowed.contains(.grocery) {
                            if isSingleLetter {
                                // `food_grocery_fts` has no 1-char prefix index; scanning 313k rows
                                // for a single letter takes ~170 ms. Check the few logged rows directly.
                                let rows = (try? query(
                                    "SELECT f.id, f.name, f.brand, f.type, \(stapleColumns) FROM food f "
                                    + "WHERE f.id IN (\(ids)) AND f.type = \(FoodKind.grocery.rawValue)",
                                    bind: [], Self.readCandidate
                                )) ?? []
                                for row in rows where ranking.matches(row) {
                                    groceryCandidates[row.id] = row
                                }
                            } else {
                                collectGrocery(
                                    "SELECT f.id, f.name, f.brand, f.type, \(stapleColumns) "
                                    + "FROM (SELECT rowid FROM food_grocery_fts WHERE food_grocery_fts MATCH ? AND rowid IN (\(ids))) m "
                                    + "JOIN food f ON f.id = m.rowid"
                                )
                            }
                        }
                    }
                }
            } else {
                let light = "SELECT f.id, f.name, f.brand, f.type, \(stapleColumns) FROM food_fts "
                    + "JOIN food f ON f.id = food_fts.rowid WHERE food_fts MATCH ?"
                if !generic.isEmpty {
                    collectGrocery(light + " AND f.type IN (\(typeList(Array(generic)))) LIMIT 6000")
                }
                if allowed.contains(.grocery), !isSingleLetter || allowed == [.grocery] {
                    collectGrocery(light + " AND f.type = \(FoodKind.grocery.rawValue) ORDER BY bm25(food_fts, 10.0, 1.0) LIMIT 400")
                }
                if !history.isEmpty {
                    let ids = history.keys.sorted().prefix(500).map(String.init).joined(separator: ",")
                    collectGrocery(light + " AND f.id IN (\(ids)) AND f.type IN (\(typeList(Array(allowed))))")
                }
            }
        }
        collectAll()
        // No food has every word (a word unknown to the dataset: "pavé de saumon" before the
        // lexicon knew "pavé"): any word may match, the ranking puts the best matches first.
        if preparsed.isEmpty, groceryCandidates.isEmpty, terms.count > 1,
           let relaxed = Self.ftsQuery(terms, requireAll: false) {
            match = relaxed
            collectAll()
        }

        var scored: [(Int64, Double)] = []
        scored.reserveCapacity(preparsed.count + groceryCandidates.count)
        for candidate in preparsed.values {
            scored.append((candidate.id, ranking.score(candidate, timesLogged: history[candidate.id] ?? 0)))
        }
        for candidate in groceryCandidates.values {
            scored.append((candidate.id, ranking.score(candidate, timesLogged: history[candidate.id] ?? 0)))
        }
        let best = scored
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .prefix(limit)
            .map(\.0)
        guard !best.isEmpty else { return [] }
        let ids = best.map(String.init).joined(separator: ",")
        let foods = (try? query("SELECT \(selectColumns) FROM food f WHERE f.id IN (\(ids))",
                                bind: [], Self.readFood)) ?? []
        let byId = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return best.compactMap { byId[$0] }
    }

    /// Food by primary key. Results (including misses) are cached in memory.
    func food(id: Int64) -> Food? {
        let key = NSNumber(value: id)
        if let cached = foodCache.object(forKey: key) { return cached.food }
        guard let rows = try? lookupQuery("SELECT \(selectColumns) FROM food f WHERE f.id = ?",
                                          bind: [.int(id)], Self.readFood) else { return nil }
        let food = rows.first
        foodCache.setObject(FoodDatabaseCachedFood(food), forKey: key)
        return food
    }

    /// Illustration basename of a food (see `FoodIconView`), nil when none / unknown id.
    func iconName(forFoodId id: Int64) -> String? {
        iconNames(forFoodId: id).icon
    }

    /// Both icon sources of a food: bundled Fluent Emoji name and OpenNutrition illustration.
    func iconNames(forFoodId id: Int64) -> FoodIconNames {
        if let cached = foodCache.object(forKey: NSNumber(value: id)) {
            return FoodIconNames(fluent: cached.food?.fluent, icon: cached.food?.icon)
        }
        guard let row = try? lookupQuery("SELECT \(iconColumns) FROM food f WHERE f.id = ? LIMIT 1",
                                         bind: [.int(id)], { stmt -> FoodIconNames in
            let icon = sqlite3_column_type(stmt, 0) != SQLITE_NULL
                ? sqlite3_column_text(stmt, 0).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
                : nil
            let fluent = sqlite3_column_type(stmt, 1) != SQLITE_NULL
                ? sqlite3_column_text(stmt, 1).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
                : nil
            return FoodIconNames(fluent: fluent, icon: icon)
        }).first else {
            return FoodIconNames(fluent: nil, icon: nil)
        }
        return row
    }

    /// Batch icon lookup for many food IDs in one lightweight 3-column query.
    func iconNames(forFoodIds ids: [Int64]) -> [Int64: FoodIconNames] {
        var result: [Int64: FoodIconNames] = [:]
        result.reserveCapacity(ids.count)
        var missing: [Int64] = []
        missing.reserveCapacity(ids.count)
        for id in ids where result[id] == nil {
            if let cached = foodCache.object(forKey: NSNumber(value: id)) {
                result[id] = FoodIconNames(fluent: cached.food?.fluent, icon: cached.food?.icon)
            } else {
                missing.append(id)
            }
        }
        guard !missing.isEmpty else { return result }
        let list = missing.map(String.init).joined(separator: ",")
        let rows = (try? lookupQuery("SELECT f.id, \(iconColumns) FROM food f WHERE f.id IN (\(list))",
                                     bind: [], { stmt -> (Int64, FoodIconNames) in
            let id = sqlite3_column_int64(stmt, 0)
            let icon = sqlite3_column_type(stmt, 1) != SQLITE_NULL
                ? sqlite3_column_text(stmt, 1).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
                : nil
            let fluent = sqlite3_column_type(stmt, 2) != SQLITE_NULL
                ? sqlite3_column_text(stmt, 2).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
                : nil
            return (id, FoodIconNames(fluent: fluent, icon: icon))
        })) ?? []
        for (id, names) in rows {
            result[id] = names
        }
        for id in missing where result[id] == nil {
            result[id] = FoodIconNames(fluent: nil, icon: nil)
        }
        return result
    }

    /// Lookup by barcode. Accepts EAN-13, UPC-A (12 digits, zero-padded) and EAN-8.
    func food(barcode: String) -> Food? {
        let digits = barcode.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        var candidates = [digits]
        if digits.count < 13 { candidates.append(String(repeating: "0", count: 13 - digits.count) + digits) }
        if digits.count == 13, digits.hasPrefix("0") { candidates.append(String(digits.dropFirst())) }
        for code in candidates {
            if let f = try? lookupQuery("SELECT \(selectColumns) FROM food f WHERE f.ean = ? LIMIT 1",
                                        bind: [.text(code)], Self.readFood).first {
                return f
            }
        }
        return nil
    }

    // MARK: - Query building

    /// Lowercased, accent-folded words ("Œufs brouillés" -> ["oeufs", "brouilles"]).
    static func tokens(of text: String) -> [String] {
        // Fast path for ASCII names (most of the dataset): ranking tokenizes every candidate.
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var out: [String] = []
            var current: [UInt8] = []
            current.reserveCapacity(16)
            for byte in text.utf8 {
                switch byte {
                case 0x41...0x5A: current.append(byte + 0x20)
                case 0x61...0x7A, 0x30...0x39: current.append(byte)
                default:
                    if !current.isEmpty {
                        out.append(String(decoding: current, as: UTF8.self))
                        current.removeAll(keepingCapacity: true)
                    }
                }
            }
            if !current.isEmpty { out.append(String(decoding: current, as: UTF8.self)) }
            return out
        }
        return text.lowercased()
            .replacingOccurrences(of: "œ", with: "oe")
            .replacingOccurrences(of: "æ", with: "ae")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Query words (stop words removed) with their alternatives. The last word is matched
    /// as a prefix while it is being typed, unless it is a complete French word ("riz" must
    /// not match "Rizo" nor "pain" "Painkiller"). Other words and every translation are
    /// matched as whole words, singular or plural ("egg" matches "Eggs", not "Eggplant").
    static func searchTerms(for text: String, lastWordIsComplete: Bool = false) -> [SearchTerm] {
        let words = tokens(of: text).filter { !FrenchFoodLexicon.stopWords.contains($0) }
        return words.enumerated().map { index, word in
            let isKnown = FrenchFoodLexicon.isKnownWord(word)
            let isPrefix = index == words.count - 1 && !lastWordIsComplete && !isKnown
            var alternatives = isPrefix
                ? [SearchAlternative(tokens: [word], isPrefix: true)]
                : wordForms(word).map { SearchAlternative(tokens: [$0], isPrefix: false) }
            // A complete word that is not French (English, or produced by a phrase rewrite such
            // as "ham") is not translated: prefix translations are only for words being typed.
            let translations = (isPrefix || isKnown) ? FrenchFoodLexicon.translations(for: word) : []
            for translation in translations {
                var phrase = tokens(of: translation)
                guard let last = phrase.popLast() else { continue }
                for form in wordForms(last) {
                    alternatives.append(SearchAlternative(tokens: phrase + [form], isPrefix: false))
                }
            }
            var seen = Set<SearchAlternative>()
            return SearchTerm(word: word, alternatives: alternatives.filter { seen.insert($0).inserted })
        }
    }

    /// The word and its likely singular / plural forms, French and English
    /// ("oeuf" -> oeufs, "berry" -> berries, "tomatoes" -> tomato, "gateau" -> gateaux).
    static func wordForms(_ word: String) -> [String] {
        var forms = [word]
        func add(_ form: String) { if form.count >= 2, !forms.contains(form) { forms.append(form) } }
        guard word.count >= 3, word.allSatisfy(\.isLetter) else { return forms }
        if word.hasSuffix("ies"), word.count > 4 {
            add(String(word.dropLast(3)) + "y")
        } else if word.hasSuffix("es"), word.count > 4,
                  ["s", "x", "z", "ch", "sh", "o"].contains(where: { word.dropLast(2).hasSuffix($0) }) {
            add(String(word.dropLast(2)))
        }
        if word.hasSuffix("aux"), word.count > 4 { add(String(word.dropLast(3)) + "al") }
        if (word.hasSuffix("s") || word.hasSuffix("x")), word.count > 3 {
            add(String(word.dropLast()))
            return forms
        }
        add(word + "s")
        if word.hasSuffix("eau") || word.hasSuffix("eu") { add(word + "x") }
        if word.hasSuffix("al") { add(String(word.dropLast(2)) + "aux") }
        if ["s", "x", "z", "ch", "sh", "o"].contains(where: { word.hasSuffix($0) }) { add(word + "es") }
        if word.hasSuffix("y"), let before = word.dropLast().last, !"aeiou".contains(before) {
            add(String(word.dropLast()) + "ies")
        }
        return forms
    }

    /// FTS5 MATCH expression: every term must match (AND), through any alternative (OR).
    static func ftsQuery(for text: String) -> String? {
        ftsQuery(searchTerms(for: text))
    }

    /// - Parameter requireAll: AND between terms (default), else OR.
    static func ftsQuery(_ terms: [SearchTerm], requireAll: Bool = true) -> String? {
        guard !terms.isEmpty else { return nil }
        return terms.map { term in
            // Tokens are alphanumeric only, so quoting them is always safe.
            let parts = term.alternatives.map { "\"" + $0.tokens.joined(separator: " ") + "\"" + ($0.isPrefix ? "*" : "") }
            return parts.count == 1 ? parts[0] : "(" + parts.joined(separator: " OR ") + ")"
        }.joined(separator: requireAll ? " AND " : " OR ")
    }

    // MARK: - SQLite plumbing

    enum Binding {
        case text(String)
        case int(Int64)
    }

    struct SQLError: Error, CustomStringConvertible {
        let description: String
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func query<T>(_ sql: String, bind: [Binding], _ read: (OpaquePointer) -> T) throws -> [T] {
        try runQuery(sql, bind: bind, on: db, lock: lock, read)
    }

    private func lookupQuery<T>(_ sql: String, bind: [Binding], _ read: (OpaquePointer) -> T) throws -> [T] {
        if let lookupDB {
            return try runQuery(sql, bind: bind, on: lookupDB, lock: lookupLock, read)
        }
        return try runQuery(sql, bind: bind, on: db, lock: lock, read)
    }

    private func runQuery<T>(_ sql: String, bind: [Binding], on handle: OpaquePointer?,
                             lock: NSLock, _ read: (OpaquePointer) -> T) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw SQLError(description: openError ?? "database unavailable") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLError(description: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(stmt) }
        for (i, b) in bind.enumerated() {
            switch b {
            case .text(let s): sqlite3_bind_text(stmt, Int32(i + 1), s, -1, Self.transient)
            case .int(let v): sqlite3_bind_int64(stmt, Int32(i + 1), v)
            }
        }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                out.append(read(stmt))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLError(description: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return out
    }

    /// Row of the light candidate queries of `search` (id, name, brand, type, name_en, staple).
    private static func readCandidate(_ stmt: OpaquePointer) -> SearchCandidate {
        func text(_ i: Int32) -> String? {
            guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let c = sqlite3_column_text(stmt, i) else { return nil }
            return String(cString: c)
        }
        return SearchCandidate(
            id: sqlite3_column_int64(stmt, 0),
            name: text(1) ?? "",
            brand: text(2),
            kind: FoodKind(rawValue: Int(sqlite3_column_int(stmt, 3))) ?? .grocery,
            englishName: text(4),
            stapleRank: Int(sqlite3_column_int(stmt, 5))
        )
    }

    private static func readFood(_ stmt: OpaquePointer) -> Food {
        func text(_ i: Int32) -> String? {
            guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let c = sqlite3_column_text(stmt, i) else { return nil }
            return String(cString: c)
        }
        func double(_ i: Int32) -> Double? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
        }
        var values = NutrientValues()
        for (offset, key) in NutrientKey.allCases.enumerated() {
            values[key] = double(Int32(11 + offset))
        }
        return Food(
            id: sqlite3_column_int64(stmt, 0),
            extId: text(1) ?? "",
            name: text(2) ?? "",
            brand: text(3),
            kind: FoodKind(rawValue: Int(sqlite3_column_int(stmt, 4))) ?? .grocery,
            ean: text(5),
            servingUnit: text(6),
            servingQuantity: double(7),
            servingGrams: double(8),
            isLiquid: sqlite3_column_int(stmt, 9) != 0,
            packageGrams: double(10),
            per100: values,
            icon: text(iconColumn).flatMap { $0.isEmpty ? nil : $0 },
            fluent: text(fluentColumn).flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}

extension FoodDatabase {
    /// Async convenience for UI code.
    func searchAsync(_ text: String, kinds: Set<FoodKind>? = nil, limit: Int = 60,
                     history: [Int64: Int] = [:]) async -> [Food] {
        await Task.detached(priority: .userInitiated) { [self] in
            search(text, kinds: kinds, limit: limit, history: history)
        }.value
    }
}

/// One spelling that can match a query word: a token sequence (a phrase when there are
/// several), the last token matched as a prefix when `isPrefix`.
struct SearchAlternative: Hashable, Sendable {
    var tokens: [String]
    var isPrefix: Bool
}

/// A query word and every alternative that can match it (see `FoodDatabase.searchTerms`).
struct SearchTerm: Hashable, Sendable {
    var word: String
    var alternatives: [SearchAlternative]
}

/// Light row read for ranking, before the full `Food` of the kept results is loaded.
struct SearchCandidate: Sendable {
    let id: Int64
    let name: String
    let brand: String?
    let kind: FoodKind
    /// Dataset (English) name of a staple food renamed in French.
    var englishName: String? = nil
    /// 0 = not a staple, 1 = staple, 2 = reference food of its family ("Œufs entiers").
    var stapleRank: Int = 0
}

/// Pre-tokenized candidate kept in memory for the ~13k generic foods.
struct PreparsedCandidate: Sendable {
    let id: Int64
    let kind: FoodKind
    let stapleRank: Int
    let displayCount: Int
    let isFrench: Bool
    let displayTokens: [String]
    let displayHead: Int
    let englishTokens: [String]?
    let englishHead: Int
    let brandTokens: [String]?

    init(_ candidate: SearchCandidate) {
        var display = candidate.name
        if let b = candidate.brand, display.hasSuffix(" by \(b)") {
            display = String(display.dropLast(b.count + 4))
        }
        id = candidate.id
        kind = candidate.kind
        stapleRank = candidate.stapleRank
        displayCount = display.count
        isFrench = candidate.englishName != nil
        let parsedDisplay = Matcher.tokenizeWithHead(display, headFirst: isFrench)
        displayTokens = parsedDisplay.tokens
        displayHead = parsedDisplay.head
        if let english = candidate.englishName {
            let parsedEnglish = Matcher.tokenizeWithHead(english, headFirst: false)
            englishTokens = parsedEnglish.tokens
            englishHead = parsedEnglish.head
        } else {
            englishTokens = nil
            englishHead = 0
        }
        brandTokens = candidate.brand.map(FoodDatabase.tokens(of:))
    }
}

/// Scores a search candidate from how its name matches the query words (the FTS match
/// may come from alternate names only). Higher is better.
struct SearchRanking: Sendable {
    private let matcher: Matcher
    /// The words as typed, before phrase rewriting ("jambon blanc" rather than "ham"): also
    /// tried on French names.
    private let typedMatcher: Matcher?

    var terms: [SearchTerm] { matcher.terms }

    init(terms: [SearchTerm], typedTerms: [SearchTerm]? = nil) {
        matcher = Matcher(terms: terms)
        typedMatcher = typedTerms.flatMap { $0 == terms || $0.isEmpty ? nil : Matcher(terms: $0) }
    }

    /// How a name matches the query.
    struct NameMatch: Comparable {
        /// 0…1: average match quality per word (whole word 1, prefix or brand only 1/2).
        var quality: Double
        var matchesAll: Bool
        /// A query word is the main word of the name, as a whole word: the first word of a
        /// French name, the last word before the first comma of an English one ("Whole
        /// Milk", "Chicken Breast, Raw").
        var matchesHead: Bool
        /// The first query word is the first word of the name.
        var startsWith: Bool
        /// Name words not matched by the query (stop words excluded).
        var extraWords: Int

        var isExact: Bool { quality == 1 && extraWords == 0 }

        static func < (a: NameMatch, b: NameMatch) -> Bool { a.points < b.points }

        var points: Double {
            var p = quality * 10
            if matchesAll { p += 6 }
            if matchesHead { p += 3 }
            if startsWith { p += 1 }
            p += isExact ? 4 : -0.8 * Double(min(extraWords, 8))
            return p
        }
    }

    func score(_ candidate: SearchCandidate, timesLogged: Int = 0) -> Double {
        var display = candidate.name
        if let b = candidate.brand, display.hasSuffix(" by \(b)") { display = String(display.dropLast(b.count + 4)) }
        let isFrench = candidate.englishName != nil
        let parsedDisplay = Matcher.tokenizeWithHead(display, headFirst: isFrench)
        var nameMatch = matcher.match(name: parsedDisplay.tokens, head: parsedDisplay.head, brand: candidate.brand)
        if let english = candidate.englishName {
            let parsedEnglish = Matcher.tokenizeWithHead(english, headFirst: false)
            nameMatch = max(nameMatch, matcher.match(name: parsedEnglish.tokens, head: parsedEnglish.head, brand: candidate.brand))
        }
        if isFrench, let typedMatcher {
            nameMatch = max(nameMatch, typedMatcher.match(name: parsedDisplay.tokens, head: parsedDisplay.head, brand: candidate.brand))
        }
        return finishScore(nameMatch: nameMatch, kind: candidate.kind, stapleRank: candidate.stapleRank,
                           displayCount: display.count, timesLogged: timesLogged)
    }

    func score(_ candidate: PreparsedCandidate, timesLogged: Int = 0) -> Double {
        var nameMatch = matcher.match(name: candidate.displayTokens, head: candidate.displayHead,
                                      brandTokens: candidate.brandTokens)
        if let englishTokens = candidate.englishTokens {
            nameMatch = max(nameMatch, matcher.match(name: englishTokens, head: candidate.englishHead,
                                                     brandTokens: candidate.brandTokens))
        }
        if candidate.isFrench, let typedMatcher {
            nameMatch = max(nameMatch, typedMatcher.match(name: candidate.displayTokens, head: candidate.displayHead,
                                                          brandTokens: candidate.brandTokens))
        }
        return finishScore(nameMatch: nameMatch, kind: candidate.kind, stapleRank: candidate.stapleRank,
                           displayCount: candidate.displayCount, timesLogged: timesLogged)
    }

    /// True when the candidate's name or brand matches at least one query term (used for
    /// single-letter history lookups to avoid a full FTS scan on `food_grocery_fts`).
    func matches(_ candidate: SearchCandidate) -> Bool {
        var display = candidate.name
        if let b = candidate.brand, display.hasSuffix(" by \(b)") { display = String(display.dropLast(b.count + 4)) }
        let parsed = Matcher.tokenizeWithHead(display, headFirst: candidate.englishName != nil)
        return matcher.match(name: parsed.tokens, head: parsed.head, brand: candidate.brand).quality > 0
    }

    private func finishScore(nameMatch: NameMatch, kind: FoodKind, stapleRank: Int,
                             displayCount: Int, timesLogged: Int) -> Double {
        var s = nameMatch.points
        switch kind {
        case .everyday: s += 4
        case .prepared: s += 2
        case .restaurant: break
        case .grocery: s -= 2
        }
        // Staples, when they are what the query names ("Thon au naturel" for "thon", not for
        // "eau" through "Tuna, Canned in Water").
        if stapleRank > 0, nameMatch.matchesAll {
            if nameMatch.quality == 1, nameMatch.matchesHead {
                s += stapleRank >= 2 ? 9 : 5
            } else {
                s += 2
            }
        }
        if timesLogged > 0 { s += (nameMatch.matchesAll ? 10 : 4) + Double(min(timesLogged, 5)) }
        return s - Double(displayCount) * 0.01
    }
}

/// Matches a name against query terms (see `SearchRanking`).
private struct Matcher: Sendable {
    let terms: [SearchTerm]
    /// Per term and alternative: singular / plural forms of a prefix alternative's last
    /// token, which count as whole words ("egg" typed, "Eggs" in the name).
    private let prefixForms: [[Set<String>]]

    init(terms: [SearchTerm]) {
        self.terms = terms
        prefixForms = terms.map { term in
            term.alternatives.map { alternative in
                guard alternative.isPrefix, let last = alternative.tokens.last else { return [] }
                return Set(FoodDatabase.wordForms(last))
            }
        }
    }

    typealias NameMatch = SearchRanking.NameMatch

    /// Tokenizes a food name and finds its head word index in a single pass.
    static func tokenizeWithHead(_ text: String, headFirst: Bool) -> (tokens: [String], head: Int) {
        if let comma = text.firstIndex(of: ",") {
            let first = FoodDatabase.tokens(of: String(text[..<comma]))
            var all = first
            all.append(contentsOf: FoodDatabase.tokens(of: String(text[comma...])))
            return (all, headFirst ? 0 : max(0, first.count - 1))
        }
        let all = FoodDatabase.tokens(of: text)
        return (all, headFirst ? 0 : max(0, all.count - 1))
    }

    func match(name: [String], head: Int, brand: String?) -> NameMatch {
        match(name: name, head: head, brand: brand, precomputedBrandTokens: nil)
    }

    func match(name: [String], head: Int, brandTokens: [String]?) -> NameMatch {
        match(name: name, head: head, brand: nil, precomputedBrandTokens: brandTokens)
    }

    private func match(name: [String], head: Int, brand: String?, precomputedBrandTokens: [String]?) -> NameMatch {
        guard !terms.isEmpty, !name.isEmpty else {
            return NameMatch(quality: 0, matchesAll: false, matchesHead: false, startsWith: false, extraWords: name.count)
        }
        var brandTokens = precomputedBrandTokens
        var usedBits: UInt64 = 0
        var usedOverflow: [Bool]?
        var total = 0.0
        var matchesAll = true
        var matchesHead = false
        var startsWith = false
        for (index, term) in terms.enumerated() {
            var best = 0.0
            var bestRange: Range<Int>?
            for (a, alternative) in term.alternatives.enumerated() {
                let n = alternative.tokens.count
                guard n > 0, n <= name.count else { continue }
                for start in 0...(name.count - n) {
                    let q = quality(of: alternative, forms: prefixForms[index][a], at: start, in: name)
                    guard q > 0 else { continue }
                    if q == 3, start <= head, head < start + n { matchesHead = true }
                    if q > best || (q == best && start == 0) {
                        best = q
                        bestRange = start..<(start + n)
                    }
                }
            }
            if let range = bestRange {
                if name.count <= 64 {
                    for i in range { usedBits |= (1 &<< i) }
                } else {
                    if usedOverflow == nil { usedOverflow = [Bool](repeating: false, count: name.count) }
                    for i in range { usedOverflow![i] = true }
                }
                if index == 0, range.lowerBound == 0 { startsWith = true }
            } else if brand != nil || brandTokens != nil {
                // Brand-only match ("danone"): counts, but less than the name.
                let tokens = brandTokens ?? FoodDatabase.tokens(of: brand!)
                brandTokens = tokens
                if term.alternatives.contains(where: { alternative in
                    alternative.tokens.allSatisfy { t in tokens.contains { $0 == t || (alternative.isPrefix && $0.hasPrefix(t)) } }
                }) {
                    best = 1.5
                }
            }
            if best == 0 { matchesAll = false }
            total += best
        }
        var extra = 0
        if name.count <= 64 {
            for i in name.indices where (usedBits & (1 &<< i)) == 0 && !FrenchFoodLexicon.stopWords.contains(name[i]) {
                extra += 1
            }
        } else if let usedOverflow {
            for i in name.indices where !usedOverflow[i] && !FrenchFoodLexicon.stopWords.contains(name[i]) {
                extra += 1
            }
        } else {
            for i in name.indices where !FrenchFoodLexicon.stopWords.contains(name[i]) {
                extra += 1
            }
        }
        return NameMatch(quality: total / Double(terms.count * 3), matchesAll: matchesAll,
                         matchesHead: matchesHead, startsWith: startsWith, extraWords: extra)
    }

    /// 3 = whole words (singular or plural), 1.5 = the last token is only the beginning of
    /// a longer name word ("egg" in "Eggplant"), 0 = no match.
    private func quality(of alternative: SearchAlternative, forms: Set<String>, at start: Int, in name: [String]) -> Double {
        var q = 3.0
        let last = alternative.tokens.count - 1
        for (k, want) in alternative.tokens.enumerated() {
            let token = name[start + k]
            if token == want { continue }
            if k == last, alternative.isPrefix {
                if forms.contains(token) { continue }
                if token.hasPrefix(want) { q = 1.5; continue }
            }
            return 0
        }
        return q
    }
}

/// Icon sources of a dataset food, in display order (see `FoodIconView`).
struct FoodIconNames: Hashable, Sendable {
    var fluent: String?
    var icon: String?
}

/// Boxed `food(id:)` result for NSCache (nil = known miss).
final class FoodDatabaseCachedFood {
    let food: Food?

    init(_ food: Food?) {
        self.food = food
    }
}
