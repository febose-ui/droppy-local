import CryptoKit
import Foundation
import Security

/// Presented in Settings as a short message; never carries key material.
enum ClipboardEncryptionError: Error {
    case keychain(OSStatus)
    case random
    case invalidKey
}

/// Optional at-rest encryption for the saved clipboard history. A random
/// AES-256-GCM key lives only in this Mac's Keychain; the stored payload is a
/// CryptoKit combined box (nonce + ciphertext + tag), so a changed byte or a
/// different key fails to open rather than yielding a fabricated clip.
struct ClipboardEncryption {
    static let service = "local.febose.droppy.clipboard"
    static let account = "history-key"
    /// The toggle is raw so Settings can define it here without touching the
    /// shared registry; this file is its single source of truth.
    static let enabledKey = "settings.clipboard.encryptHistory"
    private static let keyBytes = 32

    let key: SymmetricKey

    /// Constructed directly by tests and by the service with an injected key.
    init(key: SymmetricKey) { self.key = key }

    /// Reads the random key from the Keychain, creating it once on first use.
    /// No key bytes are logged, printed or exported anywhere.
    static func loadOrCreateKey() throws -> ClipboardEncryption {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let found = SecItemCopyMatching(query as CFDictionary, &item)
        if found == errSecSuccess {
            guard let data = item as? Data, data.count == keyBytes else { throw ClipboardEncryptionError.invalidKey }
            return ClipboardEncryption(key: SymmetricKey(data: data))
        }
        guard found == errSecItemNotFound else { throw ClipboardEncryptionError.keychain(found) }

        var bytes = [UInt8](repeating: 0, count: keyBytes)
        guard SecRandomCopyBytes(kSecRandomDefault, keyBytes, &bytes) == errSecSuccess else {
            throw ClipboardEncryptionError.random
        }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(bytes),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let added = SecItemAdd(add as CFDictionary, nil)
        if added == errSecSuccess { return ClipboardEncryption(key: SymmetricKey(data: Data(bytes))) }
        if added == errSecDuplicateItem {
            // Another launch won the race; use the key it stored.
            var existing: CFTypeRef?
            let again = SecItemCopyMatching(query as CFDictionary, &existing)
            guard again == errSecSuccess, let data = existing as? Data, data.count == keyBytes else {
                throw ClipboardEncryptionError.keychain(again)
            }
            return ClipboardEncryption(key: SymmetricKey(data: data))
        }
        throw ClipboardEncryptionError.keychain(added)
    }

    func encrypt(_ plaintext: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce())
        guard let combined = sealed.combined else { throw ClipboardEncryptionError.invalidKey }
        return combined
    }

    func decrypt(_ combined: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key)
    }
}
