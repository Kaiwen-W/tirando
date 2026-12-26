import Foundation
import Testing

@testable import TabKit

/// Places that look like slips, worked out by the app for the assistant (S9.11): asked to look by
/// themselves, Qwen4 found 3 of 10 planted mistakes and Sol 8.
@Suite struct SuspectPlacesTests {
    private struct Mistake: Decodable {
        var bar: Int
        var beat: Double
    }

    private func real(_ name: String) throws -> Song {
        try GP5.read(Array(RepoFiles.data("gp5-examples/\(name).gp5")))
    }

    private func planted(_ name: String) throws -> (song: Song, mistakes: [Mistake]) {
        let data = try RepoFiles.data("Fixtures/assistant/mistakes.json")
        let mistakes = try #require(
            JSONDecoder().decode([String: [Mistake]].self, from: data)[name])
        let all = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try #require(all[name] as? [[String: Any]])
        let commands = list.flatMap { $0["commands"] as? [Any] ?? [] }
        let call = try JSONSerialization.data(withJSONObject: ["commands": commands])
        let song = AssistantTools.run(
            "edit_song", arguments: String(decoding: call, as: UTF8.self), on: try real(name),
            track: 0
        ).song
        return (song, mistakes)
    }

    private func places(_ song: Song) -> [String] {
        SuspectPlaces.find(in: song, track: 0).map(\.place)
    }

    /// The mistakes were planted before this was thought of, but it was tuned with them in view.
    @Test(arguments: ["soft-spot", "no-punctuation"])
    func plantedMistakesAreOnTheList(name: String) throws {
        let (song, mistakes) = try planted(name)
        let found = places(song)
        for mistake in mistakes {
            let beat =
                mistake.beat == mistake.beat.rounded() ? "\(Int(mistake.beat))" : "\(mistake.beat)"
            let place = "Bar \(mistake.bar), beat \(beat)"
            #expect(found.contains(place), "\(place) not in \(found)")
        }
        // What the song itself has that is odd, but meant.
        #expect(
            found.count <= mistakes.count + 3,
            "\(SuspectPlaces.find(in: song, track: 0).map(\.line))")
    }

    private func beat(_ shape: String, chord: String? = nil) -> Beat {
        var notes: [Note] = []
        // "0-3-x-…", from low E to high e.
        for (place, fret) in shape.split(separator: " ").enumerated() {
            guard let fret = Int8(fret) else { continue }
            notes.append(
                Note(string: 6 - place, value: NoteValue(kind: 1, fret: fret), dynamic: 5))
        }
        var beat = Beat(duration: 0, notes: notes.reversed())
        if let chord { beat.text = chord }
        return beat
    }

    /// In G major, four crotchets a bar.
    private func song(_ bars: [[Beat]]) -> Song {
        var song = Song.blank()
        song.header.key = 1
        let header = song.measureHeaders[0]
        song.measureHeaders = bars.indices.map { bar in
            var next = header
            next.keyChange = nil
            if bar > 0 { (next.numerator, next.denominator, next.beams) = (nil, nil, []) }
            return next
        }
        let rests = Voice(beats: [Beat(status: 2, duration: -2, notes: [])])
        song.tracks[0].measures = bars.map {
            Measure(voices: [Voice(beats: $0), rests], lineBreak: 0)
        }
        return song
    }

    private var plain: [Beat] {
        [
            beat("3 x x x x x", chord: "G"), beat("x x 0 x x x"), beat("x x x 0 x x"),
            beat("x x x x 3 x"),
        ]
    }

    @Test func eachSaysWhatIsOdd() {
        var note = plain
        note[1] = beat("x x 1 x x x")
        var far = plain
        far[2] = beat("x x 12 x x x")
        far[1] = beat("x x x 4 x x")
        far[3] = beat("x x x 2 x x")
        var name = plain
        name[0].text = "Fmaj7"
        let found = SuspectPlaces.find(in: song([plain, note, far, name]), track: 0)
        #expect(
            found.map(\.line) == [
                "Bar 2, beat 2: fret 1 on the D string sounds Eb, which is neither in the key nor in the chord G",
                "Bar 3, beat 3: fret 12 on the D string is far from the other frets of the bar (2, 3 and 4)",
                "Bar 4, beat 1: the chord is named Fmaj7, but most notes there aren't in it",
            ])
    }

    /// A borrowed note that comes back is meant, and so is one in its chord.
    @Test func whatComesBackIsMeant() {
        var note = plain
        note[1] = beat("x x 1 x x x")
        #expect(places(song([plain, note, plain, note])).isEmpty)
        var cMinor = plain
        cMinor[0] = beat("x 3 x x x x", chord: "Cm")
        cMinor[1] = beat("x x 1 x x x")
        #expect(places(song([plain, cMinor])).isEmpty)
    }

    /// A bass held over from the bar before is still the root of the chord.
    @Test func heldNotesBelongToTheChord() {
        var held = plain
        held[0] = beat("x x x 0 x x", chord: "G")
        let tied = Note(string: 6, value: NoteValue(kind: 2, fret: 3), dynamic: 5)
        held[0].notes.append(tied)
        held[3] = beat("x x x 0 x x")
        #expect(places(song([Array(repeating: plain[0], count: 4), held])).isEmpty)
    }

    /// Without chord names only the key counts, and an empty song has nothing.
    @Test func songsWithoutChordNames() {
        var (clean, odd) = (plain, plain)
        clean[0].text = nil
        odd[0].text = nil
        odd[1] = beat("x x 1 x x x")
        #expect(places(song([clean, odd])) == ["Bar 2, beat 2"])
        #expect(SuspectPlaces.find(in: .blank(), track: 0).isEmpty)
    }

    /// Music that leaves its key all the time isn't full of mistakes.
    @Test func chromaticMusicIsLeftAlone() {
        let walk = (1...12).map { fret in
            [
                beat("x x x x x \(fret)"), beat("x x x x \(fret) x"), beat("x x x \(fret) x x"),
                beat("x x \(fret) x x x"),
            ]
        }
        #expect(places(song(walk)).isEmpty)
    }

    @Test func onlyTheBarsAskedAbout() {
        var note = plain
        note[1] = beat("x x 1 x x x")
        let song = song([plain, note])
        func text(_ place: AssistantConversation.Place) -> String {
            SuspectPlaces.text(for: place, in: song, track: 0)
        }
        #expect(
            text(.wholeSong).contains("- Bar 2, beat 2: fret 1") && text(.selection(0...0)).isEmpty)
        #expect(text(.selection(1...1)) == text(.wholeSong))
    }
}
