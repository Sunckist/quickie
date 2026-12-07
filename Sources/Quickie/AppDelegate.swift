import AppKit
import Carbon.HIToolbox
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    /// Shown only while Quickie waits for Accessibility access.
    private let permissionMenuItem = NSMenuItem(title: "Grant Accessibility Access…", action: nil, keyEquivalent: "")
    private let permissionSeparator = NSMenuItem.separator()
    private let launchAtLoginMenuItem = NSMenuItem(title: "Launch at Login", action: nil, keyEquivalent: "")
    private var permissionTimer: Timer?
    private let overlay = OverlayController()
    private var hotKey: HotKey?
    private var registeredShortcut: Settings.Shortcut?
    private var settingsObserver: NSObjectProtocol?
    private lazy var settingsWindow = SettingsWindowController { [weak self] recording in
        guard let self else { return }
        if recording {
            // Off while a new hotkey is recorded, so pressing the current one does not open the overlay.
            self.hotKey?.unregister()
            self.hotKey = nil
            self.registeredShortcut = nil
        } else {
            self.registerHotKey()
        }
    }
    private let activator = AccessibilityActivator()
    private lazy var focusObserver = FocusObserver { [weak self] app in
        self?.overlay.prewarm(app: app)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        registerHotKey()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerHotKey() }
        }

        if AccessibilityPermission.isGranted(prompt: true) {
            onPermissionGranted()
        } else {
            Log.app.notice("Waiting for accessibility permission")
            updatePermissionMenuItem(granted: false)
            waitForPermission()
        }
    }

    /// Registers the hotkey from the settings, if it changed.
    private func registerHotKey() {
        let shortcut = Settings.shared.hotKey
        guard shortcut != registeredShortcut else { return }
        hotKey?.unregister()
        hotKey = HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] time in
            self?.overlay.toggle(triggeredAt: time)
        }
        registeredShortcut = shortcut
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Quickie")

        let menu = NSMenu()
        let aboutItem = NSMenuItem(title: "About Quickie", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        menu.addItem(.separator())
        permissionMenuItem.target = self
        permissionMenuItem.action = #selector(openAccessibilitySettings)
        menu.addItem(permissionMenuItem)
        menu.addItem(permissionSeparator)
        updatePermissionMenuItem(granted: AccessibilityPermission.isGranted())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.action = #selector(toggleLaunchAtLogin)
        menu.addItem(launchAtLoginMenuItem)
        updateLaunchAtLoginMenuItem()
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Quickie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu

        statusItem = item
    }

    @objc private func showAbout() {
        let info = Bundle.main.infoDictionary ?? [:]
        let build = info["CFBundleVersion"] as? String ?? "?"
        let commit = info["QuickieCommit"] as? String ?? "?"
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let credits = NSMutableAttributedString(
            string: "Keyboard labels for everything clickable.\nOverlay: \(Settings.shared.hotKey.description)\n\n",
            attributes: attributes)
        var link = attributes
        link[.link] = URL(string: "https://github.com/Sunckist/quickie")!
        credits.append(NSAttributedString(string: "github.com/Sunckist/quickie", attributes: link))

        // Quickie has no Dock icon, so it must be activated for the panel to come to the front.
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .version: "build \(build), \(commit)",
            .credits: credits,
        ])
    }

    @objc private func showSettings() {
        settingsWindow.show()
    }

    /// Registers or unregisters Quickie as a login item. macOS may ask for approval in System Settings
    /// > General > Login Items, in which case the status stays "requires approval" until given.
    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            Log.app.error("could not change login item: \(error)")
        }
        updateLaunchAtLoginMenuItem()
    }

    private func updateLaunchAtLoginMenuItem() {
        let status = SMAppService.mainApp.status
        launchAtLoginMenuItem.state = status == .enabled ? .on : .off
        launchAtLoginMenuItem.title = status == .requiresApproval
            ? "Launch at Login (approve in System Settings)"
            : "Launch at Login"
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
        permissionMenuItem.isHidden = granted
        permissionSeparator.isHidden = granted
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
