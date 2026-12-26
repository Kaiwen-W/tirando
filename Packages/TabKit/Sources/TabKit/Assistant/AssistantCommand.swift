/// One line of what the assistant asks `edit_song` to do (S9.2, S9.9), as the tool's JSON gives it.
/// Its words are checked when it runs: some local models ignore the list of those allowed.
struct AssistantCommand: Decodable, Equatable {
    var op: String
    /// 1 is the first bar.
    var fromBar: Int
    /// nil: only `fromBar`.
    var toBar: Int?
    /// Places in the bar, in beats of the time signature from 1.
    var beats: [Double]?
    var voice: String?
    var string: String?
    var fret: Int?
    var length: String?
    var mark: String?
    /// "3/4", "Em7", "mf": what the command sets.
    var value: Value?

    /// A text, though models write a number where it looks like one.
    struct Value: Decodable, Equatable {
        var text: String

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            text =
                if let number = try? container.decode(Double.self) {
                    AssistantCommandRunner.number(number)
                } else { try container.decode(String.self) }
        }
    }

    enum CodingKeys: String, CodingKey {
        case op, beats, voice, string, fret, length, mark, value
        case fromBar = "from_bar"
        case toBar = "to_bar"
    }

    /// All there are, as the tool lists them.
    static let names = [
        "set_note", "remove_note", "hold_note", "set_length", "make_rest", "delete_beat",
        "insert_rest", "ring_on", "add_mark", "remove_mark", "set_loudness", "set_finger",
        "set_fingering", "set_chord", "set_lyrics", "set_section", "set_tempo",
        "set_time_signature", "set_key", "set_feel", "insert_bars", "delete_bars", "copy_bars",
        "set_capo", "set_tuning",
    ]
}

/// Runs commands one after the other on a copy of the song, through the editor and so by its
/// rules. What can't be done is refused with a reason, place by place, and the rest goes on.
struct AssistantCommandRunner {
    /// How a command went, to be told to the assistant.
    struct Tally {
        var done = 0
        var alreadySo = 0
        var refused: [String] = []
        var remarks: [String] = []

        /// "3 done; refused: bar 7 beat 4: …".
        func text(isRingOn: Bool) -> String {
            var parts: [String] = []
            if isRingOn, refused.isEmpty {
                parts.append(
                    done == 0
                        ? "no note can ring any longer"
                        : done == 1 ? "1 note rings longer" : "\(done) notes ring longer")
            } else if done > 0 || (alreadySo == 0 && refused.isEmpty) {
                parts.append("\(done) done")
            }
            if alreadySo > 0 { parts.append("\(alreadySo) already so") }
            parts += remarks
            if !refused.isEmpty {
                let more = refused.count - Self.most
                parts.append(
                    "refused: " + refused.prefix(Self.most).joined(separator: " | ")
                        + (more > 0 ? " | and \(more) more" : ""))
            }
            return parts.joined(separator: "; ")
        }

        private static let most = 12
    }

    var editor: NoteEditor
    /// Bars that `set_fingering` did.
    private(set) var fingered: Set<Int> = []

    init(song: Song, track: Int) { editor = NoteEditor(song: song, track: track) }

    var barCount: Int { editor.song.tracks[editor.track].measures.count }

    mutating func run(_ command: AssistantCommand) -> String {
        var tally = Tally()
        do { try run(command, &tally) } catch { tally.refused = ["\(error)"] }
        return "\(command.op): " + tally.text(isRingOn: command.op == "ring_on")
    }

