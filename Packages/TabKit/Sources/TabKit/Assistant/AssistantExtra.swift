/// What the assistant can be asked for with one click (S9.10): a request that is written for the
/// player, who can change it before sending it.
public enum AssistantExtra: CaseIterable, Sendable {
    case nameChords, suggestFingering, simplify, writeVariation, practiceAdvice, spotMistakes

    public enum Group: CaseIterable, Sendable {
        case edits, answers

        public var title: String {
            switch self {
            case .edits: "Changes the song"
            case .answers: "Only answers"
            }
        }

        public var extras: [AssistantExtra] { AssistantExtra.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .nameChords, .suggestFingering, .simplify, .writeVariation: .edits
        case .practiceAdvice, .spotMistakes: .answers
        }
    }

    public var title: String {
        switch self {
        case .nameChords: "Name chords"
        case .suggestFingering: "Suggest fingering"
        case .simplify: "Simplify"
        case .writeVariation: "Write a variation"
        case .practiceAdvice: "Practice advice"
        case .spotMistakes: "Spot mistakes"
        }
    }

    public var explanation: String {
        switch self {
        case .nameChords: "Writes the names of chords that have none yet."
        case .suggestFingering: "Says which finger of the fretting hand plays each note."
        case .simplify: "Fewer notes, the same tune and bass."
        case .writeVariation: "The same bars, played another way."
        case .practiceAdvice: "What is hard here, and how to work on it."
        case .spotMistakes: "Notes that look like slips. It only tells you."
        }
    }

    /// What to know first about a model on this Mac: in the experiments they named 14 to 35% of
    /// the chords right.
    public func warning(isLocal: Bool) -> String? {
        switch self {
        case .nameChords where isLocal:
            "Models on this Mac often name chords wrongly. Check each name."
        default: nil
        }
    }

    public func request(for place: AssistantConversation.Place) -> String {
        let bars =
            switch place {
            case .cursor: "this bar"
            case .selection(let bars): bars.count == 1 ? "this bar" : "these bars"
            case .wholeSong: "the whole song"
            }
        return switch self {
        case .nameChords: "Name the chords in \(bars) that have no name yet"
        case .suggestFingering: "Suggest a fingering for \(bars)"
        case .simplify: "Simplify \(bars)"
        case .writeVariation: "Write a variation of \(bars)"
        case .practiceAdvice:
            "What is hard in \(bars), and how should I practise \(bars == "these bars" ? "them" : "it")?"
        case .spotMistakes: "Look for mistakes in \(bars), without changing anything"
        }
    }
}
