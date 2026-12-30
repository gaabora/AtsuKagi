//! The selection of a region of the screen for a screenshot: a picture of all monitors, a little dark, in one window over all of them; the user drags a rectangle, and the answer is the picture of that rectangle. It follows `plugins/Clipboard/RegionSelect.ahk`.
//! The picture of the screen is made before the window, so the window is never in the answer. The process knows the scale of each monitor, so each place is in real pixels. Windows 10 LTSC has no program for `ms-screenclip:`; that is why Haribol has its own selection.

use crate::api::*;
use crate::clipboard_image;
use crate::paint_api::{CreateCompatibleDC, DeleteDC, DeleteObject, GetDC, ReleaseDC, SelectObject};
use crate::window_api::*;
use haribol_core::clipboard_host::Picture;
use haribol_core::clipboard_views::{label_place, region_between, region_label};
use haribol_core::Rect;
use std::cell::Cell;
use std::sync::mpsc;

const WM_DESTROY: u32 = 0x0002;
const WM_ACTIVATE: u32 = 0x0006;
const WM_PAINT: u32 = 0x000F;
const WM_ERASEBKGND: u32 = 0x0014;
const WM_KEYDOWN: u32 = 0x0100;
const WM_TIMER: u32 = 0x0113;
const WM_MOUSEMOVE: u32 = 0x0200;
const WM_LBUTTONDOWN: u32 = 0x0201;
const WM_LBUTTONUP: u32 = 0x0202;
const WM_RBUTTONUP: u32 = 0x0205;
const VK_ESCAPE: usize = 27;
const WS_POPUP: u32 = 0x8000_0000;
const WS_EX_TOPMOST: u32 = 0x8;
const SW_SHOW: i32 = 5;
const SW_SHOW_NO_ACTIVATE: i32 = 4;
const SRCCOPY: u32 = 0x00CC_0020;
/// SRCCOPY and CAPTUREBLT: also the windows with transparency.
const COPY_SCREEN: u32 = 0x40CC_0020;
const BLACKNESS: u32 = 0x42;
const IDC_CROSS: usize = 32515;
/// DT_CENTER, DT_VCENTER, DT_SINGLELINE, DT_NOPREFIX.
const TEXT_IN_MIDDLE: u32 = 0x825;
/// DT_CALCRECT, DT_SINGLELINE, DT_NOPREFIX: only measure.
const TEXT_MEASURE: u32 = 0xC20;
const TRANSPARENT: i32 = 1;
/// SM_XVIRTUALSCREEN and the three after it: the rectangle of all monitors together.
const ALL_SCREENS: i32 = 76;
/// How dark the screen is outside the selection: 0 is not at all, 255 is black.
const SHADE: u32 = 110;
const FRAME_COLOR: u32 = 0x00FF_FFFF;
const LABEL_BACK: u32 = 0x0020_2020;
const LABEL_TEXT: u32 = 0x00FF_FFFF;
/// The room around the text of the label, and the size of the text in points.
const LABEL_PADDING: (i32, i32) = (8, 4);
const LABEL_POINTS: i32 = 10;
/// The label goes this far from the pointer while no drag runs.
const HINT_OFFSET: i32 = 18;
const HINT: &str = "Drag to select a region. Esc or the right button cancels.";
/// The window looks at the Esc key this often: it gets no key while another window has the focus.
const KEY_TICK_MS: u32 = 50;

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
    fn BeginPaint(hwnd: Hwnd, paint: *mut PaintStruct) -> isize;
    fn EndPaint(hwnd: Hwnd, paint: *const PaintStruct) -> i32;
    fn InvalidateRect(hwnd: Hwnd, rect: *const NativeRect, erase: i32) -> i32;
    fn FillRect(context: isize, rect: *const NativeRect, brush: isize) -> i32;
    fn FrameRect(context: isize, rect: *const NativeRect, brush: isize) -> i32;
    fn DrawTextW(context: isize, text: *const u16, length: i32, rect: *mut NativeRect, format: u32) -> i32;
    fn LoadCursorW(instance: isize, name: usize) -> isize;
    fn PostQuitMessage(code: i32);
    fn GetMessageW(message: *mut Message, hwnd: Hwnd, first: u32, last: u32) -> i32;
    fn TranslateMessage(message: *const Message) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn ShowWindow(hwnd: Hwnd, command: i32) -> i32;
    fn SetCapture(hwnd: Hwnd) -> Hwnd;
    fn ReleaseCapture() -> i32;
    fn SetTimer(hwnd: Hwnd, number: usize, milliseconds: u32, callback: isize) -> usize;
    fn GetAsyncKeyState(code: i32) -> i16;
    fn GetDpiForWindow(hwnd: Hwnd) -> u32;
}

