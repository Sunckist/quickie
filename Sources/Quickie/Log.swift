import os

enum Log {
    static let subsystem = "com.github.sunckist.quickie"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let perf = Logger(subsystem: subsystem, category: "perf")
}
