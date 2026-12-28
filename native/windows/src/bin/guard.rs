//! `haribol-guard`: brings the hidden windows back when Haribol ends by force. Haribol starts it in the live mode, and it ends together with Haribol. It has no window and no hotkeys (`windows/src/guard.rs`).

#![windows_subsystem = "windows"]

fn main() {
    if haribol_windows::guard::run().is_err() {
        std::process::exit(1);
    }
}
