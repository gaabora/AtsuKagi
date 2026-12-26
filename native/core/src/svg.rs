//! A small reader for the SVG icons of `assets`, so the user can change a drawing and its colors without a build. It follows `lib/SvgPicture.ahk`; `assets/AGENTS.md` has the rules for the files.
//! It knows `g`, `path` (M L H V C Z), `rect`, `circle` and `ellipse`, `transform`, colors as `#RRGGBB`, and a `style` block with `:root` variables. Anything else is an error with its name, so a wrong file does not draw half a picture.

use std::collections::HashMap;

/// The color of the workspace: Haribol gives it. The file has the value for a workspace without a color.
const DESK: &str = "--desk";
/// The length of the handles of a curve that draws a quarter of a circle.
const QUARTER: f64 = 0.5523;
/// The names of a style that a group gives to its shapes.
const INHERITED: [&str; 8] = ["fill", "fill-opacity", "stroke", "stroke-opacity", "stroke-width", "stroke-linecap", "stroke-linejoin", "display"];

type Matrix = [f64; 6];
type Names = HashMap<String, String>;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Part {
    Move(f64, f64),
    Line(f64, f64),
    Curve([f64; 6]),
    Close,
}

/// What Haribol gives to a picture when it draws it.
#[derive(Clone, Copy, Debug, Default)]
pub struct SvgLook {
    /// The active workspace, from 1 to 8.
    pub active: u8,
    /// Its color (RRGGBB), if it has one.
    pub color: Option<u32>,
    /// A light background: a workspace without a color uses the `-light` variables.
    pub is_light: bool,
}

/// A shape in pixels. The colors are AARRGGBB.
#[derive(Clone, Debug, PartialEq)]
pub struct Painted {
    pub parts: Vec<Part>,
    pub fill: Option<u32>,
    /// The color and the thickness.
    pub stroke: Option<(u32, f64)>,
    pub is_round: bool,
}

/// The state of a group, and of a shape at the end.
#[derive(Clone, Debug)]
struct State {
    style: Names,
    matrix: Matrix,
    opacity: f64,
    /// `workspace-N` (false) or `active-N` (true).
    role: Option<(bool, u8)>,
    turns: bool,
}

#[derive(Clone, Debug)]
pub struct Picture {
    left: f64,
    top: f64,
    size: f64,
    variables: Names,
    shapes: Vec<(State, Vec<Part>)>,
}

fn multiply(first: &Matrix, second: &Matrix) -> Matrix {
    let [a1, b1, c1, d1, e1, f1] = *first;
    let [a2, b2, c2, d2, e2, f2] = *second;
    [a1 * a2 + c1 * b2, b1 * a2 + d1 * b2, a1 * c2 + c1 * d2, b1 * c2 + d1 * d2, a1 * e2 + c1 * f2 + e1, b1 * e2 + d1 * f2 + f1]
}

fn turn(degrees: f64, x: f64, y: f64) -> Matrix {
    let (sine, cosine) = degrees.to_radians().sin_cos();
    [cosine, sine, -sine, cosine, x - cosine * x + sine * y, y - sine * x - cosine * y]
}

fn number(text: &str) -> Result<f64, String> {
    text.trim().trim_end_matches("px").parse::<f64>().ok().filter(|value| value.is_finite()).ok_or_else(|| format!("not a number: {text}"))
}

/// The numbers of a text such as `1,2-3.5.5`.
fn numbers(text: &str) -> Result<Vec<f64>, String> {
    let (mut found, mut current) = (Vec::new(), String::new());
    for sign in text.chars() {
        let after_exponent = current.ends_with(['e', 'E']);
        let starts_new = (matches!(sign, '-' | '+') && !after_exponent) || (sign == '.' && current.contains(['.', 'e', 'E']));
        if (starts_new || sign == ',' || sign.is_whitespace()) && !current.is_empty() {
            found.push(number(&current)?);
            current.clear();
        }
        if sign != ',' && !sign.is_whitespace() {
            current.push(sign);
        }
    }
    if !current.is_empty() {
        found.push(number(&current)?);
    }
    Ok(found)
}

