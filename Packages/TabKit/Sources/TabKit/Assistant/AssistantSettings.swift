import Foundation

/// Commands about bars, their signs and the guitar, not about beats (S9.9), with their words
/// understood. The app's other tracks share the bars, so they go along.
enum AssistantSetting {
    enum BarSign: Equatable {
        case repeatStart, repeatEnd, ending, doubleBar
        case direction(SongDirection)

        init?(_ name: String) {
            switch name {
            case "repeatStart": self = .repeatStart
            case "repeatEnd": self = .repeatEnd
            case "ending": self = .ending
            case "doubleBar": self = .doubleBar
            default:
                guard let direction = SongDirection.allCases.first(where: { "\($0)" == name })
                else { return nil }
                self = .direction(direction)
            }
        }
    }

    case section(String)
    /// nil takes a change of tempo away.
    case tempo(Int?)
    case timeSignature(beats: Int, unit: Int)
    case key(KeyChange)
    case feel(Feel)
    case sign(BarSign, isOn: Bool, value: String)
    case insertBars(Int)
    case deleteBars
    case copyBars(before: Int)
    case capo(Int)
    case tuning([Int])
    case lyrics(String)

    private static let mostNewBars = 200

    /// nil: the command is about beats.
    init?(_ command: AssistantCommand) throws(AssistantRefusal) {
        let given = command.value?.text.trimmed
        func value() throws(AssistantRefusal) -> String {
            guard let given else { throw AssistantRefusal("say which value") }
            return given
        }
        func number(_ name: String) throws(AssistantRefusal) -> Int {
            let text = try value()
            guard let number = Int(text) else {
                throw AssistantRefusal("“\(text)” isn't \(name): give a whole number")
            }
            return number
        }
        switch command.op {
        case "set_section": self = .section(try value())
        case "set_tempo": self = .tempo(try value().isEmpty ? nil : number("a tempo"))
        case "set_time_signature":
            let text = try value()
            let parts = text.split(separator: "/").map {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            guard parts.count == 2, let beats = parts[0], let unit = parts[1] else {
                throw AssistantRefusal("“\(text)” isn't a time signature: write it as 3/4")
            }
            self = .timeSignature(beats: beats, unit: unit)
        case "set_key": self = .key(try KeyChange(reading: value()))
        case "set_feel":
            let text = try value()
            guard
                let feel = Feel.allCases.first(where: {
                    ["\($0)", $0.title].contains { $0.lowercased() == text.lowercased() }
                })
            else {
                throw AssistantRefusal(
                    "“\(text)” isn't a feel: use straight, swungQuavers or swungSemiquavers")
            }
            self = .feel(feel)
        case "add_mark", "remove_mark":
            guard let sign = command.mark.flatMap(BarSign.init) else { return nil }
            self = .sign(sign, isOn: command.op == "add_mark", value: given ?? "")
        case "insert_bars":
            let count = given == nil ? 1 : try number("a number of bars")
            guard (1...Self.mostNewBars).contains(count) else {
                throw AssistantRefusal(
                    "\(count) bars can't be added: 1 to \(Self.mostNewBars) in one command")
            }
            self = .insertBars(count)
        case "delete_bars": self = .deleteBars
        case "copy_bars": self = .copyBars(before: try number("the bar to put them before"))
        case "set_capo": self = .capo(try number("a fret"))
        case "set_tuning": self = .tuning(try TuningPreset.pitches(reading: value()))
        case "set_lyrics": self = .lyrics(try value())
        default: return nil
        }
    }
}

extension AssistantCommandRunner {
    private func cursor(_ bar: Int) -> TabCursor {
        NoteEditor.start(
            ofBar: bar, for: TabCursor(bar: bar, tick: 0, string: 1, voice: 0, beat: nil),
            in: editor.song, track: editor.track)
    }

