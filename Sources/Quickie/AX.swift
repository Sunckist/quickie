import ApplicationServices

/// An AXUIElement that may cross threads. The Accessibility client API is thread-safe;
/// AXUIElement is only missing the Sendable annotation.
struct AXRef: @unchecked Sendable, Hashable {
    let element: AXUIElement
}

/// Thin wrappers around the Accessibility C API. Each call is one round trip to the target app.
enum AX {
    /// Upper bound for a single request, so a hung app cannot block Quickie for the default six seconds.
    static let messagingTimeout: Float = 0.5

    static func setGlobalMessagingTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
    }

    /// Fetches several attributes in one request. Missing attributes come back as nil.
    static func attributes(_ element: AXUIElement, _ names: [String]) -> [AnyObject?] {
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(), &values)
        guard error == .success, let array = values as [AnyObject]?, array.count == names.count else {
            return Array(repeating: nil, count: names.count)
        }
        return array.map { value in
            // Attributes the element lacks are returned as AXValues holding an AXError.
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError {
                return nil
            }
            return value
        }
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(element, name) as? [AXUIElement] ?? []
    }

    static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    static func parameterizedAttribute(_ element: AXUIElement, _ name: String, _ parameter: AnyObject) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value) == .success else {
            return nil
        }
        return value
    }

    /// Whether the attribute can be changed; true when the app does not say.
    static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return true }
        return settable.boolValue
    }

    @discardableResult
    static func setAttribute(_ element: AXUIElement, _ name: String, _ value: AnyObject) -> AXError {
        AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    static func point(_ value: AnyObject?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    static func size(_ value: AnyObject?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    /// The focused window of the app with `pid`, and its frame in AX coordinates
    /// (origin at the top left of the primary screen, y pointing down).
    static func focusedWindow(pid: pid_t) -> (window: AXRef, frame: CGRect)? {
        let app = AXUIElementCreateApplication(pid)
        guard let value = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let window = value as! AXUIElement
        let values = attributes(window, [kAXPositionAttribute, kAXSizeAttribute])
        guard let origin = point(values[0]), let size = size(values[1]) else { return nil }
        return (AXRef(element: window), CGRect(origin: origin, size: size))
    }
}
