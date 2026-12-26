import ImageIO
import SwiftUI
import UIKit

/// Rounded-square tile (Theme.raised2 + 1 pt Theme.separator border) showing a food icon,
/// resolved in this order (see DESIGN.md, "Food icons"):
/// 1. a bundled Fluent Emoji "Flat" icon (asset `FoodEmoji/<name>`, instant, offline) when the
///    food is a clear generic match: `fluent` column of the dataset (tools/map_fluent.py), or
///    `FoodEmojiMatcher` on the name for custom foods, Open Food Facts products, quick adds;
/// 2. the OpenNutrition illustration (webp with alpha, loaded from the OpenNutrition CDN and
///    cached in memory + on disk);
/// 3. for a name none of the above covers (most scanned products, quick adds, recipes, dataset
///    foods without icons): the best icon among the database foods matching the name, the same
///    list the icon picker suggests (`FoodAutoIcon`, resolved once per name and remembered);
/// 4. a bundled generic plate, also shown while loading and offline: a food never shows without
///    an icon.
///
/// When `icon` is nil but `foodId` is given (journal entries, favorites, recents rebuilt
/// from a `JournalEntry`), both icon names are looked up in `FoodDatabase` off the main thread.
struct FoodIconView: View {
    private let icon: String?
    /// Fluent Emoji known at init (item / name match); dataset foods may also get one by id.
    private let fluent: String?
    private let foodId: Int64?
    /// Display name, searched in the database when no other icon is known.
    private let name: String?
    private let size: CGFloat
    /// `FoodItem.id` of the food: looks up the icon the user picked (`FoodIconOverrides`).
    private let overrideKey: String?

    @Environment(\.displayScale) private var displayScale
    @State private var loadedImage: UIImage?
    @State private var loadedFluent: String?
    @State private var loadedKey: String?

    init(icon: String?, size: CGFloat = 40) {
        self.init(icon: icon, foodId: nil, size: size, overrideKey: nil)
    }

    /// - Parameters:
    ///   - name: display name, matched with `FoodEmojiMatcher` when the food is not from the
    ///     bundled dataset (`foodId == nil`) and no `fluent` is given (custom foods, quick adds),
    ///     then searched in the database when nothing else gives an icon.
    ///   - fluent: Fluent Emoji name already known (e.g. `FoodItem.fluent`).
    ///   - overrideKey: `FoodItem.id`, for the icon the user picked by hand (wins over all).
    init(icon: String?, foodId: Int64?, size: CGFloat = 40,
         name: String? = nil, fluent: String? = nil, overrideKey: String?) {
        self.overrideKey = overrideKey
        self.icon = (icon?.isEmpty ?? true) ? nil : icon
        if let fluent, !fluent.isEmpty {
            self.fluent = fluent
        } else if foodId == nil, let name {
            self.fluent = FoodEmojiMatcher.match(name: name)
        } else {
            self.fluent = nil
        }
        self.foodId = foodId
        self.name = name
        self.size = size
    }

    init(item: FoodItem, size: CGFloat = 40) {
        self.init(icon: item.icon,
                  foodId: item.source == .openNutrition ? item.ref.flatMap { Int64($0) } : nil,
                  size: size,
                  name: item.name,
                  fluent: item.fluent,
                  overrideKey: item.id)
    }

    /// Illustration side (~90 % of the frame).
    private var imageSide: CGFloat { (size * 0.9).rounded() }

    /// Fluent emojis fill their whole canvas: drawn a bit smaller to match the illustrations.
    private var emojiSide: CGFloat { (size * 0.8).rounded() }

    private var pixelSide: Int { max(Int((imageSide * max(displayScale, 1)).rounded()), 1) }

    /// Identity of the image to show: changes when the row is reused for another food.
    private var taskKey: String {
        "\(manualChoice ?? "")|\(icon ?? "")|\(fluent ?? "")|\(foodId.map { String($0) } ?? "")|\(pixelSide)"
    }

