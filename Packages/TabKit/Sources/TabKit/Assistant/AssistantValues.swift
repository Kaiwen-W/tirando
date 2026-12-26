import Foundation

/// What the texts in `value` mean (S9.9). Read forgivingly: the models write "Em" or "E minor",
/// "1/2" or "0.5".

enum Loudness: Equatable {
    case level(Dynamic)
    /// Louder (more than 0) or softer.
    case steps(Int)

    init(_ text: String) throws(AssistantRefusal) {
        let text = text.trimmed.replacing("−", with: "-")
        if let level = Dynamic.allCases.first(where: { $0.label == text.lowercased() }) {
            self = .level(level)
        } else if text.hasPrefix("+") || text.hasPrefix("-"), let steps = Int(text),
            (-7...7).contains(steps), steps != 0
        {
            self = .steps(steps)
        } else {
            throw AssistantRefusal(
                "\(text) isn't a loudness: use ppp pp p mp mf f ff fff, or +1 or -1 for a step")
        }
    }
}

extension Finger {
    /// "1" to "4" or "T" of the fretting hand, "p" "i" "m" "a" of the picking hand.
    init(reading text: String) throws(AssistantRefusal) {
        let all = Technique.Hand.allCases.flatMap(Finger.all(of:))
        guard
            let finger = all.first(where: { $0.label == text })
                ?? all.first(where: { $0.label?.lowercased() == text.lowercased() })
        else {
            throw AssistantRefusal(
                "\(text) isn't a finger: use 1 2 3 4 or T for the fretting hand, p i m or a for "
                    + "the picking hand")
        }
        self = finger
    }
}

/// What a bend, a grace note or a harmonic needs beside its name.
enum MarkSize: Equatable {
    case bend(quarterTones: Int)
    /// Where the harmonic is touched above the note.
    case fretsAbove(Int)
    case grace(fret: Int, join: GraceJoin)

    /// nil: none is given, or the mark has none.
    init?(for mark: Technique, _ command: AssistantCommand) throws(AssistantRefusal) {
        let text = command.value?.text.trimmed ?? ""
        switch mark {
        case .bend, .bendRelease:
            if text.isEmpty { return nil }
            guard let tones = Self.tones(text),
                let size = NoteEditor.bendSizes.first(where: { Double($0) == tones * 4 })
            else {
                throw AssistantRefusal("\(text) is no size for a bend: \(Self.help(for: mark))")
            }
            self = .bend(quarterTones: size)
        case .artificialHarmonic, .tappedHarmonic:
            if text.isEmpty { return nil }
            guard let frets = Int(text), NoteEditor.harmonicPlaces.contains(frets) else {
                throw AssistantRefusal("\(mark): \(Self.help(for: mark)), not \(text)")
            }
            self = .fretsAbove(frets)
        case .grace:
            guard let fret = command.fret else { return nil }
            let join = GraceJoin.allCases.first { "\($0)" == text.lowercased() }
            guard let join = text.isEmpty ? .plain : join else {
                throw AssistantRefusal("\(text): \(Self.help(for: mark))")
            }
            self = .grace(fret: fret, join: join)
        default: return nil
        }
    }

    static func help(for mark: Technique) -> String {
        switch mark {
        case .grace: "give the grace note's fret in fret, and plain, slide or hammer in value"
        case .artificialHarmonic, .tappedHarmonic:
            "give in value how many frets above the note it is touched, 12, 7 or 5"
        default: "give how many tones in value: 1/4 1/2 1 1 1/2 2 2 1/2 or 3"
        }
    }

    /// "1/2", "½", "0.5", "1 1/2", "1½", "full".
    private static func tones(_ text: String) -> Double? {
        if text.lowercased() == "full" { return 1 }
        var tones = 0.0
        let plain = text.replacing("¼", with: " 1/4").replacing("½", with: " 1/2")
        for part in plain.split(whereSeparator: \.isWhitespace) {
            let fractions = ["1/4": 0.25, "1/2": 0.5]
            guard let number = fractions[String(part)] ?? Double(part) else { return nil }
            tones += number
        }
        return tones
    }
}

extension KeyChange {
    /// "Em", "E minor", "Bb", "F♯ major".
    init(reading text: String) throws(AssistantRefusal) {
        let plain = text.trimmed.replacing("♯", with: "#").replacing("♭", with: "b")
        if let match = plain.wholeMatch(of: /([A-Ga-g][#b]?)\s*([A-Za-z]*)/),
            let isMinor = Self.kinds[match.2 == "M" ? "major" : match.2.lowercased()]
        {
            let name = match.1.prefix(1).uppercased() + match.1.dropFirst()
            for sharps in -7...7 {
                let key = SongOverview.keyName(sharps: sharps, minor: isMinor)
                    .replacing("♯", with: "#").replacing("♭", with: "b")
                if key.split(separator: " ").first.map(String.init) == name {
                    self.init(root: Int8(sharps), type: isMinor ? 1 : 0)
                    return
                }
            }
        }
        throw AssistantRefusal("\(text) isn't a key: write it as Em, or G major")
    }

    private static let kinds = [
        "": false, "major": false, "maj": false, "m": true, "min": true, "minor": true,
    ]
}

extension TuningPreset {
    /// A name of the app's own list, or six notes from low to high. Without an octave a note is
    /// the nearest one to that string in standard tuning.
    static func pitches(reading text: String) throws(AssistantRefusal) -> [Int] {
        let text = text.trimmed
        func plain(_ name: String) -> String { name.lowercased().filter { $0.isLetter } }
        if let preset = all.first(where: { plain($0.name) == plain(text) }) {
            return preset.pitches
        }
        let names = text.split { $0.isWhitespace || $0 == "," || $0 == "-" }
        guard names.count == 6 else {
            throw AssistantRefusal(
                "\(text): give six notes from low to high, such as D A D G A D")
        }
        var pitches: [Int] = []
        for (name, standard) in zip(names, all[0].pitches) {
            let parts = String(name).replacing("♯", with: "#").replacing("♭", with: "b")
                .wholeMatch(of: /([A-Ga-g])([#b]?)(\d?)/)
            guard let parts, let letter = parts.1.uppercased().first,
                let step = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][letter]
            else { throw AssistantRefusal("\(name) isn't a note: write it as D or F#") }
            let tone = step + (parts.2 == "#" ? 1 : parts.2 == "b" ? -1 : 0)
            if let octave = Int(parts.3) {
                pitches.append((octave + 1) * 12 + tone)
            } else {
                let above = ((tone - standard) % 12 + 12) % 12
                pitches.append(standard + (above > 5 ? above - 12 : above))
            }
        }
        return pitches
    }
}