    /// Bars are counted from 0 here. Whoever calls this puts everything back when it throws.
    mutating func run(
        _ setting: AssistantSetting, _ command: AssistantCommand, _ tally: inout Tally
    ) throws(AssistantRefusal) {
        // These have no bar, or may name the one after the last.
        switch setting {
        case .capo(let fret): return try check(editor.setCapo(fret, at: cursor(0)))
        case .tuning(let pitches): return try check(editor.setTuning(pitches, at: cursor(0)))
        case .insertBars(let count):
            return try insertBars(count, before: try target(command.fromBar))
        default: break
        }
        let bars = try bars(of: command)
        let (first, last) = (bars.lowerBound, bars.upperBound)
        /// Without a to_bar a setting lasts until the next change.
        let end = command.toBar == nil ? nil : last
        switch setting {
        case .section(let name): try check(editor.setSectionName(name, at: cursor(first)))
        case .tempo(let tempo): try set(tempo, from: first, to: end)
        case .timeSignature(let beats, let unit):
            try set(
                from: first, to: end, { $0.timeSignature(ofBar: $1) },
                {
                    $0.setTimeSignature(
                        beats: $1.map { Int($0.numerator) } ?? beats,
                        unit: $1.map { Int($0.denominator) } ?? unit, at: $2)
                })
        case .key(let key):
            try set(
                from: first, to: end, { $0.key(ofBar: $1) },
                {
                    let key = $1 ?? key
                    return $0.setKey(sharps: Int(key.root), isMinor: key.type == 1, at: $2)
                })
        case .feel(let feel):
            guard end != nil else {
                return try check(editor.setFeel(feel, .untilNextChange, at: cursor(first)))
            }
            for bar in bars { try check(editor.setFeel(feel, .thisBar, at: cursor(bar))) }
        case .sign(let sign, let isOn, let value):
            try set(sign, isOn, value, bars)
        case .deleteBars:
            guard bars.count < barCount else {
                throw AssistantRefusal("a song needs at least one bar")
            }
            for bar in bars.reversed() { try check(editor.deleteBar(at: cursor(bar))) }
        case .copyBars(let number): try copy(bars, before: try target(number))
        case .lyrics(let text): try setLyrics(text, bars)
        case .capo, .tuning, .insertBars: break
        }
    }

    /// A bar to put others before; the one after the last means the end.
    private func target(_ number: Int) throws(AssistantRefusal) -> Int {
        guard (1...barCount + 1).contains(number) else {
            throw AssistantRefusal(
                "there is no bar \(number): use 1 to \(barCount), or \(barCount + 1) for the end")
        }
        return number - 1
    }

    // MARK: Settings that last

    /// Sets something from a bar on: to `end`, after which all is as it was, or to where it
    /// changes next. `change` is given nil for the new value, else the old one to go back to.
    private mutating func set<Value: Equatable>(
        from first: Int, to end: Int?, _ read: (Song, Int) -> Value,
        _ change: (inout NoteEditor, Value?, TabCursor) -> EditOutcome
    ) throws(AssistantRefusal) {
        let before = editor.song
        let old = (0..<barCount).map { read(before, $0) }
        let last = end ?? ((first..<barCount).first { old[$0] != old[first] } ?? barCount) - 1
        for bar in first...last { try check(change(&editor, nil, cursor(bar))) }
        guard last + 1 < barCount, read(editor.song, last + 1) != old[last + 1] else { return }
        try check(change(&editor, old[last + 1], cursor(last + 1)))
        // Going back ran on through a later bar that has the new value of its own, and bars of
        // rests were filled anew: from here all is as it was.
        var song = editor.song
        for bar in (last + 2)..<max(last + 2, barCount) {
            song.measureHeaders[bar] = before.measureHeaders[bar]
        }
        for track in song.tracks.indices {
            for bar in (last + 1)..<barCount
            where song.tracks[track].measures.indices.contains(bar) {
                song.tracks[track].measures[bar] = before.tracks[track].measures[bar]
            }
        }
        guard song != editor.song else { return }
        editor.record(
            "AI Edit", after: song, cursorBefore: cursor(first), cursorAfter: cursor(first))
    }

    private mutating func set(
        _ tempo: Int?, from first: Int, to end: Int?
    ) throws(AssistantRefusal) {
        func start(_ bar: Int) -> Int { Int(editor.song.tempo(atStartOf: bar)) }
        let after = end.flatMap { $0 + 1 < barCount ? (bar: $0 + 1, tempo: start($0 + 1)) : nil }
        try setTempo(tempo, at: first)
        if let end, end > first {
            for bar in (first + 1)...end where !editor.song.tempoChanges(atStartOf: bar).isEmpty {
                try setTempo(nil, at: bar)
            }
        }
        if let after, start(after.bar) != after.tempo { try setTempo(after.tempo, at: after.bar) }
    }

    private mutating func setTempo(_ tempo: Int?, at bar: Int) throws(AssistantRefusal) {
        let isEmpty = editor.song.tracks.allSatisfy { track in
            track.measures[bar].voices.allSatisfy { $0.beats.allSatisfy { $0.status == 0 } }
        }
        if bar > 0, tempo != nil, isEmpty {
            throw AssistantRefusal(
                "bar \(bar + 1) has no beat for a tempo to sit on: put a note there first")
        }
        try check(editor.setTempo(tempo, at: cursor(bar)))
    }

    // MARK: Signs

