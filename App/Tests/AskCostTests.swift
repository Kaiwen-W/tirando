import AppKit
import TabKit
import Testing

@testable import TabEditor

/// What each answer cost, or how long it took (S9.14, C and 1a). Saved answers, and settings, a
/// key and a clock of its own: never online.
@MainActor
@Suite final class AskCostTests {
    private let suiteName = "TabEditorTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let keys = MemoryKeyStore()
    private let setting: AssistantSetting
    /// In seconds; it only moves when a test says so.
    private var now: TimeInterval = 1000

    /// Real questions to GPT-6.2 Sol: the first stores the song, the second has it sent again.
    private let why = SavedAnswers.says(
        "It walks down.", sent: 22_768, received: 266, written: 22_765)
    private let simplify = SavedAnswers.says(
        "It is simpler.", sent: 46_115, received: 450, cached: 45_335, written: 774)
    private let sol = AssistantModel(id: "gpt-6.2-sol")
    private let qwen = AssistantModel(id: "qwen/qwen4-35b-a3b")

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        setting = AssistantSetting(defaults: defaults, keys: keys)
        try setting.saveKey("pretend")
        setting.setModels([sol, AssistantModel(id: "gpt-6.3-astra")], for: .openAI)
        setting.setModels([qwen], for: .thisMac)
        setting.provider = .openAI
    }

    private func open(
        _ answers: [SavedAnswers.Saved]
    ) throws -> (DocumentWindowController, AskPanelViewController, SavedAnswers) {
        let saved = SavedAnswers(answers)
        let session = AssistantSession(
            setting: setting, connect: { _ in saved }, clock: { [weak self] in self?.now ?? 0 })
        let song = Song.blank()
        let controller = DocumentWindowController(
            song: song, overview: SongOverview(song, fileName: "Untitled"), fileName: "Untitled",
            assistant: session)
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        controller.showAsk(nil)
        window.layoutIfNeeded()
        return (controller, controller.sidePanel.ask, saved)
    }

    private func tidy(_ controller: DocumentWindowController) {
        controller.close()
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func send(_ question: String, _ ask: AskPanelViewController) {
        ask.focus()
        ask.questionBox.insertText(question, replacementRange: ask.questionBox.selectedRange())
        ask.questionBox.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    private func ask(_ question: String, _ ask: AskPanelViewController) async {
        send(question, ask)
        await finished(ask)
    }

    private func finished(_ ask: AskPanelViewController) async {
        await ask.session.asking?.value
        ask.view.window?.layoutIfNeeded()
    }

    private func sending(_ count: Int, _ saved: SavedAnswers) async throws {
        for _ in 0..<500 where await saved.sent.count < count {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await saved.sent.count >= count)
    }

    // MARK: OpenAI

    @Test func eachAnswerAndTheChatShowWhatTheyCost() async throws {
        let (controller, ask, _) = try open([why, simplify])
        defer { tidy(controller) }
        #expect(ask.bottomLine == "GPT-6.2 Sol · 0 tokens" && ask.totalButton.isHidden)
        await self.ask("Why?", ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06"])
        #expect(ask.bottomLine == "GPT-6.2 Sol · 23,034 tokens · about $0.06")
        await self.ask("Simplify this bar", ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06", "Bar 1 · about $0.01"])
        #expect(ask.bottomLine == "GPT-6.2 Sol · 69,599 tokens · about $0.07")
        #expect(ask.costButtons.count == 2 && !ask.totalButton.isHidden)
        ask.newChatButton.performClick(nil)
        #expect(ask.bottomLine == "GPT-6.2 Sol · 0 tokens" && ask.totalButton.isHidden)
    }

    /// The time is for models on this Mac.
    @Test func whileOpenAIThinksThereIsNoTimer() async throws {
        let (controller, ask, saved) = try open([why.held])
        defer { tidy(controller) }
        send("Why?", ask)
        try await sending(1, saved)
        now += 12
        ask.tick()
        #expect(ask.placeLines == ["Bar 1"] && !ask.isCounting && ask.costButtons.isEmpty)
        await saved.release()
        await finished(ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06"])
    }

    @Test func aClickShowsWhatAnAmountIsMadeOf() async throws {
        let (controller, ask, _) = try open([why, simplify])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        await self.ask("Simplify this bar", ask)
        #expect(ask.details == nil)
        ask.costButtons[1].performClick(nil)
        #expect(
            ask.details?.texts == [
                "This answer: about $0.01", "", "Tokens", "Cost", "Sent", "780", "$0.0019",
                "Sent again", "45,335", "$0.0045", "Received", "450", "$0.0045", "Together",
                "46,565", "$0.0110",
                "Estimates at GPT-6.2 Sol’s prices. Most of what is sent is also stored for next "
                    + "time, at $2.50 per million.",
            ])
        // Another amount takes its place; the same one again closes it.
        ask.totalButton.performClick(nil)
        #expect(ask.details?.texts.first == "This chat: about $0.07")
        #expect(ask.details?.texts.contains("69,599") == true)
        ask.totalButton.performClick(nil)
        #expect(ask.details == nil)
        // Of an answer that is gone there is nothing to show.
        ask.costButtons[0].performClick(nil)
        #expect(ask.details != nil)
        ask.newChatButton.performClick(nil)
        #expect(ask.details == nil)
    }

    /// Under the amount of an answer, and above the total at the bottom.
    @Test func theDetailsAppearBesideTheirAmount() async throws {
        let (controller, ask, _) = try open([why])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        let window = try #require(controller.window)
        window.orderBack(nil)  // only a window that can be seen shows them
        for (button, isAbove) in [(ask.costButtons[0], false), (ask.totalButton, true)] {
            button.performClick(nil)
            let shown = try #require(ask.details?.view.window)
            #expect(shown.isVisible && shown.parent === window)
            let amount = window.convertToScreen(button.convert(button.bounds, to: nil))
            #expect(
                isAbove ? shown.frame.midY > amount.maxY : shown.frame.midY < amount.minY,
                "\(shown.frame) \(amount)")
            #expect(shown.frame.minX < amount.midX && shown.frame.maxX > amount.midX)
            button.performClick(nil)
            #expect(ask.details == nil)
        }
    }

    @Test func escClosesTheDetailsAndNothingElse() async throws {
        let (controller, ask, _) = try open([why])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        let window = try #require(controller.window)
        // With the keyboard still in the question box, and in the details.
        for isInDetails in [false, true] {
            ask.focus()
            ask.costButtons[0].performClick(nil)
            let details = try #require(ask.details)
            if isInDetails {
                details.cancelOperation(nil)
            } else {
                ask.questionBox.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            }
            #expect(ask.details == nil && window.firstResponder === ask.questionBox)
        }
        // Then it goes back to the tab, as before.
        ask.questionBox.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(window.firstResponder === controller.score.scoreView)
    }

    /// Tab stops at it when the Mac's keyboard navigation is on, and VoiceOver says what it is.
    @Test func anAmountCanBeReachedWithoutAMouse() async throws {
        let (controller, ask, _) = try open([why])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        for (button, name) in [
            (ask.costButtons[0], "This answer: about $0.06"),
            (ask.totalButton, "This chat: about $0.06"),
        ] {
            #expect(!button.refusesFirstResponder && button.accessibilityLabel() == name)
        }
    }

    @Test func theDetailsLeadToThePrices() async throws {
        let (controller, ask, _) = try open([why])
        defer { tidy(controller) }
        var opened = 0
        ask.onOpenPrices = { opened += 1 }
        await self.ask("Why?", ask)
        ask.costButtons[0].performClick(nil)
        let link = try #require(ask.details?.pricesLink)
        #expect(link.title == "Prices in Settings…")
        link.performClick(nil)
        #expect(opened == 1 && ask.details == nil)
    }

    // MARK: Prices

    @Test func aModelWithoutAKnownPriceShowsTokensOnly() async throws {
        let new = AssistantModel(id: "gpt-7-sol")
        setting.setModels([sol, new], for: .openAI)
        setting.choose(new, for: .openAI)
        let (controller, ask, _) = try open([why, why])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        #expect(ask.placeLines == ["Bar 1"] && ask.costButtons.isEmpty)
        #expect(ask.bottomLine == "GPT-7 Sol · 23,034 tokens" && ask.totalButton.isHidden)
        // Beside an answer whose price is known the sum says that something is missing.
        setting.choose(sol, for: .openAI)
        await self.ask("Why?", ask)
        #expect(ask.placeLines == ["Bar 1", "Bar 1 · about $0.06"])
        #expect(ask.bottomLine == "GPT-6.2 Sol · 46,068 tokens · at least $0.06")
        ask.totalButton.performClick(nil)
        #expect(
            ask.details?.texts.last
                == "Estimates at GPT-6.2 Sol’s prices. Most of what is sent is also stored for "
                + "next time, at $2.50 per million. GPT-7 Sol’s answers aren’t counted, as its "
                + "price isn’t known.")
    }

    /// At once, also for answers that are there already. The chat goes on, and the Mac isn't
    /// asked for the key again.
    @Test func aCorrectedPriceCountsForTheWholeChat() async throws {
        let (controller, ask, saved) = try open([why, simplify])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        keys.isBroken = true
        setting.setPrice(4, .sent, of: sol)
        #expect(ask.placeLines == ["Bar 1 · about $0.12"])
        #expect(ask.bottomLine.hasSuffix("· about $0.12"))
        await self.ask("Simplify", ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.12", "Bar 1 · about $0.01"])
        #expect(await saved.sent.last?.contains("It walks down.") == true)
        setting.useBuiltInPrices()
        #expect(ask.placeLines == ["Bar 1 · about $0.06", "Bar 1 · about $0.01"])
    }

    @Test func twoModelsAreBothNamed() async throws {
        let (controller, ask, _) = try open([why, why])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        setting.choose(AssistantModel(id: "gpt-6.3-astra"), for: .openAI)
        await self.ask("Why?", ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06", "Bar 1 · about $0.24"])
        #expect(ask.bottomLine == "GPT-6.3 Astra · 46,068 tokens · about $0.30")
        ask.totalButton.performClick(nil)
        #expect(
            ask.details?.texts.last
                == "Estimates at GPT-6.2 Sol’s and GPT-6.3 Astra’s prices. Most of what is sent "
                + "is also stored for next time, for a quarter more.")
    }

    // MARK: Stopped and failed

    @Test func anAnswerThatIsStoppedOrFailsCountsWhatIsKnown() async throws {
        let edit = SavedAnswers.edits(#"{"op": "add_mark", "from_bar": 1, "mark": "thump"}"#)
        let (controller, ask, saved) = try open([edit, .silence, .json("{}", status: 401), why])
        defer { tidy(controller) }
        send("Thumps", ask)
        try await sending(2, saved)
        #expect(ask.placeLines == ["Bar 1"])
        let request = ask.session.asking
        ask.stopButton.performClick(nil)
        await request?.value
        #expect(ask.placeLines == ["Bar 1 · less than $0.01"])
        #expect(ask.bottomLine == "GPT-6.2 Sol · 11 tokens · less than $0.01")
        // Asked again, the question has cost both.
        ask.tryAgainButton.performClick(nil)
        await finished(ask)
        #expect(ask.placeLines == ["Bar 1 · less than $0.01"])
        ask.tryAgainButton.performClick(nil)
        await finished(ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06"])
        #expect(ask.bottomLine == "GPT-6.2 Sol · 23,045 tokens · about $0.06")
    }

    @Test func aQuestionThatNeverGotAnywhereCostNothing() async throws {
        let (controller, ask, _) = try open([.failure(.notConnectedToInternet)])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        #expect(ask.placeLines == ["Bar 1"] && ask.totalButton.isHidden)
    }

    // MARK: This Mac

    @Test func aModelOnThisMacShowsHowLongItTakes() async throws {
        setting.provider = .thisMac
        let (controller, ask, saved) = try open([why.held, simplify.held])
        defer { tidy(controller) }
        send("Why?", ask)
        #expect(ask.placeLines == ["Bar 1 · 0 s"] && ask.isCounting)
        try await sending(1, saved)
        now += 12.4
        ask.tick()
        #expect(ask.placeLines == ["Bar 1 · 12 s"])
        now += 70
        ask.tick()
        #expect(ask.placeLines == ["Bar 1 · 1 min 22 s"])
        now += 3
        await saved.release()
        await finished(ask)
        #expect(ask.placeLines == ["Bar 1 · 1 min 25 s"] && !ask.isCounting)
        // It stays with the answer.
        now += 500
        ask.tick()
        send("Simplify", ask)
        #expect(ask.placeLines == ["Bar 1 · 1 min 25 s", "Bar 1 · 0 s"])
        try await sending(2, saved)
        now += 0.2
        await saved.release()
        await finished(ask)
        // It took some time, even if it was very quick.
        #expect(ask.placeLines == ["Bar 1 · 1 min 25 s", "Bar 1 · 1 s"])
        #expect(
            ask.bottomLine
                == "qwen/qwen4-35b-a3b · on this Mac · 69,599 tokens")
        #expect(ask.costButtons.isEmpty && ask.totalButton.isHidden)
    }

    /// By itself, also while the chat is scrolled or a menu is open.
    @Test(.timeLimit(.minutes(1))) func theTimerRuns() async throws {
        setting.provider = .thisMac
        let (controller, ask, saved) = try open([why.held])
        defer { tidy(controller) }
        send("Why?", ask)
        try await sending(1, saved)
        now += 7
        for _ in 0..<600 where ask.placeLines != ["Bar 1 · 7 s"] {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(ask.placeLines == ["Bar 1 · 7 s"])
        // Stopped, it stops too.
        now += 1
        let request = ask.session.asking
        ask.stopButton.performClick(nil)
        #expect(ask.placeLines == ["Bar 1 · 8 s"] && !ask.isCounting)
        await request?.value
        now += 30
        ask.tick()
        #expect(ask.placeLines == ["Bar 1 · 8 s"])
        // Trying again counts from there.
        ask.tryAgainButton.performClick(nil)
        #expect(ask.placeLines == ["Bar 1 · 0 s"] && ask.isCounting)
        ask.newChatButton.performClick(nil)
        #expect(!ask.isCounting && ask.placeLines.isEmpty)
    }

    /// Only OpenAI's part has a cost.
    @Test func aChatThatMovesToThisMacKeepsItsCost() async throws {
        let (controller, ask, _) = try open([why, simplify])
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        setting.provider = .thisMac
        #expect(ask.bottomLine.hasSuffix("on this Mac · 23,034 tokens · about $0.06"))
        await self.ask("Simplify", ask)
        #expect(ask.placeLines == ["Bar 1 · about $0.06", "Bar 1 · 1 s"])
        #expect(ask.bottomLine.hasSuffix("on this Mac · 69,599 tokens · about $0.06"))
        ask.totalButton.performClick(nil)
        #expect(ask.details?.texts.contains("23,034") == true)
        #expect(
            ask.details?.texts.last?.hasSuffix(
                "Answers from this Mac cost nothing and aren’t counted here.") == true)
    }

    // MARK: How it looks

    /// Pictures for review (out/ isn't in git).
    @Test func everythingFits() async throws {
        let long = AssistantModel(id: "some-maker/a-model-with-a-very-long-name-35b-instruct-q4")
        setting.setModels([long], for: .thisMac)
        let (controller, ask, _) = try open([why, simplify])
        defer { tidy(controller) }
        let window = try #require(controller.window)
        await self.ask("Why is this chord progression used?", ask)
        await self.ask("Simplify this bar", ask)
        for provider in AssistantProvider.allCases {
            setting.provider = provider
            window.layoutIfNeeded()
            let bounds = ask.view.bounds
            let line = [ask.modelLabel, ask.tokensLabel, ask.totalButton] as [NSView]
            for (left, right) in zip(line, line.dropFirst()) {
                #expect(left.frame.maxX <= right.frame.minX + 0.5, "\(provider)")
                #expect(abs(left.frame.midY - right.frame.midY) < 1.5, "\(provider)")
            }
            #expect(ask.totalButton.frame.maxX <= bounds.width - 8, "\(provider)")
            // The numbers are never cut off; the name may be.
            for view in line.dropFirst() {
                #expect(view.frame.width >= view.intrinsicContentSize.width - 0.5, "\(provider)")
            }
            #expect(ask.modelLabel.frame.width > 60 && ask.modelLabel.toolTip != nil)
        }
        for button in ask.costButtons {
            let place = ask.view.convert(button.bounds, from: button)
            #expect(abs(place.maxX - (ask.view.bounds.width - 12)) < 1.5)
            #expect(button.frame.width >= button.intrinsicContentSize.width - 0.5)
        }
        setting.provider = .openAI
        for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            for (name, button) in [("answer", ask.costButtons[0]), ("chat", ask.totalButton)] {
                button.performClick(nil)
                let details = try #require(ask.details)
                let view = details.view
                view.layoutSubtreeIfNeeded()
                #expect(view.fittingSize.width == 262, "\(name)")
                for label in details.labels where !label.stringValue.isEmpty {
                    let needed =
                        label.cell?.cellSize(
                            forBounds: NSRect(
                                x: 0, y: 0, width: label.frame.width + 0.5, height: 1000)
                        ) ?? .zero
                    #expect(
                        label.frame.height >= needed.height - 0.5
                            && label.frame.width >= needed.width - 1, "\(label.stringValue)")
                    #expect(
                        view.bounds.contains(view.convert(label.bounds, from: label)),
                        "\(label.stringValue)")
                }
                // The same in a window of its own, as a popover can't be drawn offscreen.
                let copy = NSWindow(contentViewController: CostDetails(details.content))
                copy.appearance = window.appearance
                try WindowSnapshot.write(
                    copy, to: TestFiles.url("out/s914/app/details-\(name)-\(look).png"))
                button.performClick(nil)
            }
        }
    }
}
