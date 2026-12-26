/// Chord names worked out from the notes, by the shapes, for bars that have none (S9.10). Models
/// on this Mac get them to start from, as they name every chord after its bass note alone.
///
/// The weights were chosen on Soft Spot by comparing with the names it has, then tried once on No
/// Punctuation: 142 of 157 right there, counting root, kind and bass.
struct ChordGuess {
    enum Kind: CaseIterable {
        case major, minor, sus4, sus2, diminished

        var tones: [Int] {
            switch self {
            case .major: [0, 4, 7]
            case .minor: [0, 3, 7]
            case .sus4: [0, 5, 7]
            case .sus2: [0, 2, 7]
            case .diminished: [0, 3, 6]
            }
        }

        /// How much less likely it is than a major or minor chord.
        var rarity: Double {
            switch self {
            case .major, .minor: 0
            case .sus4, .sus2: 0.35
            case .diminished: 0.2
            }
        }
    }

    struct Chord: Equatable {
        /// 0 = C … 11 = B.
        var root: Int
        var kind: Kind
        var bass: Int
        /// "Em7", "Bm/F#".
        var name: String
        /// How well it fits, to compare one chord with two.
        var score: Double

        fileprivate func has(_ note: Int) -> Bool {
            note == bass || kind.tones.contains((note - root + 12) % 12)
        }

        fileprivate func isLike(_ other: Chord) -> Bool {
            (root, bass) == (other.root, other.bass) && kind == other.kind
        }
    }

    /// A note, or the held part of one, in ticks from the start of the song.
    private struct Heard {
        var from: Int
        var to: Int
        var midi: Int
    }

    let keys: [StaffKey]
    /// Where each bar starts, in ticks from the start of the song.
    private let starts: [Int]
    let end: Int
    private let notes: [Heard]

    init(_ song: Song, track: Int) {
        let staff = StaffNotes(song: song, track: track)
        var notes: [Heard] = []
        var starts: [Int] = []
        var start = 0
        for (bar, beats) in staff.bars.enumerated() {
            starts.append(start)
            let length = PlaybackEvents.barLength(bar, in: song) / BarCheck.parts
            for (index, beat) in beats.enumerated() where beat.tick < length {
                let next = beats[(index + 1)...].first.flatMap {
                    $0.voice == beat.voice ? $0.tick : nil
                }
                let to = min(next ?? length, length)
                guard to > beat.tick else { continue }
                notes += beat.notes.filter { !$0.isDead }.map {
                    Heard(from: start + beat.tick, to: start + to, midi: $0.pitch.midi)
                }
            }
            start += length
        }
        keys = staff.keys
        self.starts = starts
        self.notes = notes
        end = start
    }

    func moment(bar: Int, tick: Int) -> Int { starts[bar] + tick }

    // MARK: One chord

    /// The chord that fits best what is struck between two moments; nil when nothing is.
    func chord(from: Int, to: Int, key: StaffKey) -> Chord? {
        let struck = notes.filter { (from..<to).contains($0.from) }
        guard let first = struck.map(\.from).min(),
            let bass = struck.filter({ $0.from == first }).map(\.midi).min().map({ $0 % 12 })
        else { return nil }
        // Longer notes count for more, but not in proportion.
        var weights = Array(repeating: 0.0, count: 12)
        for note in struck {
            weights[note.midi % 12] += Double(min(note.to, to) - note.from).squareRoot()
        }
        let total = weights.reduce(0, +)
        weights = weights.map { $0 / total }

        var best: (score: Double, root: Int, kind: Kind)?
        for root in 0..<12 {
            for kind in Kind.allCases {
                let score = Self.score(root, kind, bass: bass, weights: weights, key: key)
                if score > best?.score ?? -.infinity { best = (score, root, kind) }
            }
        }
        guard let best else { return nil }
        let ending = Self.ending(best.kind, root: best.root, bass: bass, weights: weights)
        let name =
            key.name(of: best.root) + ending + (bass == best.root ? "" : "/" + key.name(of: bass))
        return Chord(root: best.root, kind: best.kind, bass: bass, name: name, score: best.score)
    }

    private static func score(
        _ root: Int, _ kind: Kind, bass: Int, weights: [Double], key: StaffKey
    ) -> Double {
        let tones = kind.tones
        var score = -kind.rarity
        for interval in 0..<12 {
            let weight = weights[(root + interval) % 12]
            if tones.contains(interval) {
                score += weight
            } else if [2, 9, 10, 11].contains(interval) {
                // 9ths, 6ths and 7ths are common.
                score += weight * 0.4
            } else {
                score -= weight * 0.3
            }
        }
        // A missing root is odder than a missing third, and that than a missing fifth.
        for (tone, missing) in zip(tones, [0.3, 0.15, 0.05]) {
            let note = (root + tone) % 12
            let isHeard = weights[note] > 0
            if !isHeard { score -= missing }
            if !key.hasNote(note) { score -= isHeard ? 0.05 : 0.2 }
        }
        switch (bass - root + 12) % 12 {
        case 0: score += 0.3
        case tones[1]: score += 0.05
        case tones[2]: break
        default: score -= 0.2
        }
        return score
    }

