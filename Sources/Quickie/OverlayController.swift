import AppKit
import Carbon.HIToolbox

/// Shows the overlay and collects the targets of the frontmost app's focused window.
/// The panel is created once at launch and reused, so showing it costs only a frame change
/// and an order-front. Accessibility requests run on a background queue.
@MainActor
final class OverlayController {
    private let panel = OverlayPanel()
    private let queue = DispatchQueue(label: "quickie.collect", qos: .userInteractive)
    /// Identifies the current activation, so results of an earlier one are dropped.
    private var session = 0
    private let labelStore = LabelStore()

    init() {
        panel.overlayView.onCancel = { [weak self] in self?.hide() }
        panel.overlayView.onSelect = { [weak self] hint in self?.select(hint) }
        panel.onResignKey = { [weak self] in self?.hide() }
    }

    /// `triggeredAt` is the time of the key press, used to log latencies.
    func toggle(triggeredAt: EventTime) {
        if panel.isVisible {
            hide()
        } else {
            show(triggeredAt: triggeredAt)
        }
    }

    func show(triggeredAt: EventTime) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = app.processIdentifier
        let geometry = ScreenGeometry.current()
        session += 1
        let session = session

        queue.async {
            let focused = AX.focusedWindow(pid: pid)
            let screen = focused.flatMap { geometry.screen(containing: $0.frame) }

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.present(on: screen, geometry: geometry, triggeredAt: triggeredAt)
                }
            }

            guard let (window, frame) = focused else { return }
            let visibleArea = screen.map { frame.intersection($0.axFrame) } ?? frame
            let result = ElementCollector().collect(window: window, visibleArea: visibleArea)

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.showHints(for: result.targets, app: Self.storeName(app), geometry: geometry)
                    let latency = Self.milliseconds(since: triggeredAt)
                    Log.perf.info("""
                        \(app.bundleIdentifier ?? "?", privacy: .public): \(result.targets.count) targets, \
                        \(result.visited) elements, \(result.requests) requests in \
                        \(result.milliseconds, format: .fixed(precision: 1)) ms; \
                        done \(latency, format: .fixed(precision: 1)) ms after key press
                        """)
                }
            }
        }
    }

    func hide() {
        session += 1
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.overlayView.setHints([])
    }

    private func showHints(for targets: [HintTarget], app: String, geometry: ScreenGeometry) {
        let origin = panel.frame.origin
        let hints = HintBuilder.hints(
            for: targets,
            labels: { labelStore.labels(for: $0, app: app) },
            toView: { geometry.toCocoa($0).offsetBy(dx: -origin.x, dy: -origin.y) }
        )
        panel.overlayView.setHints(hints)
        panel.overlayView.displayIfNeeded()
    }

    private func select(_ hint: Hint) {
        hide()
        let frame = hint.target.frame
        Clicker.leftClick(at: CGPoint(x: frame.midX, y: frame.midY))
    }

    private func present(on screen: ScreenGeometry.Screen?, geometry: ScreenGeometry, triggeredAt: EventTime) {
        let frame = screen?.cocoaFrame ?? screenUnderMouse()?.frame ?? NSScreen.main?.frame
        guard let frame else { return }
        panel.setFrame(frame, display: false)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.overlayView)
        panel.displayIfNeeded()
        Log.perf.info("overlay shown \(Self.milliseconds(since: triggeredAt), format: .fixed(precision: 1)) ms after key press")
    }

    /// The name an app's labels are stored under.
    private static func storeName(_ app: NSRunningApplication) -> String {
        app.bundleIdentifier ?? app.executableURL?.lastPathComponent ?? "pid-\(app.processIdentifier)"
    }

    private func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
    }

    private static func milliseconds(since time: EventTime) -> Double {
        (GetCurrentEventTime() - time) * 1000
    }
}
