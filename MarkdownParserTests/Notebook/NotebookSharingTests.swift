import Foundation
import Testing

@testable import LamoMLX

/// What other apps hand over: the share sheet's inbox and the notebook that
/// takes it in.
@Suite struct NotebookSharingTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("sharing-\(UUID().uuidString)", isDirectory: true)

    private var inbox: SharedInbox { SharedInbox(root: directory) }

    private func deliver(
        _ inbox: SharedInbox, to notebook: UUID? = nil, title: String = "Посылка",
        files: [String: String] = [:], links: [String] = [], texts: [String] = []
    ) throws -> SharedInbox.Delivery {
        var delivery = SharedInbox.Delivery(
            notebookID: notebook, title: title, links: links, texts: texts)
        let folder = try inbox.prepareFolder(for: delivery.id)
        for (name, content) in files {
            try Data(content.utf8).write(to: folder.appendingPathComponent(name))
            delivery.files.append(name)
        }
        try inbox.send(delivery)
        return delivery
    }

    // MARK: - Inbox

    @Test func unfinishedDeliveryIsInvisibleAndCleanedUpLater() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try inbox.prepareFolder(for: UUID())
        #expect(inbox.deliveries().isEmpty)

        inbox.removeAbandoned()
        #expect(FileManager.default.fileExists(atPath: folder.path))
        inbox.removeAbandoned(olderThan: -1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func deliveriesComeOldestFirstAndCannotPointOutside() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var late = SharedInbox.Delivery(title: "b", files: ["../../secret.txt"])
        late.date = Date(timeIntervalSince1970: 200)
        var early = SharedInbox.Delivery(title: "a", texts: ["x"])
        early.date = Date(timeIntervalSince1970: 100)
        try inbox.send(late)
        try inbox.send(early)
        try Data("x".utf8).write(to: directory.appendingPathComponent("secret.txt"))

        #expect(inbox.deliveries().map(\.title) == ["a", "b"])
        #expect(inbox.files(of: late).isEmpty)

        inbox.remove(early)
        #expect(inbox.deliveries().map(\.title) == ["b"])
    }

    @Test func repeatedFileNamesGetNumbers() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try inbox.prepareFolder(for: UUID())
        try Data().write(to: folder.appendingPathComponent("image.jpg"))
        #expect(SharedInbox.freeName("image.jpg", in: folder) == "image 2.jpg")
        #expect(SharedInbox.freeName("a/b/note", in: folder) == "note")
        // The manifest's own name must stay free.
        #expect(SharedInbox.freeName("delivery.json", in: folder) == "file")
    }

    // MARK: - Titles

    @Test func pastedTextIsNamedByItsFirstLine() {
        #expect(SharedItem.title(for: "\n\n## План работ \nдальше") == "План работ")
        #expect(SharedItem.title(for: " \n") == "Текст")
        let long = SharedItem.title(for: String(repeating: "слово ", count: 30))
        #expect(long.count <= 61)
        #expect(long.hasSuffix("слово…"))
    }

    // MARK: - Notebook

    @Test func sharedThingsLandInTheChosenNotebook() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = AppServices.isolated()
        let notebooks = services.notebooks
        let chosen = try #require(notebooks.createNotebook(title: "Работа"))
        notebooks.createNotebook(title: "Другой")
        let database = try #require(notebooks.database)

        _ = try deliver(
            inbox, to: chosen.id, files: ["план.md": "# План\n\nТекст плана."],
            texts: ["Заметка из письма"])
        #expect(notebooks.importShared(from: inbox) == chosen.id)

        let titles = try database.fetchSources(notebookID: chosen.id).map(\.title)
        #expect(Set(titles) == ["план", "Заметка из письма"])
        #expect(inbox.deliveries().isEmpty)
        #expect(notebooks.importShared(from: inbox) == nil)
    }

    @Test func deliveryToADeletedNotebookGetsANewOne() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebooks = AppServices.isolated().notebooks
        _ = try deliver(inbox, to: UUID(), title: "Статья", texts: ["Содержание статьи"])

        let id = try #require(notebooks.importShared(from: inbox))
        #expect(notebooks.notebooks.first { $0.id == id }?.title == "Статья")
    }

    @Test func aRepeatedDeliveryIsReportedAndNotRetriedForever() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebooks = AppServices.isolated().notebooks
        let notebook = try #require(notebooks.createNotebook(title: "Работа"))
        for _ in 0..<2 {
            _ = try deliver(inbox, to: notebook.id, texts: ["Один и тот же текст"])
            notebooks.importShared(from: inbox)
        }
        #expect(notebooks.sources.count == 1)
        #expect(notebooks.notice != nil)
        #expect(inbox.deliveries().isEmpty)
    }

    @Test func addingToAMissingNotebookFails() {
        let notebooks = AppServices.isolated().notebooks
        #expect(throws: NotebookSharingError.self) {
            try notebooks.add([.text("Текст")], to: UUID())
        }
    }

    @Test func theShareSheetSeesNotebookNames() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebooks = AppServices.isolated().notebooks
        let first = try #require(notebooks.createNotebook(title: "Первый"))
        notebooks.publishNotebooks(to: inbox)
        #expect(inbox.notebooks() == [.init(id: first.id, title: "Первый")])

        notebooks.rename(first.id, to: "Переименован")
        notebooks.publishNotebooks(to: inbox)
        #expect(inbox.notebooks().map(\.title) == ["Переименован"])
    }
}
