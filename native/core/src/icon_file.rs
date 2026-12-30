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

#[cfg(test)]
mod tests {
    use super::*;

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