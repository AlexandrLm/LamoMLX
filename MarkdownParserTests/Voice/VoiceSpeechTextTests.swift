import Foundation
import Testing

@testable import LamoMLX

struct VoiceSpeechTextTests {
    @Test(arguments: [
        ("Глубина 1,6 км, площадь 600 тыс. км².",
         "Глубина одна целая шесть десятых километра, площадь шестьсот тысяч квадратных километров."),
        ("Сегодня +18 °C, ночью -5, влажность 65%.",
         "Сегодня плюс восемнадцать градусов, ночью минус пять, влажность шестьдесят пять процентов."),
        ("Это было в 1961 году.", "Это было в тысяча девятьсот шестьдесят первом году."),
        ("В 2024 г. и 12 июня 2003 г.",
         "В две тысячи двадцать четвёртом году и двенадцатого июня две тысячи третьего года."),
        ("Встреча в 14:30 или в 9:05.",
         "Встреча в четырнадцать тридцать или в девять ноль пять."),
        ("Цена 1 500 ₽ или $20.", "Цена тысяча пятьсот рублей или двадцать долларов."),
        ("Скорость 90 км/ч.", "Скорость девяносто километров в час."),
        ("Ждите 2 минуты, 1 неделю и 2 дня.", "Ждите две минуты, одну неделю и два дня."),
        ("Варите 8–10 минут, потом 2–3 минуты.",
         "Варите от восьми до десяти минут, потом два-три минуты."),
        ("3-й этаж, 90-х годов", "третий этаж, девяностых годов"),
        ("LFM3 и COVID-19", "LFM три и COVID девятнадцать"),
        ("Без чисел ничего не меняется.", "Без чисел ничего не меняется."),
    ])
    func russianIsWrittenOut(_ text: String, _ expected: String) {
        #expect(VoiceSpeechText.spoken(text, language: "ru-RU") == expected)
    }

    @Test func englishUnitsAreWrittenOut() {
        #expect(
            VoiceSpeechText.spoken("It is 18 °C, 90 km/h, $1,500, 8–10 min.", language: "en-US")
                == "It is 18 degrees Celsius, 90 kilometers per hour, $1500, 8 to 10 min.")
    }

    @Test func longNumbersAreWrittenOutInOtherLanguages() {
        #expect(
            VoiceSpeechText.spoken("Im Jahr 1961 mit 21 Leuten.", language: "de-DE")
                == "Im Jahr eintausendneunhunderteinundsechzig mit 21 Leuten.")
    }

    @Test func theFirstSentenceMayStartAtAComma() {
        var splitter = VoiceSentenceSplitter()
        let first = splitter.add(
            "Байкал — самое глубокое озеро на планете, и вода в нём такая чистая")
        #expect(first == ["Байкал — самое глубокое озеро на планете,"])
        // Later sentences are not cut.
        let second = splitter.add(", что дно видно на глубине сорока метров, если нет ветра")
        #expect(second.isEmpty)
    }

    @Test func aDecimalCommaIsNotAClause() {
        var splitter = VoiceSentenceSplitter()
        #expect(splitter.add("Средняя глубина этого озера около 0,7 километра в").isEmpty)
    }
}
