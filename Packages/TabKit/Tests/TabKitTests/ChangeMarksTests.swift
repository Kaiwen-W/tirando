import CoreGraphics
import Foundation
import Testing

@testable import TabKit
@testable import TabRender

/// What changed, marked on the tab (S9.7, design B, 1a): only the changed bars, a box round what
/// is different, and a line for how long a note rings.
@Suite struct ChangeMarksTests {
    private static let softSpot = "gp5-examples/soft-spot.gp5"
    private static let noPunctuation = "gp5-examples/no-punctuation.gp5"

    private func load(_ path: String) throws -> Song { try GP5.read(Array(RepoFiles.data(path))) }

    private func note(_ string: Int, _ fret: Int8) -> Note {
        Note(string: string, value: NoteValue(kind: 1, fret: fret), dynamic: 5)
    }

    private func beat(_ duration: Int8, _ notes: Note...) -> Beat {
        Beat(status: notes.isEmpty ? 2 : nil, duration: duration, notes: notes)
    }

    /// Four 4/4 bars: crotchets on the B string, with a minim and a rest in the bass.
    private var plain: Song {
        var song = Song.blank()
        var next = song.measureHeaders[0]
        (next.numerator, next.denominator, next.beams, next.keyChange) = (nil, nil, [], nil)
        song.measureHeaders += [next, next, next]
        song.tracks[0].measures = (0..<4).map { bar in
            Measure(
                voices: [
                    Voice(beats: [3, 5, 7, 8].map { beat(0, note(2, $0 + Int8(bar))) }),
                    Voice(beats: [beat(-1, note(5, 3)), beat(-1)]),
                ], lineBreak: 0)
        }
        return song
    }

    private struct Marked {
        var layout: TabLayout
        var marks: ChangeMarks
    }

    private func marked(
        _ before: Song, _ after: Song, _ side: ChangeMarks.Side, width: CGFloat = 540,
        rhythm: RhythmStyle = .aboveAndBelow
    ) -> Marked {
        let changes = SongChanges(before: before, after: after, track: 0)
        let layout = TabLayout(
            song: side == .before ? before : after, track: 0, width: width,
            style: .standard.forChanges, rhythm: rhythm, bars: changes.shownBars(side),
            removed: changes.removedNumbers(side))
        return Marked(layout: layout, marks: ChangeMarks(changes, on: layout, side: side))
    }

    private func edited(_ song: Song, _ command: String) -> Song {
        AssistantTools.run(
            "edit_song", arguments: "{\"commands\": [\(command)]}", on: song, track: 0
        ).song
    }

    private func bar(_ index: Int, _ layout: TabLayout) throws -> (TabLayout.Line, TabLayout.Bar) {
        let line = try #require(layout.lineIndex(ofBar: index).map { layout.lines[$0] })
        return (line, try #require(line.bars.first { $0.index == index }))
    }

    // MARK: Only some bars

    @Test func onlyTheBarsAskedForAreLaidOutWithTheirOwnNumbers() throws {
        let song = try load(Self.softSpot)
        let whole = TabLayout(song: song, track: 0, width: 540, rhythm: .aboveAndBelow)
        let some = TabLayout(
            song: song, track: 0, width: 540, rhythm: .aboveAndBelow, bars: [1, 2, 3, 16])
        #expect(some.lines.flatMap { $0.bars.map(\.index) } == [1, 2, 3, 16])
        #expect(
            some.lines.flatMap { $0.labels.filter { $0.kind == .barNumber }.map(\.text) }
                == ["2", "3", "4", "17"])
        // Bars that aren't neighbours never stand on one line as if they were.
        #expect(some.lineIndex(ofBar: 16) != some.lineIndex(ofBar: 3))
        #expect(some.lines[0].top == 0)
        for index in [1, 2, 3, 16] {
            let (one, other) = (try bar(index, whole).1, try bar(index, some).1)
            #expect(one.notes.map(\.text) == other.notes.map(\.text))
        }
        // The tuning and capo belong to the start of the song.
        #expect(!some.lines.flatMap(\.marks.texts).contains { $0.kind == .tuning })
        let all = TabLayout(
            song: song, track: 0, width: 540, rhythm: .aboveAndBelow,
            bars: Array(song.measureHeaders.indices))
        #expect(all == whole)
        #expect(TabLayout(song: song, track: 0, width: 540, bars: []).lines.isEmpty)
        #expect(TabLayout(song: song, track: 0, width: 540, bars: [500]).lines.isEmpty)
    }

