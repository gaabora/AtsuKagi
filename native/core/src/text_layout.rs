//! Repairs text that the user typed in the wrong keyboard layout, for any layouts: the same keys give the signs of another layout.
//! The backend tells which signs the keys of a layout give (`LayoutControl::signs`). Nothing here has a list of languages.

/// The signs of one layout.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct KeySigns {
    /// The language identifier of Windows, for example 0x0409.
    pub language: u16,
    /// One entry for each key: its sign alone and with Shift. All layouts have the same keys in the same order.
    pub keys: Vec<[Option<char>; 2]>,
}

impl KeySigns {
    /// The key of a sign and if it needs Shift. When two keys have the sign, the first one counts.
    fn place(&self, sign: char) -> Option<(usize, usize)> {
        (0..self.keys.len()).flat_map(|key| [(key, 0), (key, 1)]).find(|(key, shift)| self.keys[*key][*shift] == Some(sign))
    }

    fn has(&self, sign: char) -> bool {
        self.place(sign).is_some()
    }

    /// The sign on the same key of the other layout. A sign that one of the layouts does not have stays.
    fn convert(&self, sign: char, other: &KeySigns) -> char {
        self.place(sign).and_then(|(key, shift)| other.keys.get(key)?[shift]).unwrap_or(sign)
    }
}

/// The new text and the language of its last part. Where a sign is only in the layout `to`, the text goes the other way from this sign on, because it has parts of both layouts.
fn convert(text: &str, from: &KeySigns, to: &KeySigns) -> (String, u16) {
    let (mut old, mut new) = (from, to);
    let new_text = text.chars().map(|sign| {
        if !old.has(sign) && new.has(sign) {
            std::mem::swap(&mut old, &mut new);
        }
        old.convert(sign, new)
    }).collect();
    (new_text, new.language)
}

/// The layout that the text was typed in. Each sign leaves only the layouts that have it; a sign that none of them has changes nothing.
/// When more than one layout is left, the text does not tell its layout: then it is the layout that the user has now, or the first one if only some of the layouts are out.
fn layout_of<'a>(text: &str, layouts: &'a [KeySigns], current: Option<u16>) -> Option<&'a KeySigns> {
    let mut left: Vec<&KeySigns> = layouts.iter().collect();
    for sign in text.chars() {
        let with_sign: Vec<&KeySigns> = left.iter().copied().filter(|layout| layout.has(sign)).collect();
        if !with_sign.is_empty() {
            left = with_sign;
        }
    }
    let is_current = left.iter().copied().find(|layout| Some(layout.language) == current);
    is_current.or_else(|| left.first().copied().filter(|_| left.len() < layouts.len()))
}

