import Foundation

/// Fingers of the fretting hand for whole bars (S9.10): every fretted note gets one, open strings
/// get none, no finger is on two frets at once, and fingers held together can reach their frets. A
/// note that is held needs its finger for as long as it rings by its written length.

/// A note as the fretting hand has it: from where it is struck to where it, or the next note on
/// its string, ends it.
struct FingeredNote {
    /// 0-based, where it is struck.
    var bar: Int
    var voice: Int
    var beat: Int
    var string: Int
    var fret: Int
    var isDead: Bool
    /// From the start of the song, in `BarCheck.units`.
    var from: Int
    var end: Int
    /// "2.5", in beats of the time signature.
    var place: String
    /// Of the fretting hand, as .gp5 stores it.
    var finger: Int8?
    var capo = 0
    var isHarmonic = false
    /// A natural harmonic too far from what the hand holds: the picking hand touches it.
    var isOutOfReach = false

    var needsFinger: Bool { fret > 0 && !isDead && !isOutOfReach }
    /// "e3", "Dx".
    var name: String { "\(WrittenBeat.name(string))" + (isDead ? "x" : "\(fret)") }

    /// In the order they are struck.
    static func all(in song: Song, track: Int) -> [FingeredNote] {
        let reading = SongChanges.Reading(song, track: track)
        var notes: [FingeredNote] = []
        var barStart = 0
        for (bar, sounding) in reading.notes.enumerated() {
            for note in sounding {
                notes.append(
                    FingeredNote(
                        bar: bar, voice: note.voice, beat: note.beat, string: note.string,
                        fret: note.fret, isDead: note.marks.contains(.dead),
                        from: barStart + note.start, end: barStart + note.start + note.units,
                        place: reading.place(note.start, inBar: bar),
                        finger: note.fingers[.left]?.value, capo: Int(song.tracks[track].capo),
                        isHarmonic: note.marks.contains(.naturalHarmonic)))
            }
            if song.measureHeaders.indices.contains(bar) {
                barStart += PlaybackEvents.barLength(bar, in: song)
            }
        }
        notes.sort { ($0.from, $0.string) < ($1.from, $1.string) }
        // A string has one note at a time, whichever voice plays it.
        var next: [Int: Int] = [:]
        for index in notes.indices.reversed() {
            let note = notes[index]
            if let start = next[note.string], start > note.from {
                notes[index].end = min(note.end, start)
            }
            next[note.string] = note.from
        }
        // A harmonic is only a touch.
        for index in notes.indices where notes[index].isHarmonic {
            notes[index].end = notes[index].from + 1
        }
        let struck = notes
        for index in notes.indices where notes[index].isHarmonic {
            notes[index].isOutOfReach = struck.contains {
                $0.needsFinger && !$0.isHarmonic && $0.isDown(with: notes[index])
                    && Reach(1, on: $0, 4, on: notes[index]) == .tooFar
                    && Reach(4, on: $0, 1, on: notes[index]) != .fine
            }
        }
        return notes
    }

    private func isDown(with other: FingeredNote) -> Bool {
        from < other.end && other.from < end
    }

    /// Whether two fingers can hold two frets at once.
    enum Reach {
        case fine, onTwoFrets, tooFar, crossed

        /// Neighbouring fingers span two frets, and one more for each finger between them. Up the
        /// neck that is as wide as at the second fret, where frets lie closer together.
        init(_ one: Int8, on first: FingeredNote, _ two: Int8, on second: FingeredNote) {
            if first.fret == second.fret {
                self = .fine
            } else if one == two {
                self = .onTwoFrets
            } else {
                let (low, high) = one < two ? (first.fret, second.fret) : (second.fret, first.fret)
                let isThumb = min(one, two) == 0
                // The thumb comes over the neck, on either side of the others.
                let most = isThumb ? 3 : Int(abs(one - two)) + 1
                let (near, far) = (min(low, high), max(low, high))
                if high < low, !isThumb {
                    self = .crossed
                } else if far - near <= most
                    || Self.width(near + first.capo, far + first.capo) <= Self.width(2, 2 + most)
                {
                    self = .fine
                } else {
                    self = .tooFar
                }
            }
        }

