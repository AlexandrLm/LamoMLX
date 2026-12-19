import SwiftUI

/// Заметки блокнота: сохранённые ответы и свои записи. Заметку можно
/// превратить в источник, чтобы на неё ссылались следующие ответы.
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
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.title)
                                .font(LAMFont.label(15))
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(2)
                            Text(CitationParser.strippingMarkers(note.body))
                                .font(LAMFont.body(13))
                                .foregroundStyle(LAMColor.textSecondary)
                                .lineLimit(3)
                            Text(LAMFormat.dayMonth(note.createdAt))
                                .font(LAMFont.micro(11))
                                .foregroundStyle(LAMColor.textTertiary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
                NotebookNoteEditor(note: note) { updated in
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

    @ViewBuilder
    private func menu(for note: NotebookNote) -> some View {
        Button("Копировать", systemImage: "doc.on.doc") {
            Clipboard.copy(CitationParser.strippingMarkers(note.body))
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
    @State var note: NotebookNote
    let onSave: (NotebookNote) -> Void
    let onAddAsSource: (NotebookNote) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название", text: $note.title)
                }
                Section {
                    TextEditor(text: $note.body)
                        .font(LAMFont.body(15))
                        .frame(minHeight: 280)
                }
                if !note.citations.isEmpty {
                    Section("Источники ответа") {
                        ForEach(note.citations) { citation in
                            Text("[\(citation.number)] \(NotebookMessageView.location(citation, includeTitle: true))")
                                .font(LAMFont.label(12))
                                .foregroundStyle(LAMColor.textSecondary)
                        }
                    }
                }
                Section {
                    Button("Добавить как источник", systemImage: "books.vertical") {
                        onSave(note)
                        onAddAsSource(note)
                        dismiss()
                    }
                    .disabled(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Заметка")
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
