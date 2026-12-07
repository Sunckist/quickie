import CoreGraphics

/// Clicks by posting mouse events, which works for every element that responds to the mouse,
/// unlike AXPress. The cursor is left where it clicked.
enum Clicker {
    /// `point` is in global display coordinates (origin at the top left of the primary screen),
    /// the same as AX coordinates.
    static func leftClick(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
    }
}
