import AppKit
import TabKit

/// Settings › AI › Prices… (S9.14, 2b): what each model costs, in dollars for a million tokens.
/// A change works at once, also for the answers that are already in a chat.
@MainActor
final class PricesSheet: NSObject, NSTextFieldDelegate {
    /// A model and its three prices.
    @MainActor final class Row {
        let model: AssistantModel
        let name: NSTextField
        let mark = NSTextField(labelWithString: "● Changed")
        /// In the order of `AssistantSetting.PriceField.allCases`.
        let fields: [NSTextField]

        fileprivate init(_ model: AssistantModel) {
            self.model = model
            name = NSTextField(labelWithString: model.name)
            name.lineBreakMode = .byTruncatingMiddle
            mark.font = .systemFont(ofSize: 11, weight: .semibold)
            mark.textColor = .controlAccentColor
            fields = zip(AssistantSetting.PriceField.allCases, PricesSheet.titles.dropFirst()).map {
                _, title in
                let field = NSTextField()
                field.alignment = .right
                field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                field.bezelStyle = .roundedBezel
                field.controlSize = .small
                field.cell?.usesSingleLineMode = true
                field.cell?.isScrollable = true
                field.placeholderString = "Not known"
                field.setAccessibilityLabel("\(model.name), \(title.lowercased())")
                return field
            }
        }
    }

    /// The rows, on stripes, with a line around each price that was changed.
    private final class Table: NSView {
        var changed: [NSRect] = [] { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let colors = NSColor.alternatingContentBackgroundColors
            for index in 0..<Int((bounds.height / PricesSheet.rowHeight).rounded(.up)) {
                colors[index % colors.count].setFill()
                NSRect(
                    x: 0, y: CGFloat(index) * PricesSheet.rowHeight, width: bounds.width,
                    height: PricesSheet.rowHeight
                ).fill()
            }
            NSColor.controlAccentColor.setStroke()
            for place in changed {
                let line = NSBezierPath(
                    roundedRect: place.insetBy(dx: -1.5, dy: -1.5), xRadius: 6.5, yRadius: 6.5)
                line.lineWidth = 2
                line.stroke()
            }
        }
    }

    /// Has the keyboard at first, so that a stray key doesn't change a price.
    private final class Page: NSView {
        var onDone: (() -> Void)?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }

