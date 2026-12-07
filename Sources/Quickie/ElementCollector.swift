import ApplicationServices

/// A clickable element found in the target window.
struct HintTarget: Sendable {
    let element: AXRef
    let role: String
    /// The visible part of the element, in AX coordinates.
    let frame: CGRect
    /// Identifies the element across activations, for stable labels. Built from the element's
    /// place in the window, see ElementCollector.
    let key: String
}

struct CollectResult: Sendable {
    let targets: [HintTarget]
    /// Elements whose attributes were read.
    let visited: Int
    /// Requests sent to the target app.
    let requests: Int
    let milliseconds: Double
}

/// Walks the accessibility tree of a window, and the app's menu bar, and collects what can be clicked.
///
/// Most of the time goes to round trips to the target app, which answers them one by one on
/// its main thread, so the walk is built to send as few requests as possible:
/// - role, subrole, position and size come in one request per element,
/// - children are only fetched for roles that can have clickable descendants,
/// - action names are only fetched when the role does not decide whether an element is clickable,
/// - web content is fetched with one search-predicate request instead of walking the DOM tree,
/// - elements outside the visible area are skipped along with their subtrees.
///
/// Each target gets a key that stays the same as long as the element does: the path from the window
/// and a last step naming the element itself. Path steps hold only role, identifier and index among
/// siblings with the same role and identifier, because the titles of containers name the document or
/// view (the window, a web area, Slack's channel), and would change every label with it. The last step
/// adds the element's title or description and counts siblings by that name instead. Web elements are
/// named by DOM id, URL or name after the path to their web area, since the search-predicate request
/// returns them without a path.
///
/// Not thread-safe: use one collector per walk.
final class ElementCollector {
    /// Fetched in one request per element; the names cost no extra round trip.
    private static let attributeNames = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
        kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
    ]
    private static let webAttributeNames = attributeNames + [kAXURLAttribute, "AXDOMIdentifier"]
    private static let maxNameLength = 40
    private static let maxDepth = 128

    private var targets: [HintTarget] = []
    private var visited = 0
    private var requests = 0

    /// Collects the clickable elements of `window` within `windowArea`, and the items of the menu bar of
    /// the app with `pid` within `screenArea`. Areas are in AX coordinates.
    func collect(window: AXRef?, windowArea: CGRect, pid: pid_t, screenArea: CGRect) -> CollectResult {
        let start = ContinuousClock.now
        targets = []
        visited = 0
        requests = 0

        if let window {
            var siblingCounts: [String: Int] = [:]
            _ = visit(window.element, clip: windowArea, path: "", siblingCounts: &siblingCounts, depth: 0)
        }
        // The app answers requests one at a time, so the menu bar is not walked in parallel:
        // that would not finish sooner.
        collectMenuBar(pid: pid, clip: screenArea)

        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        return CollectResult(targets: targets, visited: visited, requests: requests, milliseconds: milliseconds)
    }

    /// Returns the number of targets found in the subtree of `element`, itself included.
    /// `siblingCounts` counts the siblings visited so far per step, for the steps' indexes.
    private func visit(
        _ element: AXUIElement, clip: CGRect, path parentPath: String, siblingCounts: inout [String: Int], depth: Int
    ) -> Int {
        guard depth < Self.maxDepth else { return 0 }

        let values = AX.attributes(element, Self.attributeNames)
        requests += 1
        visited += 1
        guard let role = values[0] as? String else { return 0 }

        let pathStep = Self.step("\(role):\(Self.name(values[4], values[1]))", counts: &siblingCounts)
        let path = "\(parentPath)/\(pathStep)"
        let key = "\(parentPath)/" + Self.step("\(role)=\(Self.name(values[4], values[5], values[6]))", counts: &siblingCounts)

        let frame: CGRect = {
            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { return .null }
            return CGRect(origin: origin, size: size)
        }()

        // Containers sometimes report an empty frame while their children have real ones,
        // so only a non-empty frame outside the visible area prunes the subtree.
        let hasFrame = !frame.isNull && !frame.isEmpty
        if hasFrame && !frame.intersects(clip) { return 0 }

        if role == "AXWebArea",
           let found = collectWebArea(element, frame: hasFrame ? frame.intersection(clip) : clip, path: path) {
            return found
        }

        var found = 0
        if !Roles.leaves.contains(role) {
            let childClip = hasFrame && Roles.clipping.contains(role) ? clip.intersection(frame) : clip
            let childAttribute = Roles.withVisibleRows.contains(role) ? kAXVisibleRowsAttribute : kAXChildrenAttribute
            let children = AX.elements(element, childAttribute)
            requests += 1
            var childCounts: [String: Int] = [:]
            for child in children {
                found += visit(child, clip: childClip, path: path, siblingCounts: &childCounts, depth: depth + 1)
            }
        }

        if hasFrame && isClickable(element, role: role, clickableDescendants: found) {
            targets.append(HintTarget(element: AXRef(element: element), role: role, frame: frame.intersection(clip), key: key))
            found += 1
        }
        return found
    }

    /// `step` with its index among the siblings counted so far with the same step.
    private static func step(_ step: String, counts: inout [String: Int]) -> String {
        let index = counts[step, default: 0]
        counts[step] = index + 1
        return "\(step)[\(index)]"
    }

    /// The first non-empty string among `values`, shortened; empty if there is none.
    private static func name(_ values: AnyObject?...) -> String {
        for value in values {
            let string = (value as? String) ?? (value as? URL)?.absoluteString
            if let string, !string.isEmpty {
                return String(string.prefix(maxNameLength))
            }
        }
        return ""
    }

    private func isClickable(_ element: AXUIElement, role: String, clickableDescendants: Int) -> Bool {
        if Roles.clickable.contains(role) { return true }
        if Roles.notClickable.contains(role) { return false }
        // Table rows rarely list actions but select on click; label them unless their cells have targets.
        if role == kAXRowRole { return clickableDescendants == 0 }
        requests += 1
        return AX.actionNames(element).contains { !Roles.ignoredActions.contains($0) }
    }

    /// Collects the items of the app's menu bar: the Apple menu and the app's own menus.
    private func collectMenuBar(pid: pid_t, clip: CGRect) {
        requests += 1
        guard let value = AX.attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return }
        let items = AX.elements(value as! AXUIElement, kAXChildrenAttribute)
        requests += 1

        var counts: [String: Int] = [:]
        for item in items {
            let values = AX.attributes(item, Self.attributeNames)
            requests += 1
            visited += 1
            guard let role = values[0] as? String else { continue }
            let step = Self.step("\(role)=\(Self.name(values[4], values[5], values[6]))", counts: &counts)

            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { continue }
            let frame = CGRect(origin: origin, size: size)
            guard !frame.isEmpty, frame.intersects(clip) else { continue }
            targets.append(HintTarget(
                element: AXRef(element: item), role: role, frame: frame.intersection(clip), key: "menubar/\(step)"
            ))
        }
    }

    /// Fetches the controls and links of a web area with one search-predicate request.
    /// Returns nil when the web area does not support it, so the caller walks it instead.
    private func collectWebArea(_ webArea: AXUIElement, frame visibleFrame: CGRect, path: String) -> Int? {
        let query: [String: Any] = [
            "AXSearchKey": [
                "AXButtonSearchKey", "AXCheckBoxSearchKey", "AXControlSearchKey", "AXLinkSearchKey",
                "AXRadioGroupSearchKey", "AXTextFieldSearchKey",
            ],
            "AXDirection": "AXDirectionNext",
            "AXImmediateDescendantsOnly": false,
            "AXResultsLimit": -1,
            "AXVisibleOnly": true,
        ]
        requests += 1
        guard let elements = AX.parameterizedAttribute(webArea, "AXUIElementsForSearchPredicate", query as CFDictionary)
                as? [AXUIElement] else { return nil }

        var found = 0
        var counts: [String: Int] = [:]
        for element in elements {
            let values = AX.attributes(element, Self.webAttributeNames)
            requests += 1
            visited += 1
            guard let role = values[0] as? String else { continue }

            // DOM id, link target, then the visible name; the index separates equal ones.
            let step = Self.step("\(role)=\(Self.name(values[8], values[7], values[5], values[6]))", counts: &counts)

            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { continue }
            let frame = CGRect(origin: origin, size: size)
            guard !frame.isEmpty, frame.intersects(visibleFrame) else { continue }
            targets.append(HintTarget(
                element: AXRef(element: element), role: role, frame: frame.intersection(visibleFrame),
                key: "\(path)>\(step)"
            ))
            found += 1
        }
        return found
    }
}

