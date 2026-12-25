import Foundation

extension ChatModel {
    /// Keeps a voice call as a chat, so what was said can be read and
    /// continued in writing. Called again for the same call, it updates the
    /// chat. The open chat is left alone.
    func saveCall(_ turns: [VoiceTurn], id: UUID, startedAt: Date) {
        let messages = turns.flatMap { turn -> [StoredChatMessage] in
            let answer = turn.answer
            guard !turn.user.isEmpty, !answer.isEmpty else { return [] }
            return [
                StoredChatMessage(
                    role: "user", text: turn.user, reasoning: "", id: turn.id),
                StoredChatMessage(
                    role: "assistant", text: answer, reasoning: "",
                    toolActivities: turn.activities.isEmpty ? nil : turn.activities,
                    id: turn.answerID),
            ]
        }
        // The user may have opened the chat and gone on in writing.
        guard let first = messages.first, id != currentConversationID else { return }
        let title = StoredConversation.makeTitle(from: first.text)
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            guard conversations[index].messages != messages else { return }
            conversations[index].messages = messages
            conversations[index].updatedAt = Date()
        } else {
            conversations.append(
                StoredConversation(
                    id: id, title: title, createdAt: startedAt, messages: messages,
                    agentMode: AgentMode.chat.rawValue))
        }
        conversationSearchIndex[id] = Self.searchText(title: title, messages: messages)
        conversations.sort { $0.updatedAt > $1.updatedAt }
        scheduleHistoryWrite(id)
    }
}
