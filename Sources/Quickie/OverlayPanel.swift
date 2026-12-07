import AppKit
import Carbon.HIToolbox

/// A transparent, click-through panel above all other windows. It takes keyboard input
/// without activating Quickie, so the target app keeps its focused window.
final class OverlayPanel: NSPanel {
    let overlayView = OverlayView()

    /// Called when the panel stops receiving keyboard input, e.g. when the user switches app.
    var onResignKey: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // A panel in an app that is not active would otherwise hide immediately.
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        contentView = overlayView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

/// Draws the hint labels and receives all key presses while the overlay is shown.
/// All labels are drawn in one pass; the layer is composited by the GPU.
final class OverlayView: NSView {
    /// Called for Escape.
    var onCancel: (() -> Void)?
    /// Called when a full label has been typed.
    var onSelect: ((Hint) -> Void)?

    private(set) var hints: [Hint] = []
    private var typed = ""

    private static let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
    /// Extra space between letters, in points.
    private static let kern: CGFloat = 0.6
    private static let textColor = NSColor.black
    private static let typedColor = NSColor.black.withAlphaComponent(0.35)
    private static let background = NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 1)
    private static let border = NSColor.black.withAlphaComponent(0.4)
    private static let padding = NSSize(width: 4, height: 2.5)
    /// Labels are capital letters only, so their height is the cap height, not the full line height.
    private static let labelHeight = ceil(font.capHeight + 2 * padding.height)
    private static let minLabelWidth = ceil(labelHeight * 1.45)
    /// The font is proportional, so each label has its own width.
    private static var labelWidths: [String: CGFloat] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    /// With `keepTyped`, the letters typed so far stay if some new hint still starts with them.
    func setHints(_ hints: [Hint], keepTyped: Bool = false) {
        self.hints = hints
        if !keepTyped || !hints.contains(where: { $0.label.hasPrefix(typed) }) {
            typed = ""
        }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        // Other keys are swallowed so they neither beep nor reach the target app.
        switch Int(event.keyCode) {
        case kVK_Escape:
            onCancel?()
        case kVK_Delete:
            guard !typed.isEmpty else { return }
            typed.removeLast()
            needsDisplay = true
        default:
            guard let character = event.charactersIgnoringModifiers?.uppercased().first,
                  LabelAlphabet.contains(character) else { return }
            let candidate = typed + String(character)
            let matches = hints.filter { $0.label.hasPrefix(candidate) }
            guard !matches.isEmpty else { return }
            if matches.count == 1, matches[0].label == candidate {
                onSelect?(matches[0])
                return
            }
            typed = candidate
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        for hint in hints where hint.label.hasPrefix(typed) {
            let size = NSSize(width: Self.labelWidth(hint.label), height: Self.labelHeight)
            let layout = layout(for: hint.viewFrame, centeredOn: hint.viewTextFrame?.midX ?? hint.viewFrame.midX, size: size)
            guard layout.bounds.intersects(dirtyRect) else { continue }

            let path = Self.bubble(layout)
            Self.background.setFill()
            path.fill()
            Self.border.setStroke()
            path.lineWidth = 1
            path.stroke()

            let text = Self.text(hint.label)
            text.addAttribute(.foregroundColor, value: Self.typedColor, range: NSRange(location: 0, length: typed.count))
            // draw(at:) takes the bottom of the line, below the baseline by the descender.
            let baseline = layout.rect.midY - Self.font.capHeight / 2
            let x = layout.rect.midX - Self.textWidth(text) / 2
            text.draw(at: NSPoint(x: x, y: baseline + Self.font.descender))
        }
    }

    private static func text(_ label: String) -> NSMutableAttributedString {
        let text = NSMutableAttributedString(string: label, attributes: [
            .font: font, .foregroundColor: textColor, .kern: kern,
        ])
        // No kerning after the last letter, so the text stays centered.
        text.addAttribute(.kern, value: 0, range: NSRange(location: text.length - 1, length: 1))
        return text
    }

    private static func textWidth(_ text: NSAttributedString) -> CGFloat {
        ceil(text.size().width)
    }

    private static func labelWidth(_ label: String) -> CGFloat {
        if let width = labelWidths[label] { return width }
        let width = max(minLabelWidth, textWidth(text(label)) + 2 * padding.width)
        labelWidths[label] = width
        return width
    }

    private struct LabelLayout {
        /// The label without its arrow.
        let rect: NSRect
        /// Where the arrow points: on the element's edge.
        let tip: NSPoint
        let pointsUp: Bool

        /// The label with its arrow and border. The arrow lies within the label's width.
        var bounds: NSRect {
            let minY = min(rect.minY, tip.y)
            let maxY = max(rect.maxY, tip.y)
            return NSRect(x: rect.minX, y: minY, width: rect.width, height: maxY - minY).insetBy(dx: -1, dy: -1)
        }
    }

    private static let arrowHeight: CGFloat = 3
    private static let arrowHalfWidth: CGFloat = 3.5
    /// How far the arrow reaches into the element, so the label sits close to it.
    private static let arrowOverlap: CGFloat = 5
    private static let cornerRadius: CGFloat = 3.5
    /// Taller elements, such as text areas, get their label inside near the top edge,
    /// where it stays close to their content.
    private static let tallElementHeight: CGFloat = 80

    /// Places the label below the element, centered on `centerX` (the element's middle, or its text's
    /// for wide elements), its arrow pointing up at the bottom edge. At the bottom of the screen it goes
    /// above the element, pointing down.
    private func layout(for frame: CGRect, centeredOn centerX: CGFloat, size: NSSize) -> LabelLayout {
        let arrow = Self.arrowHeight
        let midX = min(max(centerX, frame.minX), frame.maxX)
        var x = midX - size.width / 2
        // Keep labels of elements at the left or right screen edge on screen.
        x = min(max(x, bounds.minX), bounds.maxX - size.width)

        let tip: NSPoint
        let y: CGFloat
        let pointsUp: Bool
        if frame.height > Self.tallElementHeight {
            tip = NSPoint(x: midX, y: frame.maxY - 2)
            y = tip.y - arrow - size.height
            pointsUp = true
        } else if frame.minY - arrow - size.height >= bounds.minY {
            tip = NSPoint(x: midX, y: frame.minY + Self.arrowOverlap)
            y = tip.y - arrow - size.height
            pointsUp = true
        } else {
            tip = NSPoint(x: midX, y: frame.maxY - Self.arrowOverlap)
            y = tip.y + arrow
            pointsUp = false
        }

        let rect = NSRect(x: x, y: y, width: size.width, height: size.height)
        // The arrow stays on the straight part of the edge, even when the label was moved on screen.
        let inset = Self.cornerRadius + Self.arrowHalfWidth
        let tipX = min(max(tip.x, rect.minX + inset), rect.maxX - inset)
        return LabelLayout(rect: rect, tip: NSPoint(x: tipX, y: tip.y), pointsUp: pointsUp)
    }

    /// The outline of a label: a rounded rectangle with an arrow on its top or bottom edge.
    private static func bubble(_ layout: LabelLayout) -> NSBezierPath {
        let r = layout.rect
        let tip = layout.tip
        let w = arrowHalfWidth
        let path = NSBezierPath()
        path.move(to: NSPoint(x: r.minX, y: r.midY))
        path.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.maxX, y: r.maxY), radius: cornerRadius)
        if layout.pointsUp {
            path.line(to: NSPoint(x: tip.x - w, y: r.maxY))
            path.line(to: tip)
            path.line(to: NSPoint(x: tip.x + w, y: r.maxY))
        }
        path.appendArc(from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX, y: r.minY), radius: cornerRadius)
        path.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.minX, y: r.minY), radius: cornerRadius)
        if !layout.pointsUp {
            path.line(to: NSPoint(x: tip.x + w, y: r.minY))
            path.line(to: tip)
            path.line(to: NSPoint(x: tip.x - w, y: r.minY))
        }
        path.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX, y: r.maxY), radius: cornerRadius)
        path.close()
        return path
    }
}
