import Observation
import SwiftUI

/// Icons the user picked by hand for a food, keyed by `FoodItem.id` ("source:ref", or
/// "source:name" for quick adds). Value = bundled Fluent Emoji name (asset `FoodEmoji/<name>`).
/// Checked first by `FoodIconView`, so it replaces the automatic icon everywhere the food
/// shows up (search, journal, favorites, recipes). Stored in UserDefaults and in backups.
@Observable
@MainActor
final class FoodIconOverrides {
    static let shared = FoodIconOverrides()
    static let defaultsKey = "food.iconOverrides"

    private(set) var map: [String: String]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        map = defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    func icon(for key: String) -> String? { map[key] }

    /// Prefix of a choice that is an OpenNutrition illustration (CDN basename), not a Fluent Emoji.
    nonisolated static let illustrationPrefix = "on:"

    /// Illustration basename of a choice, nil for a Fluent Emoji.
    nonisolated static func illustration(_ choice: String) -> String? {
        choice.hasPrefix(illustrationPrefix) ? String(choice.dropFirst(illustrationPrefix.count)) : nil
    }

    /// nil removes the choice (back to the automatic icon).
    func set(_ icon: String?, for key: String) {
        if let icon, !icon.isEmpty { map[key] = icon } else { map[key] = nil }
        save()
    }

    /// Backup restore: `replace` drops current choices, otherwise existing ones win.
    func restore(_ overrides: [String: String], replace: Bool) {
        if replace {
            map = overrides
        } else {
            map.merge(overrides) { current, _ in current }
        }
        save()
    }

    func removeAll() {
        map = [:]
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func save() {
        defaults.set(map, forKey: Self.defaultsKey)
    }
}

/// Sheet listing every bundled Fluent Emoji (searchable in French and English) and the
/// OpenNutrition illustrations (~12k, found through the food database search: suggestions for
/// the food's own name when the field is empty). "Auto" removes the manual choice.
struct FoodIconPickerSheet: View {
    let item: FoodItem

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var picks = 0
    /// OpenNutrition illustration basenames for the current query (or the food's name).
    @State private var illustrations: [String] = []
    @State private var illustrationsQuery: String?

    private var current: String? { FoodIconOverrides.shared.icon(for: item.id) }

    private var icons: [String] {
        let all = FoodEmojiMatcher.pickerIcons.filter { FoodEmojiMatcher.hasAsset($0) }
        let words = FoodEmojiMatcher.tokens(of: query)
        guard !words.isEmpty else { return all }
        return all.filter { icon in
            let terms = FoodEmojiMatcher.searchTerms(for: icon)
            return words.allSatisfy { word in terms.contains { $0.hasPrefix(word) } }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 56, maximum: 72), spacing: 8)]

    var body: some View {
        VStack(spacing: 0) {
            InsightSheetHeader(title: "Icône") { dismiss() }
            searchField
                .padding(.horizontal, 16)
                .padding(.top, 12)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    if query.isEmpty {
                        automaticTile
                    }
                    if !illustrations.isEmpty {
                        Section {
                            ForEach(illustrations, id: \.self) { name in
                                illustrationTile(name)
                            }
                        } header: {
                            sectionTitle(query.isEmpty ? "Suggestions" : "Illustrations")
                        }
                    }
                    if !icons.isEmpty {
                        Section {
                            iconTiles
                        } header: {
                            sectionTitle("Icônes")
                        }
                    }
                }
                .padding(16)
                if icons.isEmpty && illustrations.isEmpty && illustrationsQuery == query {
                    Text("Aucune icône pour « \(query) »")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 24)
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .task(id: query) {
            await loadIllustrations(for: query)
        }
        .sensoryFeedback(.selection, trigger: picks)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.raised)
        .presentationCornerRadius(22)
    }

    private var iconTiles: some View {
                    ForEach(icons, id: \.self) { icon in
                        Button {
                            choose(icon)
                        } label: {
                            Image(FoodEmojiMatcher.assetName(icon))
                                .resizable()
                                .scaledToFit()
                                .frame(width: 36, height: 36)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .background(tileBackground(selected: current == icon))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(icon.replacingOccurrences(of: "_", with: " "))
                    }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Theme.font(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }

    private func illustrationTile(_ name: String) -> some View {
        let choice = FoodIconOverrides.illustrationPrefix + name
        return Button {
            choose(choice)
        } label: {
            FoodIconView(icon: name, kind: nil, size: 44)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(tileBackground(selected: current == choice))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.readableName(name))
    }

    /// "grilled_salmon_fillet_aB3xYz" -> "grilled salmon fillet".
    static func readableName(_ basename: String) -> String {
        var parts = basename.split(separator: "_")
        if parts.count > 1 { parts.removeLast() }
        return parts.joined(separator: " ")
    }

    /// Distinct illustrations of the foods matching the query (or the food's own name when the
    /// field is empty), branded products left out (they have none).
    private func loadIllustrations(for text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            try? await Task.sleep(for: .milliseconds(180)) // debounce typing
            if Task.isCancelled { return }
        }
        let search = trimmed.isEmpty ? item.name : trimmed
        let foods = await FoodDatabase.shared.searchAsync(search, kinds: [.everyday, .prepared, .restaurant],
                                                           limit: 300)
        if Task.isCancelled { return }
        var seen = Set<String>()
        var names: [String] = []
        if let mine = current.flatMap(FoodIconOverrides.illustration), trimmed.isEmpty {
            seen.insert(mine)
            names.append(mine)
        }
        for food in foods {
            if let icon = food.icon, seen.insert(icon).inserted { names.append(icon) }
            if names.count >= 120 { break }
        }
        illustrations = names
        illustrationsQuery = text
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.textSecondary)
            TextField("Rechercher (pomme, riz, café…)", text: $query)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.searchField, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var automaticTile: some View {
        Button {
            choose(nil)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 18, weight: .medium))
                Text("Auto")
                    .font(Theme.label)
            }
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(tileBackground(selected: current == nil))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Icône automatique")
    }

    private func tileBackground(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Theme.raised2.opacity(selected ? 1 : 0.45))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Theme.textPrimary : .clear, lineWidth: 1.5)
            )
    }

    private func choose(_ icon: String?) {
        FoodIconOverrides.shared.set(icon, for: item.id)
        picks += 1
        dismiss()
    }
}

