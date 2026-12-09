import AppKit

/// Where a label goes: its rectangle, and where its arrow points.
struct LabelLayout {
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

/// The look of labels at a font size, shared by the overlay and the preview in the settings. Everything
/// but the border scales with the size; at 10 points the padding is 4 by 2.5 points.
@MainActor
final class LabelStyle {
    static let defaultSize: CGFloat = 10
    static let sizes: ClosedRange<CGFloat> = 8...20
    /// How far the arrow reaches into the element, so the label sits close to it.
    static let arrowOverlap: CGFloat = 7

    /// The style for the size in the settings.
    static var current: LabelStyle {
        let size = Settings.shared.labelSize
        if cached?.size != size {
            cached = LabelStyle(size: size)
        }
        return cached!
    }

    private static var cached: LabelStyle?

    let size: CGFloat
    let font: NSFont
    /// Extra space between letters.
    let kern: CGFloat
    let padding: NSSize
    /// Labels are capital letters only, so their height is the cap height, not the full line height.
    let height: CGFloat
    let minWidth: CGFloat
    let arrowHeight: CGFloat
    let arrowHalfWidth: CGFloat
    let cornerRadius: CGFloat
    /// The font is proportional, so each label has its own width.
    private var widths: [String: CGFloat] = [:]

    private static let border = NSColor.black.withAlphaComponent(0.4)
    /// Typed letters are drawn in the text color at this opacity.
    private static let typedOpacity: CGFloat = 0.35

    init(size: CGFloat) {
        let scale = size / Self.defaultSize
        self.size = size
        font = NSFont.systemFont(ofSize: size, weight: .semibold)
        kern = 0.6 * scale
        padding = NSSize(width: 4 * scale, height: 2.5 * scale)
        height = ceil(font.capHeight + 2 * padding.height)
        minWidth = ceil(height * 1.45)
        arrowHeight = 3 * scale
        arrowHalfWidth = 3.5 * scale
        cornerRadius = 3.5 * scale
    }

    func width(of label: String) -> CGFloat {
        if let width = widths[label] { return width }
        let width = max(minWidth, ceil(text(label).size().width) + 2 * padding.width)
        widths[label] = width
        return width
    }

    /// Draws `label` with its first `typed` letters faded.
    func draw(_ label: String, typed: Int = 0, in layout: LabelLayout, background: NSColor, textColor: NSColor) {
        let path = bubble(layout)
        background.setFill()
        path.fill()
        Self.border.setStroke()
        path.lineWidth = 1
        path.stroke()

        let text = text(label, color: textColor)
        text.addAttribute(.foregroundColor, value: textColor.withAlphaComponent(Self.typedOpacity),
                          range: NSRange(location: 0, length: typed))
        // draw(at:) takes the bottom of the line, below the baseline by the descender.
        let baseline = layout.rect.midY - font.capHeight / 2
        let x = layout.rect.midX - ceil(text.size().width) / 2
        text.draw(at: NSPoint(x: x, y: baseline + font.descender))
    }

    private func text(_ label: String, color: NSColor = .black) -> NSMutableAttributedString {
        let text = NSMutableAttributedString(string: label, attributes: [
            .font: font, .foregroundColor: color, .kern: kern,
        ])
        // No kerning after the last letter, so the text stays centered.
        text.addAttribute(.kern, value: 0, range: NSRange(location: text.length - 1, length: 1))
        return text
    }

    /// The outline of a label: a rounded rectangle with an arrow on its top or bottom edge.
    private func bubble(_ layout: LabelLayout) -> NSBezierPath {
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
