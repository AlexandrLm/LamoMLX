import Foundation
import GRDB
import Testing

@testable import LamoMLX

struct LamoTokenizerTests {
    @Test func stemmedTokenizerMatchesInflectedForms() throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            db.add(tokenizer: LamoTokenizer.self)
        }
        let queue = try DatabaseQueue(configuration: configuration)
        try queue.write { db in
            try db.execute(
                sql: """
                    CREATE VIRTUAL TABLE tokenizer_probe
                    USING fts5(x, tokenize='\(LamoTokenizer.name)')
                    """)
            try db.execute(
                sql: "INSERT INTO tokenizer_probe (x) VALUES ('купил собаку')")
        }

        let count: (String) throws -> Int = { query in
            try queue.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM tokenizer_probe WHERE tokenizer_probe MATCH ?",
                    arguments: [query]) ?? 0
            }
        }
        #expect(try count(#""собаки"*"#) == 1)
        #expect(try count(#""собака"*"#) == 1)
        #expect(try count(#""кошка"*"#) == 0)
    }
}