    /// Throws what refuses the whole command, before anything is changed.
    private mutating func run(
        _ command: AssistantCommand, _ tally: inout Tally
    ) throws(AssistantRefusal) {
        if let setting = try AssistantSetting(command) {
            let before = editor
            do throws(AssistantRefusal) {
                try run(setting, command, &tally)
            } catch {
                editor = before
                throw error
            }
            if before.song == editor.song { tally.alreadySo += 1 } else { tally.done += 1 }
            return
        }
        let bars = try bars(of: command)
        let work = try Work(command)
        if case .ringOn = work.action {
            for bar in bars {
                for voice in work.voice.map({ [$0] }) ?? (work.string == nil ? [1] : [0, 1]) {
                    tally.done += RingOn.apply(
                        string: work.string, bar: bar, voice: voice, on: &editor)
                }
            }
            return
        }
        if case .fingering(let text) = work.action {
            let parts = editor.fingeringForms(inBars: bars, voice: work.voice)
            let forms = parts.map { "bar \($0.bar + 1): \($0.form)" }.joined(separator: " | ")
            guard !text.trimmed.isEmpty else {
                guard let first = parts.first else {
                    tally.remarks.append("there are no fretted notes")
                    return
                }
                // Written out, as weaker models copy what they are shown.
                let voice = command.voice.map { "\"\($0)\"" } ?? "null"
                tally.remarks.append(
                    "fill in a finger (1 2 3 4) for every ?, one command for each bar, like "
                        + "{\"op\": \"set_fingering\", \"from_bar\": \(first.bar + 1), "
                        + "\"to_bar\": \(first.bar + 1), \"voice\": \(voice), "
                        + "\"value\": \"\(first.form)\"}. Of fingers held together, 1 and 2, 2 and 3 "
                        + "or 3 and 4 reach 2 frets apart, 1 and 3 or 2 and 4 reach 3, 1 and 4 "
                        + "reach 4, and a higher finger is never on a lower fret. \(forms)")
                return
            }
            let fingering: WrittenFingering
            do { fingering = try WrittenFingering(text) } catch {
                throw forms.isEmpty
                    ? error : AssistantRefusal("\(error); fill in every ?: \(forms)")
            }
            for bar in bars {
                let before = editor.song
                if let problem = editor.set(fingering, inBar: bar, voice: work.voice) {
                    tally.refused.append("bar \(bar + 1) \(problem)")
                    continue
                }
                fingered.insert(bar)
                if before == editor.song { tally.alreadySo += 1 } else { tally.done += 1 }
            }
            return
        }
        if case .loudness(let loudness) = work.action, command.beats?.isEmpty != false {
            return try set(loudness, work, inBars: bars, &tally)
        }
        var places = Array(Set(command.beats ?? [])).sorted()
        if case .chord(let name) = work.action {
            if let list = try WrittenChords(reading: name) {
                return try set(list, work, inBars: bars, &tally)
            }
            // A name without a beat is for the start of the bar.
            if places.isEmpty, !name.isEmpty { places = [1] }
        }
        guard !places.isEmpty else { throw AssistantRefusal("say which beats") }
        let wanted = try fitting(places, in: bars, &tally)
        for bar in bars { run(work, inBar: bar, at: wanted[bar] ?? [], &tally) }
    }

    private mutating func set(
        _ list: WrittenChords, _ work: Work, inBars bars: ClosedRange<Int>, _ tally: inout Tally
    ) throws(AssistantRefusal) {
        if let outside = list.items.first(where: { !bars.contains($0.bar) }) {
            throw AssistantRefusal("bar \(outside.bar + 1) isn't in from_bar to to_bar")
        }
        for item in list.items {
            var one = work
            one.action = .chord(item.name)
            do throws(AssistantRefusal) {
                _ = try fitting([item.place], in: item.bar...item.bar, &tally)
                run(one, inBar: item.bar, at: [item.place], &tally)
            } catch { tally.refused.append("\(error)") }
        }
    }

    /// The bars a command names, from 0.
    func bars(of command: AssistantCommand) throws(AssistantRefusal) -> ClosedRange<Int> {
        let last = command.toBar ?? command.fromBar
        for bar in [command.fromBar, last] where bar < 1 || bar > barCount {
            throw AssistantRefusal("there is no bar \(bar): the song has bars 1 to \(barCount)")
        }
        guard last >= command.fromBar else {
            throw AssistantRefusal("to_bar \(last) comes before from_bar \(command.fromBar)")
        }
        return (command.fromBar - 1)...(last - 1)
    }

