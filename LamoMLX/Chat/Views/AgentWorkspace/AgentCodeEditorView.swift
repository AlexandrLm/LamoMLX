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
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9, weight: .semibold))

                    Text(String(localized: "Файлы"))
                        .font(LAMFont.label(11))
                }
                .foregroundStyle(LAMColor.accent)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Capsule().fill(LAMColor.accent.opacity(0.10)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(LAMColor.surface)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                ForEach(workspace.openPaths, id: \.self) { path in
                    tab(path)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .background(LAMColor.surface)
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
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(
                                isSelected ? LAMColor.accent : LAMColor.textTertiary)
                    }

                    Text((path as NSString).lastPathComponent)
                        .font(LAMFont.mono(10))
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

            Button {
                onClose(path)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 18, height: 24)
                    .contentShape(Rectangle())
                    .iconHitTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Закрыть"))
        }
        .background(shape.fill(isSelected ? LAMColor.background : Color.clear))
        .overlay(
            shape.strokeBorder(
                isSelected ? LAMColor.borderStrong : Color.clear,
                lineWidth: 0.75)
        )
    }

    // MARK: - Editor

    private func editor(_ file: MiniAppFile) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: symbol(for: file.kind))
                    .font(.system(size: 10, weight: .medium))

                Text(verbatim: file.path)
                    .font(LAMFont.mono(10.5))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                Text(verbatim: "\(workspace.draft.count)")
                    .font(LAMFont.micro(9))
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)

                if workspace.isDirty {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(LAMColor.accent)
                            .frame(width: 5, height: 5)

                        Text(String(localized: "Изменён"))
                            .font(LAMFont.micro(8))
                            .foregroundStyle(LAMColor.accent)
                    }
                    .accessibilityLabel(
                        String(localized: "Несохранённые изменения"))
                }
            }
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(LAMColor.surface)

            TextEditor(text: $workspace.draft)
                .font(.system(size: 13, design: .monospaced))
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
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(!workspace.isDirty)

            Spacer(minLength: 4)

            Button {
                workspace.save()
            } label: {
                Text(String(localized: "Сохранить изменения"))
            }
            .buttonStyle(LAMPrimaryButtonStyle(compact: true))
            .disabled(!workspace.canSave)

            Button(action: onPreview) {
                Image(systemName: "play.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(LAMColor.signal))
                    .contentShape(Circle())
                    .iconHitTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
    }

    private var emptyState: some View {
        AgentEmptyPane(
            icon: "curlybraces",
            title: String(localized: "Открыть файл"),
            subtitle: String(localized: "Выберите файл в дереве проекта"))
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
