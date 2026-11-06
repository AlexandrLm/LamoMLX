import SwiftUI

/// A compact folder strip for the open chat's virtual mini app. It stays above
/// the composer, so the app can be launched or its files opened without
/// scrolling back through a long answer. The badge marks the automatic agent
/// mode that is active while this project exists.
struct MiniAppProjectBar: View {
    let project: MiniAppProject
    let notice: ChatModel.AgentRunNotice?
    let onOpenProject: () -> Void

    @State private var showsPreview = false
    @State private var previewPage = ""

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.14))

                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LAMColor.signal)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(11.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    Text(String(localized: "Агент"))
                        .font(LAMFont.micro(8))
                        .tracking(0.35)
                        .foregroundStyle(LAMColor.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(LAMColor.accent.opacity(0.12)))
                }

                Text(verbatim: project.fileList)
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let notice {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 7))

                        Text(noticeText(notice))
                            .font(LAMFont.micro(8))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(LAMColor.warning)
                }
            }

            Spacer(minLength: 8)

            Button(action: onOpenProject) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                    .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Файлы проекта"))
            .accessibilityLabel(String(localized: "Файлы проекта"))

            Button {
                previewPage = project.page()
                showsPreview = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))

                    Text(String(localized: "Запустить"))
                        .font(LAMFont.micro(9.5))
                }
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(LAMColor.signal))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(shape.fill(LAMColor.surface))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .miniAppPreview(isPresented: $showsPreview, page: previewPage)
    }

    private func noticeText(_ notice: ChatModel.AgentRunNotice) -> String {
        switch notice {
        case .changesDiscarded:
            return String(localized: "Изменения не применены")
        case .conflicts(let paths):
            guard !paths.isEmpty else {
                return String(localized: "Конфликт")
            }
            return String(localized: "Файл изменён вручную")
                + ": " + paths.joined(separator: ", ")
        }
    }
}
