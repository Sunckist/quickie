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
    /// Called when a full label has been typed: a right click if Shift was held for its last letter.
    var onSelect: ((Hint, ClickKind) -> Void)?

    private(set) var hints: [Hint] = []
    /// The least recently used labels shown, see showNextLevel().
    private var level = LabelUsage.recent
    /// The hints shown at `level`; the others can neither be seen nor typed.
    private var shown: [Hint] = []
    private var typed = ""
    /// The placement of each hint's label, computed on the first draw after the hints change.
    private var layouts: [LabelLayout] = []
    private var layoutsBounds: NSRect = .null

    private static let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
    /// Extra space between letters, in points.
    private static let kern: CGFloat = 0.6
    private static let border = NSColor.black.withAlphaComponent(0.4)
    /// Labels not used for a week are drawn at this opacity, and labels never used at `neverUsedOpacity`.
    private static let staleOpacity: CGFloat = 0.7
    private static let neverUsedOpacity: CGFloat = 0.45
    /// Typed letters are drawn in the text color at this opacity.
    private static let typedOpacity: CGFloat = 0.35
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

    /// With `keepTyped`, the letters typed so far stay if some new hint still starts with them, and so
    /// does the level of the labels shown; otherwise only the most recently used labels are shown.
    func setHints(_ hints: [Hint], keepTyped: Bool = false) {
        self.hints = hints
        if !keepTyped {
            level = .recent
        }
        updateShown()
        if !keepTyped || !shown.contains(where: { $0.label.hasPrefix(typed) }) {
            typed = ""
        }
    }

    /// Shows the labels of the next level of use too, less recently used (see LabelUsage), skipping
    /// levels without labels; once every label is shown, only the most recently used ones again.
    /// Returns the level now shown.
    @discardableResult
    func showNextLevel() -> LabelUsage {
        let current = effectiveLevel
        level = hints.map(\.usage).filter { $0 > current }.min() ?? .recent
        updateShown()
        return effectiveLevel
    }

    /// `level`, or the most recent level that has hints if that is less recent, so the overlay is
    /// never empty while there are labels.
    private var effectiveLevel: LabelUsage {
        max(level, hints.map(\.usage).min() ?? level)
    }

    private func updateShown() {
        let effective = effectiveLevel
        shown = hints.filter { $0.usage <= effective }
        layouts = []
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
                  LabelAlphabet.current.contains(character) else { return }
            let candidate = typed + String(character)
            let matches = shown.filter { $0.label.hasPrefix(candidate) }
            guard !matches.isEmpty else { return }
            if matches.count == 1, matches[0].label == candidate {
                onSelect?(matches[0], event.modifierFlags.contains(.shift) ? .right : .left)
                return
            }
            typed = candidate
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        if layouts.count != shown.count || layoutsBounds != bounds {
            layouts = placeLabels()
            layoutsBounds = bounds
        }
        let background = Settings.shared.labelBackground
        let textColor = Settings.shared.labelText
        let context = NSGraphicsContext.current?.cgContext
        for (hint, layout) in zip(shown, layouts) where hint.label.hasPrefix(typed) {
            guard layout.bounds.intersects(dirtyRect) else { continue }
            context?.saveGState()
            defer { context?.restoreGState() }
            // A transparency layer fades the label as a whole, so the border does not show through it.
            context?.setAlpha(Self.opacity(hint.usage))
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context?.endTransparencyLayer() }

            let path = Self.bubble(layout)
            background.setFill()
            path.fill()
            Self.border.setStroke()
            path.lineWidth = 1
            path.stroke()

            let text = Self.text(hint.label, color: textColor)
            text.addAttribute(.foregroundColor, value: textColor.withAlphaComponent(Self.typedOpacity),
                              range: NSRange(location: 0, length: typed.count))
            // draw(at:) takes the bottom of the line, below the baseline by the descender.
            let baseline = layout.rect.midY - Self.font.capHeight / 2
            let x = layout.rect.midX - Self.textWidth(text) / 2
            text.draw(at: NSPoint(x: x, y: baseline + Self.font.descender))
        }
    }

    private static func opacity(_ usage: LabelUsage) -> CGFloat {
        switch usage {
        case .recent: 1
        case .stale: staleOpacity
        case .never: neverUsedOpacity
        }
    }

    private static func text(_ label: String, color: NSColor = .black) -> NSMutableAttributedString {
        let text = NSMutableAttributedString(string: label, attributes: [
            .font: font, .foregroundColor: color, .kern: kern,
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
    private static let arrowOverlap: CGFloat = 7
    private static let cornerRadius: CGFloat = 3.5
    /// Taller elements, such as editors and text areas, keep their label at the bottom edge, out of
    /// the way of the labels along their top, rather than above when there is room below; at the
    /// bottom of the screen it goes just inside that edge.
    private static let tallElementHeight: CGFloat = 80

    /// Horizontal moves tried when a label overlaps one placed before it, in order.
    private static let shifts: [CGFloat] = [4, -4, 8, -8, 12, -12, 18, -18, 26, -26, 36, -36]

    /// Places all labels, in hint order (reading order), so they do not overlap where avoidable.
    /// Each label first goes to its preferred place; if that overlaps a label placed before it,
    /// small moves sideways are tried, then the other side of the element, then larger moves.
    /// A move is only taken if the arrow still points at the element. If nothing fits, the
    /// preferred place is used.
    private func placeLabels() -> [LabelLayout] {
        var placed: [NSRect] = []
        placed.reserveCapacity(shown.count)
        return shown.map { hint in
            let size = NSSize(width: Self.labelWidth(hint.label), height: Self.labelHeight)
            let centerX = hint.viewTextFrame?.midX ?? hint.viewFrame.midX
            let candidates = candidates(for: hint.viewFrame, centeredOn: centerX, size: size)
            if let free = candidates.first(where: { candidate in !placed.contains { $0.intersects(candidate.bounds) } }) {
                placed.append(free.bounds)
                return free
            }
            let layout = candidates[0]
            if let other = placed.firstIndex(where: { $0.intersects(layout.bounds) }) {
                Log.app.info("""
                    label \(hint.label, privacy: .public) at \(Self.describe(hint.viewFrame), privacy: .public) \
                    overlaps \(self.shown[other].label, privacy: .public) at \
                    \(Self.describe(self.shown[other].viewFrame), privacy: .public): \(candidates.count) places tried
                    """)
            }
            placed.append(layout.bounds)
            return layout
        }
    }

    private static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
    }

    /// Places for a label, best first. The preferred place is centered below the element on
    /// `centerX` (the element's middle, or its text's for wide elements), its arrow pointing up at
    /// the bottom edge; at the bottom of the screen it goes above, pointing down. Tall elements whose
    /// bottom edge is at the bottom of the screen get their label just inside it, pointing down.
    private func candidates(for frame: CGRect, centeredOn centerX: CGFloat, size: NSSize) -> [LabelLayout] {
        let arrow = Self.arrowHeight
        let midX = min(max(centerX, frame.minX), frame.maxX)

        let below = (tipY: frame.minY + Self.arrowOverlap, y: frame.minY + Self.arrowOverlap - arrow - size.height,
                     pointsUp: true)
        let above = (tipY: frame.maxY - Self.arrowOverlap, y: frame.maxY - Self.arrowOverlap + arrow, pointsUp: false)
        let fitsBelow = below.y >= bounds.minY
        let fitsAbove = above.y + size.height <= bounds.maxY

        let sides: [(tipY: CGFloat, y: CGFloat, pointsUp: Bool)]
        if frame.height > Self.tallElementHeight {
            // View coordinates have y up, so minY is the bottom edge.
            let tipY = frame.minY + 2
            let inside = (tipY: tipY, y: tipY + arrow, pointsUp: false)
            sides = fitsBelow ? [below, inside] : [inside]
        } else if fitsBelow {
            sides = fitsAbove ? [below, above] : [below]
        } else {
            sides = [above]
        }

        func layout(_ side: (tipY: CGFloat, y: CGFloat, pointsUp: Bool), shift: CGFloat) -> LabelLayout? {
            var x = midX - size.width / 2 + shift
            // Keep labels of elements at the left or right screen edge on screen.
            x = min(max(x, bounds.minX), bounds.maxX - size.width)
            let rect = NSRect(x: x, y: side.y, width: size.width, height: size.height)
            // The arrow stays on the straight part of the edge, and must still point at the element.
            let inset = Self.cornerRadius + Self.arrowHalfWidth
            let tipX = min(max(midX, rect.minX + inset), rect.maxX - inset)
            guard shift == 0 || (tipX >= frame.minX + 1 && tipX <= frame.maxX - 1) else { return nil }
            return LabelLayout(rect: rect, tip: NSPoint(x: tipX, y: side.tipY), pointsUp: side.pointsUp)
        }

        let preferred = sides[0]
        let other = sides.dropFirst().first
        var result: [LabelLayout] = []
        result += [layout(preferred, shift: 0)].compactMap { $0 }
        result += Self.shifts.prefix(2).compactMap { layout(preferred, shift: $0) }
        if let other {
            result += [layout(other, shift: 0)].compactMap { $0 }
            result += Self.shifts.prefix(2).compactMap { layout(other, shift: $0) }
        }
        result += Self.shifts.dropFirst(2).compactMap { layout(preferred, shift: $0) }
        if let other {
            result += Self.shifts.dropFirst(2).compactMap { layout(other, shift: $0) }
        }
        return result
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