fn transform(text: &str) -> Result<Matrix, String> {
    let mut matrix = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
    for step in text.split_inclusive(')').filter(|step| !step.trim().is_empty()) {
        let (name, values) = step.split_once('(').ok_or_else(|| format!("transform {text}"))?;
        let values = numbers(values.trim_end_matches(')'))?;
        let next = match (name.trim_matches([' ', ',', '\n', '\t', '\r']), values.as_slice()) {
            ("translate", [x]) => [1.0, 0.0, 0.0, 1.0, *x, 0.0],
            ("translate", [x, y]) => [1.0, 0.0, 0.0, 1.0, *x, *y],
            ("scale", [both]) => [*both, 0.0, 0.0, *both, 0.0, 0.0],
            ("scale", [x, y]) => [*x, 0.0, 0.0, *y, 0.0, 0.0],
            ("rotate", [degrees]) => turn(*degrees, 0.0, 0.0),
            ("rotate", [degrees, x, y]) => turn(*degrees, *x, *y),
            ("matrix", [a, b, c, d, e, f]) => [*a, *b, *c, *d, *e, *f],
            _ => return Err(format!("transform {text}")),
        };
        matrix = multiply(&matrix, &next);
    }
    Ok(matrix)
}

fn path(text: &str) -> Result<Vec<Part>, String> {
    let mut parts = Vec::new();
    let ((mut x, mut y), (mut start_x, mut start_y)) = ((0.0, 0.0), (0.0, 0.0));
    let mut rest = text.trim();
    while let Some(command) = rest.chars().next() {
        let length = rest[command.len_utf8()..].find(|sign: char| sign.is_ascii_alphabetic() && !matches!(sign, 'e' | 'E')).map_or(rest.len(), |place| place + command.len_utf8());
        let values = numbers(&rest[command.len_utf8()..length])?;
        rest = &rest[length..];
        let count = match command.to_ascii_uppercase() {
            'M' | 'L' => 2,
            'H' | 'V' => 1,
            'C' => 6,
            'Z' if values.is_empty() => {
                parts.push(Part::Close);
                (x, y) = (start_x, start_y);
                continue;
            }
            _ => return Err(format!("path command {command}")),
        };
        if values.is_empty() || values.len() % count != 0 {
            return Err(format!("path command {command} with {} numbers", values.len()));
        }
        for (place, group) in values.chunks(count).enumerate() {
            let (base_x, base_y) = if command.is_ascii_lowercase() { (x, y) } else { (0.0, 0.0) };
            match command.to_ascii_uppercase() {
                'H' => x = base_x + group[0],
                'V' => y = base_y + group[0],
                _ => (x, y) = (base_x + group[count - 2], base_y + group[count - 1]),
            }
            // The points after the first one of M are lines.
            parts.push(match command.to_ascii_uppercase() {
                'M' if place == 0 => {
                    (start_x, start_y) = (x, y);
                    Part::Move(x, y)
                }
                'C' => Part::Curve([base_x + group[0], base_y + group[1], base_x + group[2], base_y + group[3], x, y]),
                _ => Part::Line(x, y),
            });
        }
    }
    Ok(parts)
}

/// A box with round corners. A circle is a box with the largest corners.
fn round_box(left: f64, top: f64, width: f64, height: f64, across: f64, down: f64) -> Vec<Part> {
    let (across, down) = (across.clamp(0.0, width / 2.0), down.clamp(0.0, height / 2.0));
    let (right, bottom, short, low) = (left + width, top + height, across * (1.0 - QUARTER), down * (1.0 - QUARTER));
    vec![
        Part::Move(left + across, top),
        Part::Line(right - across, top),
        Part::Curve([right - short, top, right, top + low, right, top + down]),
        Part::Line(right, bottom - down),
        Part::Curve([right, bottom - low, right - short, bottom, right - across, bottom]),
        Part::Line(left + across, bottom),
        Part::Curve([left + short, bottom, left, bottom - low, left, bottom - down]),
        Part::Line(left, top + down),
        Part::Curve([left, top + low, left + short, top, left + across, top]),
        Part::Close,
    ]
}

