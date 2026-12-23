import Foundation
import os

/// Shared loggers for failures the UI already reports in a friendlier form.
/// Everything stays on device: the app has no telemetry and sends no logs.
nonisolated enum AppLog {
    private static let subsystem =
        Bundle.main.bundleIdentifier ?? "LamoMLX"

    static let settings = Logger(subsystem: subsystem, category: "settings")
    static let history = Logger(subsystem: subsystem, category: "history")
    static let model = Logger(subsystem: subsystem, category: "model")
    static let notebook = Logger(subsystem: subsystem, category: "notebook")
    static let voice = Logger(subsystem: subsystem, category: "voice")
    static let downloads = Logger(subsystem: subsystem, category: "downloads")
    static let app = Logger(subsystem: subsystem, category: "app")
}
