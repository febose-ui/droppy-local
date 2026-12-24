import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    func reloadHistory() {
        historyUnavailable = false
        loadItems()
        pruneExpired()
    }

    func loadItems() {
        let stored: Data?
        if isEncryptionEnabled, let encryption {
            if let cipher = defaults.data(forKey: Self.encryptedStorageKey) {
                do { stored = try encryption.decrypt(cipher) }
                catch {
                    // A lost or changed key must not produce made-up clips.
                    historyUnavailable = true
                    stored = nil
                }
            } else {
                // The owner switched encryption on but the one-time migration
                // has not run yet: the plaintext is still the source of truth.
                stored = defaults.data(forKey: storageKey)
            }
        } else if defaults.data(forKey: Self.encryptedStorageKey) != nil {
            historyUnavailable = true
            stored = nil
        } else {
            stored = defaults.data(forKey: storageKey)
            if stored == nil, defaults.data(forKey: Self.corruptedStorageKey) != nil {
                historyUnavailable = true
            }
        }
        guard let stored, let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: stored) else {
            if let stored, !isEncryptionEnabled,
               defaults.data(forKey: Self.encryptedStorageKey) == nil {
                historyUnavailable = true
                if defaults.data(forKey: Self.corruptedStorageKey) == nil {
                    defaults.set(stored, forKey: Self.corruptedStorageKey)
                }
                defaults.removeObject(forKey: storageKey)
            }
            return
        }
        if !isEncryptionEnabled, defaults.data(forKey: Self.encryptedStorageKey) == nil {
            historyUnavailable = false
        }
        // Earlier builds seeded these three demo clips on first launch, each
        // with its own detail. Match the exact seeded (detail, text) pair so a
        // genuine copy, import or sync of the same string is kept — the old
        // text-only match silently deleted those on every launch and on the
        // next save.
        let demoClips: Set<String> = [
            "Terminal command|git checkout -b feature/droppy-island",
            "Design link|https://droppy.design/island-spec.pdf",
            "Study notes|Physics Chapter 4: Electric Potential and Capacitance",
        ]
        self.items = decoded.filter { item in
            guard !item.isPinned else { return true }
            return !demoClips.contains("\(item.detail ?? "")|\(item.text)")
        }
    }

    func saveItems() {
        // An undecryptable history (or enabled encryption without a key) is
        // never overwritten by an empty, plaintext, or wrong-key rewrite.
        if historyUnavailable, defaults.data(forKey: Self.encryptedStorageKey) != nil { return }
        if isEncryptionEnabled, encryption == nil { return }
        guard let data = try? JSONEncoder().encode(items) else { return }
        if isEncryptionEnabled, let encryption {
            guard let cipher = try? encryption.encrypt(data) else { return }
            defaults.set(cipher, forKey: Self.encryptedStorageKey)
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(data, forKey: storageKey)
            defaults.removeObject(forKey: Self.encryptedStorageKey)
        }
    }

    /// The explicit Settings action that switches encryption. Migrates the
    /// current history once in either direction; returns a message to show if
    /// the change could not be completed. Nothing enables itself.
    @discardableResult
    func setEncryptionEnabled(_ enabled: Bool) -> String? {
        if enabled == isEncryptionEnabled {
            if enabled, historyUnavailable, defaults.data(forKey: Self.encryptedStorageKey) != nil {
                return "Saved history can’t be decrypted with the available Keychain key. It was left untouched."
            }
            defaults.set(enabled, forKey: Self.encryptionEnabledKey)
            return nil
        }
        if enabled {
            let crypto: ClipboardEncryption
            if let existing = encryption { crypto = existing }
            else {
                do { crypto = try ClipboardEncryption.loadOrCreateKey() }
                catch { return "The encryption key couldn’t be stored in the Keychain." }
            }
            // A saved ciphertext we could not open earlier may now be readable
            // (the Keychain key was restored). Recover it before any rewrite;
            // never replace an undecryptable history with an empty one.
            if historyUnavailable, let cipher = defaults.data(forKey: Self.encryptedStorageKey) {
                guard let plain = try? crypto.decrypt(cipher),
                      let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: plain) else {
                    return "Saved history can’t be decrypted with the available Keychain key. It was left untouched."
                }
                items = decoded
                historyUnavailable = false
            }
            guard let plain = try? JSONEncoder().encode(items),
                  let cipher = try? crypto.encrypt(plain) else {
                return "The saved history couldn’t be encrypted. Nothing was changed."
            }
            defaults.set(cipher, forKey: Self.encryptedStorageKey)
            defaults.removeObject(forKey: storageKey)
            encryption = crypto
            isEncryptionEnabled = true
            historyUnavailable = false
            defaults.set(true, forKey: Self.encryptionEnabledKey)
            return nil
        }
        // Disabling writes the same history back as plaintext, once.
        guard let crypto = encryption else {
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            isEncryptionEnabled = false
            historyUnavailable = defaults.data(forKey: Self.encryptedStorageKey) != nil
            return historyUnavailable ? "The Keychain key isn’t available, so the encrypted history was left untouched." : nil
        }
        guard let cipher = defaults.data(forKey: Self.encryptedStorageKey) else {
            encryption = nil
            isEncryptionEnabled = false
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            return nil
        }
        do {
            let plain = try crypto.decrypt(cipher)
            defaults.set(plain, forKey: storageKey)
            defaults.removeObject(forKey: Self.encryptedStorageKey)
            encryption = nil
            isEncryptionEnabled = false
            historyUnavailable = false
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            return nil
        } catch {
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            isEncryptionEnabled = false
            historyUnavailable = true
            return "The saved history couldn’t be decrypted. It was left encrypted, not replaced."
        }
    }
}
