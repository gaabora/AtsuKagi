//! The encryption of Windows for the clipboard history (DPAPI): the key belongs to the Windows account, so only the same user on the same computer can read the data. Haribol keeps no key.
//! It follows `plugins/Clipboard/Windows/DataProtection.ahk`, and both versions read the data of each other.

use haribol_core::clipboard_files::Protection;
use std::ffi::c_void;

const UI_FORBIDDEN: u32 = 1;
const PASSWORD_ROUNDS: u64 = 200_000;
/// The algorithms of Windows that need no open and no close.
const SHA256: usize = 0x41;
const HMAC_SHA256: usize = 0xB1;
const SYSTEM_RANDOM: u32 = 2;

/// DATA_BLOB of Windows.
#[repr(C)]
struct Blob {
    size: u32,
    data: *mut u8,
}

#[link(name = "crypt32")]
extern "system" {
    fn CryptProtectData(plain: *const Blob, description: *const u16, entropy: *const Blob, reserved: *const c_void, prompt: *const c_void, flags: u32, result: *mut Blob) -> i32;
    fn CryptUnprotectData(encrypted: *const Blob, description: *mut *mut u16, entropy: *const Blob, reserved: *const c_void, prompt: *const c_void, flags: u32, result: *mut Blob) -> i32;
}

#[link(name = "bcrypt")]
extern "system" {
    fn BCryptHash(algorithm: usize, secret: *const u8, secret_size: u32, input: *const u8, input_size: u32, output: *mut u8, output_size: u32) -> i32;
    fn BCryptDeriveKeyPBKDF2(algorithm: usize, password: *const u8, password_size: u32, salt: *const u8, salt_size: u32, rounds: u64, key: *mut u8, key_size: u32, flags: u32) -> i32;
    fn BCryptGenRandom(algorithm: usize, buffer: *mut u8, size: u32, flags: u32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn LocalFree(memory: *mut c_void) -> *mut c_void;
}

/// The SHA-256 of the bytes as 64 hex digits.
pub fn sha256(bytes: &[u8]) -> String {
    let mut digest = [0u8; 32];
    unsafe { BCryptHash(SHA256, std::ptr::null(), 0, bytes.as_ptr(), bytes.len() as u32, digest.as_mut_ptr(), 32) };
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn derive(password: &str, salt: &[u8], rounds: u64) -> Result<Vec<u8>, String> {
    let mut key = vec![0u8; 32];
    match unsafe { BCryptDeriveKeyPBKDF2(HMAC_SHA256, password.as_ptr(), password.len() as u32, salt.as_ptr(), salt.len() as u32, rounds, key.as_mut_ptr(), 32, 0) } {
        0 => Ok(key),
        error => Err(format!("Windows made no hash of the password: error {error:#x}")),
    }
}

pub struct WindowsProtection;

impl WindowsProtection {
    fn change(bytes: &[u8], is_protect: bool) -> Result<Vec<u8>, String> {
        let source = Blob { size: bytes.len() as u32, data: bytes.as_ptr().cast_mut() };
        let mut result = Blob { size: 0, data: std::ptr::null_mut() };
        unsafe {
            let is_done = if is_protect {
                CryptProtectData(&source, std::ptr::null(), std::ptr::null(), std::ptr::null(), std::ptr::null(), UI_FORBIDDEN, &mut result)
            } else {
                CryptUnprotectData(&source, std::ptr::null_mut(), std::ptr::null(), std::ptr::null(), std::ptr::null(), UI_FORBIDDEN, &mut result)
            };
            if is_done == 0 || result.data.is_null() {
                return Err(format!("Windows did not {} the data: {}", if is_protect { "encrypt" } else { "decrypt" }, std::io::Error::last_os_error()));
            }
            let changed = std::slice::from_raw_parts(result.data, result.size as usize).to_vec();
            LocalFree(result.data.cast());
            Ok(changed)
        }
    }
}

impl Protection for WindowsProtection {
    fn protect(&self, bytes: &[u8]) -> Result<Vec<u8>, String> {
        Self::change(bytes, true)
    }

    fn unprotect(&self, bytes: &[u8]) -> Result<Vec<u8>, String> {
        Self::change(bytes, false)
    }

    fn salt(&self) -> Result<Vec<u8>, String> {
        let mut bytes = vec![0u8; 16];
        match unsafe { BCryptGenRandom(0, bytes.as_mut_ptr(), 16, SYSTEM_RANDOM) } {
            0 => Ok(bytes),
            error => Err(format!("Windows gave no random bytes: error {error:#x}")),
        }
    }

    fn password_hash(&self, password: &str, salt: &[u8]) -> Result<Vec<u8>, String> {
        derive(password, salt, PASSWORD_ROUNDS)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::png::base64;

    #[test]
    fn windows_encrypts_and_decrypts() {
        let text = "Секрет \"quoted\" \\ line\nnext".as_bytes();
        let encrypted = WindowsProtection.protect(text).unwrap();
        assert!(!encrypted.windows(6).any(|part| part == b"quoted"));
        assert_eq!(WindowsProtection.unprotect(&encrypted).as_deref(), Ok(text));
        let mut damaged = encrypted;
        damaged[0] ^= 1;
        assert!(WindowsProtection.unprotect(&damaged).is_err());
    }

    #[test]
    fn the_hashes_are_the_known_ones() {
        assert_eq!(sha256(b"abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert_eq!(base64(&derive("password", b"salt", 1).unwrap()), "Eg+2z/z4syxD5yJSVsT4N6hlSMkszDVICAWYfLcL4Xs=");
        assert_ne!(WindowsProtection.salt().unwrap(), WindowsProtection.salt().unwrap());
    }
}
