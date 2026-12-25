import SwiftUI

/// The notebook screen: sources on the left (in a sheet on iPhone) and the
/// chat about them. `ChatModel` keeps the model, its loading and switching;
/// the notebook only borrows the loaded weights for its answers.
struct NotebookView: View {
    @Bindable var notebooks: NotebookController
    let columnWidth: CGFloat
    @FocusState.Binding var isInputFocused: Bool

    @State private var sheet: NotebookSheet?
    @State private var showsRename = false
    @State private var renameText = ""
    @State private var showsClearConfirmation = false

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var width: CGFloat?

    /// The sources panel is next to the chat where both fit: a Mac window and
    /// an iPad window can be made as narrow as a phone.
    private var showsSidePanel: Bool {
        if let width, width < 700 { return false }
        #if os(macOS)
            return true
        #else
            return sizeClass == .regular
        #endif
    }

    var body: some View {
        Group {
            if showsSidePanel {
                HStack(spacing: 0) {
                    NotebookSourcesPanel(notebooks: notebooks) { source in
                        sheet = .source(source.id)
                    }
                    .frame(width: 320)

                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(width: LAMStroke.hairline)
                        .ignoresSafeArea()

                    conversation
                }
            } else {
                conversation
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(LAMColor.background)
        .navigationTitle(notebooks.current?.title ?? String(localized: "Блокнот"))
        .toolbar { toolbar }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .downloadConsent()
        }
        .alert("Переименовать блокнот", isPresented: $showsRename) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let id = notebooks.currentID { notebooks.rename(id, to: renameText) }
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog(
            "Очистить чат блокнота?", isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Очистить", role: .destructive) { notebooks.clearConversation() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Источники и заметки останутся.")
        }
        .notebookNotice(notebooks)
    }

    private var conversation: some View {
        NotebookConversationView(
            notebooks: notebooks,
            columnWidth: columnWidth,
            isInputFocused: $isInputFocused,
            onCitation: { citation in sheet = .citation(citation) },
            onShowSources: showsSidePanel ? nil : { sheet = .sources },
            onOpenSource: { source in sheet = .source(source.id) },
            onShowAudio: { sheet = .audio }
        )
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if !showsSidePanel {
                    Button("Источники", systemImage: "books.vertical") { sheet = .sources }
                }
                Button("Аудиообзор", systemImage: "waveform") { sheet = .audio }
                Button("Заметки", systemImage: "note.text") { sheet = .notes }
                Button("Переименовать", systemImage: "pencil") {
                    renameText = notebooks.current?.title ?? ""
                    showsRename = true
                }
                Divider()
                Button("Настройки блокнота", systemImage: "slider.horizontal.3") {
                    sheet = .settings
                }
                if !notebooks.messages.isEmpty {
                    Button("Очистить чат", systemImage: "eraser", role: .destructive) {
                        showsClearConfirmation = true
                    }
                    .disabled(notebooks.isAnswering)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel(String(localized: "Действия блокнота"))
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: NotebookSheet) -> some View {
        switch sheet {
        case .sources:
            NavigationStack {
                NotebookSourcesPanel(notebooks: notebooks, isSidePanel: false) { source in
                    self.sheet = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        self.sheet = .source(source.id)
                    }
                }
                .notebookNotice(notebooks)
                .navigationTitle("Источники")
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .sheetCloseToolbar()
            }
            .largeSheetChrome()
        case .notes:
            NotebookNotesView(notebooks: notebooks)
                .largeSheetChrome()
        case .audio:
            NotebookAudioView(notebooks: notebooks)
                .largeSheetChrome()
        case .settings:
            NotebookSettingsView(notebooks: notebooks)
                .largeSheetChrome()
        case .citation(let citation):
            NotebookCitationSheet(notebooks: notebooks, citation: citation)
                .largeSheetChrome()
        case .source(let id):
            NavigationStack {
                NotebookSourceDetailView(notebooks: notebooks, sourceID: id)
                    .sheetCloseToolbar()
            }
            .largeSheetChrome()
        }
    }
}

enum NotebookSheet: Identifiable, Equatable {
    case sources
    case notes
    case audio
    case settings
    case citation(NotebookCitation)
    case source(UUID)

    var id: String {
        switch self {
        case .sources: "sources"
        case .notes: "notes"
        case .audio: "audio"
        case .settings: "settings"
        case .citation(let citation): "citation-\(citation.chunkID)-\(citation.number)"
        case .source(let id): "source-\(id)"
        }
    }
}

extension View {
    /// Shows the notices of the notebook on top of this screen. A sheet covers
    /// the notebook, so a sheet that can cause a notice needs its own.
    func notebookNotice(_ notebooks: NotebookController) -> some View {
        overlay(alignment: .top) {
            if let notice = notebooks.notice {
                NotebookNoticeBanner(text: notice) { notebooks.dismissNotice() }
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .lamAnimation(LAMMotion.move, value: notebooks.notice)
    }
}

/// A short notice above the transcript: an import failed, a note was saved.
struct NotebookNoticeBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            Text(text)
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Capsule(), interactive: true)
        .padding(.horizontal, 20)
        .accessibilityHint(String(localized: "Скрыть уведомление"))
    }
}
