import AppKit
import TabKit

/// Ask, in the panel down the right of the song window (S9.6, A): a chat about the song, the
/// newest at the bottom, with the box for the next question under it. Nothing is sent until Return.
final class AskPanelViewController: NSViewController, NSPopoverDelegate {
    static let width: CGFloat = 340
    static let examples = examples(wholeSong: false)

    /// The last one is about what the label says.
    static func examples(wholeSong: Bool) -> [String] {
        [
            "Why is this chord progression used?", "What key is this in?",
            "How should I practise this \(wholeSong ? "song" : "bar")?",
        ]
    }

    let session: AssistantSession
    var questionBox: NSTextView { box.textView }
    /// Beside the panel's close button, which places it.
    let newChatButton = NSButton()
    let settingsButton = NSButton(title: "Open Settings…", target: nil, action: nil)
    let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    let tryAgainButton = NSButton(title: "Try Again", target: nil, action: nil)
    let placeLabel = NSTextField(labelWithString: "")
    /// The × on the label: a question about no bar is about the whole song (S9.15, A).
    let wholeSongButton = NSButton()
    /// Beside the label then: "Use bar 17".
    let useBarButton = NSButton()
    let modelLabel = NSTextField(labelWithString: "")
    let tokensLabel = NSTextField(labelWithString: "")
    /// What the chat cost so far (S9.14, C).
    let totalButton = CostButton()
    /// What an amount is made of, under it, and the amount.
    private var popover: (popover: NSPopover, button: CostButton)?
    /// When a click beside the details closed them.
    private var closed: (button: CostButton, at: TimeInterval)?
    /// Goes on while a model on this Mac works.
    private var timer: Timer?
    private(set) var exampleButtons: [NSButton] = []
    /// What can be asked for with one click, always there (S9.10, A).
    let ideasButton = NSPopUpButton(frame: .zero, pullsDown: true)
    /// The same in the empty chat, with what each does, under their headings.
    private(set) var ideaRows: [IdeaRow] = []
    private(set) var ideaHeadings: [NSTextField] = []
    let chatScroll = NSScrollView()
    private let box = QuestionBox()
    private let placeBackdrop = Backdrop(radius: 5) { .ask(light: 0xE0EFFF, dark: 0x1D3B60) }
    private let line = NSBox()
    private let page = Page()
    private let setUpLabel = NSTextField(
        wrappingLabelWithString: "Ask questions about this song. First choose who answers.")
    private var exchanges: [AskExchangeView] = []
    /// The cursor's bar, or the bars selected.
    private var placeInTab = AssistantConversation.Place.wholeSong
    /// The bar was taken away, until the player moves in the tab (S9.15, 1a).
    private var isWholeSong = false
    /// What a question asked now is about.
    private var placeNow: AssistantConversation.Place { isWholeSong ? .wholeSong : placeInTab }

    /// The song, track and bars a question is about.
    var context: (() -> AssistantSession.Context?)?
    /// Gives the keyboard back to the tab.
    var onLeave: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenPrices: (() -> Void)?
    /// A bar named in an answer was clicked, 0-based.
    var onBarChosen: ((Int) -> Void)?

    init(session: AssistantSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
        session.onChange = { [weak self] in self?.refresh() }
    }

    required init?(coder: NSCoder) { nil }

    /// Lays its content out from the top.
    private final class Page: NSView {
        override var isFlipped: Bool { true }
    }

