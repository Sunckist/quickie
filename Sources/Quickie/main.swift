import AppKit

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "--bench" {
    exit(Benchmark.run(arguments: Array(arguments.dropFirst())))
}
if arguments.first == "--inspect" {
    exit(Inspect.run(arguments: Array(arguments.dropFirst())))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
