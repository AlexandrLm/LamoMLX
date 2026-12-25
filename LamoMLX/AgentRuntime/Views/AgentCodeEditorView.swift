import SwiftUI

/// Plain monospaced editor for one project file. Tabs stay in this view so the
/// regular and compact layouts share the same editing behavior.
struct AgentCodeEditorView: View {
    @Bindable var workspace: AgentWorkspaceModel
    var showsBackButton: Bool = false
    var onBack: (() -> Void)? = nil
    var onPreview: () -> Void
    var onClose: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if showsBackButton {
                backRow
                LAMDivider()
            }

            if !workspace.openPaths.isEmpty {
                tabBar
                LAMDivider()
            }

            if let file = workspace.selectedFile {
                editor(file)
            } else {
                emptyState
            }
        }
        .background(LAMColor.background)
    }

    // MARK: - Tabs

    private var backRow: some View {
        HStack {
            Button {
                onBack?()
            } label: {
                Label(String(localized: "Файлы"), systemImage: "chevron.left")
            }
            .buttonStyle(LAMSecondaryButtonStyle(size: .compact))

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(LAMColor.background)
    }

    private var tabBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(workspace.openPaths, id: \.self) { path in
                    tab(path)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .background(LAMColor.background)
    }

    private func tab(_ path: String) -> some View {
        let isSelected = workspace.selectedPath == path
        let isDirty = isSelected && workspace.isDirty
        let shape = RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)

        return HStack(spacing: 4) {
            Button {
                workspace.requestOpen(path)
            } label: {
                HStack(spacing: 4) {
                    if let kind = workspace.project?.file(named: path)?.kind {
                        Image(systemName: symbol(for: kind))
                            .font(LAMFont.icon(.tiny))
                            .foregroundStyle(
                                isSelected ? LAMColor.accent : LAMColor.textTertiary)
                    }

                    Text((path as NSString).lastPathComponent)
                        .font(LAMFont.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if isDirty {
                        Circle()
                            .fill(LAMColor.accent)
                            .frame(width: 4, height: 4)
                    }
                }
                .foregroundStyle(
                    isSelected ? LAMColor.textPrimary : LAMColor.textTertiary)
                .padding(.leading, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            LAMIconButton(label: String(localized: "Закрыть")) {
                onClose(path)
            } icon: {
                Image(systemName: "xmark")
                    .font(LAMFont.icon(.tiny, .bold))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 18, height: 24)
                    .contentShape(Rectangle())
            }
        }
        .background(shape.fill(isSelected ? LAMColor.background : Color.clear))
        .overlay(
            shape.strokeBorder(
                isSelected ? LAMColor.borderStrong : Color.clear,
                lineWidth: LAMStroke.hairline)
        )
    }

    // MARK: - Editor

    private func editor(_ file: MiniAppFile) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol(for: file.kind))
                    .font(LAMFont.icon(.small))

                Text(verbatim: file.path)
                    .font(LAMFont.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                Text(verbatim: "\(workspace.draft.count)")
                    .font(LAMFont.badge)
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)

                if workspace.isDirty {
                    HStack(spacing: 2) {
                        Circle()
                            .fill(LAMColor.accent)
                            .frame(width: 5, height: 5)

                        Text(String(localized: "Изменён"))
                            .font(LAMFont.badge)
                            .foregroundStyle(LAMColor.accent)
                    }
                    .accessibilityLabel(
                        String(localized: "Несохранённые изменения"))
                }
            }
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(LAMColor.background)

            TextEditor(text: $workspace.draft)
                .font(LAMFont.code)
                .lineSpacing(2)
                .foregroundStyle(LAMColor.textPrimary)
                .scrollContentBackground(.hidden)
                .background(LAMColor.background)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                #endif

            LAMDivider()

            actionBar
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button(String(localized: "Отмена")) {
                workspace.revert()
            }
            .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
            .disabled(!workspace.isDirty)

            Spacer(minLength: 4)

            Button {
                workspace.save()
            } label: {
                Text(String(localized: "Сохранить изменения"))
            }
            .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
            .disabled(!workspace.canSave)

            LAMIconButton(
                label: String(localized: "Запустить мини-приложение"),
                action: onPreview
            ) {
                Image(systemName: "play.fill")
                    .font(LAMFont.icon(.tiny, .bold))
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(LAMColor.signal))
                    .contentShape(Circle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.background)
    }

    private var emptyState: some View {
        EmptyStateCard(
            icon: "curlybraces",
            title: String(localized: "Открыть файл"),
            message: String(localized: "Выберите файл в дереве проекта"),
            size: .compact)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func symbol(for kind: MiniAppFile.Kind) -> String {
        switch kind {
        case .html: return "doc.text"
        case .css: return "paintbrush"
        case .script: return "curlybraces"
        case .other: return "doc"
        }
    }
}
