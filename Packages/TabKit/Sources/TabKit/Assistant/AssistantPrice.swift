import Foundation

/// What a model costs, in US dollars for a million tokens (S9.14). OpenAI doesn't say what an
/// answer cost, so the app works it out from the tokens.
public struct AssistantPrice: Equatable, Sendable {
    public var sent: Double
    /// The part of the chat that OpenAI still has from the last time.
    public var sentAgain: Double
    public var received: Double

    public init(sent: Double, sentAgain: Double, received: Double) {
        self.sent = sent
        self.sentAgain = sentAgain
        self.received = received
    }

    /// Sent, and kept there for next time: a quarter more, for every model.
    public var stored: Double { sent * 1.25 }

    // MARK: Built in

    /// When these were read at https://developers.openai.com/api/docs/pricing.
    public static let date = "27 December 2026"

    private static let known: [(id: String, price: AssistantPrice)] = [
        ("gpt-6.3-astra", .init(sent: 8, sentAgain: 0.40, received: 40)),
        ("gpt-6.2-sol", .init(sent: 2, sentAgain: 0.10, received: 10)),
        ("gpt-6.2-astra", .init(sent: 8, sentAgain: 0.40, received: 40)),
        ("gpt-6.1-terra", .init(sent: 1, sentAgain: 0.05, received: 5)),
        ("gpt-6.1-sol", .init(sent: 2, sentAgain: 0.10, received: 10)),
        ("gpt-6-luna", .init(sent: 0.10, sentAgain: 0.01, received: 0.50)),
        ("gpt-6-sol", .init(sent: 2, sentAgain: 0.20, received: 10)),
        ("gpt-6-astra", .init(sent: 10, sentAgain: 1, received: 50)),
    ]

    public static let builtInModels = known.map { AssistantModel(id: $0.id) }

    /// nil for a model that isn't in the list: never a guess from a similar name.
    public static func builtIn(for model: AssistantModel) -> AssistantPrice? {
        known.first { $0.id == model.id }?.price
    }
}

/// What some requests cost together: those of an answer, or of a whole chat. An estimate.
public struct AssistantBill: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public var tokens = 0
        public var dollars = 0.0

        public init() {}

        /// "$0.0569"
        public var words: String { "$" + AssistantBill.number(dollars, decimals: 4) }

        fileprivate mutating func add(_ tokens: Int, dollars: Double) {
            self.tokens += tokens
            self.dollars += dollars
        }
    }

    /// Above this many tokens sent, all of a request costs more.
    private static let longRequest = 272_000

    /// For the first time, `stored` included.
    public private(set) var sent = Part()
    public private(set) var sentAgain = Part()
    public private(set) var received = Part()
    /// Tokens of `sent` that are kept for next time.
    public private(set) var stored = 0
    /// Some of it has no known price, and isn't counted.
    public private(set) var isIncomplete = false
    public private(set) var hasLongRequest = false

    public init() {}

    /// One request; nil when its price isn't known.
    public mutating func add(_ usage: AssistantUsage, at price: AssistantPrice?) {
        guard let price else {
            isIncomplete = true
            return
        }
        let isLong = usage.input > Self.longRequest
        let (toSend, toReceive) = isLong ? (2.0, 1.5) : (1.0, 1.0)
        let new = max(0, usage.input - usage.cached)
        let plain = max(0, new - usage.written)
        let million = 1_000_000.0
        sent.add(
            new,
            dollars: (Double(plain) * price.sent + Double(new - plain) * price.stored) * toSend
                / million)
        sentAgain.add(
            usage.cached, dollars: Double(usage.cached) * price.sentAgain * toSend / million)
        received.add(
            usage.output, dollars: Double(usage.output) * price.received * toReceive / million)
        stored += new - plain
        if isLong { hasLongRequest = true }
    }

    public var together: Part {
        var all = Part()
        for part in [sent, sentAgain, received] { all.add(part.tokens, dollars: part.dollars) }
        return all
    }

    /// "about $0.06", "less than $0.01", or "at least $0.06" when something isn't counted; nil
    /// when nothing can be said.
    public var words: String? {
        let all = together
        guard all.tokens > 0 else { return nil }
        let isSmall = all.dollars < 0.01
        if isIncomplete {
            return isSmall ? nil : "at least $" + Self.number(all.dollars, decimals: 2)
        }
        return isSmall ? "less than $0.01" : "about $" + Self.number(all.dollars, decimals: 2)
    }

    private static func number(_ value: Double, decimals: Int) -> String {
        value.formatted(
            .number.precision(.fractionLength(decimals)).rounded(rule: .toNearestOrAwayFromZero)
                .locale(Locale(identifier: "en_GB")))
    }
}

public enum AssistantTime {
    /// "15 s", "1 min 22 s", "1 h 2 min".
    public static func words(seconds: Int) -> String {
        switch seconds {
        case ..<60: "\(seconds) s"
        case ..<3600: "\(seconds / 60) min \(seconds % 60) s"
        default: "\(seconds / 3600) h \(seconds / 60 % 60) min"
        }
    }
}
