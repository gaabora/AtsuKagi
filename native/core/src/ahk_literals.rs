//! Reads literal values out of AutoHotkey source text: `Map(...)`, `[...]`, texts, numbers, `true` and `false` (1 and 0), texts beside each other, `a ? b : c`, and local names with `:=` or `=>`.
//! It is for descriptions of settings and actions only (`descriptions.rs`). It runs no code: a name that is no local name comes from `Names`.

use crate::json::Json;
use std::collections::HashMap;

/// Gives the value of a name of the source that is not local, for example `ActionFormat.WindowParam` with its arguments.
pub type Names<'a> = &'a dyn Fn(&str, &[Json]) -> Option<Json>;

#[derive(Clone, Debug, PartialEq)]
enum Kind {
    Text(String),
    Number(f64),
    /// Also with dots inside: `this.App.Name`.
    Name(String),
    Sign(&'static str),
}

#[derive(Clone, Debug)]
struct Token {
    kind: Kind,
    starts_line: bool,
}

const SIGNS: [&str; 16] = [":=", "=>", "(", ")", "[", "]", "{", "}", ",", "?", ":", "*", ".", "-", "=", "%"];

/// The tokens up to the end of the block, the brackets or the line where the text starts.
fn tokens(source: &str) -> Result<Vec<Token>, String> {
    let characters: Vec<char> = source.chars().collect();
    let (mut found, mut place, mut depth, mut starts_line): (Vec<Token>, usize, i32, bool) = (Vec::new(), 0, 0, true);
    while let Some(character) = characters.get(place).copied() {
        let starts_with = |text: &str| text.chars().enumerate().all(|(offset, wanted)| characters.get(place + offset) == Some(&wanted));
        if character == '\n' {
            if depth == 0 && !found.is_empty() {
                break;
            }
            starts_line = true;
            place += 1;
            continue;
        }
        if character.is_whitespace() {
            place += 1;
            continue;
        }
        // A comment has a space or a line start before it.
        if character == ';' && (place == 0 || characters[place - 1].is_whitespace()) {
            while characters.get(place).is_some_and(|next| *next != '\n') {
                place += 1;
            }
            continue;
        }
        let kind = if character == '"' || character == '\'' {
            let mut text = String::new();
            place += 1;
            loop {
                match characters.get(place).copied() {
                    None | Some('\n') => return Err(format!("a text without an end: {text}")),
                    Some(end) if end == character => break,
                    Some('`') => {
                        place += 1;
                        text.push(match characters.get(place).copied().unwrap_or('`') {
                            'n' => '\n',
                            'r' => '\r',
                            't' => '\t',
                            other => other,
                        });
                    }
                    Some(other) => text.push(other),
                }
                place += 1;
            }
            place += 1;
            Kind::Text(text)
        } else if character.is_ascii_digit() || character.is_alphabetic() || character == '_' {
            let start = place;
            while characters.get(place).is_some_and(|next| next.is_alphanumeric() || *next == '_' || *next == '.') {
                place += 1;
            }
            let word: String = characters[start..place].iter().collect();
            if character.is_ascii_digit() {
                let number = match word.strip_prefix("0x") {
                    Some(digits) => i64::from_str_radix(digits, 16).ok().map(|number| number as f64),
                    None => word.parse().ok(),
                };
                Kind::Number(number.ok_or_else(|| format!("a wrong number: {word}"))?)
            } else {
                Kind::Name(word)
            }
        } else {
            let Some(sign) = SIGNS.into_iter().find(|sign| starts_with(sign)) else {
                return Err(format!("an unknown sign: {character}"));
            };
            place += sign.len();
            depth += match sign {
                "(" | "[" | "{" => 1,
                ")" | "]" | "}" => -1,
                _ => 0,
            };
            if depth < 0 {
                break;
            }
            Kind::Sign(sign)
        };
        found.push(Token { kind, starts_line });
        starts_line = false;
        if depth == 0 && matches!(found.last().map(|token| &token.kind), Some(Kind::Sign("}"))) {
            break;
        }
    }
    Ok(found)
}

#[derive(Clone)]
struct Function {
    /// The names and the places of their default values.
    params: Vec<(String, Option<usize>)>,
    body: usize,
}

struct Reader<'a> {
    tokens: Vec<Token>,
    place: usize,
    /// How many brackets are open. Outside of them a new line ends a value.
    depth: usize,
    values: HashMap<String, Json>,
    functions: HashMap<String, Function>,
    names: Names<'a>,
}

