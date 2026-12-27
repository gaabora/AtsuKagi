//! The dialog of `ShowResizeWindowDialog`: the width and the height of a window as numbers, the buttons Apply, OK and Revert, and keys that resize and move while the dialog has the focus.
//! It runs on its own thread, so the wait for a slow window stops only the dialog. The rules of the keys are in `haribol_core::resize_dialog`.

use crate::api::*;
use crate::input_api::GetAsyncKeyState;
use crate::paint_api::{DeleteObject, GetDC, ReleaseDC, SelectObject};
use crate::window_api::*;
use haribol_core::resize_dialog::{Change, HeldKeys, ResizeSettings, LARGEST_SIZE, LEAST_SIZE};
use haribol_core::{Rect, WindowId};
use std::cell::RefCell;
use std::sync::atomic::{AtomicIsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

const WM_DESTROY: u32 = 0x0002;
const WM_SETFONT: u32 = 0x0030;
const WM_KEYDOWN: u32 = 0x0100;
const WM_KEYUP: u32 = 0x0101;
const WM_SYSKEYDOWN: u32 = 0x0104;
const WM_SYSKEYUP: u32 = 0x0105;
const WM_COMMAND: u32 = 0x0111;
const WM_VSCROLL: u32 = 0x0115;
const VK_MENU: usize = 0x12;
const WS_CAPTION_AND_MENU: u32 = 0x00C8_0000;
const WS_CHILD_VISIBLE: u32 = 0x5000_0000;
const WS_TABSTOP: u32 = 0x0001_0000;
const WS_EX_TOPMOST: u32 = 0x8;
const WS_EX_CLIENTEDGE: u32 = 0x200;
/// Digits only, at the right.
const NUMBER_FIELD: u32 = 0x2002;
const DEFAULT_BUTTON: u32 = 1;
/// The arrows write the number into the field, sit at its right end, take the arrow keys and use no sign between the thousands.
const ARROWS: u32 = 0x2 | 0x4 | 0x20 | 0x80;
const UDM_SETBUDDY: u32 = 0x469;
const UDM_SETRANGE32: u32 = 0x46F;
const UDM_SETPOS32: u32 = 0x471;
const COLOR_3DFACE: isize = 15;
const LOGPIXELSX: i32 = 88;
const SW_MINIMIZE: i32 = 6;
const SW_SHOW: i32 = 5;
/// Enter sends 1 and Esc sends 2, so these are the numbers of Apply and Revert.
const APPLY: usize = 1;
const REVERT: usize = 2;
const OK: usize = 3;
const WIDTH_FIELD: usize = 10;
const HEIGHT_FIELD: usize = 11;
const TITLE: &str = "Window size: ";
/// The dialog is opening and has no window yet.
const OPENING: isize = -1;

#[repr(C)]
struct WindowClass {
    size: u32,
    style: u32,
    procedure: unsafe extern "system" fn(Hwnd, u32, usize, isize) -> isize,
    class_extra: i32,
    window_extra: i32,
    instance: isize,
    icon: isize,
    cursor: isize,
    background: isize,
    menu_name: *const u16,
    class_name: *const u16,
    small_icon: isize,
}

#[link(name = "user32")]
extern "system" {
    fn RegisterClassExW(class: *const WindowClass) -> u16;
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn LoadCursorW(instance: isize, name: usize) -> isize;
    fn AdjustWindowRectEx(rect: *mut NativeRect, style: u32, has_menu: i32, ex_style: u32) -> i32;
    fn TranslateMessage(message: *const Message) -> i32;
    fn IsDialogMessageW(dialog: Hwnd, message: *const Message) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn ShowWindow(hwnd: Hwnd, command: i32) -> i32;
    fn SetFocus(hwnd: Hwnd) -> Hwnd;
    fn SendMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn GetDlgItem(dialog: Hwnd, id: i32) -> Hwnd;
    fn GetDlgItemInt(dialog: Hwnd, id: i32, is_right: *mut i32, is_signed: i32) -> u32;
    fn SetDlgItemInt(dialog: Hwnd, id: i32, value: u32, is_signed: i32) -> i32;
}

#[link(name = "gdi32")]
extern "system" {
    fn CreateFontW(height: i32, width: i32, escapement: i32, orientation: i32, weight: i32, italic: u32, underline: u32, strike: u32, charset: u32, precision: u32, clip: u32, quality: u32, family: u32, face: *const u16) -> isize;
    fn GetDeviceCaps(context: isize, index: i32) -> i32;
    fn GetTextExtentPoint32W(context: isize, text: *const u16, length: i32, size: *mut Point) -> i32;
}

#[link(name = "comctl32")]
extern "system" {
    fn InitCommonControls();
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum OldState {
    Normal,
    Maximized,
    Minimized,
}

/// The dialog of this thread.
struct Open {
    target: Hwnd,
    frame: Rect,
    state: OldState,
}

thread_local! {
    static OPEN: RefCell<Option<Open>> = const { RefCell::new(None) };
}

fn frame_of(hwnd: Hwnd) -> Option<Rect> {
    let mut rect = NativeRect::default();
    (unsafe { GetWindowRect(hwnd, &mut rect) } != 0).then(|| Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top })
}

/// Waits until the window has its new frame, so the next step starts from it. A window that does not answer is not waited for.
fn set_frame(hwnd: Hwnd, frame: &Rect, flags: u32) {
    let hung = if unsafe { IsHungAppWindow(hwnd) } != 0 { SWP_ASYNCWINDOWPOS } else { 0 };
    unsafe { SetWindowPos(hwnd, 0, frame.left, frame.top, frame.width, frame.height, SWP_NOZORDER | SWP_NOACTIVATE | hung | flags) };
}

fn apply(dialog: Hwnd, target: Hwnd) {
    let number = |id: usize| unsafe { GetDlgItemInt(dialog, id as i32, std::ptr::null_mut(), 0) }.min(LARGEST_SIZE as u32) as i32;
    let (width, height) = (number(WIDTH_FIELD).max(LEAST_SIZE), number(HEIGHT_FIELD).max(LEAST_SIZE));
    set_frame(target, &Rect { left: 0, top: 0, width, height }, SWP_NOMOVE);
}

fn revert(target: Hwnd, frame: &Rect, state: OldState) {
    if unsafe { IsWindow(target) } == 0 {
        return;
    }
    set_frame(target, frame, 0);
    match state {
        OldState::Normal => {}
        OldState::Maximized => _ = unsafe { ShowWindowAsync(target, SW_MAXIMIZE) },
        OldState::Minimized => _ = unsafe { ShowWindowAsync(target, SW_MINIMIZE) },
    }
}

/// One step of the keys.
fn change(dialog: Hwnd, target: Hwnd, change: Change) {
    let Some(frame) = frame_of(target) else { return };
    match change {
        Change::Move(across, along) => set_frame(target, &Rect { left: frame.left + across, top: frame.top + along, ..frame }, SWP_NOSIZE),
        Change::Resize(across, along) => {
            let (width, height) = ((frame.width + across).max(LEAST_SIZE), (frame.height + along).max(LEAST_SIZE));
            set_frame(target, &Rect { width, height, ..frame }, SWP_NOMOVE);
            unsafe {
                SetDlgItemInt(dialog, WIDTH_FIELD as i32, width as u32, 0);
                SetDlgItemInt(dialog, HEIGHT_FIELD as i32, height as u32, 0);
            }
        }
    }
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    // The state is not borrowed while a window changes: that can bring the next message here.
    let state = || OPEN.with_borrow(|open| open.as_ref().map(|open| (open.target, open.frame, open.state)));
    match message {
        WM_COMMAND if wparam >> 16 == 0 => {
            if let Some((target, frame, old)) = state() {
                match wparam & 0xFFFF {
                    APPLY => apply(hwnd, target),
                    OK => {
                        apply(hwnd, target);
                        DestroyWindow(hwnd);
                    }
                    REVERT => {
                        revert(target, &frame, old);
                        DestroyWindow(hwnd);
                    }
                    _ => {}
                }
            }
            0
        }
        // A click on the arrows of a field.
        WM_VSCROLL => {
            if let Some((target, _, _)) = state() {
                apply(hwnd, target);
            }
            0
        }
        WM_CLOSE => {
            DestroyWindow(hwnd);
            0
        }
        WM_DESTROY => {
            OPEN.set(None);
            0
        }
        _ => DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

/// The key code of a name of `ResizeSettings::keys`.
fn code_of(name: &str) -> usize {
    match name {
        "Left" => 0x25,
        "Up" => 0x26,
        "Right" => 0x27,
        "Down" => 0x28,
        letter => usize::from(letter.as_bytes()[0]),
    }
}

fn is_held(name: &str) -> bool {
    let is_down = |code: i32| unsafe { GetAsyncKeyState(code) } < 0;
    match name.to_ascii_lowercase().as_str() {
        "alt" => is_down(0x12),
        "ctrl" => is_down(0x11),
        "shift" => is_down(0x10),
        "win" => is_down(0x5B) || is_down(0x5C),
        _ => false,
    }
}

/// Makes the window of the dialog with its fields. Returns it and its font.
unsafe fn build(settings: &ResizeSettings, title: &str, frame: &Rect) -> (Hwnd, isize) {
    InitCommonControls();
    let class_name = wide("HaribolResizeDialog");
    let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: LoadCursorW(0, 32512), background: COLOR_3DFACE + 1, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
    // The second dialog finds the class registered; that is no error.
    RegisterClassExW(&class);
    let help = wide(&settings.help());
    let context = GetDC(0);
    let dpi = GetDeviceCaps(context, LOGPIXELSX);
    let scaled = |value: i32| value * dpi / 96;
    let font = CreateFontW(-(9 * dpi / 72), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
    let mut text_size = Point::default();
    let before = SelectObject(context, font);
    GetTextExtentPoint32W(context, help.as_ptr(), help.len() as i32 - 1, &mut text_size);
    SelectObject(context, before);
    ReleaseDC(0, context);

    let (margin, gap, row, field, button) = (scaled(10), scaled(8), scaled(25), scaled(66), scaled(75));
    let width = (2 * margin + 2 * field + 3 * button + 4 * gap).max(2 * margin + text_size.x);
    let height = 2 * margin + row + scaled(10) + text_size.y;
    let (style, ex_style) = (WS_CAPTION_AND_MENU, WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
    let mut outer = NativeRect { left: 0, top: 0, right: width, bottom: height };
    AdjustWindowRectEx(&mut outer, style, 0, ex_style);
    let (outer_width, outer_height) = (outer.right - outer.left, outer.bottom - outer.top);
    let dialog = CreateWindowExW(ex_style, class_name.as_ptr(), wide(title).as_ptr(), style, (GetSystemMetrics(0) - outer_width) / 2, (GetSystemMetrics(1) - outer_height) / 2, outer_width, outer_height, 0, 0, 0, std::ptr::null());
    if dialog == 0 {
        return (0, font);
    }
    let child = |class: &str, text: &[u16], style: u32, ex_style: u32, (left, top, width, height): (i32, i32, i32, i32), id: usize| {
        let hwnd = CreateWindowExW(ex_style, wide(class).as_ptr(), text.as_ptr(), WS_CHILD_VISIBLE | style, left, top, width, height, dialog, id as isize, 0, std::ptr::null());
        SendMessageW(hwnd, WM_SETFONT, font as usize, 1);
        hwnd
    };
    let mut left = margin;
    for (id, value) in [(WIDTH_FIELD, frame.width), (HEIGHT_FIELD, frame.height)] {
        let edit = child("EDIT", &wide(""), NUMBER_FIELD | WS_TABSTOP, WS_EX_CLIENTEDGE, (left, margin, field, row), id);
        let arrows = child("msctls_updown32", &wide(""), ARROWS, 0, (0, 0, 0, 0), 0);
        SendMessageW(arrows, UDM_SETBUDDY, edit as usize, 0);
        SendMessageW(arrows, UDM_SETRANGE32, LEAST_SIZE as usize, LARGEST_SIZE as isize);
        SendMessageW(arrows, UDM_SETPOS32, 0, value as isize);
        left += field + gap;
    }
    for (text, id) in [("Apply", APPLY), ("OK", OK), ("Revert", REVERT)] {
        child("BUTTON", &wide(text), WS_TABSTOP | if id == APPLY { DEFAULT_BUTTON } else { 0 }, 0, (left, margin, button, row), id);
        left += button + gap;
    }
    child("STATIC", &help, 0, 0, (margin, margin + row + scaled(10), width - 2 * margin, text_size.y), 0);
    (dialog, font)
}

/// Shows the dialog and stays until it closes.
unsafe fn run(target: Hwnd, settings: &ResizeSettings, shown: &AtomicIsize, takes_focus: bool) {
    let state = if IsIconic(target) != 0 { OldState::Minimized } else if IsZoomed(target) != 0 { OldState::Maximized } else { OldState::Normal };
    if state != OldState::Normal {
        ShowWindowAsync(target, SW_RESTORE);
        let started = Instant::now();
        while (IsIconic(target) != 0 || IsZoomed(target) != 0) && started.elapsed() < Duration::from_millis(1000) {
            std::thread::sleep(Duration::from_millis(10));
        }
    }
    let Some(frame) = frame_of(target) else { return };
    let program = haribol_core::window_patterns::WindowReader::program(&crate::workspace_windows::WindowsReader, target as WindowId);
    let (dialog, font) = build(settings, &format!("{TITLE}{program}"), &frame);
    if dialog != 0 {
        OPEN.set(Some(Open { target, frame, state }));
        shown.store(dialog, Ordering::Relaxed);
        ShowWindow(dialog, if takes_focus { SW_SHOW } else { SW_SHOWNOACTIVATE });
        if takes_focus {
            SetForegroundWindow(dialog);
            SetFocus(GetDlgItem(dialog, WIDTH_FIELD as i32));
        }
        let (codes, started, mut keys) = (settings.keys().map(code_of), Instant::now(), HeldKeys::default());
        let mut message = Message::default();
        while OPEN.with_borrow(Option::is_some) {
            let now = || started.elapsed().as_millis() as u64;
            MsgWaitForMultipleObjects(0, std::ptr::null(), 0, keys.wait(now()).map_or(u32::MAX, |wait| wait as u32), QS_ALLINPUT);
            let mut is_step = false;
            while OPEN.with_borrow(Option::is_some) && PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                let is_down = matches!(message.message, WM_KEYDOWN | WM_SYSKEYDOWN);
                if is_down || matches!(message.message, WM_KEYUP | WM_SYSKEYUP) {
                    if let Some(place) = codes.iter().position(|code| *code == message.wparam) {
                        is_step |= keys.on_key(place, is_down, now(), settings);
                        continue;
                    }
                    // A release of Alt alone would open the menu of the title bar.
                    if message.message == WM_SYSKEYUP && message.wparam == VK_MENU {
                        continue;
                    }
                }
                if IsDialogMessageW(dialog, &message) == 0 {
                    TranslateMessage(&message);
                    DispatchMessageW(&message);
                }
            }
            // Without the focus the release of a key goes to another window.
            for (place, code) in codes.iter().enumerate() {
                if keys.pressed[place] && GetAsyncKeyState(*code as i32) >= 0 {
                    keys.on_key(place, false, now(), settings);
                }
            }
            if is_step || keys.is_due(now(), settings) {
                if let Some(step) = settings.change(keys.pressed, is_held) {
                    change(dialog, target, step);
                }
            }
        }
    }
    DeleteObject(font);
}

/// The one dialog of the program.
#[derive(Clone, Default)]
pub struct ResizeDialog {
    shown: Arc<AtomicIsize>,
    /// For the self test: the dialog shows and leaves the focus where it is.
    leaves_focus: bool,
}

impl ResizeDialog {
    /// A dialog for the self test.
    pub fn without_focus() -> ResizeDialog {
        ResizeDialog { leaves_focus: true, ..ResizeDialog::default() }
    }

    /// Opens the dialog for this window, or closes the open dialog. False: there was nothing to do.
    pub fn toggle(&self, target: Option<WindowId>, settings: ResizeSettings) -> bool {
        match (self.shown.load(Ordering::Relaxed), target) {
            (0, None) => false,
            (0, Some(target)) => {
                self.shown.store(OPENING, Ordering::Relaxed);
                let (shown, takes_focus) = (self.shown.clone(), !self.leaves_focus);
                std::thread::spawn(move || {
                    unsafe { run(target as Hwnd, &settings, &shown, takes_focus) };
                    shown.store(0, Ordering::Relaxed);
                });
                true
            }
            (OPENING, _) => true,
            (dialog, _) => unsafe { PostMessageW(dialog, WM_CLOSE, 0, 0) != 0 },
        }
    }

    /// The window of the dialog, for the self test.
    pub fn window(&self) -> Option<WindowId> {
        Some(self.shown.load(Ordering::Relaxed)).filter(|dialog| *dialog != 0 && *dialog != OPENING).map(|dialog| dialog as WindowId)
    }

    /// Writes a size into the fields and presses Apply or Revert, for the self test.
    pub fn press(&self, size: Option<(i32, i32)>) {
        if let Some(dialog) = self.window().map(|dialog| dialog as Hwnd) {
            unsafe {
                if let Some((width, height)) = size {
                    SetDlgItemInt(dialog, WIDTH_FIELD as i32, width as u32, 0);
                    SetDlgItemInt(dialog, HEIGHT_FIELD as i32, height as u32, 0);
                }
                PostMessageW(dialog, WM_COMMAND, if size.is_some() { APPLY } else { REVERT }, 0);
            }
        }
    }
}