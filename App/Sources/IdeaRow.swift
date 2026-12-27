import AppKit
import TabKit

extension AssistantExtra {
    var icon: NSImage? {
        let name =
            switch self {
            case .nameChords: "squareshape.split.3x3"
            case .suggestFingering: "hand.raised"
            case .simplify: "line.3.horizontal.decrease"
            case .writeVariation: "shuffle"
            case .practiceAdvice: "metronome"
            case .spotMistakes: "magnifyingglass"
            }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}

/// Something the AI can be asked for, in the empty chat (S9.10, A): an icon, a name, what it
/// does, and what to know first.
final class IdeaRow: NSButton {
    private static let words = NSPoint(x: 33, y: 4)
    private static let right: CGFloat = 8
    /// The words of the warning start after its sign.
    private static let sign: CGFloat = 15

    let extra: AssistantExtra
    var explanation: String { extra.explanation }
    var warning: String? {
        didSet {
            guard warning != oldValue else { return }
            setAccessibilityHelp([explanation, warning].compactMap { $0 }.joined(separator: " "))
            needsDisplay = true
        }
    }

    init(_ extra: AssistantExtra) {
        self.extra = extra
        super.init(frame: .zero)
        title = extra.title
        isBordered = false
        refusesFirstResponder = true
        toolTip = "Puts this request in the box"
        setAccessibilityHelp(extra.explanation)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private func text(_ text: String, _ size: CGFloat, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color])
    }

    /// Everything it says, from the top, each with its frame.
    private func parts() -> [(words: NSAttributedString, frame: NSRect)] {
        var parts: [(NSAttributedString, NSRect)] = []
        var y = Self.words.y
        func add(_ words: NSAttributedString, indent: CGFloat = 0) {
            let x = Self.words.x + indent
            let width = max(20, bounds.width - x - Self.right)
            let height = words.boundingRect(
                with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin]
            ).height.rounded(.up)
            parts.append((words, NSRect(x: x, y: y, width: width, height: height)))
            y += height
        }
        add(text(title, 13, .labelColor))
        add(text(explanation, 11, .secondaryLabelColor))
        if let warning { add(text(warning, 11, .secondaryLabelColor), indent: Self.sign) }
        return parts
    }

    /// At its width.
    var neededHeight: CGFloat { (parts().last?.frame.maxY ?? 0) + 4 }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        let parts = parts()
        for part in parts { part.words.draw(with: part.frame, options: [.usesLineFragmentOrigin]) }
        draw(extra.icon, size: 13, in: NSRect(x: 6, y: parts[0].frame.minY, width: 20, height: 17))
        if warning != nil, let words = parts.last?.frame {
            draw(
                NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil),
                size: 9.5, in: NSRect(x: Self.words.x, y: words.minY, width: 11, height: 14))
        }
    }

    /// In the middle of `frame`.
    private func draw(_ symbol: NSImage?, size: CGFloat, in frame: NSRect) {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        guard let image = symbol?.withSymbolConfiguration(look) else { return }
        image.draw(
            in: NSRect(
                x: (frame.midX - image.size.width / 2).rounded(),
                y: (frame.midY - image.size.height / 2).rounded(), width: image.size.width,
                height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1,
            respectFlipped: true, hints: nil)
    }
}