    /// Names known synchronously from the database cache (only looked up when `icon` is nil).
    private var cachedNames: FoodIconNames? {
        guard icon == nil, let foodId else { return nil }
        return FoodIconLoader.cachedIconNames(forFoodId: foodId)
    }

    /// Icon picked by hand for this food (observed: views update as soon as it changes):
    /// a Fluent Emoji name, or "on:<basename>" for an OpenNutrition illustration.
    private var manualChoice: String? {
        guard let overrideKey else { return nil }
        return FoodIconOverrides.shared.icon(for: overrideKey)
    }

    private var manualFluent: String? {
        guard let choice = manualChoice, FoodIconOverrides.illustration(choice) == nil else { return nil }
        return choice
    }

    private var manualIllustration: String? {
        manualChoice.flatMap(FoodIconOverrides.illustration)
    }

    /// Bundled Fluent Emoji to show, if any (asset checked, so a stale name falls through).
    private var displayedFluent: String? {
        if manualIllustration != nil { return nil }
        if let manualFluent, FoodEmojiMatcher.hasAsset(manualFluent) { return manualFluent }
        if let fluent, FoodEmojiMatcher.hasAsset(fluent) { return fluent }
        if let name = cachedNames?.fluent, FoodEmojiMatcher.hasAsset(name) { return name }
        if loadedKey == taskKey, let name = loadedFluent, FoodEmojiMatcher.hasAsset(name) { return name }
        return nil
    }

    /// Image available synchronously (memory cache), so cached icons never flash.
    private var cachedImage: UIImage? {
        guard let name = manualIllustration ?? icon ?? cachedNames?.icon else { return nil }
        return FoodIconLoader.memoryImage(name: name, pixelSide: pixelSide)
    }

    var body: some View {
        let emoji = displayedFluent
        let image = emoji == nil ? (cachedImage ?? (loadedKey == taskKey ? loadedImage : nil)) : nil
        // Only schedule the async task when nothing is available synchronously.
        let pendingKey: String? = (emoji == nil && image == nil) ? taskKey : nil
        // Bare icon, no tile (MacroFactor-style lists).
        ZStack {
            if let emoji {
                Image(FoodEmojiMatcher.assetName(emoji))
                    .resizable()
                    .scaledToFit()
                    .frame(width: emojiSide, height: emojiSide)
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: imageSide, height: imageSide)
            } else {
                Image(FoodEmojiMatcher.assetName(FoodAutoIcon.generic))
                    .resizable()
                    .scaledToFit()
                    .frame(width: emojiSide, height: emojiSide)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: pendingKey) {
            guard let key = pendingKey else { return }
            await load(key: key)
        }
    }

    private func load(key: String) async {
        if displayedFluent != nil || cachedImage != nil { return }
        var name = manualIllustration ?? icon
        if name == nil, let foodId {
            let names = await FoodIconLoader.shared.iconNames(forFoodId: foodId)
            guard !Task.isCancelled else { return }
            if let emoji = names.fluent, FoodEmojiMatcher.hasAsset(emoji) {
                loadedFluent = emoji
                loadedImage = nil
                loadedKey = key
                return
            }
            name = names.icon
        }
        if name == nil, let searched = self.name {
            switch await FoodAutoIcon.shared.icon(for: searched) {
            case .emoji(let emoji):
                guard !Task.isCancelled else { return }
                loadedFluent = emoji
                loadedImage = nil
                loadedKey = key
                return
            case .illustration(let illustration):
                name = illustration
            case nil:
                break
            }
        }
        guard let name, !Task.isCancelled else { return }
        let image = await FoodIconLoader.shared.image(name: name, pixelSide: pixelSide)
        guard !Task.isCancelled else { return }
        loadedImage = image
        loadedFluent = nil
        loadedKey = key
    }
}

