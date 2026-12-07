import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let permissionMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var permissionTimer: Timer?
    private let overlay = OverlayController()
    private var hotKey: HotKey?
    private let activator = AccessibilityActivator()
    private lazy var focusObserver = FocusObserver { [weak self] app in
        self?.overlay.prewarm(app: app)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        hotKey = HotKey(keyCode: kVK_F12, modifiers: cmdKey) { [weak self] time in
            self?.overlay.toggle(triggeredAt: time)
        }

        if AccessibilityPermission.isGranted(prompt: true) {
            onPermissionGranted()
        } else {
            Log.app.notice("Waiting for accessibility permission")
            updatePermissionMenuItem(granted: false)
            waitForPermission()
        }
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Quickie")

        let menu = NSMenu()
        permissionMenuItem.isEnabled = false
        menu.addItem(permissionMenuItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Quickie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu

        statusItem = item
    }

    /// macOS sends no notification when access is granted, so poll until it is.
    private func waitForPermission() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard AccessibilityPermission.isGranted() else { return }
                self?.onPermissionGranted()
            }
        }
    }

    private func onPermissionGranted() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        AX.setGlobalMessagingTimeout()
        activator.start()
        focusObserver.start()
        updatePermissionMenuItem(granted: true)
        Log.app.notice("Accessibility permission granted")
    }

    private func updatePermissionMenuItem(granted: Bool) {
        permissionMenuItem.title = granted ? "Accessibility: granted" : "Accessibility: waiting for permission"
    }
}
