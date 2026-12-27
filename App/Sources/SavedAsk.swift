import AppKit
import TabKit

/// Questions with saved answers, for screenshots of Ask (`--ask`, Fixtures/assistant). Nothing
/// goes online, and it has settings and a pretend key of its own.
///
///     {"provider": "openAI", "model": "gpt-6.2-sol",
///      "asks": [{"question": "…", "body": {…as the service answers…}, "status": 200},
///               {"question": "…", "offline": true}, {"question": "…", "waits": true},
///               {"question": "…", "bodies": [{…its edit…}, {…its words…}], "then": "keep"}]}
///
/// With `"about": "the whole song"` the bar is taken away first (S9.15); with `"bars 9-12"` those
/// are selected.
///
/// `seconds` is how long the answer took, or has taken so far when it `waits`: then the last answer
/// never comes. `then` is what is done after it: "keep", "discard",
/// "keep and look again", or "insert bar", which changes the song.
///
/// Without a provider nothing is set up.
@MainActor
struct SavedAsk {
    struct Unreadable: Error {}

    private struct Answer: Sendable {
        var body = Data()
        var status = 200
        var isOffline = false
        /// Never answered.
        var waits = false
    }

    private actor Connection: AssistantConnection {
        private var answers: [Answer]
        init(_ answers: [Answer]) { self.answers = answers }

        func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
            guard !answers.isEmpty else { throw URLError(.badServerResponse) }
            let answer = answers.removeFirst()
            if answer.waits { try await Task.sleep(for: .seconds(3600)) }
            if answer.isOffline { throw URLError(.notConnectedToInternet) }
            return (answer.body, answer.status)
        }
    }

    private struct Question {
        var text: String
        var answers: [Answer]
        var then: Then?
        var seconds: TimeInterval
        var waits: Bool { answers.contains(where: \.waits) }
    }

    private enum Then: String {
        case keep, discard
        case lookAgain = "keep and look again"
        case insertBar = "insert bar"
    }

    private enum Place {
        case wholeSong
        /// As numbered in the tab.
        case bars(ClosedRange<Int>)

        init?(_ text: String) {
            let bars = text.wholeMatch(of: /bars (\d+)-(\d+)/).map { (Int($0.1), Int($0.2)) }
            if text == "the whole song" {
                self = .wholeSong
            } else if let first = bars?.0, let last = bars?.1, 0 < first, first <= last {
                self = .bars(first...last)
            } else {
                return nil
            }
        }
    }

    /// Only goes on by the `seconds` of the questions.
    private final class Clock {
        var now: TimeInterval = 0
    }

    let session: AssistantSession
    private let clock = Clock()
    private let questions: [Question]
    private let place: Place?
    private let suiteName = "local.tabeditor.saved-ask-\(UUID().uuidString)"

    init(contentsOf url: URL) throws {
        guard
            let file = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
                as? [String: Any],
            let asks = file["asks"] as? [[String: Any]],
            let defaults = UserDefaults(suiteName: suiteName)
        else { throw Unreadable() }
        let about = file["about"] as? String
        place = about.flatMap(Place.init)
        guard about == nil || place != nil else { throw Unreadable() }
        questions = try asks.map { ask in
            let waits = ask["waits"] as? Bool ?? false
            let isOffline = ask["offline"] as? Bool ?? false
            let bodies = ask["bodies"] as? [Any] ?? ask["body"].map { [$0] } ?? []
            var answers = try bodies.map {
                Answer(
                    body: try JSONSerialization.data(withJSONObject: $0),
                    status: ask["status"] as? Int ?? 200)
            }
            if waits || isOffline { answers.append(Answer(isOffline: isOffline, waits: waits)) }
            let then = ask["then"] as? String
            guard !answers.isEmpty, then == nil || Then(rawValue: then ?? "") != nil else {
                throw Unreadable()
            }
            return Question(
                text: ask["question"] as? String ?? "", answers: answers,
                then: then.flatMap(Then.init), seconds: ask["seconds"] as? TimeInterval ?? 0)
        }
        let setting = AssistantSetting(defaults: defaults, keys: MemoryKeyStore())
        if let name = file["provider"] as? String, let model = file["model"] as? String {
            guard let provider = AssistantProvider(rawValue: name) else { throw Unreadable() }
            try setting.saveKey("pretend")
            setting.setModels([AssistantModel(id: model)], for: provider)
            setting.provider = provider
        }
        let connection = Connection(questions.flatMap(\.answers))
        session = AssistantSession(
            setting: setting, connect: { _ in connection }, clock: { [clock] in clock.now })
    }

    /// Asks them all, one after the other, in Ask.
    func play(in controller: DocumentWindowController) async {
        controller.showAsk(nil)
        let ask = controller.sidePanel.ask
        switch place {
        case .wholeSong: ask.wholeSongButton.performClick(nil)
        case .bars(let bars): select(bars, in: controller.score)
        case nil: break
        }
        for question in questions {
            guard let context = ask.contextNow else { return }
            session.ask(question.text, context)
            clock.now += question.seconds
            ask.tick()
            if !question.waits {
                await session.asking?.value
            } else if question.answers.count > 1 {
                // Until its first change is being made.
                for _ in 0..<400 where !session.isPreparing {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            switch question.then {
            case .keep: controller.score.comparison.keepButton.performClick(nil)
            case .discard: controller.score.comparison.discardButton.performClick(nil)
            case .lookAgain:
                controller.score.comparison.keepButton.performClick(nil)
                ask.lookButtons.last?.performClick(nil)
            case .insertBar: controller.score.insertBarAfter(nil)
            case nil: break
            }
        }
        controller.window?.layoutIfNeeded()
    }

    private func select(_ bars: ClosedRange<Int>, in score: ScoreViewController) {
        let map = score.cursorMap
        let first = (1..<bars.lowerBound).reduce(map.start) { place, _ in map.moved(place, .nextBar)
        }
        let last = bars.dropFirst().reduce(first) { place, _ in map.moved(place, .nextBar) }
        score.select(
            TabSelection(anchor: first, head: last, isWholeBars: true), cursor: first)
    }

    /// Its settings are only for this run.
    func tidy() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
}
