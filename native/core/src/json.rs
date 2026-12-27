//! JSON text for the messages between Haribol and its pages. Written by hand, so the build downloads nothing.
//! An object keeps the order of its fields. A number is an f64, as in JavaScript.

use std::fmt::Write;

#[derive(Clone, Debug, PartialEq)]
pub enum Json {
    Null,
    Bool(bool),
    Number(f64),
    Text(String),
    List(Vec<Json>),
    Object(Vec<(String, Json)>),
}

impl From<bool> for Json {
    fn from(value: bool) -> Json {
        Json::Bool(value)
    }
}

impl From<i32> for Json {
    fn from(value: i32) -> Json {
        Json::Number(f64::from(value))
    }
}

impl From<u8> for Json {
    fn from(value: u8) -> Json {
        Json::Number(f64::from(value))
    }
}

impl From<u32> for Json {
    fn from(value: u32) -> Json {
        Json::Number(f64::from(value))
    }
}

impl From<u64> for Json {
    /// A window number fits a JavaScript number without loss: Windows uses at most 32 bits of it.
    fn from(value: u64) -> Json {
        Json::Number(value as f64)
    }
}

impl From<f64> for Json {
    fn from(value: f64) -> Json {
        Json::Number(value)
    }
}

impl From<&str> for Json {
    fn from(value: &str) -> Json {
        Json::Text(value.to_string())
    }
}

impl From<String> for Json {
    fn from(value: String) -> Json {
        Json::Text(value)
    }
}

impl From<Vec<Json>> for Json {
    fn from(value: Vec<Json>) -> Json {
        Json::List(value)
    }
}

/// An object from its fields in order.
pub fn object<const COUNT: usize>(fields: [(&str, Json); COUNT]) -> Json {
    Json::Object(fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect())
}

impl Json {
    /// The field of an object. None for another value or a missing field.
    pub fn get(&self, name: &str) -> Option<&Json> {
        match self {
            Json::Object(fields) => fields.iter().find(|(field, _)| field == name).map(|(_, value)| value),
            _ => None,
        }
    }

    pub fn text(&self) -> Option<&str> {
        match self {
            Json::Text(text) => Some(text),
            _ => None,
        }
    }

    pub fn number(&self) -> Option<f64> {
        match self {
            Json::Number(number) => Some(*number),
            _ => None,
        }
    }

    pub fn bool(&self) -> Option<bool> {
        match self {
            Json::Bool(value) => Some(*value),
            _ => None,
        }
    }

    pub fn list(&self) -> Option<&[Json]> {
        match self {
            Json::List(list) => Some(list),
            _ => None,
        }
    }

    /// The text of a text field, or an empty text.
    pub fn text_of(&self, name: &str) -> &str {
        self.get(name).and_then(Json::text).unwrap_or_default()
    }

    /// The number of a number field, or None.
    pub fn number_of(&self, name: &str) -> Option<f64> {
        self.get(name).and_then(Json::number)
    }

    pub fn write(&self) -> String {
        let mut text = String::new();
        self.write_to(&mut text);
        text
    }

    /// The same text with only ASCII letters, so it does not depend on the encoding of the file that keeps it.
    pub fn write_ascii(&self) -> String {
        let mut units = [0u16; 2];
        self.write().chars().map(|letter| if letter.is_ascii() { letter.to_string() } else { letter.encode_utf16(&mut units).iter().map(|unit| format!("\\u{unit:04X}")).collect() }).collect()
    }

    fn write_to(&self, text: &mut String) {
        match self {
            Json::Null => text.push_str("null"),
            Json::Bool(value) => text.push_str(if *value { "true" } else { "false" }),
            // JSON has no word for a number that is not finite.
            Json::Number(number) if !number.is_finite() => text.push_str("null"),
            Json::Number(number) => {
                let _ = write!(text, "{number}");
            }
            Json::Text(value) => write_text(value, text),
            Json::List(list) => {
                text.push('[');
                for (place, value) in list.iter().enumerate() {
                    if place > 0 {
                        text.push(',');
                    }
                    value.write_to(text);
                }
                text.push(']');
            }
            Json::Object(fields) => {
                text.push('{');
                for (place, (name, value)) in fields.iter().enumerate() {
                    if place > 0 {
                        text.push(',');
                    }
                    write_text(name, text);
                    text.push(':');
                    value.write_to(text);
                }
                text.push('}');
            }
        }
    }

    /// The same text with one field or value in each line and two spaces for each level, for files that people read.
    pub fn write_lines(&self) -> String {
        let mut text = String::new();
        self.write_lines_to(&mut text, 0);
        text
    }