    /// The places each bar has. A bar in 2/4 has no beat 4, which is fine unless none has one.
    private func fitting(
        _ places: [Double], in bars: ClosedRange<Int>, _ tally: inout Tally
    ) throws(AssistantRefusal) -> [Int: [Double]] {
        var result: [Int: [Double]] = [:]
        for place in places {
            let has = bars.filter { bar in
                let end = Double(editor.song.timeSignature(ofBar: bar).numerator) + 1
                // A bar that is too long, after a change of its time signature, has more.
                return place >= 1
                    && (place < end
                        || [0, 1].contains {
                            index(ofBeatAt: place, inBar: bar, voice: $0) != nil
                        })
            }
            guard !has.isEmpty else {
                let range =
                    bars.count == 1
                    ? "bar \(bars.lowerBound + 1)"
                    : "bars \(bars.lowerBound + 1)–\(bars.upperBound + 1)"
                throw AssistantRefusal("there is no beat \(Self.number(place)) in \(range)")
            }
            for bar in has { result[bar, default: []].append(place) }
            let without = bars.filter { !has.contains($0) }
            if !without.isEmpty {
                tally.remarks.append(
                    "beat \(Self.number(place)) isn't in \(AssistantTools.barList(without))")
            }
        }
        return result
    }

    static func number(_ place: Double) -> String {
        guard abs(place) < 1e6 else { return "\(place)" }
        let rounded = (place * 1000).rounded() / 1000
        return rounded == rounded.rounded() ? "\(Int(rounded))" : "\(rounded)"
    }

    // MARK: One bar

    private mutating func run(
        _ work: Work, inBar bar: Int, at places: [Double], _ tally: inout Tally
    ) {
        func refuse(_ place: Double, _ error: AssistantRefusal) {
            tally.refused.append("bar \(bar + 1) beat \(Self.number(place)): \(error)")
        }
        func count(_ before: Song, _ after: Song) {
            if before == after { tally.alreadySo += 1 } else { tally.done += 1 }
        }
        guard work.action.movesBeats else {
            for place in places {
                let before = editor
                do {
                    let old = chordName(inBar: bar, at: place)
                    try run(work, inBar: bar, at: place)
                    count(before.song, editor.song)
                    if case .chord(let name) = work.action, !name.isEmpty, let old, old != name {
                        tally.remarks.append(
                            "bar \(bar + 1) beat \(Self.number(place)) already had the name "
                                + "“\(old)”, which is gone now")
                    }
                } catch {
                    // It may have been half done.
                    editor = before
                    refuse(place, error)
                }
            }
            return
        }
        // They mean the bar as it was before the command, so the beats are found first. Those
        // that add or take away beats go from the last to the first, to keep the numbers right.
        var found: [(place: Double, beat: NoteEditor.BeatPlace)] = []
        for place in places {
            do {
                let beat = try self.beat(for: work, inBar: bar, at: place)
                if !found.contains(where: {
                    $0.beat.index == beat.index && $0.beat.voice == beat.voice
                }) {
                    found.append((place, beat))
                }
            } catch { refuse(place, error) }
        }
        for (place, beat) in found.reversed() {
            let before = editor
            do {
                if let remark = try move(work.action, beat) {
                    tally.remarks.append(
                        "bar \(bar + 1) beat \(Self.number(place)): \(remark) went with it")
                }
                count(before.song, editor.song)
            } catch {
                editor = before
                refuse(place, error)
            }
        }
    }

    // MARK: Finding beats

    /// Rounded places count: a triplet's second quaver is written 1.333.
    private static let tolerance = 0.01

    private func index(ofBeatAt place: Double, inBar bar: Int, voice: Int) -> Int? {
        let unit = Double(editor.song.timeSignature(ofBar: bar).beatTicks * BarCheck.parts)
        var start = 0
        for (index, beat) in editor.beats(inBar: bar, voice: voice).enumerated()
        where beat.status != 0 {
            if abs(Double(start) / unit + 1 - place) < Self.tolerance { return index }
            start += BarCheck.units(beat)
        }
        return nil
    }

