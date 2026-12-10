#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use aes_gcm::{
    aead::{Aead, KeyInit, Payload},
    Aes256Gcm, Nonce,
};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine as _};
use rand::{rngs::OsRng, RngCore};
use rusqlite::{params, Connection, OptionalExtension};
use serde::Serialize;
use std::{
    fs,
    path::{Path, PathBuf},
    sync::Mutex,
};
use tauri::{Manager, State};
use zeroize::Zeroize;

const KEY_BYTES: usize = 32;
const SALT_BYTES: usize = 16;
const NONCE_BYTES: usize = 12;
const MAX_PAYLOAD_BYTES: usize = 128 * 1024 * 1024;
const VERIFIER_AAD: &[u8] = b"medberi-local-vault-verifier-v1";
const DATA_AAD: &[u8] = b"medberi-local-vault-data-v1";
const VERIFIER_TEXT: &[u8] = b"MEDBERI_LOCAL_VAULT_PASSWORD_CHECK_V1";

struct LocalVault {
    path: PathBuf,
    key: Mutex<Option<[u8; KEY_BYTES]>>,
}

impl Drop for LocalVault {
    fn drop(&mut self) {
        if let Ok(guard) = self.key.get_mut() {
            if let Some(key) = guard.as_mut() {
                key.zeroize();
            }
        }
    }
}

#[derive(Serialize)]
struct VaultStatus {
    initialized: bool,
    unlocked: bool,
}

fn open_database(path: &Path) -> Result<Connection, String> {
    let connection = Connection::open(path).map_err(|error| error.to_string())?;
    connection
        .execute_batch(
            "PRAGMA journal_mode=DELETE;
             PRAGMA synchronous=FULL;
             PRAGMA secure_delete=ON;
             CREATE TABLE IF NOT EXISTS vault_meta (
                 id INTEGER PRIMARY KEY CHECK (id = 1),
                 salt BLOB NOT NULL,
                 verifier_nonce BLOB NOT NULL,
                 verifier BLOB NOT NULL,
                 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
             );
             CREATE TABLE IF NOT EXISTS vault_data (
                 id INTEGER PRIMARY KEY CHECK (id = 1),
                 nonce BLOB NOT NULL,
                 ciphertext BLOB NOT NULL,
                 updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
             );",
        )
        .map_err(|error| error.to_string())?;
    Ok(connection)
}

fn derive_key(password: &str, salt: &[u8]) -> Result<[u8; KEY_BYTES], String> {
    let parameters = Params::new(19 * 1024, 2, 1, Some(KEY_BYTES))
        .map_err(|error| format!("Не удалось настроить защиту пароля: {error}"))?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, parameters);
    let mut key = [0u8; KEY_BYTES];
    argon
        .hash_password_into(password.as_bytes(), salt, &mut key)
        .map_err(|error| format!("Не удалось создать ключ хранилища: {error}"))?;
    Ok(key)
}

fn encrypt(
    key: &[u8; KEY_BYTES],
    plaintext: &[u8],
    associated_data: &[u8],
) -> Result<([u8; NONCE_BYTES], Vec<u8>), String> {
    let cipher =
        Aes256Gcm::new_from_slice(key).map_err(|_| "Некорректный ключ шифрования".to_string())?;
    let mut nonce = [0u8; NONCE_BYTES];
    OsRng.fill_bytes(&mut nonce);
    let ciphertext = cipher
        .encrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: plaintext,
                aad: associated_data,
            },
        )
        .map_err(|_| "Не удалось зашифровать локальные данные".to_string())?;
    Ok((nonce, ciphertext))
}

fn decrypt(
    key: &[u8; KEY_BYTES],
    nonce: &[u8],
    ciphertext: &[u8],
    associated_data: &[u8],
) -> Result<Vec<u8>, String> {
    if nonce.len() != NONCE_BYTES {
        return Err("Повреждён файл локальной базы: неверный nonce".to_string());
    }
    let cipher =
        Aes256Gcm::new_from_slice(key).map_err(|_| "Некорректный ключ шифрования".to_string())?;
    cipher
        .decrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: ciphertext,
                aad: associated_data,
            },
        )
        .map_err(|_| "Не удалось открыть хранилище. Проверьте пароль или целостность файла.".to_string())
}

