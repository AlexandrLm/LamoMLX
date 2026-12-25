import Foundation
import Security
import os

/// Keys the user typed in. They stay in this device's keychain: not in
/// UserDefaults, backups of the settings file or iCloud.
nonisolated struct SecretStore: Sendable {
    let read: @Sendable (_ name: String) -> String?
    /// An empty value removes the key.
    let write: @Sendable (_ value: String, _ name: String) -> Void

    static let keychain = SecretStore(
        read: { name in
            var query = keychainItem(name)
            query[kSecReturnData] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data else {
                if status != errSecItemNotFound { report(status, "read") }
                return nil
            }
            return String(data: data, encoding: .utf8)
        },
        write: { value, name in
            let item = keychainItem(name)
            let deleted = SecItemDelete(item as CFDictionary)
            if deleted != errSecSuccess, deleted != errSecItemNotFound { report(deleted, "delete") }
            guard !value.isEmpty else { return }
            var attributes = item
            attributes[kSecValueData] = Data(value.utf8)
            attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(attributes as CFDictionary, nil)
            if added != errSecSuccess { report(added, "save") }
        })

    /// For tests and previews: nothing leaves the process.
    static func memory() -> SecretStore {
        let values = OSAllocatedUnfairLock(initialState: [String: String]())
        return SecretStore(
            read: { name in values.withLock { $0[name] } },
            write: { value, name in
                values.withLock { $0[name] = value.isEmpty ? nil : value }
            })
    }

    /// Tests run inside the real app, so only the app's own settings may
    /// reach the user's keychain.
    static func matching(_ defaults: UserDefaults) -> SecretStore {
        defaults === UserDefaults.standard ? .keychain : .memory()
    }

    private static func keychainItem(_ name: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "LamoMLX",
            kSecAttrAccount: name,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    private static func report(_ status: OSStatus, _ action: String) {
        AppLog.settings.error("Keychain \(action, privacy: .public) failed: \(status)")
    }
}
