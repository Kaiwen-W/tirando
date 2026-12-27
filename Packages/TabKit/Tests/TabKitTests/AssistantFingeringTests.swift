import Foundation
import Testing

@testable import TabKit

/// A fingering for whole bars (S9.10): every fretted note gets a finger, open strings get none,
/// and no finger is on two frets at once.
extension AssistantCommandTests {
    /// Bar 1: G shape under a walking tune. Bar 2: an open bass, and a note held over from bar 1.
    private var walk: Song {
        song([
            (
                [
                    beat(0, note(1, 3)), beat(0, note(1, 5)), beat(0, note(1, 7)),
                    beat(0, note(2, 8)),
                ],
                [beat(-1, note(5, 2), note(6, 3)), beat(-1, note(6, 0))]
            ),
            (
                [beat(0, note(2, 0, kind: 2)), beat(0, note(2, 0)), beat(-1, note(3, 5))],
                [beat(-1, note(4, 7)), beat(-1, note(6, 0))]
            ),
        ])
    }

    private static let good = "@1 e3=4 A2=2 E3=3; @2 e5=4; @3 e7=1; @4 B8=2"

    private func finger(_ song: Song, _ bar: Int, _ value: String?) -> AssistantTools.Answer {
        edit(song, command("set_fingering", bar, value: value))
    }

    /// "B8=2 p": every note of a bar that has a finger.
    private func fingers(_ song: Song, bar: Int = 1) -> [String] {
        SongChanges.Reading(song, track: 0).notes[bar - 1].compactMap { note in
            let labels = [Technique.Hand.left, .right].compactMap { note.fingers[$0]?.label }
            guard !labels.isEmpty else { return nil }
            return "\(WrittenBeat.name(note.string))\(note.fret)="
                + labels.joined(separator: " ")
        }
    }

