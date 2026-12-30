import Foundation
import Security

/// The sign-in, kept in this iPhone's Keychain. It is never logged, backed up or moved to
/// another device. The password is not kept at all.
nonisolated struct Vault {
    struct SignIn: Codable, Equatable {
        let token: String
        /// As Tessera last described them, so the app also opens without a connection.
        var user: TesseraUser
    }

    /// Tests use another name, so they never touch a real sign-in.
    var service = "in.brainbean.vision.tessera"

    private func place(_ service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "key"]
    }

    var saved: SignIn? {
        var item: CFTypeRef?
        let query = place(service).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SignIn.self, from: data)
    }

    /// Returns false when the Keychain refuses.
    @discardableResult func save(_ signIn: SignIn) -> Bool {
        remove()
        guard let data = try? JSONEncoder().encode(signIn) else { return false }
        let item = place(service).merging([
            kSecValueData: data,
            // Work with the glasses can go on while the phone is locked.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove() {
        SecItemDelete(place(service) as CFDictionary)
    }

    /// Up to build 5 the Claude key was kept on the phone. It lives at Tessera now, so the
    /// old copy goes. Remove this once nobody updates from build 5 any more.
    func removeOldClaudeKey() {
        SecItemDelete(place("in.brainbean.vision.claude") as CFDictionary)
    }
}