/// Food icon that opens `FoodIconPickerSheet` on tap (detail and add screens), with a small
/// pencil badge so the action is discoverable.
struct EditableFoodIcon: View {
    let item: FoodItem
    var size: CGFloat = 56

    @State private var showPicker = false

    var body: some View {
        Button {
            showPicker = true
        } label: {
            FoodIconView(item: item, size: size)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil")
                        .font(.system(size: max(9, size * 0.17), weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: max(16, size * 0.32), height: max(16, size * 0.32))
                        .background(Theme.accent, in: Circle())
                        .offset(x: 3, y: 3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Changer l'icône")
        .sheet(isPresented: $showPicker) {
            FoodIconPickerSheet(item: item)
        }
    }
}

extension FoodEmojiMatcher {
    /// Every bundled icon in picker order: food rules first (grouped by category), then the
    /// remaining assets.
    static var pickerIcons: [String] {
        var seen = Set<String>()
        return (ruleIcons + extraIcons.map(\.0)).filter { seen.insert($0).inserted }
    }

    /// Normalised words a search can match: the rule heads (French + English) and the
    /// asset name.
    static func searchTerms(for icon: String) -> [String] {
        var terms = tokens(of: icon.replacingOccurrences(of: "_", with: " "))
        terms += ruleWords[icon] ?? []
        if let extra = extraIcons.first(where: { $0.0 == icon }) {
            terms += tokens(of: extra.1)
        }
        return terms
    }

    /// Extra French keywords for the search: assets no rule returns (listed after the rule
    /// icons in the picker), plus a few synonyms for rule icons (already placed, de-duplicated).
    static let extraIcons: [(String, String)] = [
        ("cut_of_meat", "viande boeuf porc agneau veau"),
        ("poultry_leg", "volaille viande"),
        ("french_fries", "chips"),
        ("bowl_with_spoon", "cereale muesli compote"),
        ("hot_beverage", "chocolat chaud"),
        ("meat_on_bone", "viande os cote"),
        ("fried_shrimp", "crevette frite tempura beignet"),
        ("fish_cake_with_swirl", "surimi narutomaki"),
        ("mushroom", "champignon amanite"),
        ("chestnut", "chataigne marron"),
        ("ginger_root", "gingembre"),
        ("flatbread", "pain plat galette naan pita wrap tortilla"),
        ("stuffed_flatbread", "kebab wrap pita garnie"),
        ("pretzel", "bretzel"),
        ("tamale", "tamal"),
        ("curry_rice", "curry riz"),
        ("rice_ball", "onigiri boule riz"),
        ("rice_cracker", "galette riz senbei"),
        ("bento_box", "bento repas"),
        ("takeout_box", "plat emporter traiteur"),
        ("pot_of_food", "ragout soupe pot au feu marmite plat mijote"),
        ("shallow_pan_of_food", "paella poelee plat"),
        ("fondue", "fondue raclette"),
        ("oden", "brochette"),
        ("dango", "dango brochette"),
        ("moon_cake", "gateau lune"),
        ("fortune_cookie", "biscuit"),
        ("custard", "flan creme dessert pudding"),
        ("cupcake", "muffin cupcake"),
        ("birthday_cake", "gateau anniversaire"),
        ("soft_ice_cream", "glace italienne"),
        ("shaved_ice", "granite"),
        ("canned_food", "conserve boite"),
        ("jar", "bocal pot confiture"),
        ("baby_bottle", "biberon lait infantile"),
        ("beverage_box", "brique jus"),
        ("bubble_tea", "bubble tea"),
        ("mate", "mate infusion"),
        ("teapot", "theiere the"),
        ("pouring_liquid", "boisson liquide verser"),
        ("ice", "glacon"),
        ("cocktail_glass", "cocktail martini"),
        ("tropical_drink", "cocktail tropical"),
        ("clinking_glasses", "apero champagne"),
        ("clinking_beer_mugs", "biere"),
        ("sake", "sake alcool"),
        ("amphora", "amphore vin"),
        ("spoon", "cuillere"),
        ("chopsticks", "baguettes chinoises"),
        ("kitchen_knife", "couteau"),
        ("fork_and_knife", "couverts repas"),
        ("fork_and_knife_with_plate", "assiette repas plat"),
    ]
}
