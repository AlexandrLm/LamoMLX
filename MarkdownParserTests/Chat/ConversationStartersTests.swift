import Testing

@testable import LamoMLX

struct ConversationStartersTests {
    @Test func aStarterKeepsWhatTheUserTyped() {
        let first = ConversationStarters.draft("про кошек", startingWith: "Объясни простыми словами: ")
        #expect(first == "Объясни простыми словами: про кошек")

        let second = ConversationStarters.draft(first, startingWith: "Напиши вежливое письмо: ")
        #expect(second == "Напиши вежливое письмо: про кошек")
    }

    @Test func aStarterFillsAnEmptyDraft() {
        #expect(ConversationStarters.draft("", startingWith: "Привет: ") == "Привет: ")
    }
}