fn active_key(vault: &LocalVault) -> Result<[u8; KEY_BYTES], String> {
    vault
        .key
        .lock()
        .map_err(|_| "Не удалось получить доступ к ключу хранилища".to_string())?
        .as_ref()
        .copied()
        .ok_or_else(|| "Сначала разблокируйте локальное хранилище".to_string())
}

#[tauri::command]
fn vault_status(vault: State<'_, LocalVault>) -> Result<VaultStatus, String> {
    let connection = open_database(&vault.path)?;
    let initialized: bool = connection
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM vault_meta WHERE id = 1)",
            [],
            |row| row.get(0),
        )
        .map_err(|error| error.to_string())?;
    let unlocked = vault
        .key
        .lock()
        .map_err(|_| "Не удалось проверить состояние хранилища".to_string())?
        .is_some();
    Ok(VaultStatus {
        initialized,
        unlocked,
    })
}

#[tauri::command]
fn vault_initialize(mut password: String, vault: State<'_, LocalVault>) -> Result<(), String> {
    if password.chars().count() < 12 {
        password.zeroize();
        return Err("Задайте пароль длиной не менее 12 символов".to_string());
    }

    let connection = open_database(&vault.path)?;
    let exists: bool = connection
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM vault_meta WHERE id = 1)",
            [],
            |row| row.get(0),
        )
        .map_err(|error| error.to_string())?;
    if exists {
        password.zeroize();
        return Err("Локальное хранилище уже создано. Используйте вход по паролю.".to_string());
    }

    let mut salt = [0u8; SALT_BYTES];
    OsRng.fill_bytes(&mut salt);
    let derived_key = derive_key(&password, &salt);
    password.zeroize();
    let mut key = derived_key?;
    let (verifier_nonce, verifier) = encrypt(&key, VERIFIER_TEXT, VERIFIER_AAD)?;
    let (data_nonce, empty_data) = encrypt(&key, b"null", DATA_AAD)?;

    connection
        .execute(
            "INSERT INTO vault_meta (id, salt, verifier_nonce, verifier) VALUES (1, ?1, ?2, ?3)",
            params![salt.as_slice(), verifier_nonce.as_slice(), verifier],
        )
        .map_err(|error| error.to_string())?;
    connection
        .execute(
            "INSERT INTO vault_data (id, nonce, ciphertext) VALUES (1, ?1, ?2)",
            params![data_nonce.as_slice(), empty_data],
        )
        .map_err(|error| error.to_string())?;

    *vault
        .key
        .lock()
        .map_err(|_| "Не удалось открыть хранилище".to_string())? = Some(key);
    key.zeroize();
    Ok(())
}

