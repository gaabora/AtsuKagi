//! A small regular expression matcher for the `title~:` window patterns. Haribol has no crate dependencies, so this is its own code.
//! It knows: text, `.`, `^`, `$`, `\b`, `\B`, `\d`, `\w`, `\s` and their upper case forms, `\xHH`, `\x{HHHH}`, `\t`, `\n`, `\r`, classes `[a-z]` and `[^...]`, groups `(...)` and `(?:...)`, `|`, and `*`, `+`, `?`, `{n}`, `{n,}`, `{n,m}` with an optional `?` for the short form.
//! Upper and lower case are the same. An expression with another part (a look around, a back reference, a named group) gives an error and fits nothing.

use std::cell::Cell;

/// A hard expression on a long title must not stop Haribol: after this many steps the answer is "no".
const STEP_LIMIT: u32 = 200_000;

#[derive(Clone, Debug, PartialEq)]
enum Node {
    Char(char),
    Any,
    Class { ranges: Vec<(char, char)>, is_negated: bool },
    Start,
    End,
    WordEdge(bool),
    Sequence(Vec<Node>),
    Choice(Vec<Node>),
    Repeat { node: Box<Node>, least: u32, most: Option<u32>, is_greedy: bool },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Regex {
    node: Node,
}

fn lower(letter: char) -> char {
    letter.to_lowercase().next().unwrap_or(letter)
}

fn upper(letter: char) -> char {
    letter.to_uppercase().next().unwrap_or(letter)
}

/// Only the letters of ASCII, as `\w`: AutoHotkey does the same.
fn is_word(letter: char) -> bool {
    letter.is_ascii_alphanumeric() || letter == '_'
}

struct Parser {
    letters: Vec<char>,
    place: usize,
}

impl Parser {
    fn peek(&self) -> Option<char> {
        self.letters.get(self.place).copied()
    }

    fn take(&mut self) -> Option<char> {
        let letter = self.peek()?;
        self.place += 1;
        Some(letter)
    }

    fn choice(&mut self) -> Result<Node, String> {
        let mut ways = vec![self.sequence()?];
        while self.peek() == Some('|') {
            self.place += 1;
            ways.push(self.sequence()?);
        }
        Ok(if ways.len() == 1 { ways.remove(0) } else { Node::Choice(ways) })
    }

    fn sequence(&mut self) -> Result<Node, String> {
        let mut nodes = Vec::new();
        while let Some(letter) = self.peek() {
            if letter == '|' || letter == ')' {
                break;
            }
            let atom = self.atom()?;
            nodes.push(self.repeat(atom)?);
        }
        Ok(Node::Sequence(nodes))
    }

    fn atom(&mut self) -> Result<Node, String> {
        match self.take() {
            Some('(') => {
                if self.peek() == Some('?') {
                    if self.letters.get(self.place + 1) != Some(&':') {
                        return Err("a group that starts with (? is not supported, only (?:".to_string());
                    }
                    self.place += 2;
                }
                let inner = self.choice()?;
                if self.take() != Some(')') {
                    return Err("a ( has no )".to_string());
                }
                Ok(inner)
            }
            Some('[') => self.class(),
            Some('.') => Ok(Node::Any),
            Some('^') => Ok(Node::Start),
            Some('$') => Ok(Node::End),
            Some('\\') => self.escape(false),
            Some(letter @ ('*' | '+' | '?')) => Err(format!("{letter} has nothing before it")),
            Some(letter) => Ok(Node::Char(lower(letter))),
            None => Err("the expression ends too early".to_string()),
        }
    }

    fn hex(&mut self) -> Result<char, String> {
        let digits: String = if self.peek() == Some('{') {
            self.place += 1;
            let digits: String = self.letters[self.place..].iter().take_while(|letter| **letter != '}').collect();
            self.place += digits.len() + 1;
            digits
        } else {
            let digits: String = self.letters[self.place..].iter().take(2).collect();
            self.place += digits.len();
            digits
        };
        u32::from_str_radix(&digits, 16).ok().and_then(char::from_u32).ok_or_else(|| "\\x needs the number of a letter in hex".to_string())
    }