    // MARK: How long notes ring

    /// The case the whole comparison is for: the tab itself looks the same before and after.
    @Test func ringingOnInSoftSpotIsVisible() throws {
        let before = try load(Self.softSpot)
        let after = edited(before, #"{"op": "ring_on", "from_bar": 2, "to_bar": 6}"#)
        let (old, new) = (marked(before, after, .before), marked(before, after, .after))
        #expect(old.layout == new.layout)
        #expect(old.marks != new.marks)
        #expect(old.layout.lines.flatMap { $0.bars.map(\.index) } == [1, 2, 3, 4, 5])

        #expect(old.marks.boxes.count == 13 && new.marks.boxes.count == 13)
        #expect(new.marks.boxes.allSatisfy { $0.kind == .note && $0.sign == .changed })
        #expect(old.marks.lengths.map(\.kind) == Array(repeating: .rang, count: 13))
        let rang = new.marks.lengths.filter { $0.kind == .rang }
        let added = new.marks.lengths.filter { $0.kind == .added }
        #expect(rang.count == 13 && added.count == 13)
        #expect(rang.map(\.to) == old.marks.lengths.map(\.to))
        for (old, more) in zip(rang, added) {
            #expect(old.y == more.y && old.bar == more.bar && old.to == more.from)
            #expect(more.to - more.from > 6)  // enough to see
        }
        // On its string, from its number, and into no other number and no other bar.
        for length in new.marks.lengths {
            let (line, bar) = try bar(length.bar, new.layout)
            #expect(line.stringYs.contains(length.y))
            #expect(length.from >= bar.left && length.to < bar.right)
            let string = try #require(line.stringYs.firstIndex(of: length.y)) + 1
            for note in bar.notes where note.string == string {
                #expect(note.frame.maxX <= length.from || note.frame.minX >= length.to)
            }
        }
    }

    @Test func aShorterNoteShowsWhatItLost() throws {
        var after = plain
        after.tracks[0].measures[1].voices[1].beats = [
            beat(0, note(5, 3)), beat(0), beat(-1),
        ]
        let marks = marked(plain, after, .after).marks
        try #require(marks.lengths.map(\.kind) == [.rang, .lost])
        #expect(marks.lengths[0].to == marks.lengths[1].from)
        #expect(marked(plain, after, .before).marks.lengths.map(\.kind) == [.rang])
    }

    @Test func aNoteHeldOverTheBarLineRingsOnInTheNextBar() throws {
        var after = plain
        var held = note(5, 3)
        held.value?.kind = 2
        after.tracks[0].measures[0].voices[1].beats[1] = beat(-1, held)
        after.tracks[0].measures[1].voices[1].beats[0] = beat(-1, held)
        after.tracks[0].measures[1].voices[1].beats[1] = beat(-1)
        let shown = marked(plain, after, .after)
        let added = shown.marks.lengths.filter { $0.kind == .added }
        #expect(added.map(\.bar) == [0, 1])
        #expect(added.map(\.isEnd) == [false, true])
        let (_, first) = try bar(0, shown.layout)
        #expect(added.first?.to == first.right)
    }

    // MARK: Every change is marked

    @Test func thumpsOverTheWholeSongAreEachMarked() throws {
        let before = try load(Self.noPunctuation)
        let after = edited(
            before,
            #"{"op": "add_mark", "from_bar": 1, "to_bar": 83, "beats": [2, 4], "mark": "thump"}"#)
        let new = marked(before, after, .after)
        #expect(new.layout.lines.flatMap { $0.bars.map(\.index) } == Array(0..<83))
        #expect(new.marks.boxes.count == 161)
        #expect(new.marks.boxes.allSatisfy { $0.kind == .hit && $0.sign == .added })
        let hits = new.layout.lines.flatMap(\.techniques.hits).filter { $0.kind == .thump }
        for box in new.marks.boxes {
            #expect(hits.contains { box.frame.contains($0.center) })
        }
        #expect(marked(before, after, .before).marks.boxes.isEmpty)
    }

    @Test func eachKindOfChangeHasItsMark() throws {
        typealias Box = ChangeMarks.Box
        func melody(_ change: (inout [Beat]) -> Void) -> Song {
            var song = plain
            change(&song.tracks[0].measures[1].voices[0].beats)
            return song
        }
        /// On the After tab, in bar 2.
        func boxes(_ after: Song) -> [Box] { marked(plain, after, .after).marks.boxes }
        func expect(
            _ after: Song, _ kinds: [(Box.Kind, ChangeMarks.Sign)], _ comment: Comment
        ) {
            let found = boxes(after)
            #expect(found.map(\.kind) == kinds.map(\.0), comment)
            #expect(found.map(\.sign) == kinds.map(\.1), comment)
            #expect(found.allSatisfy { $0.bar == 1 }, comment)
        }
        expect(melody { $0[0].notes[0].value?.fret = 9 }, [(.note, .changed)], "fret")
        expect(melody { $0[0].notes[0].isAccent = true }, [(.note, .changed)], "marks")
        expect(melody { $0[0].notes[0].dynamic = 2 }, [(.note, .changed)], "loudness")
        expect(melody { $0[0].notes.append(note(3, 2)) }, [(.note, .added)], "added")
        expect(melody { $0[0] = beat(0) }, [(.note, .removed)], "removed")
        expect(melody { $0[0].text = "(T)" }, [(.hit, .added)], "hit")
        expect(melody { $0[0].text = "slowly" }, [(.beat, .changed)], "text")
    }

    @Test func aRemovedNoteStaysReadableOnBothSides() throws {
        var after = plain
        after.tracks[0].measures[1].voices[0].beats[2] = beat(0)
        let (old, new) = (marked(plain, after, .before), marked(plain, after, .after))
        #expect(old.marks.boxes.map(\.sign) == [.removed] && old.marks.ghosts.isEmpty)
        try #require(new.marks.ghosts.map(\.text) == ["8"])
        #expect(new.marks.boxes.first?.frame.contains(new.marks.ghosts[0].frame) == true)
    }

    @Test func aChordNameIsMarkedAtItsName() throws {
        var editor = NoteEditor(song: plain, track: 0)
        let place = TabCursor(bar: 1, tick: 0, string: 2, voice: 0, beat: 0)
        #expect(editor.setChordName("Am7", at: place).changed)
        let shown = marked(plain, editor.song, .after)
        let box = try #require(shown.marks.boxes.first)
        #expect(shown.marks.boxes.count == 1 && box.kind == .chord && box.sign == .added)
        let name = try #require(shown.layout.lines.flatMap(\.techniques.chords).first)
        #expect(box.frame.contains(name.frame))
        // There is no name to mark on the other side.
        let old = marked(plain, editor.song, .before)
        #expect(old.marks.boxes.isEmpty)
        // Taken away again, its beat is marked.
        let gone = marked(editor.song, plain, .after)
        #expect(gone.marks.boxes.map(\.kind) == [.beat] && gone.marks.boxes.first?.sign == .removed)
    }

    // MARK: Fingers

    /// Soft Spot's second bar, where a slide runs into a finger.
    private func fingered() throws -> (Song, Song) {
        let before = try load(Self.softSpot)
        let after = edited(
            before,
            """
            {"op": "set_fingering", "from_bar": 2, "value": "@1 e3=3 E3=2; @1.5 e5=4; \
            @2.5 e2=2 E2=1; @3 B2=1 D4=4; @3.5 B3=2 G4=3; @4.5 E2=1"}
            """)
        #expect(after != before)
        return (before, after)
    }

    private func markedWithFingers(
        _ before: Song, _ after: Song, _ side: ChangeMarks.Side, width: CGFloat = 540
    ) -> Marked {
        let changes = SongChanges(before: before, after: after, track: 0)
        let layout = TabLayout(
            song: side == .before ? before : after, track: 0, width: width,
            style: .standard.forChanges(showing: changes), rhythm: .aboveAndBelow,
            bars: changes.shownBars(side))
        return Marked(layout: layout, marks: ChangeMarks(changes, on: layout, side: side))
    }

    /// S9.10, 2a: the finger is boxed and the fret stays plain.
    @Test func aNewFingerIsMarkedAtTheFinger() throws {
        let (before, after) = try fingered()
        let new = markedWithFingers(before, after, .after)
        let line = try #require(new.layout.lines.first)
        #expect(line.techniques.fingers.count == 10)
        #expect(new.marks.boxes.count == 10)
        #expect(new.marks.boxes.allSatisfy { $0.kind == .finger && $0.sign == .changed })
        #expect(new.marks.key == [.changed])
        let frets = line.bars.flatMap(\.notes).map(\.frame)
        for box in new.marks.boxes.map(\.frame) {
            #expect(line.techniques.fingers.contains { box.contains($0.frame) })
            #expect(!frets.contains { $0.intersects(box) }, "a fret number is under a box")
            #expect(new.marks.boxes.filter { $0.frame.intersects(box) }.count == 1)
        }
        // Enough of the slide is left to see it.
        let slide = try #require(line.techniques.slides.first)
        #expect(slide.to.x - slide.from.x > 5)
        #expect(
            new.marks.boxes.allSatisfy {
                !$0.frame.contains(slide.from) && !$0.frame.contains(slide.to)
            })
        // Nothing was there before.
        #expect(markedWithFingers(before, after, .before).marks.boxes.isEmpty)
    }

    @Test func aFingerThatWentIsMarkedWhereItWas() throws {
        let (none, some) = try fingered()
        let old = markedWithFingers(some, none, .before)
        #expect(old.marks.boxes.count == 10)
        #expect(old.marks.boxes.allSatisfy { $0.kind == .finger && $0.sign == .removed })
        // There is no finger to mark any more, so the note is.
        let new = markedWithFingers(some, none, .after)
        #expect(new.marks.boxes.count == 10)
        #expect(new.marks.boxes.allSatisfy { $0.kind == .note && $0.sign == .changed })
    }

    @Test func fingersShowOnlyWhenTheyAreWhatChanged() throws {
        let (before, after) = try fingered()
        let ringing = edited(before, #"{"op": "ring_on", "from_bar": 2, "to_bar": 6}"#)
        #expect(
            TabStyle.standard.forChanges(
                showing: SongChanges(before: before, after: ringing, track: 0))
                == .standard.forChanges)
        #expect(
            TabStyle.standard.forChanges(
                showing: SongChanges(before: before, after: after, track: 0)
            )
            .showTabFingering)
        // With another change to the same note, both are marked.
        var both = after
        both.tracks[0].measures[1].voices[0].beats[0].notes[0].isAccent = true
        let boxes = markedWithFingers(before, both, .after).marks.boxes
        #expect(boxes.count { $0.kind == .finger } == 10 && boxes.count { $0.kind == .note } == 1)
    }

