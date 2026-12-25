import SwiftUI

/// The list of sources: adding them, their processing, and whether an answer
/// uses them.
struct NotebookSourcesPanel: View {
    @Bindable var notebooks: NotebookController
    /// Next to the chat, or alone in a sheet that already has a title.
    var isSidePanel = true
    let onOpen: (NotebookSource) -> Void

    @State private var importRequest: NotebookImportKind?
    @State private var pendingDeletion: NotebookSource?
    @State private var renamed: NotebookSource?
    @State private var newTitle = ""

    var body: some View {
        list
        .background(isSidePanel ? LAMColor.sidebar : LAMColor.background)
        .notebookImport(notebooks, request: $importRequest)
        .alert(
            "Переименовать источник",
            isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } }),
            presenting: renamed
        ) { source in
            TextField("Название", text: $newTitle)
            Button("Сохранить") { notebooks.renameSource(source.id, to: newTitle) }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog(
            "Удалить источник?",
            isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { source in
            Button("Удалить", role: .destructive) { notebooks.deleteSource(source) }
            Button("Отмена", role: .cancel) {}
        } message: { source in
            Text("«\(source.title)» и его индекс будут удалены из блокнота.")
        }
    }

    // MARK: - List

    private var list: some View {
        List {
            Group {
                header
                    .listRowInsets(
                        EdgeInsets(
                            top: 12, leading: LAMSpace.screen, bottom: 8, trailing: LAMSpace.screen))

                ForEach(notebooks.sources) { source in
                    row(source)
                        .listRowInsets(
                            EdgeInsets(
                                top: 0, leading: LAMSpace.screen, bottom: 0,
                                trailing: LAMSpace.screen))
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .lamAnimation(LAMMotion.move, value: notebooks.sources.map(\.id))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isSidePanel {
                DotMatrixHeading(text: String(localized: "Источники"))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 4)
            }
            // The chat next to an empty panel offers the same as large tiles.
            if !isSidePanel || !notebooks.sources.isEmpty {
                NotebookImportStrip { importRequest = $0 }
                    .disabled(notebooks.currentID == nil)
            }
            if notebooks.sources.isEmpty {
                Text(
                    isSidePanel
                        ? "Здесь появятся ваши документы."
                        : "Добавьте документы, фото, ссылки или текст. Всё обрабатывается на устройстве."
                )
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if notebooks.sources.count > 1 {
                selection
            }
        }
    }

    private var selection: some View {
        let allSelected = notebooks.sources.allSatisfy(\.isSelected)
        return HStack(spacing: 8) {
            Text(NotebookSelection.caption(notebooks.sources) ?? String(localized: "Источники обрабатываются…"))
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
            Spacer(minLength: 0)
            Button(allSelected ? "Снять все" : "Выбрать все") {
                notebooks.selectAllSources(!allSelected)
            }
            .font(LAMFont.label)
            .foregroundStyle(LAMColor.textPrimary)
            .buttonStyle(.lamText)
        }
        .padding(.top, 4)
    }

    private func row(_ source: NotebookSource) -> some View {
        NotebookSourceRow(
            source: source,
            isEnriching: notebooks.enrichingSourceIDs.contains(source.id),
            onToggle: { notebooks.toggleSource(source.id) },
            onOpen: { onOpen(source) }
        )
        .settingsGroupRow(
            isFirst: source.id == notebooks.sources.first?.id,
            isLast: source.id == notebooks.sources.last?.id)
        .contextMenu { menu(for: source) }
        #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Удалить", systemImage: "trash", role: .destructive) {
                    pendingDeletion = source
                }
            }
        #endif
    }

    @ViewBuilder
    private func menu(for source: NotebookSource) -> some View {
        Button("Открыть", systemImage: "doc.text.magnifyingglass") { onOpen(source) }
        if notebooks.sources.count > 1, source.isSearchable {
            Button("Спрашивать только по нему", systemImage: "scope") {
                notebooks.selectOnly(source.id)
            }
        }
        Button("Переименовать", systemImage: "pencil") {
            newTitle = source.title
            renamed = source
        }
        if source.kind == .web, !source.status.isProcessing {
            Button("Обновить страницу", systemImage: "arrow.clockwise") {
                notebooks.refreshPage(source)
            }
        }
        if source.status == .ready {
            Button(
                source.summary == nil ? "Составить конспект" : "Обновить конспект",
                systemImage: "text.append"
            ) {
                notebooks.writeGuide(for: source)
            }
        }
        if source.kind == .pdf || source.kind == .image, notebooks.isOCRModelDownloaded,
            source.ocrMode != .model, !source.status.isProcessing
        {
            Button("Распознать точнее", systemImage: "text.viewfinder") {
                notebooks.recognizeAccurately(source)
            }
        }
        if source.status == .failed {
            Button("Повторить", systemImage: "arrow.clockwise") { notebooks.retrySource(source) }
        }
        Divider()
        Button("Удалить", systemImage: "trash", role: .destructive) { pendingDeletion = source }
    }
}

// MARK: - Row

/// The row opens the source, the mark at its end decides whether answers use it.
struct NotebookSourceRow: View {
    let source: NotebookSource
    let isEnriching: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    NotebookSourceMark(
                        format: source.format,
                        tint: source.isSelected ? LAMColor.textPrimary : LAMColor.textTertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.title)
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(
                                source.isSelected ? LAMColor.textPrimary : LAMColor.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        status
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.leading, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.lamRow)

            Button(action: onToggle) {
                LAMCheckMark(isOn: source.isSelected)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.lamIcon)
            .disabled(!source.isSearchable)
            .opacity(source.isSearchable ? 1 : LAMOpacity.disabled)
            .sensoryFeedback(.selection, trigger: source.isSelected)
            .accessibilityLabel(
                source.isSelected
                    ? String(localized: "Исключить из ответа")
                    : String(localized: "Использовать в ответе"))
        }
    }

    @ViewBuilder
    private var status: some View {
        if source.status.isProcessing {
            VStack(alignment: .leading, spacing: 4) {
                Text(source.statusText)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
                LAMProgressBar(
                    value: max(0.02, min(source.progress, 1)), label: source.statusText)
            }
        } else {
            Text(isEnriching ? source.statusText + " " + String(localized: "· конспект…") : source.statusText)
                .font(LAMFont.caption)
                .foregroundStyle(
                    source.status == .failed ? LAMColor.danger : LAMColor.textTertiary)
                .lineLimit(source.status == .failed ? 2 : 1)
        }
    }
}
