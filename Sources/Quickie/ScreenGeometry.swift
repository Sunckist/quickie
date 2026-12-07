import AppKit

/// The screens in both coordinate systems: AppKit's (origin at the bottom left of the primary
/// screen, y up) and the Accessibility API's (origin at the top left, y down).
struct ScreenGeometry: Sendable {
    struct Screen: Sendable {
        let index: Int
        let cocoaFrame: CGRect
        let axFrame: CGRect
    }

    let screens: [Screen]
    private let primaryHeight: CGFloat

    @MainActor
    static func current() -> ScreenGeometry {
        ScreenGeometry(cocoaFrames: NSScreen.screens.map(\.frame))
    }

    /// `cocoaFrames` are the screens' frames in AppKit coordinates, the primary screen first.
    init(cocoaFrames: [CGRect]) {
        let primaryHeight = cocoaFrames.first?.height ?? 0
        screens = cocoaFrames.enumerated().map { index, frame in
            Screen(index: index, cocoaFrame: frame, axFrame: Self.axRect(frame, primaryHeight: primaryHeight))
        }
        self.primaryHeight = primaryHeight
    }

    /// The screen that shows most of `axRect`, if any.
    func screen(containing axRect: CGRect) -> Screen? {
        screens
            .map { ($0, $0.axFrame.intersection(axRect)) }
            .filter { !$0.1.isNull }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?
            .0
    }

    func toCocoa(_ axRect: CGRect) -> CGRect {
        Self.axRect(axRect, primaryHeight: primaryHeight)
    }

    /// Flips a rect between the two systems; the conversion is its own inverse.
    private static func axRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
