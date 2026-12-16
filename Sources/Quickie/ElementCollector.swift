import ApplicationServices

/// A clickable element found in the target window.
struct HintTarget: Sendable {
    let element: AXRef
    let role: String
    /// The visible part of the element, in AX coordinates.
    let frame: CGRect
    /// Identifies the element across activations, for stable labels. Built from the element's
    /// place in the window, see ElementCollector.
    var key: String
    /// For wide elements, such as list rows and sidebar links, the visible part of their first text,
    /// so the label can sit under the text instead of in the middle of the row.
    var textFrame: CGRect? = nil
}

struct CollectResult: Sendable {
    let targets: [HintTarget]
    /// The menu bar extras, if asked for; see MenuBarExtras.
    let extras: [HintTarget]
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
/// Each target gets a key that stays the same as long as the element does. A named element (by
/// identifier, title, description or help) is keyed by role, name and depth, with an index for equal
/// targets, so it keeps its label when the window's layout changes around it. An unnamed element is
/// keyed by its path from the window, where each step holds only role, identifier and index among siblings with the
/// same role and identifier: the titles of containers name the document or view (the window, a web
/// area, Slack's channel) and would change every label with it. Web elements are keyed by DOM id, URL
/// or name, since the search-predicate request returns them without a path.
///
/// Not thread-safe: use one collector per walk.
final class ElementCollector {
    /// Fetched in one request per element; the names cost no extra round trip.
    private static let attributeNames = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
        kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
    ]
    /// Java's tool window tabs, as in IntelliJ, are static text without actions; having AXSelected
    /// and no children tells them from plain text, and AXIndex from the tool window's title, see
    /// isClickable. Only Java's text fields have AXEdited.
    private static let walkAttributeNames = attributeNames + [kAXSelectedAttribute, "AXEdited", "AXIndex"]
    private static let webAttributeNames = attributeNames + [kAXURLAttribute, "AXDOMIdentifier"]
    private static let maxNameLength = 40
    private static let maxDepth = 128

    private var targets: [HintTarget] = []
    private var visited = 0
    private var requests = 0

    /// Collects the clickable elements of `window` within `windowArea`, and the items of the menu bar of
    /// the app with `pid` within `screenArea`; and in parallel, the menu bar extras of the apps with
    /// `extrasPids` within it. Areas are in AX coordinates.
    func collect(
        window: AXRef?, windowArea: CGRect, pid: pid_t, screenArea: CGRect, extrasPids: [pid_t] = []
    ) -> CollectResult {
        let start = ContinuousClock.now
        let extras = extrasPids.isEmpty ? nil : MenuBarExtras.Pending(pids: extrasPids, screenArea: screenArea)
        targets = []
        visited = 0
        requests = 0

        if let window {
            var siblingCounts: [String: Int] = [:]
            _ = visit(window.element, clip: windowArea, path: "", siblingCounts: &siblingCounts, depth: 0)
        }
        // The app answers requests one at a time, so the menu bar is not walked in parallel:
        // that would not finish sooner. Quickie has no menu bar of its own on screen.
        if pid != ProcessInfo.processInfo.processIdentifier {
            collectMenuBar(pid: pid, clip: screenArea)
        }
        targets = Self.numberingNamed(targets)
        let extraTargets = extras?.wait() ?? []

        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        return CollectResult(targets: targets, extras: extraTargets, visited: visited, requests: requests,
                             milliseconds: milliseconds)
    }

    private struct Visit {
        /// Targets in the subtree, the element itself included.
        var found = 0
        /// The visible part of the first static text in the subtree, at most maxTextDepth levels down.
        var textFrame: CGRect?
        /// The number of levels from the element down to that text.
        var textLevel = 0
    }

    /// Levels below an element searched for its text, see HintTarget.textFrame.
    private static let maxTextDepth = 3
    /// Elements this much wider than tall get their label under their text.
    private static let wideAspectRatio: CGFloat = 3
    private static let minWideWidth: CGFloat = 60

