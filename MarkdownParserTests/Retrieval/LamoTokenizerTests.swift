import Foundation
import Testing

@testable import LamoMLX

struct MemoryTokenizerTests {
    @Test func stemmedTokenizerMatchesInflectedForms() async throws {
        let store = try MemoryStore.inMemory()
        try await store.database.queue.write { db in
            try db.execute(
                sql: """
                    CREATE VIRTUAL TABLE tokenizer_probe
                    USING fts5(x, tokenize='lamo_ru_en')
                    """)
            try db.execute(
                sql: "INSERT INTO tokenizer_probe (x) VALUES ('купил собаку')")
        }

        let (inflected, lemma) = try await store.database.queue.read { db in
            (
                try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM tokenizer_probe
                        WHERE tokenizer_probe MATCH ?
                        """,
                    arguments: [#""собаки"*"#]) ?? 0,
                try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM tokenizer_probe
                        WHERE tokenizer_probe MATCH ?
                        """,
                    arguments: [#""собака"*"#]) ?? 0
            )
        }
        #expect(inflected == 1)
        #expect(lemma == 1)
    }
}