    @Test func aBarGetsAllItsFingersAtOnce() throws {
        let answer = finger(walk, 1, Self.good)
        #expect(fingers(answer.song).sorted() == ["A2=2", "B8=2", "E3=3", "e3=4", "e5=4", "e7=1"])
        #expect(answer.text.contains("1. set_fingering: 1 done"), "\(answer.text)")
        #expect(answer.fingered == [0])
        #expect(isGood(answer.song, from: walk))
        #expect(try GP5.read(GP5.write(answer.song)) == answer.song)
        // The same again changes nothing, and the frets may be left out.
        let again = finger(answer.song, 1, "@1 e=4 A=2 E=3; @2 e=4; @3 e=1; @4 B=2")
        #expect(again.song == answer.song && again.text.contains("already so"), "\(again.text)")
        #expect(again.fingered == [0])
        // Others in their place, though each would be in the way of an old one.
        let other = finger(answer.song, 1, "@1 e3=3 A2=1 E3=2; @2 e5=4; @3 e7=3; @4 B8=4")
        #expect(
            fingers(other.song).sorted() == ["A2=1", "B8=4", "E3=2", "e3=3", "e5=4", "e7=3"],
            "\(other.text)")
    }

    @Test(arguments: [
        ("@1 e3=4 A2=2; @2 e5=4; @3 e7=1; @4 B8=2", "beat 1: E3 has no finger"),
        ("@1 e3=4 A2=2 E3=3; @3 e7=1", "beat 2: e5 has no finger"),
        // The bass is held for two crotchets.
        ("@1 e3=4 A2=2 E3=3; @2 e5=3; @3 e7=1; @4 B8=2", "finger 3 is on E3 and e5"),
        ("@1 e3=2 A2=2 E3=3; @2 e5=4; @3 e7=1; @4 B8=2", "finger 2 is on"),
        ("@1 e4=4 A2=2 E3=3; @2 e5=4; @3 e7=1; @4 B8=2", "there is no e4"),
        ("@1 e3=4 A2=2 E3=3; @1.5 e5=4; @3 e7=1; @4 B8=2", "there is no e5"),
        ("@1 e3=4 A2=2 E3=3; @2 e5=i; @3 e7=1; @4 B8=2", "fretting hand"),
        ("@1 e3=4 A2=2 E3=3; @2 e5=5; @3 e7=1; @4 B8=2", "5"),
        ("all of them with finger 1", "write it like"),
        ("all of them with finger 1", "fill in every ?: bar 1: @1 e3=? A2=? E3=?; @2"),
    ])
    func aBarThatBreaksTheRulesIsRefused(value: String, reason: String) {
        let answer = finger(walk, 1, value)
        #expect(answer.song == walk && answer.text.contains(nothing))
        #expect(answer.text.contains("refused: ") && answer.text.contains(reason), "\(answer.text)")
        #expect(answer.fingered.isEmpty)
    }

    /// Models lose count of a bar's notes, so they get them back to fill in, one part a bar.
    @Test func aRefusalGivesTheNotesToFillIn() {
        let form = "@1 e3=? A2=? E3=?; @2 e5=?; @3 e7=?; @4 B8=?"
        let missing = finger(walk, 1, "@1 e3=4 A2=2; @2 e5=4").text
        #expect(missing.contains("fill in every ?: \(form)"), "\(missing)")
        // Fingers that clash are named, with those that are free there.
        let clash = finger(walk, 1, "@1 e3=4 A2=2 E3=3; @2 e5=3; @3 e7=1; @4 B8=2").text
        #expect(clash.contains("fits there: 4"), "\(clash)")
        #expect(!clash.contains("=?"))
        let both = edit(walk, command("set_fingering", 1, 2, value: "@1 e4=1")).text
        #expect(both.contains(form) && both.contains("@1 D7=?; @3 G5=?"), "\(both)")
        #expect(both.contains(" | bar 2 "), "\(both)")
    }

    /// A bar of open strings has nothing to give a finger.
    @Test func aFingerForAnOpenStringIsLeftOut() {
        let answer = finger(walk, 1, "@1 e3=4 A2=2 E3=3; @2 e5=4; @3 e7=1 E0=2; @4 B8=2")
        #expect(answer.song == finger(walk, 1, Self.good).song, "\(answer.text)")
        // Qwen4 lists open strings with nothing or 0 after the "=", and rests.
        for none in ["", "0"] {
            let listed = finger(
                walk, 1,
                "@1 e3=4 A2=2 E3=3; @1.5 D0=\(none); @2 e5=4; @2.5 rest; @3 e7=1 E0=\(none); @4 B8=2"
            )
            #expect(listed.song == answer.song, "\(listed.text)")
            // But a fretted note without its finger is still missing one.
            let missing = finger(walk, 1, "@1 e3=4 A2=2 E3=3; @2 e5=\(none); @3 e7=1; @4 B8=2")
            #expect(missing.song == walk)
            #expect(missing.text.contains("beat 2: e5 has no finger"), "\(missing.text)")
        }
    }

    /// Melody and thumb may come in two commands; both have to be there in the end.
    @Test func oneVoiceMayComeByItself() {
        let melody = command(
            "set_fingering", 1, voice: "melody", value: "@1 e3=4; @2 e5=4; @3 e7=1; @4 B8=2")
        let thumb = command("set_fingering", 1, voice: "thumb", value: "@1 A2=2 E3=3")
        let half = edit(walk, melody)
        #expect(fingers(half.song).count == 4, "\(half.text)")
        #expect(AssistantTools.unfingeredBars(in: half.song, track: 0, of: 0..<1) == [0])
        #expect(edit(walk, melody, thumb).song == finger(walk, 1, Self.good).song)
        // The other voice's fingers stay, and still can't be in two places.
        let clash = command(
            "set_fingering", 1, voice: "melody", value: "@1 e3=4; @2 e5=3; @3 e7=1; @4 B8=2")
        #expect(edit(edit(walk, thumb).song, clash).text.contains("finger 3 is on E3 and e5"))
        #expect(
            edit(walk, command("set_fingering", 1, voice: "thumb", value: "@1 A2=2")).text
                .contains("fill in every ?: @1 A2=? E3=?"))
    }

    @Test func aBarWithoutFrettedNotesSaysSo() {
        let open = song([(melody(0, 0, 0, 0), [])])
        let answer = finger(open, 1, "@1 e3=1")
        #expect(answer.text.contains("has no fretted notes"), "\(answer.text)")
        #expect(!answer.text.contains("fill in"))
    }

    /// The first step: the notes, to be sent back with a finger for each.
    @Test(arguments: [nil, "", " "])
    func withoutAValueItGivesTheNotesToFillIn(value: String?) {
        let answer = edit(walk, command("set_fingering", 1, 2, value: value))
        #expect(answer.song == walk && answer.fingered.isEmpty)
        #expect(
            answer.text.contains(
                "bar 1: @1 e3=? A2=? E3=?; @2 e5=?; @3 e7=?; @4 B8=? | bar 2: @1 D7=?; @3 G5=?"),
            "\(answer.text)")
        #expect(answer.text.contains("fill in") && !answer.text.contains("refused"))
        // The next call written out: Qwen4 copies what it is shown.
        #expect(
            answer.text.contains(
                #"{"op": "set_fingering", "from_bar": 1, "to_bar": 1, "voice": null, "value": "@1 e3=? A2=? E3=?;"#
            ), "\(answer.text)")
        #expect(answer.text.contains("1 and 2, 2 and 3 or 3 and 4 reach 2 frets apart"))
        let melody = edit(walk, command("set_fingering", 1, voice: "melody", value: value))
        #expect(melody.text.contains(#""voice": "melody", "value": "@1 e3=?; @2"#))
        #expect(melody.text.contains("bar 1: @1 e3=?; @2 e5=?"), "\(melody.text)")
    }

    /// Strings other than e and E can only mean one thing in either case.
    @Test func smallLettersCount() {
        let answer = finger(walk, 1, "@1 e3=4 a2=2 E3=3; @2 e5=4; @3 e7=1; @4 b8=2")
        #expect(answer.song == finger(walk, 1, Self.good).song, "\(answer.text)")
    }

    /// One finger may lie across several strings at one fret.
    @Test func aBarreIsOneFinger() {
        let song = song([
            (
                [beat(-1, note(1, 3)), beat(-1, note(1, 7))],
                [beat(-2, note(5, 3), note(6, 3))]
            )
        ])
        let answer = finger(song, 1, "@1 e3=1 A3=1 E3=1; @3 e7=4")
        #expect(fingers(answer.song).count == 4, "\(answer.text)")
        // It still lies there when the tune goes up.
        #expect(finger(song, 1, "@1 e3=1 A3=1 E3=1; @3 e7=1").text.contains("finger 1 is on"))
    }

    /// The end of a note held over the bar line keeps the finger it started with.
    @Test func heldNotesKeepTheirFinger() throws {
        let song = song([
            (melody(0, 0, 0, 5), []),
            (
                [beat(0, note(1, 5, kind: 2)), beat(0, note(1, 0)), beat(-1, note(2, 5))],
                [beat(-2, note(4, 7))]
            ),
        ])
        let first = finger(song, 1, "@4 e5=3")
        #expect(fingers(first.song) == ["e5=3"], "\(first.text)")
        // It isn't played again, so it needs no finger of its own; saying the same does no harm.
        let second = finger(first.song, 2, "@1 D7=4; @3 B5=1")
        #expect(fingers(second.song, bar: 2).sorted() == ["B5=1", "D7=4"], "\(second.text)")
        #expect(finger(first.song, 2, "@1 e5=3 D7=4; @3 B5=1").song == second.song)
        #expect(finger(first.song, 2, "@1 e5=2 D7=4; @3 B5=1").text.contains("held on"))
        #expect(finger(first.song, 2, "@1 D7=3; @3 B5=1").text.contains("finger 3 is on e5 and D7"))
        // The other way round, the bar before may still get another one: it is told, and what
        // the player would see isn't right yet.
        let after = finger(song, 2, "@1 D7=3; @3 B5=1")
        let clash = finger(after.song, 1, "@4 e5=3")
        #expect(clash.text.contains("NOT RIGHT YET: bar 2 beat 1: finger 3 is on e5 and D7"))
        #expect(AssistantTools.fingerProblems(in: clash.song, track: 0, bars: [0]).count == 1)
        #expect(AssistantTools.fingerProblems(in: second.song, track: 0, bars: [0, 1]).isEmpty)
        // Both in one call are judged together.
        let both = edit(
            after.song, command("set_fingering", 1, value: "@4 e5=3"),
            command("set_fingering", 2, value: "@1 D7=4; @3 B5=1"))
        #expect(!both.text.contains("NOT RIGHT YET"), "\(both.text)")
        #expect(both.fingered == [0, 1])
    }

    /// A string has one note at a time, whichever voice plays it.
    @Test func aNoteEndsWhereItsStringIsPlayedAgain() {
        let song = song([
            (
                [beat(0), beat(0, note(4, 5)), beat(-1)], [beat(-2, note(4, 2))]
            )
        ])
        let answer = finger(song, 1, "@1 D2=1; @2 D5=1")
        #expect(fingers(answer.song).count == 2, "\(answer.text)")
    }

    @Test func whatIsNotAskedForStays() {
        var song = walk
        song.tracks[0].measures[0].voices[0].beats[0].notes[0].fingering = Fingering(
            left: 1, right: 2)
        song.tracks[0].measures[0].voices[1].beats[1].notes[0].fingering = Fingering(
            left: 1, right: 0)
        song.tracks[0].measures[0].voices[0].beats[2].notes[0].value?.kind = 3
        let answer = finger(song, 1, "@1 e3=4 A2=2 E3=3; @2 e5=4; @4 B8=2")
        // The picking hand keeps its fingers, an open string loses the fretting hand's, and a
        // dead note needs none.
        #expect(
            fingers(answer.song).sorted() == ["A2=2", "B8=2", "E0=p", "E3=3", "e3=4 m", "e5=4"],
            "\(answer.text)")
    }

    @Test func severalBarsThatAreTheSameTakeOneCommand() {
        let song = song([
            (melody(3, 5, 7, 8), []), (melody(3, 5, 7, 8), []), ([beat(-2, note(2, 1))], []),
        ])
        let answer = edit(
            song, command("set_fingering", 1, 3, value: "@1 e=1; @2 e=3; @3 e=1; @4 e=2"))
        #expect(fingers(answer.song, bar: 1) == fingers(answer.song, bar: 2))
        #expect(fingers(answer.song, bar: 2).count == 4)
        #expect(fingers(answer.song, bar: 3).isEmpty && answer.fingered == [0, 1])
        #expect(answer.text.contains("2 done; refused: bar 3"), "\(answer.text)")
    }

    /// One finger at a time keeps the same rules.
    @Test func oneFingerCanNotBreakThemEither() {
        let done = finger(walk, 1, Self.good).song
        let clash = edit(done, command("set_finger", beats: [2], voice: "melody", value: "3"))
        #expect(clash.song == done && clash.text.contains("finger 3 is on E3 and e5"))
        #expect(clash.text.contains("set_fingering"))
        let open = edit(done, command("set_finger", beats: [3], voice: "thumb", value: "1"))
        #expect(open.song == done && open.text.contains("open string"))
        // The picking hand may pluck an open string, with the same finger as another.
        #expect(
            edit(done, command("set_finger", beats: [3], voice: "thumb", value: "p")).song != done)
    }

    // MARK: Reach

    /// Two notes held together, as (string, fret), with capo 0 unless given.
    private func pair(_ a: (Int, Int8), _ b: (Int, Int8), capo: Int32 = 0) -> Song {
        var song = song([([beat(-2, note(a.0, a.1))], [beat(-2, note(b.0, b.1))])])
        song.tracks[0].capo = capo
        return song
    }

    /// Fingers reach only so far apart, and don't cross.
    @Test(arguments: [
        // Neighbours: two frets. One finger between them: three. First and little finger: four.
        (4, 2, 1, 4, true), (4, 1, 1, 4, false), (4, 2, 3, 4, true), (4, 2, 3, 5, false),
        (4, 2, 2, 5, false), (4, 3, 3, 5, true),
    ])
    func neighbours(string: Int, fret: Int, finger: Int, other: Int, isFine: Bool) {
        // The other note, on the B string, gets the next finger.
        let song = pair((2, Int8(other)), (string, Int8(fret)))
        let answer = self.finger(song, 1, "@1 D\(fret)=\(finger) B\(other)=\(finger + 1)")
        #expect((answer.fingered == [0]) == isFine, "\(answer.text)")
        #expect(isFine || answer.text.contains("too far apart"), "\(answer.text)")
    }

    @Test(arguments: [
        ("@1 D2=1 B5=3", true), ("@1 D2=2 B5=4", true), ("@1 D2=1 B5=4", true),
        ("@1 D2=1 B5=2", false), ("@1 D2=3 B5=4", false),
        // A higher finger behind a lower one.
        ("@1 D2=4 B5=1", false), ("@1 D2=T B5=4", true),
    ])
    func threeFretsApart(value: String, isFine: Bool) {
        let answer = finger(pair((2, 5), (4, 2)), 1, value)
        #expect((answer.fingered == [0]) == isFine, "\(answer.text)")
        #expect(answer.song == pair((2, 5), (4, 2)) || isFine)
    }

    @Test func fingersThatCrossAreNamed() {
        let answer = finger(pair((2, 3), (3, 4)), 1, "@1 B3=4 G4=2")
        #expect(answer.fingered.isEmpty)
        #expect(
            answer.text.contains("finger 4 on B3 and finger 2 on G4 cross"), "\(answer.text)")
        // At one fret any order goes.
        #expect(finger(pair((2, 4), (3, 4)), 1, "@1 B4=1 G4=3").fingered == [0])
        #expect(finger(pair((2, 4), (3, 4)), 1, "@1 B4=3 G4=1").fingered == [0])
    }

    /// Frets lie closer together up the neck, and with a capo the first ones are there too.
    @Test func upTheNeckFingersReachFurther() {
        #expect(finger(pair((2, 5), (4, 2)), 1, "@1 D2=1 B5=2").fingered.isEmpty)
        #expect(finger(pair((2, 17), (4, 14)), 1, "@1 D14=1 B17=2").fingered == [0])
        #expect(finger(pair((2, 5), (4, 2), capo: 9), 1, "@1 D2=1 B5=2").fingered == [0])
    }

    /// The touch of a natural harmonic can't be far from what the hand holds: the picking hand
    /// does it then, so it gets no finger.
    @Test func aHarmonicOutOfReachNeedsNoFinger() throws {
        var far = pair((2, 12), (4, 2))
        far.tracks[0].measures[0].voices[0].beats[0].notes[0].effects = {
            var effects = NoteEffects()
            effects.harmonic = .natural
            return effects
        }()
        #expect(fingers(finger(far, 1, "@1 D2=2").song) == ["D2=2"])
        // One that is given is left out.
        let both = finger(far, 1, "@1 D2=2 B12=4")
        #expect(fingers(both.song) == ["D2=2"], "\(both.text)")
        #expect(!finger(far, 1, nil).text.contains("B12"))
        #expect(AssistantTools.unfingeredBars(in: both.song, track: 0, of: 0..<1).isEmpty)
        #expect(
            edit(both.song, command("set_finger", beats: [1], voice: "melody", value: "4")).text
                .contains("harmonic"))
        // By itself it gets one.
        var alone = far
        alone.tracks[0].measures[0].voices[1].beats[0].notes[0].value?.fret = 0
        #expect(finger(alone, 1, nil).text.contains("B12=?"))
        // It is only a touch: afterwards the finger is free.
        var touch = far
        touch.tracks[0].measures[0].voices[1].beats = [beat(-1), beat(-1, note(4, 2))]
        #expect(fingers(finger(touch, 1, "@1 B12=4; @3 D2=4").song).count == 2)
    }

    /// What no hand can hold, as written, may still get its fingers: refusing it for ever would
    /// send the AI in circles.
    @Test func whatNoHandCanHoldIsNotRefused() {
        let answer = finger(pair((1, 9), (6, 1)), 1, "@1 e9=4 E1=1")
        #expect(answer.fingered == [0], "\(answer.text)")
        #expect(finger(pair((1, 9), (6, 1)), 1, "@1 e9=1 E1=1").fingered.isEmpty)
    }

    /// The rules can be kept in every bar of the real songs, so the AI is never sent in circles.
    @Test(arguments: [softSpot, noPunctuation])
    func everyRealBarCanBeFingered(path: String) throws {
        let song = try load(path)
        let notes = FingeredNote.all(in: song, track: 0).filter(\.needsFinger)
        #expect(notes.count > 600)
        let fingers = try #require(FingeredNote.solution(for: notes))
        var done = song
        for bar in song.tracks[0].measures.indices {
            let value = zip(notes, fingers).filter { $0.0.bar == bar }
                .map { "@\($0.place) \($0.name)=\($1)" }.joined(separator: "; ")
            guard !value.isEmpty else { continue }
            let answer = finger(done, bar + 1, value)
            #expect(answer.fingered == [bar], "bar \(bar + 1): \(value)\n\(answer.text)")
            done = answer.song
        }
        #expect(AssistantTools.unfingeredBars(in: done, track: 0, of: 0..<89).isEmpty)
        #expect(AssistantTools.fingerProblems(in: done, track: 0, bars: Set(0..<89)).isEmpty)
        #expect(isGood(done, from: song))
    }

    @Test func barsWithoutAFingeringAreFound() {
        #expect(AssistantTools.unfingeredBars(in: walk, track: 0, of: 0..<2) == [0, 1])
        let done = finger(walk, 1, Self.good).song
        #expect(AssistantTools.unfingeredBars(in: done, track: 0, of: 0..<2) == [1])
        let open = song([(melody(0, 0, 0, 0), [])])
        #expect(AssistantTools.unfingeredBars(in: open, track: 0, of: 0..<1).isEmpty)
    }

    // MARK: Chord names

    /// Qwen4 leaves the beat out for "at the start of the bar".
    @Test func aChordNameWithoutABeatGoesOnTheFirst() {
        let named = edit(walk, command("set_chord", 1, 2, value: "Em7"))
        #expect(named.song == edit(walk, command("set_chord", 1, 2, beats: [1], value: "Em7")).song)
        // Taking names away has to say where.
        #expect(
            edit(named.song, command("set_chord", 1, value: "")).text.contains("say which beats"))
    }

    /// The names of a whole song in one command, as the app writes them for models on this Mac.
    @Test func chordNamesComeAsAList() {
        let list = edit(
            walk, command("set_chord", 1, 2, value: "bar 1 G; bar 2 Gadd9, Bm/F# from beat 3"))
        let one = edit(
            walk, command("set_chord", 1, beats: [1], value: "G"),
            command("set_chord", 2, beats: [1], value: "Gadd9"),
            command("set_chord", 2, beats: [3], value: "Bm/F#"))
        #expect(list.song == one.song && list.song != walk, "\(list.text)")
        #expect(list.text.contains("3 done"), "\(list.text)")
        // Written a little differently.
        for value in [
            "bar 1: G; bar 2: Gadd9, Bm/F# (from beat 3).",
            "bar 1 G; bar 2 Gadd9; bar 2 Bm/F# from beat 3",
        ] {
            #expect(
                edit(walk, command("set_chord", 1, 2, value: value)).song == one.song, "\(value)")
        }
    }

    @Test(arguments: [
        ("bar 1 G; bar 3 Em", "bar 3 isn't in from_bar to to_bar"), ("bar 1 G; bar", "bar 2 Gadd9"),
        ("bar 1 G; bar 2 E♭", "b for flat"), ("bar 1 G; bar 2 Em from beat 9", "no beat 9"),
    ])
    func aListThatCannotBeRead(value: String, reason: String) {
        let answer = edit(walk, command("set_chord", 1, 2, value: value))
        #expect(answer.text.contains(reason), "\(answer.text)")
    }

    /// A name that was there is only replaced knowingly.
    @Test func replacingAChordNameIsTold() {
        let named = edit(walk, command("set_chord", beats: [1], value: "G")).song
        let same = edit(named, command("set_chord", beats: [1], value: "G"))
        #expect(!same.text.contains("“G”"), "\(same.text)")
        let other = edit(named, command("set_chord", beats: [1], value: "Gadd9"))
        #expect(
            other.text.contains("bar 1 beat 1 already had the name “G”, which is gone now"),
            "\(other.text)")
        #expect(!edit(named, command("set_chord", beats: [3], value: "Em")).text.contains("gone"))
    }

    // MARK: Ready-made requests

    @Test func theRequestsFitThePlace() {
        let places: [AssistantConversation.Place] = [
            .cursor(bar: 2), .selection(3...3), .selection(3...6), .wholeSong,
        ]
        #expect(
            places.map(AssistantExtra.suggestFingering.request) == [
                "Suggest a fingering for this bar", "Suggest a fingering for this bar",
                "Suggest a fingering for these bars", "Suggest a fingering for the whole song",
            ])
        #expect(
            places.map(AssistantExtra.nameChords.request) == [
                "Name the chords in this bar that have no name yet",
                "Name the chords in this bar that have no name yet",
                "Name the chords in these bars that have no name yet",
                "Name the chords in the whole song that have no name yet",
            ])
        #expect(
            AssistantExtra.nameChords.warning(isLocal: true)?.contains("Check each name") == true)
        #expect(AssistantExtra.nameChords.warning(isLocal: false) == nil)
        #expect(AssistantExtra.suggestFingering.warning(isLocal: true) == nil)
        #expect(
            places.map(AssistantExtra.simplify.request) == [
                "Simplify this bar", "Simplify this bar", "Simplify these bars",
                "Simplify the whole song",
            ])
        #expect(
            places.map(AssistantExtra.practiceAdvice.request) == [
                "What is hard in this bar, and how should I practise it?",
                "What is hard in this bar, and how should I practise it?",
                "What is hard in these bars, and how should I practise them?",
                "What is hard in the whole song, and how should I practise it?",
            ])
        #expect(
            places.map(AssistantExtra.spotMistakes.request) == [
                "Look for mistakes in this bar, without changing anything",
                "Look for mistakes in this bar, without changing anything",
                "Look for mistakes in these bars, without changing anything",
                "Look for mistakes in the whole song, without changing anything",
            ])
        #expect(
            places.map(AssistantExtra.writeVariation.request) == [
                "Write a variation of this bar", "Write a variation of this bar",
                "Write a variation of these bars", "Write a variation of the whole song",
            ])
        #expect(
            AssistantExtra.Group.edits.extras == [
                .nameChords, .suggestFingering, .simplify, .writeVariation,
            ])
        #expect(AssistantExtra.Group.answers.extras == [.practiceAdvice, .spotMistakes])
        for extra in AssistantExtra.allCases {
            #expect(!extra.title.isEmpty && extra.explanation.hasSuffix("."))
        }
    }
}
