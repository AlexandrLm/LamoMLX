import Foundation
import GRDB

/// FTS5 tokenizer that wraps `unicode61` and applies the Russian stemmer to
/// every token. Index and query go through the same code, so morphology
/// matches without prefix hacks. Stop words are intentionally not removed
/// here: the query builder owns that decision.
nonisolated final class LamoTokenizer: FTS5WrapperTokenizer {
    static let name = "lamo_ru_en"

    let wrappedTokenizer: any FTS5Tokenizer

    init(db: Database, arguments: [String]) throws {
        wrappedTokenizer = try db.makeTokenizer(
            .unicode61(diacritics: .removeLegacy))
    }

    func accept(
        token: String,
        flags: FTS5TokenFlags,
        for tokenization: FTS5Tokenization,
        tokenCallback: FTS5WrapperTokenCallback
    ) throws {
        try tokenCallback(RussianStemmer.stem(token), flags)
    }
}