    /// The beat a command is about. Without a voice it is in the only voice it can be in.
    private func beat(
        for work: Work, inBar bar: Int, at place: Double
    ) throws(AssistantRefusal) -> NoteEditor.BeatPlace {
        var found = (work.voice.map { [$0] } ?? [0, 1]).compactMap { voice in
            index(ofBeatAt: place, inBar: bar, voice: voice).map {
                NoteEditor.BeatPlace(bar: bar, voice: voice, index: $0)
            }
        }
        if found.count > 1, let string = work.string {
            let suiting = found.filter { beat in
                let has = editor.beats(inBar: bar, voice: beat.voice)[beat.index].notes
                    .contains { $0.string == string }
                guard case .hold = work.action, !has else { return has }
                return editor.refusal(of: .tie, at: editor.cursor(at: beat, string: string)) == nil
            }
            if !suiting.isEmpty { found = suiting }
        }
        guard let first = found.first else {
            let voice = work.voice.map { " in the \(BarText.voices[$0])" } ?? ""
            throw AssistantRefusal("no beat starts here\(voice)")
        }
        guard found.count == 1 else {
            throw AssistantRefusal("both voices have a beat here: say which voice")
        }
        return first
    }

    // MARK: Doing it

    /// Commands that leave every beat where it is.
    private mutating func run(
        _ work: Work, inBar bar: Int, at place: Double
    ) throws(AssistantRefusal) {
        switch work.action {
        case .hit(let hit, let isOn): try set(hit, isOn, work, inBar: bar, at: place)
        case .mark(let mark, let size):
            try editor.set(
                mark, true, size: size, string: work.string,
                at: beat(for: work, inBar: bar, at: place))
        case .markOff(let mark):
            try editor.set(
                mark, false, string: work.string, at: beat(for: work, inBar: bar, at: place))
        case .loudness(let loudness):
            try set(loudness, work, inBar: bar, at: place)
        case .finger(let finger):
            let beat = try beat(for: work, inBar: bar, at: place)
            try editor.set(finger, string: work.string, at: beat)
            if finger?.hand == .left,
                let problem = editor.fretting(problemAt: beat, string: work.string)
            {
                throw AssistantRefusal(problem)
            }
        case .chord(let name):
            let cursor =
                start(of: work, inBar: bar, at: place).map { editor.cursor(at: $0, string: 1) }
                ?? TabCursor(
                    bar: bar, tick: tick(place, inBar: bar), string: 1, voice: work.voice ?? 1,
                    beat: nil)
            // Nothing to take away where nothing starts.
            if name.isEmpty, cursor.beat == nil { return }
            try check(editor.setChordName(name, at: cursor))
        case .hold(let string):
            try editor.hold(string, at: beat(for: work, inBar: bar, at: place))
        case .setNote(let string, let fret):
            let cursor = try cursor(for: work, string: string, inBar: bar, at: place)
            guard fret >= 0 else { throw AssistantRefusal("there is no fret \(fret)") }
            try check(editor.apply(fret: fret, at: cursor))
        case .removeNote(let string):
            let beat = try beat(for: work, inBar: bar, at: place)
            try check(editor.deleteNote(at: editor.cursor(at: beat, string: string)))
        case .makeRest:
            let beat = try beat(for: work, inBar: bar, at: place)
            guard editor.beats(inBar: bar, voice: beat.voice)[beat.index].status != 2 else {
                return
            }
            try check(editor.makeRest(at: editor.cursor(at: beat, string: 1)))
        case .setLength, .deleteBeat, .insertRest, .ringOn, .fingering: break
        }
    }

    /// Either voice may have it.
    private func chordName(inBar bar: Int, at place: Double) -> String? {
        [0, 1].lazy.compactMap { voice in
            index(ofBeatAt: place, inBar: bar, voice: voice)
                .flatMap { editor.beats(inBar: bar, voice: voice)[$0].chordName }
        }.first
    }