fn text_of(value: &Json) -> Result<String, String> {
    match value {
        Json::Text(text) => Ok(text.clone()),
        Json::Number(number) => Ok(number.to_string()),
        _ => Err("a list or a map inside a text".to_string()),
    }
}

impl Reader<'_> {
    fn kind(&self) -> Option<&Kind> {
        self.tokens.get(self.place).map(|token| &token.kind)
    }

    fn is_sign(&self, offset: usize, sign: &str) -> bool {
        matches!(self.tokens.get(self.place + offset).map(|token| &token.kind), Some(Kind::Sign(found)) if *found == sign)
    }

    fn take(&mut self, sign: &str) -> bool {
        let is_here = self.is_sign(0, sign);
        self.place += usize::from(is_here);
        is_here
    }

    fn need(&mut self, sign: &str) -> Result<(), String> {
        if self.take(sign) { Ok(()) } else { Err(format!("no {sign} at {:?}", self.tokens.get(self.place.saturating_sub(4)..(self.place + 2).min(self.tokens.len())))) }
    }

    fn value(&mut self) -> Result<Json, String> {
        let condition = self.joined()?;
        if !self.take("?") {
            return Ok(condition);
        }
        let first = self.value()?;
        self.need(":")?;
        let second = self.value()?;
        let is_true = !matches!(&condition, Json::Number(number) if *number == 0.0) && condition.text() != Some("") && condition.text() != Some("0");
        Ok(if is_true { first } else { second })
    }

    /// Values beside each other are one text.
    fn joined(&mut self) -> Result<Json, String> {
        let mut value = self.single()?;
        loop {
            let has_dot = self.take(".");
            let is_next = self.tokens.get(self.place).is_some_and(|token| matches!(token.kind, Kind::Text(_) | Kind::Number(_) | Kind::Name(_) | Kind::Sign("(")) && (self.depth > 0 || !token.starts_line));
            if !has_dot && !is_next {
                return Ok(value);
            }
            value = Json::Text(text_of(&value)? + &text_of(&self.single()?)?);
        }
    }

    /// The values up to the closing sign. `list*` gives all values of a list.
    fn list(&mut self, end: &str) -> Result<Vec<Json>, String> {
        self.depth += 1;
        let mut values = Vec::new();
        while !self.take(end) {
            let value = self.value()?;
            if self.take("*") {
                values.extend(value.list().ok_or("only a list can have *")?.to_vec());
            } else {
                values.push(value);
            }
            if !self.take(",") {
                self.need(end)?;
                break;
            }
        }
        self.depth -= 1;
        Ok(values)
    }

    fn single(&mut self) -> Result<Json, String> {
        let kind = self.kind().cloned().ok_or("the text ends before a value")?;
        self.place += 1;
        match kind {
            Kind::Text(text) => Ok(text.into()),
            Kind::Number(number) => Ok(number.into()),
            Kind::Sign("-") => match self.single()? {
                Json::Number(number) => Ok((-number).into()),
                _ => Err("a minus before a text".to_string()),
            },
            Kind::Sign("[") => Ok(self.list("]")?.into()),
            Kind::Sign("(") => {
                self.depth += 1;
                let value = self.value()?;
                self.depth -= 1;
                self.need(")")?;
                Ok(value)
            }
            Kind::Sign(sign) => Err(format!("{sign} in place of a value")),
            Kind::Name(name) => match name.as_str() {
                "true" => Ok(1.into()),
                "false" => Ok(0.into()),
                "Map" => {
                    self.need("(")?;
                    let parts = self.list(")")?;
                    if parts.len() % 2 != 0 {
                        return Err(format!("a map without the last value: {parts:?}"));
                    }
                    let mut fields: Vec<(String, Json)> = Vec::new();
                    for pair in parts.as_chunks::<2>().0 {
                        let key = text_of(&pair[0])?;
                        fields.retain(|(known, _)| *known != key);
                        fields.push((key, pair[1].clone()));
                    }
                    Ok(Json::Object(fields))
                }
                _ => {
                    let arguments = if self.take("(") { self.list(")")? } else { Vec::new() };
                    if let Some(function) = self.functions.get(&name).cloned() {
                        return self.call(&function, arguments);
                    }
                    self.values.get(&name).cloned().or_else(|| (self.names)(&name, &arguments)).ok_or_else(|| format!("the name {name} has no value"))
                }
            },
        }
    }

    fn call(&mut self, function: &Function, arguments: Vec<Json>) -> Result<Json, String> {
        let (back, outer) = (self.place, self.values.clone());
        let mut arguments = arguments.into_iter();
        for (name, default) in &function.params {
            let value = match (arguments.next(), default) {
                (Some(value), _) => value,
                (None, Some(place)) => {
                    self.place = *place;
                    self.value()?
                }
                (None, None) => return Err(format!("no value for {name}")),
            };
            self.values.insert(name.clone(), value);
        }
        // The body ends with its line, also when the call is inside brackets.
        self.place = function.body;
        let depth = std::mem::take(&mut self.depth);
        let value = self.value();
        (self.place, self.values, self.depth) = (back, outer, depth);
        value
    }

    /// `name(param, other := value) => body`. The place is after the name.
    fn function(&mut self) -> Result<Function, String> {
        self.need("(")?;
        let mut params = Vec::new();
        while !self.take(")") {
            let Some(Kind::Name(name)) = self.kind().cloned() else { return Err("a function without the name of a value".to_string()) };
            self.place += 1;
            let default = self.take(":=").then_some(self.place);
            if default.is_some() {
                self.value()?;
            }
            params.push((name, default));
            self.take(",");
        }
        self.need("=>")?;
        let body = self.place;
        while self.tokens.get(self.place).is_some_and(|token| self.place == body || !token.starts_line) {
            self.place += 1;
        }
        Ok(Function { params, body })
    }

    /// The statements of a function up to its `return`.
    fn block(&mut self) -> Result<Json, String> {
        self.need("{")?;
        loop {
            match self.kind().cloned() {
                Some(Kind::Name(name)) if name == "return" => {
                    self.place += 1;
                    return self.value();
                }
                Some(Kind::Name(name)) => {
                    self.place += 1;
                    if self.take(":=") {
                        let value = self.value()?;
                        self.values.insert(name, value);
                    } else {
                        let function = self.function()?;
                        self.functions.insert(name, function);
                    }
                }
                other => return Err(format!("a statement that is not known: {other:?}")),
            }
        }
    }
}

