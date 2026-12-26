import Foundation
import Testing

@testable import LamoMLX

struct MetricsFormatterTests {
    private let locale = Locale(identifier: "ru_RU")

    @Test func secondsKeepTenthsOnlyWhileTheyMatter() {
        #expect(MetricsFormatter.seconds(nil, locale: locale) == "—")
        #expect(MetricsFormatter.seconds(.nan, locale: locale) == "—")
        #expect(MetricsFormatter.seconds(-1, locale: locale) == "—")
        #expect(MetricsFormatter.seconds(0, locale: locale) == "0,0 с")
        #expect(MetricsFormatter.seconds(0.64, locale: locale) == "0,6 с")
        #expect(MetricsFormatter.seconds(9.97, locale: locale) == "10 с")
        #expect(MetricsFormatter.seconds(59.4, locale: locale) == "59 с")
        #expect(MetricsFormatter.seconds(59.6, locale: locale) == "1 мин")
        #expect(MetricsFormatter.seconds(192, locale: locale) == "3 мин 12 с")
        #expect(MetricsFormatter.seconds(3_720, locale: locale) == "1 ч 2 мин")
        #expect(MetricsFormatter.seconds(7_200, locale: locale) == "2 ч")
    }

    @Test func sizeDistinguishesUnknownFromZero() {
        #expect(MetricsFormatter.bytes(nil, locale: locale) == "—")
        #expect(MetricsFormatter.bytes(0, locale: locale) != "—")
        #expect(
            MetricsFormatter.bytes(-1024, locale: locale)
                == MetricsFormatter.bytes(0, locale: locale)
        )
        #expect(MetricsFormatter.bytes(1024, locale: locale) != "—")
    }

    @Test func aLittleOfALargeWindowIsNotZero() {
        #expect(MetricsFormatter.contextShare(0, locale: locale) == "0\u{00A0}%")
        #expect(MetricsFormatter.contextShare(0.0032, locale: locale) == "0,3\u{00A0}%")
        #expect(MetricsFormatter.contextShare(0.086, locale: locale) == "9\u{00A0}%")
    }

    @Test func shareIsClamped() {
        #expect(MetricsFormatter.share(4096, of: 8192) == 0.5)
        #expect(MetricsFormatter.share(9000, of: 8192) == 1)
        #expect(MetricsFormatter.share(-10, of: 8192) == 0)
        #expect(MetricsFormatter.share(10, of: 0) == 1)
    }

    @Test func shareIsClampedForMemoryAndCacheBars() {
        #expect(MetricsFormatter.share(50, of: 100) == 0.5)
        #expect(MetricsFormatter.share(150, of: 100) == 1)
        #expect(MetricsFormatter.share(-10, of: 100) == 0)
        #expect(MetricsFormatter.share(10, of: 0) == 1)
    }

    @Test func layersUseRussianPluralForms() {
        #expect(MetricsFormatter.layers(1) == "1 слой")
        #expect(MetricsFormatter.layers(2) == "2 слоя")
        #expect(MetricsFormatter.layers(5) == "5 слоёв")
        #expect(MetricsFormatter.layers(11) == "11 слоёв")
        #expect(MetricsFormatter.layers(21) == "21 слой")
        #expect(MetricsFormatter.layers(22) == "22 слоя")
        #expect(MetricsFormatter.layers(25) == "25 слоёв")
    }

    @Test func speedIsDashWithoutData() {
        #expect(MetricsFormatter.speed(nil, locale: locale) == "—")
        #expect(MetricsFormatter.speed(.nan, locale: locale) == "—")
        #expect(MetricsFormatter.speed(42.04, locale: locale) == "42,0")
    }

    @Test func streamingAppendKeepsCachedLengths() {
        var message = ChatMessage(role: .assistant, text: "a")
        message.appendText("бв")

        #expect(message.text == "aбв")
        #expect(message.textCharacterCount == 3)
        #expect(message.textUTF8Count == 5)
    }
}