        /// Between two frets, as a part of the string's length.
        private static func width(_ near: Int, _ far: Int) -> Double {
            exp2(-Double(near) / 12) - exp2(-Double(far) / 12) - 1e-9
        }
    }

    /// Two fingers that can't be where they are at once.
    struct Clash {
        var reach: Reach
        var first: FingeredNote
        var second: FingeredNote
        /// Fingers that would do for the second, by what is held when it is struck.
        var fitting: [Int8]

        /// "beat 2: finger 3 is on E3 and e5 at once, as E3 is still held".
        var text: String {
            func on(_ note: FingeredNote) -> String {
                let label = note.finger.flatMap { Finger(hand: .left, value: $0).label } ?? ""
                return "finger \(label) on \(note.name)"
            }
            let problem =
                switch reach {
                case .fine, .onTwoFrets:
                    on(second).replacing(
                        " on ", with: " is on \(first.name) and ", maxReplacements: 1)
                        + " at once"
                case .tooFar: on(first) + " and " + on(second) + " are too far apart"
                case .crossed:
                    on(first) + " and " + on(second)
                        + " cross: a higher finger can't be on a lower fret"
                }
            return "beat \(second.place): \(problem)"
                + (first.from < second.from ? ", as \(first.name) is still held" : "")
                + (fitting.isEmpty
                    ? "" : "; fits there: " + fitting.map(String.init).joined(separator: ", "))
        }
    }

    /// `notes` in the order they are struck.
    static func clashes(in notes: [FingeredNote]) -> [Clash] {
        var clashes: [Clash] = []
        var down: [FingeredNote] = []
        for note in notes where note.needsFinger {
            guard let finger = note.finger else { continue }
            down.removeAll { $0.end <= note.from }
            func reach(_ finger: Int8, _ held: FingeredNote) -> Reach {
                Reach(held.finger ?? finger, on: held, finger, on: note)
            }
            let fitting = [Int8](1...4).filter { finger in
                down.allSatisfy { reach(finger, $0) == .fine }
            }
            let new = down.compactMap { held in
                let reach = reach(finger, held)
                return reach == .fine
                    ? nil : Clash(reach: reach, first: held, second: note, fitting: fitting)
            }
            // The plainest first.
            clashes += new.filter { $0.reach == .onTwoFrets }
            clashes += new.filter { $0.reach != .onTwoFrets }
            down.append(note)
        }
        // Where no fingers would do for what is written, reach isn't asked for.
        var canBeHeld: [ClosedRange<Int>: Bool] = [:]
        return clashes.filter { clash in
            guard clash.reach != .onTwoFrets else { return true }
            let bars = clash.first.bar...clash.second.bar
            if let known = canBeHeld[bars] { return known }
            let isPossible =
                solution(for: notes.filter { bars.contains($0.bar) && $0.needsFinger }) != nil
            canBeHeld[bars] = isPossible
            return isPossible
        }
    }

    /// Fingers 1 to 4 for `notes`, in the order they are struck, that keep all the rules; nil when
    /// there are none.
    static func solution(for notes: [FingeredNote]) -> [Int8]? {
        // By the fingers of what is still held, one way to get there.
        var ways: [[Int: Int8]: [Int8]] = [[:]: []]
        for (index, note) in notes.enumerated() {
            var next: [[Int: Int8]: [Int8]] = [:]
            for (held, fingers) in ways {
                var held = held.filter { notes[$0.key].end > note.from }
                for finger in Int8(1)...4
                where held.allSatisfy({
                    Reach($0.value, on: notes[$0.key], finger, on: note) == .fine
                }) {
                    held[index] = finger
                    if next[held] == nil { next[held] = fingers + [finger] }
                    held[index] = nil
                }
            }
            guard !next.isEmpty else { return nil }
            ways = next
        }
        return ways.values.first
    }
}

extension AssistantTools {
    /// Bars with a fretted note that has no finger.
    static func unfingeredBars(in song: Song, track: Int, of bars: Range<Int>) -> [Int] {
        Set(
            FingeredNote.all(in: song, track: track)
                .filter { bars.contains($0.bar) && $0.needsFinger && $0.finger == nil }
                .map(\.bar)
        ).sorted()
    }

