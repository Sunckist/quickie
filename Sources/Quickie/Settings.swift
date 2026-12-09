import AppKit
import Carbon.HIToolbox

/// The user's settings, stored in UserDefaults. Setting one posts `Settings.didChange`, and the parts
/// of the app that depend on it apply it at once.
@MainActor
final class Settings {
    static let shared = Settings()
    static let didChange = Notification.Name("QuickieSettingsDidChange")

    struct Shortcut: Equatable {
        /// A virtual key code such as kVK_F12.
        var keyCode: Int
        /// Carbon modifier flags such as cmdKey.
        var modifiers: Int
        /// The key as shown to the user, such as "F12"; key codes do not say which character
        /// the keyboard layout puts on a key.
        var keyName: String

        /// Such as "⌘F12".
        var description: String {
            let symbols: [(Int, String)] = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + keyName
        }
    }

    static let defaultHotKey = Shortcut(keyCode: kVK_F12, modifiers: cmdKey, keyName: "F12")
    static let defaultLabelCharacters = "ASDFGHJKLQWERTYUIO"
    static let defaultLabelBackground = NSColor(srgbRed: 1, green: 0.85, blue: 0.25, alpha: 1)
    static let defaultLabelText = NSColor.black
    /// Labels are typed as letters A to Z; at least two are needed for two-letter labels.
    static let minLabelCharacters = 2

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hotKey: Shortcut {
        get {
            guard defaults.object(forKey: Keys.hotKeyCode) != nil else { return Self.defaultHotKey }
            return Shortcut(keyCode: defaults.integer(forKey: Keys.hotKeyCode),
                            modifiers: defaults.integer(forKey: Keys.hotKeyModifiers),
                            keyName: defaults.string(forKey: Keys.hotKeyName) ?? "?")
        }
        set {
            defaults.set(newValue.keyCode, forKey: Keys.hotKeyCode)
            defaults.set(newValue.modifiers, forKey: Keys.hotKeyModifiers)
            defaults.set(newValue.keyName, forKey: Keys.hotKeyName)
            changed()
        }
    }

    /// The letters labels are made of, upper case, each once, in order of preference.
    var labelCharacters: String {
        get { Self.validLabelCharacters(defaults.string(forKey: Keys.labelCharacters)) ?? Self.defaultLabelCharacters }
        set {
            defaults.set(Self.validLabelCharacters(newValue) ?? Self.defaultLabelCharacters, forKey: Keys.labelCharacters)
            changed()
        }
    }

    var labelBackground: NSColor {
        get { Self.color(defaults.string(forKey: Keys.labelBackground)) ?? Self.defaultLabelBackground }
        set { defaults.set(Self.hex(newValue), forKey: Keys.labelBackground); changed() }
    }

    var labelText: NSColor {
        get { Self.color(defaults.string(forKey: Keys.labelText)) ?? Self.defaultLabelText }
        set { defaults.set(Self.hex(newValue), forKey: Keys.labelText); changed() }
    }

    /// The font size of labels, in points, within LabelStyle.sizes.
    var labelSize: CGFloat {
        get {
            guard defaults.object(forKey: Keys.labelSize) != nil else { return LabelStyle.defaultSize }
            return CGFloat(defaults.double(forKey: Keys.labelSize)).clamped(to: LabelStyle.sizes)
        }
        set { defaults.set(Double(newValue.clamped(to: LabelStyle.sizes)), forKey: Keys.labelSize); changed() }
    }

    /// Whether the overlay first shows the labels used within the last week, and the others on further
    /// presses of the hotkey. On by default.
    var recentLabelsFirst: Bool {
        get { defaults.object(forKey: Keys.recentLabelsFirst) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.recentLabelsFirst); changed() }
    }

    /// Whether labels are drawn fainter the longer ago they were used, when recently used labels are
    /// shown first. On by default.
    var fadeOlderLabels: Bool {
        get { defaults.object(forKey: Keys.fadeOlderLabels) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.fadeOlderLabels); changed() }
    }

    /// Whether the menu bar extras, the status icons on the right of the menu bar, get labels too.
    var labelMenuBarExtras: Bool {
        get { defaults.bool(forKey: Keys.labelMenuBarExtras) }
        set { defaults.set(newValue, forKey: Keys.labelMenuBarExtras); changed() }
    }

    /// Resets the labels' colors and size.
    func resetLabelAppearance() {
        defaults.removeObject(forKey: Keys.labelBackground)
        defaults.removeObject(forKey: Keys.labelText)
        defaults.removeObject(forKey: Keys.labelSize)
        changed()
    }

    /// `characters` upper-cased with everything but A to Z and repeats removed; nil if fewer than
    /// two letters remain.
    static func validLabelCharacters(_ characters: String?) -> String? {
        guard let characters else { return nil }
        var seen = Set<Character>()
        let letters = characters.uppercased().filter { $0 >= "A" && $0 <= "Z" && seen.insert($0).inserted }
        return letters.count >= minLabelCharacters ? String(letters) : nil
    }

    /// "#RRGGBB" in sRGB.
    static func hex(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? defaultLabelBackground
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            .map { Int(($0 * 255).rounded()).clamped(to: 0...255) }
        return "#" + components.map { String(format: "%02X", $0) }.joined()
    }

    static func color(_ hex: String?) -> NSColor? {
        guard let hex, hex.count == 7, hex.first == "#", let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private enum Keys {
        static let hotKeyCode = "hotKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
        static let hotKeyName = "hotKeyName"
        static let labelCharacters = "labelCharacters"
        static let labelBackground = "labelBackground"
        static let labelText = "labelText"
        static let labelSize = "labelSize"
        static let recentLabelsFirst = "recentLabelsFirst"
        static let labelMenuBarExtras = "labelMenuBarExtras"
        static let fadeOlderLabels = "fadeOlderLabels"
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
