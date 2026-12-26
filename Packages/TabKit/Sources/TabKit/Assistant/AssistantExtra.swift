/// What the assistant can be asked for with one click (S9.10): a request that is written for the
/// player, who can change it before sending it.
public enum AssistantExtra: CaseIterable, Sendable {
    case nameChords, suggestFingering

    public enum Group: CaseIterable, Sendable {
        case edits

        public var title: String {
            switch self {
            case .edits: "Changes the song"
            }
        }

        public var extras: [AssistantExtra] { AssistantExtra.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .nameChords, .suggestFingering: .edits
        }
    }

    public var title: String {
        switch self {
        case .nameChords: "Name chords"
        case .suggestFingering: "Suggest fingering"
        }
    }

    public var explanation: String {
        switch self {
        case .nameChords: "Writes the names of chords that have none yet."
        case .suggestFingering: "Says which finger of the fretting hand plays each note."
        }
    }

    /// What to know first about a model on this Mac: in the experiments they named 14 to 35% of
    /// the chords right.
    public func warning(isLocal: Bool) -> String? {
        switch self {
        case .nameChords where isLocal:
            "Models on this Mac often name chords wrongly. Check each name."
        case .nameChords, .suggestFingering: nil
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
        }
    }
}
