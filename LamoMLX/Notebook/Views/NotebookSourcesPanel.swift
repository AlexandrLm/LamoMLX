import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The list of sources: whether an answer uses them, processing status, and
/// adding files, links and text.
struct NotebookSourcesPanel: View {
    @Bindable var notebooks: NotebookController
    /// Next to the chat, or alone in a sheet that already has a title.
    var isSidePanel = true
    let onOpen: (NotebookSource) -> Void

    @State private var showsImporter = false
    @State private var showsLinkPrompt = false
    @State private var linkText = ""
    @State private var showsTextEditor = false
    @State private var pendingDeletion: NotebookSource?
    @State private var isDropTargeted = false
    @State private var showsPhotos = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var renamed: NotebookSource?
    @State private var newTitle = ""
    #if os(iOS)
        @State private var showsScanner = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            header
            list
        }
        .background(isSidePanel ? LAMColor.sidebar : LAMColor.background)
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: Self.contentTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { notebooks.addFiles(urls) }
        }
        .alert("Добавить ссылку", isPresented: $showsLinkPrompt) {
            TextField("https://", text: $linkText)
                #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Button("Добавить") {
                notebooks.addLink(linkText)
                linkText = ""
            }
            Button("Отмена", role: .cancel) { linkText = "" }
        } message: {
            Text("Страница будет скачана один раз и сохранена в блокноте.")
        }
        .photosPicker(
            isPresented: $showsPhotos, selection: $pickedPhotos, maxSelectionCount: 10,
            matching: .images)
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pickedPhotos = []
            Task { await addPhotos(items) }
        }
        #if os(iOS)
            .fullScreenCover(isPresented: $showsScanner) {
                NotebookDocumentScanner { pdf in
                    notebooks.addData(
                        [pdf], name: String(localized: "Скан \(LAMFormat.dayMonth(.now))"),
                        fileExtension: "pdf")
                } onClose: {
                    showsScanner = false
                }
                .ignoresSafeArea()
            }
        #endif
        .alert(
            "Переименовать источник",
            isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } }),
            presenting: renamed
        ) { source in
            TextField("Название", text: $newTitle)
            Button("Сохранить") { notebooks.renameSource(source.id, to: newTitle) }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(isPresented: $showsTextEditor) {
            NotebookTextSourceEditor { title, text in
                notebooks.addText(title: title, text: text)
            }
            .largeSheetChrome()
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
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            let links = urls.filter { !$0.isFileURL }
            if !files.isEmpty { notebooks.addFiles(files) }
            for link in links { notebooks.addLink(link.absoluteString) }
            return !urls.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                    .strokeBorder(LAMColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    static let contentTypes: [UTType] = {
        var types: [UTType] = [.pdf, .plainText, .text, .html, .rtf, .image, .commaSeparatedText]
        let extensions =
            ["md", "markdown", "json", "tsv", "swift", "py"]
            + OfficeDocument.extensions.sorted()
            + (FileTextExtractor.isRichText("doc") ? ["doc"] : [])
        for ext in extensions {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }()

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        var photos: [Data] = []
        for item in items {
            do {
                if let data = try await item.loadTransferable(type: Data.self) {
                    photos.append(data)
                }
            } catch {
                notebooks.showNotice(error.localizedDescription)
            }
        }
        guard !photos.isEmpty else { return }
        // The reader looks at the data itself, so one extension fits all.
        notebooks.addData(photos, name: String(localized: "Фото"), fileExtension: "jpg")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if isSidePanel {
                    Text("Источники")
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                }
                Text(summary)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
            }
            Spacer(minLength: 0)
            addMenu
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var summary: String {
        let ready = notebooks.sources.filter { $0.status == .ready }
        let processing = notebooks.sources.filter(\.status.isProcessing).count
        if processing > 0 {
            return String(localized: "готово \(ready.count), в работе \(processing)")
        }
        let tokens = ready.filter(\.isSelected).reduce(0) { $0 + $1.tokenCount }
        return String(localized: "\(ready.count) шт. · \(LAMFormat.compactCount(tokens)) ток.")
    }

    private var addMenu: some View {
        Menu {
            Button("Файлы…", systemImage: "doc.badge.plus") { showsImporter = true }
            Button("Фото…", systemImage: "photo.badge.plus") { showsPhotos = true }
            #if os(iOS)
                if NotebookDocumentScanner.isAvailable {
                    Button("Сканировать…", systemImage: "document.viewfinder") {
                        showsScanner = true
                    }
                }
            #endif
            Button("Ссылка…", systemImage: "link.badge.plus") { showsLinkPrompt = true }
            Button("Текст…", systemImage: "text.badge.plus") { showsTextEditor = true }
        } label: {
            Image(systemName: "plus")
                .font(LAMFont.icon(.medium, .semibold))
                .foregroundStyle(LAMColor.onSignal)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), tint: LAMColor.signal, interactive: true)
        .menuIndicator(.hidden)
        .disabled(notebooks.currentID == nil)
        .accessibilityLabel(String(localized: "Добавить источник"))
    }

    // MARK: - List

    private var list: some View {
        List {
            if notebooks.sources.isEmpty {
                EmptyStateCard(
                    icon: "books.vertical",
                    title: String(localized: "Нет источников"),
                    message: String(
                        localized:
                            "Добавьте документы, фото, ссылки или текст. Всё обрабатывается на устройстве."
                    ),
                    size: .compact
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                if notebooks.sources.count > 1 {
                    selectAllRow
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 16))
                }
                ForEach(notebooks.sources) { source in
                    NotebookSourceRow(
                        source: source,
                        isEnriching: notebooks.enrichingSourceIDs.contains(source.id),
                        onToggle: { notebooks.toggleSource(source.id) },
                        onOpen: { onOpen(source) }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 16))
                    .contextMenu { menu(for: source) }
                    #if os(iOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Удалить", systemImage: "trash", role: .destructive) {
                                pendingDeletion = source
                            }
                        }
                    #endif
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .lamAnimation(LAMMotion.move, value: notebooks.sources.map(\.id))
    }

    private var selectAllRow: some View {
        let allSelected = notebooks.sources.allSatisfy(\.isSelected)
        return Button {
            notebooks.selectAllSources(!allSelected)
        } label: {
            HStack(spacing: 10) {
                SourceCheckbox(isOn: allSelected)
                Text(allSelected ? "Снять все" : "Выбрать все")
                    .font(LAMFont.label)
                    .foregroundStyle(LAMColor.textSecondary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

struct NotebookSourceRow: View {
    let source: NotebookSource
    let isEnriching: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                SourceCheckbox(isOn: source.isSelected)
            }
            .buttonStyle(.plain)
            .disabled(!source.isSearchable)
            .accessibilityLabel(
                source.isSelected
                    ? String(localized: "Исключить из ответа")
                    : String(localized: "Использовать в ответе"))

            Button(action: onOpen) {
                HStack(spacing: 10) {
                    LAMIconTile(systemName: source.symbolName, tint: LAMColor.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.title)
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        subtitle
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        switch source.status {
        case .failed:
            Text(source.error ?? String(localized: "Не удалось обработать"))
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.danger)
                .lineLimit(2)
        case .ready:
            HStack(spacing: 6) {
                Text(details)
                if isEnriching {
                    Text("· конспект…")
                }
            }
            .font(LAMFont.caption)
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text(statusText)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
                LAMProgressBar(value: max(0.02, min(source.progress, 1)), label: statusText)
            }
        }
    }

    private var details: String {
        var parts: [String] = []
        if source.pageCount > 1 { parts.append(String(localized: "\(source.pageCount) стр.")) }
        parts.append(String(localized: "\(LAMFormat.compactCount(source.tokenCount)) ток."))
        if source.ocrMode == .model { parts.append("OCR") }
        return parts.joined(separator: " · ")
    }

    private var statusText: String {
        switch source.status {
        case .queued: String(localized: "В очереди")
        case .extracting: String(localized: "Читаю документ…")
        case .recognizing: String(localized: "Распознаю страницы…")
        case .indexing: String(localized: "Индексирую…")
        case .ready, .failed: ""
        }
    }
}

private struct SourceCheckbox: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.square.fill" : "square")
            .font(LAMFont.icon(.large, .regular))
            .foregroundStyle(isOn ? LAMColor.accent : LAMColor.textTertiary)
            .frame(width: 32, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Text source

struct NotebookTextSourceEditor: View {
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            LAMTextForm(
                title: $title, text: $text, textPrompt: String(localized: "Вставьте или напишите текст")
            ) {}
            .navigationTitle("Текст")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        onSave(title, text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
