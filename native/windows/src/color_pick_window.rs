//! The color picker of a window: a picture of the window in a small window of its own; the user clicks a color in it, and the color becomes the color of the program.
//! It follows `WindowColors.Pick` of `lib/WindowLook.ahk`. The picker runs on its own thread, so nothing waits for it.

use crate::api::*;
use crate::paint_api::{CreateCompatibleDC, DeleteDC, DeleteObject, GetDC, ReleaseDC, SelectObject};
use crate::window_api::*;
use haribol_core::WindowId;
use std::cell::Cell;
use std::path::Path;

const WM_DESTROY: u32 = 0x0002;
const WM_PAINT: u32 = 0x000F;
const WM_CLOSE: u32 = 0x0010;
const WM_KEYDOWN: u32 = 0x0100;
const WM_MOUSEMOVE: u32 = 0x0200;
const WM_LBUTTONDOWN: u32 = 0x0201;
const WM_SETCURSOR: u32 = 0x0020;
const HTCLIENT: isize = 1;
const VK_ESCAPE: usize = 27;
const WS_CAPTION_AND_MENU: u32 = 0x00C8_0000;
const WS_VISIBLE: u32 = 0x1000_0000;
const WS_EX_TOPMOST: u32 = 0x8;
const SRCCOPY: u32 = 0x00CC_0020;
const HALFTONE: i32 = 4;
/// PW_RENDERFULLCONTENT, so browsers and new apps draw too.
const PRINT_FULL_CONTENT: u32 = 2;
const IDC_CROSS: usize = 32515;
const DT_SINGLE_LINE_MIDDLE: u32 = 0x24;
const TRANSPARENT: i32 = 1;
/// The largest picture, and the height of the line below it, in pixels.
const LIMIT: (f64, f64) = (900.0, 700.0);
const BAR: i32 = 28;
const HINT: &str = "  Move the pointer over the picture and click a color. Esc closes.";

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

#[repr(C)]
struct PaintStruct {
    context: isize,
    erase: i32,
    paint: NativeRect,
    restore: i32,
    update: i32,
    reserved: [u8; 32],
}

#[link(name = "user32")]
extern "system" {
    fn RegisterClassExW(class: *const WindowClass) -> u16;
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn PrintWindow(hwnd: Hwnd, context: isize, flags: u32) -> i32;
    fn BeginPaint(hwnd: Hwnd, paint: *mut PaintStruct) -> isize;
    fn EndPaint(hwnd: Hwnd, paint: *const PaintStruct) -> i32;
    fn InvalidateRect(hwnd: Hwnd, rect: *const NativeRect, erase: i32) -> i32;
    fn FillRect(context: isize, rect: *const NativeRect, brush: isize) -> i32;
    fn DrawTextW(context: isize, text: *const u16, length: i32, rect: *mut NativeRect, format: u32) -> i32;
    fn LoadCursorW(instance: isize, name: usize) -> isize;
    fn SetCursor(cursor: isize) -> isize;
    fn PostQuitMessage(code: i32);
    fn AdjustWindowRectEx(rect: *mut NativeRect, style: u32, has_menu: i32, ex_style: u32) -> i32;
    fn GetMessageW(message: *mut Message, hwnd: Hwnd, first: u32, last: u32) -> i32;
    fn TranslateMessage(message: *const Message) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
}

