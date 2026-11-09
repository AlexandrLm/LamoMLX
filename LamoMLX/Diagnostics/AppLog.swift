import Foundation
import os

/// Shared loggers for failures the UI already reports in a friendlier form.
/// Everything stays on device: the app has no telemetry and sends no logs.
nonisolated enum AppLog {
    private static let subsystem =
        Bundle.main.bundleIdentifier ?? "LamoMLX"

    static let memory = Logger(subsystem: subsystem, category: "memory")
    static let settings = Logger(subsystem: subsystem, category: "settings")
    static let history = Logger(subsystem: subsystem, category: "history")
}
