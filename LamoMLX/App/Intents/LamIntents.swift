import AppIntents
import Foundation
import UniformTypeIdentifiers

/// Every intent that needs an answer opens the app: iOS gives no GPU time to
/// an app in the background, so the model cannot run there.
struct AskIntent: AppIntent {
    static let title: LocalizedStringResource = "Спросить модель"
    static let description = IntentDescription(
        "Открывает новый чат и отправляет вопрос. Модель отвечает на устройстве.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(
        title: "Вопрос", inputOptions: String.IntentInputOptions(multiline: true),
        requestValueDialog: "Что спросить?")
    var prompt: String

    static var parameterSummary: some ParameterSummary {
        Summary("Спросить \(\.$prompt)")
    }

    func perform() async throws -> some IntentResult {
        let prompt = prompt
        await MainActor.run { AppServices.shared.request = .newChat(prompt: prompt) }
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Новый чат"
    static let description = IntentDescription("Открывает пустой чат.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppServices.shared.request = .newChat(prompt: nil) }
        return .result()
    }
}

struct StartVoiceCallIntent: AppIntent {
    static let title: LocalizedStringResource = "Позвонить модели"
    static let description = IntentDescription("Начинает голосовой разговор с моделью.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppServices.shared.request = .openVoice }
        return .result()
    }
}

struct OpenNotebookIntent: OpenIntent {
    static let title: LocalizedStringResource = "Открыть блокнот"
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Блокнот")
    var target: NotebookEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Открыть \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        let id = target.id
        await MainActor.run { AppServices.shared.request = .openNotebook(id) }
        return .result()
    }
}

/// A button for one app: on the Home Screen, in a widget or on the Action button.
struct OpenMiniAppIntent: OpenIntent {
    static let title: LocalizedStringResource = "Открыть мини-приложение"
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Мини-приложение")
    var target: MiniAppEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Открыть \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        let id = target.id
        await MainActor.run { AppServices.shared.request = .openMiniApp(id) }
        return .result()
    }
}

/// Copies the source in the background; reading it continues in the app.
struct AddToNotebookIntent: AppIntent {
    static let title: LocalizedStringResource = "Добавить в блокнот"
    static let description = IntentDescription(
        "Добавляет файлы, ссылку или текст как источники блокнота.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Блокнот")
    var notebook: NotebookEntity

    @Parameter(
        title: "Файлы", supportedContentTypes: [.pdf, .image, .text, .html, .rtf, .data])
    var files: [IntentFile]?

    @Parameter(title: "Ссылка")
    var link: URL?

    @Parameter(title: "Текст", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Добавить \(\.$files) в \(\.$notebook)") {
            \.$link
            \.$text
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var items: [SharedItem] = []
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("intent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for file in files ?? [] {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let name = (file.filename as NSString).lastPathComponent
            let url = directory.appendingPathComponent(name.isEmpty ? "file" : name)
            try file.data.write(to: url)
            items.append(.file(url))
        }
        if let link { items.append(.link(link.absoluteString)) }
        if let text, !text.isEmpty { items.append(.text(text)) }
        guard !items.isEmpty else { throw $files.needsValueError("Что добавить?") }

        let id = notebook.id
        let added = try await MainActor.run {
            try AppServices.shared.notebooks.add(items, to: id)
        }
        return .result(dialog: "Добавлено источников: \(added)")
    }
}

nonisolated struct LamShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskIntent(),
            phrases: ["Спросить \(.applicationName)", "Задать вопрос \(.applicationName)"],
            shortTitle: "Спросить модель", systemImageName: "text.bubble")
        AppShortcut(
            intent: NewChatIntent(),
            phrases: ["Новый чат в \(.applicationName)"],
            shortTitle: "Новый чат", systemImageName: "square.and.pencil")
        AppShortcut(
            intent: StartVoiceCallIntent(),
            phrases: ["Позвонить \(.applicationName)", "Поговорить с \(.applicationName)"],
            shortTitle: "Позвонить модели", systemImageName: "waveform")
        AppShortcut(
            intent: OpenNotebookIntent(),
            phrases: [
                "Открыть блокнот \(\.$target) в \(.applicationName)",
                "Открыть блокнот в \(.applicationName)",
            ],
            shortTitle: "Открыть блокнот", systemImageName: "books.vertical")
        AppShortcut(
            intent: OpenMiniAppIntent(),
            phrases: [
                "Открыть приложение \(\.$target) в \(.applicationName)",
                "Запустить \(\.$target) в \(.applicationName)",
            ],
            shortTitle: "Открыть мини-приложение", systemImageName: "square.grid.2x2")
    }
}