    @Test func aBarWithOnlyASettingChangedIsMarkedAtItsNumber() throws {
        var editor = NoteEditor(song: plain, track: 0)
        let place = TabCursor(bar: 2, tick: 0, string: 2, voice: 0, beat: 0)
        #expect(editor.setSectionName("Verse", at: place).changed)
        let shown = marked(plain, editor.song, .after)
        try #require(shown.marks.boxes.map(\.kind) == [.bar])
        let number = try #require(
            shown.layout.lines.flatMap(\.labels).first { $0.kind == .barNumber && $0.text == "3" })
        #expect(shown.marks.boxes[0].frame.contains(number.frame))
    }

    @Test func addedAndDeletedBarsAreMarkedWhereTheyAre() {
        var editor = NoteEditor(song: plain, track: 0)
        let place = TabCursor(bar: 1, tick: 0, string: 2, voice: 0, beat: 0)
        #expect(editor.insertBar(after: true, at: place).changed)
        let new = marked(plain, editor.song, .after)
        #expect(new.layout.lines.flatMap { $0.bars.map(\.index) } == [2])
        #expect(new.marks.boxes.map(\.kind) == [.bar] && new.marks.boxes.first?.sign == .added)
        #expect(marked(plain, editor.song, .before).layout.lines.isEmpty)
        let gone = marked(editor.song, plain, .before)
        #expect(gone.marks.boxes.map(\.sign) == [.removed])
    }

    /// The marks are told apart by shape and sign, so the key names only those that are there.
    @Test func theKeyNamesWhatIsThere() throws {
        let song = try load(Self.softSpot)
        let ringing = edited(song, #"{"op": "ring_on", "from_bar": 2, "to_bar": 6}"#)
        #expect(marked(song, ringing, .after).marks.key == [.rang, .rings])
        var after = plain
        after.tracks[0].measures[1].voices[0].beats[2] = beat(0)
        after.tracks[0].measures[2].voices[0].beats[2].notes.append(note(3, 2))
        after.tracks[0].measures[2].voices[0].beats[0].notes[0].value?.fret = 9
        #expect(marked(plain, after, .after).marks.key == [.changed, .added, .removed])
    }

    // MARK: Room for what went (S9.16, A)

    /// A box, and its + or − outside the corner.
    private func ink(_ box: ChangeMarks.Box) -> [CGRect] {
        // As they are drawn: a − is as thin as its line.
        let height: CGFloat = box.sign == .added ? 5 : 1.3
        let sign = CGRect(
            x: box.frame.maxX + 1.5, y: box.frame.minY - height / 2, width: 5, height: height)
        return box.sign == .changed ? [box.frame] : [box.frame, sign]
    }

    /// What stands in a removed number's place, or closer to it than a point: the numbers left in
    /// its bar, and the other boxes there with their signs. Its place is as wide as its box and
    /// the − beside it.
    private func collisions(_ shown: Marked) throws -> [String] {
        var found: [String] = []
        for ghost in shown.marks.ghosts {
            let box = try #require(
                shown.marks.boxes.first { $0.sign == .removed && $0.frame.contains(ghost.frame) })
            let place = ink(box).reduce(box.frame) { $0.union($1) }.insetBy(dx: -0.9, dy: 0)
            let name = "\(ghost.text) in bar \(box.bar + 1) at \(Int(ghost.frame.midX))"
            for note in try bar(box.bar, shown.layout).1.notes where note.frame.intersects(place) {
                found.append("\(name) meets the \(note.text) at \(Int(note.frame.midX))")
            }
            for other in shown.marks.boxes
            where other != box && ink(other).contains(where: { $0.intersects(place) }) {
                found.append("\(name) meets the box at \(Int(other.frame.midX))")
            }
        }
        return found
    }

    /// Eight quavers on the top string in bar 2, and nothing under them.
    private var quavers: Song {
        var song = plain
        song.tracks[0].measures[1].voices[0].beats = (0..<8).map { beat(1, note(1, 5 + $0)) }
        song.tracks[0].measures[1].voices[1].beats = [beat(-2)]
        return song
    }

    /// The case from Soft Spot: the note before it is held on in its place, and both its
    /// neighbours have a box of their own.
    @Test(arguments: [540, 230, 120] as [CGFloat])
    func aRemovedNoteHasAPlaceOfItsOwn(width: CGFloat) throws {
        var after = quavers
        after.tracks[0].measures[1].voices[0].beats = [
            beat(1, note(1, 5)), beat(1, note(1, 6)), beat(0, note(1, 7)), beat(1, note(1, 12)),
            beat(1, note(1, 10)), beat(1, note(1, 11)), beat(1, note(1, 12)),
        ]
        let shown = marked(quavers, after, .after, width: width)
        try #require(shown.marks.ghosts.map(\.text) == ["8"])
        try #require(shown.marks.boxes.map(\.sign).filter { $0 == .changed }.count == 2)
        #expect(try collisions(shown) == [])
        // Between its neighbours, on its string.
        let (line, bar) = try bar(1, shown.layout)
        let ghost = shown.marks.ghosts[0].frame
        #expect(abs(ghost.midY - line.stringYs[0]) < 0.01)
        #expect(bar.notes.filter { $0.frame.midX < ghost.midX }.map(\.text) == ["5", "6", "7"])
    }

    @Test func aNoteThatCameRightBeforeOneThatWentLeavesItRoom() throws {
        var after = quavers
        var came = beat(2, note(1, 3))
        came.isDotted = true
        after.tracks[0].measures[1].voices[0].beats[2...3] = [beat(2, note(1, 7)), came]
        let shown = marked(quavers, after, .after, width: 230)
        try #require(shown.marks.ghosts.map(\.text) == ["8"])
        try #require(shown.marks.boxes.contains { $0.sign == .added })
        #expect(try collisions(shown) == [])
    }

    @Test func notesRemovedAtOneMomentShareOnePlace() throws {
        var before = quavers
        before.tracks[0].measures[1].voices[0].beats[3].notes += [note(2, 10), note(4, 7)]
        var after = before
        after.tracks[0].measures[1].voices[0].beats[2...3] = [beat(0, note(1, 7))]
        let shown = marked(before, after, .after, width: 120)
        try #require(shown.marks.ghosts.map(\.text).sorted() == ["10", "7", "8"])
        #expect(Set(shown.marks.ghosts.map { ($0.frame.midX * 100).rounded() }).count == 1)
        #expect(try collisions(shown) == [])
    }

    /// Nothing else is struck there, or something is: the number stands where it stood.
    @Test func aRemovedNoteStandsWithWhatIsStillStruckThere() throws {
        var before = quavers
        before.tracks[0].measures[1].voices[0].beats[3].notes.append(note(3, 12))
        var after = before
        after.tracks[0].measures[1].voices[0].beats[3].notes.removeLast()
        let shown = marked(before, after, .after, width: 200)
        try #require(shown.marks.ghosts.map(\.text) == ["12"])
        let left = try #require(try bar(1, shown.layout).1.notes.first { $0.text == "8" })
        #expect(abs(shown.marks.ghosts[0].frame.midX - left.frame.midX) < 0.01)
        #expect(try collisions(shown) == [])

        after.tracks[0].measures[1].voices[0].beats[3] = beat(1)  // a rest is as good as nothing
        let rest = marked(before, after, .after, width: 200)
        try #require(rest.marks.ghosts.count == 2)
        #expect(try collisions(rest) == [])
    }

    @Test func aBarWithNothingLeftHasRoomForWhatWent() throws {
        var after = quavers
        after.tracks[0].measures[1].voices[0].beats = []
        after.tracks[0].measures[1].voices[1].beats = []
        let shown = marked(quavers, after, .after, width: 200)
        try #require(shown.marks.ghosts.count == 8)
        #expect(try collisions(shown) == [])
        let bar = try bar(1, shown.layout).1
        #expect(
            shown.marks.ghosts.allSatisfy {
                $0.frame.minX > bar.left && $0.frame.maxX < bar.right
            })
    }

    /// The bars this was noticed in: Sol's variation of bars 9–12.
    @Test(arguments: [540, 420, 700] as [CGFloat])
    func theVariationOfSoftSpotIsReadable(width: CGFloat) throws {
        let (before, after) = try variation()
        let shown = marked(before, after, .after, width: width)
        #expect(!shown.marks.ghosts.isEmpty)
        #expect(try collisions(shown) == [])
        #expect(
            shown.marks.ghosts.contains { ghost in
                ghost.text == "5"
                    && (try? bar(9, shown.layout).1).map {
                        $0.left < ghost.frame.minX && ghost.frame.maxX < $0.right
                    } == true
            }, "bar 10")
    }

    /// Only the numbers move apart: the rhythm is that of the song after Keep.
    @Test func theRoomChangesNothingButTheSpacing() throws {
        let (before, after) = try variation()
        let changes = SongChanges(before: before, after: after, track: 0)
        for look in RhythmStyle.allCases {
            func layout(_ side: ChangeMarks.Side) -> TabLayout {
                marked(before, after, side, width: 540, rhythm: look).layout
            }
            func plain(_ song: Song, _ side: ChangeMarks.Side) -> TabLayout {
                TabLayout(
                    song: song, track: 0, width: 540, style: .standard.forChanges, rhythm: look,
                    bars: changes.shownBars(side))
            }
            #expect(layout(.before) == plain(before, .before))
            let (with, without) = (layout(.after), plain(after, .after))
            func shape(_ layout: TabLayout) -> [String] {
                let rhythms = layout.lines.map(\.rhythm)
                let counts = [
                    rhythms.flatMap(\.stems).count, rhythms.flatMap(\.beams).count,
                    rhythms.flatMap(\.flags).count, rhythms.flatMap(\.dots).count,
                    rhythms.flatMap(\.rests).count, rhythms.flatMap(\.tuplets).count,
                ]
                return layout.lines.flatMap { line in
                    line.bars.map { "\($0.index) \($0.notes.map(\.text))" }
                } + ["\(counts)"]
            }
            #expect(shape(with) == shape(without))
        }
    }

    private func variation() throws -> (Song, Song) {
        let before = try load(Self.softSpot)
        let after = AssistantTools.run(
            "rewrite_bars", arguments: Self.variationOfSoftSpot, on: before, track: 0
        ).song
        try #require(after != before)
        return (before, after)
    }

    private static let variationOfSoftSpot = #"""
        {"bars": [
        {"bar": 9,
        "melody": "@1 1/2 rest {text \"Close, like speech\"}; @3 1/8 rest; @3.5 1/8 \#
        e3[hammer]=G4; @4 1/8 e5=A4; @4.5 1/8 e5=A4",
        "thumb": "@1 1/8 E3=G2 {chord G}; @1.5 1/8 G0=G3 E3[tie]=G2 {letRing}; @2 1/8 B0=B3 \#
        E3[tie]=G2; @2.5 1/8 D0=D3 E3[tie]=G2; @3 1/4 D0=D3; @4 1/4 G0=G3"},
        {"bar": 10,
        "melody": "@1 1/4 e5=A4; @2 1/8. e5=A4; @2.75 1/16 e5=A4; @3 1/4 e5=A4; @4 1/8 \#
        e5=A4; @4.5 1/8 e5=A4",
        "thumb": "@1 1/4 E3=G2 {chord Gadd9}; @2 1/8 D0=D3 E3[tie]=G2; @2.5 1/8 G0=G3 \#
        E3[tie]=G2; @3 1/4 E2=F#2 {chord Bm/F#}; @4 1/8 B0=B3 E2[tie]=F#2; @4.5 1/8 D0=D3 \#
        E2[tie]=F#2"},
        {"bar": 11,
        "melody": "@1 1/4 rest; @2 1/8 B3=D4; @2.5 1/8 B0=B3; @3 1/16 rest; @3.25 1/8 \#
        e3[hammer]=G4; @3.75 1/16 e5=A4; @4 1/8 e5[tie]=A4; @4.5 1/8 e5=A4",
        "thumb": "@1 1/8 E0=E2 {chord Em7}; @1.5 1/8 D0=D3 E0[tie]=E2 {letRing}; @2 1/8 \#
        A2=B2 E0[tie]=E2; @2.5 1/8 G0=G3 E0[tie]=E2 {letRing}; @3 1/4 D2=E3; @4 1/4 G0=G3"},
        {"bar": 12,
        "melody": "@1 1/8 e5=A4; @1.5 1/8 e5=A4; @2 1/8 e5[tie]=A4; @2.5 1/8 e5=A4; @3 1/8 \#
        e5=A4; @3.5 1/8 e3=G4; @4 1/4 e3[vibrato]=G4",
        "thumb": "@1 1/4 E0=E2 {chord Em11}; @2 1/8 D0=D3 E0[tie]=E2 {letRing}; @2.5 1/8 \#
        G0=G3 E0[tie]=E2 {letRing}; @3 1/8 A2=B2; @3.5 1/8 G0=G3 {letRing}; @4 1/4 B0=B3 \#
        D0=D3"}
        ]}
        """#

    // MARK: Pictures

    /// A bit of everything, in five bars.
    private func mixed() -> (Song, Song) {
        var after = plain
        after.tracks[0].measures[0].voices[1].beats = [beat(-2, note(5, 3))]
        after.tracks[0].measures[1].voices[0].beats[1].notes[0].value?.fret = 11
        after.tracks[0].measures[1].voices[0].beats[3] = beat(0)
        after.tracks[0].measures[1].voices[0].beats[0].notes.append(note(3, 2))
        after.tracks[0].measures[2].voices[0].beats[1].text = "(T)"
        after.tracks[0].measures[2].voices[0].beats[3].text = "(T)"
        after.tracks[0].measures[2].voices[1].beats = [beat(0, note(5, 3)), beat(0), beat(-1)]
        return (plain, after)
    }

    @Test(arguments: [false, true])
    func snapshot(dark: Bool) throws {
        let (before, after) = mixed()
        let shown = marked(before, after, .after, width: 480)
        let image = try #require(
            TabImage.render(
                shown.layout, colors: dark ? .dark : .light,
                background: dark ? TabColors.darkBackground : TabColors.lightBackground,
                marks: shown.marks, markColors: dark ? .dark : .light))
        try Snapshot.check(image, named: "changes" + (dark ? "-dark" : ""))
    }

    @Test(arguments: [false, true])
    func fingersSnapshot(dark: Bool) throws {
        let (before, after) = try fingered()
        let shown = markedWithFingers(before, after, .after, width: 480)
        let image = try #require(
            TabImage.render(
                shown.layout, colors: dark ? .dark : .light,
                background: dark ? TabColors.darkBackground : TabColors.lightBackground,
                marks: shown.marks, markColors: dark ? .dark : .light))
        try Snapshot.check(image, named: "changes-fingers" + (dark ? "-dark" : ""))
    }
}