    private mutating func set(
        _ sign: AssistantSetting.BarSign, _ isOn: Bool, _ value: String, _ bars: ClosedRange<Int>
    ) throws(AssistantRefusal) {
        let (first, last) = (bars.lowerBound, bars.upperBound)
        func numbers() throws(AssistantRefusal) -> [Int] {
            var result: [Int] = []
            for part in value.split(whereSeparator: { ", ".contains($0) }) {
                guard let number = Int(part) else {
                    throw AssistantRefusal("“\(value)” isn't a number")
                }
                result.append(number)
            }
            return result
        }
        switch sign {
        // A repeat round some bars starts at the first and ends at the last.
        case .repeatStart:
            for bar in isOn ? first...first : bars {
                try check(editor.setRepeatStart(isOn, at: cursor(bar)))
            }
        case .repeatEnd:
            let times = isOn ? try numbers().first ?? 2 : nil
            for bar in isOn ? last...last : bars {
                try check(editor.setRepeatEnd(times: times, at: cursor(bar)))
            }
        case .ending:
            var endings = try numbers()
            if endings.isEmpty {
                if isOn { throw AssistantRefusal("say which value: 1 for the 1st ending") }
                endings = Array(1...8)
            }
            for bar in bars {
                for ending in endings {
                    try check(editor.setEnding(ending, isOn, at: cursor(bar)))
                }
            }
        case .doubleBar, .direction:
            if isOn, bars.count > 1 {
                throw AssistantRefusal("this sign is for one bar: leave to_bar null")
            }
            for bar in bars {
                if case .direction(let direction) = sign {
                    try check(editor.setDirection(direction, isOn, at: cursor(bar)))
                } else {
                    try check(editor.setDoubleBar(isOn, at: cursor(bar)))
                }
            }
        }
    }

    // MARK: Bars

    private mutating func insertBars(
        _ count: Int, before bar: Int
    ) throws(AssistantRefusal) {
        for _ in 0..<count {
            let isEnd = bar >= barCount
            try check(editor.insertBar(after: isEnd, at: cursor(isEnd ? barCount - 1 : bar)))
        }
    }

    /// With their notes, words and chord names; repeats, sections and settings stay behind.
    private mutating func copy(
        _ bars: ClosedRange<Int>, before bar: Int
    ) throws(AssistantRefusal) {
        let selection = TabSelection(
            anchor: cursor(bars.lowerBound), head: cursor(bars.upperBound), isWholeBars: true)
        let copied = editor.copy(selection)
        guard let clip = copied.clip else { throw AssistantRefusal(copied.message) }
        // The editor pastes before a bar, so at the end it is given one for the time being.
        let isEnd = bar == barCount
        if isEnd { try insertBars(1, before: bar) }
        try check(editor.paste(clip, at: cursor(bar)))
        if isEnd { try check(editor.deleteBar(at: cursor(barCount - 1))) }
    }

    // MARK: Lyrics

    /// One word for each melody note of the bars, from the first; what they had goes.
    private mutating func setLyrics(
        _ text: String, _ bars: ClosedRange<Int>
    ) throws(AssistantRefusal) {
        let song = editor.song
        let notes = song.lyricNotes(track: editor.track)
        let places = notes.indices.filter { bars.contains(notes[$0].bar) }
        let words = LyricText.written(text)
        guard words.count <= places.count else {
            let name = AssistantTools.barList(Array(bars))
            throw AssistantRefusal(
                "\(words.count) words are too many: \(name) "
                    + "\(bars.count == 1 ? "has" : "have") \(places.count) melody "
                    + (places.count == 1 ? "note" : "notes"))
        }
        var all =
            song.lyricTrack == editor.track ? song.syllables(notes: notes) : []
        let needed = (places.last ?? -1) + 1
        if all.count < needed {
            all += Array(repeating: LyricText.Syllable(), count: needed - all.count)
        }
        for (index, place) in places.enumerated() {
            let new = words.indices.contains(index) ? words[index] : LyricText.Syllable()
            // What is as it was keeps its line break too.
            if all[place].text != new.text || all[place].isJoined != new.isJoined {
                all[place] = new
            }
        }
        LyricText.join(&all)
        try check(
            editor.setLyrics(
                LyricText.text(for: all), from: cursor(bars.lowerBound),
                at: cursor(bars.lowerBound)))
    }
}

extension LyricText {
    /// The words as `SongText` writes them: "_" for a note without one, "ten- der" or "ten-der"
    /// for one that is split.
    static func written(_ text: String) -> [Syllable] {
        text.split(whereSeparator: \.isWhitespace).flatMap { word -> [Syllable] in
            if word == "_" { return [Syllable()] }
            let parts = word.split(separator: "-")
            return parts.enumerated().map { index, part in
                Syllable(
                    text: String(part), gap: index > 0 ? "-" : " ",
                    isJoined: index < parts.count - 1 || word.hasSuffix("-"))
            }
        }
    }

    /// Makes what stands before each word fit the word it follows, as `text(for:)` needs it.
    static func join(_ syllables: inout [Syllable]) {
        var last: Int?
        for index in syllables.indices where !syllables[index].text.isEmpty {
            let isJoined = last.map { syllables[$0].isJoined } == true
            if isJoined != syllables[index].gap.hasPrefix("-") {
                let count = index - (last ?? 0)
                syllables[index].gap = String(repeating: isJoined ? "-" : " ", count: count)
            }
            last = index
        }
        // Nothing follows it.
        if let last { syllables[last].isJoined = false }
    }
}
