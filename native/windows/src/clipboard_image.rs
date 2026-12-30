//! Pictures of the clipboard history on Windows (GDI+): read and write them on the clipboard, take a part of the screen, make a small preview. It follows `plugins/Clipboard/Windows/ClipboardImage.ahk`.

use crate::api::Hwnd;
use crate::data_protection::sha256;
use crate::paint::start;
use crate::paint_api::*;
use crate::text_selection::{format_of, open, put, read_bytes, CloseClipboard, EmptyClipboard, GetClipboardData, IsClipboardFormatAvailable, SetClipboardData};
use haribol_core::clipboard::PictureInfo;
use haribol_core::clipboard_host::Picture;
use haribol_core::png::base64;
use haribol_core::Rect;
use std::ffi::c_void;

const CF_BITMAP: u32 = 2;
/// A larger PNG is not recorded.
const MAX_BYTES: usize = 50_000_000;
/// The largest preview in the page, in pixels.
const PREVIEW_SIZE: (u32, u32) = (1000, 1400);
const WHITE: u32 = 0xFFFF_FFFF;
/// SRCCOPY and CAPTUREBLT: also the windows with transparency.
const COPY_SCREEN: u32 = 0x40CC_0020;
const HIGH_QUALITY: i32 = 7;
/// The class of the PNG encoder of GDI+: {557CF406-1A04-11D3-9A73-0000F81EF32E}.
const PNG_ENCODER: [u8; 16] = [0x06, 0xF4, 0x7C, 0x55, 0x04, 0x1A, 0xD3, 0x11, 0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E];

#[link(name = "gdiplus")]
extern "system" {
    fn GdipCreateBitmapFromHBITMAP(picture: isize, palette: isize, bitmap: *mut isize) -> i32;
    fn GdipCreateHBITMAPFromBitmap(bitmap: isize, picture: *mut isize, background: u32) -> i32;
    fn GdipBitmapGetPixel(bitmap: isize, x: i32, y: i32, color: *mut u32) -> i32;
    fn GdipGetImageWidth(image: isize, width: *mut u32) -> i32;
    fn GdipGetImageHeight(image: isize, height: *mut u32) -> i32;
    fn GdipSaveImageToStream(image: isize, stream: isize, encoder: *const u8, parameters: *const c_void) -> i32;
}

#[link(name = "gdi32")]
extern "system" {
    fn CreateCompatibleBitmap(context: isize, width: i32, height: i32) -> isize;
    fn BitBlt(target: isize, x: i32, y: i32, width: i32, height: i32, source: isize, source_x: i32, source_y: i32, mode: u32) -> i32;
}

/// The first functions of an IStream, in the order of its table.
#[repr(C)]
struct StreamTable {
    query: usize,
    add_ref: usize,
    release: unsafe extern "system" fn(isize) -> u32,
    read: unsafe extern "system" fn(isize, *mut u8, u32, *mut u32) -> i32,
    write: usize,
    seek: unsafe extern "system" fn(isize, i64, u32, *mut u64) -> i32,
}

/// A stream in memory. It goes away with this value.
struct Stream(isize);

impl Stream {
    fn new(bytes: &[u8]) -> Option<Stream> {
        let stream = unsafe { SHCreateMemStream(if bytes.is_empty() { std::ptr::null() } else { bytes.as_ptr() }, bytes.len() as u32) };
        (stream != 0).then_some(Stream(stream))
    }

    fn table(&self) -> &StreamTable {
        unsafe { &**(self.0 as *const *const StreamTable) }
    }

    fn bytes(&self) -> Vec<u8> {
        let (mut length, table) = (0u64, self.table());
        unsafe {
            // From the end: this gives the length. Then from the start.
            (table.seek)(self.0, 0, 2, &mut length);
            (table.seek)(self.0, 0, 0, std::ptr::null_mut());
            let (mut bytes, mut count) = (vec![0u8; length as usize], 0u32);
            (table.read)(self.0, bytes.as_mut_ptr(), length as u32, &mut count);
            bytes.truncate(count as usize);
            bytes
        }
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        unsafe { (self.table().release)(self.0) };
    }
}

/// A bitmap of GDI+. It goes away with this value.
struct Bitmap(isize);

impl Bitmap {
    fn of(status: i32, bitmap: isize) -> Option<Bitmap> {
        (status == 0 && bitmap != 0).then_some(Bitmap(bitmap))
    }

