//! The setting `[GENERAL] Motion`: `auto` (the default) follows the animation setting of Windows, `on` and `off` do not.
//! Without motion a window of the program shows a change at once: no slide, no fade, no zoom. A delay is not motion and stays.

use std::sync::atomic::{AtomicU8, Ordering};

const AUTO: u8 = 0;
const ON: u8 = 1;
const OFF: u8 = 2;
const SPI_GETCLIENTAREAANIMATION: u32 = 0x1042;

static MODE: AtomicU8 = AtomicU8::new(AUTO);

#[link(name = "user32")]
unsafe extern "system" {
    fn SystemParametersInfoW(action: u32, number: u32, value: *mut core::ffi::c_void, flags: u32) -> i32;
}

/// The mode of a text of the setting. A missing or unknown text is `auto`.
fn mode_of(text: &str) -> u8 {
    match text.trim().to_ascii_lowercase().as_str() {
        "on" => ON,
        "off" => OFF,
        _ => AUTO,
    }
}

/// The program puts the text of the setting here at the start and when the config file changes.
pub fn configure(text: &str) {
    MODE.store(mode_of(text), Ordering::Relaxed);
}

/// False when Windows has "Animate controls and elements inside windows" off. True when Windows does not answer.
fn has_system_motion() -> bool {
    let mut is_on = 1i32;
    let is_read = unsafe { SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, (&raw mut is_on).cast(), 0) } != 0;
    !is_read || is_on != 0
}

/// True when the windows of the program show a change at once.
pub fn is_still() -> bool {
    match MODE.load(Ordering::Relaxed) {
        ON => false,
        OFF => true,
        _ => !has_system_motion(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_text_of_the_setting_gives_the_mode() {
        assert_eq!((mode_of(" Off "), mode_of("ON"), mode_of("auto"), mode_of(""), mode_of("slow")), (OFF, ON, AUTO, AUTO, AUTO));
    }
}
