//! Live pictures of windows (DWM thumbnails). Windows itself draws the picture of a window into a window of ours, so there is no capture and no copy.
//! A window of another workspace that is away beyond the screen still has its picture; a minimized window has only a white card. It follows `lib/WindowThumbnail.ahk`.

#![allow(non_snake_case)]

use crate::api::{Hwnd, NativeRect};
use haribol_core::{Rect, WindowId};

/// DWM_THUMBNAIL_PROPERTIES of Windows. It has no gaps between its fields.
#[repr(C, packed)]
struct Properties {
    flags: u32,
    destination: NativeRect,
    source: NativeRect,
    opacity: u8,
    visible: i32,
    client_area_only: i32,
}

const HAS_DESTINATION: u32 = 1;
const HAS_SOURCE: u32 = 2;
const HAS_OPACITY: u32 = 4;
const HAS_VISIBLE: u32 = 8;

#[repr(C)]
#[derive(Default)]
struct Size {
    width: i32,
    height: i32,
}

#[link(name = "dwmapi")]
extern "system" {
    fn DwmRegisterThumbnail(target: Hwnd, source: Hwnd, thumbnail: *mut isize) -> i32;
    fn DwmUnregisterThumbnail(thumbnail: isize) -> i32;
    fn DwmQueryThumbnailSourceSize(thumbnail: isize, size: *mut Size) -> i32;
    fn DwmUpdateThumbnailProperties(thumbnail: isize, properties: *const Properties) -> i32;
    fn DwmFlush() -> i32;
}

/// The live picture of one window inside one window of Haribol. It goes away when this value is dropped.
pub struct Thumbnail {
    handle: isize,
}

fn native(rect: Rect) -> NativeRect {
    NativeRect { left: rect.left, top: rect.top, right: rect.left + rect.width, bottom: rect.top + rect.height }
}

impl Thumbnail {
    /// None when Windows gives no picture.
    pub fn register(target: WindowId, source: WindowId) -> Option<Thumbnail> {
        let mut handle = 0isize;
        (unsafe { DwmRegisterThumbnail(target as Hwnd, source as Hwnd, &mut handle) } == 0 && handle != 0).then_some(Thumbnail { handle })
    }

    /// The size of the window that the picture comes from: width and height.
    pub fn source_size(&self) -> (i32, i32) {
        let mut size = Size::default();
        unsafe { DwmQueryThumbnailSourceSize(self.handle, &mut size) };
        (size.width, size.height)
    }

    /// Shows the picture at this place of the client area of the target window. `source`: the part of the window that the picture shows, None for all of it. `opacity` is from 0 to 1.
    pub fn show(&self, place: Rect, source: Option<Rect>, opacity: f64) -> bool {
        let properties = Properties {
            flags: HAS_DESTINATION | HAS_OPACITY | HAS_VISIBLE | if source.is_some() { HAS_SOURCE } else { 0 },
            destination: native(place),
            source: source.map(native).unwrap_or_default(),
            opacity: (255.0 * opacity.clamp(0.0, 1.0)).round() as u8,
            visible: 1,
            client_area_only: 0,
        };
        unsafe { DwmUpdateThumbnailProperties(self.handle, &properties) == 0 }
    }

    pub fn hide(&self) -> bool {
        let properties = Properties { flags: HAS_VISIBLE, destination: NativeRect::default(), source: NativeRect::default(), opacity: 0, visible: 0, client_area_only: 0 };
        unsafe { DwmUpdateThumbnailProperties(self.handle, &properties) == 0 }
    }
}

impl Drop for Thumbnail {
    fn drop(&mut self) {
        unsafe { DwmUnregisterThumbnail(self.handle) };
    }
}

/// Waits until Windows has drawn the next frame, so an animation makes one step for each frame of the screen.
pub fn wait_for_frame() {
    unsafe { DwmFlush() };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_properties_have_the_size_of_windows() {
        assert_eq!(std::mem::size_of::<Properties>(), 45);
    }
}