    /// The part after a backslash. Inside a class only a letter or a set of letters can come.
    fn escape(&mut self, in_class: bool) -> Result<Node, String> {
        let digits = vec![('0', '9')];
        let words = vec![('a', 'z'), ('A', 'Z'), ('0', '9'), ('_', '_')];
        let spaces = vec![(' ', ' '), ('\t', '\r')];
        let set = |ranges: Vec<(char, char)>, is_negated: bool| Ok(Node::Class { ranges, is_negated });
        match self.take() {
            Some('d') => set(digits, false),
            Some('D') => set(digits, true),
            Some('w') => set(words, false),
            Some('W') => set(words, true),
            Some('s') => set(spaces, false),
            Some('S') => set(spaces, true),
            Some('b') if !in_class => Ok(Node::WordEdge(true)),
            Some('B') if !in_class => Ok(Node::WordEdge(false)),
            Some('t') => Ok(Node::Char('\t')),
            Some('n') => Ok(Node::Char('\n')),
            Some('r') => Ok(Node::Char('\r')),
            Some('x') => Ok(Node::Char(lower(self.hex()?))),
            Some(letter) if letter.is_ascii_alphanumeric() => Err(format!("\\{letter} is not supported")),
            Some(letter) => Ok(Node::Char(lower(letter))),
            None => Err("the expression ends with a backslash".to_string()),
        }
    }

    fn class(&mut self) -> Result<Node, String> {
        let is_negated = self.peek() == Some('^');
        if is_negated {
            self.place += 1;
        }
        let mut ranges = Vec::new();
        let mut is_first = true;
        loop {
            let first = match self.take() {
                None => return Err("a [ has no ]".to_string()),
                Some(']') if !is_first => break,
                Some('\\') => match self.escape(true)? {
                    Node::Char(letter) => letter,
                    Node::Class { ranges: inner, is_negated: false } => {
                        ranges.extend(inner);
                        is_first = false;
                        continue;
                    }
                    _ => return Err("a set that leaves letters out is not supported inside [ ]".to_string()),
                },
                Some(letter) => letter,
            };
            is_first = false;
            let mut last = first;
            if self.peek() == Some('-') && self.letters.get(self.place + 1).is_some_and(|next| *next != ']') {
                self.place += 1;
                last = match self.take() {
                    Some('\\') => match self.escape(true)? {
                        Node::Char(letter) => letter,
                        _ => return Err("a range in [ ] needs a letter at its end".to_string()),
                    },
                    Some(letter) => letter,
                    None => return Err("a [ has no ]".to_string()),
                };
            }
            if last < first {
                return Err(format!("the range {first}-{last} is backwards"));
            }
            ranges.push((first, last));
        }
        Ok(Node::Class { ranges, is_negated })
    }

    /// `{n}`, `{n,}` or `{n,m}` at this place. Another text after `{` is plain text.
    fn counts(&mut self) -> Option<(u32, Option<u32>)> {
        let rest: String = self.letters[self.place..].iter().take_while(|letter| **letter != '}').collect();
        if self.place + rest.len() >= self.letters.len() {
            return None;
        }
        let inner = rest.strip_prefix('{')?;
        let (least, most) = match inner.split_once(',') {
            Some((least, "")) => (least.parse().ok()?, None),
            Some((least, most)) => (least.parse().ok()?, Some(most.parse().ok()?)),
            None => (inner.parse().ok()?, Some(inner.parse().ok()?)),
        };
        self.place += rest.len() + 1;
        Some((least, most))
    }

    fn repeat(&mut self, atom: Node) -> Result<Node, String> {
        let (least, most) = match self.peek() {
            Some('*') => (0, None),
            Some('+') => (1, None),
            Some('?') => (0, Some(1)),
            Some('{') => match self.counts() {
                Some(counts) => return self.finish_repeat(atom, counts),
                None => return Ok(atom),
            },
            _ => return Ok(atom),
        };
        self.place += 1;
        self.finish_repeat(atom, (least, most))
    }

    fn finish_repeat(&mut self, atom: Node, (least, most): (u32, Option<u32>)) -> Result<Node, String> {
        if most.is_some_and(|most| most < least) || least > 1000 {
            return Err("the numbers in { } are not usable".to_string());
        }
        let is_greedy = self.peek() != Some('?');
        if !is_greedy {
            self.place += 1;
        }
        if matches!(self.peek(), Some('+' | '*')) {
            return Err("two repeat signs in a row are not supported".to_string());
        }
        Ok(Node::Repeat { node: Box::new(atom), least, most, is_greedy })
    }
}

struct Matcher<'text> {
    text: &'text [char],
    steps: Cell<u32>,
}

