import SwiftUI

/// The steps of the current answer, grouped by the file they touched. Tool
/// arguments are already reduced to a short detail by the engine, so no raw
/// JSON reaches this screen.
struct AgentRunLogView: View {
    let activities: [ToolActivity]
    let isRunning: Bool

    private var groups: [AgentRunGroup] {
        var order: [String] = []
        var byPath: [String: [ToolActivity]] = [:]

        for activity in activities {
            let path = filePath(for: activity) ?? String(localized: "Проект")
            if byPath[path] == nil {
                order.append(path)
            }
            byPath[path, default: []].append(activity)
        }

        return order.map { AgentRunGroup(path: $0, activities: byPath[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            AgentSectionHeader(
                title: String(localized: "Выполнение"),
                count: activities.isEmpty ? nil : activities.count
            ) {
                LAMActivityDots(
                    dotCount: 3,
                    diameter: 2.5,
                    spacing: 2.5,
                    active: isRunning)
                    .opacity(isRunning ? 1 : 0)
                    .accessibilityHidden(!isRunning)
                    .lamAnimation(LAMMotion.fade, value: isRunning)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if activities.isEmpty {
                        if isRunning {
                            runningPlaceholder
                        } else {
                            EmptyStateCard(
                                icon: "list.bullet.rectangle",
                                title: String(localized: "Пока нет шагов"),
                                message: String(localized: "Шаги агента появятся здесь"),
                                size: .compact)
                        }
                    } else {
                        ForEach(groups) { group in
                            groupView(group)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(LAMColor.background)
    }

    // MARK: - Placeholder

    private var runningPlaceholder: some View {
        AnswerStatusLine(text: String(localized: "Агент готовит первый шаг"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .lamPanel(fill: LAMColor.surface)
    }

    // MARK: - Groups

    private func groupView(_ group: AgentRunGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(LAMFont.icon(.small))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 11)

                Text(verbatim: group.path)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                LAMBadge.count("\(group.activities.count)")
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 2)

            ForEach(group.activities) { activity in
                ToolActivityRow(activity: activity)
            }
        }
    }

    private func filePath(for activity: ToolActivity) -> String? {
        switch activity.name {
        case AgentFileToolName.readFile.rawValue,
            AgentFileToolName.writeFile.rawValue,
            AgentFileToolName.patchFile.rawValue:
            let path = activity.detail
                .components(separatedBy: " · ")
                .first ?? activity.detail
            return path.isEmpty ? nil : path
        default:
            return nil
        }
    }
}

private struct AgentRunGroup: Identifiable {
    let path: String
    let activities: [ToolActivity]

    var id: String { path }
}
