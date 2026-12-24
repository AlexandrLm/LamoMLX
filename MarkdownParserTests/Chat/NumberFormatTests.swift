import Foundation
import Testing

@testable import LamoMLX

struct NumberFormatTests {
    @Test func numbersFollowTheInterfaceLanguage() {
        #expect(Locale.interface.identifier == Bundle.main.preferredLocalizations.first)
        #expect(LAMFormat.decimal(1.5, locale: Locale(identifier: "ru")) == "1,5")
        #expect(LAMFormat.decimal(1.5, locale: Locale(identifier: "en")) == "1.5")
    }

    @Test func diskIsDecimalAndMemoryIsBinary() {
        let english = Locale(identifier: "en")
        #expect(ByteSizeFormatter.file(1_000_000, locale: english) == "1\u{00A0}MB")
        #expect(ByteSizeFormatter.label(1_048_576, locale: english) == "1\u{00A0}MB")
        #expect(ByteSizeFormatter.label(0, unknownWhenEmpty: true) == "—")
    }

    @Test func everyVariantShowsTheSizeOfItsWeights() {
        for variant in ModelCatalog.variants {
            #expect(variant.approximateSize == ByteSizeFormatter.approximate(variant.weightsBytes))
        }
    }
}