/// `name: value; name: value`
fn declarations(text: &str) -> Names {
    text.split(';').filter_map(|line| line.split_once(':')).map(|(name, value)| (name.trim().to_string(), value.trim().to_string())).collect()
}

/// Cuts everything from `start` to `end` out of the text and gives the parts between them.
fn cut(text: &str, start: &str, end: &str) -> (String, Vec<String>) {
    let (mut kept, mut parts, mut rest) = (String::new(), Vec::new(), text);
    while let Some(place) = rest.find(start) {
        kept.push_str(&rest[..place]);
        let inside = &rest[place + start.len()..];
        let length = inside.find(end).unwrap_or(inside.len());
        parts.push(inside[..length].to_string());
        rest = inside.get(length + end.len()..).unwrap_or("");
    }
    kept.push_str(rest);
    (kept, parts)
}

/// The attributes of a tag: `name="value"`.
fn attributes(text: &str) -> Names {
    let (mut found, mut rest) = (Names::new(), text);
    while let Some((name, after)) = rest.split_once('=') {
        let after = after.trim_start();
        let Some(quote) = after.chars().next().filter(|sign| matches!(sign, '"' | '\'')) else { break };
        let Some((value, next)) = after[1..].split_once(quote) else { break };
        found.insert(name.trim().to_string(), value.to_string());
        rest = next;
    }
    found
}

fn color(text: &str) -> Option<u32> {
    let digits = text.strip_prefix('#')?;
    let value = u32::from_str_radix(digits, 16).ok()?;
    match digits.len() {
        6 => Some(value),
        3 => Some((value >> 8 & 15) * 0x11_0000 + (value >> 4 & 15) * 0x1100 + (value & 15) * 0x11),
        _ => None,
    }
}

