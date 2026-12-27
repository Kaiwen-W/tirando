import Testing

@testable import TabKit

/// What answers cost (S9.14). The figures are of real answers from GPT-6.2 Sol, 2026-12-27.
@Suite struct AssistantPriceTests {
    private let sol = AssistantPrice(sent: 2, sentAgain: 0.10, received: 10)
    /// "Why is this chord progression used?": nearly all of it stored for next time.
    private let why = AssistantUsage(requests: 1, input: 22_768, written: 22_765, output: 266)
    /// "Simplify this bar", in the same chat: two requests, nearly all of them sent again.
    private let simplify = [
        AssistantUsage(requests: 1, input: 22_990, cached: 22_500, written: 487, output: 300),
        AssistantUsage(requests: 1, input: 23_125, cached: 22_835, written: 287, output: 150),
    ]

    private func bill(_ requests: [AssistantUsage], at price: AssistantPrice?) -> AssistantBill {
        var bill = AssistantBill()
        for request in requests { bill.add(request, at: price) }
        return bill
    }

    private func isClose(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) < 0.000_000_1
    }

    // MARK: Prices

    /// As on OpenAI's page on the day that is shown with them.
    @Test func thePricesOfAllEightModelsAreBuiltIn() {
        let expected: [(String, Double, Double, Double)] = [
            ("gpt-6.3-astra", 8, 0.40, 40), ("gpt-6.2-sol", 2, 0.10, 10),
            ("gpt-6.2-astra", 8, 0.40, 40), ("gpt-6.1-terra", 1, 0.05, 5),
            ("gpt-6.1-sol", 2, 0.10, 10), ("gpt-6-luna", 0.10, 0.01, 0.50),
            ("gpt-6-sol", 2, 0.20, 10), ("gpt-6-astra", 10, 1, 50),
        ]
        #expect(AssistantPrice.builtInModels.map(\.id) == expected.map(\.0))
        for (model, sent, again, received) in expected {
            #expect(
                AssistantPrice.builtIn(for: AssistantModel(id: model))
                    == AssistantPrice(sent: sent, sentAgain: again, received: received), "\(model)")
        }
        #expect(AssistantPrice.date == "27 December 2026")
    }

    /// Not even for a model with nearly the same name.
    @Test func aModelThatIsntKnownHasNoPrice() {
        for id in ["gpt-7-sol", "gpt-6.2-sol-pro", "gpt-6.2", "qwen/qwen4-35b-a3b", ""] {
            #expect(AssistantPrice.builtIn(for: AssistantModel(id: id)) == nil, "\(id)")
        }
    }

    @Test func storingCostsAQuarterMoreThanSending() {
        #expect(sol.stored == 2.5)
        #expect(isClose(AssistantPrice(sent: 0.10, sentAgain: 0.01, received: 0.50).stored, 0.125))
    }

    // MARK: Sums

    @Test func aQuestionCostsWhatItsTokensCost() {
        let bill = bill([why], at: sol)
        #expect(bill.sent.tokens == 22_768 && isClose(bill.sent.dollars, 0.056_918_5))
        #expect(bill.sentAgain == AssistantBill.Part())
        #expect(bill.received.tokens == 266 && isClose(bill.received.dollars, 0.002_66))
        #expect(bill.together.tokens == 23_034 && isClose(bill.together.dollars, 0.059_578_5))
        #expect(bill.stored == 22_765 && !bill.isIncomplete && !bill.hasLongRequest)
        #expect(bill.words == "about $0.06")
        #expect(
            [bill.sent, bill.sentAgain, bill.received, bill.together].map(\.words)
                == ["$0.0569", "$0.0000", "$0.0027", "$0.0596"])
    }

    @Test func whatIsSentAgainCostsLittle() {
        let bill = bill(simplify, at: sol)
        #expect(bill.sent.tokens == 780 && isClose(bill.sent.dollars, 0.001_947))
        #expect(bill.sentAgain.tokens == 45_335 && isClose(bill.sentAgain.dollars, 0.004_533_5))
        #expect(bill.received.tokens == 450 && isClose(bill.received.dollars, 0.0045))
        #expect(bill.together.tokens == 46_565 && bill.words == "about $0.01")
        let chat = self.bill([why] + simplify, at: sol)
        #expect(chat.together.tokens == 69_599 && chat.together.words == "$0.0706")
        #expect(chat.words == "about $0.07")
    }

    /// Above 272,000 tokens a request costs twice as much to send, and half as much again to
    /// answer. It counts for each request, not for the chat's sum.
    @Test func aVeryLongRequestCostsMore() {
        let long = AssistantUsage(
            requests: 1, input: 300_000, cached: 200_000, written: 100_000, output: 1_000)
        let bill = bill([long], at: sol)
        #expect(isClose(bill.sent.dollars, 0.5) && isClose(bill.sentAgain.dollars, 0.04))
        #expect(isClose(bill.received.dollars, 0.015) && bill.hasLongRequest)

        let most = AssistantUsage(requests: 1, input: 272_000, output: 1_000)
        let two = self.bill([most, most], at: sol)
        #expect(isClose(two.sent.dollars, 2 * 0.544) && isClose(two.received.dollars, 0.02))
        #expect(!two.hasLongRequest)
        let over = AssistantUsage(requests: 1, input: 272_001, output: 0)
        #expect(isClose(self.bill([over], at: sol).sent.dollars, 272_001 * 4 / 1_000_000))
    }

    /// Never a guess, and a sum that leaves something out says so.
    @Test func withoutAPriceThereIsNoAmount() {
        #expect(AssistantBill().words == nil && !AssistantBill().isIncomplete)
        let unknown = bill([why], at: nil)
        #expect(unknown.words == nil && unknown.isIncomplete)
        #expect(unknown.together == AssistantBill.Part())
        var some = bill([why], at: sol)
        some.add(why, at: nil)
        #expect(some.words == "at least $0.06" && some.together.tokens == 23_034)
    }

    // MARK: Words

    @Test func smallAmountsAreLessThanACent() {
        func words(_ dollars: Double) -> String? {
            // A million received tokens at this price.
            bill(
                [AssistantUsage(requests: 1, output: 1_000_000)],
                at: AssistantPrice(sent: 0, sentAgain: 0, received: dollars)
            ).words
        }
        #expect(words(0) == "less than $0.01" && words(0.0099) == "less than $0.01")
        #expect(words(0.01) == "about $0.01" && words(0.0149) == "about $0.01")
        #expect(words(0.0151) == "about $0.02" && words(0.996) == "about $1.00")
        #expect(words(12.345_6) == "about $12.35" && words(1234.5) == "about $1,234.50")
        // "At least" nothing says nothing.
        var some = bill([AssistantUsage(requests: 1, output: 100)], at: sol)
        some.add(why, at: nil)
        #expect(some.words == nil)
    }

    @Test func timeIsInSecondsThenMinutes() {
        let expected = [
            (0, "0 s"), (15, "15 s"), (59, "59 s"), (60, "1 min 0 s"), (82, "1 min 22 s"),
            (206, "3 min 26 s"), (3_599, "59 min 59 s"), (3_600, "1 h 0 min"),
            (3_725, "1 h 2 min"),
        ]
        for (seconds, words) in expected {
            #expect(AssistantTime.words(seconds: seconds) == words)
        }
    }
}
