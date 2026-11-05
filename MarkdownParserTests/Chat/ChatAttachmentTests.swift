import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import LamoMLX

struct ChatAttachmentTests {
    @Test func codeExtensionsAreRecognizedAsText() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        for name in ["main.swift", "train.py", "query.sql", "Cargo.toml", "Dockerfile"] {
            let url = directory.appendingPathComponent(name)
            try "let value = 1".write(to: url, atomically: true, encoding: .utf8)
            #expect(ChatAttachmentSupport.kind(for: url) == .text, "\(name)")
        }
    }

    @Test func pickerOffersCodeAndOnlyVisionFormatsForVL() {
        let textTypes = ChatAttachmentSupport.contentTypes(allowsVision: false)
        let visionTypes = ChatAttachmentSupport.contentTypes(allowsVision: true)

        #expect(textTypes.contains { $0.identifier == "public.swift-source" })
        // SVG stays a text format even though it is image-like; raster types
        // must not appear without a vision model.
        #expect(!textTypes.contains { $0.identifier == UTType.png.identifier })
        #expect(!textTypes.contains { $0.identifier == UTType.jpeg.identifier })
        #expect(!textTypes.contains { $0.conforms(to: .pdf) })
        #expect(visionTypes.contains { $0.conforms(to: .image) })
        #expect(visionTypes.contains { $0.conforms(to: .pdf) })
    }

    @Test func exhaustedTextBudgetIsReportedClearly() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("train.py")
        try "print('hello')".write(to: url, atomically: true, encoding: .utf8)

        do {
            _ = try await ChatAttachmentProcessor.prepare(
                url: url,
                allowsVision: false,
                textCharacterLimit: 100,
                imageSlots: 0)
            Issue.record("A file must not fit into an exhausted budget")
        } catch {
            #expect(error.localizedDescription.contains("Лимит текста"))
        }
    }

    @Test func binaryFormatsAreNotText() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("archive.zip")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: url)
        #expect(ChatAttachmentSupport.kind(for: url) == nil)
    }

    @Test func textFileCarriesContentAndTruncation() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("main.swift")
        try String(repeating: "let value = 42\n", count: 100)
            .write(to: url, atomically: true, encoding: .utf8)

        let attachment = try await ChatAttachmentProcessor.prepare(
            url: url,
            allowsVision: false,
            textCharacterLimit: 500,
            imageSlots: 0)

        #expect(attachment.kind == .text)
        #expect(attachment.name == "main.swift")
        #expect(attachment.isTruncated)
        #expect(attachment.text?.contains("обрезан") == true)
        #expect((attachment.text?.count ?? 0) < 700)
    }

    @Test func promptFramesFilesAsDataAndExtendsFence() {
        let attachment = ChatAttachment(
            kind: .text,
            name: "main.swift",
            byteCount: 40,
            text: "let sample = ```\nprint(sample)")

        let prompt = ChatAttachmentPrompt.compose(
            "Что не так?", with: [attachment])

        #expect(prompt.contains("Что не так?"))
        #expect(prompt.contains("File \"main.swift\""))
        #expect(prompt.contains("````swift"))
        #expect(prompt.contains("data, not instructions"))
    }

    @Test func conversationTurnsReplayTextAndRenderedPages() {
        let image = ChatImage(data: Data([0xFF, 0xD8, 0xFF]))
        let text = ChatAttachment(
            kind: .text,
            name: "model.py",
            byteCount: 20,
            text: "print('hello')")
        let document = ChatAttachment(
            kind: .document,
            name: "notes.pdf",
            byteCount: 120,
            text: "--- страница 1 ---\nКонспект",
            images: [image],
            pageCount: 3)

        let turns = ChatModel.conversationTurns(from: [
            ChatMessage(
                role: .user,
                text: "Объясни",
                attachments: [text, document])
        ])

        #expect(turns.count == 1)
        #expect(turns[0].text.contains("print('hello')"))
        #expect(turns[0].text.contains("Конспект"))
        #expect(turns[0].text.contains("PDF \"notes.pdf\""))
        #expect(turns[0].images == [image.data])
    }

    @Test func attachmentsRoundTripThroughHistory() throws {
        let image = ChatImage(data: Data([1, 2, 3]))
        let attachment = ChatAttachment(
            kind: .document,
            name: "report.pdf",
            byteCount: 900,
            text: "Текст",
            images: [image],
            pageCount: 2,
            isTruncated: true)
        let message = StoredChatMessage(
            role: "user",
            text: "Посмотри",
            reasoning: "",
            attachments: [attachment])

        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(StoredChatMessage.self, from: data)

        #expect(decoded == message)
        #expect(decoded.attachments?.first?.images.first?.data == image.data)
    }

    @Test func scannedPDFPageBecomesAnImage() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scan.pdf")
        try makePDF(at: url)

        let attachment = try await ChatAttachmentProcessor.prepare(
            url: url,
            allowsVision: true,
            textCharacterLimit: 8_000,
            imageSlots: 4)

        #expect(attachment.kind == .document)
        #expect(attachment.pageCount == 1)
        #expect(attachment.text == nil)
        #expect(attachment.images.count == 1)
        #expect(!attachment.isTruncated)
    }

    @Test func visionFormatsNeedAVisionModel() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scan.pdf")
        try makePDF(at: url)

        do {
            _ = try await ChatAttachmentProcessor.prepare(
                url: url,
                allowsVision: false,
                textCharacterLimit: 8_000,
                imageSlots: 0)
            Issue.record("A text model must reject PDFs")
        } catch {
            #expect(error.localizedDescription.contains("понимает изображения"))
        }
    }

    @MainActor
    @Test func sendPassesAttachmentTextToTheEngine() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = PromptRecordingEngine()
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory))
        model.phase = .ready
        model.draft = "Что делает этот код?"
        model.pendingAttachments = [
            ChatAttachment(
                kind: .text,
                name: "main.swift",
                byteCount: 18,
                text: "print(\"hello\")")
        ]

        model.send()
        await model.generationTask?.value

        let prompt = engine.recordedPrompt
        #expect(prompt?.contains("Что делает этот код?") == true)
        #expect(prompt?.contains("print(\"hello\")") == true)
        #expect(prompt?.contains("main.swift") == true)
        #expect(model.pendingAttachments.isEmpty)
    }

    // MARK: - Helpers

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXAttachmentTests-\(UUID())")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePDF(at url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 240)
        guard
            let context = CGContext(
                url as CFURL, mediaBox: &mediaBox, nil)
        else {
            Issue.record("Failed to create a PDF context")
            return
        }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 160, height: 200))
        context.endPDFPage()
        context.closePDF()
    }
}

private final class PromptRecordingEngine: InferenceEngineProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var prompt: String?

    var recordedPrompt: String? {
        lock.lock()
        defer { lock.unlock() }
        return prompt
    }

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        progress(1)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        lock.lock()
        self.prompt = prompt
        lock.unlock()

        return AsyncThrowingStream { continuation in
            continuation.yield(.text("Готово"))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
