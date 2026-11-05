import Foundation

/// Local capabilities a tool may need during one answer. Providers are bound
/// to the current chat by `ChatModel`; the engine only forwards them.
nonisolated struct AgentToolContext: Sendable {
    var historySearch: ConversationHistorySearch?
    var memoryWrite: MemoryWriteProvider?
    var skillDiscovery: SkillDiscovery?

    init(
        historySearch: ConversationHistorySearch? = nil,
        memoryWrite: MemoryWriteProvider? = nil,
        skillDiscovery: SkillDiscovery? = nil
    ) {
        self.historySearch = historySearch
        self.memoryWrite = memoryWrite
        self.skillDiscovery = skillDiscovery
    }
}
