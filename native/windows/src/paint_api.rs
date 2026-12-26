//! The Windows functions that draw the own windows of Haribol: GDI+ for the shapes, the text and the icons, and a layered window for the result. They are written by hand, so the build downloads nothing.
//! Only `paint.rs` and `dock_window.rs` use them.

#![allow(non_snake_case)]

use crate::api::Hwnd;
use crate::window_api::Point;
use std::ffi::c_void;

/// GdiplusStartupInput of Windows.
#[repr(C)]
pub struct StartupInput {
    pub version: u32,
    pub debug_callback: usize,
    pub no_background_thread: i32,
    pub no_external_codecs: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct RectF {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

/// BITMAPINFOHEADER of Windows.
#[repr(C)]
#[derive(Default)]
pub struct BitmapHeader {
    pub size: u32,
    pub width: i32,
    pub height: i32,
    pub planes: u16,
    pub bit_count: u16,
    pub compression: u32,
    pub size_image: u32,
    pub x_per_meter: i32,
    pub y_per_meter: i32,
    pub colors_used: u32,
    pub colors_important: u32,
}

/// ICONINFO of Windows. The caller deletes the two bitmaps.
#[repr(C)]
#[derive(Default)]
pub struct IconInfo {
    pub is_icon: i32,
    pub hotspot_x: u32,
    pub hotspot_y: u32,
    pub mask: isize,
    pub color: isize,
}

/// BITMAP of Windows.
#[repr(C)]
pub struct BitmapInfo {
    pub kind: i32,
    pub width: i32,
    pub height: i32,
    pub width_bytes: i32,
    pub planes: u16,
    pub bits_pixel: u16,
    pub bits: *mut c_void,
}

#[repr(C)]
pub struct Size {
    pub width: i32,
    pub height: i32,
}

/// 32 bits with alpha, colors not multiplied by alpha: the pixels of an icon.
pub const FORMAT_ARGB: i32 = 0x0026_200A;
/// 32 bits with alpha, colors multiplied by alpha: what a layered window wants.
pub const FORMAT_PARGB: i32 = 0x000E_200B;
pub const ULW_ALPHA: u32 = 2;
pub const WM_GETICON: u32 = 0x007F;
pub const ICON_BIG: usize = 1;
pub const GCLP_HICON: i32 = -14;
/// The icon with its mask.
pub const DI_NORMAL: u32 = 3;
/// The icon of a program without an own icon.
pub const IDI_APPLICATION: usize = 32512;
pub const WS_POPUP: u32 = 0x8000_0000;
pub const SS_NOTIFY: u32 = 0x0100;
pub const WS_EX_TOPMOST_STYLE: u32 = 0x0000_0008;
pub const WS_EX_LAYERED_STYLE: u32 = 0x0008_0000;
pub const WM_LBUTTONUP: u32 = 0x0202;
pub const SW_HIDE: i32 = 0;

#[link(name = "gdiplus")]
extern "system" {
    pub fn GdiplusStartup(token: *mut usize, input: *const StartupInput, output: *mut c_void) -> i32;
    pub fn GdipCreateBitmapFromScan0(width: i32, height: i32, stride: i32, format: i32, pixels: *mut u8, bitmap: *mut isize) -> i32;
    pub fn GdipCreateBitmapFromHICON(icon: isize, bitmap: *mut isize) -> i32;
    pub fn GdipGetImageGraphicsContext(image: isize, graphics: *mut isize) -> i32;
    pub fn GdipDisposeImage(image: isize) -> i32;
    pub fn GdipDeleteGraphics(graphics: isize) -> i32;
    pub fn GdipSetSmoothingMode(graphics: isize, mode: i32) -> i32;
    pub fn GdipSetInterpolationMode(graphics: isize, mode: i32) -> i32;
    pub fn GdipSetPixelOffsetMode(graphics: isize, mode: i32) -> i32;
    pub fn GdipSetTextRenderingHint(graphics: isize, hint: i32) -> i32;
    pub fn GdipGraphicsClear(graphics: isize, color: u32) -> i32;
    pub fn GdipCreatePath(fill_mode: i32, path: *mut isize) -> i32;
    pub fn GdipAddPathArc(path: isize, x: f32, y: f32, width: f32, height: f32, start_angle: f32, sweep_angle: f32) -> i32;
    pub fn GdipAddPathLine(path: isize, x1: f32, y1: f32, x2: f32, y2: f32) -> i32;
    pub fn GdipClosePathFigure(path: isize) -> i32;
    pub fn GdipDeletePath(path: isize) -> i32;
    pub fn GdipCreateSolidFill(color: u32, brush: *mut isize) -> i32;
    pub fn GdipCreateLineBrushFromRect(rect: *const RectF, first_color: u32, second_color: u32, mode: i32, wrap: i32, brush: *mut isize) -> i32;
    pub fn GdipDeleteBrush(brush: isize) -> i32;
    pub fn GdipFillPath(graphics: isize, brush: isize, path: isize) -> i32;
    pub fn GdipCreateHICONFromBitmap(bitmap: isize, icon: *mut isize) -> i32;
    pub fn GdipCreatePen1(color: u32, width: f32, unit: i32, pen: *mut isize) -> i32;
    pub fn GdipDeletePen(pen: isize) -> i32;
    pub fn GdipDrawPath(graphics: isize, pen: isize, path: isize) -> i32;
    pub fn GdipDrawImageRect(graphics: isize, image: isize, x: f32, y: f32, width: f32, height: f32) -> i32;
    pub fn GdipCreateFontFamilyFromName(name: *const u16, collection: isize, family: *mut isize) -> i32;
    pub fn GdipCreateFont(family: isize, size: f32, style: i32, unit: i32, font: *mut isize) -> i32;
    pub fn GdipDeleteFont(font: isize) -> i32;
    pub fn GdipDeleteFontFamily(family: isize) -> i32;
    pub fn GdipCreateStringFormat(attributes: i32, language: u16, format: *mut isize) -> i32;
    pub fn GdipDeleteStringFormat(format: isize) -> i32;
    pub fn GdipSetStringFormatAlign(format: isize, align: i32) -> i32;
    pub fn GdipSetStringFormatLineAlign(format: isize, align: i32) -> i32;
    pub fn GdipSetStringFormatTrimming(format: isize, trimming: i32) -> i32;
    pub fn GdipDrawString(graphics: isize, text: *const u16, length: i32, font: isize, rect: *const RectF, format: isize, brush: isize) -> i32;
    pub fn GdipMeasureString(graphics: isize, text: *const u16, length: i32, font: isize, rect: *const RectF, format: isize, bounds: *mut RectF, characters: *mut i32, lines: *mut i32) -> i32;
    pub fn GdipCreateBitmapFromStream(stream: isize, image: *mut isize) -> i32;
    pub fn GdipCloneBitmapAreaI(x: i32, y: i32, width: i32, height: i32, format: i32, source: isize, clone: *mut isize) -> i32;
    pub fn GdipCreateImageAttributes(attributes: *mut isize) -> i32;
    pub fn GdipSetImageAttributesColorMatrix(attributes: isize, kind: i32, is_on: i32, matrix: *const f32, gray_matrix: isize, flags: i32) -> i32;
    pub fn GdipDrawImageRectRect(graphics: isize, image: isize, x: f32, y: f32, width: f32, height: f32, source_x: f32, source_y: f32, source_width: f32, source_height: f32, unit: i32, attributes: isize, callback: isize, callback_data: isize) -> i32;
    pub fn GdipDisposeImageAttributes(attributes: isize) -> i32;
}

#[link(name = "shlwapi")]
extern "system" {
    pub fn SHCreateMemStream(bytes: *const u8, count: u32) -> isize;
}

#[link(name = "gdi32")]
extern "system" {
    pub fn CreateCompatibleDC(context: isize) -> isize;
    pub fn CreateDIBSection(context: isize, header: *const BitmapHeader, usage: u32, pixels: *mut *mut u8, section: isize, offset: u32) -> isize;
    pub fn SelectObject(context: isize, object: isize) -> isize;
    pub fn DeleteObject(object: isize) -> i32;
    pub fn DeleteDC(context: isize) -> i32;
    pub fn GetObjectW(object: isize, size: i32, value: *mut c_void) -> i32;
    pub fn GdiFlush() -> i32;
    pub fn GetDIBits(context: isize, bitmap: isize, first_line: u32, line_count: u32, pixels: *mut u8, header: *mut BitmapHeader, usage: u32) -> i32;
}

#[link(name = "user32")]
extern "system" {
    pub fn GetDC(hwnd: Hwnd) -> isize;
    pub fn ReleaseDC(hwnd: Hwnd, context: isize) -> i32;
    pub fn UpdateLayeredWindow(hwnd: Hwnd, target: isize, place: *const Point, size: *const Size, source: isize, source_place: *const Point, color_key: u32, blend: *const [u8; 4], flags: u32) -> i32;
    pub fn DrawIconEx(context: isize, x: i32, y: i32, icon: isize, width: i32, height: i32, step: u32, brush: isize, flags: u32) -> i32;
    pub fn LoadIconW(instance: isize, name: usize) -> isize;
    pub fn GetIconInfo(icon: isize, info: *mut IconInfo) -> i32;
    pub fn GetClassLongPtrW(hwnd: Hwnd, index: i32) -> usize;
    pub fn ShowWindow(hwnd: Hwnd, command: i32) -> i32;
    pub fn RegisterShellHookWindow(hwnd: Hwnd) -> i32;
    pub fn DeregisterShellHookWindow(hwnd: Hwnd) -> i32;
    pub fn RegisterWindowMessageW(name: *const u16) -> u32;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_structures_have_the_sizes_of_windows() {
        assert_eq!(std::mem::size_of::<StartupInput>(), 24);
        assert_eq!(std::mem::size_of::<BitmapHeader>(), 40);
        assert_eq!(std::mem::size_of::<IconInfo>(), 32);
        assert_eq!(std::mem::size_of::<BitmapInfo>(), 32);
    }
}
