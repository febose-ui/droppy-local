//! `ClipboardEncryption` — AES-256-GCM with an injectable key provider.
//! The stored payload is CryptoKit's combined box: nonce(12) ‖ ciphertext ‖
//! tag(16). A changed byte or a different key fails to open rather than
//! yielding a fabricated clip. The Keychain read/create itself stays behind
//! the app seam; this is the pure cipher half.

use aes_gcm::aead::{Aead, KeyInit, OsRng};
use aes_gcm::{AeadCore, Aes256Gcm, Key, Nonce};

#[derive(Debug, PartialEq, Eq)]
pub enum EncryptionError {
    Keychain(i32),
    Random,
    InvalidKey,
    Crypto,
}

pub const SERVICE: &str = "local.febose.droppy.clipboard";
pub const ACCOUNT: &str = "history-key";
/// The toggle's raw defaults key — this file is its single source of truth.
pub const ENABLED_KEY: &str = "settings.clipboard.encryptHistory";
pub const KEY_BYTES: usize = 32;

pub struct ClipboardEncryption {
    cipher: Aes256Gcm,
}

impl ClipboardEncryption {
    /// A 32-byte key — anything else is `invalidKey`, same as a malformed
    /// Keychain read in Swift.
    pub fn new(key: &[u8]) -> Result<Self, EncryptionError> {
        if key.len() != KEY_BYTES {
            return Err(EncryptionError::InvalidKey);
        }
        Ok(Self {
            cipher: Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key)),
        })
    }

    /// Random key — the Swift side uses `SecRandomCopyBytes`; here `OsRng`
    /// backs the same 32 bytes. The Keychain store stays app-side.
    pub fn generate() -> Self {
        let key = Aes256Gcm::generate_key(OsRng);
        Self {
            cipher: Aes256Gcm::new(&key),
        }
    }

    /// Combined box: a fresh random 12-byte nonce ‖ ciphertext ‖ tag.
    pub fn encrypt(&self, plaintext: &[u8]) -> Result<Vec<u8>, EncryptionError> {
        let nonce = Aes256Gcm::generate_nonce(OsRng);
        let body = self
            .cipher
            .encrypt(&nonce, plaintext.as_ref())
            .map_err(|_| EncryptionError::Crypto)?;
        let mut combined = nonce.to_vec();
        combined.extend_from_slice(&body);
        Ok(combined)
    }

    /// Opens a combined box. Bad length, wrong key or any tampered byte is a
    /// failure, never a fabricated clip.
    pub fn decrypt(&self, combined: &[u8]) -> Result<Vec<u8>, EncryptionError> {
        if combined.len() < 12 + 16 {
            return Err(EncryptionError::Crypto);
        }
        let (nonce, body) = combined.split_at(12);
        self.cipher
            .decrypt(Nonce::from_slice(nonce), body)
            .map_err(|_| EncryptionError::Crypto)
    }
}
