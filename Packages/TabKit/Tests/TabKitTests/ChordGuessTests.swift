import Foundation
import Testing

@testable import TabKit

/// Chord names the app works out from the notes, for models on this Mac (S9.10): by themselves
/// they name every chord after its bass note.
@Suite struct ChordGuessTests {
    private func real(_ name: String) throws -> Song {
        try GP5.read(Array(RepoFiles.data("gp5-examples/\(name).gp5")))
    }

    private func note(_ string: Int, _ fret: Int) -> Note {
        Note(string: string, value: NoteValue(kind: 1, fret: Int8(fret)), dynamic: 5)
    }

    /// One beat: "320003", from low E to high e. Duration 0 is a crotchet, -1 a minim.
    private func strum(_ shape: String, _ duration: Int8 = -2) -> Beat {
        let notes = shape.enumerated().compactMap { place, fret in
            fret.wholeNumberValue.map { note(6 - place, $0) }
        }
        return Beat(
            status: notes.isEmpty ? 2 : nil, duration: duration, notes: notes.reversed())
    }

    private func song(_ bars: [[Beat]], sharps: Int8 = 1) -> Song {
        var song = Song.blank()
        song.header.key = sharps
        let header = song.measureHeaders[0]
        song.measureHeaders = bars.indices.map { bar in
            var next = header
            next.keyChange = nil
            if bar > 0 { (next.numerator, next.denominator, next.beams) = (nil, nil, []) }
            return next
        }
        song.tracks[0].measures = bars.map {
            Measure(
                voices: [Voice(beats: $0), Voice(beats: [strum("xxxxxx")])], lineBreak: 0)
        }
        return song
    }

    private func guess(_ song: Song, _ place: AssistantConversation.Place = .wholeSong) -> String {
        ChordGuess.text(for: place, in: song, track: 0)
    }

    @Test(arguments: [
        ("320003", "G"), ("x02210", "Am"), ("200232", "D/F#"), ("022030", "Em7"),
        ("xx0233", "Dsus4"), ("x32030", "Cadd9"), ("320001", "G7"), ("x32000", "Cmaj7"),
        ("x2343x", "Bdim"), ("xx0202", "D6"),
        // No third: the key decides.
        ("022xxx", "Em"), ("x022xx", "Am"),
    ])
    func shapes(shape: String, name: String) {
        let text = guess(song([[strum(shape)]]))
        #expect(text.contains(#""value": "bar 1 \#(name)"}"#), "\(text)")
    }

    @Test func namesAreSpeltAsInTheKey() {
        #expect(guess(song([[strum("x13331")]], sharps: -1)).contains(#""value": "bar 1 Bb"}"#))
        #expect(guess(song([[strum("x022xx")]], sharps: 3)).contains(#""value": "bar 1 A"}"#))
    }

    @Test func aBarMayHoldTwoChords() {
        let two = song([[strum("x32010", -1), strum("320003", -1)], [strum("x02210")]])
        #expect(
            guess(two).contains(#""value": "bar 1 C, G from beat 3; bar 2 Am"}"#), "\(guess(two))")
        // An arpeggio of one chord is one chord.
        let one = song([
            [
                strum("x3xxxx", 0), strum("xx2xxx", 0), strum("xxx0xx", 0), strum("xxxx1x", 0),
            ]
        ])
        #expect(guess(one).contains(#""value": "bar 1 C"}"#), "\(guess(one))")
    }

    @Test func onlyBarsThatStartWithoutAName() throws {
        var some = song([[strum("320003")], [strum("x02210")], [strum("xxxxxx")]])
        some.tracks[0].measures[0].voices[0].beats[0].text = "Gmaj7"
        #expect(guess(some).contains(#""value": "bar 2 Am"}"#), "\(guess(some))")
        #expect(guess(some).contains(#"{"op": "set_chord", "from_bar": 1, "to_bar": 3, "#))
        #expect(guess(some, .selection(0...0)) == "")
        #expect(guess(some, .selection(1...1)).contains(#""value": "bar 2 Am"}"#))
        for name in ["soft-spot", "no-punctuation"] {
            #expect(guess(try real(name)) == "", "\(name) has its names")
        }
    }

    /// A second chord in a bar that has a name is offered only where names are missing anyway.
    @Test func theSecondHalfOfANamedBar() {
        var song = song([[strum("x32010", -1), strum("320003", -1)], [strum("x02210")]])
        song.tracks[0].measures[0].voices[0].beats[0].text = "Cadd9"
        #expect(
            guess(song).contains(#""value": "bar 1 G from beat 3; bar 2 Am"}"#), "\(guess(song))")
        #expect(guess(song, .selection(0...0)) == "")
        song.tracks[0].measures[1].voices[0].beats[0].text = "Am"
        #expect(guess(song) == "")
    }

    @Test func nothingToName() {
        #expect(guess(song([[strum("xxxxxx")]])) == "")
        var dead = song([[strum("320003")]])
        for index in dead.tracks[0].measures[0].voices[0].beats[0].notes.indices {
            dead.tracks[0].measures[0].voices[0].beats[0].notes[index].value?.kind = 3
        }
        #expect(guess(dead) == "")
        #expect(guess(song([[strum("320003")]]), .selection(4...6)) == "")
    }

    /// "Em9" and "Em7" are both ["E", "m", "E"]: what scripts/ai-check.py judges.
    private func parts(_ name: String) -> [String] {
        guard let match = name.firstMatch(of: /^([A-G][#b]?)([^\/]*)(?:\/([A-G][#b]?))?/) else {
            return []
        }
        let rest = String(match.2)
        let kind =
            rest.contains("dim")
            ? "dim" : rest.contains("sus") ? "sus" : rest.contains(/^m(?!aj)/) ? "m" : ""
        return [String(match.1), kind, String(match.3 ?? match.1)]
    }

    /// Root, kind and bass against the names the user's songs have. The weights were chosen on
    /// Soft Spot; ten of its names are Cm or Cm6 without an E flat in the tab.
    @Test(arguments: [("soft-spot", 110, 90), ("no-punctuation", 157, 140)])
    func howOftenItIsRight(name: String, places: Int, atLeast: Int) throws {
        let song = try real(name)
        let guess = ChordGuess(song, track: 0)
        let named = SongFacts.chords(in: song.tracks[0], count: song.measureHeaders.count)
        #expect(named.count == places)
        var right = 0
        for (index, chord) in named.enumerated() {
            let next = named.indices.contains(index + 1) ? named[index + 1] : nil
            let from = guess.moment(bar: chord.bar, tick: chord.tick)
            let to = next.map { guess.moment(bar: $0.bar, tick: $0.tick) } ?? guess.end
            let found = guess.chord(from: from, to: to, key: guess.keys[chord.bar])
            if let found, parts(found.name) == parts(chord.name) { right += 1 }
        }
        #expect(right >= atLeast, "\(right) of \(places)")
    }
}