#[tauri::command]
fn vault_unlock(mut password: String, vault: State<'_, LocalVault>) -> Result<(), String> {
    let connection = open_database(&vault.path)?;
    let metadata: Option<(Vec<u8>, Vec<u8>, Vec<u8>)> = connection
        .query_row(
            "SELECT salt, verifier_nonce, verifier FROM vault_meta WHERE id = 1",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .optional()
        .map_err(|error| error.to_string())?;
    let (salt, nonce, verifier) = match metadata {
        Some(value) => value,
        None => {
            password.zeroize();
            return Err("Локальное хранилище ещё не создано".to_string());
        }
    };

    let derived_key = derive_key(&password, &salt);
    password.zeroize();
    let mut key = derived_key?;
    let verified = decrypt(&key, &nonce, &verifier, VERIFIER_AAD)
        .map(|value| value.as_slice() == VERIFIER_TEXT)
        .unwrap_or(false);
    if !verified {
        key.zeroize();
        return Err("Неверный пароль или повреждён файл базы".to_string());
    }

    *vault
        .key
        .lock()
        .map_err(|_| "Не удалось открыть хранилище".to_string())? = Some(key);
    key.zeroize();
    Ok(())
}

#[tauri::command]
fn vault_read(vault: State<'_, LocalVault>) -> Result<String, String> {
    let mut key = active_key(&vault)?;
    let connection = open_database(&vault.path)?;
    let row: Option<(Vec<u8>, Vec<u8>)> = connection
        .query_row(
            "SELECT nonce, ciphertext FROM vault_data WHERE id = 1",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()
        .map_err(|error| error.to_string())?;
    let result = if let Some((nonce, ciphertext)) = row {
        decrypt(&key, &nonce, &ciphertext, DATA_AAD)
            .and_then(|bytes| String::from_utf8(bytes).map_err(|_| "Данные базы имеют неверную кодировку".to_string()))
    } else {
        Ok("null".to_string())
    };
    key.zeroize();
    result
}

#[tauri::command]
fn vault_write(payload: String, vault: State<'_, LocalVault>) -> Result<(), String> {
    if payload.len() > MAX_PAYLOAD_BYTES {
        return Err("Размер данных превышает допустимый лимит локальной базы".to_string());
    }
    serde_json::from_str::<serde_json::Value>(&payload)
        .map_err(|_| "Получены некорректные данные для сохранения".to_string())?;

    let mut key = active_key(&vault)?;
    let encrypted = encrypt(&key, payload.as_bytes(), DATA_AAD);
    key.zeroize();
    let (nonce, ciphertext) = encrypted?;
    let connection = open_database(&vault.path)?;
    connection
        .execute(
            "INSERT INTO vault_data (id, nonce, ciphertext, updated_at)
             VALUES (1, ?1, ?2, CURRENT_TIMESTAMP)
             ON CONFLICT(id) DO UPDATE SET
                 nonce = excluded.nonce,
                 ciphertext = excluded.ciphertext,
                 updated_at = CURRENT_TIMESTAMP",
            params![nonce.as_slice(), ciphertext],
        )
        .map_err(|error| error.to_string())?;
    Ok(())
}


#[tauri::command]
fn vault_restore(
    backup_base64: String,
    mut password: String,
    vault: State<'_, LocalVault>,
) -> Result<(), String> {
    if backup_base64.len() > MAX_PAYLOAD_BYTES * 2 {
        password.zeroize();
        return Err("Файл резервной копии слишком большой".to_string());
    }
    let bytes = match BASE64.decode(backup_base64.as_bytes()) {
        Ok(value) if value.len() <= MAX_PAYLOAD_BYTES => value,
        Ok(_) => {
            password.zeroize();
            return Err("Файл резервной копии превышает допустимый размер".to_string());
        }
        Err(_) => {
            password.zeroize();
            return Err("Файл резервной копии имеет неверный формат".to_string());
        }
    };

    let parent = vault
        .path
        .parent()
        .ok_or_else(|| "Не удалось определить папку локальной базы".to_string())?;
    let temporary = parent.join("medberi-vault-restore.tmp");
    let staging = parent.join("medberi-vault-restore.new");
    let previous = parent.join("medberi-vault-previous.tmp");
    fs::write(&temporary, bytes).map_err(|error| error.to_string())?;

    let validation = (|| -> Result<[u8; KEY_BYTES], String> {
        let connection = open_database(&temporary)?;
        let metadata: Option<(Vec<u8>, Vec<u8>, Vec<u8>)> = connection
            .query_row(
                "SELECT salt, verifier_nonce, verifier FROM vault_meta WHERE id = 1",
                [],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()
            .map_err(|error| error.to_string())?;
        let (salt, verifier_nonce, verifier) = metadata
            .ok_or_else(|| "В файле нет базы МёдБери".to_string())?;
        let mut key = derive_key(&password, &salt)?;
        let verified = decrypt(&key, &verifier_nonce, &verifier, VERIFIER_AAD)
            .map(|value| value.as_slice() == VERIFIER_TEXT)
            .unwrap_or(false);
        if !verified {
            key.zeroize();
            return Err("Пароль не подходит к выбранной резервной копии".to_string());
        }
        let data: Option<(Vec<u8>, Vec<u8>)> = connection
            .query_row(
                "SELECT nonce, ciphertext FROM vault_data WHERE id = 1",
                [],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()
            .map_err(|error| error.to_string())?;
        if let Some((nonce, ciphertext)) = data {
            let plaintext = decrypt(&key, &nonce, &ciphertext, DATA_AAD)?;
            let json = String::from_utf8(plaintext)
                .map_err(|_| "В резервной копии повреждены данные".to_string())?;
            serde_json::from_str::<serde_json::Value>(&json)
                .map_err(|_| "В резервной копии повреждён формат данных".to_string())?;
        } else {
            key.zeroize();
            return Err("В резервной копии отсутствуют данные".to_string());
        }
        Ok(key)
    })();

    let mut restored_key = match validation {
        Ok(key) => key,
        Err(error) => {
            password.zeroize();
            let _ = fs::remove_file(&temporary);
            return Err(error);
        }
    };
    password.zeroize();

    if let Err(error) = fs::copy(&temporary, &staging) {
        restored_key.zeroize();
        let _ = fs::remove_file(&temporary);
        return Err(error.to_string());
    }
    let had_previous = vault.path.exists();
    if had_previous {
        if let Err(error) = fs::rename(&vault.path, &previous) {
            restored_key.zeroize();
            let _ = fs::remove_file(&temporary);
            let _ = fs::remove_file(&staging);
            return Err(error.to_string());
        }
    }
    if let Err(error) = fs::rename(&staging, &vault.path) {
        if had_previous {
            let _ = fs::rename(&previous, &vault.path);
        }
        restored_key.zeroize();
        let _ = fs::remove_file(&temporary);
        let _ = fs::remove_file(&staging);
        return Err(error.to_string());
    }
    if had_previous {
        let _ = fs::remove_file(&previous);
    }
    let _ = fs::remove_file(&temporary);

    let mut guard = vault
        .key
        .lock()
        .map_err(|_| "База восстановлена, но не удалось обновить состояние входа".to_string())?;
    if let Some(mut old_key) = guard.take() {
        old_key.zeroize();
    }
    *guard = Some(restored_key);
    restored_key.zeroize();
    Ok(())
}

#[tauri::command]
fn vault_lock(vault: State<'_, LocalVault>) -> Result<(), String> {
    let mut guard = vault
        .key
        .lock()
        .map_err(|_| "Не удалось заблокировать хранилище".to_string())?;
    if let Some(mut key) = guard.take() {
        key.zeroize();
    }
    Ok(())
}

#[tauri::command]
fn vault_backup(vault: State<'_, LocalVault>) -> Result<String, String> {
    let mut key = active_key(&vault)?;
    key.zeroize();
    let bytes = fs::read(&vault.path).map_err(|error| error.to_string())?;
    Ok(BASE64.encode(bytes))
}

fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let data_dir = app.path().app_data_dir()?;
            fs::create_dir_all(&data_dir)?;
            let database_path = data_dir.join("medberi-local-vault.sqlite3");
            let _connection = open_database(&database_path)
                .map_err(|error| std::io::Error::other(error))?;
            app.manage(LocalVault {
                path: database_path,
                key: Mutex::new(None),
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            vault_status,
            vault_initialize,
            vault_unlock,
            vault_read,
            vault_write,
            vault_lock,
            vault_backup,
            vault_restore
        ])
        .run(tauri::generate_context!())
        .expect("Не удалось запустить приложение МёдБери");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encrypted_payload_round_trips() {
        let key = [7u8; KEY_BYTES];
        let (nonce, ciphertext) = encrypt(&key, br#"{"employees":[]}"#, DATA_AAD).unwrap();
        let plaintext = decrypt(&key, &nonce, &ciphertext, DATA_AAD).unwrap();
        assert_eq!(plaintext, br#"{"employees":[]}"#);
        assert_ne!(ciphertext, br#"{"employees":[]}"#);
    }

    #[test]
    fn authenticated_encryption_rejects_tampering() {
        let key = [9u8; KEY_BYTES];
        let (nonce, mut ciphertext) = encrypt(&key, b"confidential", DATA_AAD).unwrap();
        ciphertext[0] ^= 0x40;
        assert!(decrypt(&key, &nonce, &ciphertext, DATA_AAD).is_err());
    }

    #[test]
    fn password_derivation_produces_a_fixed_length_key() {
        let key = derive_key("correct horse battery staple", b"0123456789abcdef").unwrap();
        assert_eq!(key.len(), KEY_BYTES);
    }
}
