import ApplicationServices

/// A clickable element found in the target window.
struct HintTarget: Sendable {
    let element: AXRef
    let role: String
    /// The visible part of the element, in AX coordinates.
    let frame: CGRect
}

struct CollectResult: Sendable {
    let targets: [HintTarget]
    /// Elements whose attributes were read.
    let visited: Int
    /// Requests sent to the target app.
    let requests: Int
    let milliseconds: Double
}

/// Walks the accessibility tree of a window and collects what can be clicked.
///
/// Most of the time goes to round trips to the target app, which answers them one by one on
/// its main thread, so the walk is built to send as few requests as possible:
/// - role, subrole, position and size come in one request per element,
/// - children are only fetched for roles that can have clickable descendants,
/// - action names are only fetched when the role does not decide whether an element is clickable,
/// - web content is fetched with one search-predicate request instead of walking the DOM tree,
/// - elements outside the visible area are skipped along with their subtrees.
///
/// Not thread-safe: use one collector per walk.
final class ElementCollector {
    private static let attributeNames = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute]
    private static let maxDepth = 128

    private var targets: [HintTarget] = []
    private var visited = 0
    private var requests = 0

    /// Collects the clickable elements of `window` that lie within `visibleArea` (AX coordinates).
    func collect(window: AXRef, visibleArea: CGRect) -> CollectResult {
        let start = ContinuousClock.now
        targets = []
        visited = 0
        requests = 0

        _ = visit(window.element, clip: visibleArea, depth: 0)

        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        return CollectResult(targets: targets, visited: visited, requests: requests, milliseconds: milliseconds)
    }

    /// Returns the number of targets found in the subtree of `element`, itself included.
    private func visit(_ element: AXUIElement, clip: CGRect, depth: Int) -> Int {
        guard depth < Self.maxDepth else { return 0 }

        let values = AX.attributes(element, Self.attributeNames)
        requests += 1
        visited += 1
        guard let role = values[0] as? String else { return 0 }
        let frame: CGRect = {
            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { return .null }
            return CGRect(origin: origin, size: size)
        }()

        // Containers sometimes report an empty frame while their children have real ones,
        // so only a non-empty frame outside the visible area prunes the subtree.
        let hasFrame = !frame.isNull && !frame.isEmpty
        if hasFrame && !frame.intersects(clip) { return 0 }

        if role == "AXWebArea", let found = collectWebArea(element, frame: hasFrame ? frame.intersection(clip) : clip) {
            return found
        }

        var found = 0
        if !Roles.leaves.contains(role) {
            let childClip = hasFrame && Roles.clipping.contains(role) ? clip.intersection(frame) : clip
            let childAttribute = Roles.withVisibleRows.contains(role) ? kAXVisibleRowsAttribute : kAXChildrenAttribute
            let children = AX.elements(element, childAttribute)
            requests += 1
            for child in children {
                found += visit(child, clip: childClip, depth: depth + 1)
            }
        }

        if hasFrame && isClickable(element, role: role, clickableDescendants: found) {
            targets.append(HintTarget(element: AXRef(element: element), role: role, frame: frame.intersection(clip)))
            found += 1
        }
        return found
    }

    private func isClickable(_ element: AXUIElement, role: String, clickableDescendants: Int) -> Bool {
        if Roles.clickable.contains(role) { return true }
        if Roles.notClickable.contains(role) { return false }
        // Table rows rarely list actions but select on click; label them unless their cells have targets.
        if role == kAXRowRole { return clickableDescendants == 0 }
        requests += 1
        return AX.actionNames(element).contains { !Roles.ignoredActions.contains($0) }
    }

    /// Fetches the controls and links of a web area with one search-predicate request.
    /// Returns nil when the web area does not support it, so the caller walks it instead.
    private func collectWebArea(_ webArea: AXUIElement, frame visibleFrame: CGRect) -> Int? {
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
        for element in elements {
            let values = AX.attributes(element, Self.attributeNames)
            requests += 1
            visited += 1
            guard let role = values[0] as? String,
                  let origin = AX.point(values[2]), let size = AX.size(values[3]) else { continue }
            let frame = CGRect(origin: origin, size: size)
            guard !frame.isEmpty, frame.intersects(visibleFrame) else { continue }
            targets.append(HintTarget(element: AXRef(element: element), role: role, frame: frame.intersection(visibleFrame)))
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
