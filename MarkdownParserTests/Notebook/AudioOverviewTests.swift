import AVFAudio
import Foundation
import Testing

@testable import LamoMLX

/// The audio overview without the model and the voice.
@Suite struct AudioOverviewTests {
    // MARK: - The picture of the sound

    @Test func theLoudPartOfARecordingIsTaller() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<16_000 {
            samples[index] = (index < 8_000 ? 0.05 : 0.8) * sin(Float(index) * 0.3)
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }

        let levels = try await AudioLevels.read(url, count: 20)
        #expect(levels.count == 20)
        #expect(levels.allSatisfy { (0...1).contains($0) })
        #expect(levels[..<9].max()! < levels[11...].min()!)
    }

    @Test func silenceStaysFlat() {
        #expect(AudioLevels.normalized([0, 0.0001, 0]) == [0, 0, 0])
        #expect(AudioLevels.normalized([]) == [])
    }

    @Test func anOverviewRecordedEarlierStillOpens() throws {
        let old = #"{"language":"ru","modelID":"m","createdAt":0,"sourceIDs":[],"lines":[],"duration":3}"#
        let overview = try JSONDecoder().decode(AudioOverview.self, from: Data(old.utf8))
        #expect(overview.levels == nil)
    }

    // MARK: - Chapters

    private func material(
        _ title: String, sections: [(title: String, words: Int)], language: String = "ru",
        summary: String? = nil
    ) -> AudioOverviewWriter.Material {
        var source = NotebookSource(
            notebookID: UUID(), kind: .markdown, title: title, sha256: title)
        source.language = language
        source.tokenCount = sections.reduce(0) { $0 + $1.words }
        return AudioOverviewWriter.Material(
            source: source,
            sections: sections.enumerated().map { index, section in
                SourceSection(
                    ordinal: index, parentOrdinal: nil, title: section.title, level: 1,
                    pageFrom: nil, pageTo: nil, blockFrom: index, blockTo: index + 1,
                    summary: summary, summaryModelID: nil)
            },
            blocks: sections.map { section in
                SourceBlock(
                    kind: .paragraph,
                    text: Array(repeating: "слово", count: section.words).joined(separator: " "))
            })
    }

    @Test func everySourceGetsAChapterAndLongOnesGetMore() {
        let chapters = AudioOverviewWriter.chapters([
            material("Короткий", sections: [("А", 40), ("Б", 40)]),
            material("Длинный", sections: (0..<12).map { ("Р\($0)", 900) }),
        ])
        #expect(chapters.count == AudioOverviewWriter.maximumChapters)
        #expect(chapters.first?.sourceTitle == "Короткий")
        #expect(chapters.count { $0.sourceTitle == "Длинный" } == 7)
        #expect(
            chapters.allSatisfy {
                NotebookTokens.estimate($0.text) <= AudioOverviewWriter.inputTokens + 50
            })
    }

    @Test func aShortNoteIsOneChapterAndAnEmptyOneIsSkipped() {
        let chapters = AudioOverviewWriter.chapters([
            material("Пустой", sections: []),
            material("Заметка", sections: [("А", 30), ("Б", 30)]),
        ])
        #expect(chapters.count == 1)
        #expect(chapters.first?.text.contains("Б\n") == true)
    }

    @Test func aLongSectionIsReplacedByItsSummary() {
        let chapters = AudioOverviewWriter.chapters([
            material("Книга", sections: [("Глава", 9_000)], summary: "Краткий конспект главы.")
        ])
        #expect(chapters.first?.text == "Глава\nКраткий конспект главы.")
    }

    @Test(arguments: [1, 2, 3, 5, 9])
    func splitKeepsOrderAndLosesNothing(count: Int) {
        let texts = [10, 900, 20, 30, 400].map { String(repeating: "а", count: $0) }
        let ranges = AudioOverviewWriter.split(texts, into: count)
        #expect(ranges.count == min(count, texts.count))
        #expect(ranges.flatMap { Array($0) } == Array(texts.indices))
        #expect(ranges.allSatisfy { !$0.isEmpty })
    }

    @Test func theLanguageOfMostTextWins() {
        #expect(
            AudioOverviewWriter.language(of: [
                material("a", sections: [("A", 10)], language: "en"),
                material("б", sections: [("Б", 500)], language: "ru"),
            ]) == "ru")
    }

    // MARK: - Script

    @Test func parsesTheReplyAndRemovesMarkup() {
        let reply = AudioOverviewWriter.parse(
            "**QUESTION:** Сколько людей в компании?\n**ANSWER:** В ней **418** сотрудников [1].",
            material: "На конец года — 418 сотрудников.")
        #expect(reply.question == "Сколько людей в компании?")
        #expect(reply.answer == "В ней 418 сотрудников.")
    }

    @Test func dropsSentencesWithInventedNumbers() {
        let reply = AudioOverviewWriter.parse(
            "QUESTION: Что было в 1999 году?\nANSWER: Выручка — 12 500 рублей. Прибыль выросла на 30%. Офис в Петрозаводске.",
            material: "Выручка 12500 рублей. Офис в Петрозаводске.")
        #expect(reply.question.isEmpty)
        #expect(reply.answer == "Выручка — 12 500 рублей. Офис в Петрозаводске.")
    }

    @Test func aTurnIsShortAndEndsWithAWholeSentence() {
        let cut = AudioOverviewWriter.parse(
            "ANSWER: Паводок затопил склад. Его перенесли выше. В апреле этого", material: "")
        #expect(cut.answer == "Паводок затопил склад. Его перенесли выше.")
        let long = AudioOverviewWriter.parse(
            "ANSWER: " + (0..<9).map { _ in "Мост стоит на реке." }.joined(separator: " "),
            material: "")
        #expect(
            CitationVerifier.split(long.answer).count == AudioOverviewWriter.maximumSentences)
    }

    @Test func stressMarksAndStrayChineseAreRemoved() {
        let reply = AudioOverviewWriter.parse(
            "ANSWER: Сопка Лыса\u{0301}я стоит у реки. Паводок 造成了 ущерб. Лес поднялся выше.",
            material: "Сопка Лысая. Паводок. Лес.")
        #expect(reply.answer == "Сопка Лысая стоит у реки. Лес поднялся выше.")
        let chinese = AudioOverviewWriter.parse("ANSWER: 桥很长。", material: "桥很长。")
        #expect(chinese.answer == "桥很长。")
    }

    @Test func aReplyWithoutLabelsIsTheAnswer() {
        let reply = AudioOverviewWriter.parse("Мост построили давно.", material: "")
        #expect(reply == .init(question: "", answer: "Мост построили давно."))
    }

    @Test func numbersCompareAcrossNotations() {
        #expect(AudioOverviewWriter.numbers(in: "7,5 млн и 12\u{00A0}500") == ["7.5", "12500"])
        #expect(AudioOverviewWriter.numbers(in: "1 250 000 рублей") == ["1250000"])
        #expect(AudioOverviewWriter.numbers(in: "в 2024 418 человек") == ["2024", "418"])
    }

    @Test func theScriptNamesSourcesAndSkipsFailedChapters() async throws {
        let engine = OverviewEngine(replies: [
            "QUESTION: Первый?\nANSWER: Ответ первый.", "", "QUESTION: Третий?\nANSWER: Ответ третий.",
        ])
        let first = UUID()
        let second = UUID()
        let chapters = [
            AudioOverviewWriter.Chapter(sourceID: first, sourceTitle: "А", title: "1", text: "т"),
            .init(sourceID: first, sourceTitle: "А", title: "2", text: "т"),
            .init(sourceID: second, sourceTitle: "Б", title: "3", text: "т"),
        ]
        let lines = try await AudioOverviewWriter(engine: engine).script(
            title: "Блокнот", chapters: chapters, language: "ru", progress: { _ in })
        #expect(
            lines.map(\.text) == [
                "Блокнот. Коротко о главном.", "Источник: А.", "Первый?", "Ответ первый.",
                "Источник: Б.", "Третий?", "Ответ третий.",
                "На этом всё. Подробности — в самих источниках.",
            ])
        #expect(lines.map(\.id) == Array(lines.indices))
        #expect(lines.filter { $0.speaker == .narrator }.count == 2)
    }

    @Test func aScriptWithNothingToSayIsAnError() async {
        let chapter = AudioOverviewWriter.Chapter(
            sourceID: UUID(), sourceTitle: "А", title: "1", text: "т")
        await #expect(throws: AudioOverviewError.emptyScript) {
            try await AudioOverviewWriter(engine: OverviewEngine(replies: [""])).script(
                title: "Блокнот", chapters: [chapter], language: "ru", progress: { _ in })
        }
    }

    // MARK: - Recording

    private struct ToneNarrator: OverviewNarrating {
        let sampleRate: Double = 44_100

        /// Half a second of a quiet tone for any sentence.
        func samples(
            for text: String, speaker: AudioOverview.Speaker
        ) async throws -> [Float] {
            (0..<22_050).map { 0.2 * sin(Float($0) * (speaker == .host ? 0.06 : 0.03)) }
        }
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("overview-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func recordsAFileThatMatchesTheTimes() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("a.m4a")
        let result = try await AudioOverviewRecorder(narrator: ToneNarrator()).record(
            [
                .init(id: 0, speaker: .host, text: "Вопрос?"),
                .init(id: 1, speaker: .narrator, text: "Первое предложение. Второе предложение."),
            ], to: url, progress: { _ in })

        #expect(result.lines[0].start == 0)
        #expect(abs(result.lines[0].end - 0.5) < 0.001)
        #expect(abs(result.lines[1].start - 1.05) < 0.001)
        #expect(abs(result.lines[1].end - 2.23) < 0.001)
        let file = try AVAudioFile(forReading: url)
        let length = Double(file.length) / file.processingFormat.sampleRate
        #expect(abs(length - result.duration) < 0.1)
    }

    @Test func theStoreReplacesAndDeletesTheRecording() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AudioOverviewStore(folder: root.appendingPathComponent("audio"))
        #expect(try store.load() == nil)

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for text in ["первый", "второй"] {
            let recording = root.appendingPathComponent("new.m4a")
            try Data(text.utf8).write(to: recording)
            try store.save(
                AudioOverview(
                    language: "ru", modelID: "m", sourceIDs: [],
                    lines: [.init(id: 0, speaker: .host, text: text)]),
                recording: recording)
            #expect(try store.load()?.lines.first?.text == text)
            #expect(try Data(contentsOf: store.audioURL) == Data(text.utf8))
        }
        try store.delete()
        #expect(try store.load() == nil)
    }

    @Test func pausesBelongToTheLineBefore() {
        let overview = AudioOverview(
            language: "ru", modelID: "m", sourceIDs: [],
            lines: [
                .init(id: 0, speaker: .host, text: "а", start: 0, end: 1),
                .init(id: 1, speaker: .narrator, text: "б", start: 1.5, end: 3),
            ])
        #expect(overview.line(at: 1.2)?.id == 0)
        #expect(overview.line(at: 1.5)?.id == 1)
        #expect(overview.line(at: 99)?.id == 1)
    }
}

/// Answers utility prompts from a list.
private final class OverviewEngine: InferenceEngineProtocol {
    private var replies: [String]

    init(replies: [String]) {
        self.replies = replies
    }

    func complete(_ request: UtilityRequest) async throws -> String {
        replies.isEmpty ? "" : replies.removeFirst()
    }

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {}
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}
    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
