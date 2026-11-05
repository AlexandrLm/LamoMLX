import SwiftUI

/// The virtual folder behind a mini app. The model remains the primary editor,
/// but this screen lets the user inspect files and make direct corrections.
struct MiniAppProjectFilesView: View {
    @Bindable var model: ChatModel

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPath: String?

    private var project: MiniAppProject? {
        model.miniAppProject
    }

    private var selectedFile: MiniAppFile? {
        guard let selectedPath, let project else { return nil }
        return project.file(named: selectedPath)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let file = selectedFile {
                    MiniAppFileEditor(
                        file: file,
                        onSave: { content in
                            model.updateMiniAppFile(path: file.path, content: content)
                            selectedPath = nil
                        },
                        onCancel: { selectedPath = nil }
                    )
                    .id(file.path)
                } else {
                    fileList
                }
            }
            .navigationTitle(
                selectedFile?.path ?? String(localized: "Файлы проекта")
            )
            .toolbar {
                if selectedFile == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Готово")) {
                            dismiss()
                        }
                    }
                }
            }
        }
        // Do not let a swipe dismiss an editor with unsaved text.
        .interactiveDismissDisabled(selectedPath != nil)
        .onChange(of: project) { _, newProject in
            if let selectedPath, newProject?.file(named: selectedPath) == nil {
                self.selectedPath = nil
            }
        }
        #if os(macOS)
            .frame(minWidth: 720, minHeight: 540)
        #endif
    }

    private var fileList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let project {
                    ForEach(project.files) { file in
                        Button {
                            selectedPath = file.path
                        } label: {
                            fileRow(file)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(LAMColor.background)
    }

    private func fileRow(_ file: MiniAppFile) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LAMColor.surfaceMuted)

                Image(systemName: file.kind == .script ? "curlybraces" : "doc.text")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.path)
                    .font(LAMFont.mono(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(verbatim: "\(file.languageLabel) · \(file.content.count)")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct MiniAppFileEditor: View {
    let file: MiniAppFile
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var draft: String

    init(
        file: MiniAppFile,
        onSave: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.file = file
        self.onSave = onSave
        self.onCancel = onCancel
        _draft = State(initialValue: file.content)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: file.kind == .script ? "curlybraces" : "doc.text")
                    .font(.system(size: 10, weight: .medium))

                Text(verbatim: file.path)
                    .font(LAMFont.mono(11))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                Text(verbatim: "\(draft.count)")
                    .font(LAMFont.micro(9))
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(LAMColor.surface)

            LAMDivider()

            TextEditor(text: $draft)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(LAMColor.textPrimary)
                .scrollContentBackground(.hidden)
                .background(LAMColor.background)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                #endif
        }
        .background(LAMColor.background)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Отмена"), action: onCancel)
            }

            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Сохранить изменения")) {
                    onSave(draft)
                }
                .fontWeight(.semibold)
            }
        }
    }
}
