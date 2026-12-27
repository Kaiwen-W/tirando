import Foundation
import Testing

@testable import TabKit

/// Simpler bars worked out by the app, for models on this Mac (S9.13): the user heard that Qwen4
/// held the first note of a slide or a pull-off and left out the note it leads to.
@Suite struct AssistantSimplerTests {
    private static let songs = ["soft-spot", "no-punctuation"]

    private func example(_ name: String) throws -> Song {
        try GP5.read(Array(RepoFiles.data("gp5-examples/\(name).gp5")))
    }

    /// The two bars of plan §1. The text above a rest and the chord names stay.
    @Test func slidesAndPullOffsStayWhole() throws {
        let soft = try #require(SimplerBars.bar(16, of: example("soft-spot"), track: 0))
        #expect(
            soft.melody
                == #"1/4 rest {text "Slide into the high note"}; 1/16 e8[legatoSlide]; "#
                + "1/8. e10; 1/4 B10; 1/4 B8")
        #expect(soft.thumb == "1/4 A10 {chord G}; 1/4 G7 A10[tie]; 1/4 D0; 1/4 G7 D0[tie]")
        let other = try #require(SimplerBars.bar(3, of: example("no-punctuation"), track: 0))
        #expect(
            other.melody
                == "1/4 B0 {chord Em7}; 1/8 B5[hammer]; 1/8 B3; 1/8 e3[hammer] {chord D9}; "
                + "1/8 e2; 1/4 B1")
        #expect(other.thumb == "1/4 D5 E0; 1/4 G4 D5; 1/4 B1 G2 D0 {brushDown}; 1/4 G2 D0")
    }

    /// Whatever bar it is asked for: the tool takes it, it has fewer notes, none of them new, and
    /// chord names, texts and hits are all there.
    @Test(arguments: songs) func everyBarItWorksOutCanBeUsed(name: String) throws {
        let song = try example(name)
        var count = 0
        for bar in song.measureHeaders.indices {
            guard let simpler = SimplerBars.bar(bar, of: song, track: 0) else { continue }
            count += 1
            let after = try BarText.rewrite([simpler], in: song, track: 0)
            #expect(after.lost.isEmpty, "bar \(bar + 1): \(after.lost)")
            #expect(
                AssistantTools.problem(with: after.song, madeFrom: song, track: 0) == nil,
                "bar \(bar + 1)")
            let (old, new) = (struck(song, bar), struck(after.song, bar))
            #expect(new.count < old.count && new.isSubset(of: old), "bar \(bar + 1)")
            #expect(words(song, bar) == words(after.song, bar), "bar \(bar + 1)")
            #expect(cutShort(song, after.song, bar).isEmpty, "bar \(bar + 1)")
        }
        #expect(count > song.measureHeaders.count / 2, "\(count) bars")
    }

    /// "0 2.5 B3": voice, place and note of all that is played, not held.
    private func struck(_ song: Song, _ bar: Int) -> Set<String> {
        beats(song, bar) { beat in
            beat.notes.filter { !$0.isHeld }.map(\.name)
        }
    }

    /// Notes that led into another in the old bar, and are in the new one without it.
    private func cutShort(_ old: Song, _ new: Song, _ bar: Int) -> [String] {
        let left = struck(new, bar)
        let track = old.tracks[0]
        var found: [String] = []
        for (voice, content) in track.measures[bar].voices.enumerated() {
            var place = 0
            var joined: [(string: Int, name: String)] = []
            for (beat, frets) in zip(content.beats, track.resolvedFrets()[bar][voice])
            where beat.status != 0 {
                let notes = WrittenBeat(beat, frets: frets, in: track).notes
                for note in notes where !note.isHeld {
                    for from in joined where from.string == note.string {
                        if left.contains(from.name),
                            !left.contains("\(voice) \(place) \(note.name)")
                        {
                            found.append(from.name)
                        }
                    }
                }
                joined = notes.filter {
                    !$0.marks.isDisjoint(with: [.hammer, .legatoSlide, .shiftSlide])
                }.map { ($0.string, "\(voice) \(place) \($0.name)") }
                place += BarCheck.units(beat)
            }
        }
        return found
    }

    private func words(_ song: Song, _ bar: Int) -> Set<String> {
        beats(song, bar) { beat in
            [beat.chord, beat.text].compactMap(\.self) + beat.hits.map(\.rawValue)
        }
    }

    private func beats(
        _ song: Song, _ bar: Int, _ what: (WrittenBeat) -> [String]
    ) -> Set<String> {
        let track = song.tracks[0]
        let frets = track.resolvedFrets()[bar]
        var found: Set<String> = []
        for (voice, content) in track.measures[bar].voices.enumerated() {
            var place = 0
            for (beat, frets) in zip(content.beats, frets[voice]) where beat.status != 0 {
                for word in what(WrittenBeat(beat, frets: frets, in: track)) {
                    found.insert("\(voice) \(place) \(word)")
                }
                place += BarCheck.units(beat)
            }
        }
        return found
    }

    /// A whole song is too much to copy: then it is told how instead.
    @Test func manyBarsGetTheRecipe() throws {
        let song = try example("soft-spot")
        let some = SimplerBars.text(for: 0..<SimplerBars.most, in: song, track: 0)
        #expect(some.contains("\"bar\": 2") && !some.contains("at most four notes"))
        let all = SimplerBars.text(for: song.measureHeaders.indices, in: song, track: 0)
        #expect(all.contains("at most four notes") && !all.contains("\"bar\": 2"))
    }
}