    /// What is wrong with the fingers in these bars, and between them and their neighbours.
    static func fingerProblems(in song: Song, track: Int, bars: Set<Int>) -> [String] {
        guard !bars.isEmpty else { return [] }
        return FingeredNote.clashes(in: FingeredNote.all(in: song, track: track))
            .filter { bars.contains($0.first.bar) || bars.contains($0.second.bar) }
            .map { "bar \($0.second.bar + 1) \($0.text)" }
    }
}

/// What `set_fingering` is given: "@1 e3=4 E3=2; @1.5 e5=1". The frets may be left out.
struct WrittenFingering {
    struct Item {
        var place: Double
        var string: Int
        /// As written, to find mistakes.
        var fret: String?
        var finger: Finger

        var name: String { "\(WrittenBeat.name(string))\(fret ?? "")" }
    }

    var items: [Item] = []

    init(_ text: String) throws(AssistantRefusal) {
        for part in text.split(separator: ";") {
            let words = part.split { $0.isWhitespace || $0 == "," }
            guard let first = words.first, first.hasPrefix("@"),
                let place = Double(first.dropFirst()), place.isFinite
            else { throw Self.unreadable(String(part)) }
            for word in words.dropFirst() {
                // No finger, as for an open string.
                if word == "rest" || word.hasSuffix("=") || word.hasSuffix("=0") { continue }
                guard let match = word.wholeMatch(of: /([eBGDAEbgda])(\d{1,2}|x)?=(\w+)/),
                    let string = WrittenBeat.strings.firstIndex(
                        of: Character(match.1 == "e" ? "e" : match.1.uppercased()))
                else { throw Self.unreadable(String(word)) }
                let finger = try Finger(reading: String(match.3))
                guard finger.hand == .left else {
                    throw AssistantRefusal(
                        "\(match.3) is a finger of the picking hand: set_fingering is for the "
                            + "fretting hand, 1 2 3 4 or T")
                }
                items.append(
                    Item(
                        place: place, string: string + 1, fret: match.2.map(String.init),
                        finger: finger))
            }
        }
        guard !items.isEmpty else { throw Self.unreadable(text) }
    }

    private static func unreadable(_ text: String) -> AssistantRefusal {
        AssistantRefusal(
            "“\(text.trimmed)” isn't a fingering: write it like the notes you get without a "
                + "value, with a finger for every ?")
    }
}

extension NoteEditor {
    /// The fingers of one bar, all or nothing: returns why not, after "bar 2 ".
    /// With a voice, only that voice's; a finger for an open string is left out.
    mutating func set(_ fingering: WrittenFingering, inBar bar: Int, voice: Int?) -> String? {
        var notes = FingeredNote.all(in: song, track: track)
        let unit = Double(song.timeSignature(ofBar: bar).beatTicks * BarCheck.parts)
        let barStart = (0..<bar).reduce(0) { $0 + PlaybackEvents.barLength($1, in: song) }
        func isAsked(_ note: FingeredNote) -> Bool {
            note.bar == bar && (voice == nil || note.voice == voice)
        }
        for index in notes.indices where isAsked(notes[index]) { notes[index].finger = nil }
        var problems: [String] = []
        var held: [(item: WrittenFingering.Item, note: Int)] = []
        for item in fingering.items {
            let time = Double(barStart) + (item.place - 1) * unit
            // Rounded places count, as for the other commands.
            let near = unit * 0.01
            let beat = "beat \(AssistantCommandRunner.number(item.place)): "
            let struck = notes.indices.filter {
                isAsked(notes[$0]) && notes[$0].string == item.string
                    && abs(Double(notes[$0].from) - time) < near
            }
            if let first = struck.first {
                if item.fret != nil, item.name != notes[first].name {
                    problems.append(beat + "there is no \(item.name), but \(notes[first].name)")
                } else if notes[first].needsFinger || notes[first].isDead {
                    for index in struck { notes[index].finger = item.finger.value }
                }
            } else if let index = notes.indices.last(where: {
                notes[$0].string == item.string && Double(notes[$0].from) < time
                    && Double(notes[$0].end) > time + near
                    && (item.fret == nil || item.name == notes[$0].name)
            }) {
                held.append((item, index))
            } else {
                problems.append(beat + "there is no \(item.name) here")
            }
        }
        for (item, index) in held where notes[index].finger != item.finger.value {
            let note = notes[index]
            problems.append(
                "beat \(AssistantCommandRunner.number(item.place)): \(note.name) is held on from "
                    + "bar \(note.bar + 1) beat \(note.place), so it keeps the finger it has there")
        }
        problems += notes.filter { isAsked($0) && $0.needsFinger && $0.finger == nil }
            .map { "beat \($0.place): \($0.name) has no finger" }
        guard problems.isEmpty else {
            let form = Self.form(for: notes.filter { isAsked($0) && $0.needsFinger })
            return Self.few(problems)
                + (form.isEmpty
                    ? "; it has no fretted notes, so leave it out" : "; fill in every ?: \(form)")
        }
        // Those with the next bar are for the end of the call: it may still get other fingers.
        problems = FingeredNote.clashes(in: notes).filter { $0.second.bar == bar }.map(\.text)
        guard problems.isEmpty else { return Self.few(problems) }
        for note in notes where isAsked(note) { setFretting(note) }
        return nil
    }