    /// `siblingCounts` counts the siblings visited so far per step, for the steps' indexes.
    private func visit(
        _ element: AXUIElement, clip: CGRect, path parentPath: String, siblingCounts: inout [String: Int], depth: Int
    ) -> Visit {
        guard depth < Self.maxDepth else { return Visit() }

        let values = AX.attributes(element, Self.walkAttributeNames)
        requests += 1
        visited += 1
        guard let role = values[0] as? String else { return Visit() }

        let pathStep = Self.step("\(role):\(Self.name(values[4], values[1]))", counts: &siblingCounts)
        let path = "\(parentPath)/\(pathStep)"
        // Named elements are keyed by role, name and depth, so they keep their label when the window's
        // layout changes around them, as when IntelliJ opens a tool window. Equal ones are numbered
        // after the walk, see numberingNamed. Unnamed elements fall back to their path.
        let name = Self.stableName([values[4], values[5], values[6], values[7]].map { $0 as? String ?? "" })
        let key = name.isEmpty
            ? "\(parentPath)/" + Self.step("\(role)=", counts: &siblingCounts)
            : "\(Self.namedPrefix)\(role)=\(name)@\(depth)"

        let frame: CGRect = {
            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { return .null }
            return CGRect(origin: origin, size: size)
        }()

        // Containers sometimes report an empty frame while their children have real ones,
        // so only a non-empty frame outside the visible area prunes the subtree.
        let hasFrame = !frame.isNull && !frame.isEmpty
        if hasFrame && !frame.intersects(clip) { return Visit() }

        if role == "AXWebArea",
           let found = collectWebArea(element, frame: hasFrame ? frame.intersection(clip) : clip) {
            return Visit(found: found)
        }

        var result = Visit()
        if role == kAXStaticTextRole && hasFrame {
            result.textFrame = frame.intersection(clip)
        }
        if !Roles.leaves.contains(role) {
            let childClip = hasFrame && Roles.clipping.contains(role) ? clip.intersection(frame) : clip
            var childCounts: [String: Int] = [:]
            for child in children(of: element, role: role, clip: childClip) {
                let childVisit = visit(child, clip: childClip, path: path, siblingCounts: &childCounts, depth: depth + 1)
                result.found += childVisit.found
                if result.textFrame == nil, let text = childVisit.textFrame, childVisit.textLevel < Self.maxTextDepth {
                    result.textFrame = text
                    result.textLevel = childVisit.textLevel + 1
                }
            }
        }

        // Java reports components it does not show at the screen origin; nothing real sits exactly there.
        if hasFrame && frame.origin != .zero && isClickable(
            element, role: role, selectable: values[8] != nil, edited: values[9] as? Bool, index: values[10] as? Int,
            clickableDescendants: result.found
        ) {
            let visible = frame.intersection(clip)
            targets.append(HintTarget(
                element: AXRef(element: element), role: role, frame: visible, key: key,
                textFrame: Self.isWide(visible) ? result.textFrame : nil
            ))
            result.found += 1
        }
        return result
    }

    /// The children worth visiting: the visible rows of tables, and the visible children of tab groups.
    /// Java tab groups, as in IntelliJ's editor, list their tabs among the children as dead elements
    /// that answer no request, and the live tabs only among the visible children. Apps without
    /// visible children for a tab group get its children. Java tables and trees, as in IntelliJ's Git
    /// log, list no visible rows; only their first visible row is visited, see firstRow(of:within:).
    private func children(of element: AXUIElement, role: String, clip: CGRect) -> [AXUIElement] {
        requests += 1
        if Roles.withVisibleRows.contains(role) {
            let rows = AX.elements(element, kAXVisibleRowsAttribute)
            if !rows.isEmpty { return rows }
            return firstRow(of: element, within: clip).map { [$0] } ?? []
        }
        if role == kAXTabGroupRole, let visible = AX.attribute(element, kAXVisibleChildrenAttribute) as? [AXUIElement] {
            return visible
        }
        if role == kAXTabGroupRole {
            requests += 1
        }
        return AX.elements(element, kAXChildrenAttribute)
    }

    /// The first row of `element` that is mostly within `clip`. Labeling it is enough to focus the
    /// list, as the arrow keys reach the others, and labeling every row would clutter IntelliJ's lists
    /// and trees. Java's trees list their rows near the visible ones as visible children, but their
    /// tables list cells there, whose frames are wrong; see firstOfAllRows for those.
    private func firstRow(of element: AXUIElement, within clip: CGRect) -> AXUIElement? {
        requests += 1
        for child in AX.elements(element, kAXVisibleChildrenAttribute) {
            requests += 1
            let values = AX.attributes(child, [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute])
            guard values[0] as? String == kAXRowRole else { return firstOfAllRows(of: element, within: clip) }
            guard let origin = AX.point(values[1]), let size = AX.size(values[2]) else { continue }
            let frame = CGRect(origin: origin, size: size)
            if frame.midY > clip.minY { return frame.midY < clip.maxY ? child : nil }
        }
        return nil
    }

