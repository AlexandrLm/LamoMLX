import Foundation
import Testing

@testable import LamoMLX

struct AgentRuntimeSettingsTests {
    @Test func codeRuntimeIsOnByDefaultAndCanBeDisabled() throws {
        let name = "AgentRuntimeSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(AgentRuntimeSettings.isEnabled(in: defaults))

        AgentRuntimeSettings.setEnabled(false, in: defaults)
        #expect(!AgentRuntimeSettings.isEnabled(in: defaults))

        AgentRuntimeSettings.setEnabled(true, in: defaults)
        #expect(AgentRuntimeSettings.isEnabled(in: defaults))
    }
}
