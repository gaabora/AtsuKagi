//! Finds a text that is probably a secret: a private key, an access token, a card number or a password. It follows `plugins/Clipboard/SensitiveText.ahk`.
//! A wrong answer is possible in both directions, so the user can also mark an entry by hand.

const PASSWORD_MIN: usize = 8;
const PASSWORD_MAX: usize = 64;
/// A long text of letters and digits in both cases is probably a key.
const KEY_MIN: usize = 20;

/// The start of a well-known access token, the other signs than letters and digits that can follow, and how many characters follow: at least the first number, at most the second.
const TOKENS: [(&str, &str, usize, usize); 24] = [
    ("ghp_", "", 30, usize::MAX),
    ("gho_", "", 30, usize::MAX),
    ("ghu_", "", 30, usize::MAX),
    ("ghs_", "", 30, usize::MAX),
    ("ghr_", "", 30, usize::MAX),
    ("github_pat_", "_", 30, usize::MAX),
    ("glpat-", "_-", 20, usize::MAX),
    ("sk-", "_-", 20, usize::MAX),
    ("AKIA", "", 16, 16),
    ("ASIA", "", 16, 16),
    ("xoxa-", "-", 10, usize::MAX),
    ("xoxb-", "-", 10, usize::MAX),
    ("xoxp-", "-", 10, usize::MAX),
    ("xoxr-", "-", 10, usize::MAX),
    ("xoxs-", "-", 10, usize::MAX),
    ("AIza", "_-", 35, 35),
    ("sk_live_", "", 16, usize::MAX),
    ("sk_test_", "", 16, usize::MAX),
    ("pk_live_", "", 16, usize::MAX),
    ("pk_test_", "", 16, usize::MAX),
    ("rk_live_", "", 16, usize::MAX),
    ("rk_test_", "", 16, usize::MAX),
    ("npm_", "", 36, 36),
    ("eyJ", "_-.", 20, usize::MAX),
];

/// None for a normal text, else the kind of the secret: `key`, `token`, `card` or `password`.
pub fn kind_of(text: &str) -> Option<&'static str> {
    let text = text.trim_matches([' ', '\t', '\r', '\n']);
    if text.is_empty() {
        return None;
    }
    if is_private_key(text) {
        return Some("key");
    }
    if is_card_number(text) {
        return Some("card");
    }
    // All other secrets are one word.
    if text.contains(char::is_whitespace) {
        return None;
    }
    if is_token(text) {
        return Some("token");
    }
    is_password(text).then_some("password")
}

fn is_private_key(text: &str) -> bool {
    text.split("-----BEGIN ").skip(1).any(|part| part.split_once("PRIVATE KEY-----").is_some_and(|(kind, _)| kind.chars().all(|letter| letter == ' ' || letter.is_ascii_uppercase())))
}

fn is_token(word: &str) -> bool {
    TOKENS.iter().any(|(start, signs, least, most)| {
        let Some(rest) = word.strip_prefix(start) else { return false };
        let is_known = rest.chars().all(|letter| letter.is_ascii_alphanumeric() || signs.contains(letter));
        let is_fit = match *start {
            "AKIA" | "ASIA" => !rest.contains(|letter: char| letter.is_ascii_lowercase()),
            // A signed web token has three parts, and the second begins as the first.
            "eyJ" => {
                let parts: Vec<&str> = word.split('.').collect();
                parts.len() == 3 && parts[0].len() >= 11 && parts[1].len() >= 11 && parts[1].starts_with("eyJ")
            }
            _ => true,
        };
        is_known && is_fit && (*least..=*most).contains(&rest.len())
    })
}

