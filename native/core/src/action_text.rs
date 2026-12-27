//! The text of an action, as hotkeys store it: `Name(value, name=value, "a, quoted value", Other(1))`.
//! It follows `includes/ActionFormat.ahk`. It knows no module and makes no operating system calls.
//!
//! - A value has a place or a name. `name=value` counts as a name only when the action has a parameter with this name.
//! - No value or an empty value means the default. A quoted empty value (`""`) is an empty text.
//! - Quote a text with a comma, parenthesis, quote, equals sign, or outer spaces. Two quotes (`""`) inside it are one quote.

/// The description of one value of an action.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Param {
    pub name: &'static str,
    /// None means that the action needs this value.
    pub default: Option<&'static str>,
    /// The value is the text of another action.
    pub is_action: bool,
    /// The value is the name of a key.
    pub is_key: bool,
}

impl Param {
    pub fn required(name: &'static str) -> Param {
        Param { name, default: None, is_action: false, is_key: false }
    }

    pub fn optional(name: &'static str, default: &'static str) -> Param {
        Param { name, default: Some(default), is_action: false, is_key: false }
    }

    pub fn action(mut self) -> Param {
        self.is_action = true;
        self
    }

    pub fn key(mut self) -> Param {
        self.is_key = true;
        self
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ActionCall {
    pub name: String,
    /// The raw values, still with their quotes and names.
    pub arguments: Vec<String>,
}

fn is_word(character: char) -> bool {
    character.is_alphanumeric() || character == '_'
}

/// Splits a text into the action name and its raw values. A text without parentheses is only a name.
pub fn parse_call(text: &str) -> ActionCall {
    let characters: Vec<char> = text.chars().collect();
    let open = (1..characters.len()).find(|idx| characters[*idx] == '(' && is_word(characters[*idx - 1]));
    let close = characters.iter().rposition(|character| *character == ')');
    if let (Some(open), Some(close)) = (open, close) {
        if close > open {
            let start = (0..open).rev().take_while(|idx| is_word(characters[*idx])).last().unwrap_or(open);
            let name: String = characters[start..open].iter().collect();
            let inner: String = characters[open + 1..close].iter().collect();
            return ActionCall { name, arguments: split(&inner) };
        }
    }
    ActionCall { name: text.trim().to_string(), arguments: Vec::new() }
}

/// The length of a quoted value that starts a value, with its optional name, or None. The value must end before a comma, a parenthesis or the end.
fn quoted_length(characters: &[char], start: usize) -> Option<usize> {
    let skip_spaces = |mut position: usize| {
        while position < characters.len() && characters[position].is_whitespace() {
            position += 1;
        }
        position
    };
    let mut position = skip_spaces(start);
    let mut after_name = position;
    while after_name < characters.len() && is_word(characters[after_name]) {
        after_name += 1;
    }
    if after_name > position {
        let equals = skip_spaces(after_name);
        if equals < characters.len() && characters[equals] == '=' {
            position = skip_spaces(equals + 1);
        }
    }
    if position >= characters.len() || characters[position] != '"' {
        return None;
    }
    position += 1;
    loop {
        match characters.get(position) {
            None => return None,
            Some('"') if characters.get(position + 1) == Some(&'"') => position += 2,
            Some('"') => break,
            Some(_) => position += 1,
        }
    }
    position += 1;
    let after = skip_spaces(position);
    match characters.get(after) {
        None | Some(',') | Some(')') => Some(position - start),
        Some(_) => None,
    }
}

/// Splits values by commas outside parentheses and quoted values. An empty last value is dropped.
pub fn split(text: &str) -> Vec<String> {
    let characters: Vec<char> = text.chars().collect();
    let mut parts = Vec::new();
    let (mut depth, mut start, mut position, mut at_value_start) = (0i32, 0usize, 0usize, true);
    while position < characters.len() {
        if at_value_start {
            if let Some(length) = quoted_length(&characters, position) {
                position += length;
                at_value_start = false;
                continue;
            }
        }
        let character = characters[position];
        if character == '(' {
            depth += 1;
        } else if character == ')' {
            depth -= 1;
        } else if character == ',' && depth == 0 {
            parts.push(characters[start..position].iter().collect::<String>().trim().to_string());
            start = position + 1;
        }
        at_value_start = character == '(' || character == ',';
        position += 1;
    }
    let last: String = characters[start.min(characters.len())..].iter().collect();
    if !last.trim().is_empty() {
        parts.push(last.trim().to_string());
    }
    parts
}

/// Removes the quotes around a whole value. Returns the text and if it had quotes.
pub fn unquote(value: &str) -> (String, bool) {
    let trimmed = value.trim();
    let characters: Vec<char> = trimmed.chars().collect();
    if characters.len() >= 2 && quoted_length(&characters, 0) == Some(characters.len()) && characters[0] == '"' {
        let inner: String = characters[1..characters.len() - 1].iter().collect();
        return (inner.replace("\"\"", "\""), true);
    }
    (trimmed.to_string(), false)
}

/// Writes a value so that `split` and `unquote` read the same text again.
pub fn quote_if_needed(value: &str) -> String {
    let needs_quotes = value.is_empty() || value != value.trim() || value.contains([',', '(', ')', '"', '=']);
    if needs_quotes {
        format!("\"{}\"", value.replace('"', "\"\""))
    } else {
        value.to_string()
    }
}

/// Writes an action with the names of its values. Default values are left out. A nested action stays readable without quotes when its parentheses close correctly.
pub fn write_call(action: &str, params: &[Param], values: &[Option<String>]) -> String {
    let parts = params.iter().zip(values).filter_map(|(param, value)| {
        let value = value.as_deref().filter(|value| param.default != Some(value))?;
        let is_plain = param.is_action && value.ends_with(')') && value.split_once('(').is_some_and(|(name, _)| !name.is_empty() && name.chars().all(is_word)) && split(&format!("{value},x")).len() == 2;
        Some(format!("{}={}", param.name, if is_plain { value.to_string() } else { quote_if_needed(value) }))
    });
    format!("{action}({})", parts.collect::<Vec<_>>().join(", "))
}

fn split_name(argument: &str) -> Option<(&str, &str)> {
    let (name, value) = argument.split_once('=')?;
    let name = name.trim();
    (!name.is_empty() && name.chars().all(is_word)).then_some((name, value.trim()))
}

/// Puts raw values into their places. A place without a value is None, so the action uses its default.
/// The problems are full sentences that start with the action name.
pub fn bind(action: &str, arguments: &[String], params: &[Param]) -> (Vec<Option<String>>, Vec<String>) {
    let mut values: Vec<Option<String>> = vec![None; params.len()];
    let mut problems = Vec::new();
    let mut has_names = false;
    for (idx, argument) in arguments.iter().enumerate() {
        let named = split_name(argument).and_then(|(name, value)| params.iter().position(|param| param.name.eq_ignore_ascii_case(name)).map(|place| (place, value)));
        let (place, value_text) = match named {
            Some((place, value)) => {
                has_names = true;
                (Some(place), value)
            }
            None => (None, argument.as_str()),
        };
        let (text, quoted) = unquote(value_text);
        if text.is_empty() && !quoted {
            continue;
        }
        let place = match place {
            Some(place) => place,
            None if has_names => {
                problems.push(format!("{action}: write the name of the value \"{value_text}\", because a value before it has a name"));
                continue;
            }
            None if idx >= params.len() => {
                problems.push(format!("{action}: takes at most {} value(s), but there are {}", params.len(), arguments.len()));
                break;
            }
            None => idx,
        };
        if values[place].is_some() {
            problems.push(format!("{action}: {} has two values", params[place].name));
            continue;
        }
        values[place] = Some(text);
    }
    for (param, value) in params.iter().zip(&values) {
        if value.is_none() && param.default.is_none() {
            problems.push(format!("{action}: {} needs a value", param.name));
        }
    }
    (values, problems)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn strings(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| value.to_string()).collect()
    }

    #[test]
    fn a_text_without_parentheses_is_only_a_name() {
        assert_eq!(parse_call(" ToggleWindowMaximized "), ActionCall { name: "ToggleWindowMaximized".into(), arguments: vec![] });
        assert_eq!(parse_call("SwitchKeyboardLayout()"), ActionCall { name: "SwitchKeyboardLayout".into(), arguments: vec![] });
    }

    #[test]
    fn values_split_at_commas_outside_parentheses() {
        let call = parse_call("IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow(window=cursor), EnterWindowResizingMode)");
        assert_eq!(call.name, "IfThenElse");
        assert_eq!(call.arguments, strings(&["IsMouseOverWindowTitlebar", "MinimizeWindow(window=cursor)", "EnterWindowResizingMode"]));
        assert_eq!(parse_call("EnterGestureMode(4, 4, ToggleTaskView)").arguments, strings(&["4", "4", "ToggleTaskView"]));
        assert_eq!(parse_call("Outer(Inner(1, 2), 3)").arguments, strings(&["Inner(1, 2)", "3"]));
    }

    #[test]
    fn quoted_values_keep_commas_and_parentheses() {
        let call = parse_call("Run(\"scrnsave.scr /s\")");
        assert_eq!(call.arguments, strings(&["\"scrnsave.scr /s\""]));
        assert_eq!(unquote(&call.arguments[0]), ("scrnsave.scr /s".to_string(), true));
        let call = parse_call("ShowInfo(\"a, b) c\", title=\"say \"\"hi\"\"\")");
        assert_eq!(call.arguments.len(), 2);
        assert_eq!(unquote(&call.arguments[0]).0, "a, b) c");
        assert_eq!(split_name(&call.arguments[1]).map(|(name, value)| (name, unquote(value).0)), Some(("title", "say \"hi\"".to_string())));
    }

    #[test]
    fn quotes_count_only_around_a_whole_value() {
        assert_eq!(unquote("C:\\\"my dir\"\\app.exe"), ("C:\\\"my dir\"\\app.exe".to_string(), false));
        assert_eq!(unquote("\""), ("\"".to_string(), false));
        assert_eq!(unquote("\"\""), (String::new(), true));
        assert_eq!(split("C:\\\"my dir\"\\app.exe, 2"), strings(&["C:\\\"my dir\"\\app.exe", "2"]));
    }

    #[test]
    fn an_empty_last_value_is_dropped_but_an_empty_middle_value_stays() {
        assert_eq!(split("1, , 3,"), strings(&["1", "", "3"]));
        assert!(split("   ").is_empty());
    }

    #[test]
    fn writing_and_reading_a_value_gives_the_same_text() {
        for text in ["plain", "a, b", "say \"hi\"", " outer spaces ", "", "x=1", "f(1)"] {
            let written = quote_if_needed(text);
            let read = split(&written);
            let value = read.first().map(|raw| unquote(raw).0).unwrap_or_default();
            assert_eq!(value, text, "written as {written}");
        }
    }

    #[test]
    fn values_go_to_places_or_names() {
        let params = [Param::required("fingers"), Param::optional("movingThreshold", "4"), Param::optional("fallback", "").action()];
        let (values, problems) = bind("EnterGestureMode", &strings(&["1", "movingThreshold=8"]), &params);
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(values, vec![Some("1".to_string()), Some("8".to_string()), None]);
        let (values, problems) = bind("EnterGestureMode", &strings(&["fallback=ToggleTaskView", "fingers=4"]), &params);
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(values, vec![Some("4".to_string()), None, Some("ToggleTaskView".to_string())]);
    }

    #[test]
    fn a_name_counts_only_when_the_action_has_this_parameter() {
        let params = [Param::required("cmdLine")];
        let (values, problems) = bind("Run", &strings(&["app.exe --mode=fast"]), &params);
        assert!(problems.is_empty());
        assert_eq!(values, vec![Some("app.exe --mode=fast".to_string())]);
        let (values, _) = bind("Run", &strings(&["mode=fast"]), &params);
        assert_eq!(values, vec![Some("mode=fast".to_string())]);
    }

    #[test]
    fn problems_are_sentences_with_the_action_name() {
        let params = [Param::required("first"), Param::optional("second", "0")];
        assert_eq!(bind("Act", &[], &params).1, vec!["Act: first needs a value"]);
        assert_eq!(bind("Act", &strings(&["1", "2", "3"]), &params).1, vec!["Act: takes at most 2 value(s), but there are 3"]);
        assert_eq!(bind("Act", &strings(&["1", "first=2"]), &params).1, vec!["Act: first has two values"]);
        assert_eq!(bind("Act", &strings(&["second=1", "2"]), &params).1.len(), 2);
        assert_eq!(bind("Act", &strings(&["1"]), &[]).1, vec!["Act: takes at most 0 value(s), but there are 1"]);
    }
}
