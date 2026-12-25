import Foundation

/// Small models finish the work and then print the whole file again. A short
/// snippet in the closing sentence is fine; a longer listing repeats what the
/// files already contain and only costs time.
nonisolated struct AgentAnswerFilter {
    private static let maxSnippetLines = 8

    /// Text that may turn out to be the start of a listing.
    private var held = ""

    /// The part of the answer that can be shown now. `isListing` means the rest
    /// is not worth waiting for.
    mutating func pass(_ chunk: String) -> (text: String, isListing: Bool) {
        held += chunk
        var shown = ""
        while let start = held.range(of: "```") {
            shown += held[..<start.lowerBound]
            held = String(held[start.lowerBound...])
            let body = held.dropFirst(3)
            guard let end = body.range(of: "```") else {
                let isListing = held.count { $0 == "\n" } > Self.maxSnippetLines
                return (shown, isListing)
            }
            shown += held[..<end.upperBound]
            held = String(held[end.upperBound...])
        }
        // One or two backticks at the end may become a fence.
        let tail = held.reversed().prefix { $0 == "`" }.count
        shown += held.dropLast(tail)
        held = String(held.suffix(tail))
        return (shown, false)
    }

    /// What is left when the answer ends by itself.
    mutating func finish() -> String {
        defer { held = "" }
        return held
    }
}
