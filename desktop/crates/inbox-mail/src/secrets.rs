//! Passwords and refresh tokens in the system's keyring (port of `Keychain` in Account.swift):
//! Windows' Credential Manager, the Secret Service on Linux, the login keychain on a Mac (for
//! development). One item per account, under the service `Keyring::SERVICE` and the account's id.

use std::collections::HashMap;
use std::sync::{Mutex, Once};

/// Where an account's secret is kept: the keyring, or memory in tests.
pub trait SecretStore: Send + Sync {
    /// Saved over an existing one in place: a rotated refresh token is written every hour.
    fn save(&self, account: &str, secret: &str) -> anyhow::Result<()>;
    fn secret(&self, account: &str) -> Option<String>;
    fn delete(&self, account: &str);
}

/// The system's keyring.
pub struct Keyring;

impl Keyring {
    /// "Inbox" on Windows and Linux. On a Mac, where this build is only developed, the Mac app's
    /// keychain items are "Inbox"; this build must never read or overwrite them.
    pub const SERVICE: &str = if cfg!(target_os = "macos") { "Inbox Desktop" } else { "Inbox" };

    fn entry(account: &str) -> anyhow::Result<keyring_core::Entry> {
        static STORE: Once = Once::new();
        STORE.call_once(|| {
            #[cfg(windows)]
            let store = windows_native_keyring_store::Store::new();
            #[cfg(target_os = "linux")]
            let store = zbus_secret_service_keyring_store::Store::new();
            #[cfg(target_os = "macos")]
            let store = apple_native_keyring_store::keychain::Store::new();
            // No store (no Secret Service running): every call below then fails with NoDefaultStore.
            if let Ok(store) = store {
                keyring_core::set_default_store(store);
            }
        });
        Ok(keyring_core::Entry::new(Self::SERVICE, account)?)
    }
}

impl SecretStore for Keyring {
    fn save(&self, account: &str, secret: &str) -> anyhow::Result<()> {
        Self::entry(account)?
            .set_password(secret)
            .map_err(|e| anyhow::anyhow!("The keyring refused to save the password ({e})."))
    }

    fn secret(&self, account: &str) -> Option<String> {
        Self::entry(account).ok()?.get_password().ok()
    }

    fn delete(&self, account: &str) {
        if let Ok(entry) = Self::entry(account) {
            let _ = entry.delete_credential();
        }
    }
}

/// Secrets in memory, for tests: never the real keyring.
#[derive(Default)]
pub struct MemoryStore(Mutex<HashMap<String, String>>);

impl SecretStore for MemoryStore {
    fn save(&self, account: &str, secret: &str) -> anyhow::Result<()> {
        self.0.lock().unwrap().insert(account.into(), secret.into());
        Ok(())
    }

    fn secret(&self, account: &str) -> Option<String> {
        self.0.lock().unwrap().get(account).cloned()
    }

    fn delete(&self, account: &str) {
        self.0.lock().unwrap().remove(account);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saved_over_in_place_and_deleted() {
        let store = MemoryStore::default();
        store.save("me@outlook.com", "r1").unwrap();
        store.save("me@outlook.com", "r2").unwrap();
        assert_eq!(store.secret("me@outlook.com").as_deref(), Some("r2"));
        store.delete("me@outlook.com");
        assert_eq!(store.secret("me@outlook.com"), None);
    }
}