    /// The fretted notes of bars, 0-based, for the AI to fill in: "@1 e3=? E3=?; @1.5 e5=?".
    func fingeringForms(
        inBars bars: ClosedRange<Int>, voice: Int?
    ) -> [(bar: Int, form: String)] {
        let notes = FingeredNote.all(in: song, track: track).filter {
            bars.contains($0.bar) && $0.needsFinger && (voice == nil || $0.voice == voice)
        }
        return Dictionary(grouping: notes, by: \.bar).sorted { $0.key < $1.key }
            .map { ($0.key, Self.form(for: $0.value)) }
    }

    private static func few(_ problems: [String]) -> String {
        let more = problems.count - 6
        return problems.prefix(6).joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
    }

    /// The notes of a bar for the AI to fill in: "@1 e3=? E3=?; @1.5 e5=?".
    private static func form(for notes: [FingeredNote]) -> String {
        var places: [(place: String, names: [String])] = []
        for note in notes {
            let item = "\(note.name)=?"
            if places.last?.place != note.place {
                places.append((note.place, [item]))
            } else if places.last?.names.contains(item) == false {
                places[places.count - 1].names.append(item)
            }
        }
        return places.map { "@\($0.place) " + $0.names.joined(separator: " ") }
            .joined(separator: "; ")
    }

    /// The picking hand keeps its finger.
    private mutating func setFretting(_ note: FingeredNote) {
        let cursor = cursor(
            at: BeatPlace(bar: note.bar, voice: note.voice, index: note.beat), string: note.string)
        let has = techniques(at: cursor)?.fingers[.left]
        guard has?.value != note.finger else { return }
        let finger = note.finger.map { Finger(hand: .left, value: $0) } ?? has
        if let finger { _ = toggleFinger(finger, at: cursor) }
    }

    /// Why the finger just marked here can't stay; nil when it can.
    func fretting(problemAt place: BeatPlace, string: Int?) -> String? {
        let notes = FingeredNote.all(in: song, track: track)
        func isHere(_ note: FingeredNote) -> Bool {
            (note.bar, note.voice, note.beat) == (place.bar, place.voice, place.index)
                && string.map { note.string == $0 } ?? true
        }
        if let open = notes.first(where: { isHere($0) && $0.fret == 0 && $0.finger != nil }) {
            return "\(open.name) is an open string: no finger of the fretting hand"
        }
        if let far = notes.first(where: { isHere($0) && $0.isOutOfReach && $0.finger != nil }) {
            return
                "\(far.name) is a harmonic too far from what the fretting hand holds: the picking "
                + "hand touches it"
        }
        return FingeredNote.clashes(in: notes).first { isHere($0.first) || isHere($0.second) }
            .map { "\($0.text). To finger the bar anew, use set_fingering" }
    }
}
