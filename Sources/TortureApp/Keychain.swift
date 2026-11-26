import Foundation
import Security
import TortureCore

enum SettingsStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.torture.desktop",
         kSecAttrAccount as String: "backends"]
    }
    static func load() throws -> Configuration {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &result)
        if code == errSecItemNotFound { return Configuration() }
        guard code == errSecSuccess, let data = result as? Data,
              let config = try? JSONDecoder().decode(Configuration.self, from: data) else {
            throw AppFailure("Cannot read settings from Keychain. Unlock it and reopen Settings.")
        }
        return config
    }
    // Called only by the non-interactive launcher; don't put secrets in argv or prompt on the desktop.
    static func importFromStdin() -> Int32 {
        guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return 1 }
        defer { _ = SecKeychainSetUserInteractionAllowed(true) }
        do {
            let data = try FileHandle.standardInput.readToEnd() ?? Data()
            guard data.count <= 16_384 else { throw AppFailure("Settings input is too large.") }
            let config = try JSONDecoder().decode(Configuration.self, from: data)
            try save(config)
            guard try load() == config else { throw AppFailure("Settings could not be verified.") }
            return 0
        } catch {
            FileHandle.standardError.write(Data("Torture could not import settings into Keychain. Unlock it or save them in Settings.\n".utf8))
            return 1
        }
    }
    static func save(_ config: Configuration) throws {
        try config.validate()
        let data = try JSONEncoder().encode(config)
        let update = [kSecValueData as String: data]
        var code = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if code == errSecItemNotFound {
            var q = query.merging(update) { _, new in new }
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            code = SecItemAdd(q as CFDictionary, nil)
        }
        guard code == errSecSuccess else { throw AppFailure("Keychain did not save settings. Unlock it and try again.") }
    }
}