    fn write_lines_to(&self, text: &mut String, level: usize) {
        let new_line = |text: &mut String, level: usize| {
            text.push('\n');
            text.push_str(&"  ".repeat(level));
        };
        match self {
            Json::List(list) if !list.is_empty() => {
                for (place, value) in list.iter().enumerate() {
                    text.push(if place == 0 { '[' } else { ',' });
                    new_line(text, level + 1);
                    value.write_lines_to(text, level + 1);
                }
                new_line(text, level);
                text.push(']');
            }
            Json::Object(fields) if !fields.is_empty() => {
                for (place, (name, value)) in fields.iter().enumerate() {
                    text.push(if place == 0 { '{' } else { ',' });
                    new_line(text, level + 1);
                    write_text(name, text);
                    text.push_str(": ");
                    value.write_lines_to(text, level + 1);
                }
                new_line(text, level);
                text.push('}');
            }
            _ => self.write_to(text),
        }
    }

    pub fn parse(text: &str) -> Result<Json, String> {
        let mut reader = Reader { characters: text.chars().collect(), place: 0, depth: 0 };
        let value = reader.value()?;
        reader.skip_space();
        if reader.place < reader.characters.len() {
            return Err(reader.problem("text after the value"));
        }
        Ok(value)
    }
}

fn write_text(value: &str, text: &mut String) {
    text.push('"');
    for character in value.chars() {
        match character {
            '"' => text.push_str("\\\""),
            '\\' => text.push_str("\\\\"),
            '\n' => text.push_str("\\n"),
            '\r' => text.push_str("\\r"),
            '\t' => text.push_str("\\t"),
            // The other control characters, and the two line ends that JavaScript text does not allow.
            control if (control as u32) < 0x20 || control == '\u{2028}' || control == '\u{2029}' => {
                let _ = write!(text, "\\u{:04x}", control as u32);
            }
            other => text.push(other),
        }
    }
    text.push('"');
}

/// A page must not make Haribol use much memory with a deep value.
const DEPTH_LIMIT: usize = 64;

struct Reader {
    characters: Vec<char>,
    place: usize,
    depth: usize,
}

impl Reader {
    fn problem(&self, what: &str) -> String {
        format!("JSON: {what} at character {}", self.place + 1)
    }

    fn peek(&self) -> Option<char> {
        self.characters.get(self.place).copied()
    }

    fn skip_space(&mut self) {
        while matches!(self.peek(), Some(' ' | '\t' | '\n' | '\r')) {
            self.place += 1;
        }
    }

    fn take(&mut self, wanted: char) -> Result<(), String> {
        if self.peek() == Some(wanted) {
            self.place += 1;
            Ok(())
        } else {
            Err(self.problem(&format!("no '{wanted}'")))
        }
    }

    fn word(&mut self, word: &str, value: Json) -> Result<Json, String> {
        let end = self.place + word.len();
        if end <= self.characters.len() && self.characters[self.place..end].iter().copied().eq(word.chars()) {
            self.place = end;
            Ok(value)
        } else {
            Err(self.problem("an unknown word"))
        }
    }

    fn value(&mut self) -> Result<Json, String> {
        self.skip_space();
        match self.peek() {
            Some('n') => self.word("null", Json::Null),
            Some('t') => self.word("true", Json::Bool(true)),
            Some('f') => self.word("false", Json::Bool(false)),
            Some('"') => self.text().map(Json::Text),
            Some('[') => self.nested(|reader| reader.list()),
            Some('{') => self.nested(|reader| reader.object()),
            Some(character) if character == '-' || character.is_ascii_digit() => self.number(),
            _ => Err(self.problem("no value")),
        }
    }

    fn nested(&mut self, read: impl Fn(&mut Reader) -> Result<Json, String>) -> Result<Json, String> {
        if self.depth >= DEPTH_LIMIT {
            return Err(self.problem("too many levels"));
        }
        self.depth += 1;
        let value = read(self);
        self.depth -= 1;
        value
    }

    fn number(&mut self) -> Result<Json, String> {
        let start = self.place;
        while matches!(self.peek(), Some(character) if character.is_ascii_digit() || matches!(character, '-' | '+' | '.' | 'e' | 'E')) {
            self.place += 1;
        }
        let text: String = self.characters[start..self.place].iter().collect();
        text.parse::<f64>().map(Json::Number).map_err(|_| self.problem("a wrong number"))
    }

    fn hex(&mut self) -> Result<u32, String> {
        let end = self.place + 4;
        let digits: Option<String> = self.characters.get(self.place..end).map(|part| part.iter().collect());
        let value = digits.and_then(|digits| u32::from_str_radix(&digits, 16).ok()).ok_or_else(|| self.problem("a wrong character number"))?;
        self.place = end;
        Ok(value)
    }