/// 13 to 19 digits, in groups or not, with a correct check digit (Luhn).
fn is_card_number(text: &str) -> bool {
    if !(13..=24).contains(&text.len()) || !text.starts_with(|sign: char| sign.is_ascii_digit()) || !text.ends_with(|sign: char| sign.is_ascii_digit()) || !text.chars().all(|sign| sign.is_ascii_digit() || matches!(sign, ' ' | '-')) {
        return false;
    }
    let digits: Vec<u32> = text.chars().filter_map(|sign| sign.to_digit(10)).collect();
    if !(13..=19).contains(&digits.len()) || digits.iter().all(|digit| *digit == digits[0]) {
        return false;
    }
    let sum: u32 = digits.iter().rev().enumerate().map(|(place, digit)| match (place % 2, digit * 2) {
        (0, _) => *digit,
        (_, double) if double > 9 => double - 9,
        (_, double) => double,
    }).sum();
    sum.is_multiple_of(10)
}

fn is_password(word: &str) -> bool {
    let length = word.chars().count();
    if !(PASSWORD_MIN..=PASSWORD_MAX).contains(&length) || word.contains(|sign| "\\/()[]{}<>`\"';,=:".contains(sign)) || is_mail(word) {
        return false;
    }
    // Only Latin and Russian letters count as lower or upper case, as in the AutoHotkey version.
    let has_lower = word.contains(|letter| matches!(letter, 'a'..='z' | 'а'..='я' | 'ё'));
    let has_upper = word.contains(|letter| matches!(letter, 'A'..='Z' | 'А'..='Я' | 'Ё'));
    let digit_count = word.chars().filter(char::is_ascii_digit).count();
    // `_`, `-` and `.` are also in file names, versions and names in code, so they do not count as a sign.
    let has_sign = word.contains(|sign: char| !sign.is_alphabetic() && !sign.is_ascii_digit() && !matches!(sign, '_' | '.' | '-'));
    if (has_lower || has_upper) && digit_count > 0 && has_sign {
        return true;
    }
    // A key without signs: long, both cases, and three or more digits that are not all at the end as in "userName2024".
    let is_name_with_number = !word.trim_end_matches(|sign: char| sign.is_ascii_digit()).contains(|sign: char| sign.is_ascii_digit());
    length >= KEY_MIN && has_lower && has_upper && !word.contains(['_', '.', '-']) && digit_count >= 3 && !is_name_with_number
}

fn is_mail(word: &str) -> bool {
    let Some((name, place)) = word.split_once('@') else { return false };
    let Some((host, country)) = place.rsplit_once('.') else { return false };
    !name.is_empty() && !host.is_empty() && !place.contains('@') && country.len() >= 2 && country.chars().all(|letter| letter.is_ascii_alphabetic())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn secrets_are_found() {
        // The examples are put together here, so no scanner takes this file for a leak.
        let token = |start: &str, count: usize| format!("{start}{}", "Ab1".repeat(20).chars().take(count).collect::<String>());
        for text in [token("ghp_", 36), token("github_pat_", 40), token("glpat-", 20), token("sk-", 40), token("npm_", 36), token("AIza", 35), token("sk_live_", 24), format!("AKIA{}", "ABCD1234".repeat(2)), format!("{}.{}.x-_", token("eyJ", 12), token("eyJ", 12))] {
            assert_eq!(kind_of(&text), Some("token"), "{text}");
        }
        assert_eq!(kind_of("text\n-----BEGIN RSA PRIVATE KEY-----\nabc"), Some("key"));
        assert_eq!((kind_of("4111 1111 1111 1111"), kind_of("4111-1111-1111-1111\r\n"), kind_of("4111111111111112"), kind_of("0000000000000000")), (Some("card"), Some("card"), None, None));
        for text in ["Pa$sw0rd", "пароль#77", "correct!horse9", "aB3dE6gH9jK2mN5pQ8sT"] {
            assert_eq!(kind_of(text), Some("password"), "{text}");
        }
    }

    #[test]
    fn normal_text_is_no_secret() {
        for text in ["", "hello", "two words 1!", "user.name@example.com", "https://example.com/a1?b", "C:\\Temp\\a1!", "file-name_2.0.1", "userNameOfTheAccount2024", "color:#fff1", "sk-short", "-----BEGIN PUBLIC KEY-----"] {
            assert_eq!(kind_of(text), None, "{text}");
        }
    }
}