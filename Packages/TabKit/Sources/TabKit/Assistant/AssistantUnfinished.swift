/// What a request for music has left out (S9.12): bars of a variation that are as they were, and
/// new bars with nothing in a voice. Models on this Mac tend to stop halfway.
enum AssistantUnfinished {
    /// "bars 10 and 12 are as they were", "bar 2 has no melody". Empty when nothing is missing, or
    /// when the question didn't ask for music.
    static func list(
        for question: String, about bars: Range<Int>, from before: Song, to after: Song, track: Int
    ) -> [String] {
        switch AssistantHints.kind(of: question) {
        case .variation: unvaried(bars, from: before, to: after, track: track)
        case .newBars: unwritten(from: before, to: after, track: track)
        case .mistakes, .simpler, nil: []
        }
    }

    private static func unvaried(
        _ bars: Range<Int>, from before: Song, to after: Song, track: Int
    ) -> [String] {
        let (old, new) = (before.tracks[track].measures, after.tracks[track].measures)
        guard old.count == new.count else { return [] }
        let same = bars.filter { old.indices.contains($0) && old[$0] == new[$0] }
        // None at all is no variation that was left half done.
        guard !same.isEmpty, same.count < bars.count else { return [] }
        let isOne = same.count == 1
        return ["\(AssistantTools.barList(same)) \(isOne ? "is as it was" : "are as they were")"]
    }

    private static func unwritten(from before: Song, to after: Song, track: Int) -> [String] {
        let added = SongChanges(before: before, after: after, track: track).bars
            .filter { $0.before == nil }.compactMap(\.after)
        let missing = added.map { bar in
            let voices = after.tracks[track].measures[bar].voices
            return zip(["melody", "thumb"], voices).filter { _, voice in
                voice.beats.allSatisfy(\.notes.isEmpty)
            }.map { "no " + $0.0 }.joined(separator: " and ")
        }
        return Set(missing).subtracting([""]).sorted().map { words in
            let bars = zip(added, missing).filter { $0.1 == words }.map(\.0)
            return "\(AssistantTools.barList(bars)) \(bars.count == 1 ? "has" : "have") \(words)"
        }
    }
}
