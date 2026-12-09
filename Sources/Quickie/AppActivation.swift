import AppKit

/// Brings Quickie's own windows, such as the settings and the about panel, to the front with the
/// keyboard focus. macOS lets an app without a Dock icon come to the front only when it allows it,
/// which it does not from the status menu, so Quickie is a regular app, with a Dock icon, while one of
/// its titled windows is open, and an accessory again once the last one closes.
@MainActor
enum AppActivation {
    private static var closeObserver: NSObjectProtocol?

    /// Makes Quickie a regular app, activates it, then calls `show` to show the window.
    static func show(_ show: @escaping @MainActor () -> Void) {
        observeClosing()
        NSApp.setActivationPolicy(.regular)
        // Activating while the status menu still tracks is ignored: wait until it closes. macOS lets the
        // app in front decide whether Quickie may take over, and activate() is refused here; the older
        // call still takes the focus.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                show()
            }
        }
    }

    private static func observeClosing() {
        guard closeObserver == nil else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { notification in
            let closing = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                let open = NSApp.windows.contains {
                    ObjectIdentifier($0) != closing && $0.isVisible && $0.styleMask.contains(.titled)
                }
                if !open {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }
}
