; Finds a text that is probably a secret: a private key, an access token, a card number or a password. No operating system call.
; A wrong answer is possible in both directions, so the user can also mark an entry by hand.
class SensitiveText {
  ; Starts of well-known access tokens. The match is case-sensitive.
  static TOKEN_PATTERNS := ["^gh[pousr]_[A-Za-z0-9]{30,}$", "^github_pat_[A-Za-z0-9_]{30,}$", "^glpat-[A-Za-z0-9_-]{20,}$", "^sk-[A-Za-z0-9_-]{20,}$", "^(AKIA|ASIA)[0-9A-Z]{16}$", "^xox[abprs]-[A-Za-z0-9-]{10,}$", "^AIza[0-9A-Za-z_-]{35}$", "^eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*$", "^(sk|pk|rk)_(live|test)_[A-Za-z0-9]{16,}$", "^npm_[A-Za-z0-9]{36}$"]
  static PASSWORD_MIN := 8
  static PASSWORD_MAX := 64
  ; A long text of letters and digits in both cases is probably a key.
  static KEY_MIN := 20

  ; "" for a normal text, else the kind of the secret: "key", "token", "card" or "password".
  static KindOf(text) {
    text := Trim(text, " `t`r`n")
    if (text = "")
      return ""
    if (RegExMatch(text, "-----BEGIN [A-Z ]*PRIVATE KEY-----"))
      return "key"
    if (SensitiveText._isCardNumber(text))
      return "card"
    ; All other secrets are one word.
    if (RegExMatch(text, "\s"))
      return ""
    for pattern in SensitiveText.TOKEN_PATTERNS {
      if (RegExMatch(text, pattern))
        return "token"
    }
    return SensitiveText._isPassword(text) ? "password" : ""
  }

  ; 13 to 19 digits, in groups or not, with a correct check digit (Luhn).
  static _isCardNumber(text) {
    if (!RegExMatch(text, "^\d[\d -]{11,22}\d$"))
      return false
    digits := RegExReplace(text, "\D")
    count := StrLen(digits)
    if (count < 13 || count > 19 || RegExMatch(digits, "^(\d)\1+$"))
      return false
    sum := 0
    loop count {
      digit := Integer(SubStr(digits, count - A_Index + 1, 1))
      if (Mod(A_Index, 2) = 0) {
        digit *= 2
        if (digit > 9)
          digit -= 9
      }
      sum += digit
    }
    return Mod(sum, 10) = 0
  }

  static _isPassword(word) {
    length := StrLen(word)
    if (length < SensitiveText.PASSWORD_MIN || length > SensitiveText.PASSWORD_MAX)
      return false
    ; Addresses, paths, mail, code and "name=value" are not passwords.
    if (RegExMatch(word, "[\\/()\[\]{}<>`"';,=:]") || RegExMatch(word, "^[^@]+@[^@]+\.[A-Za-z]{2,}$"))
      return false
    hasLower := RegExMatch(word, "[a-zа-яё]") > 0, hasUpper := RegExMatch(word, "[A-ZА-ЯЁ]") > 0, hasDigit := RegExMatch(word, "\d") > 0
    ; "_", "-" and "." are also in file names, versions and names in code, so they do not count as a sign.
    hasSign := RegExMatch(word, "[^\p{L}\d_.-]") > 0
    if ((hasLower || hasUpper) && hasDigit && hasSign)
      return true
    ; A key without signs: long, both cases, and three or more digits that are not all at the end as in "userName2024".
    if (length >= SensitiveText.KEY_MIN && hasLower && hasUpper && !RegExMatch(word, "[_.-]")) {
      RegExReplace(word, "\d", "", &digitCount)
      return digitCount >= 3 && !RegExMatch(word, "^\D+\d+$")
    }
    return false
  }
}
