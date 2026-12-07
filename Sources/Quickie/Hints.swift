import CoreGraphics

/// Labels are two characters from 18 letters, 324 in all. A fixed length means no label is the
/// prefix of another, so a label is complete as soon as its last letter is typed.
enum LabelAlphabet {
    static let characters = Array("ASDFGHJKLQWERTYUIO")
    static let length = 2
    static let capacity = characters.count * characters.count

    static func label(at index: Int) -> String {
        precondition(index >= 0 && index < capacity)
        return String([characters[index / characters.count], characters[index % characters.count]])
    }

    static func contains(_ character: Character) -> Bool {
        characters.contains(character)
    }
}

/// A target with its label, ready to draw.
struct Hint {
    let target: HintTarget
    let label: String
    /// The visible part of the target in the overlay view's coordinates.
    let viewFrame: CGRect
    /// The target's text frame (see HintTarget.textFrame) in the overlay view's coordinates.
    let viewTextFrame: CGRect?
}

enum HintBuilder {
    /// Labels the targets with `labels`, which returns one label per key (see LabelStore).
    /// Targets with the same frame, such as a link and the button inside it, get one label.
    /// They are passed in reading order, so an app's first labels run top to bottom and left to right.
    static func hints(
        for targets: [HintTarget], labels: ([String]) -> [String?], toView: (CGRect) -> CGRect
    ) -> [Hint] {
        var seenFrames = Set<FrameKey>()
        let unique = targets.filter { seenFrames.insert(FrameKey($0.frame)).inserted }
        let ordered = unique.sorted { a, b in
            if abs(a.frame.minY - b.frame.minY) > 4 { return a.frame.minY < b.frame.minY }
            return a.frame.minX < b.frame.minX
        }
        if ordered.count > LabelAlphabet.capacity {
            Log.app.notice("\(ordered.count) targets, only \(LabelAlphabet.capacity) get labels")
        }
        let assigned = labels(ordered.map(\.key))
        return zip(ordered, assigned).compactMap { target, label in
            label.map {
                Hint(target: target, label: $0, viewFrame: toView(target.frame), viewTextFrame: target.textFrame.map(toView))
            }
        }
    }

    private struct FrameKey: Hashable {
        let x, y, width, height: Int

        init(_ rect: CGRect) {
            x = Int(rect.minX.rounded())
            y = Int(rect.minY.rounded())
            width = Int(rect.width.rounded())
            height = Int(rect.height.rounded())
        }
    }
}
