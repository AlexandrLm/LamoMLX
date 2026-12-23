import AppIntents
import Foundation

/// A notebook as Shortcuts and Siri see it.
struct NotebookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Блокнот"
    static let defaultQuery = NotebookEntityQuery()

    let id: UUID

    @Property(title: "Название")
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)", image: DisplayRepresentation.Image(systemName: "books.vertical"))
    }

    init(id: UUID, title: String) {
        self.id = id
        self.title = title
    }

    init(_ notebook: Notebook) {
        self.init(id: notebook.id, title: notebook.title)
    }
}

nonisolated struct NotebookEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [NotebookEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [NotebookEntity] {
        await all().filter { $0.title.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [NotebookEntity] {
        Array(await all().prefix(20))
    }

    @MainActor
    private func all() -> [NotebookEntity] {
        AppServices.shared.notebooks.notebooks.map { NotebookEntity($0) }
    }
}
