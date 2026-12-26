import AppKit
import TabKit
import TabRender
import Testing

@testable import TabEditor

/// An edit by the AI (S9.7): the tab is locked while it is prepared, and nothing in the song
/// changes until Keep.
@MainActor
@Suite struct AssistantEditTests {
    private typealias Answers = SavedAnswers
    private let reason = "Locked while the AI prepares a change. Stop unlocks it."
    private let said = "I let the bass notes ring on."

    private var ringing: [Answers.Saved] {
        [Answers.edits(AssistantWindow.ring), Answers.says(said)]
    }

    // MARK: The lock

    @Test func fromTheFirstToolCallNothingChangesTheSongAndEachSaysWhy() async throws {
        let one = try AssistantWindow([Answers.edits(AssistantWindow.ring), .silence])
        defer { one.tidy() }
        one.score.clipboard = TabClipboard()  // the tests never touch the real one
        one.press("esc 5")  // something to undo
        let song = one.score.song
        #expect(song != (try GP5.read(Array(Data(contentsOf: TestFiles.softSpot)))))
        #expect(!one.score.isLocked && !one.isShown(one.score.lockNotice))
        one.send("Make the bass ring on")
        try await one.wait { one.session.isPreparing }
        #expect(one.score.isLocked && one.isShown(one.score.lockNotice))
        #expect(one.session.isThinking && !one.comparison.isOpen)

        func expectRefused(_ what: String, _ act: () -> Void) {
            one.score.clearMessage()
            act()
            #expect(one.score.song == song, "\(what)")
            #expect(one.document.song == song, "\(what)")
            #expect(one.status == reason, "\(what)")
        }
        one.controller.focusTab()
        for key in [
            "7", "delete", "cmd+z", "w", "[", "]", ".", "h", "v", "shift+g", "c", "opt+l", "r",
            "cmd+x", "f 1", "shift+w k", "cmd+[", "shift+cmd+d",
        ] {
            expectRefused(key) { one.press(key) }
        }
        let score = one.score
        expectRefused("redo") { score.redoEdit(nil) }
        expectRefused("paste") { score.paste(nil) }
        expectRefused("insert bar") { score.insertBarAfter(nil) }
        expectRefused("delete bar") { score.deleteBar(nil) }
        expectRefused("chord name") { score.editChordName(nil) }
        expectRefused("lyrics") { score.editLyrics(nil) }
        expectRefused("tuning box") { score.toggleTuningBox() }
        expectRefused("tuning") { score.tuningBox.onTuning?([64, 59, 55, 50, 45, 38]) }
        expectRefused("capo") { score.tuningBox.onCapo?(1) }
        expectRefused("grace note") { #expect(!score.addGrace(fret: 3, join: .plain)) }
        let panel = one.controller.sidePanel.techniques
        expectRefused("technique") { panel.onUse?(.hammer) }
        expectRefused("loudness") { panel.onDynamic?(.f) }
        expectRefused("hit") { panel.onHit?(.knock) }
        expectRefused("bend") { panel.onBendSize?(2) }
        let finger = try #require(Finger.all(of: .left).first)
        expectRefused("finger") { panel.onFinger?(finger) }
        for edit: BarPanelViewController.Edit in [
            .tempo(90), .sectionName("X"), .doubleBar(true), .insertBar(after: true), .deleteBar,
        ] {
            expectRefused("\(edit)") { #expect(one.controller.barPanel.onEdit?(edit) == false) }
        }
        for box in [score.chordField, score.lyricsBox, score.tuningBox, score.graceBox] as [NSView]
        {
            #expect(!one.isShown(box))
        }
        #expect(one.session.isPreparing)
    }

    /// Whatever is in the menus, now or later.
    @Test func noMenuItemChangesALockedSong() async throws {
        let one = try AssistantWindow([Answers.edits(AssistantWindow.ring), .silence])
        defer { one.tidy() }
        one.press("esc 5")
        let song = one.score.song
        one.score.clipboard = TabClipboard()
        one.send("Make the bass ring on")
        try await one.wait { one.session.isPreparing }
        func all(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
        }
        var tried = 0
        for item in all(MainMenu.make()) {
            guard let action = item.action, one.score.responds(to: action) else { continue }
            tried += 1
            one.score.perform(action, with: item)
            #expect(one.score.song == song, "\(item.title)")
        }
        #expect(tried > 60)
        #expect(one.document.song == song && one.session.isPreparing)
    }

    @Test func scrollingPlayingAndSavingStillWork() async throws {
        let one = try AssistantWindow([Answers.edits(AssistantWindow.ring), .silence])
        defer { one.tidy() }
        one.send("Make the bass ring on")
        try await one.wait { one.session.isPreparing }
        one.score.jump(toBar: 40)
        #expect(one.score.topBar == 40)
        one.controller.focusTab()
        one.press("opt+right")
        #expect(one.score.cursor.bar == 1)
        one.press("space")
        #expect(one.score.playback.isPlaying && one.player.isSounding)
        one.press("5")  // refused, so the music goes on
        #expect(one.score.playback.isPlaying)
        one.press("space")
        #expect(!one.score.playback.isPlaying)
        let bytes = try one.document.data(ofType: TabDocument.typeIdentifier)
        #expect(bytes == (try Data(contentsOf: TestFiles.softSpot)))
    }

    @Test func stopUnlocksAtOnce() async throws {
        let call = Answers.edits(AssistantWindow.ring)
        let one = try AssistantWindow([call, .silence, call, .silence])
        defer { one.tidy() }
        let song = one.score.song
        for (round, stop) in [one.ask.stopButton, one.score.lockNotice.stopButton].enumerated() {
            one.send("Make the bass ring on")
            try await one.wait { one.session.isPreparing }
            try await one.waitUntilSent(2 * round + 2)  // the one that is never answered
            one.controller.focusTab()
            one.press("5")
            #expect(one.status == reason)
            stop.performClick(nil)
            #expect(!one.score.isLocked && !one.isShown(one.score.lockNotice))
            #expect(!one.session.isPreparing && !one.session.isThinking)
            #expect(one.status != reason && one.score.song == song)
            #expect(!one.comparison.isOpen)
            await one.session.asking?.value
        }
        one.press("5")
        #expect(one.score.song != song)
    }

    @Test func aFailureUnlocksAndChangesNothing() async throws {
        let one = try AssistantWindow([
            Answers.edits(AssistantWindow.ring), .failure(.notConnectedToInternet),
        ])
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Make the bass ring on")
        #expect(one.ask.shownTexts.last == "There's no internet connection.")
        #expect(!one.score.isLocked && !one.comparison.isOpen && one.score.song == song)
    }

    @Test func aQuestionLocksNothing() async throws {
        let one = try AssistantWindow([Answers.says("In G major.").held])
        defer { one.tidy() }
        let song = one.score.song
        one.send("What key?")
        try await one.wait { one.session.isThinking }
        #expect(!one.score.isLocked)
        one.press("esc 5")
        #expect(one.score.song != song)
        await one.saved.release()
        await one.session.asking?.value
        #expect(!one.comparison.isOpen && one.session.exchanges.last?.edit == nil)
    }

    /// The song may change between the question and the first tool call.
    @Test func anEditMadeWhileItThoughtIsKeptAndTheAIIsTold() async throws {
        let call = Answers.edits(AssistantWindow.ring)
        let one = try AssistantWindow([call.held, call, Answers.says(said)])
        defer { one.tidy() }
        one.send("Make the bass ring on")
        one.press("esc 5")
        let edited = one.score.song
        await one.saved.release()
        await one.session.asking?.value
        #expect(await one.saved.sent.count == 3)
        #expect(await one.saved.sent[1].contains("the player has changed the song"))
        #expect(one.comparison.edit?.proposal.before == edited)
        one.comparison.keepButton.performClick(nil)
        one.score.undoEdit(nil)
        #expect(one.score.song == edited)
    }

    /// Words that are being written are the player's: they go in before the AI's copy is made.
    @Test func wordsBeingWrittenAreSavedFirst() async throws {
        let call = Answers.edits(AssistantWindow.ring)
        let one = try AssistantWindow([call.held, call, Answers.says(said)])
        defer { one.tidy() }
        one.send("Make the bass ring on")
        one.score.editLyrics(nil)
        let box = one.score.lyricsBox.textView
        box.insertText("Hello ", replacementRange: NSRange(location: 0, length: 0))
        await one.saved.release()
        await one.session.asking?.value
        #expect(!one.score.lyricsBox.isOpen)
        let after = try #require(one.comparison.edit?.proposal.after)
        for song in [one.score.song, after] {
            #expect(song.header.lyrics.lines.contains { $0.text == "Hello" })
        }
    }

    // MARK: Keep and Discard

    @Test func keepPutsItInAsOneStep() async throws {
        let one = try AssistantWindow(ringing)
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Make the bass ring on")
        #expect(one.comparison.isOpen && !one.score.isLocked)
        #expect(one.score.song == song && one.document.song == song)
        #expect(!one.document.isDocumentEdited)
        let after = try #require(one.comparison.edit?.proposal.after)

        one.comparison.keepButton.performClick(nil)
        #expect(one.score.song == after && one.document.song == after)
        #expect(one.document.isDocumentEdited && !one.comparison.isOpen)
        #expect(one.score.editor.undoName == "AI Edit")
        #expect(one.session.exchanges.last?.edit?.outcome == .kept)
        // It can be saved, and comes back equal.
        let bytes = try one.document.data(ofType: TabDocument.typeIdentifier)
        #expect(try GP5.read(Array(bytes)) == after)

        one.score.undoEdit(nil)
        #expect(one.score.song == song && !one.document.isDocumentEdited)
        #expect(one.score.editor.undoName == nil)
        one.score.redoEdit(nil)
        #expect(one.score.song == after)
    }

    /// Bars, tempo, capo and tuning too (S9.9): the rest of the window follows, and one ⌘Z takes
    /// all of it back.
    @Test func barsAndSettingsComeInAsOneStepToo() async throws {
        let one = try AssistantWindow([
            Answers.edits(
                #"{"op": "copy_bars", "from_bar": 1, "to_bar": 4, "value": 5}"#,
                #"{"op": "delete_bars", "from_bar": 85, "to_bar": 93}"#,
                #"{"op": "set_tempo", "from_bar": 1, "value": 90}"#,
                #"{"op": "set_capo", "from_bar": 1, "value": 2}"#,
                #"{"op": "set_tuning", "from_bar": 1, "value": "Drop D"}"#),
            Answers.says("Done."),
        ])
        defer { one.tidy() }
        let song = one.score.song
        let sidebar = one.controller.sidebar
        // The cursor is on a bar that goes.
        one.controller.focusTab()
        one.press("cmd+down")
        #expect(one.score.cursor.bar == 88)
        let (summary, tempo) = (sidebar.summary.stringValue, one.score.tempoLabel.stringValue)
        #expect(summary.hasPrefix("89 bars"))
        await one.ask("Shorter, slower, and in drop D")
        #expect(one.comparison.isOpen && one.score.song == song)

        one.comparison.keepButton.performClick(nil)
        #expect(one.score.song.measureHeaders.count == 84)
        #expect(sidebar.summary.stringValue.hasPrefix("84 bars"))
        #expect(one.score.tempoLabel.stringValue.hasPrefix("♩ = 90"))
        #expect(sidebar.trackDetail.stringValue.contains("D A D G B E · capo 2"))
        #expect((0..<84).contains(one.score.cursor.bar))

        one.score.undoEdit(nil)
        #expect(one.score.song == song && one.score.editor.undoName == nil)
        #expect(sidebar.summary.stringValue == summary)
        #expect(one.score.tempoLabel.stringValue == tempo)
    }

    /// The tab usually hides fingers (S9.10): the proposal shows them, and so does the tab once
    /// they are kept, as when one is marked by hand.
    @Test func aFingeringIsSeenBeforeAndAfterKeep() async throws {
        let fingering = [
            Answers.edits(
                #"""
                {"op": "set_fingering", "from_bar": 2, "value": "@1 e3=3 E3=2; @1.5 e5=4; @2.5 e2=2 E2=1; @3 B2=1 D4=4; @3.5 B3=2 G4=3; @4.5 E2=1"}
                """#),
            Answers.says("Second position."),
        ]
        defer { TechniqueSetting.shared.showTabFingering = false }
        func shown(_ layout: TabLayout) -> Int {
            layout.lines.flatMap(\.techniques.fingers).count
        }
        let one = try AssistantWindow(fingering + fingering)
        defer { one.tidy() }
        #expect(!TechniqueSetting.shared.showTabFingering)
        await one.ask("Suggest a fingering for bar 2")
        #expect(one.comparison.summary == "Bar 2: fingering changed on 10 notes")
        #expect(shown(one.comparison.layoutShown) == 10)
        #expect(one.comparison.marksShown.boxes.allSatisfy { $0.kind == .finger })
        #expect(shown(one.score.scoreView.layout) == 0)

        one.comparison.discardButton.performClick(nil)
        #expect(!TechniqueSetting.shared.showTabFingering)
        await one.ask("Again")
        try #require(one.comparison.isOpen)
        one.comparison.keepButton.performClick(nil)
        #expect(TechniqueSetting.shared.showTabFingering)
        #expect(shown(one.score.scoreView.layout) == 10)
    }

    /// Any other edit leaves the tab's look alone.
    @Test func keepingSomethingElseShowsNoFingers() async throws {
        let one = try AssistantWindow(ringing)
        defer { one.tidy() }
        await one.ask("Make the bass ring on")
        #expect(!one.comparison.look.style.showTabFingering)
        one.comparison.keepButton.performClick(nil)
        #expect(!TechniqueSetting.shared.showTabFingering)
    }

    @Test func discardLeavesTheSongEqual() async throws {
        let one = try AssistantWindow(ringing)
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Make the bass ring on")
        one.comparison.discardButton.performClick(nil)
        #expect(!one.comparison.isOpen && one.score.song == song)
        #expect(!one.document.isDocumentEdited && one.score.editor.undoName == nil)
        #expect(one.session.exchanges.last?.edit?.outcome == .discarded)
        await one.ask("Did you?")
        #expect(
            await one.saved.sent.last?.contains("The player discarded your change") == true)
    }

    @Test func keepIsOffWhenTheSongHasChangedSince() async throws {
        let one = try AssistantWindow(ringing)
        defer { one.tidy() }
        await one.ask("Make the bass ring on")
        #expect(one.comparison.keepButton.isEnabled && one.comparison.reason == nil)
        #expect(one.controller.barPanel.onEdit?(.tempo(90)) == true)
        let changed = one.score.song
        #expect(!one.comparison.keepButton.isEnabled)
        #expect(one.comparison.reason == "The song has changed since. Ask again.")
        #expect(one.comparison.discardButton.isEnabled)
        one.comparison.onKeep?()  // whatever way it is reached
        #expect(one.score.song == changed && one.comparison.isOpen)
        // Back to the song it was made for.
        one.score.undoEdit(nil)
        #expect(one.comparison.keepButton.isEnabled && one.comparison.reason == nil)
    }

    @Test func whenNothingChangedTheChatSaysSoWhateverTheAISays() async throws {
        let one = try AssistantWindow([
            Answers.edits(
                #"{"op": "remove_mark", "from_bar": 1, "to_bar": 3, "mark": "thump"}"#),
            Answers.says("Done! I removed the thumps."),
        ])
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Take out the thumps")
        #expect(one.ask.shownTexts.contains("Nothing in the song was changed."))
        #expect(!one.comparison.isOpen && !one.score.isLocked && one.score.song == song)
        #expect(one.session.exchanges.last?.edit == nil)
    }

    @Test func aNewChatAndClosingEndIt() async throws {
        let one = try AssistantWindow([
            Answers.edits(AssistantWindow.ring), Answers.says(said),
            Answers.edits(AssistantWindow.ring), .silence,
        ])
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Make the bass ring on")
        #expect(one.comparison.isOpen)
        one.ask.newChatButton.performClick(nil)
        #expect(!one.comparison.isOpen && one.score.song == song)
        one.send("Make the bass ring on")
        try await one.wait { one.session.isPreparing }
        one.ask.newChatButton.performClick(nil)
        #expect(!one.score.isLocked && one.score.song == song)
    }

    // MARK: Another try

    @Test func aReplyIsComparedWithTheOriginalAndReplacesTheEdit() async throws {
        let one = try AssistantWindow(
            ringing + [
                Answers.edits(
                    #"{"op": "add_mark", "from_bar": 2, "beats": [2], "mark": "thump"}"#),
                Answers.says("Added a thump too.").held,
            ])
        defer { one.tidy() }
        let song = one.score.song
        await one.ask("Make the bass ring on")
        let first = try #require(one.comparison.edit)
        one.send("And a thump in bar 2")
        try await one.wait { one.session.isPreparing }
        // Neither can be pressed while the edit is being changed.
        #expect(one.comparison.edit == first)
        #expect(!one.comparison.keepButton.isEnabled && !one.comparison.discardButton.isEnabled)
        #expect(one.comparison.reason == "Wait for the answer, or press Stop.")
        await one.saved.release()
        await one.session.asking?.value
        let second = try #require(one.comparison.edit)
        #expect(second != first && second.proposal.before == song)
        #expect(
            second.proposal.changes.notes.count == 13 && second.proposal.changes.beats.count == 1)
        #expect(one.session.exchanges.map { $0.edit?.outcome } == [.replaced, .waiting])
        #expect(one.comparison.keepButton.isEnabled)
        one.comparison.keepButton.performClick(nil)
        one.score.undoEdit(nil)
        #expect(one.score.song == song)
    }

    // MARK: Files

    /// Only Save writes a song (R17).
    @Test func nothingInTheAssistantWritesAFile() throws {
        let engine = TestFiles.url("Packages/TabKit/Sources/TabKit/Assistant")
        var files = try FileManager.default.contentsOfDirectory(
            at: engine, includingPropertiesForKeys: nil)
        files += [
            "AssistantSession", "AskPanelViewController", "AskExchangeView", "ComparisonView",
            "AssistantEditing", "ComparisonPlayback",
        ].map { TestFiles.url("App/Sources/\($0).swift") }
        #expect(files.count > 15)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["write(to", "FileManager", "FileHandle", "fopen", "createFile"] {
                #expect(!text.contains(word), "\(file.lastPathComponent): \(word)")
            }
        }
    }
}
