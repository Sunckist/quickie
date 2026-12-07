import ApplicationServices

enum AccessibilityPermission {
    /// Returns whether Quickie may use the Accessibility API.
    /// With `prompt`, macOS shows its dialog that leads to System Settings when access is missing.
    static func isGranted(prompt: Bool = false) -> Bool {
        // The string value of kAXTrustedCheckOptionPrompt; the imported global is not concurrency-safe.
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
