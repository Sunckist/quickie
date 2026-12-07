import AppKit
import Carbon.HIToolbox

/// Shows and hides the overlay. The panel is created once at launch and reused,
/// so showing it costs only a frame change and an order-front.
@MainActor
final class OverlayController {
    private let panel = OverlayPanel()

    init() {
        panel.overlayView.onCancel = { [weak self] in self?.hide() }
        panel.onResignKey = { [weak self] in self?.hide() }
    }

    /// `triggeredAt` is the time of the key press, used to log the latency.
    func toggle(triggeredAt: EventTime) {
        if panel.isVisible {
            hide()
        } else {
            show(triggeredAt: triggeredAt)
        }
    }

    func show(triggeredAt: EventTime) {
        guard let screen = screenUnderMouse() ?? NSScreen.main else { return }
        panel.setFrame(screen.frame, display: false)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.overlayView)
        panel.displayIfNeeded()

        let latency = (GetCurrentEventTime() - triggeredAt) * 1000
        Log.perf.info("overlay shown \(latency, format: .fixed(precision: 1)) ms after key press")
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
    }
}
