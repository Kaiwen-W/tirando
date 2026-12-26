import AppKit

/// An answer in the chat: text that can be selected and copied, in which the bars it names can be
/// clicked. They are blue, with a line under the one the pointer is on (S9.11, A).
final class AnswerView: NSTextView {
    /// A bar was clicked, 0-based.
    var onBar: ((Int) -> Void)?
    /// The link under the pointer.
    private(set) var pointedAt: NSRange?

    convenience init(_ words: NSAttributedString) {
        self.init(usingTextLayoutManager: false)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 2  // as in the labels around it
        textContainer?.widthTracksTextView = false
        linkTextAttributes = [
            .foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand,
        ]
        textStorage?.setAttributedString(words)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }

    /// Lays the text out at this width and returns the height it takes.
    func arrange(width: CGFloat) -> CGFloat {
        guard let textContainer, let layoutManager else { return 0 }
        textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return layoutManager.usedRect(for: textContainer).height.rounded(.up)
    }

    /// A click, and also how VoiceOver presses a link. Never opens anything outside the window.
    override func clicked(onLink link: Any, at charIndex: Int) {
        if let bar = BarLinks.bar(of: link) { onBar?(bar) }
    }

    /// Only the words, so a link that means nothing elsewhere isn't copied along.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: The line under a link

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        point(at: link(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        point(at: nil)
    }

    private func link(at point: CGPoint) -> NSRange? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0
        else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        let box = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard box.contains(point) else { return nil }
        var range = NSRange()
        let found = textStorage.attribute(
            .link, at: layoutManager.characterIndexForGlyph(at: glyph),
            longestEffectiveRange: &range,
            in: NSRange(location: 0, length: textStorage.length))
        return found == nil ? nil : range
    }

    private func point(at range: NSRange?) {
        guard range != pointedAt else { return }
        if let old = pointedAt {
            layoutManager?.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old)
        }
        if let range {
            layoutManager?.addTemporaryAttribute(
                .underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: range)
        }
        pointedAt = range
    }
}
