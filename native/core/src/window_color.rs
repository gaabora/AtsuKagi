//! The color of a window: the main color of the icon of its program, or a color that the user gave to the program.
//! The stash handles use it. It follows `WindowColors` in `lib/WindowLook.ahk` of the AutoHotkey version and reads the same file `window-colors.ini`.

use std::collections::HashMap;

/// The color of an icon that has no pixels.
pub const NO_ICON: u32 = 0x6B8AFD;

/// The colors that the user gave to programs: the process name in lower case, and 0xRRGGBB.
/// A line of the file is `program=RRGGBB`, or `program=RRGGBB picked` for a color picked from the window. Other lines are skipped.
/// The AutoHotkey version writes a byte order mark before the first line. It is not a part of the first name.
pub fn parse_rules(text: &str) -> HashMap<String, u32> {
    let mut rules = HashMap::new();
    for line in text.trim_start_matches('\u{FEFF}').lines() {
        let Some((program, value)) = line.trim_end_matches('\r').split_once('=') else { continue };
        let color = value.strip_suffix(" picked").unwrap_or(value);
        if program.is_empty() || color.len() != 6 {
            continue;
        }
        if let Ok(color) = u32::from_str_radix(color, 16) {
            rules.insert(program.to_string(), color);
        }
    }
    rules
}

/// The text of the file after the user gave a program a color, or took its color away (None: the color comes from the icon again).
/// The lines of other programs stay as they are. `program` is the process name in lower case.
pub fn save_rule(text: &str, program: &str, color: Option<u32>) -> String {
    save_rule_from(text, program, color, false)
}

/// As `save_rule`. `is_picked`: the user picked the color from the picture of the window; the line then ends with ` picked`, as the AutoHotkey version writes it.
pub fn save_rule_from(text: &str, program: &str, color: Option<u32>, is_picked: bool) -> String {
    let mut lines: Vec<String> = text.trim_start_matches('\u{FEFF}').lines().map(|line| line.trim_end_matches('\r')).filter(|line| !line.is_empty() && line.split_once('=').is_none_or(|(name, _)| name != program)).map(str::to_string).collect();
    if let Some(color) = color {
        lines.push(format!("{program}={:06X}{}", color & 0xFF_FFFF, if is_picked { " picked" } else { "" }));
    }
    lines.iter().map(|line| format!("{line}\n")).collect()
}

fn hue_of(red: f64, green: f64, blue: f64, high: f64, low: f64) -> f64 {
    if high == low {
        return 0.0;
    }
    let sixth = if high == red {
        (green - blue) / (high - low)
    } else if high == green {
        2.0 + (blue - red) / (high - low)
    } else {
        4.0 + (red - green) / (high - low)
    };
    let hue = sixth * 60.0;
    if hue < 0.0 {
        hue + 360.0
    } else {
        hue.min(359.9)
    }
}

/// The strongest channel gets a brightness between 110 and 230, so the color shows on dark and on light.
fn fit(red: f64, green: f64, blue: f64) -> u32 {
    let high = red.max(green).max(blue).max(1.0);
    let scale = if high < 110.0 {
        110.0 / high
    } else if high > 230.0 {
        230.0 / high
    } else {
        1.0
    };
    let channel = |value: f64| (value * scale).min(255.0).round() as u32;
    channel(red) << 16 | channel(green) << 8 | channel(blue)
}

/// The main color of an icon: the hue that most strong pixels share, as their mean. A grey icon gives its mean grey.
/// `pixels` has red, green, blue and alpha for each pixel.
pub fn from_icon(pixels: &[u8]) -> u32 {
    if pixels.len() < 4 {
        return NO_ICON;
    }
    let (mut bins, mut greys) = ([[0.0f64; 4]; 24], [0.0f64; 4]);
    for pixel in pixels.chunks(4).filter(|pixel| pixel.len() == 4 && pixel[3] >= 128) {
        let (red, green, blue) = (f64::from(pixel[0]), f64::from(pixel[1]), f64::from(pixel[2]));
        let (high, low) = (red.max(green).max(blue), red.min(green).min(blue));
        let saturation = if high > 0.0 { (high - low) / high } else { 0.0 };
        if saturation < 0.25 || high < 50.0 {
            greys = [greys[0] + red, greys[1] + green, greys[2] + blue, greys[3] + 1.0];
            continue;
        }
        let (bin, weight) = (&mut bins[(hue_of(red, green, blue, high, low) / 15.0) as usize], saturation * high / 255.0);
        *bin = [bin[0] + red * weight, bin[1] + green * weight, bin[2] + blue * weight, bin[3] + weight];
    }
    let best = bins.iter().fold(bins[0], |best, bin| if bin[3] > best[3] { *bin } else { best });
    if best[3] > 0.5 {
        fit(best[0] / best[3], best[1] / best[3], best[2] / best[3])
    } else if greys[3] > 0.0 {
        fit(greys[0] / greys[3], greys[1] / greys[3], greys[2] / greys[3])
    } else {
        0x808080
    }
}

