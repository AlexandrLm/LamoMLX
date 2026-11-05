import Foundation

/// Feature flag for the code runtime. Stage 2 ships it off: chats keep the
/// existing prompt, tools and project merge. Stage 4 can flip the default after
/// device testing.
nonisolated enum AgentRuntimeSettings {
    static let defaultsKey = "agentRuntime.v1"

    static var isEnabled: Bool {
        isEnabled(in: .standard)
    }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: defaultsKey) as? Bool) ?? false
    }

    static func setEnabled(
        _ enabled: Bool,
        in defaults: UserDefaults = .standard
    ) {
        defaults.set(enabled, forKey: defaultsKey)
    }
}