/// The text behind the first place of `marker`. The marker starts a line, so a call of a function is not its definition.
fn after<'a>(source: &'a str, marker: &str) -> Result<&'a str, String> {
    source.match_indices(marker).find(|(place, _)| source[..*place].rsplit('\n').next().is_some_and(|start| start.trim().is_empty())).map(|(place, _)| &source[place + marker.len()..]).ok_or_else(|| format!("no \"{marker}\""))
}

fn reader<'a>(source: &str, names: Names<'a>) -> Result<Reader<'a>, String> {
    Ok(Reader { tokens: tokens(source)?, place: 0, depth: 0, values: HashMap::new(), functions: HashMap::new(), names })
}

/// The value that a function without parameters returns: `function` is its name.
pub fn returned(source: &str, function: &str, names: Names) -> Result<Json, String> {
    let marker = format!("{function}()");
    reader(after(source, &marker)?, names).and_then(|mut reader| reader.block()).map_err(|problem| format!("{function}: {problem}"))
}

/// The value directly behind `marker`, for example `static LIMIT := `.
pub fn value_after(source: &str, marker: &str, names: Names) -> Result<Json, String> {
    reader(after(source, marker)?, names).and_then(|mut reader| reader.value()).map_err(|problem| format!("{marker}: {problem}"))
}

