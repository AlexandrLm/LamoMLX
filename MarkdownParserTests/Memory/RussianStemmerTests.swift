import Testing

@testable import LamoMLX

struct RussianStemmerTests {
    @Test func verbAndParticipleEndingsFollowSnowballRegions() {
        #expect(RussianStemmer.stem("валялся") == "валя")
        #expect(RussianStemmer.stem("бегавшая") == "бега")
        #expect(RussianStemmer.stem("сделавшись") == "сдела")
        #expect(RussianStemmer.stem("важнейшими") == "важн")
        #expect(RussianStemmer.stem("пакостей") == "пакост")
    }

    @Test func inflectedNounsShareOneStem() {
        #expect(
            Set(["собака", "собаки", "собаку", "собаке"].map(RussianStemmer.stem))
                == ["собак"])
        #expect(
            Set(["читалка", "читалку", "читалки"].map(RussianStemmer.stem))
                == ["читалк"])
        #expect(
            Set(["проект", "проекты", "проекта"].map(RussianStemmer.stem))
                == ["проект"])
    }

    @Test func nonCyrillicAndShortTokensAreUnchanged() {
        #expect(RussianStemmer.stem("swift") == "swift")
        #expect(RussianStemmer.stem("MLX") == "MLX")
        #expect(RussianStemmer.stem("1234") == "1234")
        #expect(RussianStemmer.stem("") == "")
        #expect(RussianStemmer.stem("дом") == "дом")
    }

    @Test func yoAndYeProduceTheSameStem() {
        #expect(RussianStemmer.stem("ёлка") == RussianStemmer.stem("елка"))
    }
}
