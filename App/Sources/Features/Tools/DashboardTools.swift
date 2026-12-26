import SwiftData
import SwiftUI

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
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tool.title).font(Theme.font(14, .medium, relativeTo: .subheadline))
                                Text(tool.detail).font(Theme.caption).foregroundStyle(Theme.textTertiary)
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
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
                    .accessibilityLabel(tool.title)
                    .accessibilityHint(tool.detail)
                }
            }
            .buttonStyle(DashboardCardButtonStyle())
        }
    }
}