impl Picture {
    pub fn read(text: &str) -> Result<Picture, String> {
        let (text, _) = cut(text, "<!--", "-->");
        let (text, styles) = cut(&text, "<style>", "</style>");
        let mut rules: Vec<(String, Names)> = Vec::new();
        for block in cut(&styles.join("\n"), "/*", "*/").0.split('}') {
            if let Some((selectors, body)) = block.split_once('{') {
                for selector in selectors.split(',').map(str::trim) {
                    if selector != ":root" && !selector.trim_start_matches(['.', '#']).chars().all(|sign| sign.is_alphanumeric() || matches!(sign, '-' | '_')) {
                        return Err(format!("style {selector}"));
                    }
                    rules.push((selector.to_string(), declarations(body)));
                }
            }
        }
        let variables = rules.iter().filter(|(selector, _)| selector == ":root").flat_map(|(_, body)| body.clone()).collect();
        let mut picture = Picture { left: 0.0, top: 0.0, size: 0.0, variables, shapes: Vec::new() };
        let first = State { style: Names::new(), matrix: [1.0, 0.0, 0.0, 1.0, 0.0, 0.0], opacity: 1.0, role: None, turns: false };
        // The open groups. `ignored` counts the open tags of a part that draws nothing.
        let (mut groups, mut ignored) = (vec![first], 0usize);
        for piece in text.split('<').skip(1) {
            let Some((tag, _)) = piece.split_once('>') else { return Err(format!("the tag <{piece}")) };
            if tag.starts_with(['?', '!']) {
                continue;
            }
            let (is_end, is_alone) = (tag.starts_with('/'), tag.ends_with('/'));
            let tag = tag.trim_matches('/');
            let (name, rest) = tag.split_once(char::is_whitespace).unwrap_or((tag, ""));
            if ignored > 0 || matches!(name, "title" | "desc" | "metadata" | "defs") || name.contains(':') {
                match (is_end, is_alone) {
                    (true, _) => ignored = ignored.saturating_sub(1),
                    (false, false) => ignored += 1,
                    _ => {}
                }
                continue;
            }
            if is_end {
                if matches!(name, "g" | "svg") && groups.len() > 1 {
                    groups.pop();
                }
                continue;
            }
            let given = attributes(rest);
            let state = Self::state(groups.last().expect("the first state stays"), name, &given, &rules)?;
            let value = |key: &str| given.get(key).map_or(Ok(0.0), |text| number(text));
            let parts = match name {
                "svg" => {
                    let view = numbers(given.get("viewBox").ok_or("no viewBox")?)?;
                    let [left, top, width, height] = view[..] else { return Err("viewBox".to_string()) };
                    if width <= 0.0 || width != height {
                        return Err("the viewBox is not a square".to_string());
                    }
                    (picture.left, picture.top, picture.size) = (left, top, width);
                    None
                }
                "g" => None,
                "path" => Some(path(given.get("d").map_or("", String::as_str))?),
                "rect" => {
                    let (across, down) = (value(if given.contains_key("rx") { "rx" } else { "ry" })?, value(if given.contains_key("ry") { "ry" } else { "rx" })?);
                    Some(round_box(value("x")?, value("y")?, value("width")?, value("height")?, across, down))
                }
                "circle" | "ellipse" => {
                    let (across, down) = if name == "circle" { (value("r")?, value("r")?) } else { (value("rx")?, value("ry")?) };
                    Some(round_box(value("cx")? - across, value("cy")? - down, 2.0 * across, 2.0 * down, across, down))
                }
                _ => return Err(format!("the element {name}")),
            };
            match parts {
                Some(parts) => {
                    if state.role.is_some() || state.style.get("display").map(String::as_str) != Some("none") {
                        picture.shapes.push((state, parts));
                    }
                }
                None if !is_alone => groups.push(state),
                None => {}
            }
        }
        if picture.size == 0.0 {
            return Err("no svg element".to_string());
        }
        // A wrong color shows here and not at the first drawing.
        for is_light in [false, true] {
            for active in 1..=8 {
                picture.paint(SvgLook { active, color: None, is_light }, 0.0, 0.0, 100.0)?;
            }
        }
        Ok(picture)
    }

    fn state(parent: &State, tag: &str, given: &Names, rules: &[(String, Names)]) -> Result<State, String> {
        let mut state = parent.clone();
        let mut own = given.clone();
        let (classes, id) = (given.get("class").map_or("", String::as_str), given.get("id").map_or("", String::as_str));
        // An id is stronger than a class, and a class is stronger than the name of the element.
        for sign in ["", ".", "#"] {
            for (selector, body) in rules {
                let is_hit = match sign {
                    "" => selector == tag,
                    "." => selector.strip_prefix('.').is_some_and(|name| classes.split_whitespace().any(|class| class == name)),
                    _ => selector.strip_prefix('#').is_some_and(|name| name == id),
                };
                if is_hit {
                    own.extend(body.clone());
                }
            }
        }
        own.extend(declarations(given.get("style").map_or("", String::as_str)));
        for name in INHERITED {
            if let Some(value) = own.get(name) {
                state.style.insert(name.to_string(), value.clone());
            }
        }
        if let Some(value) = own.get("opacity") {
            state.opacity *= number(value)?;
        }
        if let Some(value) = given.get("transform") {
            state.matrix = multiply(&state.matrix, &transform(value)?);
        }
        let workspace = |name: &str| id.strip_prefix(name).and_then(|place| place.parse::<u8>().ok()).filter(|place| (1..=8).contains(place));
        if let Some(role) = workspace("workspace-").map(|place| (false, place)).or(workspace("active-").map(|place| (true, place))) {
            state.role = Some(role);
        }
        state.turns |= id == "turn";
        Ok(state)
    }

