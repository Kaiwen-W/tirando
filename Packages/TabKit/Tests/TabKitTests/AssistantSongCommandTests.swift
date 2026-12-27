import Foundation
import Testing

@testable import TabKit

/// The rest of the editor as commands (S9.9): loudness, fingers, sizes, chord names, words, bars
/// and their signs, capo and tuning.
extension AssistantCommandTests {
    // MARK: Songs to work on

    /// Four bars in 4/4 with a melody of crotchets, a thumb in the first, and a section.
    private var four: Song {
        var song = song([
            (melody(3, 5, 7, 8), [beat(-1, note(5, 3), note(6, 3)), beat(-1, note(6, 0))]),
            (melody(3, 2, 0, 0), []), (melody(1, 1, 3, 3), []), (melody(5, 5, 5, 5), []),
        ])
        song.measureHeaders[2].marker = Marker(
            title: "Chorus", color: Color(red: 1, green: 2, blue: 3))
        return song
    }

    /// Guitar and bass, with signs of every kind. The bass holds a note from bar 2 into bar 3.
    private var twoTracks: Song {
        get throws {
            var song = try load("Fixtures/generated/structure.gp5")
            for bar in song.measureHeaders.indices {
                let count = Int(song.timeSignature(ofBar: bar).numerator)
                song.tracks[0].measures[bar].voices[0].beats = Array(
                    repeating: beat(0, note(1, Int8(bar))), count: count)
                var bass = beat(count == 3 ? -1 : -2, note(4, bar == 2 ? 1 : Int8(bar)))
                bass.isDotted = count == 3
                if bar == 2 { bass.notes[0].value?.kind = 2 }
                song.tracks[1].measures[bar].voices[0].beats = [bass]
            }
            return song
        }
    }

    private func cursor(_ bar: Int, _ string: Int = 1, beat: Int = 0, voice: Int = 0) -> TabCursor {
        TabCursor(bar: bar - 1, tick: beat * 960, string: string, voice: voice, beat: beat)
    }

    private func level(_ song: Song, bar: Int = 1, voice: Int = 0) -> [String] {
        beats(song, bar: bar, voice: voice).flatMap(\.notes).map(\.level.label)
    }

    private func words(_ before: Song, _ after: Song) -> [String] {
        SongChanges(before: before, after: after, track: 0).words
    }

    private func frets(_ song: Song) -> [[Int]] {
        song.tracks[0].measures.map { measure in
            measure.voices[0].beats.flatMap(\.notes).compactMap { $0.value.map { Int($0.fret) } }
        }
    }

    private func signature(_ song: Song, _ bar: Int) -> String {
        let signature = song.timeSignature(ofBar: bar - 1)
        return "\(signature.numerator)/\(signature.denominator)"
    }

    private func tempo(_ song: Song, _ bar: Int) -> Int? {
        NoteEditor(song: song, track: 0).barSettings(at: bar - 1)?.tempo
    }

    // MARK: Nothing the editor can do is forgotten

    /// Every edit the editor has, with the command that does it, or why there is none.
    private static let edits: [String: [String]] = [
        "type": ["set_note"], "deleteNote": ["remove_note"],
        "setLength": ["set_length"], "makeShorter": ["set_length"], "makeLonger": ["set_length"],
        "toggleDot": ["set_length"], "toggleTriplet": ["set_length"], "setTuplet": ["set_length"],
        "makeRest": ["make_rest"], "insertBeat": ["insert_rest"], "deleteBeat": ["delete_beat"],
        "toggle": ["add_mark", "remove_mark", "hold_note"], "setBend": ["add_mark"],
        "setHarmonic": ["add_mark"], "setGrace": ["add_mark"],
        "toggleThump": ["add_mark", "remove_mark"], "toggleHit": ["add_mark", "remove_mark"],
        "toggleFinger": ["set_finger", "set_fingering"],
        "setDynamic": ["set_loudness"], "changeLoudness": ["set_loudness"],
        "setChordName": ["set_chord"], "setLyrics": ["set_lyrics"],
        "insertBar": ["insert_bars"], "deleteBar": ["delete_bars"], "paste": ["copy_bars"],
        "setSectionName": ["set_section"], "setTimeSignature": ["set_time_signature"],
        "setKey": ["set_key"], "setFeel": ["set_feel"], "setTempo": ["set_tempo"],
        "setRepeatStart": ["add_mark", "remove_mark"],
        "setRepeatEnd": ["add_mark", "remove_mark"], "setEnding": ["add_mark", "remove_mark"],
        "setDirection": ["add_mark", "remove_mark"], "setDoubleBar": ["add_mark", "remove_mark"],
        "setTuning": ["set_tuning"], "setCapo": ["set_capo"],
    ]
    private static let leftOut = [
        "cancelTyping": "for a fret half typed on the keyboard",
        "stopTyping": "for a fret half typed on the keyboard",
        "cut": "the clipboard is the player's; delete_bars and make_rest take music away",
        "delete": "the selection is the player's; make_rest and delete_bars do the same",
        "convertTextChords": "changes only how a name is stored: the text shows it as a chord",
        "replaceSong": "this is Keep itself",
        "undo": "the player's own; an edit that isn't kept never reaches the song",
        "redo": "the player's own",
    ]

