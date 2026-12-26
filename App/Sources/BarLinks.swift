import Foundation

/// The bars an answer names, "bar 18" or "Bars 4 and 20", which become links (S9.11, A). Only
/// bars that are in the song.
enum BarLinks {
    /// The words of each and its first bar, 0-based.
    static func find(in text: String, bars count: Int) -> [(range: NSRange, bar: Int)] {
        guard count > 0 else { return [] }
        let start =
            /(?i)\bbars?[ \u{A0}]+(?<from>\d{1,4})(?![\w]|[.\/]\d)(?:\s?(?:[-–—]|to|through)\s?(?<to>\d{1,4})(?![\w]|[.\/]\d))?/
        // One more after "bars 4" or "bar 4": ", 7–8" or "and 20", but not "and 3 times" or ", 10 slow ones".
        let more =
            /(?i)^(?:(?<comma>,[ \u{A0}]?)|(?:,?[ \u{A0}](?:and|or|&)[ \u{A0}]))(?<from>\d{1,4})(?![\w]|[.\/]\d)(?:\s?(?:[-–—]|to|through)\s?(?<to>\d{1,4})(?![\w]|[.\/]\d))?(?!\s?(?:%|×|x\b|times|bpm|beats?\b|notes?\b|counts?\b|frets?\b|strings?\b|seconds|minutes|minims?\b|(?:semi)?quavers?\b|crotchets?\b))/
        let listGoesOn = /(?i)^(?:$|[,.;:)!?\n]|[ \u{A0}](?:and|or|&)[ \u{A0}])/
        var links: [(range: NSRange, bar: Int)] = []
        func add(_ from: Substring, _ to: Substring?, _ range: Range<String.Index>) {
            guard let first = Int(from), let last = Int(to ?? from), 1 <= first, first <= last,
                last <= count
            else { return }
            links.append((NSRange(range, in: text), first - 1))
        }
        var rest = text[...]
        while let found = rest.firstMatch(of: start) {
            add(found.from, found.to, found.range)
            rest = rest[found.range.upperBound...]
            while let next = rest.firstMatch(of: more) {
                let after = rest[next.range.upperBound...]
                if next.comma != nil, after.firstMatch(of: listGoesOn) == nil { break }
                add(next.from, next.to, next.from.startIndex..<next.range.upperBound)
                rest = after
            }
        }
        return links
    }

    /// What the text carries for a bar, 0-based. No page of the web, so nothing else can open it.
    static func link(to bar: Int) -> String { "bar:\(bar + 1)" }

    static func bar(of link: Any) -> Int? {
        guard let link = link as? String, link.hasPrefix("bar:") else { return nil }
        return Int(link.dropFirst(4)).map { $0 - 1 }
    }
}
