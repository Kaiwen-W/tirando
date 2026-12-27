import Foundation

/// Bars with fewer notes, worked out by the app for models on this Mac (S9.13). Told to keep what
/// starts on each count, Qwen4 held the first note of a slide or a pull-off and left out the note
/// it leads to, which sounded wrong.
///
/// On each count one beat of a voice stays: the one that sounds there, or else the next one before
/// the following count. If it leads into another note, that one stays too. So do the lowest note of
/// each half bar, and whatever carries a chord name, a text or a hit.
enum SimplerBars {
    /// More bars than this are too much to copy.
    static let most = 16

    /// What a model is told when it should simplify these bars.
    static func text(for bars: Range<Int>, in song: Song, track: Int) -> String {
        guard BarText.isGuitar(track, in: song), bars.count <= most else { return recipe }
        let simpler = bars.compactMap { bar($0, of: song, track: track) }
        guard !simpler.isEmpty else { return recipe }
        let left = Set(bars.map { $0 + 1 }).subtracting(simpler.map(\.bar)).sorted()
        let others =
            left.isEmpty
            ? ""
            : " It found nothing to leave out in \(AssistantTools.barList(left.map { $0 - 1 }))."
        return "How to simplify: The app has worked out simpler bars, with the main notes of the "
            + "tune, its slides and pull-offs whole, and the bass. Unless the player asks for "
            + "something more particular, call rewrite_bars once with exactly this: "
            + "{\"bars\": [\(simpler.map(written).joined(separator: ", "))]}" + others
            + " Then tell the player in a sentence or two what was left out and what stayed."
    }

    /// For many bars, or where the app finds nothing to leave out.
    private static let recipe = """
        How to simplify: Use rewrite_bars, with the thumb null. \
        In 4/4 the new melody has at most four notes. Find in the melody above what starts at @1, \
        @2, @3 and @4. Copy those notes, same string and fret, each at its own place and 1/4 long, \
        and leave out everything that starts between them. But a note marked hammer or legatoSlide \
        stays together with the note it leads to, both as long as they were. If a rest starts \
        there, put the next note before the following count there instead. If nothing starts \
        there, a longer note is still sounding: leave it its length. A [tie] at @1 stays, as that \
        note is held from the bar before. Keep chord names and text. If the tool says both voices \
        play a string, leave that note out of the melody and make the one before it longer. Only \
        if the melody has nothing between the counts, leave notes out of the thumb instead, but \
        never its lowest ones.
        """

    private static func written(_ bar: BarRewrite) -> String {
        let voices = [("melody", bar.melody), ("thumb", bar.thumb)].map { name, text in
            "\"\(name)\": " + (text.map { "\"\(escaped($0))\"" } ?? "null")
        }
        return "{\"bar\": \(bar.bar), \(voices.joined(separator: ", "))}"
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
    }

    /// nil when there is nothing to leave out, or no way to write what is left.
    static func bar(_ bar: Int, of song: Song, track: Int) -> BarRewrite? {
        let voices = [0, 1].map { voice(bar, $0, of: song, track: track) }
        // A longer note can be in the way of the other voice: then only one of them changes.
        for (melody, thumb) in [(voices[0], voices[1]), (voices[0], nil), (nil, voices[1])]
        where melody != nil || thumb != nil {
            let simpler = BarRewrite(bar: bar + 1, melody: melody, thumb: thumb)
            if let done = try? BarText.rewrite([simpler], in: song, track: track), done.lost.isEmpty
            {
                return simpler
            }
        }
        return nil
    }

    // MARK: One voice

    private struct Placed {
        var beat: WrittenBeat
        var from: Int
        var to: Int
        /// The lowest note it strikes; nil when it strikes none.
        var lowest: Int?

        var isStruck: Bool { lowest != nil }
        var isRest: Bool { beat.notes.isEmpty }
        var hasWords: Bool { beat.chord != nil || beat.text != nil || !beat.hits.isEmpty }
    }

    private static let leading: Set<Technique> = [.hammer, .legatoSlide, .shiftSlide]

