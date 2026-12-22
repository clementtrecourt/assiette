import SwiftData
import SwiftUI

/// The one useful thing to do now: the usual breakfast in the morning, dinner in the evening.
struct DashboardNextStep: View {
    let entries: [JournalEntry]
    let left: Double
    @Environment(AppState.self) private var appState

    var body: some View {
        if UsualBreakfast.isPending(entries) {
            let foods = UsualBreakfast.foods(from: entries).filter(\.isOn)
            if !foods.isEmpty {
                button(.breakfast, "\(foods.map(\.item.name).prefix(3).joined(separator: ", ")) · \(Formatters.kcal(foods.reduce(0) { $0 + $1.kcal }))")
            }
        } else if Calendar.current.component(.hour, from: .now) >= 16, left >= 250 {
            button(.solver, "\(Formatters.kcal(left)) à répartir au gramme")
        }
    }

    private func button(_ tool: AppTool, _ detail: String) -> some View {
        Button { appState.tool = tool } label: {
            HStack(spacing: 12) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tool.color)
                    .frame(width: 40, height: 40)
                    .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title).font(Theme.headline)
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textQuaternary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(12)
            .themedCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 16)
    }
}

/// "Outils" grid of Accueil.
struct DashboardTools: View {
    @Environment(AppState.self) private var appState
    @Query private var unnamed: [JournalEntry]

    init() {
        let start = Date.now.startOfDay.adding(days: -60)
        let quick = FoodSource.quickAdd.rawValue
        let name = NamingView.unnamed
        _unnamed = Query(filter: #Predicate<JournalEntry> { $0.day >= start && $0.sourceRaw == quick && $0.name == name })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DashboardSectionHeader(title: "Outils")
            LazyVGrid(columns: DashboardGrid.columns, spacing: DashboardGrid.spacing) {
                ForEach(AppTool.allCases) { tool in
                    Button { appState.tool = tool } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tool.symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(tool.color).frame(width: 24)
                            Text(tool.title).font(Theme.font(14, .medium, relativeTo: .subheadline)).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if tool == .naming, !unnamed.isEmpty {
                                Text("\(unnamed.count)")
                                    .font(Theme.font(12, .bold, relativeTo: .caption)).monospacedDigit()
                                    .foregroundStyle(Theme.onAccent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Theme.accent, in: Capsule())
                            }
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 56)
                        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.raised))
                        .contentShape(Rectangle())
                    }
                }
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }
}
