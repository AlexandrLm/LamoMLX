import SwiftUI

/// The virtual folder behind a mini app. The model remains the primary editor,
/// but this screen lets the user inspect files and make direct corrections.
struct MiniAppProjectFilesView: View {
    @Bindable var model: ChatModel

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
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if selectedFile == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        SheetCloseButton()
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
                        .buttonStyle(.lamCard)
                    }
                }
            }
            .padding(LAMSpace.screen)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(LAMColor.background)
    }

    private func fileRow(_ file: MiniAppFile) -> some View {
        HStack(spacing: 12) {
            LAMIconTile(systemName: file.kind == .script ? "curlybraces" : "doc.text")

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.path)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(verbatim: "\(file.languageLabel) · \(ByteSizeFormatter.file(file.content.utf8.count))")
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            LAMDisclosureIndicator()
        }
        .lamCard(padding: 12)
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
            HStack(spacing: 8) {
                Image(systemName: file.kind == .script ? "curlybraces" : "doc.text")
                    .font(LAMFont.icon(.small))

                Text(verbatim: file.path)
                    .font(LAMFont.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                Text(verbatim: "\(draft.count)")
                    .font(LAMFont.badge)
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(LAMColor.surface)

            LAMDivider()

            TextEditor(text: $draft)
                .font(LAMFont.code)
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
                Button(String(localized: "Сохранить")) {
                    onSave(draft)
                }
                .fontWeight(.semibold)
            }
        }
    }
}