    /// Commands after which later beats start elsewhere. Returns what went with a beat.
    private mutating func move(
        _ action: Work.Action, _ place: NoteEditor.BeatPlace
    ) throws(AssistantRefusal) -> String? {
        let cursor = editor.cursor(at: place, string: 1)
        let beat = editor.beats(inBar: place.bar, voice: place.voice)[place.index]
        switch action {
        case .setLength(let length):
            guard WrittenBeat.Length(beat) != length else { return nil }
            var wanted = beat
            length.store(in: &wanted)
            if beat.duration != wanted.duration {
                try check(editor.setLength(wanted.duration, at: cursor))
            }
            if beat.isDotted != wanted.isDotted { try check(editor.toggleDot(at: cursor)) }
            if beat.tuplet != wanted.tuplet {
                try check(editor.setTuplet(wanted.tuplet, at: cursor))
            }
        case .insertRest: try check(editor.insertBeat(at: cursor))
        case .deleteBeat:
            guard beat.mixTableChange == nil else {
                throw AssistantRefusal(
                    "the tempo or the sound changes on this beat, so it has to stay")
            }
            try check(editor.deleteBeat(at: cursor))
            let things =
                [
                    beat.chordName.map { "the chord name “\($0)”" },
                    beat.textBesideHits.flatMap {
                        $0.trimmed == beat.chordName ? nil : "the text “\($0)”"
                    },
                ].compactMap { $0 } + beat.hits.map { "the \($0.title.lowercased())" }
            return things.isEmpty ? nil : things.joined(separator: " and ")
        default: break
        }
        return nil
    }

    func check(_ outcome: EditOutcome) throws(AssistantRefusal) {
        if !outcome.changed, let message = outcome.message { throw AssistantRefusal(message) }
    }

    /// Where a new note goes: on a beat, or in a place of its voice that is still free.
    private func cursor(
        for work: Work, string: Int, inBar bar: Int, at place: Double
    ) throws(AssistantRefusal) -> TabCursor {
        if let voice = work.voice, index(ofBeatAt: place, inBar: bar, voice: voice) == nil {
            return TabCursor(
                bar: bar, tick: tick(place, inBar: bar), string: string, voice: voice, beat: nil)
        }
        return editor.cursor(at: try beat(for: work, inBar: bar, at: place), string: string)
    }

    private func tick(_ place: Double, inBar bar: Int) -> Int {
        Int(((place - 1) * Double(editor.song.timeSignature(ofBar: bar).beatTicks)).rounded())
    }

    /// The beat that starts at a place: the voice asked for first, else the thumb's.
    private func start(
        of work: Work, inBar bar: Int, at place: Double
    ) -> NoteEditor.BeatPlace? {
        for voice in work.voice.map({ [$0, 1 - $0] }) ?? [1, 0] {
            if let index = index(ofBeatAt: place, inBar: bar, voice: voice) {
                return NoteEditor.BeatPlace(bar: bar, voice: voice, index: index)
            }
        }
        return nil
    }

    /// A hit belongs to a moment, whichever voice has a beat there.
    private mutating func set(
        _ hit: GuitarHit, _ isOn: Bool, _ work: Work, inBar bar: Int, at place: Double
    ) throws(AssistantRefusal) {
        if start(of: work, inBar: bar, at: place) == nil {
            guard isOn else { return }
            try editor.startBeat(bar: bar, tick: tick(place, inBar: bar))
        }
        let cursor =
            start(of: work, inBar: bar, at: place).map { editor.cursor(at: $0, string: 1) }
            ?? TabCursor(
                bar: bar, tick: tick(place, inBar: bar), string: 1, voice: work.voice ?? 1,
                beat: nil)
        guard editor.hits(at: cursor).contains(hit) != isOn else { return }
        try check(editor.toggleHit(hit, at: cursor))
    }

    // MARK: Loudness

    /// At a place: without a voice or a string, for all that both voices play there.
    private mutating func set(
        _ loudness: Loudness, _ work: Work, inBar bar: Int, at place: Double
    ) throws(AssistantRefusal) {
        let found = (work.voice.map { [$0] } ?? [0, 1]).compactMap { voice in
            index(ofBeatAt: place, inBar: bar, voice: voice).map {
                NoteEditor.BeatPlace(bar: bar, voice: voice, index: $0)
            }
        }
        guard !found.isEmpty else { throw AssistantRefusal("no beat starts here") }
        guard found.contains(where: { !editor.struckNotes(at: $0, string: work.string).isEmpty })
        else {
            let string = work.string.map { " on the \(WrittenBeat.name($0)) string" } ?? ""
            throw AssistantRefusal("no note is played here\(string)")
        }
        for beat in found { editor.set(loudness, string: work.string, at: beat) }
    }

