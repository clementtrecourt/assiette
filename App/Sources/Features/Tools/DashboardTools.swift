import SwiftUI

/// "Outils" grid of Accueil.
struct DashboardTools: View {
    @Environment(AppState.self) private var appState
    @State private var home = HomeStore.shared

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
                            if tool == .naming, home.unnamedCount > 0 {
                                Text("\(home.unnamedCount)")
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
