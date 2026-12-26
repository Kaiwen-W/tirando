import Foundation

/// The two things the assistant can do to a copy of the song (S9.2): `edit_song`, a list of
/// commands, and `rewrite_bars`. Neither touches the song it is given, nor any file.
public enum AssistantTools {
    public struct Answer: Equatable, Sendable {
        /// The copy as it is now.
        public var song: Song
        /// What the assistant is told: what was done or refused, then the changed bars.
        public var text: String
        /// Bars that got a whole fingering, by index.
        var fingered: Set<Int> = []
    }

    private static let mostCommands = 500
    /// How many changed bars are sent back: all of a long song would cost more than it tells.
    private static let mostBars = 8

    private struct Commands: Decodable { var commands: [AssistantCommand] }
    private struct Rewrites: Decodable { var bars: [BarRewrite] }

    /// `arguments` is JSON, as the model wrote it.
    public static func run(
        _ name: String, arguments: String, on song: Song, track: Int
    ) -> Answer {
        do throws(AssistantRefusal) {
            guard BarText.isGuitar(track, in: song) else {
                throw AssistantRefusal("only a six-string guitar track can be changed")
            }
            switch name {
            case "edit_song":
                let commands = try read(Commands.self, from: arguments).commands
                guard commands.count <= mostCommands else {
                    throw AssistantRefusal(
                        "\(commands.count) commands are too many: at most \(mostCommands) in one "
                            + "call. One command can cover many bars.")
                }
                var runner = AssistantCommandRunner(song: song, track: track)
                var lines: [String] = []
                var lost: [String] = []
                var known = song
                for (index, command) in commands.enumerated() {
                    // Words that a new text replaces didn't go with a note.
                    let isLyrics = command.op == "set_lyrics"
                    if isLyrics { lost += lostWords(from: known, to: runner.editor.song, track) }
                    lines.append("\(index + 1). \(runner.run(command))")
                    if isLyrics { known = runner.editor.song }
                }
                let after = runner.editor.song
                lost += lostWords(from: known, to: after, track)
                lines += capped(lost)
                lines += capped(
                    fingerProblems(in: after, track: track, bars: runner.fingered)
                        .map { "NOT RIGHT YET: \($0)." })
                var answer = answer(lines, after, from: song, track: track)
                answer.fingered = runner.fingered
                return answer
            case "rewrite_bars":
                let bars = try read(Rewrites.self, from: arguments).bars
                let result = try BarText.rewrite(bars, in: song, track: track)
                return answer(result.lost, result.song, from: song, track: track)
            default: throw AssistantRefusal("there is no tool called \(name)")
            }
        } catch { return Answer(song: song, text: "REFUSED, nothing changed: \(error)") }
    }

    /// Why an edited copy can't be offered to the player; nil when it can. A bar has to be full
    /// (or be as it was), nothing may have changed that no command changes (S9.9), and the file
    /// has to come back equal.
    public static func problem(
        with after: Song, madeFrom before: Song, track: Int
    ) -> String? {
        guard before.tracks.indices.contains(track), after.tracks.count == before.tracks.count
        else { return "The track isn't there." }
        guard hasOnlyWhatCommandsChange(after, from: before, track: track) else {
            return "Something changed that has to stay as it is."
        }
        let unfilled = unfilledBars(after, from: before, track: track)
        guard unfilled.isEmpty else { return unfilled.joined(separator: " ") }
        guard let bytes = try? GP5.write(after), (try? GP5.read(bytes)) == after else {
            return "The edited song can't be saved as a GP5 file."
        }
        return nil
    }

    /// The commands can reach the bars, the tempo, the directions, the lyrics, and this track's
    /// notes, capo and tuning. Of the other tracks only whole bars may come and go.
    private static func hasOnlyWhatCommandsChange(
        _ after: Song, from before: Song, track: Int
    ) -> Bool {
        var rest = after
        (rest.header.lyrics, rest.header.directions) = (
            before.header.lyrics, before.header.directions
        )
        (rest.header.tempo, rest.header.key) = (before.header.tempo, before.header.key)
        rest.measureHeaders = before.measureHeaders
        rest.tracks[track].tuning = before.tracks[track].tuning
        rest.tracks[track].capo = before.tracks[track].capo
        for index in rest.tracks.indices {
            rest.tracks[index].measures = before.tracks[index].measures
        }
        guard rest == before,
            after.header.tempo == before.header.tempo || (20...400).contains(after.header.tempo),
            after.header.directions.count == before.header.directions.count
        else { return false }
        return after.tracks.indices.allSatisfy { index in
            index == track
                || isKept(playedBars(after.tracks[index]), of: playedBars(before.tracks[index]))
        }
    }

    /// What each bar with notes plays. A held note that is played when a bar goes in before it
    /// has the same fret.
    private static func playedBars(_ track: Track) -> [[[Int]]] {
        zip(track.measures, track.resolvedFrets()).compactMap { measure, frets in
            let notes = zip(measure.voices, frets).enumerated().flatMap { voice, content in
                zip(content.0.beats, content.1).enumerated().flatMap { index, beat in
                    zip(beat.0.notes, beat.1).map { [voice, index, $0.string, $1] }
                }
            }
            return notes.isEmpty ? nil : notes
        }
    }

    /// The bars that are left are the old ones, in their order.
    private static func isKept(_ bars: [[[Int]]], of old: [[[Int]]]) -> Bool {
        var left = old[...]
        return bars.allSatisfy { bar in
            guard let index = left.firstIndex(of: bar) else { return false }
            left = left[(index + 1)...]
            return true
        }
    }

    // MARK: The answer

