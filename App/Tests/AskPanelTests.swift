import AppKit
import TabKit
import Testing

@testable import TabEditor

/// Asking about the song (S9.6, A). Saved answers, settings and a key of its own: never online,
/// and never the real Keychain.
@MainActor
@Suite final class AskPanelTests {
    private static let secret = "sk-proj-VerySecret123456789"

    private let suiteName = "TabEditorTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let keys = MemoryKeyStore()
    private let setting: AssistantSetting
    private var services: [AssistantService] = []

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        setting = AssistantSetting(defaults: defaults, keys: keys)
    }

    private func setUp(_ provider: AssistantProvider = .openAI) throws {
        try setting.saveKey(Self.secret)
        setting.setModels(
            ["gpt-6.2-sol", "gpt-6.3-astra"].map(AssistantModel.init(id:)), for: .openAI)
        setting.setModels([AssistantModel(id: "qwen/qwen4-35b-a3b")], for: .thisMac)
        setting.provider = provider
    }

    /// A new song with a few bars, in its window, with Ask open.
    private func open(
        _ saved: SavedAnswers = SavedAnswers([.silence]), song: Song? = nil, isAskOpen: Bool = true
    ) throws -> (DocumentWindowController, NSWindow, AskPanelViewController) {
        var song = song ?? .blank()
        var editor = NoteEditor(song: song, track: 0)
        while editor.song.measureHeaders.count < 4 {
            let start = TabCursor(bar: 0, tick: 0, string: 1, voice: 0, beat: nil)
            guard editor.insertBar(after: true, at: start).changed else { break }
        }
        song = editor.song
        let session = AssistantSession(
            setting: setting,
            connect: { [weak self] service in
                self?.services.append(service)
                return saved
            })
        let controller = DocumentWindowController(
            song: song, overview: SongOverview(song, fileName: "Untitled"), fileName: "Untitled",
            assistant: session)
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        controller.score.animatesScrolling = false
        window.makeFirstResponder(controller.score.scoreView)
        if isAskOpen { controller.showAsk(nil) }
        window.layoutIfNeeded()
        return (controller, window, controller.sidePanel.ask)
    }

    private func tidy(_ controller: DocumentWindowController) {
        controller.close()
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func press(_ names: String, in window: NSWindow) {
        KeyReplay.press(
            names.split(separator: " ").compactMap { KeyStroke(name: String($0)) }, in: window)
    }

    private func ask(_ question: String, _ ask: AskPanelViewController) async {
        type(question, ask)
        ask.questionBox.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await ask.session.asking?.value
        ask.view.window?.layoutIfNeeded()
    }

    /// Until this many requests have left.
    private func sending(_ count: Int, _ saved: SavedAnswers) async throws {
        for _ in 0..<500 where await saved.sent.count < count {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await saved.sent.count >= count)
    }

    private func type(_ text: String, _ ask: AskPanelViewController) {
        ask.focus()
        ask.questionBox.insertText(text, replacementRange: ask.questionBox.selectedRange())
    }

    /// As the player would: all of it selected, then deleted.
    private func empty(_ ask: AskPanelViewController) {
        ask.focus()
        ask.questionBox.selectAll(nil)
        ask.questionBox.deleteBackward(nil)
    }

    private func says(_ text: String, sent: Int = 12_000, received: Int = 345)
        -> SavedAnswers.Saved
    {
        SavedAnswers.says(text, sent: sent, received: received)
    }

    private func isShown(_ view: NSView) -> Bool {
        view.window != nil && !view.isHiddenOrHasHiddenAncestor
    }

    private func isInBox(_ window: NSWindow, _ ask: AskPanelViewController) -> Bool {
        window.firstResponder === ask.questionBox
    }

    // MARK: Opening it

    @Test func commandJOpensAskWithTheCursorInTheBox() throws {
        try setUp()
        let (controller, window, ask) = try open(isAskOpen: false)
        defer { tidy(controller) }
        #expect(!controller.isPanelOpen)
        press("cmd+j", in: window)
        #expect(controller.isPanelOpen && controller.sidePanel.tab == .ask)
        #expect(isShown(ask.questionBox) && isInBox(window, ask))
        #expect(abs(controller.sidePanel.view.frame.width - 340) <= 1)
        press("esc", in: window)
        #expect(window.firstResponder === controller.score.scoreView && controller.isPanelOpen)
        press("cmd+j", in: window)
        #expect(controller.isPanelOpen && isInBox(window, ask))
        // The other tabs still open where they did.
        #expect(!controller.isBarPanelOpen && !controller.isTechniquePanelOpen)
    }

    @Test func theViewMenuHasItWithAKeyNothingElseUses() throws {
        let menu = MainMenu.make()
        func all(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
        }
        let own = all(menu).filter {
            $0.keyEquivalent == "j" && $0.keyEquivalentModifierMask == .command
        }
        #expect(own.map(\.title) == ["Ask About This Song"])
        #expect(own.first?.action == #selector(DocumentWindowController.showAsk(_:)))
        let view = try #require(menu.items.first { $0.title == "View" }?.submenu)
        #expect(view.items.contains { $0 === own.first })
    }

    @Test func theFourTabsShareTheSwitch() throws {
        try setUp()
        let (controller, window, ask) = try open()
        defer { tidy(controller) }
        let choice = controller.sidePanel.tabSwitch
        #expect(
            (0..<choice.segmentCount).map { choice.label(forSegment: $0) } == [
                "Left", "Right", "Bar", "Ask",
            ])
        #expect(choice.selectedSegment == 3)
        controller.sidePanel.onTab?(.left)
        window.layoutIfNeeded()
        #expect(!isShown(ask.view) && isShown(controller.sidePanel.techniques.view))
        #expect(window.firstResponder === controller.score.scoreView)
        #expect(!isShown(ask.newChatButton))
        // Each keeps its own width.
        #expect(abs(controller.sidePanel.view.frame.width - BarPanelViewController.width) <= 1)
        controller.sidePanel.onTab?(.ask)
        window.layoutIfNeeded()
        #expect(abs(controller.sidePanel.view.frame.width - 340) <= 1)
        #expect(isShown(ask.newChatButton) && isInBox(window, ask))
        // The switch and the two buttons don't touch, however narrow it is.
        for width in [340, 280, 216] as [CGFloat] {
            controller.setPanelWidth(width)
            window.layoutIfNeeded()
            #expect(choice.frame.maxX <= ask.newChatButton.frame.minX, "\(width)")
            #expect(ask.newChatButton.frame.maxX <= controller.sidePanel.closeButton.frame.minX)
        }
    }

    @Test func tooNarrowForAskItIsASymbolThatOpensItAgain() throws {
        try setUp()
        let (controller, window, ask) = try open()
        defer { tidy(controller) }
        controller.setPanelWidth(60)
        window.layoutIfNeeded()
        #expect(!isShown(ask.questionBox) && !isShown(ask.newChatButton))
        #expect(!isInBox(window, ask))
        let symbol = try #require(
            controller.sidePanel.view.subviews.compactMap { $0 as? PanelButton }
                .first { $0.title == "Ask" })
        #expect(isShown(symbol))
        symbol.performClick(nil)
        window.layoutIfNeeded()
        #expect(isShown(ask.questionBox) && isInBox(window, ask))
        #expect(abs(controller.sidePanel.view.frame.width - 340) <= 1)
    }

    // MARK: Setting it up

    @Test func withoutAKeyOrAModelItSaysHowToSetOneUp() async throws {
        let saved = SavedAnswers([says("Hello")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        var opened = 0
        ask.onOpenSettings = { opened += 1 }
        #expect(isShown(ask.settingsButton) && !isShown(ask.questionBox))
        #expect(ask.shownTexts == ["Ask questions about this song. First choose who answers."])
        ask.settingsButton.performClick(nil)
        #expect(opened == 1)
        setting.provider = .openAI
        #expect(!isShown(ask.questionBox))
        setting.setModels([AssistantModel(id: "gpt-6.2-sol")], for: .openAI)
        #expect(!isShown(ask.questionBox))  // still no key
        try setting.saveKey(Self.secret)
        window.layoutIfNeeded()
        #expect(isShown(ask.questionBox) && !isShown(ask.settingsButton))
        #expect(ask.modelLabel.stringValue == "GPT-6.2 Sol")
        // A server on this Mac needs no key.
        try setting.removeKey()
        #expect(!isShown(ask.questionBox))
        setting.setModels([AssistantModel(id: "qwen/qwen4-35b-a3b")], for: .thisMac)
        setting.provider = .thisMac
        #expect(isShown(ask.questionBox))
        #expect(ask.modelLabel.stringValue == "qwen/qwen4-35b-a3b · on this Mac")
        #expect(await saved.sent.isEmpty)
    }

    // MARK: Asking

    @Test func aQuestionCarriesTheBarOrTheSelection() async throws {
        try setUp()
        let saved = SavedAnswers([says("G major.")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(ask.placeLabel.stringValue == "Bar 1")
        press("esc opt+right", in: window)
        #expect(ask.placeLabel.stringValue == "Bar 2")
        await self.ask("What key is this in?", ask)
        var sent = try #require(await saved.sent.last)
        #expect(sent.contains("What key is this in?") && sent.contains("(The cursor is in bar 2.)"))
        #expect(sent.contains("gpt-6.2-sol"))
        #expect(services == [.openAI(AssistantKey(Self.secret))])
        #expect(ask.shownTexts == ["What key is this in?", "Bar 2", "G major."])
        #expect(ask.questionBox.string.isEmpty && isInBox(window, ask))

        press("esc cmd+b shift+opt+right", in: window)
        #expect(ask.placeLabel.stringValue == "Bars 2–3")
        await self.ask("Why?", ask)
        sent = try #require(await saved.sent.last)
        #expect(sent.contains("(Selected: bars 2–3.)"))
        #expect(ask.shownTexts.suffix(3) == ["Why?", "Bars 2–3", "G major."])
    }

    @Test func nothingIsSentUntilReturn() async throws {
        try setUp()
        let saved = SavedAnswers([says("Yes.")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(ask.exampleButtons.map(\.title) == AskPanelViewController.examples)
        #expect(ask.exampleButtons.allSatisfy { isShown($0) })
        try #require(ask.exampleButtons.count == 3)
        ask.exampleButtons[1].performClick(nil)
        #expect(ask.questionBox.string == "What key is this in?" && isInBox(window, ask))
        empty(ask)
        press("return", in: window)  // an empty box
        type("  ", ask)
        press("return", in: window)
        #expect(ask.session.exchanges.isEmpty)
        #expect(await saved.sent.isEmpty)
        empty(ask)
        type("One", ask)
        press("opt+return", in: window)
        type("two", ask)
        #expect(ask.questionBox.string == "One\ntwo")
        #expect(await saved.sent.isEmpty)
        press("return", in: window)
        await ask.session.asking?.value
        #expect(await saved.sent.count == 1)
        #expect(ask.shownTexts == ["One\ntwo", "Bar 1", "Yes."])
        #expect(ask.exampleButtons.allSatisfy { !isShown($0) })
    }

    // MARK: Ready-made requests (S9.10, A)

    private let warning = "Models on this Mac often name chords wrongly. Check each name."

    /// The menu's entries, headings and lines included.
    private func ideas(_ ask: AskPanelViewController) throws -> [NSMenuItem] {
        // The first is the button's own title.
        Array(try #require(ask.ideasButton.menu).items.dropFirst())
    }

    private func choose(_ title: String, _ ask: AskPanelViewController) throws {
        let menu = try #require(ask.ideasButton.menu)
        let index = menu.indexOfItem(withTitle: title)
        try #require(index > 0)
        menu.performActionForItem(at: index)
    }

    /// A click writes the request, to be changed or sent; it sends nothing (1b).
    @Test func theEmptyChatListsWhatItCanDo() async throws {
        try setUp()
        let saved = SavedAnswers([says("Yes.")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(
            ask.ideaRows.map(\.title) == [
                "Name chords", "Suggest fingering", "Simplify", "Write a variation",
                "Practice advice", "Spot mistakes",
            ])
        #expect(
            ask.ideaRows.map(\.explanation) == [
                "Writes the names of chords that have none yet.",
                "Says which finger of the fretting hand plays each note.",
                "Fewer notes, the same tune and bass.",
                "The same bars, played another way.",
                "What is hard here, and how to work on it.",
                "Notes that look like slips. It only tells you.",
            ])
        #expect(ask.ideaRows.allSatisfy { isShown($0) && $0.warning == nil })
        #expect(ask.ideaHeadings.map(\.stringValue) == ["Changes the song", "Only answers"])
        #expect(ask.ideaHeadings.allSatisfy { isShown($0) })

        try #require(ask.ideaRows.dropFirst(1).first).performClick(nil)
        let request = "Suggest a fingering for this bar"
        #expect(ask.questionBox.string == request && isInBox(window, ask))
        #expect(
            ask.questionBox.selectedRange() == NSRange(location: request.utf16.count, length: 0))
        press("esc shift+opt+right", in: window)
        #expect(ask.placeLabel.stringValue == "Bars 1–2")
        try #require(ask.ideaRows.dropFirst(0).first).performClick(nil)
        #expect(ask.questionBox.string == "Name the chords in these bars that have no name yet")
        #expect(ask.session.exchanges.isEmpty)
        #expect(await saved.sent.isEmpty)

        press("return", in: window)
        await ask.session.asking?.value
        #expect(await saved.sent.count == 1)
        #expect(await saved.sent.first?.contains("(Selected: bars 1–2.)") == true)
        // In a chat only the menu is left.
        #expect(ask.ideaRows.allSatisfy { !isShown($0) })
        #expect(ask.ideaHeadings.allSatisfy { !isShown($0) })
        ask.newChatButton.performClick(nil)
        #expect(ask.ideaRows.allSatisfy { isShown($0) })
    }

    @Test func theIdeasMenuHasTheSameInEveryChat() async throws {
        try setUp()
        let saved = SavedAnswers([says("Yes.")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(ask.ideasButton.title == "Ideas" && isShown(ask.ideasButton))
        for _ in 0..<2 {
            let items = try ideas(ask)
            #expect(
                items.map(\.title) == [
                    "Changes the song", "Name chords", "Suggest fingering", "Simplify",
                    "Write a variation", "", "Only answers", "Practice advice", "Spot mistakes",
                ])
            #expect(items.indices.filter { items[$0].isSectionHeader } == [0, 6])
            #expect(items.indices.filter { items[$0].isSeparatorItem } == [5])
            #expect(
                items.filter { !$0.isSectionHeader && !$0.isSeparatorItem }
                    .allSatisfy { $0.image != nil && $0.subtitle == nil })
            try choose("Suggest fingering", ask)
            #expect(ask.questionBox.string == "Suggest a fingering for this bar")
            #expect(isInBox(window, ask))
            empty(ask)
            await self.ask("Why?", ask)
            #expect(isShown(ask.ideasButton))
        }
        #expect(await saved.sent.count == 2)
        // What was being written comes back with ⌘Z.
        type("Half a question", ask)
        try choose("Name chords", ask)
        #expect(ask.questionBox.string == "Name the chords in this bar that have no name yet")
        press("cmd+z", in: window)
        #expect(ask.questionBox.string == "Half a question")
        // Once it was changed, ⌘Z takes back that change.
        try choose("Name chords", ask)
        type(", please", ask)
        press("cmd+z", in: window)
        #expect(ask.questionBox.string == "Name the chords in this bar that have no name yet")
    }

    @Test func onlyAModelOnThisMacIsWarnedAbout() throws {
        try setUp(.thisMac)
        let (controller, _, ask) = try open()
        defer { tidy(controller) }
        #expect(ask.ideaRows.map(\.warning) == [warning, nil, nil, nil, nil, nil])
        #expect(
            try ideas(ask).map(\.subtitle) == [nil, warning, nil, nil, nil, nil, nil, nil, nil])
        // Another one is chosen in Settings while the song is open.
        setting.provider = .openAI
        #expect(ask.ideaRows.allSatisfy { $0.warning == nil })
        #expect(try ideas(ask).allSatisfy { $0.subtitle == nil })
    }

    @Test func thereAreNoIdeasBeforeSomeoneCanAnswer() throws {
        let (controller, _, ask) = try open()
        defer { tidy(controller) }
        #expect(ask.ideaRows.count == 6)
        #expect(ask.ideaRows.allSatisfy { !isShown($0) } && !isShown(ask.ideasButton))
        #expect(ask.ideaHeadings.allSatisfy { !isShown($0) })
    }

    /// From the top: the ideas, the questions, the line of the place, the box.
    @Test(arguments: [AssistantProvider.openAI, .thisMac])
    func theIdeasNeverTouchAnything(provider: AssistantProvider) throws {
        try setUp(provider)
        let (controller, window, ask) = try open()
        defer { tidy(controller) }
        for height in [900.0, 640, 480] {
            window.setContentSize(NSSize(width: 1100, height: height))
            window.layoutIfNeeded()
            ask.view.layoutSubtreeIfNeeded()
            // Each heading stands above the rows of its own group.
            let groups = AssistantExtra.Group.allCases
            #expect(ask.ideaHeadings.count == groups.count)
            let ideas = zip(ask.ideaHeadings, groups).flatMap { heading, group in
                [heading as NSView] + ask.ideaRows.filter { $0.extra.group == group }
            }
            let column: [NSView] = ideas + ask.exampleButtons
            #expect(ideas.count == ask.ideaHeadings.count + ask.ideaRows.count)
            let frames = column.map { $0.convert($0.bounds, to: ask.view) }
            for (upper, lower) in zip(frames, frames.dropFirst()) {
                #expect(upper.maxY <= lower.minY, "\(height)")
            }
            #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= ask.view.bounds.width })
            // The words of a row fit in it.
            #expect(ask.ideaRows.allSatisfy { $0.frame.height >= $0.neededHeight })
            ask.show(.selection(99...119))
            ask.view.layoutSubtreeIfNeeded()
            #expect(ask.placeLabel.frame.maxX + 8 < ask.ideasButton.frame.minX)
            #expect(ask.ideasButton.frame.maxX <= ask.view.bounds.width - 8)
        }
    }

    @Test func whileItThinksTheSongCanBeEditedAndStopWorks() async throws {
        try setUp()
        let saved = SavedAnswers([.silence, says("Now it answers.")])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(!isShown(ask.stopButton))
        type("Why?", ask)
        press("return", in: window)
        try await sending(1, saved)
        #expect(ask.session.isThinking && isShown(ask.stopButton))
        #expect(ask.shownTexts == ["Why?", "Bar 1", "Thinking…"])
        // Another can be written, but not sent.
        type("And then?", ask)
        press("return", in: window)
        #expect(ask.questionBox.string == "And then?" && ask.session.exchanges.count == 1)

        let before = controller.score.song
        press("esc 5", in: window)
        #expect(controller.score.song != before && ask.session.isThinking)

        let request = ask.session.asking
        ask.stopButton.performClick(nil)
        // At once, whatever the request is still doing.
        #expect(!ask.session.isThinking && !isShown(ask.stopButton))
        #expect(ask.shownTexts == ["Why?", "Bar 1", "Stopped. Nothing was changed."])
        await request?.value
        #expect(await saved.stopped == 1)
        #expect(ask.session.exchanges.map(\.state) == [.problem(.stopped)])
        #expect(isShown(ask.tryAgainButton))
        ask.tryAgainButton.performClick(nil)
        await ask.session.asking?.value
        #expect(ask.shownTexts == ["Why?", "Bar 1", "Now it answers."])
        #expect(ask.questionBox.string == "And then?")
    }

    @Test func theTokensOfTheChatAreShown() async throws {
        try setUp()
        let saved = SavedAnswers([says("One."), says("Two.", sent: 13_000, received: 1_000)])
        let (controller, _, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(ask.tokensLabel.stringValue == "0 tokens in this chat")
        await self.ask("One?", ask)
        #expect(ask.tokensLabel.stringValue == "12,345 tokens in this chat")
        await self.ask("Two?", ask)
        #expect(ask.tokensLabel.stringValue == "26,345 tokens in this chat")
        // The same chat goes on.
        #expect(await saved.sent.last?.contains("One.") == true)
    }

    @Test func aNewChatForgetsTheOldOne() async throws {
        try setUp()
        let saved = SavedAnswers([says("First answer."), .silence])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        #expect(!ask.newChatButton.isEnabled)
        await self.ask("First question", ask)
        #expect(ask.newChatButton.isEnabled)
        ask.newChatButton.performClick(nil)
        #expect(ask.shownTexts.isEmpty && !ask.newChatButton.isEnabled)
        #expect(ask.exampleButtons.allSatisfy { isShown($0) } && isInBox(window, ask))
        #expect(ask.tokensLabel.stringValue == "0 tokens in this chat")
        type("Second question", ask)
        press("return", in: window)
        try await sending(2, saved)
        #expect(await saved.sent.last?.contains("First") == false)
        // It stops a question that is on its way too.
        let request = ask.session.asking
        ask.newChatButton.performClick(nil)
        await request?.value
        #expect(await saved.stopped == 1)
        #expect(ask.session.exchanges.isEmpty && !ask.session.isThinking)
    }

    @Test func closingTheSongEndsTheChatAndTheRequest() async throws {
        try setUp()
        let saved = SavedAnswers([.silence])
        let (controller, window, ask) = try open(saved)
        defer { tidy(controller) }
        type("Why?", ask)
        press("return", in: window)
        try await sending(1, saved)
        let request = ask.session.asking
        window.close()
        await request?.value
        #expect(await saved.stopped == 1)
        #expect(ask.session.exchanges.isEmpty && !ask.session.isThinking)
    }

    // MARK: Problems

    @Test func aProblemSaysWhatToDo() async throws {
        try setUp()
        let saved = SavedAnswers([
            .failure(.notConnectedToInternet), .json("{}", status: 401), says("Better."),
        ])
        let (controller, _, ask) = try open(saved)
        defer { tidy(controller) }
        var opened = 0
        ask.onOpenSettings = { opened += 1 }
        await self.ask("Why?", ask)
        #expect(ask.shownTexts == ["Why?", "Bar 1", "There's no internet connection."])
        #expect(isShown(ask.tryAgainButton) && !isShown(ask.settingsButton))
        ask.tryAgainButton.performClick(nil)
        await ask.session.asking?.value
        #expect(ask.shownTexts.last == "OpenAI didn't accept this key. Check it in Settings.")
        #expect(isShown(ask.tryAgainButton) && isShown(ask.settingsButton))
        ask.settingsButton.performClick(nil)
        #expect(opened == 1)
        ask.tryAgainButton.performClick(nil)
        await ask.session.asking?.value
        #expect(ask.shownTexts == ["Why?", "Bar 1", "Better."])
        #expect(!isShown(ask.tryAgainButton) && !isShown(ask.settingsButton))
    }

    @Test func aKeyTheMacWontGiveIsAProblemToo() async throws {
        try setUp()
        keys.isBroken = true
        let saved = SavedAnswers([says("Hello")])
        let (controller, _, ask) = try open(saved)
        defer { tidy(controller) }
        await self.ask("Why?", ask)
        #expect(ask.session.exchanges.map(\.state) == [.problem(.keyUnreadable)])
        #expect(
            ask.shownTexts.last
                == "The Mac's Keychain didn't give Tirando the key. Try again, and choose Allow.")
        #expect(await saved.sent.isEmpty)
        keys.isBroken = false
        ask.tryAgainButton.performClick(nil)
        await ask.session.asking?.value
        #expect(ask.shownTexts.last == "Hello")
    }

    @Test func aLocalModelWarnsAboutChordNames() async throws {
        try setUp(.thisMac)
        let (controller, _, ask) = try open(SavedAnswers([says("It is in G.")]))
        defer { tidy(controller) }
        await self.ask("What key?", ask)
        #expect(services == [.thisMac(.lmStudio)])
        #expect(
            ask.shownTexts == [
                "What key?", "Bar 1",
                "This song has no chord names, so this may name chords wrongly.", "It is in G.",
            ])
    }

    @Test func anotherModelStartsAfreshAndSaysSo() async throws {
        try setUp()
        let saved = SavedAnswers([says("Old answer.")])
        let (controller, _, ask) = try open(saved)
        defer { tidy(controller) }
        await self.ask("One?", ask)
        // Telling the setting what it knew already changes nothing.
        setting.setModels(setting.models(for: .openAI), for: .openAI)
        await self.ask("Two?", ask)
        #expect(await saved.sent.last?.contains("One?") == true)
        #expect(ask.shownTexts.count == 6)
        setting.choose(AssistantModel(id: "gpt-6.3-astra"), for: .openAI)
        #expect(ask.modelLabel.stringValue == "GPT-6.3 Astra")
        await self.ask("Three?", ask)
        #expect(await saved.sent.last?.contains("One?") == false)
        #expect(
            ask.shownTexts.suffix(4) == [
                "Three?", "Bar 1",
                "GPT-6.3 Astra starts afresh here and hasn't seen the chat above.", "Old answer.",
            ])
        #expect(ask.tokensLabel.stringValue == "37,035 tokens in this chat")
    }

    // MARK: Typing

    @Test func typingNeverTouchesTheSong() async throws {
        try setUp()
        let (controller, window, ask) = try open(isAskOpen: false)
        defer { tidy(controller) }
        press("5 right 7", in: window)
        press("cmd+j", in: window)
        let (song, cursor) = (controller.score.song, controller.score.cursor)
        type("What is 5?", ask)
        press(
            "x 7 opt+b cmd+t cmd+k cmd+e cmd+d cmd+b cmd+return shift+cmd+t cmd+[ cmd+l cmd+f "
                + "left right cmd+left cmd+right delete",
            in: window)
        #expect(controller.score.song == song && controller.score.cursor == cursor)
        #expect(controller.score.selection == nil && !controller.score.goTo.isOpen)
        #expect(controller.sidePanel.tab == .ask && isInBox(window, ask))
        // The Edit menu's own keys: the box takes them before the menu can. Nothing is selected for
        // ⌘C and ⌘X, so the clipboard of whoever runs the tests stays as it is.
        func isTaken(_ name: String) throws -> Bool {
            let event = try #require(KeyStroke(name: name)?.event(in: window))
            return window.performKeyEquivalent(with: event)
        }
        empty(ask)
        for name in ["cmd+c", "cmd+x", "cmd+v"] { #expect(try isTaken(name), "\(name)") }
        empty(ask)
        type("Why", ask)
        for name in ["cmd+b", "cmd+a", "cmd+z", "shift+cmd+z"] {
            #expect(try isTaken(name), "\(name)")
        }
        #expect(ask.questionBox.string == "Why")
        // The next step of undoing starts with the next event.
        try await Task.sleep(for: .milliseconds(30))
        press("cmd+delete", in: window)
        #expect(ask.questionBox.string.isEmpty)
        press("cmd+z", in: window)
        #expect(ask.questionBox.string == "Why")
        #expect(controller.score.song == song)
    }

    @Test func theBoxGrowsWithTheQuestion() throws {
        try setUp()
        let (controller, window, ask) = try open()
        defer { tidy(controller) }
        func height() -> CGFloat {
            window.layoutIfNeeded()
            return ask.questionBox.enclosingScrollView?.frame.height ?? 0
        }
        let one = height()
        #expect(one > 20 && one < 34)
        type("Why does the bass walk down here, and which notes does it use on the way?", ask)
        let two = height()
        #expect(two > one + 10)
        type(String(repeating: "\nmore", count: 40), ask)
        #expect(height() < 160)
        empty(ask)
        #expect(height() == one)
    }

    // MARK: The answer's look

    @Test func answersAreShownAsPlainFormattedText() {
        let text = AskPanelViewController.formatted(
            "## The key\nIt is **G major**, *really*.\n\n- One\n* Two\n1. Three\n"
                + "See [this](https://example.com) and `G5`.")
        #expect(
            text.string
                == "The key\nIt is G major, really.\n•\tOne\n•\tTwo\n1.\tThree\nSee this and G5.")
        func font(_ words: String) -> NSFont? {
            let place = (text.string as NSString).range(of: words)
            return place.length == 0
                ? nil : text.attribute(.font, at: place.location, effectiveRange: nil) as? NSFont
        }
        func isBold(_ words: String) -> Bool {
            font(words)?.fontDescriptor.symbolicTraits.contains(.bold) == true
        }
        #expect(isBold("G major") && isBold("The key") && !isBold("really") && !isBold("One"))
        // A web address can't be clicked, whatever an answer says.
        var links = 0
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) {
            value, _, _ in if value != nil { links += 1 }
        }
        #expect(links == 0)
        // Text that only looks like marks stays as it is.
        #expect(
            AskPanelViewController.formatted("2 * 3 * 4, E5* and F#_x_").string
                == "2 * 3 * 4, E5* and F#_x_")
        #expect(AskPanelViewController.formatted("").string.isEmpty)
    }

    /// The words that can be clicked in an answer about a song with 40 bars, and the bar each goes
    /// to.
    private func barLinks(_ answer: String) -> [String] {
        let text = AskPanelViewController.formatted(answer, bars: 40)
        var found: [String] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) {
            value, range, _ in
            guard let value else { return }
            let bar = BarLinks.bar(of: value).map { "\($0 + 1)" } ?? "?"
            found.append((text.string as NSString).substring(with: range) + " > " + bar)
        }
        return found
    }

    @Test(arguments: [
        ("Start with bar 18, then Bar 21.", ["bar 18 > 18", "Bar 21 > 21"]),
        ("- Bars 17–24: slowly\n- bars 3-4", ["Bars 17–24 > 17", "bars 3-4 > 3"]),
        ("From bars 9 to 12 on", ["bars 9 to 12 > 9"]),
        ("Bars 4 and 20 have F#", ["Bars 4 > 4", "20 > 20"]),
        ("bars 3, 7–8 and 11.", ["bars 3 > 3", "7–8 > 7", "11 > 11"]),
        ("**Bar 12, beat 3:** and bar **13**", ["Bar 12 > 12", "bar 13 > 13"]),
        ("Bar 12’s bass, bar 5's tune", ["Bar 12 > 12", "bar 5 > 5"]),
        // Only bars that are there.
        ("bar 0, bar 40, bar 41, bars 38–44, bars 12–9", ["bar 40 > 40"]),
        ("bars 38, 41 and 40", ["bars 38 > 38", "40 > 40"]),
        // Numbers of something else.
        ("bars 4–8, 10 times, and bars 5 and 3 beats", ["bars 4–8 > 4", "bars 5 > 5"]),
        // As Qwen4 wrote it.
        ("**Bar 17, 19, 21, 23**: high", ["Bar 17 > 17", "19 > 19", "21 > 21", "23 > 23"]),
        ("Bar 12, 60 BPM; bar 5, beat 2 and 3", ["Bar 12 > 12", "bar 5 > 5"]),
        ("Bar 12, 3 notes. 8 bars, a 12-bar blues, crowbar 3, bar 5th, bar 2.5", ["Bar 12 > 12"]),
        ("[bar 7](https://example.com) and [this](https://example.com)", ["bar 7 > 7"]),
    ])
    func barNamesInAnswersBecomeLinks(answer: String, links: [String]) {
        #expect(barLinks(answer) == links)
    }

    private func answerViews(in view: NSView) -> [AnswerView] {
        view.subviews.flatMap { ($0 as? AnswerView).map { [$0] } ?? answerViews(in: $0) }
    }

    /// The middle of these words, in the window.
    private func place(of words: String, in answer: AnswerView) throws -> CGPoint {
        let range = (answer.string as NSString).range(of: words)
        try #require(range.length > 0)
        let screen = answer.firstRect(forCharacterRange: range, actualRange: nil)
        let window = try #require(answer.window)
        let rect = window.convertFromScreen(screen)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow) throws
        -> NSEvent
    {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    /// 1a: it only shows the bar. The cursor, and so what the next question is about, stays.
    @Test func clickingABarInAnAnswerOnlyGoesThere() async throws {
        try setUp()
        let (controller, window, ask) = try open(
            SavedAnswers([says("Hardest: **bar 3**. Leave bar 17 alone.")]))
        defer { tidy(controller) }
        await self.ask("What is hard?", ask)
        type("And then", ask)
        let answer = try #require(answerViews(in: ask.view).first)
        let (song, cursor) = (controller.score.song, controller.score.cursor)
        #expect(controller.score.scoreView.highlight == nil)

        func click(_ words: String) throws {
            let point = try place(of: words, in: answer)
            #expect(window.contentView?.superview?.hitTest(point) === answer)
            // What a window on the screen does before it passes a click on.
            window.makeFirstResponder(answer)
            // The text waits for the button to come up.
            NSApp.postEvent(try mouse(.leftMouseUp, point, window), atStart: true)
            answer.mouseDown(with: try mouse(.leftMouseDown, point, window))
        }
        try click("bar 17")
        #expect(controller.score.scoreView.highlight == nil)
        try click("bar 3")
        let lit = try #require(controller.score.scoreView.highlight)
        controller.score.scoreView.flash(bar: 2)
        #expect(controller.score.scoreView.highlight?.frame == lit.frame)

        #expect(controller.score.song == song && controller.score.cursor == cursor)
        #expect(controller.score.selection == nil && ask.placeLabel.stringValue == "Bar 1")
        #expect(ask.questionBox.string == "And then" && isInBox(window, ask))
    }

    /// A bar deleted since the answer came.
    @Test func aBarThatIsGoneGoesNowhere() async throws {
        try setUp()
        let (controller, _, ask) = try open(SavedAnswers([says("See bar 4.")]))
        defer { tidy(controller) }
        await self.ask("Where?", ask)
        ask.onBarChosen?(4)
        #expect(controller.score.scoreView.highlight == nil)
        ask.onBarChosen?(3)
        #expect(controller.score.scoreView.highlight != nil)
    }

    /// A: blue words, with a line under them only while the pointer is there.
    @Test func aBarNameIsUnderlinedUnderThePointer() async throws {
        try setUp()
        let (controller, window, ask) = try open(SavedAnswers([says("See bar 2 and bar 3 now.")]))
        defer { tidy(controller) }
        await self.ask("Where?", ask)
        let answer = try #require(answerViews(in: ask.view).first)
        func underlined() -> String {
            answer.pointedAt.map { (answer.string as NSString).substring(with: $0) } ?? ""
        }
        #expect(underlined().isEmpty)
        for (words, line) in [("bar 2", "bar 2"), ("bar 3", "bar 3"), ("now", "")] {
            answer.mouseMoved(
                with: try mouse(.mouseMoved, try place(of: words, in: answer), window))
            #expect(underlined() == line)
        }
        #expect(answer.linkTextAttributes?[.foregroundColor] as? NSColor == .linkColor)
        #expect(answer.linkTextAttributes?[.underlineStyle] == nil)
        #expect(answer.isSelectable && !answer.isEditable)
    }

    /// The newest is at the bottom, but a long answer is read from its question on.
    @Test func aLongAnswerIsShownFromItsQuestionOn() async throws {
        try setUp()
        let long = String(repeating: "A long line about the harmony of this song. ", count: 60)
        let (controller, window, ask) = try open(SavedAnswers([says("Short."), says(long)]))
        defer { tidy(controller) }
        let clip = ask.chatScroll.contentView
        func page() -> CGFloat {
            window.layoutIfNeeded()
            return ask.chatScroll.documentView?.frame.height ?? 0
        }
        await self.ask("One?", ask)
        #expect(page() <= clip.bounds.height && page() > 0)
        await self.ask("Two?", ask)
        #expect(page() > clip.bounds.height + 100)
        // Its question is at the top: more than the first answer is above, more below.
        let top = clip.bounds.minY
        #expect(top > 30 && top < page() - clip.bounds.height - 50)
        // It stays there when only the cursor moves.
        press("esc opt+right", in: window)
        window.layoutIfNeeded()
        #expect(ask.placeLabel.stringValue == "Bar 2" && clip.bounds.minY == top)
    }
}
