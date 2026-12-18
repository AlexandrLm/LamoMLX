import Foundation

/// Snowball Russian stemmer. Only Cyrillic tokens of at least four letters are
/// touched; everything else, including numbers and Latin words, is returned
/// unchanged. The stemmer is used by the custom FTS tokenizer and by the
/// lexical-coverage check, so both sides of a comparison agree.
nonisolated enum RussianStemmer {
    static func stem(_ word: String) -> String {
        let lowered = word.lowercased().replacingOccurrences(of: "ё", with: "е")
        guard lowered.count >= 4, lowered.allSatisfy(isCyrillic) else {
            return word
        }
        var letters = Array(lowered)
        guard let rv = rvStart(letters) else { return word }
        let r1 = nextRegion(letters, from: 0)
        let r2 = nextRegion(letters, from: r1)

        step1(&letters, rv: rv)
        if endsWithin(letters, "и", region: rv) {
            letters.removeLast()
        }
        if endsWithin(letters, "ость", region: r2) {
            letters.removeLast(4)
        } else if endsWithin(letters, "ост", region: r2) {
            letters.removeLast(3)
        }
        step4(&letters, rv: rv)

        return String(letters)
    }

    // MARK: - Steps

    private static func step1(_ letters: inout [Character], rv: Int) {
        if let length = longestSuffix(letters, perfective, region: rv)
            ?? longestSuffix(letters, perfectiveAfterAOrYa, region: rv, afterAOrYa: true)
        {
            letters.removeLast(length)
            return
        }
        if let length = longestSuffix(letters, ["ся", "сь"], region: rv) {
            letters.removeLast(length)
        }
        if let length = longestSuffix(letters, adjectival, region: rv) {
            letters.removeLast(length)
            if let participleLength = longestSuffix(letters, participle, region: rv)
                ?? longestSuffix(letters, participleAfterAOrYa, region: rv, afterAOrYa: true)
            {
                letters.removeLast(participleLength)
            }
            return
        }
        if let length = longestSuffix(letters, verb, region: rv)
            ?? longestSuffix(letters, verbAfterAOrYa, region: rv, afterAOrYa: true)
            ?? longestSuffix(letters, noun, region: rv)
        {
            letters.removeLast(length)
        }
    }

    private static func step4(_ letters: inout [Character], rv: Int) {
        if endsWithin(letters, "нн", region: rv) {
            letters.removeLast()
        } else if let length = longestSuffix(letters, ["ейше", "ейш"], region: rv) {
            letters.removeLast(length)
            if endsWithin(letters, "нн", region: rv) {
                letters.removeLast()
            }
        } else if endsWithin(letters, "ь", region: rv) {
            letters.removeLast()
        }
    }

    // MARK: - Regions

    /// RV begins right after the first vowel.
    private static func rvStart(_ letters: [Character]) -> Int? {
        guard let index = letters.firstIndex(where: isVowel) else { return nil }
        return index + 1
    }

    /// R1/R2 begin right after the first non-vowel that follows a vowel.
    /// An absent region is treated as the end of the word: no suffix can be
    /// long enough to start inside it.
    private static func nextRegion(_ letters: [Character], from start: Int) -> Int {
        var index = start
        while index < letters.count, !isVowel(letters[index]) { index += 1 }
        guard index < letters.count else { return letters.count }
        while index < letters.count, isVowel(letters[index]) { index += 1 }
        guard index < letters.count else { return letters.count }
        return index + 1
    }

    private static func isVowel(_ character: Character) -> Bool {
        "аеиоуыэюя".contains(character)
    }

    private static func isCyrillic(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            (0x0400...0x04FF).contains(scalar.value)
        }
    }

    private static func endsWithin(
        _ letters: [Character],
        _ suffix: String,
        region: Int
    ) -> Bool {
        let suffixCharacters = Array(suffix)
        guard letters.count >= suffixCharacters.count else { return false }
        let start = letters.count - suffixCharacters.count
        guard start >= region else { return false }
        return letters.suffix(suffixCharacters.count).elementsEqual(suffixCharacters)
    }

    private static func longestSuffix(
        _ letters: [Character],
        _ suffixes: [String],
        region: Int,
        afterAOrYa: Bool = false
    ) -> Int? {
        var best: Int?
        for suffix in suffixes where endsWithin(letters, suffix, region: region) {
            let length = suffix.count
            if afterAOrYa {
                let previous = letters.count - length - 1
                guard previous >= region, "ая".contains(letters[previous]) else { continue }
            }
            if length > (best ?? 0) { best = length }
        }
        return best
    }

    // MARK: - Suffix groups

    private static let perfective = ["ившись", "ывшись", "ивши", "ывши", "ив", "ыв"]
    private static let perfectiveAfterAOrYa = ["вшись", "вши", "в"]

    private static let adjectival = [
        "ими", "ыми", "его", "ого", "ему", "ому", "ее", "ие", "ые", "ое",
        "ей", "ий", "ый", "ой", "ем", "им", "ым", "ом", "их", "ых", "ую",
        "юю", "ая", "яя", "ою", "ею",
    ]

    private static let participle = ["ивш", "ывш", "ующ"]
    private static let participleAfterAOrYa = ["ем", "нн", "вш", "ющ", "щ"]

    private static let verb = [
        "ейте", "уйте", "ила", "ыла", "ена", "ите", "или", "ыли", "ило",
        "ыло", "ено", "ует", "уют", "ены", "ить", "ыть", "ишь",
        "ей", "уй", "ил", "ыл", "им",
        "ым", "ен", "ят", "ит", "ыт", "ую", "ю",
    ]

    private static let verbAfterAOrYa = [
        "ла", "на", "ете", "йте", "ли", "й", "л", "ем", "н", "ло", "но", "ет",
        "ют", "ны", "ть", "ешь", "нно",
    ]

    private static let noun = [
        "иями", "ями", "ами", "ией", "иям", "ием", "иях", "ев", "ов", "ие",
        "ье", "еи", "ии", "ей", "ой", "ий", "ям", "ем", "ам", "ом", "ах",
        "ях", "ию", "ью", "ия", "ья", "а", "е", "и", "й", "о", "у", "ы",
        "ь", "ю", "я",
    ]
}