    private static func voice(_ bar: Int, _ voice: Int, of song: Song, track: Int) -> String? {
        let beats = placed(bar, voice, of: song, track: track)
        let signature = song.timeSignature(ofBar: bar)
        let isCompound = signature.denominator == 8 && signature.numerator % 3 == 0
        let count = signature.beatTicks * BarCheck.parts * (isCompound ? 3 : 1)
        let end = signature.beatTicks * BarCheck.parts * Int(signature.numerator)
        // Only bars that add up.
        guard let last = beats.last, last.to == end else { return nil }

        var kept = Set(beats.indices.filter { beats[$0].hasWords })
        var silent: [Int] = []
        for start in stride(from: 0, to: end, by: count) {
            guard let at = beats.indices.last(where: { beats[$0].from <= start }) else { continue }
            var main = at
            if beats[at].isRest {
                silent.append(start)
                let next = beats.indices.first {
                    beats[$0].from > start && beats[$0].from < start + count && beats[$0].isStruck
                }
                guard let next else { continue }
                main = next
            } else {
                while main > 0, !beats[main].isStruck, !beats[main - 1].isRest { main -= 1 }
            }
            kept.insert(main)
            if leads(main, in: beats) { kept.insert(main + 1) }
        }
        if voice == 1 {
            for start in stride(from: 0, to: end, by: 2 * count) {
                let half = beats.indices.filter {
                    beats[$0].isStruck && (start..<start + 2 * count).contains(beats[$0].from)
                }
                if let bass = half.min(by: { beats[$0].lowest! < beats[$1].lowest! }) {
                    kept.insert(bass)
                }
            }
        }
        guard beats.indices.contains(where: { beats[$0].isStruck && !kept.contains($0) })
        else { return nil }
        return write(kept.sorted(), of: beats, silent: silent, count: count, end: end)
    }

    private static func placed(
        _ bar: Int, _ voice: Int, of song: Song, track index: Int
    ) -> [Placed] {
        let track = song.tracks[index]
        guard track.measures[bar].voices.indices.contains(voice) else { return [] }
        let frets = track.resolvedFrets()[bar][voice]
        var result: [Placed] = []
        var place = 0
        for (stored, frets) in zip(track.measures[bar].voices[voice].beats, frets)
        where stored.status != 0 {
            let beat = WrittenBeat(stored, frets: frets, in: track)
            let struck = beat.notes.filter { !$0.isHeld }.map {
                NoteEditor.openPitch(of: $0.string, in: track) + ($0.fret ?? 0)
            }
            let next = place + BarCheck.units(stored)
            result.append(Placed(beat: beat, from: place, to: next, lowest: struck.min()))
            place = next
        }
        return result
    }

    /// Whether a note of this beat slides, is hammered or pulled off to one in the next.
    private static func leads(_ index: Int, in beats: [Placed]) -> Bool {
        guard beats.indices.contains(index + 1) else { return false }
        return beats[index].beat.notes.contains { note in
            !note.marks.isDisjoint(with: leading)
                && beats[index + 1].beat.notes.contains { $0.string == note.string && !$0.isHeld }
        }
    }

    // MARK: Writing what is left

    /// Each beat lasts until the next one that stayed, or until a count that was silent.
    private static func write(
        _ kept: [Int], of beats: [Placed], silent: [Int], count: Int, end: Int
    ) -> String? {
        var parts: [String] = []
        var written = 0
        var before: [WrittenBeat.Note] = []
        /// In as few lengths as possible: one that has no sign of its own is cut at the counts.
        func add(_ beat: WrittenBeat, until to: Int) -> Bool {
            var beat = beat
            while written < to {
                var stop = to
                if length(from: written, to: to) == nil {
                    stop = min(to, (written / count + 1) * count)
                }
                guard let length = length(from: written, to: stop) else { return false }
                beat.length = length
                parts.append(beat.written())
                let held = beat.notes.map {
                    WrittenBeat.Note(string: $0.string, fret: $0.fret, marks: [.tie])
                }
                beat = WrittenBeat(length: length, notes: held)
                written = stop
            }
            before = beat.notes
            return true
        }
        for (number, index) in kept.enumerated() {
            let old = beats[index]
            if old.from > written, !add(WrittenBeat(), until: old.from) { return nil }
            let next = number + 1 < kept.count ? beats[kept[number + 1]].from : end
            var to = min(next, silent.first { $0 > old.from } ?? end)
            var beat = old.beat
            if old.isRest {
                to = min(old.to, next)
            } else {
                // What is held has to go on from the beat that is now before it.
                beat.notes.removeAll { note in
                    note.isHeld && written > 0
                        && !before.contains { $0.string == note.string && $0.fret == note.fret }
                }
                if beat.notes.isEmpty { return nil }
                if number + 1 == kept.count || kept[number + 1] != index + 1 {
                    for note in beat.notes.indices { beat.notes[note].marks.subtract(leading) }
                }
            }
            if !add(beat, until: to) { return nil }
        }
        if written < end, !add(WrittenBeat(), until: end) { return nil }
        return parts.joined(separator: "; ")
    }

    private static func length(from: Int, to: Int) -> WrittenBeat.Length? {
        guard (to - from) % BarCheck.parts == 0 else { return nil }
        return WrittenBeat.Length(ticks: (to - from) / BarCheck.parts)
    }
}

extension WrittenBeat {
    /// With no notes, a rest.
    fileprivate init(length: Length = Length(), notes: [Note] = []) {
        (self.length, self.notes) = (length, notes)
    }
}
