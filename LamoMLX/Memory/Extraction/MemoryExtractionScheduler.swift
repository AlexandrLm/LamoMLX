import Foundation

/// Turns the end of a successful answer into at most one extraction job for
/// that exact message set. Duplicate scheduling used to enqueue the same
/// payload repeatedly; the store also deduplicates, but avoiding the write and
/// the worker wake-up keeps passive memory from competing with the next turn.
@MainActor
final class MemoryExtractionScheduler {
    private var lastSignature: [UUID: String] = [:]

    func job(
        conversationID: UUID,
        messages: [ChatMessage]
    ) -> MemoryJob? {
        let relevant = messages.filter { message in
            !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard relevant.contains(where: { $0.role == .user }),
            relevant.contains(where: { $0.role == .assistant })
        else { return nil }

        let selected = relevant.suffix(6)
        let signature = selected.map(\.id.uuidString).joined(separator: "|")
        guard lastSignature[conversationID] != signature else { return nil }
        lastSignature[conversationID] = signature

        let payload = MemoryExtractionJobPayload(
            conversationID: conversationID,
            messageIDs: selected.map(\.id),
            extractorVersion: MemoryExtraction.version)
        guard let data = try? JSONEncoder().encode(payload),
            let json = String(data: data, encoding: .utf8)
        else { return nil }
        return MemoryJob(
            conversationID: conversationID,
            kind: .extraction,
            payload: json)
    }

    func reset(conversationID: UUID) {
        lastSignature.removeValue(forKey: conversationID)
    }

    func resetAll() {
        lastSignature.removeAll()
    }
}