/// The text as the same keys give it in another layout, and the language to type on in. With more than two layouts it is the layout that changes the most signs, and at the same number the next one after the old layout in the order of the user.
/// None: the text does not tell its layout, or no layout changes it.
pub fn repair(text: &str, layouts: &[KeySigns], current: Option<u16>) -> Option<(String, u16)> {
    let old = layout_of(text, layouts, current)?;
    let place = layouts.iter().position(|layout| layout.language == old.language)?;
    let mut best: Option<(usize, String, u16)> = None;
    for new in layouts[place + 1..].iter().chain(&layouts[..place]) {
        let (new_text, language) = convert(text, old, new);
        let changed = text.chars().zip(new_text.chars()).filter(|(before, after)| before != after).count();
        if changed > best.as_ref().map_or(0, |(most, ..)| *most) {
            best = Some((changed, new_text, language));
        }
    }
    best.map(|(_, new_text, language)| (new_text, language))
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A part of the keys: the digits 2, 7 and 0, the letters, the signs beside them.
    fn layout(language: u16, plain: &str, shifted: &str) -> KeySigns {
        assert_eq!(plain.chars().count(), shifted.chars().count());
        let sign = |sign: char| (sign != '\u{fffd}').then_some(sign);
        KeySigns { language, keys: plain.chars().zip(shifted.chars()).map(|(plain, shifted)| [sign(plain), sign(shifted)]).collect() }
    }

    pub(crate) fn english() -> KeySigns {
        layout(0x0409, "`270-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./", "~@&)_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?")
    }

    pub(crate) fn russian() -> KeySigns {
        layout(0x0419, "ё270-=йцукенгшщзхъ\\фывапролджэячсмитьбю.", "Ё\"?)_+ЙЦУКЕНГШЩЗХЪ/ФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,")
    }

    pub(crate) fn german() -> KeySigns {
        layout(0x0407, "^270ß´qwertzuiopü+#asdfghjklöäyxcvbnm,.-", "°\"/=?`QWERTZUIOPÜ*'ASDFGHJKLÖÄYXCVBNM;:_")
    }

    fn ukrainian() -> KeySigns {
        layout(0x0422, "'270-=йцукенгшщзхї\\фівапролджєячсмитьбю.", "ʼ\"?)_+ЙЦУКЕНГШЩЗХЇ/ФІВАПРОЛДЖЄЯЧСМИТЬБЮ,")
    }

    fn repaired(text: &str, layouts: &[KeySigns], current: u16) -> Option<(String, u16)> {
        repair(text, layouts, Some(current))
    }

    #[test]
    fn two_layouts_change_into_each_other() {
        let pair = [english(), russian()];
        assert_eq!(repair("ghbdtn", &pair, None), Some(("привет".to_string(), 0x0419)));
        assert_eq!(repair("руддщ цщкдв", &pair, None), Some(("hello world".to_string(), 0x0409)));
        assert_eq!(repair("Ghbdtn? rfr ltkf&", &pair, None), Some(("Привет, как дела?".to_string(), 0x0419)));
        assert_eq!(repair("z ,eле", &pair, None), Some(("я буkt".to_string(), 0x0409)), "a text of both layouts");
        assert_eq!((repair("123 456", &pair, None), repair("", &pair, None)), (None, None));
        // Both layouts have the comma. Only the layout that the user has now tells what it was.
        assert_eq!((repair(",", &pair, None), repaired(",", &pair, 0x0409), repaired(",", &pair, 0x0419)), (None, Some(("б".to_string(), 0x0419)), Some(("?".to_string(), 0x0409))));
    }

    #[test]
    fn layouts_with_the_same_letters_need_the_current_layout() {
        let pair = [english(), german()];
        assert_eq!(repaired("yes, maybe", &pair, 0x0409), Some(("zes, mazbe".to_string(), 0x0407)));
        assert_eq!(repaired("zes, mazbe", &pair, 0x0407), Some(("yes, maybe".to_string(), 0x0409)));
        assert_eq!(repaired("sch;n", &pair, 0x0409), Some(("schön".to_string(), 0x0407)));
        // The letter tells the layout, whatever the user has now.
        assert_eq!(repaired("schön", &pair, 0x0409), Some(("sch;n".to_string(), 0x0409)));
        assert_eq!((repair("yes", &pair, None), repaired("ad", &pair, 0x0409)), (None, None));
    }

    #[test]
    fn of_many_layouts_the_one_that_changes_the_most_wins() {
        let all = [english(), german(), russian(), ukrainian()];
        assert_eq!(repaired("ghbdtn", &all, 0x0409), Some(("привет".to_string(), 0x0419)), "German gives the same letters");
        assert_eq!(repaired("руддщ", &all, 0x0419), Some(("hello".to_string(), 0x0409)));
        // The letter ї is only in the Ukrainian layout, the letter ы only in the Russian one.
        assert_eq!(repaired("ї", &all, 0x0419), Some(("]".to_string(), 0x0409)));
        assert_eq!(repaired("ьн вщп", &all[1..], 0x0419), Some(("mz dog".to_string(), 0x0407)));
    }

    #[test]
    fn a_key_without_a_sign_leaves_the_text() {
        let (mut left, right) = (english(), russian());
        left.keys[6] = [None, None];
        assert_eq!(repair("йц", &[left, right], None), Some(("йw".to_string(), 0x0409)));
    }
}
