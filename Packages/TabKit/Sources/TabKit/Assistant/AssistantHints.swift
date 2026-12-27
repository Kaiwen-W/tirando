/// What only some questions need to know, sent with them and not in the prompt that every request
/// carries (S9.11). Found by the player's words, as they may have changed a ready-made request;
/// without it a question is still answered, only less well.
enum AssistantHints {
    enum Kind { case mistakes, newBars, variation, simpler }

    static func text(for question: String) -> String? {
        switch kind(of: question) {
        case .mistakes: mistakes
        case .newBars: newBars
        case .variation: variation
        // Only for models on this Mac, with the bars: `SimplerBars`.
        case .simpler, nil: nil
        }
    }

    static func kind(of question: String) -> Kind? {
        let words = Set(
            question.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init))
        if !words.isDisjoint(with: ["variation", "variations", "vary"]) { return .variation }
        if asksForNewBars(question) { return .newBars }
        if words.contains(where: { $0.hasPrefix("simplif") })
            || !words.isDisjoint(with: ["simpler", "easier"])
                && words.isDisjoint(with: ["fingering", "fingerings", "finger", "fingers"])
        {
            return .simpler
        }
        let isAboutMistakes = !words.isDisjoint(with: [
            "mistake", "mistakes", "wrong", "slip", "slips", "error", "errors", "typo", "typos",
        ])
        let wantsAChange = !words.isDisjoint(with: ["fix", "correct", "repair", "change", "undo"])
        return isAboutMistakes && !wantsAChange ? .mistakes : nil
    }

    /// "Write a 4-bar intro", "add 2 bars", but not "add a thump to the intro" or "make the intro
    /// easier".
    private static func asksForNewBars(_ question: String) -> Bool {
        let request =
            /\b(?:write|compose|add|create|insert|need|want|give me|make me)(?: me)? (?:a|an|another|some|one|two|three|four|six|eight|\d+)(?: (?!in\b|to\b|on\b|of\b|for\b|into\b|at\b|with\b|before\b|after\b)[\w-]+){0,4}? (?:bars?|intro|introduction|outro|ending|interlude|bridge|verse|chorus|solo|turnaround|fill)\b/
        return question.lowercased().contains(request)
    }

    /// "Look for mistakes in this bar, without changing anything": then the app sees to it, as a
    /// model can forget.
    static func forbidsChanges(_ question: String) -> Bool {
        question.lowercased().contains("without changing anything")
    }

    private static let newBars = """
        How to write new bars: First make room for all of them with one command of edit_song, \
        such as {"op": "insert_bars", "from_bar": 1, "value": 4} for four bars before bar 1 (an \
        ending goes after the last bar), and set_section to name them if the song has sections. \
        Then write them all with one call of rewrite_bars, melody and thumb, by their new \
        numbers. The bars that were there have only moved: leave them as they are.
        They should sound like this song: its key, its time signature, the picking pattern of its \
        thumb, chords it uses. Give the melody one short idea and bring it back changed, rather \
        than a new one in each bar. An intro ends on a chord that leads into the first chord of \
        the song; an ending comes to rest on the home chord. Write chord names if the song has \
        them. The two voices never play the same string at once: the melody is easiest on the e \
        and B strings, the thumb on the others. Keep the hand in one place for as long as a chord \
        lasts, and use open strings, so that it is easy to play.
        """

    private static let variation = """
        How to write a variation: Rewrite exactly the bars it is about with rewrite_bars, melody \
        and thumb, and no others; add no bars. Someone who knows the song must still recognise \
        them: keep the chords and their names, the bass note under each chord, and the melody's \
        main notes, those on the beats. Change how they are played, in every one of the bars: \
        another rhythm, another order of picking, passing notes between the main ones, or the \
        melody in another octave. A [tie] at the start of a bar stays, as that note is held from \
        the bar before. It must be no harder to finger than what was there.
        """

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