private enum Roles {
    static let clickable: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox",
        "AXTextField", "AXTextArea", "AXLink", "AXDisclosureTriangle", "AXSlider", "AXIncrementor",
        "AXColorWell", "AXDateField", "AXMenuBarItem", "AXMenuItem", "AXDockItem",
    ]

    static let notClickable: Set<String> = [
        "AXApplication", "AXWindow", "AXSheet", "AXDrawer", "AXScrollArea", "AXScrollBar", "AXSplitGroup",
        "AXSplitter", "AXToolbar", "AXLayoutArea", "AXTabGroup", "AXRadioGroup", "AXList", "AXTable",
        "AXOutline", "AXBrowser", "AXColumn", "AXWebArea", "AXMenuBar", "AXMenu", "AXValueIndicator",
        "AXStaticText", "AXHeading", "AXProgressIndicator", "AXBusyIndicator", "AXLevelIndicator",
        "AXGrowArea", "AXMatte", "AXRuler",
    ]

    /// Roles whose children are never worth a request.
    static let leaves: Set<String> = [
        "AXStaticText", "AXImage", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXTextField", "AXTextArea", "AXSlider", "AXIncrementor", "AXDisclosureTriangle",
        "AXValueIndicator", "AXScrollBar", "AXSplitter", "AXColorWell", "AXProgressIndicator",
        "AXBusyIndicator", "AXLevelIndicator",
    ]

    /// Roles that hide what lies outside their frame.
    static let clipping: Set<String> = ["AXWindow", "AXScrollArea", "AXWebArea"]

    /// Roles whose rows can number in the thousands: fetch only the visible ones.
    static let withVisibleRows: Set<String> = ["AXTable", "AXOutline"]

    static let ignoredActions: Set<String> = [
        "AXShowMenu", "AXScrollToVisible", "AXShowDefaultUI", "AXShowAlternateUI", "AXRaise",
    ]
}
