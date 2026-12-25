import SwiftUI

/// The steps of the last answer. Tool arguments are already reduced to a file
/// name or a query by the engine, so no raw JSON reaches this screen.
struct AgentRunLogView: View {
    let activities: [ToolActivity]
    let isRunning: Bool

    var body: some View {
        VStack(spacing: 0) {
            AgentSectionHeader(
                title: String(localized: "Выполнение"),
                count: activities.isEmpty ? nil : activities.count)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollView {
                Group {
                    if !activities.isEmpty {
                        AnswerStepList(activities: activities)
                            .padding(12)
                            .lamPanel(fill: LAMColor.surface)
                    } else if isRunning {
                        AnswerStatusLine(text: String(localized: "Агент готовит первый шаг"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .lamPanel(fill: LAMColor.surface)
                    } else {
                        EmptyStateCard(
                            icon: "list.bullet.rectangle",
                            title: String(localized: "Пока нет шагов"),
                            message: String(localized: "Шаги агента появятся здесь"),
                            size: .compact)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(LAMColor.background)
    }
}
