import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// The settings window: hotkey, label letters and label colors. Changes apply at once.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: SettingsModel

    /// `onRecording` is called with true when a new hotkey is being recorded, so the current one can be
    /// turned off meanwhile, and with false when recording ends.
    init(onRecording: @escaping (Bool) -> Void) {
        model = SettingsModel(onRecording: onRecording)
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "Quickie Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        model.reload()
        // Quickie has no Dock icon, so it must be activated for its window to come to the front.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginItemNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    @Published var hotKey = Settings.shared.hotKey
    @Published var isRecording = false
    @Published var letters = Settings.shared.labelCharacters
    @Published var lettersError: String?
    @Published var background = Color(nsColor: Settings.shared.labelBackground)
    @Published var text = Color(nsColor: Settings.shared.labelText)

    private let onRecording: (Bool) -> Void
    private var monitor: Any?

    init(onRecording: @escaping (Bool) -> Void) {
        self.onRecording = onRecording
    }

    func reload() {
        reloadLoginItem()
        hotKey = Settings.shared.hotKey
        letters = Settings.shared.labelCharacters
        lettersError = nil
        background = Color(nsColor: Settings.shared.labelBackground)
        text = Color(nsColor: Settings.shared.labelText)
    }

    /// Registers or unregisters Quickie as a login item. macOS may ask for approval in System Settings
    /// > General > Login Items, in which case the status stays "requires approval" until given.
    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            Log.app.error("could not change login item: \(error)")
        }
        reloadLoginItem()
    }

    private func reloadLoginItem() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        loginItemNeedsApproval = status == .requiresApproval
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    var labelCount: Int {
        let count = Settings.validLabelCharacters(letters)?.count ?? 0
        return count * count
    }

    func applyLetters() {
        guard let valid = Settings.validLabelCharacters(letters) else {
            lettersError = "Use at least \(Settings.minLabelCharacters) different letters A–Z."
            return
        }
        lettersError = nil
        letters = valid
        if valid != Settings.shared.labelCharacters {
            Settings.shared.labelCharacters = valid
        }
    }

    func resetLetters() {
        letters = Settings.defaultLabelCharacters
        applyLetters()
    }

    func applyColors() {
        Settings.shared.labelBackground = NSColor(background)
        Settings.shared.labelText = NSColor(text)
    }

    func resetColors() {
        Settings.shared.resetLabelColors()
        reload()
    }

    /// Records the next key pressed with at least one modifier, or a function key alone.
    /// Escape cancels.
    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        let keyCode = Int(event.keyCode)
        if keyCode == kVK_Escape {
            stopRecording()
            return
        }
        let modifiers = Self.carbonModifiers(event.modifierFlags)
        let functionKey = Self.functionKeyNames[keyCode]
        guard modifiers != 0 || functionKey != nil else { return }

        let name = functionKey ?? Self.specialKeyNames[keyCode]
            ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
        let shortcut = Settings.Shortcut(keyCode: keyCode, modifiers: modifiers, keyName: name)
        Settings.shared.hotKey = shortcut
        hotKey = shortcut
        stopRecording()
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        onRecording(false)
    }

    private static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> Int {
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        return modifiers
    }

    private static let functionKeyNames: [Int: String] = {
        let codes = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        return Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, "F\($0 + 1)") })
    }()

    private static let specialKeyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    ]
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                if model.loginItemNeedsApproval {
                    HStack {
                        Text("Approve Quickie in Login Items.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { model.openLoginItemsSettings() }
                    }
                }
            }

            Section("Hotkey") {
                HStack {
                    Text(model.isRecording ? "Press the new shortcut…" : model.hotKey.description)
                        .font(.system(.body, design: .rounded).weight(.semibold))
                    Spacer()
                    if model.isRecording {
                        Button("Cancel") { model.stopRecording() }
                    } else {
                        Button("Record Shortcut") { model.startRecording() }
                    }
                }
            }

            Section {
                HStack {
                    TextField("Letters", text: $model.letters)
                        .labelsHidden()
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { model.applyLetters() }
                    Button("Apply") { model.applyLetters() }
                    Button("Reset") { model.resetLetters() }
                }
                if let error = model.lettersError {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text("\(model.labelCount) two-letter labels. Changing the letters gives every element a new label.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Label letters")
            }

            Section("Label colors") {
                ColorPicker("Background", selection: $model.background, supportsOpacity: false)
                    .onChange(of: model.background) { model.applyColors() }
                ColorPicker("Text", selection: $model.text, supportsOpacity: false)
                    .onChange(of: model.text) { model.applyColors() }
                Button("Reset Colors") { model.resetColors() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
