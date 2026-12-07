import AppKit

/// The menu bar icon: the app icon's label, filled, with "QK" cut out. A template image, so macOS
/// colors it for light and dark menu bars.
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            let body = CGRect(x: 1.5, y: 6, width: 17, height: 10.5)
            label(body, arrowHeight: 3.5, arrowHalfWidth: 3.5, radius: 2.5).fill()

            let kern: CGFloat = 0.3
            let font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
            let text = NSAttributedString(string: "QK", attributes: [.font: font, .kern: kern])
            let width = text.size().width - kern
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            text.draw(at: CGPoint(x: body.midX - width / 2, y: body.midY + font.capHeight / 2 - font.ascender))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Quickie"
        return image
    }

    /// A label body with an arrow centered on its top edge; coordinates are flipped (y down).
    private static func label(_ body: CGRect, arrowHeight: CGFloat, arrowHalfWidth: CGFloat, radius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.line(to: CGPoint(x: body.midX - arrowHalfWidth, y: body.minY))
        path.line(to: CGPoint(x: body.midX, y: body.minY - arrowHeight))
        path.line(to: CGPoint(x: body.midX + arrowHalfWidth, y: body.minY))
        path.appendArc(from: CGPoint(x: body.maxX, y: body.minY), to: CGPoint(x: body.maxX, y: body.maxY), radius: radius)
        path.appendArc(from: CGPoint(x: body.maxX, y: body.maxY), to: CGPoint(x: body.minX, y: body.maxY), radius: radius)
        path.appendArc(from: CGPoint(x: body.minX, y: body.maxY), to: CGPoint(x: body.minX, y: body.minY), radius: radius)
        path.appendArc(from: CGPoint(x: body.minX, y: body.minY), to: CGPoint(x: body.maxX, y: body.minY), radius: radius)
        path.close()
        return path
    }
}
