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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if isRunning, activities.isEmpty {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)

                        Text(String(localized: "Агент готовит первый шаг"))
                            .font(LAMFont.micro(9))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                }

                if activities.isEmpty, !isRunning {
                    emptyState
                } else {
                    ForEach(groups) { group in
                        groupView(group)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LAMColor.background)
    }

    private func groupView(_ group: AgentRunGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)

                Text(verbatim: group.path)
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text(verbatim: "\(group.activities.count)")
                    .font(LAMFont.micro(8))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
            }

            ForEach(group.activities) { activity in
                ToolActivityRow(activity: activity)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(LAMColor.textTertiary)

            Text(String(localized: "Пока нет шагов"))
                .font(LAMFont.label(12))
                .foregroundStyle(LAMColor.textSecondary)

            Text(String(localized: "Шаги агента появятся здесь"))
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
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
