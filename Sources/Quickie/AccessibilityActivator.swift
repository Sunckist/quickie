import AppKit

/// Chromium and Electron build their accessibility tree only when asked for it, which makes the
/// first walk of such an app slow. Asking as soon as an app comes to the front moves that cost
/// out of the moment the hotkey is pressed.
@MainActor
final class AccessibilityActivator {
    private let queue = DispatchQueue(label: "quickie.activator", qos: .utility)
    private var observer: NSObjectProtocol?

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier else { return }
            MainActor.assumeIsolated { self?.activate(pid: pid) }
        }
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            activate(pid: pid)
        }
    }

    private func activate(pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        queue.async { Self.activate(pid: pid) }
    }

    /// Sets AXManualAccessibility, which Electron and Chromium read as a request for their tree.
    /// Other apps reject the attribute, which costs one request. AXEnhancedUserInterface would
    /// reach older Chromium too, but it breaks window animations and positioning.
    nonisolated static func activate(pid: pid_t) {
        AX.setAttribute(AXUIElementCreateApplication(pid), "AXManualAccessibility", kCFBooleanTrue)
    }
}