    fn text(&mut self) -> Result<String, String> {
        self.take('"')?;
        let mut text = String::new();
        loop {
            let character = self.peek().ok_or_else(|| self.problem("a text without an end"))?;
            self.place += 1;
            match character {
                '"' => return Ok(text),
                '\\' => {
                    let escaped = self.peek().ok_or_else(|| self.problem("a text without an end"))?;
                    self.place += 1;
                    match escaped {
                        'n' => text.push('\n'),
                        'r' => text.push('\r'),
                        't' => text.push('\t'),
                        'b' => text.push('\u{8}'),
                        'f' => text.push('\u{c}'),
                        'u' => {
                            let mut code = self.hex()?;
                            // A character outside the first plane is two numbers.
                            if (0xD800..0xDC00).contains(&code) && self.peek() == Some('\\') && self.characters.get(self.place + 1) == Some(&'u') {
                                self.place += 2;
                                let low = self.hex()?;
                                code = 0x10000 + ((code - 0xD800) << 10) + (low.wrapping_sub(0xDC00) & 0x3FF);
                            }
                            text.push(char::from_u32(code).unwrap_or('\u{FFFD}'));
                        }
                        other => text.push(other),
                    }
                }
                other => text.push(other),
            }
        }
    }

    fn list(&mut self) -> Result<Json, String> {
        self.take('[')?;
        let mut list = Vec::new();
        self.skip_space();
        if self.peek() == Some(']') {
            self.place += 1;
            return Ok(Json::List(list));
        }
        loop {
            list.push(self.value()?);
            self.skip_space();
            if self.peek() == Some(',') {
                self.place += 1;
            } else {
                self.take(']')?;
                return Ok(Json::List(list));
            }
        }
    }

    fn object(&mut self) -> Result<Json, String> {
        self.take('{')?;
        let mut fields = Vec::new();
        self.skip_space();
        if self.peek() == Some('}') {
            self.place += 1;
            return Ok(Json::Object(fields));
        }
        loop {
            self.skip_space();
            let name = self.text()?;
            self.skip_space();
            self.take(':')?;
            fields.push((name, self.value()?));
            self.skip_space();
            if self.peek() == Some(',') {
                self.place += 1;
            } else {
                self.take('}')?;
                return Ok(Json::Object(fields));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_value_is_written_and_read_back() {
        let value = object([("type", "state".into()), ("id", 1_312_345u64.into()), ("rect", object([("left", (-5).into()), ("width", 12.5.into())])), ("items", vec![Json::Null, true.into(), "a \"b\"\\\n\u{1}\u{2028} я 😀".into()].into())]);
        let text = value.write();
        assert_eq!(text, "{\"type\":\"state\",\"id\":1312345,\"rect\":{\"left\":-5,\"width\":12.5},\"items\":[null,true,\"a \\\"b\\\"\\\\\\n\\u0001\\u2028 я 😀\"]}");
        assert_eq!(Json::parse(&text), Ok(value));
    }

    #[test]
    fn a_message_of_a_page_is_read() {
        let message = Json::parse(" { \"type\" : \"press\", \"button\": 2, \"id\": 6.6e4, \"workspace\": 3, \"name\": \"\\u0416\\ud83d\\ude00\", \"deep\": [[], {}] } ").unwrap();
        assert_eq!((message.text_of("type"), message.number_of("button"), message.number_of("id")), ("press", Some(2.0), Some(66000.0)));
        assert_eq!(message.text_of("name"), "Ж😀");
        assert_eq!((message.text_of("missing"), message.number_of("type")), ("", None));
        assert_eq!(message.get("deep").and_then(Json::list).map(<[Json]>::len), Some(2));
    }

    #[test]
    fn a_file_for_people_has_lines() {
        let value = Json::parse("{\"a\":[1,{}],\"b\":{\"c\":[]}}").unwrap();
        assert_eq!(value.write_lines(), "{\n  \"a\": [\n    1,\n    {}\n  ],\n  \"b\": {\n    \"c\": []\n  }\n}");
        assert_eq!(Json::parse(&value.write_lines()), Ok(value));
    }

    #[test]
    fn a_wrong_text_is_refused() {
        for text in ["", "{", "[1,]", "{\"a\" 1}", "nul", "\"open", "1 2", "{\"a\":1}}", "\"\\u12\""] {
            assert!(Json::parse(text).is_err(), "{text}");
        }
        assert!(Json::parse(&("[".repeat(100) + &"]".repeat(100))).is_err(), "too deep");
        assert_eq!(Json::Number(f64::NAN).write(), "null");
    }
}