    /// The value of a style: `var(--name)` is the variable, with the `-light` one on a light background.
    fn value(&self, state: &State, name: &str, default: &str, look: SvgLook) -> Result<String, String> {
        let text = state.style.get(name).map_or(default, String::as_str);
        let Some(variable) = text.strip_prefix("var(").and_then(|text| text.strip_suffix(')')).map(str::trim) else { return Ok(text.to_string()) };
        if let (DESK, Some(color)) = (variable, look.color) {
            return Ok(format!("#{color:06X}"));
        }
        let light = self.variables.get(&format!("{variable}-light")).filter(|_| look.is_light && look.color.is_none());
        light.or_else(|| self.variables.get(variable)).cloned().ok_or_else(|| format!("no variable {variable}"))
    }

    fn argb(&self, state: &State, name: &str, default: &str, look: SvgLook) -> Result<Option<u32>, String> {
        let text = self.value(state, name, default, look)?;
        if text == "none" {
            return Ok(None);
        }
        let opacity = number(&self.value(state, &format!("{name}-opacity"), "1", look)?)? * state.opacity;
        let rgb = color(&text).ok_or_else(|| format!("the color {text}"))?;
        Ok(Some(((opacity.clamp(0.0, 1.0) * 255.0).round() as u32) << 24 | rgb))
    }

    fn paint(&self, look: SvgLook, left: f64, top: f64, size: f64) -> Result<Vec<Painted>, String> {
        let scale = size / self.size;
        let place = [scale, 0.0, 0.0, scale, left - self.left * scale, top - self.top * scale];
        let turned = multiply(&place, &turn(f64::from(look.active.clamp(1, 8) - 1) * 45.0, self.left + self.size / 2.0, self.top + self.size / 2.0));
        let mut painted = Vec::new();
        for (state, parts) in self.shapes.iter().filter(|(state, _)| state.role.is_none_or(|(is_active, workspace)| is_active == (workspace == look.active))) {
            let matrix = multiply(if state.turns { &turned } else { &place }, &state.matrix);
            let point = |x: f64, y: f64| (matrix[0] * x + matrix[2] * y + matrix[4], matrix[1] * x + matrix[3] * y + matrix[5]);
            let parts = parts.iter().map(|part| match *part {
                Part::Move(x, y) => { let (x, y) = point(x, y); Part::Move(x, y) }
                Part::Line(x, y) => { let (x, y) = point(x, y); Part::Line(x, y) }
                Part::Curve([x1, y1, x2, y2, x, y]) => {
                    let ((x1, y1), (x2, y2), (x, y)) = (point(x1, y1), point(x2, y2), point(x, y));
                    Part::Curve([x1, y1, x2, y2, x, y])
                }
                Part::Close => Part::Close,
            }).collect();
            let thickness = number(&self.value(state, "stroke-width", "1", look)?)? * (matrix[0] * matrix[3] - matrix[1] * matrix[2]).abs().sqrt();
            let is_round = state.style.get("stroke-linecap").or(state.style.get("stroke-linejoin")).is_some_and(|value| value == "round");
            painted.push(Painted { parts, fill: self.argb(state, "fill", "#000000", look)?, stroke: self.argb(state, "stroke", "none", look)?.map(|color| (color, thickness)), is_round });
        }
        Ok(painted)
    }

