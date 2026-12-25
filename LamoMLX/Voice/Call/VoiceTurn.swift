import Foundation

/// One question and its answer in a call.
struct VoiceTurn: Identifiable, Equatable {
    let id: UUID
    let answerID = UUID()
    var user: String
    /// Sentences already given to the voice.
    var lines: [String]
    /// The sentence the model is writing.
    var tail = ""
    /// How many sentences the caller has heard, the current one included.
    var heardCount = 0
    /// The caller spoke over the answer: the rest was never heard.
    var isInterrupted = false
    var activities: [ToolActivity] = []

    init(id: UUID = UUID(), user: String, lines: [String] = []) {
        self.id = id
        self.user = user
        self.lines = lines
        heardCount = lines.count
    }

    var heard: String { lines.prefix(heardCount).joined(separator: " ") }

    var unheard: String { rest.joined(separator: " ") }

    /// The sentence that comes after the one being heard.
    var upcoming: String { rest.first ?? "" }

    private var rest: [String] { (lines.dropFirst(heardCount) + [tail]).filter { !$0.isEmpty } }

    /// What the call remembers: after an interruption only what was heard, or
    /// the model would refer to things it never said.
    var answer: String {
        isInterrupted ? heard : (lines + [tail]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var runningActivity: ToolActivity? { activities.last { $0.state == .running } }
}
