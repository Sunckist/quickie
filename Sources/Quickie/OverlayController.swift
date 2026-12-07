import AppKit
import Carbon.HIToolbox

/// Shows the overlay and collects the targets of the frontmost app's focused window.
///
/// The panel is created once at launch and reused, so showing it costs only a frame change
/// and an order-front. Accessibility requests run on a background queue.
///
/// Walking a window can take over 100 ms in slow apps, so the labels of the window's previous
/// activation are shown at once and replaced when the walk is done. Labels are stable, so they
/// mostly stay put. A label typed before the walk is done is clicked once it is, at the position
/// the walk found, so a click never goes to a stale position.
@MainActor
final class OverlayController {
    private struct CachedHints {
        let windowFrame: CGRect
        /// The hints' view frames are relative to the panel at this position.
        let panelOrigin: CGPoint
        let hints: [Hint]
    }

    private static let maxCachedWindows = 16

    private let panel = OverlayPanel()
    private let queue = DispatchQueue(label: "quickie.collect", qos: .userInteractive)
    private let labelStore = LabelStore()
    /// The last hints of each window, shown while the window is walked again.
    private var cache: [AXRef: CachedHints] = [:]

    /// Identifies the current activation, so results of an earlier one are dropped.
    private var session = 0
    /// Whether the hints on screen come from this activation's walk.
    private var hintsAreFresh = false
    /// A label selected before the walk was done, to click when it is.
    private var pendingLabel: String?

    init() {
        panel.overlayView.onCancel = { [weak self] in self?.hide() }
        panel.overlayView.onSelect = { [weak self] hint in self?.select(hint) }
        panel.onResignKey = { [weak self] in
            guard let self, self.pendingLabel == nil else { return }
            self.hide()
        }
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
        hintsAreFresh = false
        pendingLabel = nil

        queue.async {
            let focused = AX.focusedWindow(pid: pid)
            let screen = focused.flatMap { geometry.screen(containing: $0.frame) }

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.present(on: screen, window: focused, triggeredAt: triggeredAt)
                }
            }

            guard let (window, frame) = focused else { return }
            let visibleArea = screen.map { frame.intersection($0.axFrame) } ?? frame
            let result = ElementCollector().collect(window: window, visibleArea: visibleArea)

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.onCollected(result, app: app, window: window, windowFrame: frame, geometry: geometry,
                                     triggeredAt: triggeredAt)
                }
            }
        }
    }

    func hide() {
        session += 1
        pendingLabel = nil
        closePanel()
    }

    private func closePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.overlayView.setHints([])
    }

    private func present(on screen: ScreenGeometry.Screen?, window: (window: AXRef, frame: CGRect)?,
                         triggeredAt: EventTime) {
        let frame = screen?.cocoaFrame ?? screenUnderMouse()?.frame ?? NSScreen.main?.frame
        guard let frame else { return }
        panel.setFrame(frame, display: false)

        // Cached view frames hold only if neither the window nor the panel has moved.
        if let window, let cached = cache[window.window], cached.windowFrame == window.frame,
           cached.panelOrigin == panel.frame.origin {
            panel.overlayView.setHints(cached.hints)
        }

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.overlayView)
        panel.displayIfNeeded()
        let cachedCount = panel.overlayView.hints.count
        Log.perf.info("""
            overlay shown \(Self.milliseconds(since: triggeredAt), format: .fixed(precision: 1)) ms after key press\
            \(cachedCount > 0 ? " with \(cachedCount) cached hints" : "", privacy: .public)
            """)
    }

    private func onCollected(_ result: CollectResult, app: NSRunningApplication, window: AXRef, windowFrame: CGRect,
                             geometry: ScreenGeometry, triggeredAt: EventTime) {
        let origin = panel.frame.origin
        let hints = HintBuilder.hints(
            for: result.targets,
            labels: { labelStore.labels(for: $0, app: Self.storeName(app)) },
            toView: { geometry.toCocoa($0).offsetBy(dx: -origin.x, dy: -origin.y) }
        )
        if cache[window] == nil && cache.count >= Self.maxCachedWindows, let key = cache.keys.first {
            cache[key] = nil
        }
        cache[window] = CachedHints(windowFrame: windowFrame, panelOrigin: origin, hints: hints)

        Log.perf.info("""
            \(app.bundleIdentifier ?? "?", privacy: .public): \(result.targets.count) targets, \
            \(result.visited) elements, \(result.requests) requests in \
            \(result.milliseconds, format: .fixed(precision: 1)) ms; \
            done \(Self.milliseconds(since: triggeredAt), format: .fixed(precision: 1)) ms after key press
            """)

        if let label = pendingLabel {
            hide()
            if let hint = hints.first(where: { $0.label == label }) {
                click(hint)
            } else {
                Log.app.notice("label \(label, privacy: .public) is gone after the walk")
            }
            return
        }

        hintsAreFresh = true
        panel.overlayView.setHints(hints, keepTyped: true)
        panel.overlayView.displayIfNeeded()
    }

    private func select(_ hint: Hint) {
        if hintsAreFresh {
            hide()
            click(hint)
        } else {
            // Wait for the walk: the cached hint may be stale. The label finds the element again.
            pendingLabel = hint.label
            closePanel()
        }
    }

    private func click(_ hint: Hint) {
        let frame = hint.target.frame
        Clicker.leftClick(at: CGPoint(x: frame.midX, y: frame.midY))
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
