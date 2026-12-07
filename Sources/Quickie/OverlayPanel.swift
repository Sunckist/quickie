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

    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
    private static let textColor = NSColor.black
    private static let typedColor = NSColor.black.withAlphaComponent(0.35)
    private static let background = NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 1)
    private static let border = NSColor.black.withAlphaComponent(0.4)
    private static let padding = NSSize(width: 3, height: 1)
    private static let labelSize: NSSize = {
        let text = NSAttributedString(string: String(repeating: "W", count: LabelAlphabet.length),
                                      attributes: [.font: font])
        let size = text.size()
        return NSSize(width: ceil(size.width) + 2 * padding.width, height: ceil(size.height) + 2 * padding.height)
    }()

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
        let size = Self.labelSize
        for hint in hints where hint.label.hasPrefix(typed) {
            let rect = labelRect(for: hint.viewFrame, size: size)
            guard rect.intersects(dirtyRect) else { continue }

            let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            Self.background.setFill()
            path.fill()
            Self.border.setStroke()
            path.lineWidth = 1
            path.stroke()

            let text = NSMutableAttributedString(string: hint.label, attributes: [
                .font: Self.font, .foregroundColor: Self.textColor,
            ])
            text.addAttribute(.foregroundColor, value: Self.typedColor, range: NSRange(location: 0, length: typed.count))
            text.draw(at: NSPoint(x: rect.minX + Self.padding.width, y: rect.minY + Self.padding.height))
        }
    }

    /// Small elements get their label centered; wide or tall ones at their left or top edge,
    /// so the label stays next to the element's content.
    private func labelRect(for frame: CGRect, size: NSSize) -> NSRect {
        let x = frame.width > 120 ? frame.minX + 4 : frame.midX - size.width / 2
        let y = frame.height > 40 ? frame.maxY - 4 - size.height : frame.midY - size.height / 2
        let rect = NSRect(x: x, y: y, width: size.width, height: size.height)
        // Keep labels of elements at the screen edge on screen.
        return rect.offsetBy(
            dx: max(0, bounds.minX - rect.minX) - max(0, rect.maxX - bounds.maxX),
            dy: max(0, bounds.minY - rect.minY) - max(0, rect.maxY - bounds.maxY)
        )
    }
}