    /// The shapes of the picture in a square of `size` pixels, the lowest one first.
    pub fn shapes(&self, look: SvgLook, left: f64, top: f64, size: f64) -> Vec<Painted> {
        self.paint(look, left, top, size).unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TRAY: &str = include_str!("../../../assets/workspace-tray-arrow.svg");
    const BUTTON: &str = include_str!("../../../assets/workspace-overview-button.svg");

    #[test]
    fn the_arrow_of_the_tray_turns_to_the_workspace_and_has_its_color() {
        let picture = Picture::read(TRAY).unwrap();
        let tip = |active: u8, look: SvgLook| match picture.shapes(SvgLook { active, ..look }, 0.0, 0.0, 16.0)[1].parts[1] {
            Part::Line(x, y) => ((x * 10.0).round() / 10.0, (y * 10.0).round() / 10.0),
            _ => panic!("the second part is the line to the tip"),
        };
        assert_eq!((tip(1, SvgLook::default()), tip(3, SvgLook::default()), tip(7, SvgLook::default())), ((8.0, 2.6), (13.4, 8.0), (2.6, 8.0)));
        assert_eq!(tip(4, SvgLook::default()), (11.8, 11.8));
        let colors = |look: SvgLook| picture.shapes(SvgLook { active: 1, ..look }, 0.0, 0.0, 16.0).iter().map(|shape| shape.stroke.unwrap().0).collect::<Vec<_>>();
        assert_eq!(colors(SvgLook { color: Some(0x2080DD), ..SvgLook::default() }), [0xA100_0000, 0xFF20_80DD]);
        assert_eq!(colors(SvgLook { color: Some(0x2080DD), is_light: true, ..SvgLook::default() }), [0xA100_0000, 0xFF20_80DD]);
        assert_eq!(colors(SvgLook::default()), [0xA100_0000, 0xFFFF_FFFF]);
        assert_eq!(colors(SvgLook { is_light: true, ..SvgLook::default() }), [0x8FFF_FFFF, 0xFF20_2020]);
    }

    #[test]
    fn the_overview_button_shows_the_active_workspace_as_a_tile() {
        let picture = Picture::read(BUTTON).unwrap();
        for active in 1..=8 {
            let shapes = picture.shapes(SvgLook { active, color: Some(0x2080DD), is_light: false }, 10.0, 20.0, 40.0);
            // The background, its rim, seven dots and the tile.
            assert_eq!(shapes.len(), 10);
            assert_eq!(shapes.iter().filter(|shape| shape.fill == Some(0xFF20_80DD)).count(), 1);
        }
        // Workspace 3 is at the right: its tile goes from x 59 to 89 of 100.
        let tile = picture.shapes(SvgLook { active: 3, color: Some(0x2080DD), is_light: false }, 0.0, 0.0, 100.0).into_iter().find(|shape| shape.fill == Some(0xFF20_80DD)).unwrap();
        assert_eq!((&tile.parts[1], &tile.parts[3]), (&Part::Line(80.9, 35.0), &Part::Line(89.0, 56.9)));
    }

    #[test]
    fn a_file_of_the_user_can_have_more_styles_and_an_error_has_its_name() {
        let picture = |body: &str| Picture::read(&format!("<?xml version=\"1.0\"?><svg viewBox='0 0 10 10'><style>.a, rect {{ fill: #F00 }} #b {{ fill: #00FF00 }}</style><defs><path d='X'/></defs>{body}</svg>"));
        let fills = |body: &str| picture(body).unwrap().shapes(SvgLook::default(), 0.0, 0.0, 10.0).iter().map(|shape| shape.fill).collect::<Vec<_>>();
        assert_eq!(fills("<rect width='1' height='1'/><circle class='a' id='b' r='1'/><g fill='#0000FF' opacity='.5'><path d='m1 1 2 0-1 1z'/></g><path display='none' d='M0 0'/><path style='fill:none' d='M0 0'/>"), [Some(0xFFFF_0000), Some(0xFF00_FF00), Some(0x8000_00FF), None]);
        assert_eq!(path("m1 1 2 0-1 1zl1 1").unwrap(), [Part::Move(1.0, 1.0), Part::Line(3.0, 1.0), Part::Line(2.0, 2.0), Part::Close, Part::Line(2.0, 2.0)]);
        for (body, error) in [("<text>a</text>", "the element text"), ("<path d='M0 0A1 1 0 0 0 1 1'/>", "path command A"), ("<path fill='red' d='M0 0'/>", "the color red"), ("<path fill='var(--x)' d='M0 0'/>", "no variable --x")] {
            assert_eq!(picture(body).unwrap_err(), error);
        }
    }
}
