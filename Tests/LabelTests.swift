import AppKit
import Carbon.HIToolbox

@MainActor
func labelAlphabetTests() {
    let alphabet = LabelAlphabet("ASD")

    test("alphabet has a label for every pair of letters, first letter first") {
        expectEqual(alphabet.capacity, 9)
        expectEqual(alphabet.labels, ["AA", "AS", "AD", "SA", "SS", "SD", "DA", "DS", "DD"])
    }

    test("alphabet accepts only two-letter labels of its own letters") {
        expect(alphabet.isValid("SD"))
        expect(!alphabet.isValid("SF"))
        expect(!alphabet.isValid("A"))
        expect(!alphabet.isValid("AAA"))
    }
}

@MainActor
func settingsTests() {
    test("label letters are upper-cased, deduplicated and limited to A to Z") {
        expectEqual(Settings.validLabelCharacters("asdfa1 ö"), "ASDF")
    }

    test("label letters need at least two letters") {
        expect(Settings.validLabelCharacters("a") == nil)
        expect(Settings.validLabelCharacters("aa") == nil)
        expect(Settings.validLabelCharacters(nil) == nil)
    }

    test("colors survive a round trip through hex") {
        let color = NSColor(srgbRed: 1, green: 0.85, blue: 0.25, alpha: 1)
        expectEqual(Settings.hex(color), "#FFD940")
        expectEqual(Settings.color("#FFD940").map(Settings.hex), "#FFD940")
    }

    test("malformed hex colors are rejected") {
        expect(Settings.color("FFD940") == nil)
        expect(Settings.color("#FFD94") == nil)
        expect(Settings.color("#GGGGGG") == nil)
    }

    test("shortcut description lists modifiers in the usual order") {
        let shortcut = Settings.Shortcut(keyCode: 0, modifiers: cmdKey | shiftKey | controlKey, keyName: "F12")
        expectEqual(shortcut.description, "⌃⇧⌘F12")
    }
}