    fn load(bytes: &[u8]) -> Option<Bitmap> {
        start();
        // GDI+ keeps the stream for the life of the bitmap.
        let (stream, mut bitmap) = (Stream::new(bytes)?, 0);
        Bitmap::of(unsafe { GdipCreateBitmapFromStream(stream.0, &mut bitmap) }, bitmap)
    }

    fn from_picture(picture: isize) -> Option<Bitmap> {
        start();
        let mut bitmap = 0;
        Bitmap::of(unsafe { GdipCreateBitmapFromHBITMAP(picture, 0, &mut bitmap) }, bitmap)
    }

    fn size(&self) -> (u32, u32) {
        let (mut width, mut height) = (0, 0);
        unsafe {
            GdipGetImageWidth(self.0, &mut width);
            GdipGetImageHeight(self.0, &mut height);
        }
        (width, height)
    }

    fn png(&self) -> Option<Vec<u8>> {
        let stream = Stream::new(&[])?;
        let status = unsafe { GdipSaveImageToStream(self.0, stream.0, PNG_ENCODER.as_ptr(), std::ptr::null()) };
        Some(stream.bytes()).filter(|bytes| status == 0 && !bytes.is_empty())
    }
}

impl Drop for Bitmap {
    fn drop(&mut self) {
        unsafe { GdipDisposeImage(self.0) };
    }
}

/// The length of the PNG at the start of the bytes. None for other data. Windows can give more memory than the file needs, so the end is the IEND part.
fn png_size(bytes: &[u8]) -> Option<usize> {
    if !bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        return None;
    }
    let mut offset = 8;
    loop {
        let head = bytes.get(offset..offset + 8)?;
        let length = u32::from_be_bytes([head[0], head[1], head[2], head[3]]) as usize;
        offset += 12 + length;
        if &head[4..] == b"IEND" {
            return (offset <= bytes.len()).then_some(offset);
        }
    }
}

/// The pixels of a square PNG of at most 256 pixels: its side, and red, green, blue and alpha for each pixel, the top line first.
pub(crate) fn icon_pixels_of(bytes: &[u8]) -> Option<(i32, Vec<u8>)> {
    let bitmap = Bitmap::load(bytes)?;
    let (side, height) = bitmap.size();
    if side != height || !(1..=256).contains(&side) {
        return None;
    }
    let mut pixels = Vec::with_capacity((side * side * 4) as usize);
    for place in 0..side * side {
        let mut color = 0u32;
        if unsafe { GdipBitmapGetPixel(bitmap.0, (place % side) as i32, (place / side) as i32, &mut color) } != 0 {
            return None;
        }
        let [blue, green, red, alpha] = color.to_le_bytes();
        pixels.extend([red, green, blue, alpha]);
    }
    Some((side as i32, pixels))
}

/// The picture of a PNG file. None when it is damaged or too large.
pub fn from_bytes(bytes: Vec<u8>) -> Option<Picture> {
    if bytes.len() > MAX_BYTES {
        return None;
    }
    let (width, height) = Bitmap::load(&bytes)?.size();
    Some(Picture { info: PictureInfo { hash: sha256(&bytes), width: width as i32, height: height as i32 }, bytes })
}

/// The picture on the clipboard.
pub fn from_clipboard(owner: Hwnd) -> Option<Picture> {
    let png = format_of("PNG");
    if unsafe { IsClipboardFormatAvailable(png) == 0 && IsClipboardFormatAvailable(CF_BITMAP) == 0 } {
        return None;
    }
    open(owner).ok()?;
    // Some programs give a PNG too. It keeps the transparent parts.
    let mut bytes = read_bytes(png).and_then(|mut bytes| {
        bytes.truncate(png_size(&bytes)?);
        Some(bytes)
    });
    let mut bitmap = None;
    unsafe {
        if bytes.is_none() {
            let picture = GetClipboardData(CF_BITMAP);
            bitmap = Some(picture).filter(|picture| *picture != 0).and_then(Bitmap::from_picture);
        }
        CloseClipboard();
    }
    // The slow part runs after the clipboard is free for other programs again.
    if let Some(bitmap) = bitmap {
        bytes = bitmap.png();
    }
    from_bytes(bytes?)
}

