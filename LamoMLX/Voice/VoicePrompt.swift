import Foundation

/// What the model reads during a voice call. Kept apart from the chat prompt:
/// every answer is spoken aloud, so it must stay short and plain.
nonisolated enum VoicePrompt {
    /// One or two short sentences fit comfortably; the cap only stops a
    /// runaway answer from turning the call into a monologue.
    static let maxTokens = 200
    /// The call history is compact, so a small window keeps KV memory low
    /// and prefill fast on a phone.
    static let contextTokens = 4_096
    /// Exchanges kept in the history handed to the engine.
    static let historyExchangeLimit = 6

    static let coreInstructions = """
    You are talking with the user in a live voice call. Your answer is read aloud by a speech synthesizer.
    Rules:
    - Keep every answer to one or two short sentences, at most about 25 words.
    - Use plain spoken text only: no markdown, lists, code blocks, emoji, or links.
    - Answer directly. Do not repeat the question and do not add a preface.
    - If the user asks for something long, give the short key point and offer to continue.
    """

    /// Language rule for the model. A language picked in settings is named
    /// explicitly; the automatic mode follows the user's message.
    static func languageRule(for language: VoiceLanguage?) -> String {
        if let language {
            return "- Answer only in \(language.englishName) (\(language.code))."
        }
        return "- Answer in the user's language."
    }

    /// Tool-use rule, added only when network tools are enabled for the call.
    static let toolsRule = """
    - You can use the available tools for web search, weather, and links. Use them for current facts or weather, and never read tool names, URLs, or raw tool results aloud.
    """

    /// Stable for the whole call, so the engine can keep the prompt prefix in
    /// the cached KV state between turns. `toolsEnabled` changes the cached
    /// prefix, so it is part of the voice session key.
    static func instructions(
        language: VoiceLanguage? = nil,
        now: Date = Date(),
        toolsEnabled: Bool = true,
        searchEnabled: Bool = true
    ) -> String {
        var ruleLines = [languageRule(for: language)]
        if toolsEnabled {
            ruleLines.append(
                searchEnabled
                    ? toolsRule : toolsRule.replacingOccurrences(of: "web search, ", with: ""))
        }
        let rules = coreInstructions.replacingOccurrences(
            of: "Rules:\n",
            with: "Rules:\n" + ruleLines.joined(separator: "\n") + "\n")
        return rules + "\n\n" + PromptComposition.dateLine(now)
    }

    /// Previous exchanges in engine form. The current question is sent as the
    /// prompt, not included here. Incomplete exchanges are skipped.
    static func history(
        from exchanges: [(user: String, assistant: String)]
    ) -> [ConversationTurn] {
        let complete = exchanges.compactMap { exchange -> (user: String, assistant: String)? in
            let user = exchange.user.trimmingCharacters(in: .whitespacesAndNewlines)
            let assistant = exchange.assistant.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !user.isEmpty, !assistant.isEmpty else { return nil }
            return (user, assistant)
        }
        var turns: [ConversationTurn] = []
        for exchange in complete.suffix(historyExchangeLimit) {
            turns.append(ConversationTurn(role: .user, text: exchange.user))
            turns.append(ConversationTurn(role: .assistant, text: exchange.assistant))
        }
        return turns
    }
}

/// Picks the checkpoint for a voice call. LFM3-1.7B is the base: at 1.7B it
/// answers fastest, and the call listens to one short reply at a time.
nonisolated enum VoiceModelSelector {
    /// Prefers an installed LFM3-1.7B checkpoint (the recommended 4-bit first,
    /// then the smallest). Keeps the current model when it is already an
    /// installed or loaded LFM3. Falls back to the ready chat model when no
    /// LFM3 is on device; returns nil when nothing can answer.
    static func select(
        current: ModelVariant,
        currentIsReady: Bool,
        installed: [ModelVariant]
    ) -> ModelVariant? {
        let lfm3 = installed.filter { $0.familyID == ModelFamily.textID }
        if current.familyID == ModelFamily.textID,
            currentIsReady || lfm3.contains(where: { $0.id == current.id })
        {
            return current
        }
        if let preferred =
            lfm3.first(where: \.isRecommended)
            ?? lfm3.min(by: { $0.weightsBytes < $1.weightsBytes })
        {
            return preferred
        }
        if currentIsReady { return current }
        return nil
    }
}

/// Turns a model answer into plain spoken text for the synthesizer and the
/// call captions: no markdown, links, fences or list markers.
nonisolated enum VoiceSpeechText {
    static func clean(_ text: String) -> String {
        var result = text
        result = replacing(#"```[\s\S]*?```"#, in: result, with: " ")
        result = replacing(#"\[([^\]]+)\]\([^)]+\)"#, in: result, with: "$1")
        result = replacing(#"(?m)^\s{0,3}(?:#{1,6}|[-*+•]|\d+[.)])\s+"#, in: result, with: "")
        for token in ["**", "__", "`", "*", "#", ">", "|"] {
            result = result.replacingOccurrences(of: token, with: token == "|" ? " " : "")
        }
        result = replacing(#"[ \t]+"#, in: result, with: " ")
        result = replacing(#"\s*\n\s*"#, in: result, with: " ")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replacing(
        _ pattern: String, in text: String, with template: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, options: [], range: range, withTemplate: template)
    }
}