@MainActor
func labelStoreTests() {
    let alphabet = LabelAlphabet("ASD")

    test("new keys get labels in alphabet order") {
        let store = LabelStore(directory: nil)
        expectEqual(store.labels(for: ["a", "b", "c"], app: "app", alphabet: alphabet), ["AA", "AS", "AD"])
    }

    test("known keys keep their labels, in any order and with new keys among them") {
        let store = LabelStore(directory: nil)
        let first = store.labels(for: ["a", "b", "c"], app: "app", alphabet: alphabet)
        let second = store.labels(for: ["x", "c", "a"], app: "app", alphabet: alphabet)
        expectEqual(second[1], first[2])
        expectEqual(second[2], first[0])
        expect(second[0] != nil && !first.contains(second[0]), "new key gets a free label, got \(String(describing: second[0]))")
    }

    test("apps have separate tables") {
        let store = LabelStore(directory: nil)
        _ = store.labels(for: ["a", "b"], app: "one", alphabet: alphabet)
        expectEqual(store.labels(for: ["c"], app: "two", alphabet: alphabet), ["AA"])
    }

    test("keys past the capacity get no label") {
        let store = LabelStore(directory: nil)
        let labels = store.labels(for: (0..<11).map { "k\($0)" }, app: "app", alphabet: alphabet)
        expectEqual(labels.compactMap { $0 }.count, 9)
        expect(labels[9] == nil && labels[10] == nil)
    }

    test("a full table gives a new key the label seen longest ago") {
        let store = LabelStore(directory: nil)
        let keys = (0..<9).map { "k\($0)" }
        let first = store.labels(for: keys, app: "app", alphabet: alphabet)
        // Everything but k0 is seen again, so k0's label is the oldest.
        Thread.sleep(forTimeInterval: 0.01)
        _ = store.labels(for: Array(keys.dropFirst()), app: "app", alphabet: alphabet)
        let labels = store.labels(for: ["new"], app: "app", alphabet: alphabet)
        expectEqual(labels, [first[0]])
    }

    test("labels with letters no longer in the alphabet are dropped") {
        let store = LabelStore(directory: nil)
        _ = store.labels(for: ["a", "b"], app: "app", alphabet: LabelAlphabet("FG"))
        expectEqual(store.labels(for: ["a", "b"], app: "app", alphabet: alphabet), ["AA", "AS"])
    }

    test("labels start unused, and are recent once used") {
        let store = LabelStore(directory: nil)
        let label = store.labels(for: ["a"], app: "app", alphabet: alphabet)[0]!
        expectEqual(store.usage(of: label, app: "app"), .never)
        store.markUsed(label, app: "app")
        expectEqual(store.usage(of: label, app: "app"), .recent)
    }

    test("a label used over a week ago is stale") {
        let store = LabelStore(directory: nil)
        let label = store.labels(for: ["a"], app: "app", alphabet: alphabet)[0]!
        store.markUsed(label, app: "app", at: Date(timeIntervalSinceNow: -8 * 24 * 60 * 60))
        expectEqual(store.usage(of: label, app: "app"), .stale)
    }

    test("a label given to another element starts unused") {
        let store = LabelStore(directory: nil)
        let keys = (0..<9).map { "k\($0)" }
        let first = store.labels(for: keys, app: "app", alphabet: alphabet)
        store.markUsed(first[0]!, app: "app")
        Thread.sleep(forTimeInterval: 0.01)
        _ = store.labels(for: Array(keys.dropFirst()), app: "app", alphabet: alphabet)
        let label = store.labels(for: ["new"], app: "app", alphabet: alphabet)[0]!
        expectEqual(label, first[0]!)
        expectEqual(store.usage(of: label, app: "app"), .never)
    }

    test("a label seen again keeps its use") {
        let store = LabelStore(directory: nil)
        let label = store.labels(for: ["a"], app: "app", alphabet: alphabet)[0]!
        store.markUsed(label, app: "app")
        _ = store.labels(for: ["a"], app: "app", alphabet: alphabet)
        expectEqual(store.usage(of: label, app: "app"), .recent)
    }

    test("labels taken by another table are not given, not even to keys that had them") {
        let store = LabelStore(directory: nil)
        _ = store.labels(for: ["a"], app: "app", alphabet: alphabet)
        expectEqual(store.labels(for: ["a", "b"], app: "app", alphabet: alphabet, excluding: ["AA", "AD"]), ["AS", "SA"])
    }

    test("labels from the end leave the first labels to others") {
        let store = LabelStore(directory: nil)
        expectEqual(store.labels(for: ["a", "b"], app: "app", alphabet: alphabet, fromEnd: true), ["DD", "DS"])
    }

    test("tables are saved and read back") {
        // Under build/ rather than the system's temporary folder, which a sandbox may not let us write.
        let directory = URL(fileURLWithPath: "build/test-labels-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = LabelStore(directory: directory).labels(for: ["a", "b"], app: "app", alphabet: alphabet)
        // Saving runs on a background queue.
        Thread.sleep(forTimeInterval: 0.2)
        let second = LabelStore(directory: directory).labels(for: ["b", "a"], app: "app", alphabet: alphabet)
        expectEqual(second, [first[1], first[0]])
    }
}

@MainActor
func hintBuilderTests() {
    let element = AXRef(element: AXUIElementCreateSystemWide())
    func target(_ key: String, _ x: CGFloat, _ y: CGFloat) -> HintTarget {
        HintTarget(element: element, role: "AXButton", frame: CGRect(x: x, y: y, width: 20, height: 20), key: key)
    }

    test("targets are labeled in reading order") {
        let targets = [target("c", 0, 100), target("b", 50, 0), target("a", 0, 2)]
        var asked: [String] = []
        let hints = HintBuilder.hints(for: targets, labels: { keys in
            asked = keys
            return keys.map { $0.uppercased() + $0.uppercased() }
        }, toView: { $0 })
        expectEqual(asked, ["a", "b", "c"])
        expectEqual(hints.map(\.label), ["AA", "BB", "CC"])
    }

    test("targets with the same frame get one label") {
        let targets = [target("link", 10, 10), target("button", 10, 10)]
        let hints = HintBuilder.hints(for: targets, labels: { $0.map { _ in "AA" } }, toView: { $0 })
        expectEqual(hints.map(\.target.key), ["link"])
    }

    test("targets without a label are left out") {
        let targets = [target("a", 0, 0), target("b", 50, 0)]
        let hints = HintBuilder.hints(for: targets, labels: { _ in ["AA", nil] }, toView: { $0 })
        expectEqual(hints.map(\.target.key), ["a"])
    }
}

@MainActor
func screenGeometryTests() {
    // A 1000x800 primary screen and a 500x400 screen to its right, aligned at the bottom.
    let geometry = ScreenGeometry(cocoaFrames: [
        CGRect(x: 0, y: 0, width: 1000, height: 800),
        CGRect(x: 1000, y: 0, width: 500, height: 400),
    ])

    test("AX frames are flipped from the primary screen's top") {
        expectEqual(geometry.screens[0].axFrame, CGRect(x: 0, y: 0, width: 1000, height: 800))
        expectEqual(geometry.screens[1].axFrame, CGRect(x: 1000, y: 400, width: 500, height: 400))
    }

    test("converting to AppKit coordinates undoes the flip") {
        let axRect = CGRect(x: 10, y: 20, width: 30, height: 40)
        expectEqual(geometry.toCocoa(axRect), CGRect(x: 10, y: 740, width: 30, height: 40))
    }

    test("a window belongs to the screen that shows most of it") {
        let window = CGRect(x: 900, y: 450, width: 400, height: 100)
        expectEqual(geometry.screen(containing: window)?.index, 1)
        expect(geometry.screen(containing: CGRect(x: 5000, y: 0, width: 10, height: 10)) == nil)
    }
}

@MainActor
func keyNumberingTests() {
    let element = AXRef(element: AXUIElementCreateSystemWide())
    func target(_ key: String, _ x: CGFloat, _ y: CGFloat) -> HintTarget {
        HintTarget(element: element, role: "AXButton", frame: CGRect(x: x, y: y, width: 20, height: 20), key: key)
    }
    let project = ElementCollector.namedPrefix + "AXButton=Project@3"

    test("equal names are numbered in reading order, not walk order") {
        // IntelliJ: the tool window's Project tab is walked before the Project button left of it.
        let numbered = ElementCollector.numberingNamed([target(project, 41, 73), target(project, 0, 71)])
        expectEqual(numbered.map(\.key), [project + "[1]", project + "[0]"])
    }

    test("the Project button keeps its key when the tab goes away") {
        let numbered = ElementCollector.numberingNamed([target(project, 0, 71)])
        expectEqual(numbered.map(\.key), [project + "[0]"])
    }

    test("a name that shows a value is keyed by the label of the value") {
        // IntelliJ's branch button.
        expectEqual(ElementCollector.stableName(["", "", "main, menu", "Git Branch: main"]), "Git Branch")
        expectEqual(ElementCollector.stableName(["", "", "", "Git Branch: main"]), "Git Branch")
    }

    test("a help text with another value leaves the name alone") {
        expectEqual(ElementCollector.stableName(["", "Save", "", "Shortcut: ⌘S"]), "Save")
        expectEqual(ElementCollector.stableName(["", "", "", ""]), "")
    }

    test("unnamed keys are left alone") {
        let numbered = ElementCollector.numberingNamed([target("/AXWindow/AXButton=[0]", 0, 0)])
        expectEqual(numbered.map(\.key), ["/AXWindow/AXButton=[0]"])
    }
}

@MainActor
func overlayLevelTests() {
    let element = AXRef(element: AXUIElementCreateSystemWide())
    func hint(_ label: String, _ usage: LabelUsage) -> Hint {
        let frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        return Hint(target: HintTarget(element: element, role: "AXButton", frame: frame, key: label),
                    label: label, usage: usage, viewFrame: frame, viewTextFrame: nil)
    }

    test("each press shows the next level that has labels, then the first again") {
        let view = OverlayView()
        view.setHints([hint("AA", .recent), hint("AS", .never)])
        expectEqual(view.showNextLevel(), .never)
        expectEqual(view.showNextLevel(), .recent)
    }

    test("without recently used labels the first level is the next one that has labels") {
        let view = OverlayView()
        view.setHints([hint("AA", .stale), hint("AS", .never)])
        expectEqual(view.showNextLevel(), .never)
        expectEqual(view.showNextLevel(), .stale)
    }

    test("new hints from the walk keep the level") {
        let view = OverlayView()
        view.setHints([hint("AA", .recent), hint("AS", .stale), hint("SA", .never)])
        view.showNextLevel()
        view.setHints([hint("AA", .recent), hint("AS", .stale), hint("SA", .never)], keepTyped: true)
        expectEqual(view.showNextLevel(), .never)
    }
}
