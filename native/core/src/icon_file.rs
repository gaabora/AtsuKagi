//! The choice of a picture in the icon of a program file. A file has the same icon in some sizes; the list of them is a resource (`GRPICONDIR` of Windows).

/// One picture of an icon: its number in the file and its side in pixels.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IconChoice {
    pub number: u16,
    pub side: i32,
}

/// The smallest picture that is at least `wanted` pixels wide, else the largest one. Of two with the same size the one with more colors. None for a damaged list.
pub fn best_icon(directory: &[u8], wanted: i32) -> Option<IconChoice> {
    let word = |bytes: &[u8], at: usize| u16::from_le_bytes([bytes[at], bytes[at + 1]]);
    if directory.len() < 6 || word(directory, 2) != 1 {
        return None;
    }
    let count = usize::from(word(directory, 4));
    // An entry has 14 bytes: width, height, colors, one unused, planes, bits, the size of the picture and its number. The width 0 is 256.
    let entries = directory[6..].as_chunks::<14>().0.iter().take(count).map(|entry| {
        let side = if entry[0] == 0 { 256 } else { i32::from(entry[0]) };
        (IconChoice { number: word(entry, 12), side }, word(entry, 6))
    });
    entries.min_by_key(|(choice, bits)| (choice.side < wanted, if choice.side < wanted { -choice.side } else { choice.side }, std::cmp::Reverse(*bits))).map(|(choice, _)| choice)
}

/// The file of the logo without a background, from the names in the folder of an app of the Store. `logo` is the name in the manifest, for example `Square44x44Logo.png`; the real files have the size and more in their names: `Square44x44Logo.targetsize-48_altform-unplated.png`.
/// The size is chosen as in `best_icon`. None when the app has no such logo: the other ones are made for a tile, small and in the middle of a colored area.
pub fn best_logo<'a>(names: &'a [String], logo: &str, wanted: i32) -> Option<&'a str> {
    let logo = logo.to_ascii_lowercase();
    let (stem, kind) = logo.rsplit_once('.')?;
    let files = names.iter().filter_map(|name| {
        let lower = name.to_ascii_lowercase();
        let words = lower.strip_prefix(stem)?.strip_prefix('.')?.strip_suffix(kind)?.strip_suffix('.')?;
        let (mut side, mut is_plain) = (0, false);
        for word in words.split('_') {
            match word.split_once('-')? {
                ("targetsize", number) => side = number.parse::<i32>().ok()?,
                ("altform", "unplated") => is_plain = true,
                // A picture for high contrast, a light taskbar or one language.
                _ => return None,
            }
        }
        (is_plain && side > 0).then_some((name.as_str(), side))
    });
    files.min_by_key(|(_, side)| (*side < wanted, if *side < wanted { -side } else { *side })).map(|(name, _)| name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_logo_has_no_background_and_the_next_larger_size() {
        let names: Vec<String> = ["Logo.scale-200.png", "Logo.targetsize-256.png", "Logo.targetsize-24_altform-unplated.png", "Logo.targetsize-48_altform-unplated.png", "logo.altform-unplated_targetsize-96.PNG",
            "Logo.targetsize-64_altform-unplated_contrast-white.png", "Logo.targetsize-64_altform-lightunplated.png", "LogoWide.targetsize-64_altform-unplated.png", "Logo.targetsize-60_altform-unplated.jpg", "Logo.png"].map(String::from).to_vec();
        let best = |wanted: i32| best_logo(&names, "logo.png", wanted);
        assert_eq!((best(20), best(48), best(60), best(300)), (Some(names[2].as_str()), Some(names[3].as_str()), Some(names[4].as_str()), Some(names[4].as_str())));
        assert_eq!((best_logo(&names[..2], "Logo.png", 48), best_logo(&names, "Logo", 48), best_logo(&[], "Logo.png", 48)), (None, None, None));
    }

    fn directory(entries: &[(u8, u16, u16)]) -> Vec<u8> {
        let mut bytes = vec![0, 0, 1, 0, entries.len() as u8, 0];
        for (side, bits, number) in entries {
            bytes.extend([*side, *side, 0, 0, 1, 0]);
            bytes.extend(bits.to_le_bytes());
            bytes.extend([0; 4]);
            bytes.extend(number.to_le_bytes());
        }
        bytes
    }

    #[test]
    fn the_picture_is_the_next_larger_one_with_the_most_colors() {
        let icon = directory(&[(16, 32, 1), (48, 8, 2), (48, 32, 3), (0, 32, 4), (32, 32, 5)]);
        let side = |wanted: i32| best_icon(&icon, wanted).map(|choice| (choice.number, choice.side));
        assert_eq!((side(40), side(48), side(60), side(300), side(10)), (Some((3, 48)), Some((3, 48)), Some((4, 256)), Some((4, 256)), Some((1, 16))));
        let small = directory(&[(16, 32, 1), (32, 32, 2)]);
        assert_eq!(best_icon(&small, 60), Some(IconChoice { number: 2, side: 32 }));
        // A short or foreign list gives nothing and no panic.
        assert_eq!((best_icon(&[], 48), best_icon(&directory(&[]), 48), best_icon(&icon[..15], 48), best_icon(&[0, 0, 2, 0, 1, 0], 48)), (None, None, None, None));
    }
}