#[link(name = "gdi32")]
extern "system" {
    fn CreateCompatibleBitmap(context: isize, width: i32, height: i32) -> isize;
    fn BitBlt(target: isize, x: i32, y: i32, width: i32, height: i32, source: isize, source_x: i32, source_y: i32, operation: u32) -> i32;
    fn PatBlt(context: isize, x: i32, y: i32, width: i32, height: i32, operation: u32) -> i32;
    /// The last value is a BLENDFUNCTION: its third byte is how strong the source is.
    fn GdiAlphaBlend(target: isize, x: i32, y: i32, width: i32, height: i32, source: isize, source_x: i32, source_y: i32, source_width: i32, source_height: i32, blend: u32) -> i32;
    fn ExcludeClipRect(context: isize, left: i32, top: i32, right: i32, bottom: i32) -> i32;
    fn SelectClipRgn(context: isize, region: isize) -> i32;
    fn CreateSolidBrush(color: u32) -> isize;
    fn CreateFontW(height: i32, width: i32, escapement: i32, orientation: i32, weight: i32, italic: u32, underline: u32, strike_out: u32, char_set: u32, out_precision: u32, clip_precision: u32, quality: u32, pitch_and_family: u32, face: *const u16) -> isize;
    fn SetTextColor(context: isize, color: u32) -> u32;
    fn SetBkMode(context: isize, mode: i32) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// A picture in memory with its drawing context.
#[derive(Clone, Copy)]
struct Memory {
    context: isize,
    picture: isize,
    before: isize,
}

impl Memory {
    unsafe fn new(screen: isize, width: i32, height: i32) -> Memory {
        let (context, picture) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, width, height));
        Memory { context, picture, before: SelectObject(context, picture) }
    }

    unsafe fn free(self) {
        SelectObject(self.context, self.before);
        DeleteObject(self.picture);
        DeleteDC(self.context);
    }
}

/// The state of the one selection of this thread.
#[derive(Clone, Copy)]
struct Selection {
    /// The screen as it was at the start, and the same a little dark.
    frozen: isize,
    dark: isize,
    font: isize,
    /// All monitors together, in screen places.
    bounds: Rect,
    /// The place where the drag started. None: no drag runs.
    start: Option<(i32, i32)>,
    pointer: (i32, i32),
    chosen: Option<Rect>,
    is_closing: bool,
}

const NOWHERE: Rect = Rect { left: 0, top: 0, width: 0, height: 0 };

thread_local! {
    static SELECTION: Cell<Selection> = const { Cell::new(Selection { frozen: 0, dark: 0, font: 0, bounds: NOWHERE, start: None, pointer: (0, 0), chosen: None, is_closing: false }) };
}

fn place_of(lparam: isize) -> (i32, i32) {
    (i32::from(lparam as u16 as i16), i32::from((lparam >> 16) as u16 as i16))
}

/// The rectangle for Windows, in the places of the window.
fn in_window(rect: Rect, bounds: Rect) -> NativeRect {
    NativeRect { left: rect.left - bounds.left, top: rect.top - bounds.top, right: rect.left - bounds.left + rect.width, bottom: rect.top - bounds.top + rect.height }
}

