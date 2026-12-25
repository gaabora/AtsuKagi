; The Windows part of the encryption. Another system needs a class with the same methods.
; Protect uses the data protection of Windows (DPAPI): the key belongs to the Windows account, so only the same user on the same computer can read the text. Haribol keeps no key.
class DataProtection {
  static PASSWORD_ROUNDS := 200000

  ; The encrypted text as Base64.
  static Protect(text) {
    encrypted := DataProtection.ProtectBytes(DataProtection._utf8(text))
    return DataProtection._toBase64(encrypted, encrypted.Size)
  }

  ; The text of Protect. It throws when the data is damaged or belongs to another user or computer.
  static Unprotect(base64) {
    plain := DataProtection.UnprotectBytes(DataProtection._fromBase64(base64))
    return StrGet(plain, plain.Size, "UTF-8")
  }

  ; The same for a Buffer. The result is a Buffer.
  static ProtectBytes(plain) {
    DataProtection._blob(source := Buffer(A_PtrSize * 2, 0), plain)
    result := Buffer(A_PtrSize * 2, 0)
    ; CRYPTPROTECT_UI_FORBIDDEN.
    if (!DllCall("crypt32\CryptProtectData", "Ptr", source, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 1, "Ptr", result, "Int"))
      throw OSError(A_LastError, "CryptProtectData")
    return DataProtection._takeBytes(result)
  }

  static UnprotectBytes(encrypted) {
    DataProtection._blob(source := Buffer(A_PtrSize * 2, 0), encrypted)
    result := Buffer(A_PtrSize * 2, 0)
    if (!DllCall("crypt32\CryptUnprotectData", "Ptr", source, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 1, "Ptr", result, "Int"))
      throw OSError(A_LastError, "CryptUnprotectData")
    return DataProtection._takeBytes(result)
  }

  ; 16 random bytes as Base64, for PasswordHash.
  static Salt() {
    bytes := Buffer(16)
    ; BCRYPT_USE_SYSTEM_PREFERRED_RNG.
    if (status := DllCall("bcrypt\BCryptGenRandom", "Ptr", 0, "Ptr", bytes, "UInt", bytes.Size, "UInt", 2, "UInt"))
      throw OSError(status, "BCryptGenRandom")
    return DataProtection._toBase64(bytes, bytes.Size)
  }

  ; A slow hash of the password (PBKDF2 with HMAC-SHA256) as Base64. The same password and salt give the same hash.
  static PasswordHash(password, saltBase64) {
    secret := DataProtection._utf8(password), salt := DataProtection._fromBase64(saltBase64), hash := Buffer(32, 0)
    ; BCRYPT_ALG_HANDLE_HMAC_FLAG.
    if (status := DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &algorithm := 0, "WStr", "SHA256", "Ptr", 0, "UInt", 8, "UInt"))
      throw OSError(status, "BCryptOpenAlgorithmProvider")
    status := DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", algorithm, "Ptr", secret, "UInt", secret.Size, "Ptr", salt, "UInt", salt.Size, "UInt64", DataProtection.PASSWORD_ROUNDS, "Ptr", hash, "UInt", hash.Size, "UInt", 0, "UInt")
    DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", algorithm, "UInt", 0)
    if (status)
      throw OSError(status, "BCryptDeriveKeyPBKDF2")
    return DataProtection._toBase64(hash, hash.Size)
  }

  ; The bytes of the text without the end zero. An empty text gives one zero byte.
  static _utf8(text) {
    bytes := Buffer(Max(1, StrPut(text, "UTF-8") - 1))
    StrPut(text, bytes, "UTF-8")
    return bytes
  }

  ; DATA_BLOB: the size, then the address.
  static _blob(blob, data) {
    NumPut("UInt", data.Size, blob, 0)
    NumPut("Ptr", data.Ptr, blob, A_PtrSize)
  }

  ; Reads a DATA_BLOB that Windows made, and frees its memory.
  static _takeBytes(blob) {
    size := NumGet(blob, 0, "UInt"), address := NumGet(blob, A_PtrSize, "Ptr")
    bytes := Buffer(size)
    DllCall("RtlMoveMemory", "Ptr", bytes, "Ptr", address, "UPtr", size)
    DllCall("LocalFree", "Ptr", address)
    return bytes
  }

  static _toBase64(data, size) {
    ; CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF.
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", size, "UInt", 0x40000001, "Ptr", 0, "UInt*", &characters := 0)
    text := Buffer(characters * 2)
    if (!DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", size, "UInt", 0x40000001, "Ptr", text, "UInt*", &characters))
      throw OSError(A_LastError, "CryptBinaryToStringW")
    return StrGet(text, "UTF-16")
  }

  static _fromBase64(base64) {
    ; CRYPT_STRING_BASE64.
    if (!DllCall("crypt32\CryptStringToBinaryW", "WStr", base64, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &size := 0, "Ptr", 0, "Ptr", 0))
      throw ValueError("The text is not Base64")
    data := Buffer(size)
    DllCall("crypt32\CryptStringToBinaryW", "WStr", base64, "UInt", 0, "UInt", 1, "Ptr", data, "UInt*", &size, "Ptr", 0, "Ptr", 0)
    return data
  }
}
