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

/// Receives all key presses while the overlay is shown. Hint labels are drawn into its layer.
final class OverlayView: NSView {
    /// Called for Escape.
    var onCancel: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Light tint so the overlay is visible until hints are drawn.
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.08).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            onCancel?()
        }
        // Other keys are swallowed so they neither beep nor reach the target app.
    }
}