/// Shared icon loader: de-duplicates in-flight downloads, decodes + downscales once per
/// display size off the main thread, caches decoded images in memory (NSCache) and raw
/// webp files in Caches/FoodIcons/<basename>.webp.
actor FoodIconLoader {
    static let shared = FoodIconLoader()

    private static let baseURL = "https://drd3kry2ubqnc.cloudfront.net/"

    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    /// foodId -> icon names (Fluent Emoji + OpenNutrition illustration; nil = none).
    private static let namesCache: NSCache<NSNumber, FoodIconNamesBox> = {
        let cache = NSCache<NSNumber, FoodIconNamesBox>()
        cache.countLimit = 2000
        return cache
    }()

    private var inFlight: [String: Task<FoodIconLoadResult, Never>] = [:]
    /// Names the CDN answered with an error (e.g. 404): not retried during this session.
    private var missing: Set<String> = []

    private static func cacheKey(name: String, pixelSide: Int) -> String { "\(name)@\(pixelSide)" }

    // MARK: Synchronous cache peeks (thread-safe, NSCache)

    static func memoryImage(name: String, pixelSide: Int) -> UIImage? {
        images.object(forKey: cacheKey(name: name, pixelSide: pixelSide) as NSString)
    }

    /// nil when not looked up yet (a looked-up food without icons has both names nil).
    static func cachedIconNames(forFoodId id: Int64) -> FoodIconNames? {
        namesCache.object(forKey: NSNumber(value: id))?.names
    }

    // MARK: Loading

    /// Icon names of a bundled food, resolved from the database off the main thread.
    func iconNames(forFoodId id: Int64) async -> FoodIconNames {
        if let cached = Self.cachedIconNames(forFoodId: id) { return cached }
        let names = await Task.detached(priority: .utility) {
            FoodDatabase.shared.iconNames(forFoodId: id)
        }.value
        Self.namesCache.setObject(FoodIconNamesBox(names), forKey: NSNumber(value: id))
        return names
    }

    /// Resolves icon names for many foods in one SQLite query so lists don't fire one query per row.
    @discardableResult
    func prefetchIconNames(forFoodIds ids: [Int64]) async -> Bool {
        var missing: [Int64] = []
        var seen = Set<Int64>()
        for id in ids where seen.insert(id).inserted {
            if Self.cachedIconNames(forFoodId: id) == nil { missing.append(id) }
        }
        guard !missing.isEmpty else { return false }
        let fetched = await Task.detached(priority: .utility) {
            FoodDatabase.shared.iconNames(forFoodIds: missing)
        }.value
        for (id, names) in fetched {
            Self.namesCache.setObject(FoodIconNamesBox(names), forKey: NSNumber(value: id))
        }
        return true
    }

    func image(name: String, pixelSide: Int) async -> UIImage? {
        let key = Self.cacheKey(name: name, pixelSide: pixelSide)
        if let image = Self.images.object(forKey: key as NSString) { return image }
        if missing.contains(name) { return nil }
        if let task = inFlight[key] { return await task.value.image }

        let task = Task.detached(priority: .utility) { () -> FoodIconLoadResult in
            await FoodIconLoader.fetch(name: name, pixelSide: pixelSide)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let image = result.image {
            Self.images.setObject(image, forKey: key as NSString)
        } else if result.notFound {
            missing.insert(name)
        }
        return result.image
    }

    // MARK: Disk + network (nonisolated, runs on a background task)

    private static let directory: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("FoodIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func safeName(_ name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" })
    }

    private static func fetch(name: String, pixelSide: Int) async -> FoodIconLoadResult {
        let file = directory?.appendingPathComponent(safeName(name) + ".webp")
        if let file, let data = try? Data(contentsOf: file), let image = decode(data, pixelSide: pixelSide) {
            return FoodIconLoadResult(image: image, notFound: false)
        }
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: baseURL + encoded + "@4x.webp") else {
            return FoodIconLoadResult(image: nil, notFound: true)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let fetched: (Data, URLResponse)? = try? await URLSession.shared.data(for: request)
        guard let fetched else {
            return FoodIconLoadResult(image: nil, notFound: false) // offline: retry later
        }
        let data = fetched.0
        let status = (fetched.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let image = decode(data, pixelSide: pixelSide) else {
            return FoodIconLoadResult(image: nil, notFound: (400..<500).contains(status) || status == 200)
        }
        if let file {
            try? data.write(to: file, options: .atomic)
        }
        return FoodIconLoadResult(image: image, notFound: false)
    }

    /// Decodes and downscales the webp in one ImageIO pass off the main thread, forcing immediate
    /// decompression so Core Animation never stalls on first composite.
    private static func decode(_ data: Data, pixelSide: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSide,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }
}

