import Foundation

/// How this process was started.
nonisolated enum LaunchMode {
    case normal
    /// The app hosts the unit tests.
    case tests
    /// A smoke test, benchmark or sample screen from the command line.
    case diagnostics

    static let current: LaunchMode = {
        let process = ProcessInfo.processInfo
        if process.environment.keys.contains(where: { $0.hasPrefix("XCTest") }) { return .tests }
        let flags = [
            "--perf-bench", "--draft-bench", "--parity-check", "--notebook-eval", "--screen",
        ]
        let isDiagnostic = process.arguments.contains {
            flags.contains($0) || $0.hasSuffix("smoke-test")
        }
        return isDiagnostic ? .diagnostics : .normal
    }()

    /// Whether the user's chats, notebooks and settings may be opened.
    var usesOwnData: Bool { self == .normal }
}