    /// What follows the root: "m7", "add9". With another note in the bass only the plain chord.
    private static func ending(
        _ kind: Kind, root: Int, bass: Int, weights: [Double]
    ) -> String {
        func has(_ interval: Int) -> Bool { weights[(root + interval) % 12] >= 0.08 }
        let isPlain = bass != root
        switch kind {
        case .diminished: return "dim"
        case .sus4, .sus2:
            let seventh = !isPlain && has(10) ? "7" : ""
            return seventh + (kind == .sus4 ? "sus4" : "sus2")
        case .major, .minor:
            let start = kind == .minor ? "m" : ""
            if isPlain { return start }
            if kind == .major, has(11) { return has(2) ? "maj9" : "maj7" }
            if has(10) { return start + (has(2) ? "9" : "7") }
            if has(9) { return start + "6" }
            return start + (has(2) ? "add9" : "")
        }
    }

    // MARK: Bars

    /// The chords of a bar, each with the beat it starts on. In 4/4 the second half may have its
    /// own: when its bass isn't in the first chord, or when two chords fit better than one, as
    /// one that is spread out has different notes in each half.
    private func chords(inBar bar: Int) -> [(beat: Int, chord: Chord)] {
        let (from, key) = (starts[bar], keys[bar])
        let to = starts.indices.contains(bar + 1) ? starts[bar + 1] : end
        let whole = chord(from: from, to: to, key: key)
        let middle = from + 1920
        if to - from == 3840, let whole,
            let first = chord(from: from, to: middle, key: key),
            let second = chord(from: middle, to: to, key: key), !first.isLike(second),
            !first.has(second.bass) || first.score + second.score > whole.score * 2
        {
            return [(1, first), (3, second)]
        }
        return whole.map { [(1, $0)] } ?? []
    }

    /// For the bars a question is about that start without a name; empty when all have one.
    static func text(
        for place: AssistantConversation.Place, in song: Song, track: Int
    ) -> String {
        guard BarText.isGuitar(track, in: song) else { return "" }
        let guess = ChordGuess(song, track: track)
        guard let bars = SongFacts.bars(of: place, in: song, count: guess.keys.count) else {
            return ""
        }
        let named = SongFacts.chords(in: song.tracks[track], count: guess.keys.count)
        let ticks = bars.map { bar in Set(named.filter { $0.bar == bar }.map(\.tick)) }
        // A second chord in a bar with a name is only a guess, so not where all have one.
        guard ticks.contains(where: { !$0.contains(0) }) else { return "" }
        let chords = zip(bars, ticks).flatMap { bar, ticks in
            guess.chords(inBar: bar).filter { beat, _ in
                beat == 1 ? !ticks.contains(0) : !ticks.contains { $0 > 0 }
            }.map { WrittenChords.Item(bar: bar, place: Double($0.beat), name: $0.chord.name) }
        }
        guard !chords.isEmpty else { return "" }
        // The whole call, as Qwen4 copies what it is shown and loses its way in a hundred calls.
        let command =
            "{\"op\": \"set_chord\", \"from_bar\": \(bars.lowerBound + 1), "
            + "\"to_bar\": \(bars.upperBound + 1), \"value\": \"\(WrittenChords(chords).text)\"}"
        return "Chord names worked out from the notes, for places that have none written. Most are "
            + "right. For any question or change that isn't about naming chords, leave them out of "
            + "the song. When the player asks you to name chords, that means writing the names into "
            + "the song, not into your answer: call edit_song with this one command: \(command)"
    }
}

/// Chord names for many bars at once: "bar 1 G; bar 2 Gadd9, Bm/F# from beat 3".
struct WrittenChords {
    struct Item {
        /// 0-based.
        var bar: Int
        /// In beats of the time signature, from 1.
        var place: Double
        var name: String
    }

    var items: [Item]

    init(_ items: [Item]) { self.items = items }

    var text: String {
        var parts: [String] = []
        for (index, item) in items.enumerated() {
            let words =
                item.name
                + (item.place == 1
                    ? "" : " from beat \(AssistantCommandRunner.number(item.place))")
            if index > 0, items[index - 1].bar == item.bar {
                parts[parts.count - 1] += ", " + words
            } else {
                parts.append("bar \(item.bar + 1) " + words)
            }
        }
        return parts.joined(separator: "; ")
    }

    /// nil for a name by itself, which is no list.
    init?(reading text: String) throws(AssistantRefusal) {
        guard text.lowercased().hasPrefix("bar ") else { return nil }
        items = []
        for part in text.split(separator: ";") where !String(part).trimmed.isEmpty {
            guard let bar = part.wholeMatch(of: /\s*[Bb]ar (\d+)[:,]?\s+(.+)/),
                let number = Int(bar.1), number > 0
            else { throw Self.unreadable(String(part)) }
            for chord in bar.2.split(separator: ",") {
                guard
                    let match = chord.wholeMatch(
                        of: /\s*(\S+)(?:\s+\(?(?:from|at|on) beat (\d+(?:\.\d+)?)\)?)?[\s.]*/),
                    let place = Double(match.2 ?? "1")
                else { throw Self.unreadable(String(chord)) }
                var name = String(match.1)
                if name.hasSuffix(".") { name.removeLast() }
                items.append(Item(bar: number - 1, place: place, name: name))
            }
        }
    }

    private static func unreadable(_ text: String) -> AssistantRefusal {
        AssistantRefusal(
            "“\(text.trimmed)” isn't a list of chord names: write them like \"bar 1 G; bar 2 "
                + "Gadd9, Bm/F# from beat 3\"")
    }
}

extension StaffKey {
    fileprivate func hasNote(_ note: Int) -> Bool {
        (0..<7).contains {
            (WrittenPitch.semitones[$0] + alteration(ofLetter: $0) + 12) % 12 == note
        }
    }

    /// "F#", "Bb".
    fileprivate func name(of note: Int) -> String {
        usualPitch(note + 60).bassName
    }
}