unsafe fn paint(hwnd: Hwnd, selection: Selection) {
    let mut paint: PaintStruct = std::mem::zeroed();
    let context = BeginPaint(hwnd, &mut paint);
    let bounds = selection.bounds;
    let region = selection.start.and_then(|start| region_between(start, selection.pointer, bounds));
    let text = wide(&region.map_or(HINT.to_string(), region_label));
    let font_before = SelectObject(context, selection.font);
    let mut measured = NativeRect::default();
    DrawTextW(context, text.as_ptr(), -1, &mut measured, TEXT_MEASURE);
    let size = (measured.right - measured.left + 2 * LABEL_PADDING.0, measured.bottom - measured.top + 2 * LABEL_PADDING.1);
    let near = region.unwrap_or(Rect { left: selection.pointer.0 + HINT_OFFSET, top: selection.pointer.1 + HINT_OFFSET, width: 0, height: 0 });
    let corner = label_place(near, size, bounds);
    let mut label = in_window(Rect { left: corner.0, top: corner.1, width: size.0, height: size.1 }, bounds);
    // The frame is one pixel around the region, so the region shows the picture as it will be.
    let frame = region.map(|region| in_window(Rect { left: region.left - 1, top: region.top - 1, width: region.width + 2, height: region.height + 2 }, bounds));

    // Each pixel is drawn one time, so nothing flickers: the dark screen does not go under the region and the label.
    if let Some(frame) = frame {
        ExcludeClipRect(context, frame.left, frame.top, frame.right, frame.bottom);
    }
    ExcludeClipRect(context, label.left, label.top, label.right, label.bottom);
    BitBlt(context, 0, 0, bounds.width, bounds.height, selection.dark, 0, 0, SRCCOPY);
    SelectClipRgn(context, 0);
    if let (Some(region), Some(frame)) = (region, frame) {
        let inner = in_window(region, bounds);
        BitBlt(context, inner.left, inner.top, region.width, region.height, selection.frozen, inner.left, inner.top, SRCCOPY);
        ExcludeClipRect(context, label.left, label.top, label.right, label.bottom);
        let brush = CreateSolidBrush(FRAME_COLOR);
        FrameRect(context, &frame, brush);
        DeleteObject(brush);
        SelectClipRgn(context, 0);
    }
    let brush = CreateSolidBrush(LABEL_BACK);
    FillRect(context, &label, brush);
    DeleteObject(brush);
    SetBkMode(context, TRANSPARENT);
    SetTextColor(context, LABEL_TEXT);
    DrawTextW(context, text.as_ptr(), -1, &mut label, TEXT_IN_MIDDLE);
    SelectObject(context, font_before);
    EndPaint(hwnd, &paint);
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    let mut selection = SELECTION.with(Cell::get);
    let on_screen = |place: (i32, i32)| (place.0 + selection.bounds.left, place.1 + selection.bounds.top);
    // A close makes the window not active, and that comes here again.
    let close = |mut selection: Selection| {
        if !selection.is_closing {
            selection.is_closing = true;
            SELECTION.with(|state| state.set(selection));
            ReleaseCapture();
            DestroyWindow(hwnd);
        }
    };
    match message {
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            paint(hwnd, selection);
            0
        }
        WM_LBUTTONDOWN => {
            SetCapture(hwnd);
            selection.start = Some(on_screen(place_of(lparam)));
            selection.pointer = on_screen(place_of(lparam));
            SELECTION.with(|state| state.set(selection));
            InvalidateRect(hwnd, std::ptr::null(), 0);
            0
        }
        WM_MOUSEMOVE => {
            let pointer = on_screen(place_of(lparam));
            if pointer != selection.pointer {
                selection.pointer = pointer;
                SELECTION.with(|state| state.set(selection));
                InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            0
        }
        WM_LBUTTONUP => {
            // A click without a drag takes no picture, and the selection goes on.
            if let Some(start) = selection.start.take() {
                selection.chosen = region_between(start, on_screen(place_of(lparam)), selection.bounds);
                if selection.chosen.is_some() {
                    close(selection);
                } else {
                    SELECTION.with(|state| state.set(selection));
                    ReleaseCapture();
                    InvalidateRect(hwnd, std::ptr::null(), 0);
                }
            }
            0
        }
        // The release, not the press: the window below must not get the release and open its menu.
        WM_RBUTTONUP => {
            close(selection);
            0
        }
        WM_KEYDOWN if wparam == VK_ESCAPE => {
            close(selection);
            0
        }
        WM_TIMER if GetAsyncKeyState(VK_ESCAPE as i32) < 0 => {
            close(selection);
            0
        }
        // The user went to another window.
        WM_ACTIVATE if wparam & 0xFFFF == 0 => {
            close(selection);
            0
        }
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

/// Shows the selection and waits for the user. None: the user gave up, or Windows gave no picture.
/// `started` gets the window, for a check. `takes_focus` is false only in a check: the window of the user stays active.
pub fn select(started: Option<&mpsc::Sender<Hwnd>>, takes_focus: bool) -> Option<Picture> {
    unsafe {
        let metric = |index: i32| GetSystemMetrics(ALL_SCREENS + index);
        let bounds = Rect { left: metric(0), top: metric(1), width: metric(2), height: metric(3) };
        if bounds.width < 1 || bounds.height < 1 {
            return None;
        }
        let screen = GetDC(0);
        let (frozen, dark, shade) = (Memory::new(screen, bounds.width, bounds.height), Memory::new(screen, bounds.width, bounds.height), Memory::new(screen, 1, 1));
        let is_copied = BitBlt(frozen.context, 0, 0, bounds.width, bounds.height, screen, bounds.left, bounds.top, COPY_SCREEN) != 0;
        ReleaseDC(0, screen);
        BitBlt(dark.context, 0, 0, bounds.width, bounds.height, frozen.context, 0, 0, SRCCOPY);
        PatBlt(shade.context, 0, 0, 1, 1, BLACKNESS);
        GdiAlphaBlend(dark.context, 0, 0, bounds.width, bounds.height, shade.context, 0, 0, 1, 1, SHADE << 16);
        shade.free();

        let class_name = wide("HaribolRegionSelect");
        let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: LoadCursorW(0, IDC_CROSS), background: 0, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
        // A second selection finds the class registered; that is no error.
        RegisterClassExW(&class);
        let mut pointer = Point { x: 0, y: 0 };
        GetCursorPos(&mut pointer);
        let ex_style = WS_EX_TOPMOST | WS_EX_TOOLWINDOW | if takes_focus { 0 } else { WS_EX_NOACTIVATE };
        let title = wide("Haribol region selection");
        let hwnd = if is_copied { CreateWindowExW(ex_style, class_name.as_ptr(), title.as_ptr(), WS_POPUP, bounds.left, bounds.top, bounds.width, bounds.height, 0, 0, 0, std::ptr::null()) } else { 0 };
        let mut font = 0;
        if hwnd != 0 {
            font = CreateFontW(-(LABEL_POINTS * GetDpiForWindow(hwnd).max(96) as i32 / 72), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
            SELECTION.with(|state| state.set(Selection { frozen: frozen.context, dark: dark.context, font, bounds, start: None, pointer: (pointer.x, pointer.y), chosen: None, is_closing: false }));
            ShowWindow(hwnd, if takes_focus { SW_SHOW } else { SW_SHOW_NO_ACTIVATE });
            if takes_focus {
                SetForegroundWindow(hwnd);
            }
            SetTimer(hwnd, 1, KEY_TICK_MS, 0);
            if let Some(started) = started {
                let _ = started.send(hwnd);
            }
            let mut message = Message::default();
            while GetMessageW(&mut message, 0, 0, 0) > 0 {
                TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
        let chosen = if hwnd == 0 { None } else { SELECTION.with(Cell::get).chosen };
        let picture = chosen.and_then(|region| clipboard_image::from_context(frozen.context, Rect { left: region.left - bounds.left, top: region.top - bounds.top, ..region }));
        if font != 0 {
            DeleteObject(font);
        }
        frozen.free();
        dark.free();
        picture
    }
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
        let all = Rect { left: -1920, top: -200, width: 3840, height: 1280 };
        let rect = in_window(Rect { left: -1900, top: 0, width: 30, height: 40 }, all);
        assert_eq!((rect.left, rect.top, rect.right, rect.bottom), (20, 200, 50, 240));
    }
}