/// A color between two colors: `amount` 0 is the first one and 1 is the second one.
pub fn mix(color: u32, other: u32, amount: f64) -> u32 {
    [16, 8, 0].iter().fold(0, |mixed, shift| mixed | ((f64::from((color >> shift) & 0xFF) * (1.0 - amount) + f64::from((other >> shift) & 0xFF) * amount).round() as u32) << shift)
}

/// From 0 for black to 255 for white, as the eye sees it.
pub fn brightness(color: u32) -> u32 {
    (((color >> 16) & 0xFF) * 299 + ((color >> 8) & 0xFF) * 587 + (color & 0xFF) * 114) / 1000
}

/// A color of the config file: `RRGGBB`, also with `0x` or `#` in front. None for other text.
pub fn parse_color(text: &str) -> Option<u32> {
    let digits = text.trim().trim_start_matches("0x").trim_start_matches("0X").trim_start_matches('#');
    (digits.len() == 6).then(|| u32::from_str_radix(digits, 16).ok()).flatten()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_color_of_a_program_leaves_the_other_lines() {
        let text = "code.exe=112233 picked\r\nfar.exe=AABBCC\r\n";
        assert_eq!(save_rule(text, "far.exe", Some(0x0102_0304)), "code.exe=112233 picked\nfar.exe=020304\n");
        assert_eq!(save_rule(text, "code.exe", None), "far.exe=AABBCC\n");
        assert_eq!(save_rule("", "a.exe", Some(0xFF)), "a.exe=0000FF\n");
        // The byte order mark of the AutoHotkey version does not hide the first program.
        let marked = "\u{FEFF}code.exe=112233\n";
        assert_eq!(parse_rules(marked).get("code.exe"), Some(&0x112233));
        assert_eq!(save_rule(marked, "code.exe", Some(0x445566)), "code.exe=445566\n");
        assert_eq!(parse_rules(&save_rule(text, "new.exe", Some(0x123456))).len(), 3);
    }

    #[test]
    fn the_file_gives_the_colors_of_programs() {
        let rules = parse_rules("code.exe=3399FF\r\nchrome.exe=FF0000 picked\nbad line\nshort=FFF\n=112233\n");
        assert_eq!(rules.len(), 2);
        assert_eq!((rules["code.exe"], rules["chrome.exe"]), (0x3399FF, 0xFF0000));
    }

    #[test]
    fn an_icon_gives_its_main_color() {
        // Mostly a strong blue, some red, a white rim and clear corners.
        let mut pixels = Vec::new();
        for place in 0..100 {
            pixels.extend(match place {
                0..=59 => [20, 60, 200, 255],
                60..=74 => [220, 30, 30, 255],
                75..=89 => [255, 255, 255, 255],
                _ => [0, 255, 0, 0],
            });
        }
        assert_eq!(from_icon(&pixels), 0x143CC8);
        // A dark grey icon becomes a grey that shows; a too light color gets darker.
        assert_eq!(from_icon(&[30, 30, 30, 255].repeat(10)), 0x6E6E6E);
        assert_eq!(from_icon(&[255, 80, 80, 255].repeat(10)), 0xE64848);
        assert_eq!((from_icon(&[]), from_icon(&[0, 0, 0, 0])), (NO_ICON, 0x808080));
    }

    #[test]
    fn colors_mix_and_have_a_brightness() {
        assert_eq!(mix(0x000000, 0xFFFFFF, 0.3), 0x4D4D4D);
        assert_eq!((brightness(0xFFFFFF), brightness(0x000000), brightness(0xFF0000)), (255, 0, 76));
        assert_eq!((parse_color("0xED3DF8"), parse_color("#202020"), parse_color("FF2D55 "), parse_color("red")), (Some(0xED3DF8), Some(0x202020), Some(0xFF2D55), None));
    }
}
