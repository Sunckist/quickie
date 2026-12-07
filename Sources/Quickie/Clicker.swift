import CoreGraphics

enum ClickKind {
    case left
    case right
}

/// Clicks by posting mouse events, which works for every element that responds to the mouse,
/// unlike AXPress. The cursor is left where it clicked.
enum Clicker {
    /// `point` is in global display coordinates (origin at the top left of the primary screen),
    /// the same as AX coordinates.
    static func click(_ kind: ClickKind, at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = switch kind {
        case .left: (.leftMouseDown, .leftMouseUp, .left)
        case .right: (.rightMouseDown, .rightMouseUp, .right)
        }
        for type in [down, up] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            // Shift is still held for a right click; a shift-click means something else to most apps.
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
    }
}
