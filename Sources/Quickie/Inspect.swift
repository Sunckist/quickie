import AppKit

/// `Quickie --inspect <bundle id> <label>`: prints every attribute and action of the element behind
/// a label in the focused window of a running app, to see why it is labeled. The label is looked up
/// in the app's saved label table, so it must have been shown before.
///
/// `Quickie --inspect <bundle id>`: lists every element that would get a label, with its saved label,
/// role, frame and key, to compare the keys of two states of a window.
///
/// `Quickie --inspect --mouse`: after 3 seconds, prints the element under the mouse pointer and each
/// of its ancestors, to see why an element gets no label.
///
/// The terminal running it needs Accessibility access.
@MainActor
enum Inspect {
    static func run(arguments: [String]) -> Int32 {
        if arguments == ["--mouse"] {
            return inspectMouse()
        }
        if arguments == ["--extras"] {
            return inspectExtras()
        }
        guard arguments.count == 1 || arguments.count == 2 else {
            print("usage: Quickie --inspect <bundle id> [label] | --inspect --mouse")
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
        printAncestors(of: target.element.element)
        printSiblings(of: target.element.element)
        return 0
    }

    private static func printAncestors(of start: AXUIElement) {
        print("\nancestors, nearest first:")
        var element: AXUIElement? = AX.attribute(start, kAXParentAttribute).map { $0 as! AXUIElement }
        while let current = element {
            print("  " + summary(of: current))
            if AX.attribute(current, kAXRoleAttribute) as? String == "AXApplication" { break }
            element = AX.attribute(current, kAXParentAttribute).map { $0 as! AXUIElement }
        }
    }

    /// What each running app lists in its AXExtrasMenuBar, and the targets MenuBarExtras makes of them.
    private static func inspectExtras() -> Int32 {
        AX.setGlobalMessagingTimeout()
        let screen = ScreenGeometry.current().screens.first?.axFrame ?? .infinite
        let pids = MenuBarExtras.candidatePids()
        let start = ContinuousClock.now
        let all = MenuBarExtras.collect(pids: pids, screenArea: screen)
        print("\(all.count) extras of \(pids.count) apps in \(ContinuousClock.now - start)\n")
        for pid in pids {
            let targets = MenuBarExtras.extras(of: pid, screenArea: screen)
            guard !targets.isEmpty else { continue }
            print(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)")
            for target in targets {
                print("  \(summary(of: target.element.element))\n    -> \(target.key)")
            }
        }
        return 0
    }

    private static func inspectMouse() -> Int32 {
        guard AccessibilityPermission.isGranted() else {
            print("no Accessibility access")
            return 1
        }
        AX.setGlobalMessagingTimeout()
        Thread.sleep(forTimeInterval: 3)
        let mouse = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard status == .success, let hit else {
            print("no element at \(point): \(status.rawValue)")
            return 1
        }

        print("element at \(Int(point.x)),\(Int(point.y)):\n")
        printDetails(of: hit)
        printAncestors(of: hit)
        print("\nchildren:")
        for child in AX.attribute(hit, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            print("  " + summary(of: child))
        }

        // The parent an element reports can skip levels (Java does), so also search from the window
        // down, through every element whose frame holds the point.
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        if let window = AX.focusedWindow(pid: pid)?.window.element {
            print("\nfrom the focused window down to the point:")
            let last = printPath(from: window, to: point, depth: 0)
            print("\nthe last element on that path:\n")
            printDetails(of: last)
            for name in [kAXChildrenAttribute, kAXTabsAttribute, kAXVisibleChildrenAttribute, kAXContentsAttribute] {
                var count: CFIndex = 0
                let status = AXUIElementGetAttributeValueCount(last, name as CFString, &count)
                print("\n\(name): \(status == .success ? "\(count)" : "error \(status.rawValue)")")
                for child in AX.elements(last, name) {
                    print("  " + summary(of: child))
                }
            }
        }
        return 0
    }

    /// Prints the path and returns its last element.
    @discardableResult
    private static func printPath(from element: AXUIElement, to point: CGPoint, depth: Int) -> AXUIElement {
        guard depth < 40 else { return element }
        let indent = String(repeating: "  ", count: depth + 1)
        print(indent + summary(of: element))
        if let role = AX.attribute(element, kAXRoleAttribute) as? String, role == "AXTable" || role == "AXOutline" {
            for name in [kAXRowsAttribute, kAXVisibleRowsAttribute] {
                let rows = AX.elements(element, name)
                print("\(indent)  \(name): \(rows.count), the first ones:")
                for row in rows.prefix(6) {
                    print("\(indent)    " + summary(of: row))
                }
            }
        }
        let children = AX.elements(element, kAXChildrenAttribute) + AX.elements(element, kAXTabsAttribute)
        for child in children {
            let origin = AX.point(AX.attribute(child, kAXPositionAttribute))
            let size = AX.size(AX.attribute(child, kAXSizeAttribute))
            guard let origin, let size, CGRect(origin: origin, size: size).contains(point) else { continue }
            return printPath(from: child, to: point, depth: depth + 1)
        }
        return element
    }

    /// Role, subrole, names, frame and actions on one line.
    private static func summary(of element: AXUIElement) -> String {
        let role = AX.attribute(element, kAXRoleAttribute) as? String ?? "?"
        let subrole = AX.attribute(element, kAXSubroleAttribute) as? String
        let names = [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .compactMap { AX.attribute(element, $0) as? String }
            .filter { !$0.isEmpty }
        let origin = AX.point(AX.attribute(element, kAXPositionAttribute))
        let size = AX.size(AX.attribute(element, kAXSizeAttribute))
        let frame = origin.flatMap { origin in size.map { CGRect(origin: origin, size: $0) } }
        let frameText = frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "no frame"
        let actions = AX.actionNames(element)
        return "\(role)\(subrole.map { "/\($0)" } ?? "") \(names.map { "\"\($0)\"" }.joined(separator: " ")) "
            + "[\(frameText)] actions: \(actions.isEmpty ? "-" : actions.joined(separator: ","))"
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
        let parameterizedNames = parameterized as? [String] ?? []
        print("parameterized attributes: \(parameterizedNames.joined(separator: ", "))")

        // The text's font and colors, which can tell a title from a tab.
        if parameterizedNames.contains("AXAttributedStringForRange"),
           let text = AX.attribute(element, kAXValueAttribute) as? String, !text.isEmpty {
            var range = CFRange(location: 0, length: (text as NSString).length)
            if let rangeValue = AXValueCreate(.cfRange, &range),
               let attributed = AX.parameterizedAttribute(element, "AXAttributedStringForRange", rangeValue) {
                print("attributed string: \(String(describing: attributed).replacingOccurrences(of: "\n", with: " "))")
            }
        }
    }

    private static func printSiblings(of element: AXUIElement) {
        guard let parent = AX.attribute(element, kAXParentAttribute) else { return }
        print("\nsiblings, the element marked with >:")
        for sibling in AX.elements(parent as! AXUIElement, kAXChildrenAttribute) {
            print((CFEqual(sibling, element) ? "> " : "  ") + summary(of: sibling))
        }
    }

    private static func describe(_ value: AnyObject?) -> String {
        guard let value else { return "-" }
        if CFGetTypeID(value) == AXUIElementGetTypeID() { return "<element>" }
        if let array = value as? [AnyObject] { return "[\(array.count) items]" }
        let text = String(describing: value).replacingOccurrences(of: "\n", with: " ")
        return text.count > 100 ? String(text.prefix(100)) + "…" : text
    }
}