    /// Every note of whole bars. Rests are passed over, unless there is nothing else.
    private mutating func set(
        _ loudness: Loudness, _ work: Work, inBars bars: ClosedRange<Int>, _ tally: inout Tally
    ) throws(AssistantRefusal) {
        var hasNotes = false
        for bar in bars {
            for voice in work.voice.map({ [$0] }) ?? [0, 1] {
                for index in editor.beats(inBar: bar, voice: voice).indices {
                    let place = NoteEditor.BeatPlace(bar: bar, voice: voice, index: index)
                    let notes = editor.struckNotes(at: place, string: work.string)
                    guard !notes.isEmpty else { continue }
                    hasNotes = true
                    let before = editor.song
                    editor.set(loudness, string: work.string, at: place)
                    if before == editor.song { tally.alreadySo += 1 } else { tally.done += 1 }
                }
            }
        }
        guard hasNotes else { throw AssistantRefusal("there are no notes here") }
    }
}

extension AssistantCommandRunner {
    /// A command with its words understood.
    fileprivate struct Work {
        enum Action {
            case setNote(string: Int, fret: Int)
            case removeNote(string: Int)
            case hold(string: Int)
            case setLength(WrittenBeat.Length)
            case makeRest, deleteBeat, insertRest, ringOn
            case mark(Technique, MarkSize?)
            case markOff(Technique)
            case loudness(Loudness)
            /// nil takes both hands' fingers off.
            case finger(Finger?)
            /// As written, or empty to be given the notes.
            case fingering(String)
            case chord(String)
            case hit(GuitarHit, Bool)

            var movesBeats: Bool {
                switch self {
                case .setLength, .deleteBeat, .insertRest: true
                default: false
                }
            }
        }

        var action: Action
        var voice: Int?
        var string: Int?

        init(_ command: AssistantCommand) throws(AssistantRefusal) {
            if let name = command.voice {
                guard let index = BarText.voices.firstIndex(of: name) else {
                    throw AssistantRefusal("there is no voice \(name): say melody or thumb")
                }
                voice = index
            }
            if let name = command.string {
                guard name.count == 1,
                    let index = WrittenBeat.strings.firstIndex(of: Character(name))
                else { throw AssistantRefusal("there is no string \(name): use e B G D A E") }
                string = index + 1
            }
            func needed<Value>(_ value: Value?, _ name: String) throws(AssistantRefusal) -> Value {
                guard let value else { throw AssistantRefusal("say which \(name)") }
                return value
            }
            switch command.op {
            case "set_note":
                action = .setNote(
                    string: try needed(string, "string"), fret: try needed(command.fret, "fret"))
            case "remove_note": action = .removeNote(string: try needed(string, "string"))
            case "hold_note": action = .hold(string: try needed(string, "string"))
            case "set_length":
                let text = try needed(command.length, "length")
                action = .setLength(try WrittenBeat.length(text))
            case "make_rest": action = .makeRest
            case "delete_beat": action = .deleteBeat
            case "insert_rest": action = .insertRest
            case "ring_on": action = .ringOn
            case "add_mark", "remove_mark":
                let isOn = command.op == "add_mark"
                let name = try needed(command.mark, "mark")
                if let hit = GuitarHit(rawValue: name) {
                    action = .hit(hit, isOn)
                } else {
                    let mark = try WrittenBeat.mark(name)
                    action =
                        isOn ? .mark(mark, try MarkSize(for: mark, command)) : .markOff(mark)
                }
            case "set_loudness":
                action = .loudness(try Loudness(try needed(command.value?.text, "value")))
            case "set_finger":
                let name = try needed(command.value?.text, "value").trimmed
                action = .finger(name.isEmpty ? nil : try Finger(reading: name))
            case "set_fingering": action = .fingering(command.value?.text ?? "")
            case "set_chord": action = .chord(try needed(command.value?.text, "value").trimmed)
            default:
                throw AssistantRefusal(
                    "there is no command \(command.op): use "
                        + AssistantCommand.names.joined(separator: ", "))
            }
        }
    }
}
