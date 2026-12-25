import Foundation
import Testing

@testable import LamoMLX

struct VoiceSpeechQueueTests {
    @Test func sentencesAppearWhileTheAnswerIsWritten() {
        var speech = SpokenAnswer()
        var raw = ""
        var spoken: [String] = []
        for chunk in ["Сегодня в Казани ", "минус 3.5 градуса. Вет", "ер слабый, без осадков", "."] {
            raw += chunk
            _ = speech.add(chunk, answerSoFar: raw)
            spoken += speech.takeSentences()
        }
        #expect(spoken == ["Сегодня в Казани минус 3.5 градуса."])
        speech.finish()
        let rest = speech.takeSentences()
        #expect(rest == ["Ветер слабый, без осадков."])
    }

    @Test func aShortSentenceJoinsTheNextOne() {
        var splitter = VoiceSentenceSplitter()
        let sentences = splitter.add("Да. Поезд отходит в восемь утра. Дальше")
        #expect(sentences.map { $0.trimmingCharacters(in: .whitespaces) }
            == ["Да. Поезд отходит в восемь утра."])
        let rest = splitter.finish()
        #expect(rest == "Дальше")
    }

    @Test func strayReasoningIsTakenBack() {
        var speech = SpokenAnswer()
        let first = "The user asks about the weather. I should be brief. "
        let startsOver = speech.add(first, answerSoFar: first)
        let early = speech.takeSentences()
        #expect(!startsOver)
        #expect(!early.isEmpty)

        let second = "</think>На улице тепло и сухо. Зонт"
        let takesBack = speech.add(second, answerSoFar: first + second)
        speech.finish()
        let spoken = speech.takeSentences()
        #expect(takesBack)
        #expect(spoken == ["На улице тепло и сухо.", "Зонт"])
    }

    @Test func linesArePlayedInOrderAndRenderedAhead() async {
        var log: [String] = []
        let queue = VoiceSpeechQueue<String>(
            render: { log.append("render \($0)"); return $0 },
            play: { line in
                log.append("play \(line)")
                await Task.yield()
                log.append("end \(line)")
            })
        await withCheckedContinuation { continuation in
            for line in ["1", "2", "3"] { queue.add(line) }
            queue.finish { continuation.resume() }
        }
        #expect(log.filter { !$0.hasPrefix("render") }
            == ["play 1", "end 1", "play 2", "end 2", "play 3", "end 3"])
        #expect(!queue.isActive)
    }

    @Test func aHeldQueueIsReadyButSilent() async {
        var played: [String] = []
        var started: [Int] = []
        let (rendered, signal) = AsyncStream<Void>.makeStream()
        let queue = VoiceSpeechQueue<String>(
            isHeld: true,
            render: { line in
                signal.yield()
                return line
            },
            play: { played.append($0) })
        queue.onLineStarted = { started.append($0) }
        queue.add("1")
        queue.add("2")
        for await _ in rendered { break }
        for _ in 0..<50 { await Task.yield() }
        #expect(played.isEmpty)

        queue.release()
        await withCheckedContinuation { continuation in
            queue.finish { continuation.resume() }
        }
        #expect(played == ["1", "2"])
        #expect(started == [0, 1])
    }

    @Test func aFailedLineDoesNotStopTheRest() async {
        struct Broken: Error {}
        var played: [String] = []
        let queue = VoiceSpeechQueue<String>(
            render: { line in
                if line == "2" { throw Broken() }
                return line
            },
            play: { played.append($0) })
        await withCheckedContinuation { continuation in
            for line in ["1", "2", "3"] { queue.add(line) }
            queue.finish { continuation.resume() }
        }
        #expect(played == ["1", "3"])
    }

    @Test func stoppingSilencesTheQueueForGood() async {
        var played: [String] = []
        var finished = false
        let (started, signal) = AsyncStream<Void>.makeStream()
        let queue = VoiceSpeechQueue<String>(
            render: { $0 },
            play: { line in
                played.append(line)
                signal.yield()
                try await Task.sleep(for: .seconds(60))
            })
        queue.add("1")
        queue.add("2")
        queue.finish { finished = true }
        for await _ in started { break }

        queue.stop()
        for _ in 0..<50 { await Task.yield() }

        #expect(played == ["1"])
        #expect(!finished)
        #expect(!queue.isActive)
    }
}
