import Foundation

/// Feature flag for the code runtime. Stage 4 enables it by default; users can
/// still turn it off in UserDefaults. The explicit mini-app bar switch and a
/// saved per-chat mode keep chat-style answers available.
nonisolated enum AgentRuntimeSettings {
    static let defaultsKey = "agentRuntime.v1"

    static var isEnabled: Bool {
        isEnabled(in: .standard)
    }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: defaultsKey) as? Bool) ?? true
    }

    static func setEnabled(
        _ enabled: Bool,
        in defaults: UserDefaults = .standard
    ) {
        defaults.set(enabled, forKey: defaultsKey)
    }
}
