import Foundation

/// Turns the snapshots of a system answer, each with the whole text so far,
/// into the pieces the chat appends.
nonisolated struct SnapshotText: Equatable, Sendable {
    /// What was already passed on, of the text the snapshots repeat now.
    private(set) var sent = ""
    /// Text from before a tool call, when the text after it starts anew.
    private var earlier = ""
    /// Tool calls before the text that is being written now.
    private var toolCalls = 0

    var isEmpty: Bool { sent.isEmpty && earlier.isEmpty }

    /// Everything the reader sees of the answer.
    var whole: String { [earlier, sent].filter { !$0.isEmpty }.joined(separator: "\n\n") }

    /// - Parameter toolCalls: how many tools the answer has called so far. A
    ///   text that starts over after a call is a new paragraph; without a call
    ///   the model has rewritten what it said.
    mutating func advance(to snapshot: String, toolCalls: Int = 0) -> [InferenceEvent] {
        // Half of a character that arrives in two tokens.
        var content = snapshot
        while content.unicodeScalars.last == "\u{FFFD}" { content.unicodeScalars.removeLast() }

        // By bytes: an accent that joins the previous letter changes the
        // last `Character`, though nothing was taken back.
        if content.utf8.starts(with: sent.utf8) {
            let added = String(decoding: content.utf8.dropFirst(sent.utf8.count), as: UTF8.self)
            sent = content
            return added.isEmpty ? [] : [.text(added)]
        }

        if toolCalls > self.toolCalls {
            self.toolCalls = toolCalls
            earlier = whole
            sent = content
            return content.isEmpty ? [] : [.text(content)]
        }

        // The final snapshot may come without the trailing white space.
        if sent.utf8.starts(with: content.utf8),
            String(decoding: sent.utf8.dropFirst(content.utf8.count), as: UTF8.self)
                .allSatisfy(\.isWhitespace)
        {
            return []
        }

        sent = content
        return [.restartText] + (whole.isEmpty ? [] : [.text(whole)])
    }
}