    @Test func everyEditHasACommandOrAReason() throws {
        let folder = RepoFiles.url("Packages/TabKit/Sources/TabKit/Editing")
        var found: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)
        {
            let text = try String(contentsOf: file, encoding: .utf8)
            found.formUnion(
                text.matches(of: /public mutating func (\w+)/).map { String($0.1) })
        }
        #expect(found.count > 30)
        #expect(found == Set(Self.edits.keys).union(Self.leftOut.keys))
        #expect(Set(Self.edits.keys).isDisjoint(with: Self.leftOut.keys))
        #expect(Set(Self.edits.values.joined()).subtracting(offered).isEmpty)
    }

    /// The commands in the tool as the models get it.
    private var offered: Set<String> {
        let tool = AssistantPrompt.tools.first { $0.name == "edit_song" }
        guard let data = tool?.parameters.data(using: .utf8),
            let schema = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        func value(_ path: String...) -> Any? {
            path.reduce(schema as Any?) { ($0 as? [String: Any])?[$1] }
        }
        let names = value("properties", "commands", "items", "properties", "op", "enum")
        return Set(names as? [String] ?? [])
    }

    @Test func theToolOffersWhatThereIs() throws {
        #expect(offered.count == 25)
        for op in offered {
            #expect(!edit(four, command(op, beats: [1])).text.contains("no command"), "\(op)")
        }
        let tool = try #require(AssistantPrompt.tools.first { $0.name == "edit_song" })
        let refused = edit(four, command("play")).text
        for op in offered {
            #expect(tool.description.contains(op), "\(op)")
            #expect(refused.contains(op), "\(op)")
        }
        #expect(tool.parameters.contains("\"value\""))
    }

    // MARK: Each new command

    /// Each, with what the comparison says of it.
    private var changes: [(command: [String: Any], says: String)] {
        [
            (["op": "set_loudness", "beats": [], "value": "p"], "are softer"),
            (["op": "set_loudness", "beats": [], "value": "+2"], "are louder"),
            (["op": "set_loudness", "beats": [2], "voice": "melody", "value": "ff"], "mf → ff"),
            (
                ["op": "set_finger", "beats": [2], "voice": "melody", "value": "3"],
                "fretting finger 3 added to fret 5 on the e string"
            ),
            (
                ["op": "set_finger", "beats": [1], "string": "A", "value": "p"],
                "picking finger p added to fret 3 on the A string"
            ),
            (
                [
                    "op": "set_fingering",
                    "value": "@1 e3=4 A3=3 E3=2; @2 e5=4; @3 e7=1; @4 e8=2",
                ],
                "fingering changed on 6 notes"
            ),
            (
                [
                    "op": "add_mark", "beats": [3], "voice": "melody", "mark": "bend",
                    "value": "1/2",
                ],
                "bend added to fret 7"
            ),
            (
                [
                    "op": "add_mark", "beats": [3], "voice": "melody", "mark": "bendRelease",
                    "value": "1",
                ], "bend and release added to fret 7"
            ),
            (
                ["op": "add_mark", "beats": [3], "voice": "melody", "mark": "grace", "fret": 5],
                "grace note added to fret 7"
            ),
            (
                [
                    "op": "add_mark", "beats": [3], "voice": "melody", "mark": "artificialHarmonic",
                    "value": "12",
                ], "artificial harmonic added to fret 7"
            ),
            (
                [
                    "op": "add_mark", "beats": [3], "voice": "melody", "mark": "tappedHarmonic",
                    "value": "7",
                ], "tapped harmonic added to fret 7"
            ),
            (["op": "set_chord", "beats": [1], "value": "Em7"], "chord name Em7 added"),
            (["op": "set_section", "value": "Verse 1"], "Bar 1: section “Verse 1” added"),
            (["op": "set_tempo", "value": "96"], "Tempo: 120 → 96 bpm"),
            (["op": "set_time_signature", "value": "2/2"], "time signature 4/4 → 2/2"),
            (["op": "set_key", "value": "Em"], "→ E minor"),
            (["op": "set_feel", "value": "swungQuavers"], "straight → swung quavers"),
            (["op": "add_mark", "mark": "repeatStart"], "Bar 1: repeat start added"),
            (["op": "add_mark", "mark": "repeatEnd", "value": "3"], "Bar 1: repeat end added"),
            (["op": "add_mark", "mark": "ending", "value": "1"], "Bar 1: ending changed"),
            (["op": "add_mark", "mark": "doubleBar"], "Bar 1: double bar added"),
            (["op": "add_mark", "mark": "dalSegnoAlCoda"], "D.S. al Coda: added at bar 1"),
            (["op": "insert_bars", "value": "2"], "Bars 1–2 added"),
            (["op": "delete_bars"], "Bar 1 deleted"),
            (["op": "copy_bars", "value": "3"], "Bar 3 added"),
            (["op": "set_capo", "value": "2"], "Capo: 0 → 2"),
            (["op": "set_tuning", "value": "Drop D"], "Tuning: E A D G B E → D A D G B E"),
            (["op": "set_lyrics", "value": "Love me ten-der"], "words of the lyrics added"),
        ]
    }

    @Test func eachNewCommandIsShownIsOneStepAndIsSaved() throws {
        let before = four
        for (fields, says) in changes {
            var fields = fields
            fields["from_bar"] = 1
            let json = String(
                decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
            let answer = edit(before, json)
            #expect(answer.song != before, "\(answer.text)")
            #expect(!answer.text.contains("refused"), "\(answer.text)")
            #expect(!answer.text.contains(nothing), "\(answer.text)")
            let words = words(before, answer.song)
            #expect(words.contains { $0.contains(says) }, "\(says): \(words)")
            // The player may be offered it, and the file comes back equal.
            let problem = AssistantTools.problem(with: answer.song, madeFrom: before, track: 0)
            #expect(problem == nil, "\(json)")
            #expect(try GP5.read(GP5.write(answer.song)) == answer.song, "\(json)")
            var editor = NoteEditor(song: before, track: 0)
            #expect(
                editor.replaceSong(with: answer.song, named: "AI Edit", at: cursor(1)).changed)
            _ = editor.undo()
            #expect(editor.song == before, "\(json)")
            #expect(editor.undo() == nil)
        }
    }

    /// Set, never toggled. Bars and steps are the exceptions: they are meant to add up.
    @Test func doingItTwiceIsDoingItOnce() throws {
        for (fields, _) in changes {
            let op = fields["op"] as? String ?? ""
            let isStep = (fields["value"] as? String)?.hasPrefix("+") == true
            if isStep || ["insert_bars", "delete_bars", "copy_bars"].contains(op) { continue }
            var fields = fields
            fields["from_bar"] = 1
            let json = String(
                decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
            let once = edit(four, json)
            let twice = edit(once.song, json)
            #expect(twice.song == once.song, "\(json)")
            #expect(twice.text.contains("already so"), "\(twice.text)")
            #expect(twice.text.contains(nothing), "\(json)")
        }
    }

    @Test func valuesThatMakeNoSenseAreRefused() throws {
        let one: [Double] = [1]
        for (command, reason) in [
            (command("set_loudness", value: "loud"), "loud"),
            (command("set_loudness"), "which value"),
            (command("set_loudness", 1, beats: one, string: "D", value: "p"), "no note"),
            (command("set_finger", beats: one, voice: "melody", value: "5"), "5"),
            (command("set_finger", beats: one, voice: "melody"), "which value"),
            (command("set_finger", beats: one, voice: "thumb", value: "1"), "say which string"),
            (command("set_finger", voice: "melody", value: "1"), "which beats"),
            (
                command("add_mark", beats: one, voice: "melody", mark: "bend", value: "9"),
                "bend"
            ),
            (command("add_mark", beats: one, voice: "melody", mark: "grace"), "fret"),
            (
                command("add_mark", beats: one, voice: "melody", fret: 99, mark: "grace"),
                "highest fret"
            ),
            (
                command(
                    "add_mark", beats: one, voice: "melody", mark: "tappedHarmonic", value: "3"),
                "12, 7 or 5"
            ),
            (command("set_chord", beats: one, value: "E♭"), "b for flat"),
            (command("set_chord", beats: one), "which value"),
            (command("set_section", value: "和"), "和"),
            (command("set_tempo", value: "9"), "20 to 400"),
            (command("set_tempo", value: "fast"), "fast"),
            (command("set_time_signature", value: "3/5"), "3/4"),
            (command("set_time_signature", value: "waltz"), "waltz"),
            (command("set_key", value: "H"), "H"),
            (command("set_feel", value: "bouncy"), "bouncy"),
            (command("add_mark", mark: "repeatEnd", value: "1"), "2 to 99"),
            (command("add_mark", mark: "ending", value: "9"), "1 to 8"),
            (command("add_mark", mark: "ending"), "which value"),
            (command("add_mark", 1, 2, mark: "segno"), "one bar"),
            (command("insert_bars", 6), "no bar 6"),
            (command("insert_bars", value: "0"), "0"),
            (command("insert_bars", value: "1000"), "1000"),
            (command("copy_bars"), "which value"),
            (command("copy_bars", value: "6"), "no bar 6"),
            (command("delete_bars", 1, 4), "at least one bar"),
            (command("set_capo", value: "13"), "12"),
            (command("set_tuning", value: "D A D"), "six"),
            (command("set_tuning", value: "D A D G A X"), "X"),
            (command("set_lyrics", value: "one two three four five"), "4 melody notes"),
            (command("set_lyrics", value: "爱"), "爱"),
        ] {
            let answer = edit(four, command)
            #expect(answer.song == four, "\(command)")
            #expect(answer.text.contains("refused: "), "\(answer.text)")
            #expect(answer.text.contains(reason), "\(answer.text)")
        }
    }

    /// Models write a number where a text is asked for.
    @Test func aValueMayBeANumber() throws {
        for value in ["96", "96.0", "\"96\"", "\" 96 \""] {
            let answer = edit(four, "{\"op\": \"set_tempo\", \"from_bar\": 1, \"value\": \(value)}")
            #expect(answer.song.header.tempo == 96, "\(value): \(answer.text)")
        }
    }

    // MARK: Notes

    @Test func loudnessIsForAllTheNotesOrSome() throws {
        let soft = edit(four, command("set_loudness", 1, 2, value: "p")).song
        #expect(level(soft) == ["p", "p", "p", "p"] && level(soft, voice: 1) == ["p", "p", "p"])
        #expect(level(soft, bar: 2) == ["p", "p", "p", "p"] && level(soft, bar: 3).first == "mf")
        let thumb = edit(four, command("set_loudness", voice: "thumb", value: "f")).song
        #expect(level(thumb) == level(four) && level(thumb, voice: 1) == ["f", "f", "f"])
        let one = edit(four, command("set_loudness", beats: [1], string: "E", value: "-1")).song
        #expect(level(one, voice: 1) == ["mf", "mp", "mf"] && level(one) == level(four))
        // By steps, accents stay, as far as the scale goes.
        let accent = edit(
            soft, command("set_loudness", beats: [1], voice: "melody", value: "f")
        ).song
        let louder = edit(accent, command("set_loudness", voice: "melody", value: "+3")).song
        #expect(level(louder) == ["fff", "f", "f", "f"])
        #expect(
            edit(louder, command("set_loudness", beats: [1], voice: "melody", value: "+1"))
                .text.contains(nothing))
        // Bars with nothing to play are passed over.
        let rests = edit(four, command("insert_bars", 2)).song
        let all = edit(rests, command("set_loudness", 1, 5, value: "ff"))
        #expect(!all.text.contains("refused"), "\(all.text)")
    }

    @Test func aHeldNoteIsAsLoudAsItsStart() throws {
        let held = edit(four, command("hold_note", beats: [3], voice: "melody", string: "e")).song
        let loud = edit(held, command("set_loudness", beats: [2], voice: "melody", value: "ff"))
        #expect(level(loud.song) == ["mf", "ff", "ff", "mf"])
        let whole = edit(held, command("set_loudness", voice: "melody", value: "pp"))
        #expect(level(whole.song) == ["pp", "pp", "pp", "pp"])
        #expect(!whole.text.contains("refused"))
    }

    @Test func fingersOfEitherHand() throws {
        func fingers(_ song: Song) -> [String?] {
            let has = NoteEditor(song: song, track: 0).techniques(at: cursor(1))?.fingers
            return [has?[.left]?.label, has?[.right]?.label]
        }
        func set(_ value: String, on song: Song) -> Song {
            edit(song, command("set_finger", beats: [1], voice: "melody", value: value)).song
        }
        var song = set("1", on: four)
        #expect(fingers(song) == ["1", nil])
        song = set("a", on: song)
        #expect(fingers(song) == ["1", "a"])
        // Another finger takes its place.
        song = set("4", on: song)
        #expect(fingers(song) == ["4", "a"])
        song = set("T", on: song)
        #expect(fingers(song) == ["T", "a"])
        #expect(set("", on: song) == four)
        let held = edit(four, command("hold_note", beats: [2], voice: "melody", string: "e")).song
        let refused = edit(
            held, command("set_finger", beats: [2], voice: "melody", string: "e", value: "1"))
        #expect(refused.song == held && refused.text.contains("held"))
    }

    @Test func bendsHaveASize() throws {
        func bend(_ mark: String, _ value: String?, on song: Song) -> (Int?, Bool) {
            let done = edit(
                song, command("add_mark", beats: [3], voice: "melody", mark: mark, value: value))
            let has = NoteEditor(song: done.song, track: 0).techniques(at: cursor(1, beat: 2))
            return (has?.bendQuarterTones, has?.on.contains(.bendRelease) == true)
        }
        for (value, quarters) in [
            ("1/4", 1), ("1/2", 2), ("½", 2), ("0.5", 2), ("1", 4), ("full", 4), ("1 1/2", 6),
            ("1½", 6), ("1.5", 6), ("2", 8), ("3", 12),
        ] {
            #expect(bend("bend", value, on: four) == (quarters, false), "\(value)")
            #expect(bend("bendRelease", value, on: four) == (quarters, true), "\(value)")
        }
        // One that is there gets the new size, or keeps its own.
        let half = edit(
            four, command("add_mark", beats: [3], voice: "melody", mark: "bend", value: "1/2"))
        #expect(bend("bend", "1", on: half.song) == (4, false))
        #expect(bend("bend", nil, on: half.song) == (2, false))
        #expect(bend("bendRelease", nil, on: half.song) == (2, true))
        #expect(bend("bendRelease", "1", on: half.song) == (4, true))
    }

    @Test func graceNotesAndHarmonicsHaveTheirs() throws {
        func effects(_ mark: String, fret: Int? = nil, value: String?) -> NoteEffects? {
            let done = edit(
                four,
                command(
                    "add_mark", beats: [3], voice: "melody", fret: fret, mark: mark, value: value))
            return beats(done.song)[2].notes[0].effects
        }
        for (value, join) in [
            (nil, GraceJoin.plain), ("plain", .plain), ("slide", .slide), ("hammer", .hammer),
        ] {
            let grace = effects("grace", fret: 5, value: value)?.grace
            #expect(grace?.fret == 5 && grace?.transition == join.rawValue)
        }
        for above in [12, 7, 5] {
            #expect(
                effects("tappedHarmonic", value: "\(above)")?.harmonic
                    == .tapped(fret: UInt8(7 + above)))
            let done = edit(
                four,
                command(
                    "add_mark", beats: [3], voice: "melody", mark: "artificialHarmonic",
                    value: "\(above)"))
            let has = NoteEditor(song: done.song, track: 0).techniques(at: cursor(1, beat: 2))
            #expect(has?.harmonicFretsAbove == above)
        }
    }

    // MARK: Words

    @Test func chordNamesAreSetAndTakenAway() throws {
        let named = edit(
            four, command("set_chord", 1, 2, beats: [1, 3], value: "Em7"),
            command("set_chord", 2, beats: [3], value: "D/F#")
        ).song
        #expect(text(named, bar: 2).contains("1/4 e3 {chord Em7}; 1/4 e2; 1/4 e0 {chord D/F#}"))
        let back = edit(named, command("set_chord", 1, 2, beats: [1, 3], value: ""))
        #expect(back.song == four)
        // The editor puts no name in the middle of a held note.
        let held = edit(four, command("set_chord", beats: [1.5], value: "G"))
        #expect(held.song == four && held.text.contains("refused: bar 1 beat 1.5"))
    }

    @Test func aSectionIsNamedRenamedAndTakenAway() throws {
        let renamed = edit(four, command("set_section", 3, value: "Refrain")).song
        #expect(renamed.measureHeaders[2].marker?.title == "Refrain")
        #expect(renamed.measureHeaders[2].marker?.color == four.measureHeaders[2].marker?.color)
        #expect(
            edit(four, command("set_section", 3, value: "")).song.measureHeaders[2].marker == nil)
    }

    @Test func wordsGoUnderTheMelody() throws {
        let sung = edit(four, command("set_lyrics", 2, 3, value: "Love me ten-der _ love me"))
        #expect(!sung.text.contains("went with its note"))
        #expect(sung.text.contains("\n  words: Love me ten- der"), "\(sung.text)")
        #expect(sung.text.contains("\n  words: _ love me _"), "\(sung.text)")
        #expect(
            sung.song.lyricWords(track: 0).map(\.text) == [
                "Love", "me", "ten", "der", "love", "me",
            ]
        )
        #expect(sung.song.lyricWords(track: 0).map(\.note.bar) == [1, 1, 1, 1, 2, 2])
        // What the text shows can be given back.
        let again = edit(sung.song, command("set_lyrics", 2, value: "Love me ten- der"))
        #expect(again.text.contains(nothing), "\(again.text)")
        // Only the bars asked for.
        let other = edit(sung.song, command("set_lyrics", 3, value: "Oh"))
        #expect(
            other.song.lyricWords(track: 0).map(\.text) == ["Love", "me", "ten", "der", "Oh"])
        #expect(!other.text.contains("went with its note"))
        let silent = edit(sung.song, command("set_lyrics", 1, 4, value: "")).song
        #expect(silent.lyricWords(track: 0).isEmpty && silent.tracks == four.tracks)
        #expect(isGood(silent, from: four))
        // A word still goes with a note that goes, and is said.
        let gone = edit(
            sung.song, command("make_rest", 2, beats: [1], voice: "melody"),
            command("set_lyrics", 3, value: "Oh"))
        #expect(gone.text.contains("the word “Love” went with its note"))
        #expect(!gone.text.contains("“me” went"))
    }

    // MARK: Settings of the bars

    @Test func aTempoLastsUntilTheNextOrToTheBarAskedFor() throws {
        let on = edit(four, command("set_tempo", 2, value: "90")).song
        #expect((1...4).map { tempo(on, $0) } == [120, 90, 90, 90])
        let part = edit(four, command("set_tempo", 2, 3, value: "90"))
        #expect((1...4).map { tempo(part.song, $0) } == [120, 90, 90, 120])
        #expect(part.text.contains("  signs: tempo 90"), "\(part.text)")
        // One inside the bars goes; one after them stays.
        let whole = edit(part.song, command("set_tempo", 1, 3, value: "70")).song
        #expect((1...4).map { tempo(whole, $0) } == [70, 70, 70, 120])
        #expect(edit(on, command("set_tempo", 2, value: "")).song == four)
        // A tempo needs a beat to sit on.
        let empty = song([(melody(1, 1, 1, 1), []), ([], [])])
        let refused = edit(empty, command("set_tempo", 2, value: "90"))
        #expect(refused.song == empty && refused.text.contains("no beat"))
        #expect(!refused.text.contains("Press"))
    }

    /// Bar 3 has its own already, the same as the new one: it isn't part of what goes back.
    @Test func whatALaterBarHasOfItsOwnStays() throws {
        var own = song([
            (melody(1, 1, 1, 1), []), (melody(1, 1, 1, 1), []), (melody(1, 1), []),
            (melody(1, 1, 1, 1), []),
        ])
        own.measureHeaders[2].numerator = 2
        own.measureHeaders[3].numerator = 4
        let short = edit(own, command("set_time_signature", 1, 1, value: "2/4")).song
        #expect((0...3).map { short.timeSignature(ofBar: $0).numerator } == [2, 4, 2, 4])
        #expect(short.tracks == own.tracks)

        own.measureHeaders[2].keyChange = KeyChange(root: 1, type: 1)
        own.measureHeaders[3].keyChange = KeyChange(root: 0, type: 0)
        let minor = edit(own, command("set_key", 1, 1, value: "Em")).song
        #expect((0...3).map { minor.key(ofBar: $0).root } == [1, 0, 1, 0])
    }

    @Test func aTimeSignatureForSomeBars() throws {
        // A bar that only rests is filled anew; the notes of the others are the AI's to put right.
        let empty = edit(four, command("insert_bars", 3)).song
        let one = edit(empty, command("set_time_signature", 3, 3, value: "2/4"))
        #expect((1...5).map { signature(one.song, $0) } == ["4/4", "4/4", "2/4", "4/4", "4/4"])
        #expect(isGood(one.song, from: empty), "\(one.text)")
        #expect(one.song.tracks[0].measures[3] == empty.tracks[0].measures[3])
        let on = edit(four, command("set_time_signature", 3, value: "3/4"))
        #expect((1...4).map { signature(on.song, $0) } == ["4/4", "4/4", "3/4", "3/4"])
        #expect(on.text.contains("NOT RIGHT YET: bar 3 melody: 1 beat too long."))
        #expect(!isGood(on.song, from: four))
        let mended = edit(on.song, command("delete_beat", 3, 4, beats: [4], voice: "melody"))
        #expect(isGood(mended.song, from: four), "\(mended.text)")
        #expect(mended.text.contains("bar 3 (3/4)"))
    }

    @Test func rowsOfRestsStayAsTheyWereAfterTheBarsAskedFor() throws {
        var rests = four
        rests.tracks[0].measures[2].voices[0].beats = [beat(-1), beat(-1)]
        let one = edit(rests, command("set_time_signature", 1, 2, value: "2/4")).song
        #expect(one.tracks[0].measures[2] == rests.tracks[0].measures[2])
        #expect(signature(one, 3) == "4/4")
    }

    @Test func keysAreReadAsPlayersWriteThem() throws {
        for (value, sharps, minor) in [
            ("G major", 1, false), ("G", 1, false), ("Em", 1, true), ("E minor", 1, true),
            ("e minor", 1, true), ("Bb", -2, false), ("F# minor", 3, true), ("F♯m", 3, true),
            ("Eb major", -3, false), ("C", 0, false), ("A min", 0, true), ("Dmaj", 2, false),
        ] {
            let done = edit(four, command("set_key", 2, 3, value: value)).song
            let keys = (0..<4).map { done.key(ofBar: $0) }
            let new = KeyChange(root: Int8(sharps), type: minor ? 1 : 0)
            let old = four.key(ofBar: 0)
            #expect(keys == [old, new, new, old], "\(value)")
        }
    }

    @Test func aFeelForSomeBars() throws {
        let done = edit(four, command("set_feel", 2, 3, value: "swungSemiquavers"))
        #expect(
            (0..<4).map { done.song.feel(ofBar: $0) }
                == [.straight, .swungSemiquavers, .swungSemiquavers, .straight])
        #expect(done.text.contains("  signs: feel swungSemiquavers"))
        let rest = edit(four, command("set_feel", 3, value: "swungQuavers")).song
        #expect(
            (0..<4).map { rest.feel(ofBar: $0) }
                == [.straight, .straight, .swungQuavers, .swungQuavers])
        #expect(edit(done.song, command("set_feel", 1, 4, value: "straight")).song == four)
    }

    @Test func aRepeatGoesRoundItsBars() throws {
        // One command for each end: the start at the first bar, the end at the last.
        let done = edit(
            four, command("add_mark", 2, 3, mark: "repeatStart"),
            command("add_mark", 2, 3, mark: "repeatEnd")
        ).song
        #expect(done.measureHeaders.map(\.isRepeatOpen) == [false, true, false, false])
        #expect(done.measureHeaders.map(\.repeatClose) == [nil, nil, 2, nil])
        let endings = edit(
            done, command("add_mark", 3, mark: "ending", value: "1"),
            command("add_mark", 4, mark: "ending", value: "2,3"),
            command("remove_mark", 4, mark: "ending", value: "3")
        )
        #expect(endings.song.measureHeaders.map(\.repeatAlternative) == [nil, nil, 1, 2])
        #expect(endings.text.contains("bar 3 (4/4) section \"Chorus\" repeat-end x2 ending 1"))
        let none = edit(
            endings.song, command("remove_mark", 1, 4, mark: "repeatStart"),
            command("remove_mark", 1, 4, mark: "repeatEnd"),
            command("remove_mark", 1, 4, mark: "ending"))
        #expect(none.song == four, "\(none.text)")
    }

    @Test func aDirectionIsInOnePlace() throws {
        let first = edit(four, command("add_mark", 2, mark: "segno"))
        #expect(first.text.contains("  signs: segno"))
        // The player sees the bar in the comparison, too.
        #expect(
            SongChanges(before: four, after: first.song, track: 0).bars
                == [.init(before: 1, after: 1)])
        let moved = edit(first.song, command("add_mark", 3, mark: "segno")).song
        #expect(moved.header.directions[SongDirection.segno.rawValue] == 3)
        // Taken off where it isn't: nothing happens.
        #expect(edit(moved, command("remove_mark", 2, mark: "segno")).text.contains(nothing))
        #expect(edit(moved, command("remove_mark", 1, 4, mark: "segno")).song == four)
        let bar = edit(four, command("add_mark", 4, mark: "doubleBar"))
        #expect(bar.text.contains("  signs: doubleBar") && bar.song.measureHeaders[3].hasDoubleBar)
    }

    // MARK: Bars

    @Test func barsGoInBeforeABarOrAtTheEnd() throws {
        let middle = edit(four, command("insert_bars", 3, value: "2"))
        #expect(
            frets(middle.song) == [
                [3, 5, 7, 8], [3, 2, 0, 0], [], [], [1, 1, 3, 3], [5, 5, 5, 5],
            ])
        try #require(middle.song.measureHeaders.count == 6)
        #expect(middle.song.measureHeaders[4].marker?.title == "Chorus")
        // Only the new bars are sent back, though all the later ones moved.
        #expect(middle.text.contains("bar 3 (4/4)\n") && middle.text.contains("bar 4 (4/4)\n"))
        #expect(!middle.text.contains("bar 5 (4/4)"), "\(middle.text)")
        #expect(middle.text.contains("The song has 6 bars now"))
        let end = edit(
            four, command("insert_bars", 5),
            // The numbers are the song's as it is by then.
            command("set_note", 5, beats: [1], voice: "melody", string: "e", fret: 12))
        #expect(frets(end.song).last == [12] && end.song.measureHeaders.count == 5)
        #expect(isGood(end.song, from: four), "\(end.text)")
    }

    private func rewrite(_ song: Song, _ bars: String...) -> AssistantTools.Answer {
        AssistantTools.run(
            "rewrite_bars", arguments: "{\"bars\": [\(bars.joined(separator: ","))]}", on: song,
            track: 0)
    }

    /// `count` new bars before `bar`, with music in each.
    private func composed(_ song: Song, before bar: Int, _ count: Int) -> AssistantTools.Answer {
        let room = edit(song, command("insert_bars", bar, value: "\(count)"))
        let bars = (bar..<bar + count).map {
            #"{"bar": \#($0), "melody": "1/2 e3; 1/2 e2", "thumb": "1/2 E3 {chord G}; 1/2 D0"}"#
        }
        return AssistantTools.run(
            "rewrite_bars", arguments: "{\"bars\": [\(bars.joined(separator: ","))]}",
            on: room.song, track: 0)
    }

    /// New bars push the others on with all they have (S9.12): taken out again, the song is as it
    /// was. Sections, words, repeats, endings, signs, tempo, feel and the key.
    @Test(arguments: [1, 2, 3, 4, 5])
    func whatIsThereStaysWithItsBars(place: Int) throws {
        let full = edit(
            four, command("set_section", 1, value: "Verse"),
            command("set_lyrics", 2, 3, value: "Love me ten-der _ love me"),
            command("add_mark", 2, mark: "repeatStart"),
            command("add_mark", 3, mark: "repeatEnd", value: "2"),
            command("add_mark", 4, mark: "segno"), command("add_mark", 3, mark: "doubleBar"),
            command("set_tempo", 3, value: "80"), command("set_feel", 2, value: "swungQuavers"))
        #expect(!full.text.contains("REFUSED"), "\(full.text)")
        let longer = composed(full.song, before: place, 4)
        #expect(!longer.text.contains("REFUSED") && isGood(longer.song, from: full.song))
        #expect(longer.song.measureHeaders.count == 8)
        let at = { (bar: Int) in bar < place ? bar : bar + 4 }
        #expect(
            longer.song.measureHeaders.map { $0.marker?.title }
                == (1...8).map { $0 == at(1) ? "Verse" : $0 == at(3) ? "Chorus" : nil })
        #expect(
            longer.song.lyricWords(track: 0).map { "\($0.text) \($0.note.bar + 1)" }
                == full.song.lyricWords(track: 0).map { "\($0.text) \(at($0.note.bar + 1))" })
        #expect(longer.song.header.directions[SongDirection.segno.rawValue] == Int16(at(4)))
        let back = edit(longer.song, command("delete_bars", place, place + 3)).song
        #expect(back == full.song)
    }

    /// The same with every sign a real song has, and its lyrics.
    @Test(arguments: ["gp5-examples/soft-spot.gp5", "gp5-examples/no-punctuation.gp5"])
    func anIntroChangesNothingInARealSong(path: String) throws {
        let song = try load(path)
        let longer = composed(song, before: 1, 4)
        #expect(isGood(longer.song, from: song))
        #expect(longer.song.tracks[0].measures.dropFirst(4) == song.tracks[0].measures[...])
        #expect(
            signature(longer.song, 1) == signature(song, 1)
                && tempo(longer.song, 1) == tempo(song, 1))
        #expect(edit(longer.song, command("delete_bars", 1, 4)).song == song)
    }

    /// As loud as the bars around them usually are, not as the one accent beside them.
    @Test func newBarsAreAsLoudAsTheSong() throws {
        let song = edit(
            four, command("set_loudness", 1, 4, value: "mf"),
            command("set_loudness", 1, beats: [1], voice: "melody", value: "ff"),
            command("set_loudness", 4, beats: [4], voice: "melody", value: "ff")
        ).song
        for place in [1, 5] {
            let longer = composed(song, before: place, 1).song
            #expect(level(longer, bar: place) == ["mf", "mf"], "before bar \(place)")
        }
        // A bar with notes keeps theirs, and a note between them is as loud as the one before.
        let varied = rewrite(
            song, #"{"bar": 1, "melody": "1/8 e3; 1/8 e0; 1/4 e5; 1/4 e7; 1/4 e8", "thumb": null}"#)
        #expect(level(varied.song) == ["ff", "ff", "mf", "mf", "mf"], "\(varied.text)")
    }

    @Test func barsAreDeleted() throws {
        let done = edit(four, command("delete_bars", 2, 3))
        #expect(frets(done.song) == [[3, 5, 7, 8], [5, 5, 5, 5]])
        #expect(done.text.contains("Bars 2–3 deleted"), "\(done.text)")
        #expect(done.text.contains("The song has 2 bars now"))
        #expect(!done.text.contains("bar 2 (4/4)"), "\(done.text)")
        #expect(isGood(done.song, from: four))
    }

    @Test func barsAreCopied() throws {
        let twice = edit(four, command("copy_bars", 1, 2, value: "5"))
        #expect(frets(twice.song) == frets(four) + frets(four).prefix(2))
        try #require(twice.song.measureHeaders.count == 6)
        #expect(twice.song.tracks[0].measures[4] == four.tracks[0].measures[0])
        let front = edit(four, command("copy_bars", 3, 4, value: "1")).song
        #expect(frets(front) == frets(four).suffix(2) + frets(four))
        #expect(
            front.measureHeaders.map { $0.marker?.title } == [nil, nil, nil, nil, "Chorus", nil])
        let inside = edit(four, command("copy_bars", 1, 3, value: "2")).song
        #expect(frets(inside) == [0, 0, 1, 2, 1, 2, 3].map { frets(four)[$0] })
        for song in [twice.song, front, inside] { #expect(isGood(song, from: four)) }
    }

    /// A bar that never added up is no fault of the AI's when it has only moved.
    @Test func anOldShortBarMayMove() throws {
        var short = four
        short.tracks[0].measures[2].voices[0].beats.removeLast()
        for command in [command("insert_bars", 1), command("delete_bars", 1)] {
            let answer = edit(short, command)
            #expect(!answer.text.contains("NOT RIGHT YET"), "\(answer.text)")
            #expect(isGood(answer.song, from: short))
        }
    }

    // MARK: The guitar

    @Test func capoAndTuning() throws {
        func tuning(_ value: String) -> [Int] {
            NoteEditor(song: edit(four, command("set_tuning", value: value)).song, track: 0)
                .trackSettings.pitches
        }
        #expect(tuning("DADGAD") == [38, 45, 50, 55, 57, 62])
        #expect(tuning("drop d") == [38, 45, 50, 55, 59, 64])
        // The nearest of that name to the standard string.
        #expect(tuning("D A D F# A D") == [38, 45, 50, 54, 57, 62])
        #expect(tuning("C G C G C E") == [36, 43, 48, 55, 60, 64])
        #expect(tuning("Eb Ab Db Gb Bb Eb") == [39, 44, 49, 54, 58, 63])
        #expect(tuning("C2 G2 D3 G3 B3 E4") == [36, 43, 50, 55, 59, 64])
        let capo = edit(four, command("set_capo", value: "4"))
        #expect(capo.song.tracks[0].capo == 4 && capo.text.contains("Capo: 0 → 4"))
        #expect(edit(capo.song, command("set_capo", value: "0")).song == four)
    }

    // MARK: What stays out of reach

    @Test func onlyWhatCommandsChangeMayDiffer() throws {
        let song = try twoTracks
        let spoiled: [(String, (inout Song) -> Void)] = [
            ("title", { $0.header.title = "Mine" }), ("author", { $0.header.tab = "Me" }),
            ("tempo", { $0.header.tempo = 7 }), ("track name", { $0.tracks[0].name = "x" }),
            ("the bass's tuning", { $0.tracks[1].tuning[0] += 1 }),
            ("the bass's capo", { $0.tracks[1].capo += 1 }),
            (
                "the bass's notes",
                { song in
                    let bar = song.tracks[1].measures.firstIndex {
                        $0.voices[0].beats.contains { !$0.notes.isEmpty }
                    }
                    guard let bar,
                        let beat = song.tracks[1].measures[bar].voices[0].beats.firstIndex(where: {
                            !$0.notes.isEmpty
                        })
                    else { return }
                    song.tracks[1].measures[bar].voices[0].beats[beat].notes[0].value?.fret += 1
                }
            ),
            ("a track", { $0.tracks.removeLast() }), ("sound", { $0.header.masterReverb += 1 }),
        ]
        for (name, spoil) in spoiled {
            var after = song
            spoil(&after)
            #expect(after != song, "\(name)")
            #expect(!isGood(after, from: song), "\(name)")
        }
    }

    /// Bars are shared: the bass gets rests for new bars, and loses what is deleted.
    @Test func otherTracksGoAlongWithTheBars() throws {
        let song = try twoTracks
        let count = song.measureHeaders.count
        for command in [
            command("insert_bars", 3, value: "2"), command("delete_bars", 2, 2),
            command("copy_bars", 1, 2, value: "\(count + 1)"),
            command("set_tempo", 3, 4, value: "80"), command("set_key", 2, value: "D"),
            command("set_capo", value: "5"),
        ] {
            let answer = edit(song, command)
            #expect(answer.song != song, "\(answer.text)")
            #expect(
                AssistantTools.problem(with: answer.song, madeFrom: song, track: 0) == nil,
                "\(command)")
            #expect(answer.song.tracks[1].measures.count == answer.song.measureHeaders.count)
        }
    }

    // MARK: The text shows it

    @Test func signsAreWrittenUnderTheirBar() throws {
        let text = SongText.song(try twoTracks, track: 0)
        #expect(text.contains("\nbar 2 (4/4) repeat-start\n  signs: segno\n"), "\(text)")
        #expect(text.contains("\nbar 5 (3/4) key D major\n  signs: feel swungQuavers\n"))
        #expect(text.contains("  signs: feel straight, dalSegnoAlFine, doubleBar"), "\(text)")
        // Of the songs of the experiments one slows down at its end.
        for path in [Self.softSpot, Self.noPunctuation] {
            let text = SongText.song(try load(path), track: 0)
            let signs = text.split(separator: "\n").filter { $0.contains("signs:") }
            #expect(
                signs == (path == Self.softSpot ? ["  signs: tempo 99", "  signs: tempo 83"] : []))
            #expect(!text.contains("words:"))
        }
    }
}
