import AppKit

/// `Quickie --inspect <bundle id> <label>`: prints every attribute and action of the element behind
/// a label in the focused window of a running app, to see why it is labeled. The label is looked up
/// in the app's saved label table, so it must have been shown before.
///
/// `Quickie --inspect <bundle id>`: lists every element that would get a label, with its saved label,
/// role, frame and key, to compare the keys of two states of a window.
///
/// The terminal running it needs Accessibility access.
@MainActor
enum Inspect {
    static func run(arguments: [String]) -> Int32 {
        guard arguments.count == 1 || arguments.count == 2 else {
            print("usage: Quickie --inspect <bundle id> [label]")
            return 2
        }
        let bundleID = arguments[0]
        let label = arguments.count == 2 ? arguments[1].uppercased() : nil

        guard AccessibilityPermission.isGranted() else {
            print("no Accessibility access: allow the terminal app in System Settings > Privacy & Security > Accessibility")
            return 1
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            print("\(bundleID) is not running")
            return 1
        }
        let table = savedTable(app: bundleID)

        AX.setGlobalMessagingTimeout()
        let pid = app.processIdentifier
        let focused = AX.focusedWindow(pid: pid)
        let geometry = ScreenGeometry.current()
        let screen = focused.flatMap { geometry.screen(containing: $0.frame) } ?? geometry.screens.first
        guard let screenArea = screen?.axFrame else { return 1 }
        let result = ElementCollector().collect(
            window: focused?.window, windowArea: focused.map { $0.frame.intersection(screenArea) } ?? .null,
            pid: pid, screenArea: screenArea
        )
        guard let label else {
            listTargets(result.targets, table: table)
            return 0
        }
        guard let key = table[label]?["key"] as? String else {
            print("no label \(label) saved for \(bundleID)")
            return 1
        }
        guard let target = result.targets.first(where: { $0.key == key }) else {
            print("\(label) (\(key)) is not in the focused window now")
            return 1
        }

        print("\(label): \(target.role) at \(target.frame)\nkey: \(key)\n")
        printDetails(of: target.element.element)
        return 0
    }

    /// Label to entry, as LabelStore saves it.
    private static func savedTable(app: String) -> [String: [String: Any]] {
        guard let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Quickie/labels/\(app).json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
        return table
    }

    private static func listTargets(_ targets: [HintTarget], table: [String: [String: Any]]) {
        var labelByKey: [String: String] = [:]
        for (label, entry) in table {
            if let key = entry["key"] as? String { labelByKey[key] = label }
        }
        for target in targets {
            let f = target.frame
            let frame = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
            let label = labelByKey[target.key] ?? "--"
            print("\(label)  \(target.role.padding(toLength: 16, withPad: " ", startingAt: 0)) \(frame.padding(toLength: 20, withPad: " ", startingAt: 0)) \(target.key)")
        }
    }

    private static func printDetails(of element: AXUIElement) {
        var names: CFArray?
        AXUIElementCopyAttributeNames(element, &names)
        print("attributes (* settable):")
        for name in (names as? [String] ?? []).sorted() {
            let settable = AX.isSettable(element, name) ? "*" : " "
            print("  \(settable) \(name) = \(describe(AX.attribute(element, name)))")
        }

        print("actions: \(AX.actionNames(element).joined(separator: ", "))")

        var parameterized: CFArray?
        AXUIElementCopyParameterizedAttributeNames(element, &parameterized)
        print("parameterized attributes: \((parameterized as? [String] ?? []).joined(separator: ", "))")
    }

    private static func describe(_ value: AnyObject?) -> String {
        guard let value else { return "-" }
        if CFGetTypeID(value) == AXUIElementGetTypeID() { return "<element>" }
        if let array = value as? [AnyObject] { return "[\(array.count) items]" }
        let text = String(describing: value).replacingOccurrences(of: "\n", with: " ")
        return text.count > 100 ? String(text.prefix(100)) + "…" : text
    }
}
