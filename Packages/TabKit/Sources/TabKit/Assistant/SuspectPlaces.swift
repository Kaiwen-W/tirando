/// Places that look like slips, worked out from the notes and the chord names, for the assistant
/// to start from when it is asked for mistakes (S9.11).
///
/// Three kinds: a note outside both the key and its chord, a fret far from the others in its bar,
/// and a chord name that most of its notes aren't in. What comes back elsewhere is taken as
/// meant. A note on the wrong string that still fits its chord isn't found.
enum SuspectPlaces {
    struct Suspect: Equatable {
        /// 0-based.
        var bar: Int
        /// "Bar 12, beat 2.5".
        var place: String
        var why: String

        var line: String { "\(place): \(why)" }
    }

    private enum Kind { case note, reach, name }

    private struct Found {
        var suspect: Suspect
        var from: Int
        var kind: Kind
        /// The same for what is odd in the same way.
        var key: String
    }

    /// More notes outside the key than this are the music's own way.
    private static let mostNotes = 12

    /// In the order of the song.
    static func find(in song: Song, track: Int) -> [Suspect] {
        guard BarText.isGuitar(track, in: song) else { return [] }
        let notes = FingeredNote.all(in: song, track: track).filter { !$0.isDead }
        var found =
            oddNotes(notes, in: song, track: track) + farFrets(notes)
            + oddNames(notes, in: song, track: track)
        let same = Dictionary(grouping: found, by: \.key)
        found.removeAll { same[$0.key, default: []].count > 1 }
        if found.count(where: { $0.kind == .note }) > mostNotes {
            found.removeAll { $0.kind == .note }
        }
        return found.sorted { $0.from < $1.from }.map(\.suspect)
    }

    // MARK: The three kinds

    private struct Chord {
        var bar: Int
        /// In the units of `FingeredNote`, from the start of the song.
        var from: Int
        /// Where the next name is, or the song ends.
        var to: Int
        var barEnd: Int
        var place: String
        var name: String
        var root: Int
        var tones: Set<Int>
    }

    private static func chords(in song: Song, track: Int) -> [Chord] {
        let reading = SongChanges.Reading(song, track: track)
        var starts = [0]
        for bar in song.measureHeaders.indices {
            starts.append(starts[bar] + PlaybackEvents.barLength(bar, in: song))
        }
        let named = SongFacts.chords(in: song.tracks[track], count: song.measureHeaders.count)
        let places = named.map { starts[$0.bar] + $0.tick * BarCheck.parts }
        return named.indices.compactMap { index in
            let (bar, name) = (named[index].bar, named[index].name)
            guard let (root, tones) = SongFacts.pitches(of: name) else { return nil }
            return Chord(
                bar: bar, from: places[index],
                to: places.indices.contains(index + 1) ? places[index + 1] : starts.last ?? 0,
                barEnd: starts[bar + 1],
                place: reading.place(named[index].tick * BarCheck.parts, inBar: bar), name: name,
                root: root, tones: tones)
        }
    }

    private static func pitch(_ note: FingeredNote, in track: Track) -> Int {
        (Int(track.tuning[note.string - 1]) + note.fret) % 12
    }

    private static func oddNotes(
        _ notes: [FingeredNote], in song: Song, track: Int
    ) -> [Found] {
        let keys = StaffNotes(song: song, track: track).keys
        let chords = chords(in: song, track: track)
        // A harmonic doesn't sound the note of its fret.
        return notes.filter { !$0.isHarmonic && keys.indices.contains($0.bar) }.compactMap {
            note in
            let (key, pitch) = (keys[note.bar], pitch(note, in: song.tracks[track]))
            let chord = chords.last { $0.from <= note.from && note.from < $0.to }
            guard !key.hasNote(pitch), chord?.tones.contains(pitch) != true else { return nil }
            let sound = "\(fret(note)) sounds \(key.name(of: pitch)), which is "
            return Found(
                suspect: Suspect(
                    bar: note.bar, place: words(note.bar, note.place),
                    why: sound
                        + (chord.map { "neither in the key nor in the chord \($0.name)" }
                            ?? "not in the key")),
                from: note.from, kind: .note, key: "note \(pitch) \(note.place)")
        }
    }

    /// Six frets from every other one in its bar: a digit too many, most often.
    private static func farFrets(_ notes: [FingeredNote]) -> [Found] {
        Dictionary(grouping: notes.filter { $0.fret > 0 && !$0.isHarmonic }, by: \.bar).values
            .flatMap { bar -> [Found] in
                guard bar.count > 2 else { return [] }
                return bar.indices.compactMap { index in
                    let note = bar[index]
                    let others = Set(bar.indices.filter { $0 != index }.map { bar[$0].fret })
                    guard others.allSatisfy({ abs($0 - note.fret) >= 6 }) else { return nil }
                    let frets = others.sorted().map(String.init)
                    let list =
                        (frets.count > 1 ? frets.dropLast().joined(separator: ", ") + " and " : "")
                        + (frets.last ?? "")
                    return Found(
                        suspect: Suspect(
                            bar: note.bar, place: words(note.bar, note.place),
                            why: "\(fret(note)) is far from the other frets of the bar (\(list))"),
                        from: note.from, kind: .reach, key: "fret \(note.name)")
                }
            }
    }

    private static func oddNames(
        _ notes: [FingeredNote], in song: Song, track: Int
    ) -> [Found] {
        chords(in: song, track: track).compactMap { chord in
            let end = min(chord.to, chord.barEnd)
            // Notes held from before sound in it too.
            let heard = notes.filter {
                $0.from < end && $0.end > chord.from && !$0.isHarmonic
            }
            guard !heard.isEmpty else { return nil }
            var (all, fitting, hasRoot) = (0, 0, false)
            for note in heard {
                let pitch = pitch(note, in: song.tracks[track])
                // By how long it sounds here.
                let weight = min(note.end, end) - max(note.from, chord.from)
                all += weight
                if chord.tones.contains(pitch) { fitting += weight }
                if pitch == chord.root { hasRoot = true }
            }
            let fits = fitting * 2 >= all
            guard !fits || !hasRoot else { return nil }
            return Found(
                suspect: Suspect(
                    bar: chord.bar, place: words(chord.bar, chord.place),
                    why: "the chord is named \(chord.name), but "
                        + (fits ? "its root isn't played" : "most notes there aren't in it")),
                from: chord.from, kind: .name, key: "name \(chord.name)")
        }
    }

    /// Not "G3", which reads like a pitch.
    private static func fret(_ note: FingeredNote) -> String {
        "fret \(note.fret) on the \(WrittenBeat.name(note.string)) string"
    }

    private static func words(_ bar: Int, _ beat: String) -> String {
        "Bar \(bar + 1), beat \(beat)"
    }

    // MARK: For the model

    /// Empty when there are none in the bars asked about.
    static func text(
        for place: AssistantConversation.Place, in song: Song, track: Int
    ) -> String {
        var suspects = find(in: song, track: track)
        // With only a cursor the question may be about the whole song.
        if case .selection(let bars) = place { suspects.removeAll { !bars.contains($0.bar) } }
        guard !suspects.isEmpty else { return "" }
        return
            "Places the app finds odd, worked out from the notes; what it says of them is right. "
            + "Most of the mistakes are among them, so go through these first. Your answer lists "
            + "only what seems to be a mistake, with what was probably meant: a place that is fine "
            + "gets no list item.\n"
            + suspects.map { "- " + $0.line }.joined(separator: "\n")
    }
}
