import Foundation

extension ChatModel {
    var currentStoredConversation: StoredConversation? {
        guard let id = currentConversationID else { return nil }
        return conversations.first { $0.id == id }
    }

    var isMemoryEnabledForCurrentChat: Bool {
        memory.isEnabled(for: currentStoredConversation)
    }

    /// Per-chat override. Turning memory off for a private chat must not delete
    /// anything; it only stops retrieval and extraction for this conversation.
    func setMemoryEnabledForCurrentChat(_ enabled: Bool) {
        guard let id = currentConversationID,
            let index = conversations.firstIndex(where: { $0.id == id }),
            conversations[index].memoryEnabled != enabled
        else { return }
        conversations[index].memoryEnabled = enabled
        historyStore.save(conversations)
        if enabled {
            memory.handleEngineReady()
        } else {
            memory.cancelPendingMemory()
            memory.cancelToolProposal()
            memory.cancelForget()
            Task { await memory.removeConversationChunks(conversationID: id) }
        }
    }

    /// Explicit commands are deterministic. A model-initiated memory tool is
    /// only a proposal; the user confirms it before anything changes.
    func handleMemoryCommand(
        _ command: MemoryCommand,
        messageID: UUID,
        conversationID: UUID?
    ) {
        Task { [weak self] in
            guard let self else { return }
            if case .remember = command, !self.memory.isEnabled(for: self.currentStoredConversation) {
                self.appendMemoryNotice(String(localized: "Память выключена в этом чате."))
                return
            }
            switch command {
            case .remember(let text):
                let saved = await self.memory.rememberExplicit(
                    text,
                    conversationID: conversationID,
                    messageID: messageID)
                if self.memory.pendingConfirmation != nil {
                    self.appendMemoryNotice(
                        String(localized: "Это чувствительные данные. Подтвердите сохранение на устройстве."))
                } else if saved {
                    self.appendMemoryNotice(String(localized: "Запомнил. Это останется только на этом устройстве."))
                } else {
                    self.appendMemoryNotice(
                        String(localized: "Память выключена или текст не подходит для сохранения."))
                }
            case .forget(let query):
                let hits = await self.memory.requestForget(query: query)
                if hits.isEmpty {
                    self.appendMemoryNotice(String(localized: "Ничего не нашёл по этому запросу."))
                } else {
                    self.appendMemoryNotice(
                        String(localized: "Нашёл \(hits.count) воспоминаний. Подтвердите удаление."))
                }
            case .recallProfile:
                let items = await self.memory.profileMemories()
                if items.isEmpty {
                    self.appendMemoryNotice(String(localized: "Я пока ничего о вас не помню."))
                } else {
                    let list = items.prefix(10).map { "• \($0.text)" }.joined(separator: "\n")
                    self.appendMemoryNotice(String(localized: "Вот что я помню:\n\(list)"))
                }
            case .clearAll:
                self.memory.requestClearAll()
                self.appendMemoryNotice(String(localized: "Подтвердите полную очистку памяти."))
            }
        }
    }

    private func appendMemoryNotice(_ text: String) {
        messages.append(
            ChatMessage(role: .assistant, text: text, stopReason: .stop))
        persistConversation()
        if let conversationID = currentConversationID {
            memory.indexTurn(conversationID: conversationID, messages: messages)
        }
    }
}
