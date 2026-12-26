import Foundation
import Testing

@testable import LamoMLX

struct MiniAppLibraryTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "mini-apps-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func library(_ defaults: UserDefaults = .scratch()) -> MiniAppLibrary {
        MiniAppLibrary(store: MiniAppStore(directory: directory), defaults: defaults)
    }

    private func project(_ title: String) -> MiniAppProject {
        MiniAppProject(files: [
            MiniAppFile(path: "index.html", content: "<title>\(title)</title><p>x</p>")!
        ])
    }

    @Test func anAppAndItsDataSurviveARestart() throws {
        let chat = UUID()
        let first = library()
        first.update(project("Вода"), chat: chat)
        let id = try #require(first.app(ofChat: chat)?.id)
        first.setValue("[1,2]", for: "cups", of: id)
        first.rename(id, to: "Мои стаканы")
        first.setIcon(.cup, of: id)
        first.flush()

        let second = library()
        let app = try #require(second.app(id))
        #expect(app.title == "Мои стаканы" && app.icon == .cup)
        #expect(second.values(of: id) == ["cups": "[1,2]"])
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aNewVersionKeepsTheDataAndTheName() throws {
        let chat = UUID()
        let library = library()
        library.update(project("Вода"), chat: chat)
        let id = try #require(library.apps.first?.id)
        library.setValue("3", for: "count", of: id)
        library.rename(id, to: "Стаканы")
        library.update(project("Трекер воды"), chat: chat)

        #expect(library.apps.map(\.id) == [id])
        #expect(library.app(id)?.title == "Стаканы")
        #expect(library.app(id)?.project.title == "Трекер воды")
        #expect(library.values(of: id) == ["count": "3"])
        library.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func anAppMovesToTheChatItIsChangedIn() throws {
        let library = library()
        library.update(project("Игра"), chat: UUID())
        let id = try #require(library.apps.first?.id)
        let chat = UUID()
        library.update(project("Игра"), chat: chat, app: id)
        #expect(library.apps.count == 1 && library.app(ofChat: chat)?.id == id)
        library.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func takingBackTheFirstVersionRemovesTheApp() {
        let chat = UUID()
        let library = library()
        library.update(project("Игра"), chat: chat)
        library.update(nil, chat: chat)
        #expect(library.apps.isEmpty)
        library.flush()
        #expect(self.library().apps.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aPageThatCannotStartIsNotPutOnTheShelf() {
        let library = library()
        library.update(
            MiniAppProject(files: [MiniAppFile(path: "app.js", content: "1")!]), chat: UUID())
        #expect(library.apps.isEmpty)
    }

    @Test func aRemovedValueIsGoneAndADeletedAppKeepsNothing() throws {
        let library = library()
        library.update(project("Список"), chat: UUID())
        let id = try #require(library.apps.first?.id)
        library.setValue("1", for: "a", of: id)
        library.setValue(nil, for: "a", of: id)
        #expect(library.values(of: id).isEmpty)
        library.setValue("2", for: "b", of: id)
        library.delete(id)
        // The page is still open and writes once more.
        library.setValue("3", for: "b", of: id)
        library.flush()
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: id.uuidString).path))
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func theOneUsedLastComesFirst() throws {
        let library = library()
        library.update(project("Первое"), chat: UUID())
        library.update(project("Второе"), chat: UUID())
        #expect(library.apps.map(\.title) == ["Второе", "Первое"])
        library.opened(try #require(library.apps.last?.id))
        #expect(library.apps.map(\.title) == ["Первое", "Второе"])
        library.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func appsOfOldChatsAreTakenInOnce() {
        let defaults = UserDefaults.scratch()
        let chat = StoredConversation(
            id: UUID(), title: "Чат", createdAt: .now, updatedAt: .now, messages: [],
            miniApp: project("Старое"))
        let library = library(defaults)
        library.importOnce(from: [chat])
        #expect(library.apps.map(\.title) == ["Старое"])
        library.delete(library.apps[0].id)
        library.importOnce(from: [chat])
        #expect(library.apps.isEmpty)
        library.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Icons

    @Test(arguments: [
        ("Список покупок", MiniAppIcon.list), ("Змейка", .snake), ("Помодоро-таймер", .timer),
        ("Калькулятор чаевых", .coin), ("Трекер воды", .drop), ("Дневник настроения", .smile),
        ("Конвертер величин", .arrows), ("Water tracker", .drop), ("Qwerty", .letter),
    ])
    func theIconFollowsTheName(title: String, icon: MiniAppIcon) {
        #expect(MiniAppIcon.suggested(for: title) == icon)
    }

    @Test func everyIconFitsTheGrid() {
        for icon in MiniAppIcon.allCases where icon != .letter {
            let rows = icon.rows ?? []
            #expect(rows.count == 9, "\(icon)")
            #expect(Set(rows.map(\.count)).count == 1 && (rows.first?.count ?? 99) <= 11, "\(icon)")
        }
    }
}