    /// The first row of `element` that is mostly within `clip`, searched among all its rows. They can
    /// number in the thousands, but are in order from top to bottom, so a binary search on their
    /// frames finds it. Java's trees give these rows empty frames; Java's tables give real ones.
    private func firstOfAllRows(of element: AXUIElement, within clip: CGRect) -> AXUIElement? {
        requests += 1
        let rows = AX.elements(element, kAXRowsAttribute)
        func frame(_ index: Int) -> CGRect? {
            requests += 1
            let values = AX.attributes(rows[index], [kAXPositionAttribute, kAXSizeAttribute])
            guard let origin = AX.point(values[0]), let size = AX.size(values[1]) else { return nil }
            return CGRect(origin: origin, size: size)
        }

        var first = 0
        var end = rows.count
        while first < end {
            let middle = (first + end) / 2
            if let frame = frame(middle), frame.midY <= clip.minY {
                first = middle + 1
            } else {
                end = middle
            }
        }
        guard first < rows.count, let frame = frame(first), frame.midY < clip.maxY else { return nil }
        return rows[first]
    }

    /// Read-only text fields, which Java apps such as IntelliJ use for selectable labels, are not
    /// worth a label; native apps report such labels as static text. Java reports their value as
    /// settable all the same, and gives them no actions; isClickable tells Java's apart. Other apps'
    /// editable fields have at least AXShowMenu for their cut, copy and paste menu.
    private func isEditable(_ element: AXUIElement) -> Bool {
        requests += 1
        return !AX.actionNames(element).isEmpty
    }

