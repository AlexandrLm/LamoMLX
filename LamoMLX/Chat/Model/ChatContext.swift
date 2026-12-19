import Foundation

/// Decides which part of a long chat the model still reads verbatim.
///
/// The engine's KV cache is a rotating window: once a chat outgrows it, MLX
/// silently evicts the oldest tokens — the system prompt first. The chat
/// instead drops whole early turns itself, before the window fills, and hands
/// the model a short summary of them in the system message. Pure functions,
/// so the policy is testable without a model.
nonisolated enum ChatContextPlanner {
    /// Compaction starts once the next turn would push the window past this
    /// share. The rest is headroom for estimate error and tool results.
    static let compactionThreshold = 0.85
    /// After compaction the kept turns, summary, new prompt and answer reserve
    /// fit into this share, so compaction does not repeat every turn.
    static let targetShare = 0.55
    /// Room reserved for the summary inside the system message.
    static let summaryReserveTokens = 320
    /// Per-message chat-template overhead (role markers, separators).
    static let messageOverheadTokens = 8

    /// Tokens a message occupies when replayed: text, attachment blocks and
    /// images. Reasoning is not replayed, so it does not count.
    static func estimatedTokens(for message: ChatMessage) -> Int {
        var tokens = messageOverheadTokens
        tokens += Int(ceil(Double(message.textCharacterCount) / 3.0 * 1.15))
        for attachment in message.attachments {
            if let block = ChatAttachmentPrompt.block(for: attachment) {
                tokens += PromptComposition.estimatedTokens(block)
            }
            tokens += attachment.images.count * PromptComposition.tokensPerImage
        }
        if message.role == .assistant {
            // The replayed source note is small but not free.
            let sources = Set(message.toolActivities.flatMap { $0.sources ?? [] }.map(\.url))
            tokens += min(sources.count, 4) * 30
        }
        return tokens
    }

    /// Room the answer needs: the configured budget, but never more than a
    /// third of the window, or a long-answer setting would force compaction on
    /// every turn.
    static func answerReserve(maxTokens: Int, window: Int) -> Int {
        min(maxTokens, max(512, window / 3))
    }

    /// Index of the first message to keep verbatim, or nil when the next turn
    /// still fits and nothing should change.
    ///
    /// - Parameters:
    ///   - tokens: estimated tokens of every earlier message, oldest first.
    ///   - isUser: whether each earlier message is a user turn. A kept history
    ///     always starts at a user turn, so the model never reads an answer
    ///     without its question.
    ///   - start: index the model currently starts reading at.
    ///   - fixedTokens: system message and tool schemas.
    ///   - incomingTokens: the prompt about to be sent.
    ///   - reserve: room for the answer.
    ///   - window: KV-cache capacity in tokens.
    static func compactionStart(
        tokens: [Int],
        isUser: [Bool],
        start: Int,
        fixedTokens: Int,
        incomingTokens: Int,
        reserve: Int,
        window: Int
    ) -> Int? {
        precondition(tokens.count == isUser.count)
        let start = min(max(0, start), tokens.count)
        let kept = tokens[start...].reduce(0, +)
        let total = fixedTokens + kept + incomingTokens + reserve
        guard Double(total) > Double(window) * compactionThreshold else { return nil }

        let budget =
            Int(Double(window) * targetShare)
            - fixedTokens - summaryReserveTokens - incomingTokens - reserve
        var remaining = kept
        var candidate = start
        // Walk forward, dropping turns until the rest fits. Stop only at a
        // user turn; past the last one everything earlier is dropped.
        while candidate < tokens.count {
            if isUser[candidate], candidate > start, remaining <= budget {
                return candidate
            }
            remaining -= tokens[candidate]
            candidate += 1
        }
        return tokens.count
    }

    /// Correction for the character-based estimate, learned from the real
    /// token count the engine reported for the same context. Clamped so one
    /// odd turn (a huge image, a tool result) cannot skew the plan.
    static func calibration(actual: Int, estimated: Int) -> Double {
        guard actual > 0, estimated > 0 else { return 1 }
        return min(max(Double(actual) / Double(estimated), 0.6), 1.8)
    }

    // MARK: - Summary

    /// Characters of dropped dialogue the summarizer reads. The utility
    /// session has a 4K window; this leaves room for the answer.
    static let summarySourceCharacters = 7_000
    /// Each turn is cut to this many characters so one long answer does not
    /// crowd out the rest of the dropped part.
    static let summaryTurnCharacters = 900
    static let summaryMaxTokens = 260

    /// Model-facing summarization prompt (English on purpose). The previous
    /// summary is folded in, so a chat compacted twice keeps its beginning.
    static func summaryPrompt(previous: String?, dropped: [ChatMessage]) -> String {
        var lines: [String] = []
        for message in dropped {
            var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let names = message.attachments.map(\.name).filter { !$0.isEmpty }
            if !names.isEmpty {
                text += (text.isEmpty ? "" : " ") + "[attached: \(names.joined(separator: ", "))]"
            }
            guard !text.isEmpty else { continue }
            if text.count > summaryTurnCharacters {
                text = String(text.prefix(summaryTurnCharacters)) + "…"
            }
            lines.append((message.role == .user ? "User: " : "Assistant: ") + text)
        }
        // Keep the most recent dropped turns when everything does not fit:
        // the previous summary already covers the oldest part.
        var transcript = lines.joined(separator: "\n\n")
        if transcript.count > summarySourceCharacters {
            transcript = "…" + String(transcript.suffix(summarySourceCharacters))
        }

        // Data first, task last: a small model reads the request it must
        // answer at the end, and does not mistake the chat for its own turn.
        var prompt = "Below is a chat between a user and an assistant.\n"
        if let previous, !previous.isEmpty {
            prompt += "\n<earlier_summary>\n\(previous)\n</earlier_summary>\n"
        }
        prompt += "\n<conversation>\n\(transcript)\n</conversation>\n\n"
        // An English task drags small models into English, and a name then
        // comes back transliterated. Name the language outright.
        let userText = dropped.filter { $0.role == .user }.map(\.text).joined(separator: " ")
        let language =
            isMostlyCyrillic(userText)
            ? "Write it in Russian, starting with «Пользователь»."
            : "Write it in the language the user writes in."
        prompt += """
            Task: write a summary of everything above for the assistant's memory. \
            3–8 short sentences in the third person. \(language) \
            Cover every topic, not only the first one. Keep names exactly as written, numbers, decisions, \
            preferences, code identifiers and open questions. Output only the summary.
            """
        return prompt
    }

    /// LFM3 with reasoning off sometimes writes a draft, a stray `</think>`
    /// and the text again. The part after the tag is the answer, unless it
    /// was cut by the token limit and the draft before it is complete.
    static func settledText(_ raw: String) -> String {
        let split = AnswerCleanup.splitReasoning(raw)
        guard !split.reasoning.isEmpty else { return split.answer }
        guard !split.answer.isEmpty else { return split.reasoning }
        let ends: (String) -> Bool = { text in
            guard let last = text.last else { return false }
            return ".!?…»\")".contains(last)
        }
        return !ends(split.answer) && ends(split.reasoning) ? split.reasoning : split.answer
    }

    /// Whether most letters are Cyrillic: enough to pick the summary language.
    static func isMostlyCyrillic(_ text: String) -> Bool {
        var cyrillic = 0
        var latin = 0
        for scalar in text.unicodeScalars.prefix(4_000) {
            switch scalar.value {
            case 0x0400...0x04FF: cyrillic += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        return cyrillic > latin
    }

    /// Strips what small models wrap a summary in.
    static func cleanedSummary(_ raw: String) -> String? {
        var text = settledText(raw)
        text = text.replacingOccurrences(of: "<summary>", with: "")
            .replacingOccurrences(of: "</summary>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Summary:", "Краткое содержание:", "Резюме:", "Итог:", "Пересказ:"]
        where text.lowercased().hasPrefix(prefix.lowercased()) {
            text = String(text.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.count >= 20 else { return nil }
        if text.count > 1_600 {
            text = String(text.prefix(1_600)) + "…"
        }
        return text
    }

    /// System message for a compacted chat: the user's instructions, then
    /// the summary as data. A blank system prompt still gets the summary;
    /// otherwise the model would lose the beginning entirely.
    static func instructions(systemPrompt: String, summary: String?) -> String {
        guard let summary, !summary.isEmpty else { return systemPrompt }
        let block =
            "[Summary of the earlier part of this conversation; the messages themselves are no longer shown]\n"
            + summary
        let trimmed = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? block : trimmed + "\n\n" + block
    }

    // MARK: - Title

    static let titleMaxTokens = 24

    /// Model-facing prompt for a short chat title.
    static func titlePrompt(question: String, answer: String) -> String {
        let question = String(question.prefix(600))
        let answer = String(answer.prefix(600))
        return """
            Write a title for this chat: 2–6 words in the language of the user's message, \
            no quotes, no trailing period, no emoji. Reply with the title only.

            User: \(question)
            Assistant: \(answer)
            """
    }

    static func cleanedTitle(_ raw: String) -> String? {
        let firstLine =
            settledText(raw).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var title = firstLine
        for prefix in ["Title:", "Название:", "Заголовок:"]
        where title.lowercased().hasPrefix(prefix.lowercased()) {
            title = String(title.dropFirst(prefix.count))
        }
        title = title.trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'«»“”*#.`")))
        guard title.count >= 2, title.count <= 60 else { return nil }
        return title
    }
}
