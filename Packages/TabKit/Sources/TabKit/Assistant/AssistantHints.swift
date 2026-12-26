/// What only some questions need to know, sent with them and not in the prompt that every request
/// carries (S9.11). Found by the player's words, as they may have changed a ready-made request;
/// without it a question is still answered, only less well.
enum AssistantHints {
    static func text(for question: String) -> String? {
        let words = Set(
            question.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init))
        let isAboutMistakes = !words.isDisjoint(with: [
            "mistake", "mistakes", "wrong", "slip", "slips", "error", "errors", "typo", "typos",
        ])
        let wantsAChange = !words.isDisjoint(with: ["fix", "correct", "repair", "change", "undo"])
        return isAboutMistakes && !wantsAChange ? mistakes : nil
    }

    /// "Look for mistakes in this bar, without changing anything": then the app sees to it, as a
    /// model can forget.
    static func forbidsChanges(_ question: String) -> Bool {
        question.lowercased().contains("without changing anything")
    }

    private static let mistakes = """
        How to look for mistakes: Don't call a tool, only report. A mistake is what the writer \
        can't have meant: a note that clashes with its chord, unlike in the bars that are \
        otherwise the same; a fret with a digit too many, or one no hand can reach; a note on the \
        wrong string; a chord name that its notes and bass contradict. Go through every bar, and \
        compare it with the bars like it. Passing notes, borrowed chords, muted notes ("Ex"), rests \
        and variations are no mistakes. Give each its own list item, surest first, at most eight, starting with its \
        place: "- Bar 12, beat 3: ", then what is there and what was probably meant. If there are \
        none, say so.
        """
}
