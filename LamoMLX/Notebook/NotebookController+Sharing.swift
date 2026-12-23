import Foundation

/// Something handed to a notebook from outside its screen.
nonisolated enum SharedItem: Sendable, Equatable {
    case file(URL)
    case link(String)
    case text(String)

    /// The first words of a pasted text, as its title.
    static func title(for text: String) -> String {
        let line =
            text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#* \t")) }
            .first { !$0.isEmpty } ?? ""
        guard line.count > 60 else { return line.isEmpty ? String(localized: "Текст") : line }
        let cut = line.prefix(60)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<end]) + "…"
    }
}

nonisolated enum NotebookSharingError: LocalizedError {
    case missingNotebook

    var errorDescription: String? {
        String(localized: "Этого блокнота больше нет.")
    }
}

extension NotebookController {
    /// Tells the share sheet which notebooks there are.
    func publishNotebooks(to inbox: SharedInbox?) {
        inbox?.publish(notebooks.map { .init(id: $0.id, title: $0.title) })
    }

    /// Takes in what the share sheet left. Returns the notebook that received
    /// the latest delivery.
    @discardableResult
    func importShared(from inbox: SharedInbox?) -> UUID? {
        guard let inbox else { return nil }
        inbox.removeAbandoned()
        var latest: UUID?
        for delivery in inbox.deliveries() {
            let items =
                inbox.files(of: delivery).map(SharedItem.file)
                + delivery.links.map(SharedItem.link) + delivery.texts.map(SharedItem.text)
            guard !items.isEmpty else {
                inbox.remove(delivery)
                continue
            }
            let existing = delivery.notebookID.flatMap { id in notebooks.first { $0.id == id } }
            // The chosen notebook may be gone by now: nothing sent is lost.
            guard let notebook = existing ?? createNotebook(title: delivery.title) else {
                // The database is unavailable; try again next time.
                return latest
            }
            do {
                try add(items, to: notebook.id)
            } catch {
                // Already in the notebook or unreadable: trying again would
                // fail the same way.
                showNotice(error.localizedDescription)
            }
            inbox.remove(delivery)
            latest = notebook.id
        }
        return latest
    }
}
