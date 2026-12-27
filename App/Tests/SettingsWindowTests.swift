import AppKit
import TabKit
import TabRender
import Testing

@testable import TabEditor

/// Tirando › Settings… (S7.5, C): every remembered setting on one page, with a sample beside
/// it, and a page of its own for the AI (S9.5, B; more in AssistantSettingTests). Each test has
/// its own settings store and folders, never the real ones.
@MainActor
@Suite final class SettingsWindowTests {
    private let suiteName = "TabEditorTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let root: URL
    private let folders: [URL]
    private let appearance: AppearanceSetting
    private let techniques: TechniqueSetting
    private let rhythm: RhythmSetting
    private let barLengths: BarLengthSetting
    private let exports: ExportSetting
    private let assistant: AssistantSetting
    private var chosen: URL?

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        root = try TestFiles.temporaryFolder()
        folders = ["Downloads", "Desktop", "Documents"].map { [root] in
            root.appendingPathComponent($0)
        }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        appearance = AppearanceSetting(defaults: defaults)
        techniques = TechniqueSetting(defaults: defaults)
        rhythm = RhythmSetting(defaults: defaults)
        barLengths = BarLengthSetting(defaults: defaults)
        exports = ExportSetting(defaults: defaults)
        assistant = AssistantSetting(defaults: defaults, keys: MemoryKeyStore())
    }

    private func tidy() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func settings() throws -> SettingsWindowController {
        let settings = SettingsWindowController(
            appearance: appearance, techniques: techniques, rhythm: rhythm, barLengths: barLengths,
            exports: exports, assistant: assistant,
            place: ExportPlace(
                folder: folders[0], reveal: { _ in }, open: { _ in }, common: folders,
                choose: { [weak self] _, _, done in done(self?.chosen) }))
        try #require(settings.window).layoutIfNeeded()
        return settings
    }

    private func buttons(
        _ row: SettingsWindowController.Row, _ settings: SettingsWindowController
    ) throws -> [NSButton] {
        try #require(settings.choices[row], "\(row)")
    }

    private func isOn(_ buttons: [NSButton]) -> [Bool] { buttons.map { $0.state == .on } }

    private func pick(_ title: String, in settings: SettingsWindowController) throws {
        let menu = try #require(settings.folderPopUp.menu)
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == title }))
    }

    @Test func everySettingIsThereInTheWordsOfTheMenus() throws {
        defer { tidy() }
        let settings = try settings()
        #expect(settings.window?.title == "Tab")
        #expect(settings.appearanceTiles.map(\.title) == ["Match System", "Light", "Dark"])
        #expect(try buttons(.show, settings).map(\.title) == ["Tab", "Staff + Tab"])
        #expect(
            try buttons(.rhythm, settings).map(\.title)
                == RhythmStyle.allCases.map(DocumentWindowController.title(of:)))
        #expect(
            try buttons(.newSections, settings).map(\.title)
                == ["Start on a new line", "Run on in the same line"])
        #expect(try buttons(.barLengths, settings).map(\.title) == ["Quiet", "Beat Ruler"])
        #expect(try buttons(.hits, settings).map(\.title) == ["Full words", "Boxed initials"])
        #expect(
            try buttons(.guitarHits, settings).map(\.title)
                == ["Shapes", "Letters in a ring", "Words"])
        #expect(try isOn(buttons(.guitarHits, settings)) == [false, true, false])
        #expect(settings.fingeringBox.title == "Show fingering on tab")
        #expect(settings.dynamicsBox.title == "Show dynamics")
        #expect(
            settings.folderPopUp.itemTitles
                == ["Downloads", "Desktop", "Documents", "", "Other Folder…"])
        // As the app starts.
        #expect(isOn(settings.appearanceTiles) == [true, false, false])
        #expect(try isOn(buttons(.show, settings)) == [true, false])
        #expect(try isOn(buttons(.rhythm, settings)) == [false, true, false])
        #expect(try isOn(buttons(.newSections, settings)) == [true, false])
        #expect(try isOn(buttons(.barLengths, settings)) == [true, false])
        #expect(try isOn(buttons(.hits, settings)) == [true, false])
        #expect(settings.fingeringBox.state == .off)
        #expect(settings.dynamicsBox.state == .on)
        #expect(settings.folderPopUp.titleOfSelectedItem == "Downloads")
    }

    /// A click changes the setting at once, and the sample with it.
    @Test func everyControlChangesItsSettingAndTheSample() throws {
        defer { tidy() }
        let settings = try settings()
        let sample = settings.sample
        func click(_ button: NSButton, changesSample: Bool = true) {
            let before = sample.layout
            button.performClick(nil)
            #expect((sample.layout != before) == changesSample, "\(button.title)")
        }
        click(try buttons(.rhythm, settings)[0])
        #expect(rhythm.style == .underTab && sample.rhythm == .underTab)
        click(try buttons(.newSections, settings)[1])
        #expect(techniques.sectionsRunOn)
        click(try buttons(.barLengths, settings)[1])
        #expect(barLengths.style == .ruler && sample.barRuler != nil)
        click(try buttons(.barLengths, settings)[0])
        #expect(barLengths.style == .quiet && sample.barRuler == nil)
        #expect(sample.barFlags.count == 1)
        click(try buttons(.hits, settings)[1])
        #expect(techniques.boxedHits)
        for (index, look) in [(0, HitLook.shapes), (2, .words), (1, .letters)] {
            click(try buttons(.guitarHits, settings)[index])
            #expect(techniques.hitLook == look && sample.tabStyle.hitLook == look)
        }
        click(settings.fingeringBox)
        #expect(techniques.showTabFingering)
        click(settings.dynamicsBox)
        #expect(!techniques.showDynamics && settings.dynamicsBox.state == .off)
        #expect(sample.layout.lines.allSatisfy { $0.dynamics.isEmpty })
        click(settings.dynamicsBox)
        #expect(techniques.showDynamics)
        click(try buttons(.show, settings)[1])
        #expect(techniques.showStaff && sample.layout.lines.allSatisfy { $0.staff != nil })
        click(settings.appearanceTiles[2], changesSample: false)
        #expect(appearance.style == .dark)
        #expect(isOn(settings.appearanceTiles) == [false, false, true])
        #expect(try isOn(buttons(.show, settings)) == [false, true])
        #expect(try isOn(buttons(.newSections, settings)) == [false, true])
        // Clicking the one that is on leaves it on.
        settings.appearanceTiles[2].performClick(nil)
        #expect(
            isOn(settings.appearanceTiles) == [false, false, true] && appearance.style == .dark)
    }

    /// The menus and buttons stay, and this window always agrees with them.
    @Test func itFollowsChangesMadeElsewhere() throws {
        defer { tidy() }
        let settings = try settings()
        appearance.style = .light
        techniques.showTabFingering = true
        techniques.showDynamics = false
        techniques.boxedHits = true
        techniques.hitLook = .words
        techniques.sectionsRunOn = true
        rhythm.style = .onNumbers
        barLengths.style = .ruler
        exports.folder = folders[1]
        #expect(isOn(settings.appearanceTiles) == [false, true, false])
        #expect(settings.fingeringBox.state == .on)
        #expect(settings.dynamicsBox.state == .off)
        #expect(try isOn(buttons(.hits, settings)) == [false, true])
        #expect(try isOn(buttons(.guitarHits, settings)) == [false, false, true])
        #expect(try isOn(buttons(.newSections, settings)) == [false, true])
        #expect(try isOn(buttons(.rhythm, settings)) == [false, false, true])
        #expect(try isOn(buttons(.barLengths, settings)) == [false, true])
        #expect(settings.folderPopUp.titleOfSelectedItem == "Desktop")
        #expect(settings.sample.rhythm == .onNumbers)
        #expect(settings.sample.tabStyle == techniques.style)
    }

    @Test func anOpenSongFollowsAtOnce() throws {
        defer { tidy() }
        let document = try TabDocument(
            contentsOf: TestFiles.softSpot, ofType: TabDocument.typeIdentifier)
        let song = DocumentWindowController(
            song: try #require(document.song), overview: try #require(document.overview),
            fileName: "", rhythm: rhythm, techniques: techniques, barLengths: barLengths)
        document.addWindowController(song)
        defer { document.close() }
        let settings = try settings()
        try buttons(.show, settings)[1].performClick(nil)
        #expect(song.staffControl.selectedSegment == 1 && song.score.tabStyle.showNotation)
        try buttons(.barLengths, settings)[1].performClick(nil)
        #expect(song.score.barLengths == .ruler)
        #expect(!document.isDocumentEdited)
    }

    /// The staff shows the rhythm itself, as in the menu and the toolbar.
    @Test func rhythmRestsWhileTheStaffShows() throws {
        defer { tidy() }
        let settings = try settings()
        let rhythms = try buttons(.rhythm, settings)
        #expect(rhythms.allSatisfy(\.isEnabled) && settings.rhythmNote.isHidden)
        techniques.showStaff = true
        #expect(rhythms.allSatisfy { !$0.isEnabled } && !settings.rhythmNote.isHidden)
        #expect(settings.rhythmNote.stringValue == "The staff shows the rhythm itself.")
        #expect(isOn(rhythms) == [false, true, false])
        techniques.showStaff = false
        #expect(rhythms.allSatisfy(\.isEnabled) && settings.rhythmNote.isHidden)
    }

    @Test func theFolderForPDFsCanBeChosen() throws {
        defer { tidy() }
        let settings = try settings()
        try pick("Documents", in: settings)
        #expect(exports.folder?.path == folders[2].path)
        // Cancelled: as it was.
        try pick("Other Folder…", in: settings)
        #expect(exports.folder?.path == folders[2].path)
        #expect(settings.folderPopUp.titleOfSelectedItem == "Documents")
        let tabs = root.appendingPathComponent("Guitar tabs")
        try FileManager.default.createDirectory(at: tabs, withIntermediateDirectories: true)
        chosen = tabs
        try pick("Other Folder…", in: settings)
        #expect(exports.folder?.path == tabs.path)
        #expect(settings.folderPopUp.titleOfSelectedItem == "Guitar tabs")
        #expect(try self.settings().folderPopUp.titleOfSelectedItem == "Guitar tabs")
    }

    /// The whole sample can be seen whatever is chosen. Pictures for review (out/ isn't in git).
    @Test func theSampleFitsWhateverIsChosen() throws {
        defer { tidy() }
        let settings = try settings()
        let window = try #require(settings.window)
        let frame = try #require(settings.sample.superview)
        #expect(
            frame.hitTest(NSPoint(x: frame.frame.midX, y: frame.frame.midY)) !== settings.sample)
        window.layoutIfNeeded()
        let size = window.frame.size
        for staff in [false, true] {
            for (runOn, ruler) in [(false, false), (true, false), (false, true), (true, true)] {
                for style in RhythmStyle.allCases {
                    techniques.showStaff = staff
                    techniques.sectionsRunOn = runOn
                    techniques.showTabFingering = runOn
                    techniques.boxedHits = ruler
                    techniques.hitLook = runOn ? .words : .letters
                    barLengths.style = ruler ? .ruler : .quiet
                    rhythm.style = style
                    window.layoutIfNeeded()
                    #expect(window.frame.size == size, "the window never jumps")
                    let lines = settings.sample.layout.lines
                    let bottom = try #require(lines.last).top + (lines.last?.height ?? 0)
                    let place = frame.convert(
                        settings.sample.pageRect(CGRect(x: 0, y: bottom, width: 1, height: 0)),
                        from: settings.sample)
                    let room = frame.isFlipped ? frame.bounds.maxY - place.maxY : place.minY
                    #expect(
                        room >= 0, "staff \(staff), running on \(runOn), ruler \(ruler), \(style)")
                }
            }
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: look)
                rhythm.style = .aboveAndBelow
                techniques.sectionsRunOn = false
                techniques.showTabFingering = staff
                barLengths.style = .quiet
                techniques.boxedHits = false
                techniques.hitLook = .letters
                try WindowSnapshot.write(
                    window,
                    to: TestFiles.url("out/s75/settings-\(staff ? "staff" : "tab")-\(name).png"))
            }
            // Every other choice.
            techniques.sectionsRunOn = true
            techniques.showTabFingering = true
            techniques.boxedHits = true
            techniques.hitLook = .words
            barLengths.style = .ruler
            rhythm.style = .underTab
            try WindowSnapshot.write(
                window, to: TestFiles.url("out/s75/settings-\(staff ? "staff" : "tab")-other.png"))
        }
    }

    /// Two pages, as in many Mac apps. The Tab page is what it was.
    @Test func theAIHasAPageOfItsOwn() throws {
        defer { tidy() }
        let settings = try settings()
        let window = try #require(settings.window)
        let items = try #require(window.toolbar?.items)
        #expect(window.toolbarStyle == .preference)
        #expect(items.map(\.label) == ["Tab", "AI"] && items.allSatisfy { $0.image != nil })
        #expect(window.toolbar?.selectedItemIdentifier == items[0].itemIdentifier)
        #expect(settings.sample.window === window && settings.assistantPage.view.window == nil)
        window.setFrameOrigin(NSPoint(x: 100, y: 100))
        let (top, height) = (window.frame.maxY, window.frame.height)

        func click(_ item: NSToolbarItem) throws {
            #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        }
        try click(items[1])
        #expect(window.title == "AI" && settings.assistantPage.view.window === window)
        #expect(window.toolbar?.selectedItemIdentifier == items[1].itemIdentifier)
        #expect(settings.sample.window == nil)
        // It gets shorter from below, and no narrower: as high as its settings and the key to
        // the marks need (design A, 540 points).
        #expect(window.frame.maxY == top && window.frame.height < height)
        #expect(window.contentLayoutRect.height == 540)
        #expect(window.frame.width == 800)
        try click(items[0])
        #expect(window.title == "Tab" && window.frame.maxY == top)
        #expect(window.frame.height == height && settings.sample.window === window)
    }

    /// Pictures of every state for review (out/ isn't in git). The window never jumps, and
    /// everything can be read.
    @Test func theAIPageFitsWhateverItSays() throws {
        defer { tidy() }
        let settings = try settings()
        let window = try #require(settings.window)
        settings.show(.ai)
        let page = settings.assistantPage
        let size = window.frame.size
        let states: [(String, AssistantProvider?, AssistantSettingsViewController.Message?)] = [
            ("none", nil, nil), ("openai-new", .openAI, nil), ("checking", .openAI, .checking),
            ("refused", .openAI, .problem(.keyRefused)),
            ("not-allowed", .openAI, .problem(.keyNotAllowed)),
            ("working", .openAI, .works), ("mac-working", .thisMac, .works),
            ("mac-off", .thisMac, .problem(.serverNotRunning("LM Studio"))),
            ("mac-address", .thisMac, .problem(.notThisMac)),
        ]
        for (name, provider, message) in states {
            assistant.provider = provider
            if name == "working" {
                try assistant.saveKey("sk-test")
                assistant.setModels(
                    ["gpt-6.3-astra", "gpt-6.2-sol"].map(AssistantModel.init(id:)), for: .openAI)
            }
            if name == "mac-working" {
                assistant.setModels([AssistantModel(id: "qwen/qwen4-35b-a3b")], for: .thisMac)
            }
            page.message = message
            window.layoutIfNeeded()
            #expect(window.frame.size == size, "\(name)")
            for view in [page.messageLabel, page.privacyNote, page.helpLink] as [NSView]
            where !view.isHiddenOrHasHiddenAncestor {
                let place = page.view.convert(view.bounds, from: view)
                #expect(page.view.bounds.contains(place), "\(name): \(view)")
                #expect(view.frame.height >= view.intrinsicContentSize.height - 0.5, "\(name)")
                #expect(!place.intersects(page.marksKey.frame), "\(name): \(view)")
            }
            #expect(page.view.bounds.contains(page.marksKey.frame), "\(name)")
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                try WindowSnapshot.write(
                    window, to: TestFiles.url("out/s95/app/\(name)-\(look).png"))
            }
        }
    }

    /// The key to the marks (2026-12-25, design A): all six under the settings, also before anybody
    /// is chosen, and then without a gap above them.
    @Test func theAIPageExplainsTheMarks() throws {
        defer { tidy() }
        let settings = try settings()
        let window = try #require(settings.window)
        settings.show(.ai)
        let page = settings.assistantPage
        let words = [
            "Marks in a Proposed Change",
            "Rang before", "How long the note already rings in your song.",
            "Rings on", "How much longer it would ring.",
            "Rings no more", "The part of the note that would go.",
            "Changed", "Something here is different, such as the fret.",
            "Added", "A note, hit or bar that isn’t in your song yet.",
            "Removed", "A note, hit or bar that would go.",
        ]
        func top(_ view: NSView) -> CGFloat {
            page.view.bounds.maxY - page.view.convert(view.bounds, from: view).maxY
        }
        func bottom(_ view: NSView) -> CGFloat { top(view) + view.bounds.height }
        // The settings are where they were before the key came.
        assistant.provider = .openAI
        page.message = .checking
        window.layoutIfNeeded()
        for (view, middle) in [
            (page.providerButtons[0], 38), (page.keyField, 86), (page.modelPopUp, 146),
        ] as [(NSView, CGFloat)] {
            #expect(abs((top(view) + bottom(view)) / 2 - middle) < 2, "\(view)")
        }
        page.message = nil
        for provider in [nil, .openAI, .thisMac] as [AssistantProvider?] {
            assistant.provider = provider
            window.layoutIfNeeded()
            let key = page.marksKey
            #expect(key.window === window && !key.isHiddenOrHasHiddenAncestor)
            #expect(key.labels.map(\.stringValue) == words)
            for (index, label) in key.labels.enumerated() {
                #expect(
                    key.bounds.insetBy(dx: -2, dy: 0).contains(label.frame), "\(label.stringValue)")
                let needed = label.cell?.cellSize(
                    forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 1000))
                #expect(label.frame.height >= (needed?.height ?? 1000) - 0.5)
                for other in key.labels[(index + 1)...] {
                    #expect(!label.frame.intersects(other.frame), "\(label.stringValue)")
                }
            }
            let last = provider == nil ? page.notSetUpNote : page.helpLink
            #expect(
                top(key) - bottom(last) > 8 && top(key) - bottom(last) < 30, "\(provider as Any)")
        }
    }

    // MARK: Prices (S9.14, 2b)

    private static let account = [
        "gpt-6.3-astra", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.1-sol",
        "gpt-6-luna", "gpt-6-sol", "gpt-6-astra",
    ].map(AssistantModel.init(id:))

    /// Settings › AI with OpenAI and these models, and the sheet when it is asked for.
    private func aiPage(
        _ models: [AssistantModel] = SettingsWindowTests.account
    ) throws -> (NSWindow, AssistantSettingsViewController) {
        let settings = try settings()
        settings.show(.ai)
        assistant.provider = .openAI
        try assistant.saveKey("sk-test")
        assistant.setModels(models, for: .openAI)
        let window = try #require(settings.window)
        window.layoutIfNeeded()
        return (window, settings.assistantPage)
    }

    private func type(_ text: String, in field: NSTextField) {
        field.stringValue = text
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    }

    private func leave(_ field: NSTextField) {
        NotificationCenter.default.post(
            name: NSControl.textDidEndEditingNotification, object: field)
    }

    @Test func thePricesAreInASheet() throws {
        defer { tidy() }
        let (window, page) = try aiPage()
        #expect(
            page.pricesButton.title == "Prices…" && !page.pricesButton.isHiddenOrHasHiddenAncestor)
        #expect(page.pricesButton.frame.minX >= page.modelPopUp.frame.maxX)
        window.orderBack(nil)  // a sheet belongs to a window that can be seen
        defer { window.close() }
        page.pricesButton.performClick(nil)
        let sheet = try #require(page.prices)
        #expect(window.attachedSheet === sheet.window)
        // A stray key changes nothing: no price has the keyboard until it is clicked.
        #expect(!(sheet.window.firstResponder is NSText))
        #expect(
            sheet.heading.stringValue == "Prices"
                && sheet.explanation.stringValue
                    == "Dollars per million tokens. OpenAI’s prices of 27 December 2026."
        )
        #expect(
            sheet.rows.map(\.name.stringValue) == [
                "GPT-6.3 Astra", "GPT-6.2 Sol", "GPT-6.2 Astra", "GPT-6.1 Terra", "GPT-6.1 Sol",
                "GPT-6 Luna", "GPT-6 Sol", "GPT-6 Astra",
            ])
        #expect(sheet.rows[1].fields.map(\.stringValue) == ["2.00", "0.10", "10.00"])
        #expect(sheet.rows[5].fields.map(\.stringValue) == ["0.10", "0.01", "0.50"])
        #expect(sheet.rows.allSatisfy { $0.mark.isHidden } && !sheet.builtInButton.isEnabled)
        #expect(sheet.unknownNote.isHidden)
        #expect(sheet.window.defaultButtonCell === sheet.doneButton.cell)
        sheet.doneButton.performClick(nil)
        #expect(window.attachedSheet == nil && page.prices == nil)
        // Return and Esc are Done too, also while a price is being typed.
        for (key, isTyping) in [
            ("return", false), ("esc", false), ("return", true), ("esc", true),
        ] {
            page.pricesButton.performClick(nil)
            let sheet = try #require(page.prices)
            if isTyping { sheet.window.makeFirstResponder(sheet.rows[1].fields[0]) }
            #expect((sheet.window.firstResponder is NSText) == isTyping)
            KeyReplay.press([try #require(KeyStroke(name: key))], in: sheet.window)
            #expect(page.prices == nil && window.attachedSheet == nil, "\(key) \(isTyping)")
        }
        // Tab goes from price to price.
        page.pricesButton.performClick(nil)
        let again = try #require(page.prices)
        for field in [again.rows[0].fields[0], again.rows[0].fields[1]] {
            KeyReplay.press([try #require(KeyStroke(name: "tab"))], in: again.window)
            #expect(field.currentEditor() != nil && again.window.firstResponder is NSText)
        }
        again.doneButton.performClick(nil)
        // A model on this Mac costs nothing.
        assistant.provider = .thisMac
        #expect(page.pricesButton.isHiddenOrHasHiddenAncestor)
    }

    @Test func aPriceCanBeCorrected() throws {
        defer { tidy() }
        let (_, page) = try aiPage()
        page.pricesButton.performClick(nil)
        let sheet = try #require(page.prices)
        let (row, sol) = (sheet.rows[1], AssistantModel(id: "gpt-6.2-sol"))
        type("3,5", in: row.fields[0])
        #expect(assistant.price(of: sol)?.sent == 3.5)
        #expect(!row.mark.isHidden && row.mark.stringValue == "● Changed")
        #expect(sheet.rows.filter { !$0.mark.isHidden }.count == 1 && sheet.builtInButton.isEnabled)
        #expect(row.fields[0].stringValue == "3,5")  // not while it is being typed
        leave(row.fields[0])
        #expect(row.fields[0].stringValue == "3.50")
        // What can't be read changes nothing, and is put right when it is left.
        type("about 3", in: row.fields[0])
        #expect(assistant.price(of: sol)?.sent == 3.5)
        leave(row.fields[0])
        #expect(row.fields[0].stringValue == "3.50")
        // Emptied, it is the one that is built in.
        type("", in: row.fields[0])
        leave(row.fields[0])
        #expect(row.fields[0].stringValue == "2.00" && row.mark.isHidden)
        type("9", in: row.fields[2])
        sheet.builtInButton.performClick(nil)
        #expect(row.fields[2].stringValue == "10.00" && row.mark.isHidden)
        #expect(!sheet.builtInButton.isEnabled && !assistant.hasChangedPrice(sol))
        // Done in the middle of a price keeps it.
        type("0.30", in: row.fields[1])
        sheet.doneButton.performClick(nil)
        #expect(assistant.price(of: sol)?.sentAgain == 0.3)
    }

    @Test func aModelWithoutAPriceIsSaid() throws {
        defer { tidy() }
        let (_, page) = try aiPage([
            AssistantModel(id: "gpt-7-sol"), AssistantModel(id: "gpt-6.2-sol"),
        ])
        page.pricesButton.performClick(nil)
        let sheet = try #require(page.prices)
        #expect(sheet.rows.count == 2)
        let row = sheet.rows[0]
        #expect(row.fields.map(\.stringValue) == ["", "", ""])
        #expect(row.fields.allSatisfy { $0.placeholderString == "Not known" })
        #expect(
            sheet.unknownNote.stringValue
                == "No price known for GPT-7 Sol, so its answers show tokens only.")
        #expect(!sheet.unknownNote.isHidden && row.mark.isHidden)
        for (field, text) in zip(row.fields, ["3", "0.3", "15"]) { type(text, in: field) }
        #expect(sheet.unknownNote.isHidden && !row.mark.isHidden)
        #expect(
            assistant.price(of: AssistantModel(id: "gpt-7-sol"))
                == AssistantPrice(sent: 3, sentAgain: 0.3, received: 15))
    }

    /// Before a key was checked there is no list of models: then the built-in ones.
    @Test func thePricesCanBeSeenWithoutAKey() throws {
        defer { tidy() }
        let (_, page) = try aiPage([])
        #expect(page.pricesButton.isEnabled)
        page.showPrices()
        #expect(page.prices?.rows.count == 8)
        page.showPrices()  // once is enough
        #expect(page.prices?.rows.count == 8)
    }

    /// Pictures for review (out/ isn't in git).
    @Test func thePriceSheetFits() throws {
        defer { tidy() }
        let new = AssistantModel(id: "gpt-7-sol")
        let long = (1...30).map { AssistantModel(id: "gpt-7.\($0)-sol") }
        for (name, models) in [
            ("prices", Self.account), ("unknown", [new] + Self.account), ("many", long),
        ] {
            let (window, page) = try aiPage(models)
            if name == "prices" {
                assistant.setPrice(3, .sent, of: AssistantModel(id: "gpt-6-sol"))
            }
            page.pricesButton.performClick(nil)
            let sheet = try #require(page.prices)
            sheet.window.layoutIfNeeded()
            let content = try #require(sheet.window.contentView)
            #expect(sheet.window.frame.width == 560 && sheet.window.frame.height <= 480, "\(name)")
            for view in [
                sheet.heading, sheet.explanation, sheet.builtInButton, sheet.doneButton,
                sheet.unknownNote,
            ] as [NSView] where !view.isHidden {
                #expect(content.bounds.contains(content.convert(view.bounds, from: view)))
                #expect(view.frame.height >= view.intrinsicContentSize.height - 0.5)
            }
            let visible = try #require(sheet.rows[0].name.enclosingScrollView?.contentView)
            for row in sheet.rows {
                #expect(row.fields.allSatisfy { $0.frame.maxX <= visible.bounds.maxX }, "\(name)")
                #expect(row.name.frame.width >= row.name.intrinsicContentSize.width - 0.5)
                for (field, end) in zip(row.fields, sheet.headings.dropFirst()) {
                    let right = content.convert(field.bounds, from: field).maxX
                    #expect(abs(right - content.convert(end.bounds, from: end).maxX) < 8)
                }
            }
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                sheet.window.appearance = window.appearance
                try WindowSnapshot.write(
                    sheet.window, to: TestFiles.url("out/s914/app/\(name)-\(look).png"),
                    backdrop: .windowBackgroundColor)
                if name == "prices" {
                    try WindowSnapshot.write(
                        window, to: TestFiles.url("out/s914/app/page-\(look).png"))
                }
            }
            sheet.doneButton.performClick(nil)
            assistant.useBuiltInPrices()
        }
    }

    /// The song's menus go on working beside it, and asking again brings back the same window.
    @Test func theAppOpensOneSettingsWindow() throws {
        defer { tidy() }
        let delegate = try #require(NSApp.delegate as? AppDelegate)
        delegate.showSettings(nil)
        let first = try #require(delegate.settingsWindow)
        defer { first.close() }
        #expect(first.window?.isVisible == true && first.window?.canBecomeMain == false)
        #expect(first.window?.canBecomeKey == true)
        first.close()
        delegate.showSettings(nil)
        #expect(delegate.settingsWindow === first && first.window?.isVisible == true)
    }
}
