import Foundation

extension UserDefaults {
    /// Empty settings for one test. The tests run inside the app, so
    /// `.standard` holds the choices of whoever uses it on this Mac: results
    /// must not depend on them, and a test must never change them.
    nonisolated static func scratch() -> UserDefaults {
        UserDefaults(suiteName: "LamoMLXTests-\(UUID().uuidString)")!
    }
}
