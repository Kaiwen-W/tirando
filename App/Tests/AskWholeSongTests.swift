import AppKit
import TabKit
import Testing

@testable import TabEditor

/// A question about no bar is about the whole song (S9.15, A and 1a). Saved answers, and settings
/// and a key of its own: never online.
@MainActor
@Suite final class AskWholeSongTests {
    private let suiteName = "TabEditorTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let keys = MemoryKeyStore()
    private let setting: AssistantSetting
    private let yes = SavedAnswers.says("Yes.", sent: 22_768, received: 266)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        setting = AssistantSetting(defaults: defaults, keys: keys)
    }

    private struct Opened {
        let controller: DocumentWindowController
        let window: NSWindow
        let saved: SavedAnswers
        @MainActor var score: ScoreViewController { controller.score }
        @MainActor var ask: AskPanelViewController { controller.sidePanel.ask }
        @MainActor var label: String { ask.placeLabel.stringValue }

        /// Nothing says a bar any more, and the bar can be put back.
        @MainActor var isWholeSong: Bool {
            label == "The whole song" && !isShown(ask.wholeSongButton) && isShown(ask.useBarButton)
        }

        /// The bar can be taken away.
        @MainActor func isAbout(_ bars: String) -> Bool {
            label == bars && isShown(ask.wholeSongButton) && !isShown(ask.useBarButton)
        }

        @MainActor func isShown(_ view: NSView) -> Bool {
            view.window != nil && !view.isHiddenOrHasHiddenAncestor
        }

        @MainActor var isInBox: Bool { window.firstResponder === ask.questionBox }

        @MainActor func press(_ names: String) {
            KeyReplay.press(
                names.split(separator: " ").compactMap { KeyStroke(name: String($0)) }, in: window)
        }

        @MainActor func type(_ text: String) {
            ask.focus()
            ask.questionBox.insertText(text, replacementRange: ask.questionBox.selectedRange())
        }

        @MainActor func ask(_ question: String) async {
            type(question)
            ask.questionBox.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await ask.session.asking?.value
            window.layoutIfNeeded()
        }
    }

    /// Four bars in a window, the cursor in bar 2, with Ask open.
    private func open(
        _ answers: [SavedAnswers.Saved] = [.silence], tracks: Int = 1, isSetUp: Bool = true
    ) throws -> Opened {
        if isSetUp {
            try setting.saveKey("pretend")
            setting.setModels([AssistantModel(id: "gpt-6.2-sol")], for: .openAI)
            setting.provider = .openAI
        }
        var editor = NoteEditor(song: .blank(), track: 0)
        while editor.song.measureHeaders.count < 4 {
            let start = TabCursor(bar: 0, tick: 0, string: 1, voice: 0, beat: nil)
            guard editor.insertBar(after: true, at: start).changed else { break }
        }
        var song = editor.song
        while song.tracks.count < tracks { song.tracks.append(song.tracks[0]) }
        let saved = SavedAnswers(answers)
        let controller = DocumentWindowController(
            song: song, overview: SongOverview(song, fileName: "Untitled"), fileName: "Untitled",
            assistant: AssistantSession(setting: setting, connect: { _ in saved }))
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        controller.score.animatesScrolling = false
        window.makeFirstResponder(controller.score.scoreView)
        controller.showAsk(nil)
        let opened = Opened(controller: controller, window: window, saved: saved)
        opened.press("esc opt+right")
        window.layoutIfNeeded()
        return opened
    }

    private func tidy(_ opened: Opened) {
        opened.controller.close()
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Taking the bar away

    @Test func theBarCanBeTakenAway() async throws {
        let song = try open([yes])
        defer { tidy(song) }
        #expect(song.isAbout("Bar 2") && !song.isInBox)
        song.ask.wholeSongButton.performClick(nil)
        #expect(song.isWholeSong && song.ask.useBarButton.title == "Use bar 2")
        // The next thing to do is to write the question.
        #expect(song.isInBox && song.ask.questionBox.string.isEmpty)
        await song.ask("Which sections come back?")
        let sent = try #require(await song.saved.sent.last)
        #expect(sent.contains("(Nothing is selected, so this is about the whole song.)"))
        #expect(!sent.contains("The cursor is in bar") && !sent.contains("(Selected:"))
        #expect(
            song.ask.shownTexts == ["Which sections come back?", "The whole song", "Yes."])
        #expect(song.ask.placeLines == ["The whole song · about $0.05"])
        #expect(song.isWholeSong)
    }

    @Test func theBarCanBePutBack() async throws {
        let song = try open([yes])
        defer { tidy(song) }
        song.ask.wholeSongButton.performClick(nil)
        song.ask.useBarButton.performClick(nil)
        #expect(song.isAbout("Bar 2") && song.isInBox)
        await song.ask("Why?")
        let sent = try #require(await song.saved.sent.last)
        #expect(sent.contains("(The cursor is in bar 2.)") && !sent.contains("whole song.)"))
    }

    /// The bars stay selected in the tab, for when they are wanted again.
    @Test func selectedBarsCanBeTakenAwayToo() async throws {
        let song = try open([yes])
        defer { tidy(song) }
        song.press("cmd+b shift+opt+right")
        #expect(song.isAbout("Bars 2–3"))
        let selection = try #require(song.score.selection)
        song.ask.wholeSongButton.performClick(nil)
        #expect(song.isWholeSong && song.ask.useBarButton.title == "Use bars 2–3")
        #expect(song.score.selection == selection)
        song.ask.useBarButton.performClick(nil)
        #expect(song.isAbout("Bars 2–3") && song.score.selection == selection)
        await song.ask("Why?")
        #expect(await song.saved.sent.last?.contains("(Selected: bars 2–3.)") == true)
    }

    /// Backspace, only when there is no letter left to delete.
    @Test func backspaceInAnEmptyBoxTakesTheBarAway() throws {
        let song = try open()
        defer { tidy(song) }
        song.type("Hm")
        song.press("delete")
        #expect(song.ask.questionBox.string == "H" && song.isAbout("Bar 2"))
        song.press("delete")
        #expect(song.ask.questionBox.string.isEmpty && song.isAbout("Bar 2"))
        song.press("delete")
        #expect(song.isWholeSong && song.isInBox)
        song.press("delete")
        #expect(song.isWholeSong)
        #expect(song.score.song.measureHeaders.count == 4)
    }

    /// Held down to delete what was written, it stops at the last letter.
    @Test func holdingBackspaceKeepsTheBar() throws {
        let song = try open()
        defer { tidy(song) }
        song.ask.focus()
        func backspace(isHeld: Bool) throws {
            song.ask.questionBox.keyDown(
                with: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: song.window.windowNumber, context: nil,
                        characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}",
                        isARepeat: isHeld, keyCode: 51)))
        }
        try backspace(isHeld: true)
        #expect(song.isAbout("Bar 2"))
        try backspace(isHeld: false)
        #expect(song.isWholeSong)
    }

    @Test func theIdeasNameTheWholeSong() throws {
        let song = try open()
        defer { tidy(song) }
        song.ask.wholeSongButton.performClick(nil)
        let row = try #require(song.ask.ideaRows.last)
        row.performClick(nil)
        #expect(
            song.ask.questionBox.string
                == "Look for mistakes in the whole song, without changing anything")
        song.ask.useBarButton.performClick(nil)
        row.performClick(nil)
        #expect(
            song.ask.questionBox.string
                == "Look for mistakes in this bar, without changing anything")
    }

    /// "This bar" makes no sense once the bar was taken away.
    @Test func theExampleAboutPractisingFollowsTheLabel() throws {
        let song = try open()
        defer { tidy(song) }
        let others = ["Why is this chord progression used?", "What key is this in?"]
        #expect(
            song.ask.exampleButtons.map(\.title) == others + ["How should I practise this bar?"])
        song.ask.wholeSongButton.performClick(nil)
        #expect(
            song.ask.exampleButtons.map(\.title) == others + ["How should I practise this song?"])
        try #require(song.ask.exampleButtons.last).performClick(nil)
        #expect(song.ask.questionBox.string == "How should I practise this song?")
        song.press("esc opt+right")
        #expect(
            song.ask.exampleButtons.map(\.title) == others + ["How should I practise this bar?"])
    }

    // MARK: How long it lasts (1a)

    /// Whatever the player does in the tab with the mouse or the keys names a bar again.
    @Test func movingInTheTabBringsTheBarBack() throws {
        let song = try open()
        defer { tidy(song) }
        let place = song.score.cursor
        let moves: [(name: String, bars: String, move: @MainActor () -> Void)] = [
            (
                "a click on the same spot", "Bar 2",
                {
                    song.score.scoreView.onClick?(
                        .init(bar: 1, tick: place.tick, string: place.string, voice: nil))
                }
            ),
            (
                "a click on another bar", "Bar 4",
                { song.score.scoreView.onClick?(.init(bar: 3, tick: 0, string: 1, voice: nil)) }
            ),
            ("an arrow to another bar", "Bar 3", { song.press("esc opt+left") }),
            ("an arrow in the same bar", "Bar 3", { song.press("esc down") }),
            ("the song's start", "Bar 1", { song.press("esc cmd+up") }),
            ("an arrow that can go no further", "Bar 1", { song.press("esc cmd+up") }),
            ("Select Bar", "Bar 1", { song.press("esc cmd+b") }),
            ("the same bar selected again", "Bar 1", { song.press("cmd+b") }),
            ("a longer selection", "Bars 1–2", { song.press("shift+opt+right") }),
            ("nothing selected any more", "Bar 2", { song.press("esc") }),
            ("Select All", "Bars 1–4", { song.press("cmd+a") }),
            (
                "Go to", "Bar 3",
                { song.score.goTo.onGo?(.init(kind: .bar, title: "Bar 3", detail: nil, bar: 3)) }
            ),
        ]
        for (name, bars, move) in moves {
            song.ask.wholeSongButton.performClick(nil)
            #expect(song.isWholeSong, "\(name)")
            song.window.makeFirstResponder(song.score.scoreView)
            #expect(song.isWholeSong, "\(name)")
            move()
            #expect(song.isAbout(bars), "\(name): \(song.label)")
        }
    }

    /// Also while Ask isn't shown.
    @Test func movingWhileAnotherTabIsOpenCounts() throws {
        let song = try open()
        defer { tidy(song) }
        song.ask.wholeSongButton.performClick(nil)
        song.controller.sidePanel.onTab?(.bar)
        #expect(!song.controller.isAskOpen)
        song.controller.showAsk(nil)
        #expect(song.isWholeSong)
        song.controller.sidePanel.onTab?(.bar)
        #expect(!song.controller.isAskOpen)
        song.controller.focusTab()
        song.press("opt+right")
        song.controller.showAsk(nil)
        #expect(song.isAbout("Bar 3"))
    }

    /// The music, an answer's links, typing in the tab and a new chat don't choose a bar.
    @Test func nothingElseBringsItBack() async throws {
        let song = try open([SavedAnswers.says("See bar 4.", sent: 100, received: 10)], tracks: 2)
        defer { tidy(song) }
        song.press("cmd+b")
        song.ask.wholeSongButton.performClick(nil)
        await song.ask("Where?")
        #expect(song.isWholeSong)
        song.ask.onBarChosen?(3)
        #expect(song.isWholeSong && song.ask.useBarButton.title == "Use bar 2")
        // Playing takes the selection away, and the cursor along.
        song.score.prepareToPlay()
        #expect(song.score.selection == nil && song.isWholeSong)
        song.score.moveWithMusic(to: TabCursor(bar: 2, tick: 0, string: 1, voice: 0, beat: nil))
        #expect(song.isWholeSong && song.ask.useBarButton.title == "Use bar 3")
        let before = song.score.song
        song.press("esc 5")
        #expect(song.score.song != before && song.isWholeSong)
        song.press("cmd+z")
        #expect(song.score.song == before && song.isWholeSong)
        song.ask.newChatButton.performClick(nil)
        #expect(song.isWholeSong && song.ask.session.exchanges.isEmpty)
        let tracks = SongOverview(before, fileName: "Untitled").guitarTracks
        song.score.show(try #require(tracks.last))
        #expect(song.score.editor.track == 1 && song.isWholeSong)
        #expect(song.ask.useBarButton.title == "Use bar 1")
    }

    /// The question is asked again as it was, wherever the cursor is by now.
    @Test func tryAgainIsAboutTheWholeSongToo() async throws {
        let song = try open([.json("{}", status: 401), yes])
        defer { tidy(song) }
        song.ask.wholeSongButton.performClick(nil)
        await song.ask("Why?")
        song.press("esc opt+right")
        #expect(song.isAbout("Bar 3"))
        song.ask.tryAgainButton.performClick(nil)
        await song.ask.session.asking?.value
        #expect(await song.saved.sent.count == 2)
        #expect(await song.saved.sent.last?.contains("about the whole song.)") == true)
        #expect(song.ask.shownTexts == ["Why?", "The whole song", "Yes."])
    }

    // MARK: How it looks

    @Test func theLabelAndItsButtonsFit() throws {
        let song = try open()
        defer { tidy(song) }
        let ask = song.ask
        func isInLine(_ views: [NSView]) -> Bool {
            ask.view.layoutSubtreeIfNeeded()
            let frames = views.map { $0.convert($0.bounds, to: ask.view) }
            return zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
                && frames.allSatisfy { abs($0.midY - frames[0].midY) <= 1.5 }
                && frames.allSatisfy { $0.minX >= 12 && $0.maxX <= ask.view.bounds.width - 12 }
        }
        // The longest there are.
        ask.show(.selection(99...119))
        #expect(ask.placeLabel.stringValue == "Bars 100–120")
        #expect(isInLine([ask.placeLabel, ask.wholeSongButton, ask.ideasButton]))
        #expect(ask.wholeSongButton.toolTip == "Ask about the whole song")
        #expect(
            ask.wholeSongButton.accessibilityLabel()
                == "Ask about the whole song, not bars 100–120")
        ask.wholeSongButton.performClick(nil)
        #expect(ask.useBarButton.title == "Use bars 100–120")
        #expect(isInLine([ask.placeLabel, ask.useBarButton, ask.ideasButton]))
        #expect(ask.useBarButton.frame.width >= ask.useBarButton.intrinsicContentSize.width - 0.5)
        #expect(ask.useBarButton.frame.maxX + 8 < ask.ideasButton.frame.minX)
        // In a narrow panel there is no room for it; a click in the tab still names a bar.
        song.controller.setPanelWidth(SidePanelViewController.narrowestAsk)
        song.window.layoutIfNeeded()
        #expect(song.controller.isAskOpen && ask.view.bounds.width < 230)
        #expect(!song.isShown(ask.useBarButton))
        #expect(isInLine([ask.placeLabel, ask.ideasButton]))
        song.press("esc cmd+b")
        #expect(song.isAbout("Bar 2"))
        #expect(isInLine([ask.placeLabel, ask.wholeSongButton, ask.ideasButton]))
        // The keyboard stays where the question is written.
        #expect(ask.wholeSongButton.refusesFirstResponder && ask.useBarButton.refusesFirstResponder)
    }

    @Test func beforeSomeoneCanAnswerThereIsNoLabel() throws {
        let song = try open(isSetUp: false)
        defer { tidy(song) }
        for view in [song.ask.placeLabel, song.ask.wholeSongButton, song.ask.useBarButton] {
            #expect(!song.isShown(view))
        }
    }

    /// For screenshots.
    @Test(arguments: [("the whole song", "The whole song"), ("bars 2-4", "Bars 2–4")])
    func aSavedChatCanBeAbout(place: String, label: String) async throws {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "whole-song-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(
            """
            {"provider": "openAI", "model": "gpt-6.2-sol", "about": "\(place)", "asks": []}
            """.utf8
        ).write(to: file)
        let saved = try SavedAsk(contentsOf: file)
        defer { saved.tidy() }
        let song = try GP5.read(Array(Data(contentsOf: TestFiles.softSpot)))
        let controller = DocumentWindowController(
            song: song, overview: SongOverview(song, fileName: "Untitled"), fileName: "Untitled",
            assistant: saved.session)
        controller.window?.layoutIfNeeded()
        await saved.play(in: controller)
        #expect(controller.sidePanel.ask.placeLabel.stringValue == label)
        #expect(
            (controller.sidePanel.ask.contextNow?.place == .wholeSong)
                == (label == "The whole song"))
        controller.close()
    }
}