    private static func answer(
        _ lines: [String], _ after: Song, from before: Song, track: Int
    ) -> Answer {
        guard after != before else {
            let nothing = "NOTHING CHANGED: the song is exactly as it was before this call."
            return Answer(song: before, text: (lines + [nothing]).joined(separator: "\n"))
        }
        let (old, new) = (before.tracks[track].measures, after.tracks[track].measures)
        var changed = new.indices.filter { !old.indices.contains($0) || old[$0] != new[$0] }
        var lines = lines + unfilledBars(after, from: before, track: track)
        if before.measureHeaders != after.measureHeaders || before.header != after.header
            || before.tracks[track].tuning != after.tracks[track].tuning
            || before.tracks[track].capo != after.tracks[track].capo
        {
            // Not only notes: a bar that only moved hasn't changed, one with a new sign has.
            let changes = SongChanges(before: before, after: after, track: track)
            changed = changes.bars.compactMap(\.after)
            lines += capped(changes.settings)
            let count = (old: old.count, new: new.count)
            let deleted = changes.bars.filter { $0.after == nil }.compactMap(\.before)
            if !deleted.isEmpty { lines.append(SongChanges.barList(deleted) + " deleted") }
            if count.old != count.new || changes.bars.contains(where: { $0.before != $0.after }) {
                lines.append(
                    "The song has \(count.new) \(count.new == 1 ? "bar" : "bars") now; "
                        + "the numbers below are the new ones.")
            }
        }
        lines += changed.prefix(mostBars).map {
            SongText.bars(($0 + 1)...($0 + 1), of: after, track: track)
        }
        let more = changed.dropFirst(mostBars)
        if !more.isEmpty {
            lines.append(
                "\(more.count) more \(more.count == 1 ? "bar" : "bars") changed: "
                    + "\(ranges(Array(more)))")
        }
        return Answer(song: after, text: lines.joined(separator: "\n"))
    }

    private static func unfilledBars(_ after: Song, from before: Song, track: Int) -> [String] {
        let old = BarCheck(song: before, track: track).problems
        let new = BarCheck(song: after, track: track).problems
        guard !new.isEmpty else { return [] }
        // Where each bar was, when some were added or deleted.
        var places: [Int: Int]?
        if before.measureHeaders.count != after.measureHeaders.count, !old.isEmpty {
            let pairs = BarMatching.pairs(
                SongChanges.Reading(before, track: track), SongChanges.Reading(after, track: track))
            places = Dictionary(
                uniqueKeysWithValues: pairs.compactMap { pair in
                    guard let from = pair.before, let to = pair.after else { return nil }
                    return (to, from)
                })
        }
        let lines = new.sorted { $0.key < $1.key }.flatMap { bar, problems in
            let was = (places.map { $0[bar] } ?? bar).flatMap { old[$0] } ?? []
            return problems.filter { problem in
                !was.contains { $0.voice == problem.voice && $0.text == problem.text }
            }.map { "NOT RIGHT YET: bar \(bar + 1) \(BarText.voices[$0.voice]): \($0.text)." }
        }
        return capped(lines)
    }

    private static let mostLines = 24

    /// A whole song's worth would cost more than it tells.
    private static func capped(_ lines: [String]) -> [String] {
        let more = lines.count - mostLines
        return lines.prefix(mostLines) + (more > 0 ? ["… and \(more) more like these"] : [])
    }

    /// A word goes when its note does. The words are in the song's lyrics, not in its bars.
    private static func lostWords(
        from before: Song, to after: Song, _ track: Int
    ) -> [String] {
        guard before != after else { return [] }
        let old = before.lyricWords(track: track)
        let new = after.lyricWords(track: track).map(\.text)
        return new.difference(from: old.map(\.text)).removals.compactMap { change in
            guard case .remove(let offset, let word, _) = change else { return nil }
            let note = old[offset].note
            let signature = before.timeSignature(ofBar: note.bar)
            let place = WrittenBeat.place(note.tick * BarCheck.parts, in: signature)
            return "bar \(note.bar + 1) beat \(place): the word “\(word)” went with its note"
        }
    }

    /// "bar 7", "bars 7, 20, 33–35", from indexes.
    static func barList(_ bars: [Int]) -> String {
        (bars.count == 1 ? "bar " : "bars ") + ranges(bars)
    }

    static func ranges(_ bars: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for bar in bars {
            if let last = runs.last, last.upperBound == bar - 1 {
                runs[runs.count - 1] = last.lowerBound...bar
            } else {
                runs.append(bar...bar)
            }
        }
        return runs.map { run in
            run.count == 1 ? "\(run.lowerBound + 1)" : "\(run.lowerBound + 1)–\(run.upperBound + 1)"
        }.joined(separator: ", ")
    }

    // MARK: Reading the call

    private static func read<Value: Decodable>(
        _ type: Value.Type, from arguments: String
    ) throws(AssistantRefusal) -> Value {
        do {
            return try JSONDecoder().decode(type, from: Data(arguments.utf8))
        } catch let error as DecodingError {
            throw AssistantRefusal(message(for: error))
        } catch { throw AssistantRefusal("the arguments can't be read as JSON") }
    }

    private static func message(for error: DecodingError) -> String {
        func place(_ path: [any CodingKey]) -> String {
            path.map { $0.intValue.map { "\($0 + 1)" } ?? $0.stringValue }.joined(separator: " ")
        }
        switch error {
        case .keyNotFound(let key, let context):
            let name = place(context.codingPath)
            return "\(key.stringValue) is missing" + (name.isEmpty ? "" : " in \(name)")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "\(place(context.codingPath)) has the wrong kind of value"
        default: return "the arguments can't be read as JSON"
        }
    }
}
