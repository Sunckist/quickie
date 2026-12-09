import AppKit
import Carbon.HIToolbox

/// Shows the overlay and collects the targets of the frontmost app's focused window and menu bar.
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
    private let prewarmQueue = DispatchQueue(label: "quickie.prewarm", qos: .utility)
    private let labelStore = LabelStore()
    /// The last hints of each window, shown while the window is walked again.
    private var cache: [AXRef: CachedHints] = [:]

    /// Identifies the current activation, so results of an earlier one are dropped.
    private var session = 0
    /// Whether the hints on screen come from this activation's walk.
    private var hintsAreFresh = false
    /// A label selected before the walk was done, to click when it is.
    private var pendingLabel: String?
    private var pendingClick = ClickKind.left
    /// The app the overlay was shown for, whose label table the labels come from.
    private var shownApp: String?

    private var settingsObserver: NSObjectProtocol?

    init() {
        // Cached hints hold labels and colors from before the change.
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cache.removeAll() }
        }
        panel.overlayView.onCancel = { [weak self] in self?.hide() }
        panel.overlayView.onSelect = { [weak self] hint, kind in self?.select(hint, kind) }
        panel.onResignKey = { [weak self] in
            guard let self, self.pendingLabel == nil else { return }
            self.hide()
        }
    }

    /// `triggeredAt` is the time of the key press, used to log latencies.
    /// Pressed again while the overlay is shown, the hotkey shows less recently used labels too, and
    /// once all are shown, only the recently used ones again; Escape hides the overlay. With recently
    /// used labels first turned off, it hides the overlay.
    func onHotKey(triggeredAt: EventTime) {
        if panel.isVisible {
            if Settings.shared.recentLabelsFirst {
                panel.overlayView.showNextLevel()
            } else {
                hide()
            }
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
        shownApp = Self.storeName(app)

        queue.async {
            let focused = AX.focusedWindow(pid: pid)
            // Without a focused window only the menu bar is labeled, on the primary screen.
            let screen = focused.flatMap { geometry.screen(containing: $0.frame) } ?? geometry.screens.first

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.present(on: screen, window: focused, triggeredAt: triggeredAt)
                }
            }

            guard let screenArea = screen?.axFrame else { return }
            let windowArea = focused.map { $0.frame.intersection(screenArea) } ?? .null
            let result = ElementCollector().collect(
                window: focused?.window, windowArea: windowArea, pid: pid, screenArea: screenArea
            )

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard session == self.session else { return }
                    self.onCollected(result, app: app, window: focused, geometry: geometry, triggeredAt: triggeredAt)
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

    /// Walks the focused window of `app` in the background, so its labels are ready when the hotkey
    /// is pressed: the first activation in a window then shows them at once too. Skipped when the
    /// window's hints are cached and it has not moved. Runs on its own queue, so it never holds up
    /// showing the overlay; the target app still answers both one request at a time.
    func prewarm(app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier, !panel.isVisible else { return }
        let geometry = ScreenGeometry.current()

        prewarmQueue.async {
            guard let focused = AX.focusedWindow(pid: pid),
                  let screen = geometry.screen(containing: focused.frame) else { return }
            let isCached = DispatchQueue.main.sync {
                MainActor.assumeIsolated { self.cache[focused.window]?.windowFrame == focused.frame }
            }
            guard !isCached else { return }

            let result = ElementCollector().collect(
                window: focused.window, windowArea: focused.frame.intersection(screen.axFrame),
                pid: pid, screenArea: screen.axFrame
            )
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // The panel goes to the window's screen, so its origin will be the screen's.
                    _ = self.cacheHints(for: result, app: app, window: focused, geometry: geometry,
                                        panelOrigin: screen.cocoaFrame.origin)
                    Log.perf.info("""
                        prewarmed \(app.bundleIdentifier ?? "?", privacy: .public): \(result.targets.count) targets \
                        in \(result.milliseconds, format: .fixed(precision: 1)) ms
                        """)
                }
            }
        }
    }

    /// Labels the result's targets and caches them for the window, relative to a panel at `panelOrigin`.
    private func cacheHints(for result: CollectResult, app: NSRunningApplication, window: (window: AXRef, frame: CGRect)?,
                            geometry: ScreenGeometry, panelOrigin origin: CGPoint) -> [Hint] {
        // Turned off, every label counts as recent: all are shown at once, none fainter.
        let recentFirst = Settings.shared.recentLabelsFirst
        let hints = HintBuilder.hints(
            for: result.targets,
            labels: { labelStore.labels(for: $0, app: Self.storeName(app)) },
            usage: { recentFirst ? labelStore.usage(of: $0, app: Self.storeName(app)) : .recent },
            toView: { geometry.toCocoa($0).offsetBy(dx: -origin.x, dy: -origin.y) }
        )
        if let window {
            if cache[window.window] == nil && cache.count >= Self.maxCachedWindows, let key = cache.keys.first {
                cache[key] = nil
            }
            cache[window.window] = CachedHints(windowFrame: window.frame, panelOrigin: origin, hints: hints)
        }
        return hints
    }

    private func onCollected(_ result: CollectResult, app: NSRunningApplication, window: (window: AXRef, frame: CGRect)?,
                             geometry: ScreenGeometry, triggeredAt: EventTime) {
        let hints = cacheHints(for: result, app: app, window: window, geometry: geometry, panelOrigin: panel.frame.origin)

        Log.perf.info("""
            \(app.bundleIdentifier ?? "?", privacy: .public): \(result.targets.count) targets, \
            \(result.visited) elements, \(result.requests) requests in \
            \(result.milliseconds, format: .fixed(precision: 1)) ms; \
            done \(Self.milliseconds(since: triggeredAt), format: .fixed(precision: 1)) ms after key press
            """)

        if let label = pendingLabel {
            hide()
            if let hint = hints.first(where: { $0.label == label }) {
                click(hint, pendingClick)
            } else {
                Log.app.notice("label \(label, privacy: .public) is gone after the walk")
            }
            return
        }

        hintsAreFresh = true
        panel.overlayView.setHints(hints, keepTyped: true)
        panel.overlayView.displayIfNeeded()
    }

    private func select(_ hint: Hint, _ kind: ClickKind) {
        if hintsAreFresh {
            hide()
            click(hint, kind)
        } else {
            // Wait for the walk: the cached hint may be stale. The label finds the element again.
            pendingLabel = hint.label
            pendingClick = kind
            closePanel()
        }
    }

    private func click(_ hint: Hint, _ kind: ClickKind) {
        if let shownApp {
            labelStore.markUsed(hint.label, app: shownApp)
        }
        let frame = hint.target.frame
        Clicker.click(kind, at: CGPoint(x: frame.midX, y: frame.midY))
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
