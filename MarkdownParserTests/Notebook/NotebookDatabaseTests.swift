import Foundation
import Testing

@testable import LamoMLX

/// A class, so that the database of every test is deleted after it.
final class NotebookDatabaseTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("notebook-tests-\(UUID().uuidString)", isDirectory: true)

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func makeDatabase() throws -> NotebookDatabase {
        try NotebookDatabase(directory: directory)
    }

    private func chunk(_ ordinal: Int, _ text: String, section: Int = 0) -> SourceChunk {
        SourceChunk(
            ordinal: ordinal, sectionOrdinal: section, kind: .text, text: text,
            headingPath: "Глава", pageFrom: ordinal, pageTo: ordinal, blockFrom: ordinal,
            blockTo: ordinal + 1, tokens: NotebookTokens.estimate(text), boxes: [])
    }

    /// GRDB ends the process when a tokenizer is registered in a file it
    /// cannot read: the app would crash at every launch.
    @Test func aDamagedFileIsAnErrorAndNotACrash() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8_192)
            .write(to: directory.appendingPathComponent("notebooks.sqlite"))
        #expect(throws: (any Error).self) { try makeDatabase() }
    }

    @Test func fullTextSearchFindsInflectedForms() throws {
        let database = try makeDatabase()
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        let source = NotebookSource(
            notebookID: notebook.id, kind: .markdown, title: "Отчёт", sha256: "a")
        try database.insert(source)
        let ids = try database.replaceDocument(
            sourceID: source.id, sourceTitle: source.title, pages: [], blocks: [],
            sections: [], chunks: [
                chunk(0, "Выручка компании выросла благодаря экспорту."),
                chunk(1, "Расходы на персонал остались прежними."),
            ])
        #expect(ids.count == 2)

        let hits = try database.searchFullText(
            match: NotebookQuery.ftsExpression(for: "выручки и экспорта"),
            sourceIDs: [source.id], limit: 10)
        #expect(hits.first?.id == ids[0])
        #expect(hits.count == 1)

        // Other notebooks' sources are not searched.
        let none = try database.searchFullText(
            match: NotebookQuery.ftsExpression(for: "выручка"), sourceIDs: [UUID()], limit: 10)
        #expect(none.isEmpty)
    }

    @Test func replacingAndDeletingKeepsTheIndexConsistent() throws {
        let database = try makeDatabase()
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        let source = NotebookSource(
            notebookID: notebook.id, kind: .markdown, title: "Отчёт", sha256: "b")
        try database.insert(source)
        try database.replaceDocument(
            sourceID: source.id, sourceTitle: "Отчёт", pages: [], blocks: [], sections: [],
            chunks: [chunk(0, "старый текст про кошек")])
        try database.replaceDocument(
            sourceID: source.id, sourceTitle: "Отчёт", pages: [], blocks: [], sections: [],
            chunks: [chunk(0, "новый текст про собак")])
        let old = try database.searchFullText(
            match: NotebookQuery.ftsExpression(for: "кошки"), sourceIDs: [source.id], limit: 5)
        #expect(old.isEmpty)

        let space = try database.spaceID(provider: "gemma", modelID: "m", dim: 2, recipe: 1)
        let stored = try database.fetchChunks(sourceID: source.id)
        try database.insertVectors(
            [("chunk", String(stored[0].id), source.id, [1, 0])], spaceID: space)
        #expect(try database.spaces(sourceIDs: [source.id], ownerKind: "chunk").count == 1)

        try database.deleteNotebook(notebook.id)
        #expect(try database.fetchSources(notebookID: notebook.id).isEmpty)
        let gone = try database.searchFullText(
            match: NotebookQuery.ftsExpression(for: "собаки"), sourceIDs: [source.id], limit: 5)
        #expect(gone.isEmpty)
        #expect(try database.spaces(sourceIDs: [source.id], ownerKind: "chunk").isEmpty)
    }

    @Test func messagesRoundTripWithCitations() throws {
        let database = try makeDatabase()
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        let citation = NotebookCitation(
            number: 1, chunkID: 7, sourceID: UUID(), sourceTitle: "Док", page: 2,
            headingPath: "Глава", passage: "текст", quote: "текст", boxes: [], support: 0.8)
        let message = NotebookMessage(
            notebookID: notebook.id, role: .assistant, text: "Ответ [1].",
            citations: [citation], mode: .retrieval)
        try database.upsert(message)
        let loaded = try database.fetchMessages(notebookID: notebook.id)
        #expect(loaded.first?.citations == [citation])
        #expect(loaded.first?.mode == .retrieval)
    }

    @Test func vectorIndexRanksByCosine() async throws {
        let database = try makeDatabase()
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        let source = NotebookSource(
            notebookID: notebook.id, kind: .markdown, title: "Отчёт", sha256: "c")
        try database.insert(source)
        let ids = try database.replaceDocument(
            sourceID: source.id, sourceTitle: "Отчёт", pages: [], blocks: [], sections: [],
            chunks: [chunk(0, "a"), chunk(1, "b"), chunk(2, "c")])
        let space = try database.spaceID(provider: "gemma", modelID: "m", dim: 3, recipe: 1)
        try database.insertVectors(
            [
                ("chunk", String(ids[0]), source.id, [1, 0, 0]),
                ("chunk", String(ids[1]), source.id, [0, 1, 0]),
                ("chunk", String(ids[2]), source.id, [0.7, 0.7, 0]),
            ], spaceID: space)
        let index = NotebookVectorIndex(database: database)
        let hits = try await index.search(
            query: [1, 0, 0], sourceIDs: [source.id], spaceID: space, dim: 3, limit: 2)
        #expect(hits.map(\.ownerID) == [String(ids[0]), String(ids[2])])
    }
}