        override func doCommand(by selector: Selector) {
            if PricesSheet.endsIt(selector) {
                onDone?()
            } else if selector == #selector(insertTab) {
                window?.selectKeyView(following: self)
            } else {
                super.doCommand(by: selector)
            }
        }
    }

    fileprivate static let titles = ["Model", "Sent", "Sent again", "Received"]
    private static let rowHeight: CGFloat = 29
    private static let size = (width: CGFloat(560), margin: CGFloat(20))
    private static let field = NSSize(width: 74, height: 22)
    /// More of them are scrolled.
    private static let mostRows = 9

    let window: NSWindow
    let heading = NSTextField(labelWithString: "Prices")
    let explanation = SettingsWindowController.note(
        "Dollars per million tokens. OpenAI’s prices of \(AssistantPrice.date).")
    let headings = PricesSheet.titles.map { SettingsWindowController.note($0) }
    let unknownNote = SettingsWindowController.note("")
    let builtInButton = NSButton(title: "Use Built-in Prices", target: nil, action: nil)
    let doneButton = NSButton(title: "Done", target: nil, action: nil)
    let rows: [Row]
    var onDone: (() -> Void)?

    private let setting: AssistantSetting
    private let table = Table()

    init(_ models: [AssistantModel], setting: AssistantSetting) {
        self.setting = setting
        rows = models.map(Row.init)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.size.width, height: 400),
            styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = "Prices"
        window.isReleasedWhenClosed = false
        for row in rows { for field in row.fields { field.delegate = self } }
        builtInButton.target = self
        builtInButton.action = #selector(useBuiltIn)
        doneButton.target = self
        doneButton.action = #selector(done)
        doneButton.keyEquivalent = "\r"
        heading.font = .systemFont(ofSize: 13, weight: .bold)
        let page = makePage()
        page.onDone = { [weak self] in self?.done() }
        window.setContentSize(page.frame.size)
        window.contentView = page
        window.initialFirstResponder = page
        // Tab goes through the prices, row by row.
        let stops = [page] + rows.flatMap(\.fields) + [builtInButton, doneButton]
        for (view, next) in zip(stops, stops.dropFirst() + [page]) { view.nextKeyView = next }
        for row in rows { showPrices(of: row) }
        showMarks()
    }

    // MARK: What it shows

    private func showPrices(of row: Row, except edited: NSTextField? = nil) {
        for (field, price) in zip(row.fields, AssistantSetting.PriceField.allCases)
        where field !== edited {
            field.stringValue =
                setting.price(price, of: row.model).map(AssistantSetting.text) ?? ""
        }
    }

    private func showMarks() {
        var changed: [NSRect] = []
        for row in rows {
            row.mark.isHidden = !setting.hasChangedPrice(row.model)
            for (field, price) in zip(row.fields, AssistantSetting.PriceField.allCases)
            where setting.hasChangedPrice(price, of: row.model) {
                changed.append(field.frame)
            }
        }
        table.changed = changed
        builtInButton.isEnabled = setting.hasChangedPrices
        let unknown = rows.filter { setting.price(of: $0.model) == nil }.map(\.model.name)
        unknownNote.isHidden = unknown.isEmpty
        let names =
            unknown.count > 3
            ? "\(unknown.count) models"
            : unknown.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        unknownNote.stringValue =
            "No price known for \(names), so \(unknown.count == 1 ? "its" : "their") answers "
            + "show tokens only."
    }

    // MARK: What it changes

    private func place(of field: Any?) -> (Row, AssistantSetting.PriceField)? {
        for row in rows {
            if let index = row.fields.firstIndex(where: { $0 === field as? NSTextField }) {
                return (row, AssistantSetting.PriceField.allCases[index])
            }
        }
        return nil
    }

    /// What can't be read as a price changes nothing.
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let (row, price) = place(of: field)
        else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        let dollars = AssistantSetting.dollars(from: text)
        guard text.isEmpty || dollars != nil else { return }
        setting.setPrice(dollars, price, of: row.model)
        showMarks()
    }

    /// As it was understood.
    func controlTextDidEndEditing(_ notification: Notification) {
        if let (row, _) = place(of: notification.object) { showPrices(of: row) }
    }

    /// Return and Esc are both Done: a price counts from when it is typed.
    private static func endsIt(_ selector: Selector) -> Bool {
        selector == #selector(NSResponder.insertNewline)
            || selector == #selector(NSResponder.cancelOperation)
    }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
        guard Self.endsIt(selector) else { return false }
        done()
        return true
    }

    @objc private func useBuiltIn() {
        window.makeFirstResponder(nil)
        setting.useBuiltInPrices()
        for row in rows { showPrices(of: row) }
        showMarks()
    }

    @objc private func done() {
        window.makeFirstResponder(nil)
        onDone?()
    }

    // MARK: Layout

    private func makePage() -> Page {
        let page = Page()
        let (width, margin) = Self.size
        let inner = width - margin * 2
        func add(_ view: NSView, x: CGFloat, y: CGFloat, to parent: NSView? = nil) {
            (view as? NSControl)?.sizeToFit()
            view.frame.origin = CGPoint(x: x, y: y)
            (parent ?? page).addSubview(view)
        }
        add(heading, x: margin - 2, y: 16)
        add(explanation, x: margin - 2, y: 36)
        /// Where the prices of a column end, in the table.
        let ends = [inner - 188, inner - 98, inner - 8]
        for (label, end) in zip(headings, [nil] + ends) {
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            add(label, x: margin + 6, y: 64)
            if let end { label.frame.origin.x = margin + end - label.frame.width }
        }

        table.frame.size = NSSize(width: inner, height: CGFloat(rows.count) * Self.rowHeight)
        for (index, row) in rows.enumerated() {
            let middle = (CGFloat(index) + 0.5) * Self.rowHeight
            add(row.mark, x: 0, y: 0, to: table)
            add(row.name, x: 6, y: 0, to: table)
            // A long name leaves room for the mark and the prices.
            row.name.frame.size.width = min(
                row.name.frame.width, ends[0] - Self.field.width - row.mark.frame.width - 24)
            row.mark.frame.origin.x = row.name.frame.maxX + 6
            for label in [row.name, row.mark] {
                label.frame.origin.y = (middle - label.frame.height / 2).rounded()
            }
            for (field, end) in zip(row.fields, ends) {
                field.frame = NSRect(
                    x: end - Self.field.width, y: (middle - Self.field.height / 2).rounded(),
                    width: Self.field.width, height: Self.field.height)
                table.addSubview(field)
            }
        }
        let scroll = NSScrollView(
            frame: NSRect(
                x: margin, y: 82, width: inner,
                height: CGFloat(min(rows.count, Self.mostRows)) * Self.rowHeight))
        scroll.hasVerticalScroller = rows.count > Self.mostRows
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay  // takes no room from the prices
        scroll.documentView = table
        page.addSubview(scroll)
        var y = scroll.frame.maxY + 8

        // Its room is there from the start, so nothing jumps while prices are typed.
        if rows.contains(where: { AssistantPrice.builtIn(for: $0.model) == nil }) {
            unknownNote.frame = NSRect(x: margin - 2, y: y, width: inner + 4, height: 14)
            page.addSubview(unknownNote)
            y += 20
        }
        add(builtInButton, x: margin, y: y + 6)
        add(doneButton, x: 0, y: y + 6)
        doneButton.frame.size.width = max(doneButton.frame.width, 76)
        doneButton.frame.origin.x = width - margin - doneButton.frame.width
        page.frame.size = NSSize(width: width, height: doneButton.frame.maxY + 18)
        return page
    }
}