    override func loadView() {
        let root = Page(frame: NSRect(x: 0, y: 0, width: Self.width, height: 600))
        exampleButtons = Self.examples.map { question in
            let button = ExampleButton(question)
            button.target = self
            button.action = #selector(exampleClicked)
            return button
        }
        makeIdeas()
        for (button, action) in [
            (settingsButton, #selector(openSettings)), (stopButton, #selector(stopClicked)),
            (tryAgainButton, #selector(tryAgainClicked)), (newChatButton, #selector(newChat)),
            (wholeSongButton, #selector(takeBarAway)), (useBarButton, #selector(putBarBack)),
        ] {
            button.target = self
            button.action = action
            button.refusesFirstResponder = true
            button.controlSize = .small
        }
        newChatButton.image = NSImage(
            systemSymbolName: "square.and.pencil", accessibilityDescription: "New Chat")
        newChatButton.isBordered = false
        newChatButton.toolTip = "New Chat"
        placeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        placeLabel.textColor = .ask(light: 0x0066D6, dark: 0x4CA6FF)
        wholeSongButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
        wholeSongButton.contentTintColor = placeLabel.textColor
        wholeSongButton.toolTip = "Ask about the whole song"
        useBarButton.font = .systemFont(ofSize: 11)
        useBarButton.contentTintColor = .secondaryLabelColor
        for button in [wholeSongButton, useBarButton] { button.isBordered = false }
        for label in [modelLabel, tokensLabel] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .tertiaryLabelColor
            label.lineBreakMode = .byTruncatingMiddle
        }
        connect(totalButton)
        setUpLabel.alignment = .center
        setUpLabel.textColor = .secondaryLabelColor
        line.boxType = .separator
        chatScroll.documentView = page
        chatScroll.drawsBackground = false
        chatScroll.hasVerticalScroller = true
        chatScroll.autohidesScrollers = true
        chatScroll.automaticallyAdjustsContentInsets = false
        box.onSend = { [weak self] in self?.send() }
        box.onLeave = { [weak self] in self?.leave() }
        box.onChange = { [weak self] in self?.view.needsLayout = true }
        box.onDeleteNothing = { [weak self] in self?.setWholeSong(true) }
        for view in ideaHeadings + ideaRows + exampleButtons as [NSView] { page.addSubview(view) }
        for view in [
            chatScroll, line, placeBackdrop, placeLabel, wholeSongButton, useBarButton, ideasButton,
            box, modelLabel, tokensLabel, totalButton, setUpLabel, settingsButton,
        ] {
            root.addSubview(view)
        }
        view = root
        namePlace()
        refresh()
    }

    // MARK: What it shows

    /// The cursor or the selection moved, or Ask was opened.
    func show(_ place: AssistantConversation.Place) {
        session.lookAtSettings()
        guard placeInTab != place else { return }
        placeInTab = place
        namePlace()
        if isViewLoaded { view.needsLayout = true }
    }

    /// The player clicked, moved or selected in the tab, even where the cursor was already: the
    /// next question is about that place again (S9.15, 1a).
    func placedByHand() { setWholeSong(false) }

    private func setWholeSong(_ isWhole: Bool) {
        guard isWholeSong != isWhole else { return }
        isWholeSong = isWhole
        namePlace()
        if isViewLoaded { self.place() }
    }

    private func namePlace() {
        placeLabel.stringValue = Self.name(of: placeNow)
        placeLabel.toolTip =
            isWholeSong
            ? "The next question is about the whole song"
            : "What “this bar” means: the bar of the cursor, or the bars selected"
        let name = Self.name(of: placeInTab)
        let bars = name.prefix(1).lowercased() + name.dropFirst()
        useBarButton.title = "Use \(bars)"
        wholeSongButton.setAccessibilityLabel("Ask about the whole song, not \(bars)")
        for (button, question) in zip(exampleButtons, Self.examples(wholeSong: isWholeSong)) {
            button.title = question
        }
    }

    /// What a question asked now would be sent with.
    var contextNow: AssistantSession.Context? {
        guard var now = context?() else { return nil }
        if isWholeSong { now.place = .wholeSong }
        return now
    }

    static func name(of place: AssistantConversation.Place) -> String {
        switch place {
        case .cursor(let bar): "Bar \(bar + 1)"
        case .selection(let bars) where bars.count == 1: "Bar \(bars.lowerBound + 1)"
        case .selection(let bars): "Bars \(bars.lowerBound + 1)–\(bars.upperBound + 1)"
        case .wholeSong: "The whole song"
        }
    }

    /// What can be read in the chat, from top to bottom.
    var shownTexts: [String] {
        exchanges.flatMap(\.texts)
            + (setUpLabel.isHidden ? [] : [setUpLabel.stringValue])
    }

    /// Puts the cursor in the question box.
    func focus() {
        guard session.isSetUp else { return }
        view.window?.makeFirstResponder(questionBox)
        box.needsDisplay = true
    }

    /// Only shows it: the question being written, and what it is about, stay (1a).
    private func go(toBar bar: Int) {
        onBarChosen?(bar)
        focus()
    }

    private func refresh() {
        guard isViewLoaded else { return }
        let isSetUp = session.isSetUp
        let buttons = AskExchangeView.Buttons(
            stop: stopButton, tryAgain: tryAgainButton, settings: settingsButton)
        var (isNew, hasMoved) = (false, false)
        let all = session.exchanges
        let bars = context?()?.song.measureHeaders.count ?? 0
        while exchanges.count > all.count { exchanges.removeLast().removeFromSuperview() }
        for (index, exchange) in all.enumerated() {
            if index == exchanges.count {
                let view = AskExchangeView(
                    exchange, buttons: buttons, isShown: index == session.shownIndex, bars: bars,
                    onLook: { [weak self] in self?.session.look(at: index) },
                    onBar: { [weak self] in self?.go(toBar: $0) })
                connect(view.costButton)
                page.addSubview(view)
                exchanges.append(view)
                isNew = true
            } else if exchanges[index].exchange != exchange {
                exchanges[index].show(
                    exchange, buttons: buttons, isShown: index == session.shownIndex, bars: bars)
                isNew = true
            } else if exchanges[index].isShown != (index == session.shownIndex) {
                // Looking at an edit again leaves the chat where it was scrolled to.
                exchanges[index].show(
                    exchange, buttons: buttons, isShown: index == session.shownIndex, bars: bars)
                hasMoved = true
            }
            exchanges[index].show(
                seconds: session.seconds(at: index), cost: session.cost(at: index))
        }
        if !isSetUp, settingsButton.superview !== view { view.addSubview(settingsButton) }
        settingsButton.controlSize = isSetUp ? .small : .regular
        // In the chat they are where the last question put them.
        for button in [stopButton, tryAgainButton] where button.superview?.superview == nil {
            button.removeFromSuperview()
        }
        if isSetUp, settingsButton.superview === view { settingsButton.removeFromSuperview() }
        setUpLabel.isHidden = isSetUp
        for view in [
            line, placeBackdrop, placeLabel, ideasButton, box, modelLabel, tokensLabel,
        ] as [NSView] {
            view.isHidden = !isSetUp
        }
        for view in ideaHeadings + ideaRows + exampleButtons as [NSView] {
            view.isHidden = !isSetUp || !all.isEmpty
        }
        showWarnings()
        newChatButton.isEnabled = !all.isEmpty
        modelLabel.stringValue = session.modelLine
        modelLabel.toolTip = session.modelLine
        let cost = session.cost()
        tokensLabel.stringValue = "· \(tokens)" + (cost == nil ? "" : " ·")
        totalButton.show(isSetUp ? cost : nil)
        if let popover, content(of: popover.button) != details?.content { closeDetails() }
        runTimer()
        if isNew || hasMoved { place() }
        if isNew { showNewest() }
        view.needsLayout = true
    }

    // MARK: Layout

    override func viewDidLayout() {
        super.viewDidLayout()
        place()
    }

    private func place() {
        let bounds = view.bounds
        guard bounds.width > 0 else { return }
        let inner = bounds.width - 24
        // From the bottom up.
        var bottom = bounds.height - 7
        if session.isSetUp {
            placeBottomLine(y: bottom - 14, width: inner + 4)
            bottom -= 15
            let height = box.neededHeight(width: inner + 2)
            box.frame = NSRect(x: 11, y: bottom - 6 - height, width: inner + 2, height: height)
            box.needsDisplay = true
            placeLabelLine(y: box.frame.minY - 7 - 18, width: bounds.width)
            bottom = placeBackdrop.frame.minY - 9
            line.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: 1)
        } else {
            for button in [wholeSongButton, useBarButton] { button.isHidden = true }
            let width = min(240, inner)
            let height =
                setUpLabel.cell?.cellSize(
                    forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)
                ).height ?? 34
            settingsButton.sizeToFit()
            let button = settingsButton.frame.size
            let needed = height + 12 + button.height
            // In the middle, or under a chat that was there already.
            let top =
                exchanges.isEmpty
                ? ((bounds.height - needed) / 2).rounded() : bounds.height - needed - 14
            setUpLabel.frame = NSRect(
                x: (bounds.width - width) / 2, y: top, width: width, height: height)
            settingsButton.frame.origin = CGPoint(
                x: ((bounds.width - button.width) / 2).rounded(), y: top + height + 12)
            bottom = exchanges.isEmpty ? 0 : top - 10
        }
        let wasAtEnd = isAtEnd
        chatScroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bottom))
        placeChat(width: bounds.width)
        if wasAtEnd { scroll(to: .greatestFiniteMagnitude) }
    }

    /// What the next question is about, and Ideas at the right.
    private func placeLabelLine(y: CGFloat, width: CGFloat) {
        ideasButton.sizeToFit()
        let ideas = ideasButton.frame.size
        ideasButton.frame.origin = CGPoint(
            x: width - 12 - ideas.width, y: (y + 9 - ideas.height / 2).rounded())
        placeLabel.sizeToFit()
        placeLabel.frame.origin = CGPoint(x: 17, y: y + 2)
        wholeSongButton.isHidden = isWholeSong
        wholeSongButton.frame = NSRect(x: placeLabel.frame.maxX, y: y, width: 18, height: 18)
        placeBackdrop.frame = NSRect(
            x: 12, y: y, width: placeLabel.frame.width + (isWholeSong ? 10 : 24), height: 18)
        useBarButton.sizeToFit()
        useBarButton.frame = NSRect(
            x: placeBackdrop.frame.maxX + 8, y: y, width: useBarButton.frame.width, height: 18)
        // In a narrow panel a click in the tab still brings the bar back.
        useBarButton.isHidden =
            !isWholeSong || useBarButton.frame.maxX + 8 >= ideasButton.frame.minX
    }

    /// The model, the tokens and the cost on one line. A long name is shortened, never a number.
    private func placeBottomLine(y: CGFloat, width: CGFloat) {
        for view in [modelLabel, tokensLabel, totalButton] as [NSControl] { view.sizeToFit() }
        let cost = totalButton.isHidden ? 0 : totalButton.frame.width
        let name = min(modelLabel.frame.width, width - tokensLabel.frame.width - cost)
        modelLabel.frame = NSRect(x: 10, y: y, width: name, height: 14)
        tokensLabel.frame.origin = CGPoint(x: modelLabel.frame.maxX, y: y)
        totalButton.frame.origin = CGPoint(
            x: tokensLabel.frame.maxX, y: tokensLabel.frame.midY - totalButton.frame.height / 2)
    }

    /// A short chat sits low, next to the box.
    private func placeChat(width: CGFloat) {
        let inner = width - 24
        let heights = exchanges.map { $0.arrange(width: inner) }
        let ideas = exchanges.isEmpty ? arrangeIdeas(width: inner) : 0
        let examples = ideas + CGFloat(exampleButtons.count) * 35 - 6
        let content =
            exchanges.isEmpty
            ? examples : heights.reduce(0, +) + CGFloat(heights.count - 1) * 14
        let height = max(chatScroll.contentSize.height, content + 13)
        page.frame = NSRect(x: 0, y: 0, width: width, height: height)
        var y = height - 8 - content
        if exchanges.isEmpty {
            for view in ideaHeadings + ideaRows as [NSView] { view.frame.origin.y += y }
            y += ideas
        }
        for button in exampleButtons where exchanges.isEmpty {
            button.frame = NSRect(x: 12, y: y, width: inner, height: 29)
            y += 35
        }
        for (exchange, height) in zip(exchanges, heights) {
            exchange.frame = NSRect(x: 12, y: y, width: inner, height: height)
            y += height + 14
        }
    }

    private var isAtEnd: Bool {
        page.frame.height - chatScroll.contentView.bounds.maxY < 2
    }

    /// The end of the chat; from its question on when the newest answer is longer than the panel.
    private func showNewest() {
        guard let newest = exchanges.last else { return }
        scroll(to: newest.frame.minY - 5)
    }

    private func scroll(to y: CGFloat) {
        let most = max(0, page.frame.height - chatScroll.contentView.bounds.height)
        chatScroll.contentView.scroll(to: CGPoint(x: 0, y: min(max(0, y), most)))
        chatScroll.reflectScrolledClipView(chatScroll.contentView)
    }

    // MARK: Cost and time (S9.14)

    private var tokens: String {
        "\(session.tokens.formatted(.number.locale(.init(identifier: "en_GB")))) tokens"
    }

    /// "GPT-6.2 Sol · 69,599 tokens · about $0.07"
    var bottomLine: String {
        ([session.modelLine, tokens] + (session.cost().map { [$0.words] } ?? []))
            .joined(separator: " · ")
    }

    /// What stands under each question: "Bars 1–8 · about $0.06".
    var placeLines: [String] { exchanges.map(\.placeLine) }
    /// Those that can be clicked.
    var costButtons: [CostButton] { exchanges.map(\.costButton).filter { !$0.isHidden } }
    /// While they are open.
    var details: CostDetails? { popover?.popover.contentViewController as? CostDetails }

    private func connect(_ button: CostButton) {
        button.target = self
        button.action = #selector(costClicked)
        button.wasJustClosed = { [weak self] button in
            guard let closed = self?.closed, closed.button === button else { return false }
            return ProcessInfo.processInfo.systemUptime - closed.at < 0.2
        }
    }

    private func content(of button: CostButton) -> CostDetails.Content? {
        if button === totalButton { return session.cost() }
        return exchanges.firstIndex { $0.costButton === button }.flatMap { session.cost(at: $0) }
    }

    @objc private func costClicked(_ sender: CostButton) {
        let isOpen = popover?.button === sender
        closeDetails()
        guard !isOpen, let content = content(of: sender) else { return }
        let details = CostDetails(content)
        details.onClose = { [weak self] in self?.closeDetails() }
        details.onOpenPrices = { [weak self] in self?.onOpenPrices?() }
        let popover = NSPopover()
        popover.contentViewController = details
        popover.behavior = .transient
        popover.delegate = self
        self.popover = (popover, sender)
        popover.show(
            relativeTo: sender.bounds, of: sender,
            preferredEdge: sender === totalButton ? .minY : .maxY)
    }

    private func closeDetails() {
        guard let (popover, _) = popover else { return }
        self.popover = nil
        popover.close()
    }

    /// A click beside them.
    func popoverWillClose(_ notification: Notification) {
        guard let popover, popover.popover === notification.object as? NSPopover else { return }
        closed = (popover.button, ProcessInfo.processInfo.systemUptime)
        self.popover = nil
    }

    /// Esc closes the details first.
    private func leave() {
        if popover == nil { onLeave?() } else { closeDetails() }
    }

    /// The time of a model on this Mac is counting up.
    var isCounting: Bool { timer != nil }

    private func runTimer() {
        let isWorking =
            session.isThinking && session.seconds(at: session.exchanges.count - 1) != nil
        guard isWorking != isCounting else { return }
        timer?.invalidate()
        timer = nil
        guard isWorking else { return }
        // Ends with the answer, and when the song closes.
        let new = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Also while the chat is scrolled or a menu is open.
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    /// Only the newest answer can still be on its way.
    func tick() {
        guard let last = exchanges.indices.last else { return }
        exchanges[last].show(seconds: session.seconds(at: last), cost: session.cost(at: last))
    }

    // MARK: Ideas

    private func makeIdeas() {
        ideasButton.controlSize = .small
        ideasButton.font = .systemFont(ofSize: 11.5)
        ideasButton.refusesFirstResponder = true
        ideasButton.toolTip = "Requests that are ready to use: each is put in the box"
        let menu = NSMenu()
        menu.addItem(withTitle: "Ideas", action: nil, keyEquivalent: "")
        for (index, group) in AssistantExtra.Group.allCases.enumerated() {
            let heading = NSTextField(labelWithString: group.title)
            heading.font = .systemFont(ofSize: 11, weight: .semibold)
            heading.textColor = .tertiaryLabelColor
            ideaHeadings.append(heading)
            if index > 0 { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: group.title))
            for extra in group.extras {
                let row = IdeaRow(extra)
                row.target = self
                row.action = #selector(ideaClicked)
                ideaRows.append(row)
                let item = NSMenuItem(
                    title: extra.title, action: #selector(ideaChosen), keyEquivalent: "")
                item.target = self
                item.image = extra.icon
                item.representedObject = extra
                item.toolTip = extra.explanation
                menu.addItem(item)
            }
        }
        ideasButton.menu = menu
    }

    private func showWarnings() {
        for row in ideaRows { row.warning = row.extra.warning(isLocal: session.isLocal) }
        for item in ideasButton.menu?.items ?? [] {
            guard let extra = item.representedObject as? AssistantExtra else { continue }
            item.subtitle = extra.warning(isLocal: session.isLocal)
        }
    }

    /// Places them from 0 down, and gives their height with the room under them.
    private func arrangeIdeas(width: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for (heading, group) in zip(ideaHeadings, AssistantExtra.Group.allCases) {
            heading.sizeToFit()
            heading.frame.origin = CGPoint(x: 18, y: y)
            y += 17
            for row in ideaRows where row.extra.group == group {
                row.frame = NSRect(x: 12, y: y, width: width, height: 0)
                row.frame.size.height = row.neededHeight
                y = row.frame.maxY
            }
            y += 7
        }
        return y + 3
    }

    @objc private func ideaClicked(_ sender: IdeaRow) { ask(for: sender.extra) }

    @objc private func ideaChosen(_ sender: NSMenuItem) {
        if let extra = sender.representedObject as? AssistantExtra { ask(for: extra) }
    }

    /// Only fills in the box, so it can be changed first (1b).
    private func ask(for extra: AssistantExtra) {
        box.fill(with: extra.request(for: placeNow))
        focus()
    }

    // MARK: Buttons and keys

    private func send() {
        let question = questionBox.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !session.isThinking, let context = contextNow else { return }
        box.start(with: "")
        session.ask(question, context)
    }

    @objc private func takeBarAway() {
        setWholeSong(true)
        focus()
    }

    @objc private func putBarBack() {
        setWholeSong(false)
        focus()
    }

    /// "Look again", for each edit that isn't shown now.
    var lookButtons: [NSButton] { exchanges.compactMap(\.lookButton) }

    /// Only fills in the box, so it can be changed first.
    @objc private func exampleClicked(_ sender: NSButton) {
        box.start(with: sender.title)
        focus()
    }

    @objc private func stopClicked() { session.stop() }

    @objc private func tryAgainClicked() {
        if let context = context?() { session.tryAgain(context) }
    }

    @objc private func newChat() {
        session.startNewChat()
        focus()
    }

    @objc private func openSettings() { onOpenSettings?() }

    /// Esc while an answer is selected.
    override func cancelOperation(_ sender: Any?) { leave() }
}

/// An example question: a quiet outlined row over the whole width.
private final class ExampleButton: NSButton {
    init(_ question: String) {
        super.init(frame: .zero)
        title = question
        isBordered = false
        refusesFirstResponder = true
        toolTip = "Puts this question in the box"
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        if isHighlighted {
            NSColor.quaternaryLabelColor.setFill()
            outline.fill()
        }
        NSColor.separatorColor.setStroke()
        outline.stroke()
        let words = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        let height = words.size().height
        words.draw(
            with: NSRect(
                x: 10, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - 20,
                height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
