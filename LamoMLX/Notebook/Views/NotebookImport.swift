import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Where a new source comes from.
enum NotebookImportKind: CaseIterable, Identifiable {
    case files
    case photos
    case scan
    case link
    case text

    var id: Self { self }

    static var available: [NotebookImportKind] {
        #if os(iOS)
            allCases.filter { $0 != .scan || NotebookDocumentScanner.isAvailable }
        #else
            allCases.filter { $0 != .scan }
        #endif
    }

    var title: String {
        switch self {
        case .files: String(localized: "Файлы")
        case .photos: String(localized: "Фото")
        case .scan: String(localized: "Скан")
        case .link: String(localized: "Ссылка")
        case .text: String(localized: "Текст")
        }
    }

    var detail: String {
        switch self {
        case .files: String(localized: "PDF, Word, Excel…")
        case .photos: String(localized: "Снимки страниц")
        case .scan: String(localized: "Снять камерой")
        case .link: String(localized: "Страница сайта")
        case .text: String(localized: "Вставить свой")
        }
    }

    var icon: DotMatrixIcon.Name {
        switch self {
        case .files: .file
        case .photos: .photo
        case .scan: .scan
        case .link: .globe
        case .text: .text
        }
    }
}

/// Small tiles in one row above the list of sources.
struct NotebookImportStrip: View {
    let onChoose: (NotebookImportKind) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)

    var body: some View {
        // Five names do not fit next to each other in the largest sizes.
        if typeSize.isAccessibilitySize {
            LAMFlow(spacing: 8) { tiles }
        } else {
            HStack(spacing: 8) { tiles }
        }
    }

    private var tiles: some View {
        ForEach(NotebookImportKind.available) { kind in
            Button {
                onChoose(kind)
            } label: {
                VStack(spacing: 10) {
                    DotMatrixIcon(name: kind.icon, dotSize: 1.8, spacing: 0.7)
                        .frame(height: 22)
                    Text(kind.title)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 16 : 4)
                .frame(maxWidth: typeSize.isAccessibilitySize ? nil : .infinity)
                .lamSurface(shape, fill: LAMColor.surface)
                .contentShape(shape)
            }
            .buttonStyle(.lamCard)
            .accessibilityHint(kind.detail)
        }
    }
}

/// The same choices as large tiles: an empty notebook has nothing else to show.
struct NotebookImportGrid: View {
    let onChoose: (NotebookImportKind) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: typeSize.isAccessibilitySize ? 1 : 2)

        let kinds = NotebookImportKind.available
        // An odd one out would leave a hole. Files take the whole row then:
        // most notebooks begin with them.
        let wide = kinds.count.isMultiple(of: 2) ? 0 : 1

        VStack(spacing: 8) {
            ForEach(kinds.prefix(wide)) { tile($0) }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(kinds.dropFirst(wide)) { tile($0) }
            }
        }
    }

    private func tile(_ kind: NotebookImportKind) -> some View {
        AttachmentSourceTile(icon: kind.icon, title: kind.title, subtitle: kind.detail) {
            onChoose(kind)
        }
    }
}

extension View {
    /// Everything that adding a source needs: the pickers, the prompts and
    /// files dropped on the view.
    func notebookImport(
        _ notebooks: NotebookController, request: Binding<NotebookImportKind?>
    ) -> some View {
        modifier(NotebookImportModifier(notebooks: notebooks, request: request))
    }
}

private struct NotebookImportModifier: ViewModifier {
    let notebooks: NotebookController
    @Binding var request: NotebookImportKind?

    @State private var linkText = ""
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isDropTargeted = false

    private func shows(_ kind: NotebookImportKind) -> Binding<Bool> {
        Binding(
            get: { request == kind },
            set: { if !$0, request == kind { request = nil } })
    }

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: shows(.files), allowedContentTypes: Self.contentTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls): notebooks.addFiles(urls)
                case .failure(let error): notebooks.showNotice(error.localizedDescription)
                }
            }
            .photosPicker(
                isPresented: shows(.photos), selection: $pickedPhotos, maxSelectionCount: 10,
                matching: .images)
            .onChange(of: pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                pickedPhotos = []
                Task { await addPhotos(items) }
            }
            .alert("Добавить ссылку", isPresented: shows(.link)) {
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
            .sheet(isPresented: shows(.text)) {
                NotebookTextSourceEditor { title, text in
                    notebooks.addText(title: title, text: text)
                }
                .largeSheetChrome()
            }
            #if os(iOS)
                .fullScreenCover(isPresented: shows(.scan)) {
                    NotebookDocumentScanner { pdf in
                        notebooks.addData(
                            [pdf], name: String(localized: "Скан \(LAMFormat.dayMonth(.now))"),
                            fileExtension: "pdf")
                    } onClose: {
                        request = nil
                    }
                    .ignoresSafeArea()
                }
            #endif
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                if !files.isEmpty { notebooks.addFiles(files) }
                for link in urls where !link.isFileURL { notebooks.addLink(link.absoluteString) }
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

    private static let contentTypes: [UTType] = {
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
                title: $title, text: $text,
                textPrompt: String(localized: "Вставьте или напишите текст")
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
