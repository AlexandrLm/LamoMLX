import SwiftUI

/// Notes of the notebook: saved answers and the user's own. A note can become
/// a source, so that later answers cite it.
struct NotebookNotesView: View {
    @Bindable var notebooks: NotebookController
    @State private var editing: NotebookNote?

    var body: some View {
        NavigationStack {
            List {
                if notebooks.notes.isEmpty {
                    EmptyStateCard(
                        icon: "note.text",
                        title: String(localized: "Заметок нет"),
                        message: String(
                            localized:
                                "Сохраняйте удачные ответы кнопкой под ответом или пишите свои заметки."
                        ),
                        size: .compact
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                ForEach(notebooks.notes) { note in
                    Button {
                        editing = note
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.title)
                                .font(LAMFont.rowTitle)
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(2)
                            Text(CitationParser.strippingMarkers(note.body))
                                .font(LAMFont.note)
                                .foregroundStyle(LAMColor.textSecondary)
                                .lineSpacing(2)
                                .lineLimit(4)
                            Text(details(of: note))
                                .font(LAMFont.caption)
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                                .padding(.top, 4)
                        }
                        .multilineTextAlignment(.leading)
                        .lamCard()
                    }
                    .buttonStyle(.lamCard)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(
                        EdgeInsets(
                            top: LAMSpace.cards / 2, leading: LAMSpace.screen,
                            bottom: LAMSpace.cards / 2, trailing: LAMSpace.screen))
                    .contextMenu { menu(for: note) }
                    #if os(iOS)
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", systemImage: "trash", role: .destructive) {
                                notebooks.deleteNote(note.id)
                            }
                        }
                    #endif
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(LAMColor.background)
            .navigationTitle("Заметки")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Новая заметка", systemImage: "square.and.pencil") {
                        guard let id = notebooks.currentID else { return }
                        editing = NotebookNote(
                            notebookID: id, title: String(localized: "Заметка"), body: "")
                    }
                }
            }
            .sheetCloseToolbar()
            .sheet(item: $editing) { note in
                NotebookNoteEditor(notebooks: notebooks, note: note) { updated in
                    if notebooks.notes.contains(where: { $0.id == updated.id }) {
                        notebooks.updateNote(updated)
                    } else {
                        notebooks.addNote(updated)
                    }
                } onAddAsSource: { updated in
                    notebooks.addNoteAsSource(updated)
                }
                .largeSheetChrome()
            }
        }
    }

    /// The day, and the documents a saved answer was taken from.
    private func details(of note: NotebookNote) -> String {
        var parts = [LAMFormat.dayMonth(note.createdAt)]
        for citation in note.citations where !parts.contains(citation.sourceTitle) {
            parts.append(citation.sourceTitle)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func menu(for note: NotebookNote) -> some View {
        Button("Копировать", systemImage: "doc.on.doc") {
            Clipboard.copy(CitationParser.strippingMarkers(note.body))
        }
        ShareLink(item: note.title + "\n\n" + CitationParser.strippingMarkers(note.body)) {
            Label("Поделиться", systemImage: "square.and.arrow.up")
        }
        Button("Добавить как источник", systemImage: "books.vertical") {
            notebooks.addNoteAsSource(note)
        }
        Divider()
        Button("Удалить", systemImage: "trash", role: .destructive) {
            notebooks.deleteNote(note.id)
        }
    }
}

struct NotebookNoteEditor: View {
    let notebooks: NotebookController
    @State var note: NotebookNote
    let onSave: (NotebookNote) -> Void
    let onAddAsSource: (NotebookNote) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var opened: NotebookCitation?

    var body: some View {
        NavigationStack {
            LAMTextForm(
                title: $note.title, text: $note.body, textPrompt: String(localized: "Текст заметки")
            ) {
                if !note.citations.isEmpty {
                    CardSectionLabel(title: String(localized: "Источники ответа"))
                        .padding(.top, 12)
                    NotebookCitationList(citations: note.citations) { opened = $0 }
                }
                Button("Добавить как источник") {
                    onSave(note)
                    onAddAsSource(note)
                    dismiss()
                }
                .buttonStyle(LAMSecondaryButtonStyle())
                .disabled(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("Заметка")
            .sheet(item: $opened) { citation in
                NotebookCitationSheet(notebooks: notebooks, citation: citation)
                    .largeSheetChrome()
            }
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        onSave(note)
                        dismiss()
                    }
                }
            }
        }
    }
}
