import AppIntents
import Foundation

/// A mini app as Shortcuts and Siri see it.
struct MiniAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Мини-приложение"
    static let defaultQuery = MiniAppEntityQuery()

    let id: UUID

    @Property(title: "Название")
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)", image: DisplayRepresentation.Image(systemName: "square.grid.2x2"))
    }

    init(_ app: MiniApp) {
        id = app.id
        title = app.title
    }
}

nonisolated struct MiniAppEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [MiniAppEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [MiniAppEntity] {
        await all().filter { $0.title.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [MiniAppEntity] {
        Array(await all().prefix(20))
    }

    @MainActor
    private func all() -> [MiniAppEntity] {
        AppServices.shared.miniApps.apps.map { MiniAppEntity($0) }
    }
}
