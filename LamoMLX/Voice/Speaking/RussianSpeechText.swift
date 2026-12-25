import Foundation

/// Writes numbers, units and shortenings out in Russian words. The
/// synthesizer reads words well, but turns "1961 год" and "90 км/ч" into
/// something nobody understands.
///
/// It is not a grammar: a number stays in the nominative after "до" and
/// "около". Years, dates and "2 минуты" do agree, because a mistake there is
/// heard at once.
nonisolated enum RussianSpeechText {
    static func spoken(_ text: String) -> String {
        var result = text
        for (pattern, replacement) in shortenings {
            result = replace(pattern, in: result) { _ in replacement }
        }
        // The dot of a shortening at the end of a sentence also ends it.
        result = replace(
            #"(?<=\d)(\s?(?:г|тыс|млн|млрд|руб|мин|сек)\.)(?=\s*$|\s+\p{Lu})"#, in: result
        ) { $0[1] + "." }
        // "1 500" is one number, "$20" is said as "20 $".
        result = replace(#"(?<!\d)\d{1,3}(?:[ \x{00A0}\x{202F}]\d{3})+(?!\d)"#, in: result) {
            $0[0].filter { !$0.isWhitespace }
        }
        result = replace(#"([$€₽])\s?(\d+(?:[.,]\d+)?)"#, in: result) { "\($0[2]) \($0[1])" }
        result = replace(#"(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])"#, in: result) {
            time(hours: $0[1], minutes: $0[2])
        }
        result = replace(#"(?<!\d)([12]?\d|3[01])\s+(\#(months))"#, in: result) {
            "\(ordinal(Int($0[1]) ?? 0, .genitive)) \($0[2])"
        }
        result = replace(
            #"([Вв]\s+)?(?<![\d,.])([12]\d{3})\s*(году|года|годом|год|г\.)(?![а-яё])"#, in: result
        ) { year($0[2], word: $0[3], before: $0[1]) }
        result = replace(#"(?<![\d,.])(\d+)-(й|я|е|ю|го|му|м|х)(?![а-яё])"#, in: result) {
            ordinal(Int($0[1]) ?? 0, Ending(suffix: $0[2]))
        }
        // "LFM3", "COVID-19" and "H2O": letters and digits are read apart.
        result = replace(#"(?<=\p{L})-?(?=\d)|(?<=\d)(?=\p{Lu})"#, in: result) { _ in " " }
        // Aloud, "восемь-десять" is the same as "восемьдесят".
        result = replace(#"(?<![\d,.])([5-8])\s*[–—-]\s*10(?![\d,.])"#, in: result) {
            "от \($0[1] == "8" ? "восьми" : cardinal($0[1]).dropLast() + "и") до десяти"
        }
        result = replace(#"(?<=\d)\s*[–—-]\s*(?=\d)"#, in: result) { _ in "-" }
        result = replace(#"(?<![\d\p{L}])[-−–](?=\d)"#, in: result) { _ in "минус " }
        result = replace(#"\+\s*(?=\d)"#, in: result) { _ in " плюс " }
        result = replace(
            #"(\d+(?:[.,]\d+)?)(?:\s*(тыс|млн|млрд|трлн)\.?(?![а-яё]))?(?:\s*(\#(unitPattern)))?(\s+[а-яё]+)?"#,
            in: result
        ) { number($0[1], multiplier: $0[2], unit: $0[3], next: $0[4]) }
        return replace(#" {2,}"#, in: result) { _ in " " }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let shortenings: [(String, String)] = [
        (#"т\.\s?е\."#, "то есть"), (#"и\s+т\.\s?д\."#, "и так далее."),
        (#"и\s+т\.\s?п\."#, "и тому подобное."), (#"и\s+др\."#, "и другие."),
        (#"(?<![а-яё])напр\."#, "например"), (#"№\s?"#, "номер "), (#"\s*=\s*"#, " равно "),
        (#"\s*×\s*"#, " на "), (#"\s*÷\s*"#, " разделить на "), (#"[≈~]\s?(?=\d)"#, "примерно "),
    ]

    private static let months =
        "января|февраля|марта|апреля|мая|июня|июля|августа|сентября|октября|ноября|декабря"

    // MARK: - Numbers

    private enum Gender {
        case masculine, feminine, neuter
        /// "Одну неделю".
        case accusative
    }

    private static func cardinal(_ digits: String, _ gender: Gender = .masculine) -> String {
        let value = digits.replacingOccurrences(of: ",", with: ".")
        guard digits.count <= 15, let number = Double(value) else { return digits }
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "ru")
        guard var words = formatter.string(from: NSNumber(value: number)) else { return digits }
        if words.hasPrefix("одна тысяча") { words.removeFirst("одна ".count) }
        guard number == number.rounded() else { return words }
        switch gender {
        case .masculine: return words
        case .feminine:
            return replaceEnd(of: words, ["один": "одна", "два": "две"])
        case .neuter:
            return replaceEnd(of: words, ["один": "одно"])
        case .accusative:
            return replaceEnd(of: words, ["один": "одну"])
        }
    }

    private static func replaceEnd(of words: String, _ endings: [String: String]) -> String {
        for (old, new) in endings where words == old || words.hasSuffix(" " + old) {
            return words.dropLast(old.count) + new
        }
        return words
    }

    /// "минута", "минуты" or "минут".
    private static func form(_ forms: [String], for digits: String) -> String {
        guard let value = Int(digits) else { return forms[1] }
        let tens = value % 100
        if (11...14).contains(tens) { return forms[2] }
        switch value % 10 {
        case 1: return forms[0]
        case 2...4: return forms[1]
        default: return forms[2]
        }
    }

    private static func number(
        _ digits: String, multiplier: String, unit: String, next: String
    ) -> String {
        if let forms = multipliers[multiplier] {
            let count = cardinal(digits, multiplier == "тыс" ? .feminine : .masculine)
            let name = units.first { $0.pattern.matches(unit) }?.forms[2]
            return [count, form(forms, for: digits), name].compactMap(\.self)
                .joined(separator: " ") + next
        }
        if let unit = units.first(where: { $0.pattern.matches(unit) }) {
            return cardinal(digits, unit.isFeminine ? .feminine : .masculine) + " "
                + form(unit.forms, for: digits) + next
        }
        return cardinal(digits, gender(of: next, after: digits)) + next
    }

    /// The ending of the next noun gives its gender away: "две минуты", but
    /// "два стола"; "одна минута", but "одно окно".
    private static func gender(of next: String, after digits: String) -> Gender {
        guard let last = next.last, next.count > 3 else { return .masculine }
        switch digits.last {
        case "2": return "ыи".contains(last) ? .feminine : .masculine
        case "1":
            if "ую".contains(last) { return .accusative }
            return "ая".contains(last) ? .feminine : "ое".contains(last) ? .neuter : .masculine
        default: return .masculine
        }
    }

    private static func time(hours: String, minutes: String) -> String {
        let hour = cardinal(hours)
        guard let count = Int(minutes), count > 0 else { return hour + " ноль-ноль" }
        return hour + (count < 10 ? " ноль " : " ") + cardinal(String(count))
    }

    // MARK: - Ordinals

    private enum Ending {
        case nominative, feminine, neuter, accusative, genitive, dative, prepositional, plural

        init(suffix: String) {
            switch suffix {
            case "я": self = .feminine
            case "е": self = .neuter
            case "ю": self = .accusative
            case "го": self = .genitive
            case "му": self = .dative
            case "м": self = .prepositional
            case "х": self = .plural
            default: self = .nominative
            }
        }

        var text: String {
            switch self {
            case .nominative: "ый"
            case .feminine: "ая"
            case .neuter: "ое"
            case .accusative: "ую"
            case .genitive: "ого"
            case .dative: "ому"
            case .prepositional: "ом"
            case .plural: "ых"
            }
        }

        /// "Третий" goes its own way.
        var third: String {
            switch self {
            case .nominative: "ий"
            case .feminine: "ья"
            case .neuter: "ье"
            case .accusative: "ью"
            case .genitive: "ьего"
            case .dative: "ьему"
            case .prepositional: "ьем"
            case .plural: "ьих"
            }
        }
    }

    private static func year(_ digits: String, word: String, before: String) -> String {
        let isInside = !before.isEmpty
        let ending: Ending
        let name: String
        switch word {
        case "году": (ending, name) = (.prepositional, word)
        case "года": (ending, name) = (.genitive, word)
        case "г.": (ending, name) = isInside ? (.prepositional, "году") : (.genitive, "года")
        case "год": (ending, name) = (.nominative, word)
        default: return before + cardinal(digits) + " " + word
        }
        return before + ordinal(Int(digits) ?? 0, ending) + " " + name
    }

    /// Only the last word of an ordinal changes: "тысяча девятьсот шестьдесят
    /// первый".
    private static func ordinal(_ value: Int, _ ending: Ending) -> String {
        let last: Int
        if (1...20).contains(value % 100) {
            last = value % 100
        } else if value % 10 > 0 {
            last = value % 10
        } else if value % 100 > 0 {
            last = value % 100
        } else if value % 1_000 > 0 {
            last = value % 1_000
        } else {
            last = value
        }
        guard let stem = stems[last] else { return cardinal(String(value)) }
        let start = value > last ? cardinal(String(value - last)) + " " : ""
        if last == 3 { return start + stem + ending.third }
        let isStressed = [2, 6, 7, 8, 40].contains(last)
        if ending == .nominative, isStressed { return start + stem + "ой" }
        return start + stem + ending.text
    }

    private static let stems: [Int: String] = [
        1: "перв", 2: "втор", 3: "трет", 4: "четвёрт", 5: "пят", 6: "шест", 7: "седьм",
        8: "восьм", 9: "девят", 10: "десят", 11: "одиннадцат", 12: "двенадцат",
        13: "тринадцат", 14: "четырнадцат", 15: "пятнадцат", 16: "шестнадцат",
        17: "семнадцат", 18: "восемнадцат", 19: "девятнадцат", 20: "двадцат", 30: "тридцат",
        40: "сороков", 50: "пятидесят", 60: "шестидесят", 70: "семидесят", 80: "восьмидесят",
        90: "девяност", 100: "сот", 200: "двухсот", 300: "трёхсот", 400: "четырёхсот",
        500: "пятисот", 600: "шестисот", 700: "семисот", 800: "восьмисот", 900: "девятисот",
        1_000: "тысячн", 2_000: "двухтысячн",
    ]

    // MARK: - Units

    private static let multipliers: [String: [String]] = [
        "тыс": ["тысяча", "тысячи", "тысяч"], "млн": ["миллион", "миллиона", "миллионов"],
        "млрд": ["миллиард", "миллиарда", "миллиардов"],
        "трлн": ["триллион", "триллиона", "триллионов"],
    ]

    private struct Unit {
        struct Pattern {
            let variants: [String]
            func matches(_ text: String) -> Bool { variants.contains(text) }
        }

        let pattern: Pattern
        let forms: [String]
        let isFeminine: Bool

        init(_ variants: String..., forms: [String], isFeminine: Bool = false) {
            pattern = Pattern(variants: variants)
            self.forms = forms
            self.isFeminine = isFeminine
        }
    }

    private static let units: [Unit] = [
        Unit("км/ч", forms: ["километр в час", "километра в час", "километров в час"]),
        Unit("м/с", forms: ["метр в секунду", "метра в секунду", "метров в секунду"]),
        Unit(
            "км²", "км2", "кв. км",
            forms: ["квадратный километр", "квадратных километра", "квадратных километров"]),
        Unit(
            "м²", "м2", "кв. м",
            forms: ["квадратный метр", "квадратных метра", "квадратных метров"]),
        Unit("м³", "м3", forms: ["кубический метр", "кубических метра", "кубических метров"]),
        Unit("км", forms: ["километр", "километра", "километров"]),
        Unit("см", forms: ["сантиметр", "сантиметра", "сантиметров"]),
        Unit("мм", forms: ["миллиметр", "миллиметра", "миллиметров"]),
        Unit("мл", forms: ["миллилитр", "миллилитра", "миллилитров"]),
        Unit("мг", forms: ["миллиграмм", "миллиграмма", "миллиграммов"]),
        Unit("кг", forms: ["килограмм", "килограмма", "килограммов"]),
        Unit("ккал", forms: ["килокалория", "килокалории", "килокалорий"], isFeminine: true),
        Unit("мин", "мин.", forms: ["минута", "минуты", "минут"], isFeminine: true),
        Unit("сек", "сек.", forms: ["секунда", "секунды", "секунд"], isFeminine: true),
        Unit("руб", "руб.", "₽", forms: ["рубль", "рубля", "рублей"]),
        Unit("$", forms: ["доллар", "доллара", "долларов"]),
        Unit("€", forms: ["евро", "евро", "евро"]),
        Unit("%", forms: ["процент", "процента", "процентов"]),
        Unit("°C", "° C", "°С", "° С", "℃", "°", forms: ["градус", "градуса", "градусов"]),
        Unit("кВт", forms: ["киловатт", "киловатта", "киловатт"]),
        Unit("ГБ", forms: ["гигабайт", "гигабайта", "гигабайт"]),
        Unit("МБ", forms: ["мегабайт", "мегабайта", "мегабайт"]),
        Unit("м", forms: ["метр", "метра", "метров"]),
        Unit("г", forms: ["грамм", "грамма", "граммов"]),
        Unit("т", forms: ["тонна", "тонны", "тонн"], isFeminine: true),
        Unit("л", forms: ["литр", "литра", "литров"]),
        Unit("ч", forms: ["час", "часа", "часов"]),
    ]

    /// Longer names first; a name made of letters must not go on.
    private static let unitPattern: String = {
        let names = units.flatMap(\.pattern.variants).sorted { $0.count > $1.count }
        return names.map { name in
            NSRegularExpression.escapedPattern(for: name)
                + (name.last?.isLetter == true ? "(?![\\p{L}\\d²³/])" : "")
        }.joined(separator: "|")
    }()

    // MARK: - Replacing

    /// `body` gets the match and its groups; a missing group is empty.
    private static func replace(
        _ pattern: String, in text: String, with body: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        var result = ""
        var end = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let groups = (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += source.substring(with: NSRange(location: end, length: match.range.location - end))
            result += body(groups)
            end = match.range.location + match.range.length
        }
        return result + source.substring(from: end)
    }
}