    private func hasChildren(_ element: AXUIElement) -> Bool {
        requests += 1
        // An error, as for an element without the attribute, leaves the count at 0.
        var count: CFIndex = 0
        _ = AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count)
        return count > 0
    }

    static let namedPrefix = "named/"

    /// Appends an index to the keys of named targets with equal keys, in reading order (top to bottom,
    /// then left to right) rather than walk order. Elements that come and go, such as the Project tab
    /// of the tool window IntelliJ opens right of its Project button, then only shift the index of
    /// equal names below or right of them. Only targets count, not every element with the name.
    static func numberingNamed(_ targets: [HintTarget]) -> [HintTarget] {
        var targets = targets
        let named = targets.indices
            .filter { targets[$0].key.hasPrefix(namedPrefix) }
            .sorted { readsBefore(targets[$0].frame, targets[$1].frame) }
        var counts: [String: Int] = [:]
        for index in named {
            targets[index].key = step(targets[index].key, counts: &counts)
        }
        return targets
    }

    /// Reading order; frames within a few points of the same top count as one row.
    private static func readsBefore(_ a: CGRect, _ b: CGRect) -> Bool {
        if abs(a.minY - b.minY) > 4 { return a.minY < b.minY }
        return a.minX < b.minX
    }

    private static func isWide(_ frame: CGRect) -> Bool {
        frame.width >= minWideWidth && frame.width >= wideAspectRatio * frame.height
    }

    /// The visible part of the first static text inside a web element, found with a search-predicate
    /// request on the element. Nil if there is none, or if the app searched outside the element.
    private func webTextFrame(of element: AXUIElement, frame: CGRect) -> CGRect? {
        let query: [String: Any] = [
            "AXSearchKey": "AXStaticTextSearchKey",
            "AXDirection": "AXDirectionNext",
            "AXImmediateDescendantsOnly": false,
            "AXResultsLimit": 1,
            "AXVisibleOnly": true,
        ]
        requests += 1
        guard let texts = AX.parameterizedAttribute(element, "AXUIElementsForSearchPredicate", query as CFDictionary)
                as? [AXUIElement], let text = texts.first else { return nil }
        let values = AX.attributes(text, [kAXPositionAttribute, kAXSizeAttribute])
        requests += 1
        guard let origin = AX.point(values[0]), let size = AX.size(values[1]) else { return nil }
        let textFrame = CGRect(origin: origin, size: size).intersection(frame)
        return textFrame.isNull || textFrame.isEmpty ? nil : textFrame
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

    /// The first non-empty name, shortened; empty if there is none. Unless a name reads "<label>: <value>"
    /// and the first name holds the value: then the value is what changes, and the label is the name.
    /// IntelliJ's branch button is described as "main, menu", with the help "Git Branch: main".
    static func stableName(_ names: [String]) -> String {
        let names = names.filter { !$0.isEmpty }
        guard let first = names.first else { return "" }
        for name in names {
            guard let colon = name.range(of: ": ") else { continue }
            let label = name[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
            let value = name[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty && !value.isEmpty && first.contains(value) {
                return String(label.prefix(maxNameLength))
            }
        }
        return String(first.prefix(maxNameLength))
    }

    private func isClickable(
        _ element: AXUIElement, role: String, selectable: Bool, edited: Bool?, index: Int?, clickableDescendants: Int
    ) -> Bool {
        if Roles.textInputs.contains(role) {
            // Java says every text field is edited, read-only HTML panes too, but those have children.
            guard let edited else { return isEditable(element) }
            return edited && !hasChildren(element)
        }
        // Selectable text in IntelliJ, such as a branch name in the Git log, also has AXSelected, but
        // has children where tabs have none. The tool window's title, which does nothing when
        // clicked, looks like a tab but is the first child of the tool window, before the tabs.
        if role == kAXStaticTextRole && selectable { return index != 0 && !hasChildren(element) }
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
        let start = ContinuousClock.now
        var value: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(
            webArea, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &value
        )
        let elapsed = ContinuousClock.now - start
        guard let elements = value as? [AXUIElement] else {
            Log.perf.notice("web area search failed after \(elapsed, privacy: .public): AXError \(error.rawValue)")
            return nil
        }
        Log.perf.info("web area search: \(elements.count) elements in \(elapsed, privacy: .public)")

        var found = 0
        var counts: [String: Int] = [:]
        for element in elements {
            let values = AX.attributes(element, Self.webAttributeNames)
            requests += 1
            visited += 1
            guard let role = values[0] as? String, !Roles.notClickableOnWeb.contains(role) else { continue }

            // DOM id, link target, then the visible name; the index separates equal ones.
            let step = Self.step("\(role)=\(Self.name(values[9], values[8], values[5], values[6]))", counts: &counts)

            guard let origin = AX.point(values[2]), let size = AX.size(values[3]) else { continue }
            let frame = CGRect(origin: origin, size: size)
            guard !frame.isEmpty, frame.intersects(visibleFrame) else { continue }
            if Roles.textInputs.contains(role) && !isEditable(element) { continue }
            let visible = frame.intersection(visibleFrame)
            targets.append(HintTarget(
                element: AXRef(element: element), role: role, frame: visible, key: "web/\(step)",
                textFrame: Self.isWide(visible) ? webTextFrame(of: element, frame: visible) : nil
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

    /// Roles the web search predicate returns because they take keyboard focus, though clicking them
    /// does nothing useful: lists, trees and Slack's message containers. Their rows and controls are
    /// returned on their own.
    static let notClickableOnWeb = notClickable.union(["AXGroup"])

    /// Roles that take text, labeled only when editable.
    static let textInputs: Set<String> = ["AXTextField", "AXTextArea"]

    /// Roles whose children are never worth a request.
    static let leaves: Set<String> = [
        "AXStaticText", "AXImage", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXTextField", "AXTextArea", "AXSlider", "AXIncrementor", "AXDisclosureTriangle",
        "AXValueIndicator", "AXScrollBar", "AXSplitter", "AXColorWell", "AXProgressIndicator",
        "AXBusyIndicator", "AXLevelIndicator",
    ]

    /// Roles that hide what lies outside their frame. Java tab groups, as IntelliJ's editor, keep
    /// tabs that do not fit outside their frame, under the tool windows beside them.
    static let clipping: Set<String> = ["AXWindow", "AXScrollArea", "AXWebArea", "AXTabGroup"]

    /// Roles whose rows can number in the thousands: fetch only the visible ones.
    static let withVisibleRows: Set<String> = ["AXTable", "AXOutline"]

    static let ignoredActions: Set<String> = [
        "AXShowMenu", "AXScrollToVisible", "AXShowDefaultUI", "AXShowAlternateUI", "AXRaise",
    ]
}
