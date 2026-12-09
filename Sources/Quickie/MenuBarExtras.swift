import AppKit

/// Collects the menu bar extras: the status icons on the right of the menu bar, such as Wi-Fi, the
/// clock and the icons of apps like Dropbox. Each belongs to its own process, which lists them in its
/// AXExtrasMenuBar. Every running app is asked; they answer in parallel, and not on the frontmost
/// app's main thread, so this runs alongside the walk of its window.
///
/// Keys are "extras/<owner>/<role>[index]", the same in every app, so each icon keeps its label across
/// apps (see OverlayController). Names are left out, as some icons show their state as their name, such
/// as a usage meter.
enum MenuBarExtras {
    static let keyPrefix = "extras/"

    private static let attributeNames = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute]

    /// The extras of the apps with `pids` within `screenArea`, in AX coordinates. Quickie's own are
    /// left out, see ownExtras().
    static func collect(pids: [pid_t], screenArea: CGRect) -> [HintTarget] {
        let own = ProcessInfo.processInfo.processIdentifier
        let pids = pids.filter { $0 != own }
        let results = Results(count: pids.count)
        DispatchQueue.concurrentPerform(iterations: pids.count) { index in
            results.set(index, extras(of: pids[index], screenArea: screenArea))
        }
        return results.all
    }

    /// Collects the extras on a background queue, to wait for once the walk is done.
    final class Pending: @unchecked Sendable {
        private let group = DispatchGroup()
        private var targets: [HintTarget] = []

        init(pids: [pid_t], screenArea: CGRect) {
            group.enter()
            DispatchQueue.global(qos: .userInteractive).async {
                self.targets = MenuBarExtras.collect(pids: pids, screenArea: screenArea)
                self.group.leave()
            }
        }

        func wait() -> [HintTarget] {
            group.wait()
            return targets
        }
    }

    /// The apps that may have extras: every running app. The window list would tell which have them,
    /// but without Screen Recording access it leaves their windows out. Read on the main thread, as
    /// NSWorkspace wants.
    @MainActor
    static func candidatePids() -> [pid_t] {
        NSWorkspace.shared.runningApplications.map(\.processIdentifier).filter { $0 > 0 }
    }

    /// Quickie's own icon. Quickie answers requests to itself on the thread that sends them, and its
    /// views may only be read on the main thread.
    @MainActor
    static func ownExtras() -> [HintTarget] {
        extras(of: ProcessInfo.processInfo.processIdentifier, screenArea: .infinite)
    }

    /// Most apps have no extras, and an app that hangs would hold up the walk, so each gets little time.
    private static let timeout: Float = 0.1

    static func extras(of pid: pid_t, screenArea: CGRect) -> [HintTarget] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let bar = AX.attribute(app, kAXExtrasMenuBarAttribute),
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid-\(pid)"

        var counts: [String: Int] = [:]
        return AX.elements(bar as! AXUIElement, kAXChildrenAttribute).compactMap { item in
            let values = AX.attributes(item, attributeNames)
            guard let role = values[0] as? String,
                  let origin = AX.point(values[1]), let size = AX.size(values[2]) else { return nil }
            let step = role
            let index = counts[step, default: 0]
            counts[step] = index + 1

            let frame = CGRect(origin: origin, size: size)
            guard !frame.isEmpty, frame.intersects(screenArea) else { return nil }
            return HintTarget(element: AXRef(element: item), role: role, frame: frame.intersection(screenArea),
                              key: "\(keyPrefix)\(owner)/\(step)[\(index)]")
        }
    }

    /// The results of the parallel requests, one slot per process, in window list order.
    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var slots: [[HintTarget]]

        init(count: Int) {
            slots = Array(repeating: [], count: count)
        }

        func set(_ index: Int, _ targets: [HintTarget]) {
            lock.withLock { slots[index] = targets }
        }

        var all: [HintTarget] {
            lock.withLock { slots.flatMap { $0 } }
        }
    }
}
