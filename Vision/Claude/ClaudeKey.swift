import Foundation
import Security

/// The Claude key pasted on this phone, kept in this iPhone's Keychain. It is never logged, backed up or
/// moved to another device.
nonisolated enum ClaudeKey {
    private static var place: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "in.brainbean.vision.claude",
            kSecAttrAccount: "key",
        ]
    }

    static var saved: String? {
        var item: CFTypeRef?
        let query = place.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Returns false when the Keychain refuses.
    static func save(_ key: String) -> Bool {
        remove()
        let item = place.merging([
            kSecValueData: Data(key.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        SecItemDelete(place as CFDictionary)
    }
}