impl Matcher<'_> {
    fn run(&self, node: &Node, place: usize, next: &mut dyn FnMut(usize) -> bool) -> bool {
        self.steps.set(self.steps.get() + 1);
        if self.steps.get() > STEP_LIMIT {
            return false;
        }
        let here = self.text.get(place).copied();
        match node {
            Node::Char(wanted) => here.is_some_and(|letter| lower(letter) == *wanted || letter == *wanted) && next(place + 1),
            Node::Any => here.is_some_and(|letter| letter != '\n') && next(place + 1),
            Node::Class { ranges, is_negated } => here.is_some_and(|letter| ranges.iter().any(|(first, last)| [letter, lower(letter), upper(letter)].iter().any(|form| form >= first && form <= last)) != *is_negated) && next(place + 1),
            Node::Start => place == 0 && next(place),
            Node::End => place == self.text.len() && next(place),
            Node::WordEdge(wanted) => {
                let before = place > 0 && is_word(self.text[place - 1]);
                ((before != here.is_some_and(is_word)) == *wanted) && next(place)
            }
            Node::Sequence(nodes) => self.sequence(nodes, place, next),
            Node::Choice(ways) => ways.iter().any(|way| self.run(way, place, next)),
            Node::Repeat { node, least, most, is_greedy } => self.repeat(node, (*least, *most, *is_greedy), 0, place, next),
        }
    }

    fn sequence(&self, nodes: &[Node], place: usize, next: &mut dyn FnMut(usize) -> bool) -> bool {
        match nodes.split_first() {
            None => next(place),
            Some((first, rest)) => self.run(first, place, &mut |after| self.sequence(rest, after, next)),
        }
    }

    fn repeat(&self, node: &Node, counts: (u32, Option<u32>, bool), done: u32, place: usize, next: &mut dyn FnMut(usize) -> bool) -> bool {
        let (least, most, is_greedy) = counts;
        let can_go_on = most.is_none_or(|most| done < most);
        // A turn that takes no letter ends the repeat: more turns change nothing.
        let go_on = |next: &mut dyn FnMut(usize) -> bool| can_go_on && self.run(node, place, &mut |after| if after == place { next(place) } else { self.repeat(node, counts, done + 1, after, next) });
        // The order of the two tries is the difference between the long and the short form.
        #[allow(clippy::if_same_then_else)]
        if done < least {
            go_on(next)
        } else if is_greedy {
            go_on(next) || next(place)
        } else {
            next(place) || go_on(next)
        }
    }
}

impl Regex {
    pub fn new(expression: &str) -> Result<Regex, String> {
        let mut parser = Parser { letters: expression.chars().collect(), place: 0 };
        let node = parser.choice()?;
        if parser.place < parser.letters.len() {
            return Err("a ) has no (".to_string());
        }
        Ok(Regex { node })
    }

    /// True when a part of the text fits the expression. Upper and lower case are the same.
    pub fn is_match(&self, text: &str) -> bool {
        let letters: Vec<char> = text.chars().collect();
        let matcher = Matcher { text: &letters, steps: Cell::new(0) };
        (0..=letters.len()).any(|start| matcher.run(&self.node, start, &mut |_| true))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fits(expression: &str, text: &str) -> bool {
        Regex::new(expression).unwrap().is_match(text)
    }

    #[test]
    fn an_expression_finds_a_part_of_the_text() {
        assert!(fits("update", "Software Update 2.1"));
        assert!(fits("^Software", "software update") && !fits("^Update", "Software Update"));
        assert!(fits(r"update \d+\.\d+$", "Software Update 2.10") && !fits(r"update \d+\.\d+$", "Software Update 2.10 beta"));
        assert!(fits("(setup|install)(er)?$", "Game Install") && !fits("^(setup|install)$", "Game Install"));
        assert!(fits("a.c", "xabcx") && !fits(r"a\.c", "xabcx") && fits(r"a\x2Cb", "A,b"));
        assert!(fits("[a-c]+[^0-9]z", "ABCqZ") && !fits("^[^a-c]+$", "xbz"));
        assert!(fits(r"\bcat\b", "a cat here") && !fits(r"\bcat\b", "concatenate") && fits(r"\bcat\b", "яcat") && !fits(r"\bмир\b", "мир"));
        assert!(fits("ab{2,3}c", "abbc") && !fits("ab{2,3}c", "abc") && !fits("ab{2,3}c", "abbbbc") && fits("a{x", "a{x"));
        assert!(fits("<.+?>", "<a><b>") && fits("(?:ab)*c", "ababc") && fits("(a*)*b", "aaab") && fits("", "anything"));
        assert!(fits("привет|мир", "ПРИВЕТ") && fits(r"\w+\s\S", "one two"));
    }

    #[test]
    fn an_expression_with_an_error_or_an_unknown_part_says_so() {
        for expression in ["(a", "a)", "[a", "*a", "(?=a)", "(?<n>a)", r"\1", r"\p{L}", "a{3,1}", "[z-a]", "a++", "a\\"] {
            assert!(Regex::new(expression).is_err(), "{expression}");
        }
    }

    #[test]
    fn a_hard_expression_ends() {
        assert!(!fits("(a+)+$", &format!("{}b", "a".repeat(40))));
    }
}