/// Result of one icon fetch (`notFound` = do not retry this session). Unchecked: UIImage is
/// immutable once rendered, and `Task` requires a Sendable result.
struct FoodIconLoadResult: @unchecked Sendable {
    let image: UIImage?
    let notFound: Bool
}

/// Boxed `FoodIconNames` for NSCache.
final class FoodIconNamesBox {
    let names: FoodIconNames

    init(_ names: FoodIconNames) {
        self.names = names
    }
}

// MARK: - Fluent Emoji

/// Conservative name -> bundled Fluent Emoji matcher for foods that do not come from the
/// dataset (custom foods, recipes, Open Food Facts products, quick adds, journal entries).
/// French and English. Dataset foods use the `fluent` column computed at build time by
/// tools/map_fluent.py instead.
///
/// A name matches a rule only when it contains one of the rule's head phrases and every
/// other word is a harmless modifier (cooking state, variety, size, quantity, stop word):
/// "Banane", "2 œufs durs", "Riz basmati cuit", "Blanc de poulet", "Filet de saumon",
/// "Chicken breast" match; "Pain à la banane", "Salade de riz", "Lait au chocolat",
/// "Egg salad sandwich", "Crêpe poulet champignons" do not (they keep the generic icon).
enum FoodEmojiMatcher {
    /// Asset catalog name of a Fluent icon (folder `FoodEmoji` provides a namespace).
    static func assetName(_ name: String) -> String { "FoodEmoji/" + name }

    /// Whether the asset exists in the app bundle (cached; false for unknown names).
    static func hasAsset(_ name: String) -> Bool {
        let key = name as NSString
        if let known = assetCache.object(forKey: key) { return known.boolValue }
        let loaded = UIImage(named: assetName(name))
        if let loaded { imageCache.setObject(loaded, forKey: key) }
        let exists = loaded != nil
        assetCache.setObject(NSNumber(value: exists), forKey: key)
        return exists
    }

    /// Cached UIImage of a bundled Fluent Emoji (avoids repeated asset-catalog lookups while scrolling).
    static func image(_ name: String) -> UIImage? {
        let key = name as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        if let known = assetCache.object(forKey: key), !known.boolValue { return nil }
        let loaded = UIImage(named: assetName(name))
        assetCache.setObject(NSNumber(value: loaded != nil), forKey: key)
        if let loaded { imageCache.setObject(loaded, forKey: key) }
        return loaded
    }

    /// Fluent icon name (e.g. "banana", "cooked_rice") or nil when the name is not a clear
    /// generic food. Cached per name.
    static func match(name: String) -> String? {
        let key = name as NSString
        if let cached = matchCache.object(forKey: key) {
            let value = cached as String
            return value.isEmpty ? nil : value
        }
        let result = match(tokens: tokens(of: name))
        matchCache.setObject((result ?? "") as NSString, forKey: key)
        return result
    }

    /// Every icon a rule can return (tests check that each one is bundled).
    static var allIcons: Set<String> { Set(rules.map(\.icon)) }

    /// Rule icons in rule order (may repeat; the icon picker de-duplicates).
    static var ruleIcons: [String] { rules.map(\.icon) }

    /// icon -> every head word of its rules (icon picker search).
    static let ruleWords: [String: [String]] = rules.reduce(into: [:]) { result, rule in
        result[rule.icon, default: []] += rule.heads.flatMap { $0 }
    }

    // MARK: Normalisation

    /// Lowercased, accent-free, singular tokens: "Œufs durs" -> ["oeuf", "dur"].
    static func tokens(of text: String) -> [String] {
        FoodDatabase.tokens(of: text)
            .map { $0 == "pates" ? "pasta" : singular($0) }
    }

