import Foundation

/// Shared stop-word list for the memory tool and the FTS query builder. Keeping
/// one list means the "no topic" guard and the MATCH expression agree on which
/// words carry no retrieval signal.
nonisolated enum MemoryStopwords {
    static func isStopword(_ token: String) -> Bool {
        words.contains(token.folding(options: [.caseInsensitive], locale: nil))
    }

    static let words: Set<String> = Set(
        """
        а без более бы был была были было быть в вам вас ведь весь во вот все
        всего всех вы где да даже для до его ее ей ему если есть еще ещё же за
        здесь и из или им их к как какая какие какой когда кто ли либо мне может
        можно мы на над нам нас наш не него нее ней нет ни них но ну о об однако
        он она они оно от очень по под при про с со так также такой там те тебе
        тебя тем то того тоже той только том тот ту ты у уже хотя чего чей чем что
        чтобы чья эта эти это этого этой этом этот я
        привет здравствуй здравствуйте спасибо пожалуйста
        дела делам делах дело делаешь делаю делал делала делали делать делай
        можешь знаешь скажи
        расскажи покажи давай ладно
        a about after all also am an and any are as at be because been before
        being but by can could did do does doing for from had has have he her here
        him his how i if in into is it its just me more my no not of on once only
        or other our out over she should so some such than that the their them then
        there these they this those through to too under until up very was we were
        what when where which while who why will with would you your
        hello hi hey thanks thank please tell show know want anything something
        """
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init))
}