/// The pairs of the lines `name["key"] := "value"`.
pub fn pairs(source: &str, name: &str) -> Result<Vec<(String, String)>, String> {
    let start = format!("{name}[");
    source.lines().filter_map(|line| line.trim_start().strip_prefix(&start)).map(|line| {
        // The bracket of the marker is open here, so its end closes the first text.
        let (key, value) = line.split_once(":=").ok_or("a line without a value")?;
        let read = |text: &str| reader(text, &|_, _| None).and_then(|mut reader| reader.value()).and_then(|value| text_of(&value));
        Ok((read(key)?, read(value)?))
    }).collect::<Result<_, String>>().map_err(|problem| format!("{name}: {problem}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    const SOURCE: &str = "class Example {\n  static LIMIT := 0x10 ; a comment\n  other() {\n    list := this.Describe()\n  }\n  Describe() {\n    ; \"not a text\n    choices := [Map(\"value\", \"a\"), Map(\"value\", -1)]\r\n    button(name, label := \"none\", isOn := true) => Map(\"key\", \"Button\" name, \"label\", isOn ? \"On: \" label : 'off')\n    button2(name) => name\n    return Map(\n      \"plugin\", Map(\"id\", \"Example\", \"title\", \"It's; `\"new`\"\"), ; end\n      \"config\", [\n        Map(\"options\", choices, \"max\", Example.LIMIT, \"on\", false),\n        button(\"Close\", \"close\"), button(\"Pin\", , false)*,\n      ]\n    )\n  }\n}\n";

    #[test]
    fn a_description_becomes_a_value() {
        let names = |name: &str, _: &[Json]| (name == "Example.LIMIT").then(|| value_after(SOURCE, "static LIMIT := ", &|_, _| None).unwrap());
        // An empty value and * after a map are not in the language here.
        assert!(returned(SOURCE, "Describe", &names).is_err());
        let source = SOURCE.replace("button(\"Pin\", , false)*,", "button(\"Pin\", 5, false), choices*, button2(\"last\")");
        let value = returned(&source, "Describe", &names).unwrap();
        assert_eq!(value.write(), "{\"plugin\":{\"id\":\"Example\",\"title\":\"It's; \\\"new\\\"\"},\"config\":[{\"options\":[{\"value\":\"a\"},{\"value\":-1}],\"max\":16,\"on\":0},{\"key\":\"ButtonClose\",\"label\":\"On: close\"},{\"key\":\"ButtonPin\",\"label\":\"off\"},{\"value\":\"a\"},{\"value\":-1},\"last\"]}");
    }

    #[test]
    fn a_wrong_source_gives_a_problem() {
        let none = |_: &str, _: &[Json]| None;
        assert_eq!(returned("", "Describe", &none), Err("no \"Describe()\"".to_string()));
        assert!(returned(SOURCE, "Describe", &none).unwrap_err().contains("Example.LIMIT"));
        for text in ["x := [1, 2", "x := Map(1)", "x := \"open", "x := )", "x := -\"a\"", "x := [1] 2"] {
            assert!(value_after(text, "x := ", &none).is_err(), "{text}");
        }
    }

    #[test]
    fn pairs_are_read_line_by_line() {
        let source = "config := Map()\n  config[\"#Esc\"]         := 'Run(\"a /s\")'\n  config[\">!7\"] := \"RemapKeyTo(7)\"\n";
        assert_eq!(pairs(source, "config"), Ok(vec![("#Esc".to_string(), "Run(\"a /s\")".to_string()), (">!7".to_string(), "RemapKeyTo(7)".to_string())]));
    }
}
