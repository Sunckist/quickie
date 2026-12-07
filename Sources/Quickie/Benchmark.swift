import AppKit

/// `Quickie --bench <bundle id> [runs]`: walks the focused window of a running app several times
/// and prints how long each walk took. The terminal running it needs Accessibility access.
@MainActor
enum Benchmark {
    static func run(arguments: [String]) -> Int32 {
        guard let bundleID = arguments.first else {
            print("usage: Quickie --bench <bundle id> [runs]")
            return 2
        }
        let runs = arguments.dropFirst().first.flatMap(Int.init) ?? 10

        guard AccessibilityPermission.isGranted() else {
            print("no Accessibility access: allow the terminal app in System Settings > Privacy & Security > Accessibility")
            return 1
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            print("\(bundleID) is not running")
            return 1
        }

        AX.setGlobalMessagingTimeout()
        AccessibilityActivator.activate(pid: app.processIdentifier)

        guard let (window, windowFrame) = AX.focusedWindow(pid: app.processIdentifier) else {
            print("\(bundleID) has no focused window")
            return 1
        }
        let geometry = ScreenGeometry.current()
        let screenArea = (geometry.screen(containing: windowFrame) ?? geometry.screens.first)?.axFrame ?? windowFrame
        let windowArea = windowFrame.intersection(screenArea)

        print("\(bundleID): window \(describe(windowFrame)), \(runs) runs")
        var times: [Double] = []
        for run in 1...runs {
            let result = ElementCollector().collect(
                window: window, windowArea: windowArea, pid: app.processIdentifier, screenArea: screenArea
            )
            times.append(result.milliseconds)
            print(String(format: "  run %2d: %7.1f ms  %4d targets  %5d elements  %5d requests",
                         run, result.milliseconds, result.targets.count, result.visited, result.requests))
        }
        let sorted = times.sorted()
        print(String(format: "first %.1f ms, median %.1f ms, min %.1f ms", times[0], sorted[sorted.count / 2], sorted[0]))
        return 0
    }

    private static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
    }
}