/// Puts the picture on the clipboard as a PNG and as a normal bitmap.
pub fn to_clipboard(owner: Hwnd, bytes: &[u8]) -> Result<(), String> {
    let bitmap = Bitmap::load(bytes).ok_or("the picture is damaged")?;
    let mut picture = 0;
    unsafe { GdipCreateHBITMAPFromBitmap(bitmap.0, &mut picture, WHITE) };
    if let Err(problem) = open(owner) {
        unsafe { DeleteObject(picture) };
        return Err(problem);
    }
    unsafe {
        EmptyClipboard();
        let result = put(format_of("PNG"), bytes);
        // After a good call the bitmap belongs to Windows.
        if SetClipboardData(CF_BITMAP, picture) == 0 {
            DeleteObject(picture);
        }
        CloseClipboard();
        result
    }
}

/// A rectangle of the screen.
pub fn from_screen(area: Rect) -> Option<Picture> {
    let screen = unsafe { GetDC(0) };
    let picture = from_context(screen, area);
    unsafe { ReleaseDC(0, screen) };
    picture
}

/// A rectangle of a drawing context: the screen, or a picture in memory.
pub fn from_context(source: isize, area: Rect) -> Option<Picture> {
    if area.width < 1 || area.height < 1 {
        return None;
    }
    let bitmap = unsafe {
        let memory = CreateCompatibleDC(source);
        let picture = CreateCompatibleBitmap(source, area.width, area.height);
        let previous = SelectObject(memory, picture);
        let is_copied = BitBlt(memory, 0, 0, area.width, area.height, source, area.left, area.top, COPY_SCREEN) != 0;
        SelectObject(memory, previous);
        let bitmap = if is_copied { Bitmap::from_picture(picture) } else { None };
        DeleteObject(picture);
        DeleteDC(memory);
        bitmap
    };
    from_bytes(bitmap?.png()?)
}

/// The picture as an address for the page, not larger than `PREVIEW_SIZE`. Empty for a damaged picture.
pub fn preview(bytes: &[u8]) -> String {
    let address = |bytes: &[u8]| format!("data:image/png;base64,{}", base64(bytes));
    let Some(bitmap) = Bitmap::load(bytes) else { return String::new() };
    let (width, height) = bitmap.size();
    let scale = (f64::from(PREVIEW_SIZE.0) / f64::from(width)).min(f64::from(PREVIEW_SIZE.1) / f64::from(height));
    if scale >= 1.0 {
        return address(bytes);
    }
    let small_size = |size: u32| ((f64::from(size) * scale).round() as i32).max(1);
    let (small_width, small_height) = (small_size(width), small_size(height));
    let (mut small, mut graphics) = (0, 0);
    let small = unsafe {
        let status = GdipCreateBitmapFromScan0(small_width, small_height, 0, FORMAT_ARGB, std::ptr::null_mut(), &mut small);
        let Some(small) = Bitmap::of(status, small) else { return String::new() };
        GdipGetImageGraphicsContext(small.0, &mut graphics);
        GdipSetInterpolationMode(graphics, HIGH_QUALITY);
        GdipDrawImageRect(graphics, bitmap.0, 0.0, 0.0, small_width as f32, small_height as f32);
        GdipDeleteGraphics(graphics);
        small
    };
    small.png().map(|bytes| address(&bytes)).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::png::png;

    #[test]
    fn a_png_is_read_and_its_end_is_found() {
        let file = png(3, 2, &[200; 24]).unwrap();
        let longer = [file.as_slice(), &[0; 4]].concat();
        assert_eq!((png_size(&longer), png_size(&file[..file.len() - 1]), png_size(&[1; 50])), (Some(file.len()), None, None));
        let picture = from_bytes(file.clone()).unwrap();
        assert_eq!((picture.info.width, picture.info.height, haribol_core::clipboard_files::is_hash(&picture.info.hash)), (3, 2, true));
        assert_eq!((from_bytes(vec![1; 50]), preview(&[1; 50])), (None, String::new()));
        assert!(preview(&file).starts_with("data:image/png;base64,iVBOR"));
    }

    #[test]
    fn a_large_picture_gets_a_small_preview() {
        let file = png(2000, 700, &vec![90; 2000 * 700 * 4]).unwrap();
        let address = preview(&file);
        let small = haribol_core::png::from_base64(address.strip_prefix("data:image/png;base64,").unwrap()).unwrap();
        let picture = from_bytes(small).unwrap();
        assert_eq!((picture.info.width, picture.info.height), (1000, 350));
    }
}
