import CoreGraphics

/// The letters labels are made of. Labels are two letters, so 18 letters give 324 labels. A fixed
/// length means no label is the prefix of another, so a label is complete as soon as its last letter
/// is typed.
struct LabelAlphabet: Equatable {
    static let length = 2

    /// The letters from the settings.
    @MainActor
    static var current: LabelAlphabet { LabelAlphabet(Settings.shared.labelCharacters) }

    let characters: [Character]

    init(_ characters: String) {
        self.characters = Array(characters)
    }

    var capacity: Int { characters.count * characters.count }

    /// All labels, in order of preference: the first letter's pairs first.
    var labels: [String] { (0..<capacity).map(label(at:)) }

    func label(at index: Int) -> String {
        precondition(index >= 0 && index < capacity)
        return String([characters[index / characters.count], characters[index % characters.count]])
    }

    func contains(_ character: Character) -> Bool {
        characters.contains(character)
    }

    /// Whether `label` can be typed with these letters.
    func isValid(_ label: String) -> Bool {
        label.count == Self.length && label.allSatisfy(contains)
    }
}

/// A target with its label, ready to draw.
struct Hint {
    let target: HintTarget
    let label: String
    var usage: LabelUsage = .recent
    /// The visible part of the target in the overlay view's coordinates.
    let viewFrame: CGRect
    /// The target's text frame (see HintTarget.textFrame) in the overlay view's coordinates.
    let viewTextFrame: CGRect?
}

enum HintBuilder {
    /// Labels the targets with `labels`, which returns one label per key (see LabelStore), and gives
    /// each label its `usage`.
    /// Targets with the same frame, such as a link and the button inside it, get one label.
    /// They are passed in reading order, so an app's first labels run top to bottom and left to right.
    /// Targets the labels run out for are left out.
    static func hints(
        for targets: [HintTarget], labels: ([String]) -> [String?], usage: (String) -> LabelUsage = { _ in .recent },
        toView: (CGRect) -> CGRect
    ) -> [Hint] {
        var seenFrames = Set<FrameKey>()
        let unique = targets.filter { seenFrames.insert(FrameKey($0.frame)).inserted }
        let ordered = unique.sorted { a, b in
            if abs(a.frame.minY - b.frame.minY) > 4 { return a.frame.minY < b.frame.minY }
            return a.frame.minX < b.frame.minX
        }
        let assigned = labels(ordered.map(\.key))
        return zip(ordered, assigned).compactMap { target, label in
            label.map {
                Hint(target: target, label: $0, usage: usage($0), viewFrame: toView(target.frame),
                     viewTextFrame: target.textFrame.map(toView))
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