    /// Crude singular applied identically to rules and names: eggs -> egg, tomatoes -> tomato,
    /// cherries -> cherry, oeufs -> oeuf, gateaux -> gateau.
    static func singular(_ word: String) -> String {
        let n = word.count
        if n > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if n > 4, word.hasSuffix("oes") || word.hasSuffix("ches") || word.hasSuffix("shes") {
            return String(word.dropLast(2))
        }
        if n > 3, (word.hasSuffix("s") && !word.hasSuffix("ss")) || word.hasSuffix("x") {
            return String(word.dropLast())
        }
        return word
    }

    // MARK: Matching

    private struct Rule {
        let icon: String
        let heads: [[String]]
        let modifiers: Set<String>
        /// Global modifiers that do not apply to this rule ("frozen cappuccino" is not hot).
        let excluded: Set<String>
    }

    private static func words(_ text: String) -> Set<String> { Set(tokens(of: text)) }

    private static func rule(_ icon: String, _ heads: String, _ modifiers: String = "",
                             except excluded: String = "") -> Rule {
        Rule(icon: icon,
             heads: heads.components(separatedBy: "|").map { tokens(of: $0) }.filter { !$0.isEmpty },
             modifiers: words(modifiers),
             excluded: words(excluded))
    }

    /// Articles, prepositions and quantity words, ignored around the head.
    private static let stopWords = words("""
        de du des d la le les l au aux a en un une of
        g gr kg ml cl oz portion part tranche piece bol verre tasse serving slice
        """)

    /// Words that never change what a generic food looks like.
    private static let globalModifiers = words("""
        cuit cuite cru crue frais fraiche nature bio biologique maison entier entiere gros grosse
        petit petite moyen moyenne surgele surgelee vapeur grille grillee roti rotie poele poelee
        bouilli bouillie tranche tranchee coupe coupee
        raw cooked fresh frozen organic plain whole large medium small homemade boiled grilled
        roasted baked steamed sliced chopped diced boneless skinless ripe natural mini
        """)

