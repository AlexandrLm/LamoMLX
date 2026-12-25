import CoreGraphics
import Foundation
import HuggingFace
import ImageIO
import MLX
import MLXLMCommon
import MLXVLM
import UniformTypeIdentifiers
import os

/// Optional document OCR model for scans: OvisOCR3 (Qwen3.5 architecture,
/// 0.9B, Apache-2.0) on MLXVLM. It reads tables, formulas and multi-column
/// layouts better than Vision, but costs ~0.6 GB on disk and seconds per page,
/// so it runs only for sources the user marks as "recognize accurately".
/// Vision stays the default recognizer.
actor DocumentOCREngine {
    static let shared = DocumentOCREngine()

    /// MLX conversions of ATH-MaaS/OvisOCR3, revision
    /// 5836ee09721235682afe7229595b688e7ba750bb; the prompt and post-processing
    /// below follow its card. The first has the language model in 5 bits and
    /// the vision tower in 8, the second 6 bits and BF16. Both found 99.6% of
    /// the text on 70 test pages.
    nonisolated static let builds = [
        ModelBuild(
            repositoryID: "alexLam03/OvisOCR3-5bit-mlx",
            revision: "71fad3a37b18109238fd2f9eefeffc31ec19e035", bytes: 637_000_000),
        ModelBuild(
            repositoryID: "alexLam03/OvisOCR3-6bit-mlx",
            revision: "aefa9c9d5655bc62105b0d7d3567ba816ccb82e5", bytes: 833_000_000),
    ]
    nonisolated static var active: ModelBuild {
        ModelBuild.active(of: builds) { cachedDirectory(of: $0) != nil }
    }
    nonisolated static var repositoryID: String { active.repositoryID }
    nonisolated static var approximateBytes: Int64 { active.bytes }
    nonisolated static let requiredFiles = [
        "config.json", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json",
        "model.safetensors",
    ]
    nonisolated static let downloadPatterns = [
        "*.safetensors", "*.json", "*.jinja",
    ]
    /// The card's `document_markdown` task prompt, verbatim: the model was
    /// trained on it, so it is not paraphrased.
    nonisolated static let prompt =
        "Extract all readable content from the image in natural human reading order and output the result as a single Markdown document. For charts or images, represent them using an HTML image tag: <img src=\"images/bbox_{left}_{top}_{right}_{bottom}.jpg\" />, where left, top, right, bottom are bounding box coordinates scaled to [0, 1000). Format formulas as LaTeX. Format tables as HTML: <table>...</table>. Transcribe all other text as standard Markdown. Preserve the original text without translation or paraphrasing."

    #if os(iOS)
        nonisolated static let pagePixels = 1_280
        nonisolated static let minimumAvailableBytes = 2_400_000_000
    #else
        nonisolated static let pagePixels = 1_792
        nonisolated static let minimumAvailableBytes = 0
    #endif
    nonisolated static let maxTokensPerPage = 6_000

    private var container: ModelContainer?
    private var idleUnload: Task<Void, Never>?

    nonisolated static func cachedDirectory(of build: ModelBuild) -> URL? {
        guard let repo = Repo.ID(rawValue: build.repositoryID),
            let directory = try? HubCache.default.snapshotPath(
                repo: repo, kind: .model, commitHash: build.revision)
        else { return nil }
        let manager = FileManager.default
        let complete = requiredFiles.allSatisfy {
            manager.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
        return complete ? directory : nil
    }

    nonisolated static func isDownloaded() -> Bool {
        cachedDirectory(of: active) != nil
    }

    func download(progress: @Sendable @escaping (Double) -> Void) async throws {
        let build = Self.active
        _ = try await HubDownloader().download(
            id: build.repositoryID, revision: build.revision, matching: Self.downloadPatterns,
            useLatest: false,
            progressHandler: { update in progress(min(max(update.fractionCompleted, 0), 1)) })
        guard Self.isDownloaded() else { throw RetrievalError.modelNotDownloaded }
    }

    /// Recognizes one page. Returns nil when the model is missing or the
    /// output is unusable; the caller then falls back to Vision. A page cut
    /// short by the background is read again when the app returns.
    func recognize(_ image: CGImage, page: Int) async -> VisionDocumentExtractor.PageResult? {
        guard let data = Self.png(image) else { return nil }
        defer { scheduleIdleUnload() }
        let output: String
        do {
            output = try await GPUWorkGate.shared.performWhenActive {
                let model = try await self.loadIfNeeded()
                return try await GPUWorkGate.shared.perform { work in
                    try await Self.read(data, with: model, work: work)
                }
            }
        } catch {
            if !(error is CancellationError) {
                AppLog.notebook.error(
                    "Page \(page, privacy: .public) was not read: \(error, privacy: .public)")
            }
            return nil
        }
        let markdown = Self.postprocess(output)
        guard !markdown.isEmpty else { return nil }
        let hasFigures = output.contains("<img ")
        let blocks = TextStructureParser.parse(markdown, isMarkdown: true).map { block in
            var block = block
            block.page = page
            return block
        }
        guard !blocks.isEmpty else { return nil }
        return VisionDocumentExtractor.PageResult(
            blocks: blocks, confidence: 0.9,
            hasTables: hasFigures || blocks.contains { $0.kind == .table })
    }

    private nonisolated static func read(
        _ page: Data, with model: ModelContainer, work: GPUWorkGate.Work
    ) async throws -> String {
        let session = ChatSession(
            model,
            instructions: nil,
            generateParameters: GenerateParameters(
                maxTokens: Self.maxTokensPerPage, temperature: 0,
                repetitionPenalty: 1.05, repetitionContextSize: 64),
            processing: UserInput.Processing(maxPixels: Self.pagePixels * Self.pagePixels),
            additionalContext: ["enable_thinking": false],
            tools: [])
        session.toolDispatch = nil

        var output = ""
        try await session.streamUntilSettled(
            to: Self.prompt, images: PromptComposition.images(from: [page])
        ) { generation in
            try work.check()
            if case .chunk(let text) = generation { output += text }
        }
        try Task.checkCancellation()
        return output
    }

    // MARK: - Post-processing

    /// Follows the card's order: trim, drop image tags, convert HTML tables,
    /// then cut a repeated tail (a known failure of greedy OCR decoding).
    nonisolated static func postprocess(_ raw: String) -> String {
        var text = InferenceEngine.strippingReasoning(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(
            of: #"(?is)<img\b[^>]*/?>"#, with: "", options: .regularExpression)
        text = HTMLStructure.tables(in: text)
        text = text.replacingOccurrences(
            of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        return trimRepeatedTail(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Collapses a line repeated more than three times in a row and a tail
    /// made of one short pattern looping until the token limit.
    nonisolated static func trimRepeatedTail(_ text: String) -> String {
        var lines: [String] = []
        var repeats = 0
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let last = lines.last, !trimmed.isEmpty,
                last.trimmingCharacters(in: .whitespaces) == trimmed
            {
                repeats += 1
                if repeats >= 3 { continue }
            } else if !trimmed.isEmpty {
                repeats = 0
            }
            lines.append(line)
        }
        var result = lines.joined(separator: "\n")
        // A period of 1...80 characters repeated 8+ times at the very end.
        let characters = Array(result)
        let count = characters.count
        guard count > 160 else { return result }
        for period in 1...80 where count >= period * 8 {
            var repeated = 1
            while (repeated + 1) * period <= count {
                let start = count - (repeated + 1) * period
                let candidate = characters[start..<(start + period)]
                let tail = characters[(count - period)..<count]
                guard candidate.elementsEqual(tail) else { break }
                repeated += 1
            }
            if repeated >= 8 {
                result = String(characters[0..<(count - (repeated - 1) * period)])
                break
            }
        }
        return result
    }

    // MARK: - Loading

    private func loadIfNeeded() async throws -> ModelContainer {
        MLXMemoryPolicy.apply()
        if let container { return container }
        guard let directory = Self.cachedDirectory(of: Self.active) else {
            throw RetrievalError.modelNotDownloaded
        }
        #if os(iOS)
            let available = os_proc_available_memory()
            if available > 0, available < Self.minimumAvailableBytes {
                throw RetrievalError.insufficientMemory
            }
        #endif
        await ModelRuntimeSupport.registerIfNeeded()
        let loaded = try await GPUWorkGate.shared.perform { _ in
            try await VLMModelFactory.shared.loadContainer(
                from: directory, using: HuggingFaceTokenizerLoader())
        }
        container = loaded
        return loaded
    }

    /// One source is recognized page after page; the model leaves memory
    /// half a minute after the last page.
    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        idleUnload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    func unload() {
        idleUnload?.cancel()
        idleUnload = nil
        guard container != nil else { return }
        container = nil
        Memory.clearCache()
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
