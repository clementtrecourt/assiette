import SwiftData
import SwiftUI

/// Full-page tools opened from Accueil, the "+" sheet, a widget or a shortcut.
enum AppTool: String, Identifiable, CaseIterable {
    case solver, week, roadmap, feast, breakfast, physique, pots, naming, scale, review

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solver: "Finir ma journée"
        case .week: "Ma semaine"
        case .roadmap: "Cap"
        case .feast: "Fêtes"
        case .breakfast: "Petit-déj habituel"
        case .physique: "Point physique"
        case .pots: "Marmites"
        case .naming: "À nommer"
        case .scale: "Ma balance"
        case .review: "Bilan complet"
        }
    }

    var symbol: String {
        switch self {
        case .solver: "fork.knife"
        case .week: "arrow.triangle.2.circlepath"
        case .roadmap: "point.topleft.down.to.point.bottomright.curvepath"
        case .feast: "party.popper"
        case .breakfast: "sunrise"
        case .physique: "ruler"
        case .pots: "frying.pan"
        case .naming: "tag"
        case .scale: "scalemass"
        case .review: "checklist"
        }
    }

    var color: Color {
        switch self {
        case .solver, .week: Theme.calories
        case .roadmap, .scale: Theme.weight
        case .feast: Theme.fat
        case .breakfast, .physique: Theme.good
        case .pots, .naming: Theme.protein
        case .review: Theme.textPrimary
        }
    }

    /// `assiette://solver`, used by the widget.
    init?(url: URL) {
        guard url.scheme == "assiette", let host = url.host() else { return nil }
        self.init(rawValue: host)
    }

    @MainActor @ViewBuilder
    var page: some View {
        switch self {
        case .solver: SolverView()
        case .week: WeekBalanceView()
        case .roadmap: RoadmapView()
        case .feast: FeastView()
        case .breakfast: BreakfastView()
        case .physique: PhysiqueView()
        case .pots: PotsView()
        case .naming: NamingView()
        case .scale: ScaleView()
        case .review: ReviewView()
        }
    }
}

/// Page frame: raised title bar with a close button, scrolling cards, optional pinned button.
struct ToolPage<Content: View, Footer: View>: View {
    let title: String
    let content: Content
    let footer: Footer
    @Environment(\.dismiss) private var dismiss

    init(title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                Text(title.uppercased())
                    .font(Theme.screenTitle(20))
                    .tracking(Theme.screenTitleTracking)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(Theme.raised2, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.raised.ignoresSafeArea(edges: .top))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .background(Theme.background.ignoresSafeArea())
        .themedText()
    }
}

extension ToolPage where Footer == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content) { EmptyView() }
    }
}

struct ToolCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedCard()
    }
}

/// White pinned button, above the keyboard.
struct ToolButton: View {
    let title: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(ProfilePrimaryButtonStyle())
            .disabled(!isEnabled)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.background)
    }
}

struct ToolNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.caption)
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

/// Title and explanation of a conclusion.
struct ToolVerdict: View {
    let title: String
    let detail: String
    var color: Color = Theme.textPrimary

    var body: some View {
        ToolCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Theme.font(17, .semibold, relativeTo: .headline)).foregroundStyle(color)
                Text(detail).font(Theme.callout).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ToolRow: View {
    let label: String
    let value: String
    var color: Color = Theme.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            Text(value).font(Theme.headline).foregroundStyle(color).monospacedDigit()
        }
        .font(Theme.body)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Segmented choice in the app's style (white pill on a dark capsule).
struct ToolSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { withAnimation(.quick) { selection = option.value } } label: {
                    Text(option.title)
                        .font(Theme.font(14, .medium, relativeTo: .subheadline))
                        .foregroundStyle(isSelected ? Theme.onAccent : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(Capsule().fill(isSelected ? Theme.accent : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(1)
        .background(Theme.raised2, in: Capsule())
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Decimal field with its unit; focused by the page that owns it.
struct ToolNumberField: View {
    let label: String
    let unit: String
    @Binding var text: String

    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(Theme.font(18, .bold, relativeTo: .title3))
                .monospacedDigit()
                .frame(maxWidth: 110)
                .accessibilityLabel(label)
            Text(unit).foregroundStyle(Theme.textTertiary)
        }
    }
}

/// Search sheet returning one food: usual foods first, then the whole database.
struct ToolFoodPicker: View {
    let onPick: (FoodItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomFood.createdAt, order: .reverse) private var customFoods: [CustomFood]
    @Query private var recent: [JournalEntry]
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @FocusState private var isFocused: Bool

    init(onPick: @escaping (FoodItem) -> Void) {
        self.onPick = onPick
        var latest = FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\JournalEntry.createdAt, order: .reverse)])
        latest.fetchLimit = 150
        _recent = Query(latest)
    }

    private var known: [FoodItem] {
        var seen = Set<String>()
        let all = recent.filter { $0.source != .quickAdd }.map(\.item) + customFoods.map(\.item)
        return all.filter { CustomFoodsText.matches(query, name: $0.name, brand: $0.brand) && seen.insert($0.id).inserted }
    }

    var body: some View {
        let known = Array(known.prefix(query.isEmpty ? 40 : 8))
        let knownIDs = Set(known.map(\.id))
        NavigationStack {
            List {
                TextField("Riz, poulet, huile…", text: $query)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .listRowBackground(Theme.raised)
                ForEach(known + results.filter { !knownIDs.contains($0.id) }) { item in
                    Button {
                        onPick(item)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            FoodIconView(item: item, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).lineLimit(2)
                                Text("\(Formatters.kcal(item.per100.calories)) / 100 \(item.unitSymbol)")
                                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.background)
                }
                AttributionFooter()
                    .listRowBackground(Theme.background)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .themedBackground()
            .themedText()
            .navigationTitle("Choisir un aliment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            isFocused = true
        }
        .task(id: query) {
            guard !query.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let foods = await FoodDatabase.shared.searchAsync(query, limit: 30)
            if !Task.isCancelled { results = foods.map(\.item) }
        }
    }
}

/// Mean weight per day, the input of the roadmap, scale and review calculations.
enum ToolWeights {
    static func byDay(_ weights: [WeightEntry]) -> [Date: Double] {
        Dictionary(grouping: weights) { $0.date.startOfDay }
            .mapValues { $0.reduce(0) { $0 + $1.kg } / Double($0.count) }
    }
}