    /// Ordered: specific phrases first ("pomme de terre" before "pomme", "fromage blanc"
    /// before "fromage", "oeuf au plat" before "oeuf").
    private static let rules: [Rule] = [
        // Eggs
        rule("cooking", "oeuf au plat|oeuf sur le plat|oeuf plat|fried egg"),
        rule("egg", "oeuf|egg", "dur coque mollet poche brouille plein air hard soft boiled poached scrambled free range brown white"),
        // Fruit
        rule("green_apple", "pomme verte|granny smith|pomme granny|granny smith apple|green apple"),
        rule("roasted_sweet_potato", "patate douce|sweet potato"),
        rule("potato", "pomme de terre|patate|potato", "four rissolee nouvelle grenaille russet red"),
        rule("red_apple", "pomme|apple", "rouge gala golden fuji pink lady red delicious honeycrisp"),
        rule("banana", "banane|banana"),
        rule("strawberry", "fraise|strawberry"),
        rule("blueberries", "myrtille|blueberry"),
        rule("cherries", "cerise|cherry"),
        // Bare "raisin" is ambiguous (French grape, English raisins): colour required.
        rule("grapes", "grape|raisin blanc|raisin noir|raisin rouge|raisin vert|grain de raisin",
             "red green white black seedless"),
        rule("watermelon", "pasteque|watermelon"),
        rule("melon", "melon|cantaloup|cantaloupe|honeydew", "charentais jaune"),
        rule("tangerine", "orange|clementine|mandarine|tangerine|mandarin", "sanguine navel blood"),
        rule("lime", "citron vert|lime"),
        rule("lemon", "citron|lemon", "jaune"),
        rule("pineapple", "ananas|pineapple"),
        rule("mango", "mangue|mango"),
        rule("peach", "peche|nectarine|brugnon|peach", "jaune blanche plate"),
        rule("pear", "poire|pear", "williams conference"),
        rule("kiwi_fruit", "kiwi|kiwifruit", "jaune gold"),
        rule("coconut", "noix de coco|coco|coconut"),
        rule("avocado", "avocat|avocado", "hass"),
        rule("olive", "olive", "verte noire green black kalamata denoyautee pitted"),
        // Vegetables
        rule("tomato", "tomate|tomato|tomate cerise|cherry tomato", "cerise grappe roma cherry"),
        rule("carrot", "carotte|carrot", "rapee rape grated baby"),
        rule("cucumber", "concombre|cucumber"),
        rule("eggplant", "aubergine|eggplant"),
        rule("broccoli", "brocoli|broccoli"),
        rule("leafy_green", "epinard|kale|chou kale|laitue|roquette|mache|blette|spinach|lettuce|arugula", "pousse jeune baby"),
        rule("green_salad", "salade verte|salade|salad|green salad|side salad|garden salad", "verte mixte green side garden mixed"),
        rule("onion", "oignon|onion", "rouge jaune blanc red yellow white"),
        rule("garlic", "ail|gousse d ail|garlic"),
        rule("brown_mushroom", "champignon|champignon de paris|mushroom", "paris blanc brun button"),
        rule("bell_pepper", "poivron|bell pepper", "rouge vert jaune red green yellow"),
        rule("hot_pepper", "piment|jalapeno|chili pepper", "rouge vert red green"),
        rule("ear_of_corn", "mais|epi de mais|corn|corn on the cob", "doux sweet"),
        rule("pea_pod", "petit poi|poi|pois gourmand|edamame|green pea|pea", "gourmand"),
        rule("beans", "haricot rouge|haricot noir|haricot blanc|flageolet|kidney bean|black bean|pinto bean|red bean"),
        rule("peanuts", "cacahuete|arachide|peanut", "sale grillee salted"),
        // Bread & bakery
        rule("baguette_bread", "baguette|baguette tradition", "tradition blanche"),
        rule("croissant", "croissant", "beurre butter"),
        rule("bagel", "bagel"),
        rule("bread", "pain|bread|toast",
             "complet blanc mie seigle cereale campagne levain grille tranche white wheat whole grain multigrain rye sourdough"),
        rule("pancakes", "pancake"),
        rule("waffle", "gaufre|waffle"),
        rule("doughnut", "donut|doughnut|beignet", "glace sucre glazed"),
        rule("cookie", "cookie", "chocolat chocolate chip"),
        rule("shortcake", "gateau|cake|cheesecake", "chocolat chocolate vanille vanilla"),
        rule("pie", "tarte|pie", "pomme apple"),
        // Dairy
        rule("bowl_with_spoon", "fromage blanc|yaourt|yogourt|yoghourt|yogurt|yoghurt|skyr|porridge|flocon d avoine|oatmeal",
             "grec grecque greek nature brebis chevre vache 0 maigre"),
        rule("glass_of_milk", "lait|milk",
             "demi ecreme entier vache avoine soja amande lactose sans skim skimmed semi low fat reduced oat soy almond"),
        rule("cheese_wedge", "fromage|cheese|emmental|comte|gruyere|cheddar|gouda|parmesan|beaufort|cantal|mimolette|edam",
             "rape affine vieux chevre brebis aged sharp goat"),
        rule("butter", "beurre|butter", "doux demi sel salted unsalted"),
        // Meat & fish
        rule("bacon", "bacon"),
        rule("poultry_leg", "poulet|dinde|chicken|turkey|cuisse de poulet|blanc de poulet|aile de poulet|pilon de poulet",
             "blanc filet escalope cuisse aile pilon breast thigh wing drumstick leg roast rotisserie fried"),
        rule("cut_of_meat", "steak|entrecote|bavette|faux filet|rumsteck|cote de boeuf|cote de porc|cotelette|cote d agneau|pork chop|lamb chop",
             "boeuf porc agneau beef pork lamb hache"),
        rule("fish", "poisson|saumon|cabillaud|colin|merlu|thon|truite|sardine|maquereau|bar|dorade|lieu|sole|fish|salmon|cod|tuna|trout|tilapia|hake|mackerel",
             "filet pave dos fume blanc fillet steak loin smoked atlantic wild"),
        rule("shrimp", "crevette|gambas|shrimp|prawn", "rose decortiquee"),
        rule("crab", "crabe|crab"),
        rule("lobster", "homard|langouste|lobster"),
        rule("oyster", "huitre|oyster"),
        rule("squid", "calamar|encornet|poulpe|squid|calamari|octopus"),
        // Grains & dishes
        rule("cooked_rice", "riz|rice",
             "blanc complet basmati thai jasmin parfume long rond gluant white brown jasmine grain sticky"),
        rule("spaghetti", "pasta|spaghetti|tagliatelle|linguine|fettuccine|penne|fusilli|coquillette|macaroni",
             "complete completes blanche al dente whole wheat"),
        rule("steaming_bowl", "ramen|pho"),
        rule("sushi", "sushi|maki|nigiri"),
        rule("dumpling", "gyoza|dumpling|ravioli chinois|dim sum"),
        rule("falafel", "falafel"),
        rule("burrito", "burrito"),
        rule("taco", "taco"),
        rule("hot_dog", "hot dog|hotdog"),
        rule("hamburger", "hamburger|burger|cheeseburger"),
        rule("sandwich", "sandwich|croque monsieur"),
        rule("pizza", "pizza", "margherita reine fromage cheese pepperoni"),
        rule("french_fries", "frite|pomme frite|french fry|fry"),
        rule("popcorn", "popcorn|pop corn"),
        // Sweets
        rule("chocolate_bar", "chocolat|chocolate|chocolat au lait|milk chocolate", "noir blanc patissier dessert cacao dark white 70 85 tablette carre bar"),
        rule("ice_cream", "glace|crème glacee|ice cream|gelato", "vanille chocolat fraise vanilla chocolate strawberry"),
        rule("candy", "bonbon|candy"),
        rule("lollipop", "sucette|lollipop"),
        rule("honey_pot", "miel|honey", "acacia fleur toutes fleurs liquide cremeux"),
        rule("salt", "sel|salt", "fin gros mer marin sea"),
        // Drinks
        rule("hot_beverage", "cafe|expresso|espresso|cappuccino|latte|cafe creme|coffee|americano",
             "noir allonge serre court long creme decafeine deca black decaf",
             except: "frozen surgele glace glacee iced"),
        rule("teacup_without_handle", "the|infusion|tisane|tea|green tea", "vert noir menthe green black herbal",
             except: "frozen surgele glace glacee iced"),
        rule("beer_mug", "biere|beer", "blonde brune ambree blanche pression"),
        rule("wine_glass", "vin rouge|red wine"),
        rule("bottle_with_popping_cork", "champagne|prosecco|cremant"),
        rule("tumbler_glass", "whisky|whiskey|rhum|rum|cognac"),
        rule("cup_with_straw", "soda|coca|cola|smoothie|milkshake|milk shake", "zero light diet"),
    ]

    private static func match(tokens: [String]) -> String? {
        guard !tokens.isEmpty, tokens.count <= 8 else { return nil }
        for rule in rules {
            for head in rule.heads {
                guard let start = firstIndex(of: head, in: tokens) else { continue }
                var rest = tokens
                rest.removeSubrange(start..<(start + head.count))
                let ok = rest.allSatisfy { word in
                    stopWords.contains(word) || rule.modifiers.contains(word)
                        || (globalModifiers.contains(word) && !rule.excluded.contains(word))
                        || word.allSatisfy(\.isNumber)
                }
                if ok { return rule.icon }
            }
        }
        return nil
    }

    private static func firstIndex(of phrase: [String], in tokens: [String]) -> Int? {
        guard !phrase.isEmpty, phrase.count <= tokens.count else { return nil }
        for start in 0...(tokens.count - phrase.count) where Array(tokens[start..<(start + phrase.count)]) == phrase {
            return start
        }
        return nil
    }

    private static let matchCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2000
        return cache
    }()

    private static let assetCache = NSCache<NSString, NSNumber>()

    private static let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 250
        return cache
    }()
}
