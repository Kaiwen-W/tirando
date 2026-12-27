import AppKit
import TabKit

/// "about $0.06", under a question or at the bottom of the chat (S9.14, C). A click shows what it
/// is made of.
final class CostButton: NSButton {
    /// Its details were open until this click, which closed them: it doesn't open them again.
    var wasJustClosed: ((CostButton) -> Bool)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        isHidden = true
        toolTip = "Shows what this is made of"
    }

    required init?(coder: NSCoder) { nil }

    /// nil hides it.
    func show(_ cost: CostDetails.Content?) {
        isHidden = cost == nil
        guard let cost, title != cost.words else { return }
        attributedTitle = NSAttributedString(
            string: cost.words,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.ask(light: 0x0066D6, dark: 0x4CA6FF),
                .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
            ])
        setAccessibilityLabel(cost.title)
    }

    override func mouseDown(with event: NSEvent) {
        if wasJustClosed?(self) != true { super.mouseDown(with: event) }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// A link in line with the text above it: a button's own text begins 2 points in.
private final class LinkButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
    }
}

/// What an amount is made of: the tokens, what they cost, and at which prices.
final class CostDetails: NSViewController {
    struct Content: Equatable {
        /// "about $0.06"
        let words: String
        /// Of the whole chat, not of one answer.
        let isChat: Bool
        let bill: AssistantBill
        /// Whose prices it is worked out with.
        let models: [String]
        /// The price for storing, when there is only one.
        let stored: Double?
        /// The models whose price isn't known.
        let uncounted: [String]
        /// There are answers from a model on this Mac too.
        let hasLocal: Bool

        var title: String { "\(isChat ? "This chat" : "This answer"): \(words)" }

        var note: String {
            var parts = ["Estimates at \(Self.owners(models)) prices."]
            if bill.stored > 0 {
                let most = bill.stored * 2 > bill.sent.tokens ? "Most" : "Part"
                let price =
                    stored.map { "at $\(AssistantSetting.text(dollars: $0)) per million" }
                    ?? "for a quarter more"
                parts.append("\(most) of what is sent is also stored for next time, \(price).")
            }
            if bill.hasLongRequest {
                parts.append("Requests of more than 272,000 tokens cost more.")
            }
            if !uncounted.isEmpty {
                parts.append(
                    "\(Self.owners(uncounted)) answers aren’t counted, as "
                        + (uncounted.count == 1
                            ? "its price isn’t known." : "their prices aren’t known."))
            }
            if hasLocal {
                parts.append("Answers from this Mac cost nothing and aren’t counted here.")
            }
            return parts.joined(separator: " ")
        }

        /// "GPT-6.2 Sol’s and GPT-6.3 Astra’s"
        private static func owners(_ names: [String]) -> String {
            names.map { "\($0)’s" }.formatted(
                .list(type: .and).locale(Locale(identifier: "en_GB")))
        }
    }

    private static let width: CGFloat = 262

    let content: Content
    let pricesLink: NSButton = LinkButton(
        title: "Prices in Settings…", target: nil, action: nil)
    /// From top to bottom, and from left to right.
    private(set) var labels: [NSTextField] = []
    var texts: [String] {
        loadViewIfNeeded()
        return labels.map(\.stringValue)
    }

    var onClose: (() -> Void)?
    var onOpenPrices: (() -> Void)?

    init(_ content: Content) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let title = label(content.title, size: 12.5, weight: .semibold)
        let table = NSGridView(views: [
            ["", "Tokens", "Cost"].map { label($0, size: 10.5, color: .secondaryLabelColor) }
        ])
        for (name, part) in [
            ("Sent", content.bill.sent), ("Sent again", content.bill.sentAgain),
            ("Received", content.bill.received),
        ] { table.addRow(with: cells(name, part)) }
        let line = NSBox()
        line.boxType = .separator
        let lineRow = table.addRow(with: [line])
        lineRow.mergeCells(in: NSRange(location: 0, length: 3))
        lineRow.cell(at: 0).xPlacement = .fill
        table.addRow(with: cells("Together", content.bill.together, weight: .semibold))
        table.rowSpacing = 3
        table.columnSpacing = 12
        for column in 1...2 { table.column(at: column).xPlacement = .trailing }

        let inner = Self.width - 24
        let note = label(content.note, size: 11, color: .secondaryLabelColor, wraps: inner)
        pricesLink.isBordered = false
        pricesLink.attributedTitle = NSAttributedString(
            string: pricesLink.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.ask(light: 0x0066D6, dark: 0x4CA6FF),
            ])
        pricesLink.target = self
        pricesLink.action = #selector(openPrices)

        let column = NSStackView(views: [title, table, note, pricesLink])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 7
        column.edgeInsets = NSEdgeInsets(top: 11, left: 12, bottom: 11, right: 12)
        NSLayoutConstraint.activate([
            column.widthAnchor.constraint(equalToConstant: Self.width),
            table.widthAnchor.constraint(equalToConstant: inner),
            note.widthAnchor.constraint(equalToConstant: inner),
        ])
        view = column
    }

    private func cells(
        _ name: String, _ part: AssistantBill.Part, weight: NSFont.Weight = .regular
    ) -> [NSView] {
        [name, part.tokens.formatted(.number.locale(.init(identifier: "en_GB"))), part.words]
            .map { label($0, size: 11, weight: weight) }
    }

    private func label(
        _ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor, wraps width: CGFloat? = nil
    ) -> NSTextField {
        let label =
            width == nil
            ? NSTextField(labelWithString: text) : NSTextField(wrappingLabelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        label.textColor = color
        if let width { label.preferredMaxLayoutWidth = width }
        label.isSelectable = false
        labels.append(label)
        return label
    }

    @objc private func openPrices() {
        onClose?()
        onOpenPrices?()
    }

    /// Esc.
    override func cancelOperation(_ sender: Any?) { onClose?() }
}
