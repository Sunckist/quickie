import AppKit

/// Calls `onFocusChange` shortly after a window gets focus: when another app comes to the front, or
/// when the frontmost app focuses another of its windows. Quick switches are debounced into one call,
/// so flipping through windows does not walk each of them.
@MainActor
final class FocusObserver {
    private static let delay: DispatchTimeInterval = .milliseconds(300)

    private let onFocusChange: (NSRunningApplication) -> Void
    private var workspaceObserver: NSObjectProtocol?
    private var axObserver: AXObserver?
    private var observedApp: NSRunningApplication?
    private var pending: DispatchWorkItem?

    init(onFocusChange: @escaping (NSRunningApplication) -> Void) {
        self.onFocusChange = onFocusChange
    }

    func start() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                self.observe(app)
                self.schedule()
            }
        }
        if let app = NSWorkspace.shared.frontmostApplication {
            observe(app)
            schedule()
        }
    }

    /// Follows window focus changes within `app`, the frontmost app.
    private func observe(_ app: NSRunningApplication) {
        if let axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .defaultMode)
        }
        axObserver = nil
        observedApp = app
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }

        var observer: AXObserver?
        let status = AXObserverCreate(app.processIdentifier, { _, _, _, refcon in
            guard let refcon else { return }
            MainActor.assumeIsolated {
                Unmanaged<FocusObserver>.fromOpaque(refcon).takeUnretainedValue().schedule()
            }
        }, &observer)
        guard status == .success, let observer else { return }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXObserverAddNotification(observer, appElement, kAXFocusedWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObserver = observer
    }

    private func schedule() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let app = self.observedApp else { return }
                self.onFocusChange(app)
            }
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: item)
    }
}