#[link(name = "gdi32")]
extern "system" {
    fn CreateCompatibleBitmap(context: isize, width: i32, height: i32) -> isize;
    fn SetStretchBltMode(context: isize, mode: i32) -> i32;
    fn StretchBlt(target: isize, x: i32, y: i32, width: i32, height: i32, source: isize, source_x: i32, source_y: i32, source_width: i32, source_height: i32, operation: u32) -> i32;
    fn BitBlt(target: isize, x: i32, y: i32, width: i32, height: i32, source: isize, source_x: i32, source_y: i32, operation: u32) -> i32;
    fn GetPixel(context: isize, x: i32, y: i32) -> u32;
    fn CreateSolidBrush(color: u32) -> isize;
    fn SetTextColor(context: isize, color: u32) -> u32;
    fn SetBkMode(context: isize, mode: i32) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// The state of the one picker of this thread.
#[derive(Clone, Copy, Default)]
struct Picker {
    /// The memory picture of the window.
    picture: isize,
    width: i32,
    height: i32,
    /// The color under the pointer as 0x00BBGGRR. None: the pointer is not over the picture.
    hovered: Option<u32>,
    /// The clicked color as 0x00BBGGRR.
    picked: Option<u32>,
}

thread_local! {
    static PICKER: Cell<Picker> = const { Cell::new(Picker { picture: 0, width: 0, height: 0, hovered: None, picked: None }) };
}

fn place_of(lparam: isize) -> (i32, i32) {
    (i32::from(lparam as u16 as i16), i32::from((lparam >> 16) as u16 as i16))
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    let mut picker = PICKER.with(Cell::get);
    let color_at = |place: (i32, i32)| (place.0 >= 0 && place.1 >= 0 && place.0 < picker.width && place.1 < picker.height).then(|| GetPixel(picker.picture, place.0, place.1) & 0x00FF_FFFF);
    match message {
        WM_PAINT => {
            let mut paint: PaintStruct = std::mem::zeroed();
            let context = BeginPaint(hwnd, &mut paint);
            BitBlt(context, 0, 0, picker.width, picker.height, picker.picture, 0, 0, SRCCOPY);
            // The line below the picture has the color under the pointer, with its number in black or white.
            let mut bar = NativeRect { left: 0, top: picker.height, right: picker.width, bottom: picker.height + BAR };
            let back = picker.hovered.unwrap_or(0x0030_3030);
            let brush = CreateSolidBrush(back);
            FillRect(context, &bar, brush);
            DeleteObject(brush);
            let light = (back & 0xFF) + ((back >> 8) & 0xFF) + ((back >> 16) & 0xFF);
            SetBkMode(context, TRANSPARENT);
            SetTextColor(context, if picker.hovered.is_none() { 0x00E0_E0E0 } else if light > 384 { 0 } else { 0x00FF_FFFF });
            let text = picker.hovered.map_or(HINT.to_string(), |color| format!("  #{:06X}", crate::window_colors::swap(color)));
            DrawTextW(context, wide(&text).as_ptr(), -1, &mut bar, DT_SINGLE_LINE_MIDDLE);
            EndPaint(hwnd, &paint);
            0
        }
        WM_MOUSEMOVE => {
            let hovered = color_at(place_of(lparam));
            if hovered != picker.hovered {
                picker.hovered = hovered;
                PICKER.with(|state| state.set(picker));
                let bar = NativeRect { left: 0, top: picker.height, right: picker.width, bottom: picker.height + BAR };
                InvalidateRect(hwnd, &bar, 0);
            }
            0
        }
        // Only inside the window: its title bar keeps the arrow.
        WM_SETCURSOR if picker.hovered.is_some() && lparam & 0xFFFF == HTCLIENT => {
            SetCursor(LoadCursorW(0, IDC_CROSS));
            1
        }
        WM_LBUTTONDOWN => {
            if let Some(color) = color_at(place_of(lparam)) {
                picker.picked = Some(color);
                PICKER.with(|state| state.set(picker));
                DestroyWindow(hwnd);
            }
            0
        }
        WM_KEYDOWN if wparam == VK_ESCAPE => {
            DestroyWindow(hwnd);
            0
        }
        WM_CLOSE => {
            DestroyWindow(hwnd);
            0
        }
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

/// Shows the picker for one window and waits for the user. The answer is 0xRRGGBB.
unsafe fn run(id: WindowId) -> Option<u32> {
    let window = id as Hwnd;
    let mut rect = NativeRect::default();
    if IsIconic(window) != 0 || GetWindowRect(window, &mut rect) == 0 {
        return None;
    }
    let (width, height) = (rect.right - rect.left, rect.bottom - rect.top);
    if width <= 0 || height <= 0 {
        return None;
    }
    let scale = (LIMIT.0 / f64::from(width)).min(LIMIT.1 / f64::from(height)).min(1.0);
    let (shown_width, shown_height) = ((f64::from(width) * scale).round().max(1.0) as i32, (f64::from(height) * scale).round().max(1.0) as i32);
    let screen = GetDC(0);
    let (full_context, full) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, width, height));
    let before_full = SelectObject(full_context, full);
    PrintWindow(window, full_context, PRINT_FULL_CONTENT);
    let (shown_context, shown) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, shown_width, shown_height));
    let before_shown = SelectObject(shown_context, shown);
    SetStretchBltMode(shown_context, HALFTONE);
    StretchBlt(shown_context, 0, 0, shown_width, shown_height, full_context, 0, 0, width, height, SRCCOPY);
    SelectObject(full_context, before_full);
    DeleteObject(full);
    DeleteDC(full_context);
    ReleaseDC(0, screen);

    PICKER.with(|state| state.set(Picker { picture: shown_context, width: shown_width, height: shown_height, hovered: None, picked: None }));
    let class_name = wide("HaribolColorPicker");
    let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: LoadCursorW(0, 32512), background: 0, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
    // A second picker finds the class registered; that is no error.
    RegisterClassExW(&class);
    let mut title = [0u16; 200];
    let length = GetWindowTextW(window, title.as_mut_ptr(), title.len() as i32).max(0) as usize;
    let title = wide(&format!("Click a color of {}", String::from_utf16_lossy(&title[..length])));
    let (style, ex_style) = (WS_CAPTION_AND_MENU, WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
    let mut outer = NativeRect { left: 0, top: 0, right: shown_width, bottom: shown_height + BAR };
    AdjustWindowRectEx(&mut outer, style, 0, ex_style);
    let picker = CreateWindowExW(ex_style, class_name.as_ptr(), title.as_ptr(), style | WS_VISIBLE, 120, 120, outer.right - outer.left, outer.bottom - outer.top, 0, 0, 0, std::ptr::null());
    if picker != 0 {
        SetForegroundWindow(picker);
        let mut message = Message::default();
        while GetMessageW(&mut message, 0, 0, 0) > 0 {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    SelectObject(shown_context, before_shown);
    DeleteObject(shown);
    DeleteDC(shown_context);
    PICKER.with(Cell::get).picked.map(crate::window_colors::swap)
}

/// Opens the picker in its own thread. A clicked color becomes the color of the program of the window, and `done` runs.
pub fn pick(file: &Path, id: WindowId, done: impl FnOnce() + Send + 'static) {
    let file = file.to_path_buf();
    std::thread::spawn(move || {
        let Some(color) = (unsafe { run(id) }) else { return };
        match crate::window_colors::set_picked(&file, id, color) {
            Ok(()) => done(),
            Err(problem) => haribol_core::log::warning("core", &problem),
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structures_have_the_sizes_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!(std::mem::size_of::<PaintStruct>(), 72);
            assert_eq!(std::mem::size_of::<WindowClass>(), 80);
        }
        assert_eq!(place_of(0x0005_FFFF), (-1, 5));
    }
}
