//! A picture with transparency for an own window of Haribol: round boxes, shadows, text and icons, drawn with GDI+ and shown through a layered window.
//! It follows `lib/LayeredPaint.ahk`. Colors are 0xAARRGGBB. A value of this module belongs to the thread that made it.

// The place and the size of a box are four numbers, so the drawing functions have many arguments.
#![allow(clippy::too_many_arguments)]

use crate::api::Hwnd;
use crate::paint_api::*;
use crate::window_api::Point;
use std::collections::HashMap;
use std::sync::{Once, OnceLock};

pub(crate) fn start() {
    static STARTED: Once = Once::new();
    STARTED.call_once(|| unsafe {
        let (mut token, input) = (0usize, StartupInput { version: 1, debug_callback: 0, no_background_thread: 0, no_external_codecs: 0 });
        GdiplusStartup(&mut token, &input, std::ptr::null_mut());
    });
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

/// Adds a box with round corners to a path.
unsafe fn add_round(path: isize, left: f64, top: f64, right: f64, bottom: f64, radius: f64) {
    if right <= left || bottom <= top {
        return;
    }
    let radius = radius.min((right - left) / 2.0).min((bottom - top) / 2.0);
    let corners = [(left, top, 180.0), (right, top, 270.0), (right, bottom, 0.0), (left, bottom, 90.0)];
    for (place, (x, y, angle)) in corners.into_iter().enumerate() {
        if radius > 0.0 {
            let corner_left = if place == 1 || place == 2 { x - 2.0 * radius } else { x };
            let corner_top = if place >= 2 { y - 2.0 * radius } else { y };
            GdipAddPathArc(path, corner_left as f32, corner_top as f32, (2.0 * radius) as f32, (2.0 * radius) as f32, angle, 90.0);
        } else {
            GdipAddPathLine(path, x as f32, y as f32, x as f32, y as f32);
        }
    }
    GdipClosePathFigure(path);
}

/// Adds a box with its own radius at each corner, clockwise from the top left corner.
unsafe fn add_round_corners(path: isize, left: f64, top: f64, right: f64, bottom: f64, radii: [f64; 4]) {
    if right <= left || bottom <= top {
        return;
    }
    let limit = ((right - left) / 2.0).min((bottom - top) / 2.0);
    let corners = [(left, top, 180.0), (right, top, 270.0), (right, bottom, 0.0), (left, bottom, 90.0)];
    for (place, (x, y, angle)) in corners.into_iter().enumerate() {
        let radius = radii[place].min(limit);
        if radius > 0.0 {
            let corner_left = if place == 1 || place == 2 { x - 2.0 * radius } else { x };
            let corner_top = if place >= 2 { y - 2.0 * radius } else { y };
            GdipAddPathArc(path, corner_left as f32, corner_top as f32, (2.0 * radius) as f32, (2.0 * radius) as f32, angle, 90.0);
        } else {
            GdipAddPathLine(path, x as f32, y as f32, x as f32, y as f32);
        }
    }
    GdipClosePathFigure(path);
}

/// A path of a box with round corners. The caller deletes it.
unsafe fn round_path(left: f64, top: f64, right: f64, bottom: f64, radius: f64) -> isize {
    let mut path = 0isize;
    GdipCreatePath(0, &mut path);
    add_round(path, left, top, right, bottom, radius);
    path
}

/// The pictures of `assets` with the eight workspaces. `assets/AGENTS.md` has their layout. Only one thread draws each of them.
#[derive(Clone, Copy)]
pub enum WorkspacePicture {
    TrayArrow,
    OverviewButton,
}

impl WorkspacePicture {
    /// One picture for each workspace; they stay for the whole run. Each has its own bitmap, because GDI+ gives the color to the whole bitmap at each drawing.
    fn images(self) -> [isize; 8] {
        static IMAGES: [OnceLock<[isize; 8]>; 2] = [OnceLock::new(), OnceLock::new()];
        let bytes: &[u8] = match self {
            WorkspacePicture::TrayArrow => include_bytes!("../../../assets/workspace-tray-arrow.png"),
            WorkspacePicture::OverviewButton => include_bytes!("../../../assets/workspace-overview-button.png"),
        };
        *IMAGES[self as usize].get_or_init(|| unsafe {
            start();
            let (mut sheet, mut images) = (0isize, [0isize; 8]);
            // The small stream is never released.
            GdipCreateBitmapFromStream(SHCreateMemStream(bytes.as_ptr(), bytes.len() as u32), &mut sheet);
            for (place, image) in images.iter_mut().enumerate() {
                GdipCloneBitmapAreaI(place as i32 * 144, 0, 144, 288, FORMAT_PARGB, sheet, image);
            }
            GdipDisposeImage(sheet);
            images
        })
    }
}

pub struct Canvas {
    pub width: i32,
    pub height: i32,
    screen: isize,
    memory: isize,
    picture: isize,
    /// The address of the pixels. The picture owns them.
    #[cfg(test)]
    pixels: *const u8,
    previous: isize,
    image: isize,
    graphics: isize,
    family: isize,
    /// By size in pixels and bold.
    fonts: HashMap<(i32, bool), isize>,
    /// By align: 0 is the start of the box, 1 is the middle.
    formats: HashMap<i32, isize>,
}

impl Canvas {
    pub fn new(width: i32, height: i32) -> Canvas {
        start();
        let (width, height) = (width.max(1), height.max(1));
        unsafe {
            // A negative height: the first line is the top one.
            let header = BitmapHeader { size: 40, width, height: -height, planes: 1, bit_count: 32, ..BitmapHeader::default() };
            let screen = GetDC(0);
            let memory = CreateCompatibleDC(screen);
            let mut pixels: *mut u8 = std::ptr::null_mut();
            let picture = CreateDIBSection(memory, &header, 0, &mut pixels, 0, 0);
            let previous = SelectObject(memory, picture);
            let (mut image, mut graphics) = (0isize, 0isize);
            GdipCreateBitmapFromScan0(width, height, width * 4, FORMAT_PARGB, pixels, &mut image);
            GdipGetImageGraphicsContext(image, &mut graphics);
            // Smooth edges, the best scaling of pictures, half pixel places, smooth text without colored edges.
            GdipSetSmoothingMode(graphics, 4);
            GdipSetInterpolationMode(graphics, 7);
            GdipSetPixelOffsetMode(graphics, 4);
            GdipSetTextRenderingHint(graphics, 4);
            Canvas { width, height, screen, memory, picture, #[cfg(test)] pixels, previous, image, graphics, family: 0, fonts: HashMap::new(), formats: HashMap::new() }
        }
    }

    /// A copy of the pixels: blue, green, red and alpha, each color already multiplied by alpha.
    #[cfg(test)]
    pub(crate) fn pixels(&self) -> Vec<u8> {
        unsafe {
            GdiFlush();
            std::slice::from_raw_parts(self.pixels, (self.width * self.height * 4) as usize).to_vec()
        }
    }

    pub fn clear(&self) {
        unsafe { GdipGraphicsClear(self.graphics, 0) };
    }

    unsafe fn fill_path(&self, path: isize, color: u32) {
        let mut brush = 0isize;
        GdipCreateSolidFill(color, &mut brush);
        GdipFillPath(self.graphics, brush, path);
        GdipDeleteBrush(brush);
        GdipDeletePath(path);
    }

    /// A box without its hole. The boxes are `[left, top, right, bottom]`; the radii go clockwise from the top left corner.
    pub fn fill_ring(&self, outer: [i32; 4], outer_radii: [i32; 4], hole: [i32; 4], hole_radii: [i32; 4], color: u32) {
        unsafe {
            let mut path = 0isize;
            GdipCreatePath(0, &mut path);
            add_round_corners(path, f64::from(outer[0]), f64::from(outer[1]), f64::from(outer[2]), f64::from(outer[3]), outer_radii.map(f64::from));
            add_round_corners(path, f64::from(hole[0]), f64::from(hole[1]), f64::from(hole[2]), f64::from(hole[3]), hole_radii.map(f64::from));
            self.fill_path(path, color);
        }
    }

    pub fn fill_round(&self, left: f64, top: f64, width: f64, height: f64, radius: f64, color: u32) {
        unsafe { self.fill_path(round_path(left, top, left + width, top + height, radius), color) };
    }

    /// From the first color at the top to the second color at the bottom.
    pub fn fill_round_gradient(&self, left: f64, top: f64, width: f64, height: f64, radius: f64, first_color: u32, second_color: u32) {
        self.fill_round_blend(left, top, width, height, radius, first_color, second_color, true);
    }

    /// From the first color at the top to the second color at the bottom, or with `is_down` false from the left to the right.
    #[allow(clippy::too_many_arguments)]
    pub fn fill_round_blend(&self, left: f64, top: f64, width: f64, height: f64, radius: f64, first_color: u32, second_color: u32, is_down: bool) {
        unsafe {
            let path = round_path(left, top, left + width, top + height, radius);
            let (rect, mut brush) = (RectF { x: left as f32, y: top as f32, width: width as f32, height: height as f32 }, 0isize);
            GdipCreateLineBrushFromRect(&rect, first_color, second_color, i32::from(is_down), 3, &mut brush);
            GdipFillPath(self.graphics, brush, path);
            GdipDeleteBrush(brush);
            GdipDeletePath(path);
        }
    }

    pub fn stroke_round(&self, left: f64, top: f64, width: f64, height: f64, radius: f64, color: u32, thickness: f64) {
        unsafe {
            let (path, mut pen) = (round_path(left, top, left + width, top + height, radius), 0isize);
            GdipCreatePen1(color, thickness as f32, 2, &mut pen);
            GdipDrawPath(self.graphics, pen, path);
            GdipDeletePen(pen);
            GdipDeletePath(path);
        }
    }

    /// A line through these points, for example an arrow.
    pub fn stroke_line(&self, points: &[(f64, f64)], color: u32, thickness: f64) {
        unsafe {
            let (mut path, mut pen) = (0isize, 0isize);
            GdipCreatePath(0, &mut path);
            for pair in points.windows(2) {
                GdipAddPathLine(path, pair[0].0 as f32, pair[0].1 as f32, pair[1].0 as f32, pair[1].1 as f32);
            }
            GdipCreatePen1(color, thickness as f32, 2, &mut pen);
            GdipDrawPath(self.graphics, pen, path);
            GdipDeletePen(pen);
            GdipDeletePath(path);
        }
    }

    /// A soft shadow around a round box, a little lower than the box. `alpha` is from 0 to 255.
    pub fn shadow(&self, left: f64, top: f64, width: f64, height: f64, radius: f64, spread: i32, alpha: f64) {
        let ring = |step: i32| (left - f64::from(step), top - f64::from(step) + f64::from(spread) / 3.0, left + width + f64::from(step), top - f64::from(step) + f64::from(spread) / 3.0 + height + 2.0 * f64::from(step));
        let mut light = 1.0f64;
        for step in (1..=spread).rev() {
            let fade = (1.0 - f64::from(step) / f64::from(spread + 1)).powi(2);
            light *= 1.0 - (alpha * fade / f64::from(spread) * 2.0).round() / 255.0;
            unsafe {
                // A ring: the outer box and the inner box in one path leave the inside empty.
                let outer = ring(step);
                let path = round_path(outer.0, outer.1, outer.2, outer.3, radius + f64::from(step));
                if step > 1 {
                    let inner = ring(step - 1);
                    add_round(path, inner.0, inner.1, inner.2, inner.3, radius + f64::from(step - 1));
                }
                self.fill_path(path, (((1.0 - light) * 255.0).round() as u32) << 24);
            }
        }
    }

    /// One workspace of a picture with eight: the fixed part, then the white part in the color (RRGGBB). It follows `LayeredCanvas.DrawWorkspacePicture`.
    pub fn draw_workspace_picture(&self, picture: WorkspacePicture, workspace: u8, color: u32, left: f64, top: f64, size: f64) {
        let channel = |shift: u32| (color >> shift & 255) as f32 / 255.0;
        // A color matrix that multiplies red, green and blue.
        let mut matrix = [0f32; 25];
        (matrix[0], matrix[6], matrix[12], matrix[18], matrix[24]) = (channel(16), channel(8), channel(0), 1.0, 1.0);
        let image = picture.images()[usize::from(workspace.clamp(1, 8)) - 1];
        unsafe {
            let mut attributes = 0isize;
            GdipCreateImageAttributes(&mut attributes);
            GdipSetImageAttributesColorMatrix(attributes, 1, 1, matrix.as_ptr(), 0, 0);
            for (row, attributes) in [(8.0, 0), (152.0, attributes)] {
                GdipDrawImageRectRect(self.graphics, image, left as f32, top as f32, size as f32, size as f32, 8.0, row, 128.0, 128.0, 2, attributes, 0, 0);
            }
            GdipDisposeImageAttributes(attributes);
        }
    }

    /// An icon of the picture, for example for the tray. The caller destroys it with DestroyIcon. 0 when Windows makes none.
    pub fn icon(&self) -> isize {
        let mut icon = 0isize;
        unsafe { GdipCreateHICONFromBitmap(self.image, &mut icon) };
        icon
    }

    pub fn draw_image(&self, image: isize, left: f64, top: f64, width: f64, height: f64) {
        unsafe { GdipDrawImageRect(self.graphics, image, left as f32, top as f32, width as f32, height as f32) };
    }

    /// The font of the texts that come after it. An unknown name gives Segoe UI.
    pub fn set_font(&mut self, name: &str) {
        unsafe {
            for (_, font) in self.fonts.drain() {
                GdipDeleteFont(font);
            }
            if self.family != 0 {
                GdipDeleteFontFamily(self.family);
            }
            self.family = 0;
            if GdipCreateFontFamilyFromName(wide(name).as_ptr(), 0, &mut self.family) != 0 {
                self.family = 0;
            }
        }
    }

    fn font(&mut self, size: i32, bold: bool) -> isize {
        if self.family == 0 {
            unsafe { GdipCreateFontFamilyFromName(wide("Segoe UI").as_ptr(), 0, &mut self.family) };
        }
        let family = self.family;
        *self.fonts.entry((size, bold)).or_insert_with(|| {
            let mut font = 0isize;
            // Style 1 is bold. Unit 2 is the pixel.
            unsafe { GdipCreateFont(family, size as f32, i32::from(bold), 2, &mut font) };
            font
        })
    }

    fn format(&mut self, align: i32) -> isize {
        *self.formats.entry(align).or_insert_with(|| {
            let mut format = 0isize;
            unsafe {
                // One line. In the middle of the height. Three dots at the end of a long text.
                GdipCreateStringFormat(0x1000, 0, &mut format);
                GdipSetStringFormatAlign(format, align);
                GdipSetStringFormatLineAlign(format, 1);
                GdipSetStringFormatTrimming(format, 3);
            }
            format
        })
    }

    /// `centered`: in the middle of the box, else at its left side. `size` is the height of the letters in pixels.
    pub fn draw_text(&mut self, text: &str, left: f64, top: f64, width: f64, height: f64, color: u32, size: i32, centered: bool, bold: bool) {
        let (format, font, text) = (self.format(i32::from(centered)), self.font(size, bold), wide(text));
        unsafe {
            let (rect, mut brush) = (RectF { x: left as f32, y: top as f32, width: width as f32, height: height as f32 }, 0isize);
            GdipCreateSolidFill(color, &mut brush);
            GdipDrawString(self.graphics, text.as_ptr(), -1, font, &rect, format, brush);
            GdipDeleteBrush(brush);
        }
    }

    pub fn text_width(&mut self, text: &str, size: i32) -> f64 {
        self.measure(text, size, false)
    }

    pub fn measure(&mut self, text: &str, size: i32, bold: bool) -> f64 {
        let (format, font, text) = (self.format(0), self.font(size, bold), wide(text));
        let (rect, mut bounds) = (RectF { x: 0.0, y: 0.0, width: 4000.0, height: 200.0 }, RectF::default());
        unsafe { GdipMeasureString(self.graphics, text.as_ptr(), -1, font, &rect, format, &mut bounds, std::ptr::null_mut(), std::ptr::null_mut()) };
        f64::from(bounds.width).ceil()
    }

    /// Shows the picture in a layered window, at this place of the screen. `opacity` is from 0 to 255.
    pub fn commit(&self, hwnd: Hwnd, x: i32, y: i32, opacity: u8) -> bool {
        let (size, place, source) = (Size { width: self.width, height: self.height }, Point { x, y }, Point { x: 0, y: 0 });
        // Over the windows behind it, with the alpha of each pixel.
        let blend = [0u8, 0, opacity, 1];
        unsafe { UpdateLayeredWindow(hwnd, self.screen, &place, &size, self.memory, &source, 0, &blend, ULW_ALPHA) != 0 }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        unsafe {
            for font in self.fonts.values() {
                GdipDeleteFont(*font);
            }
            for format in self.formats.values() {
                GdipDeleteStringFormat(*format);
            }
            if self.family != 0 {
                GdipDeleteFontFamily(self.family);
            }
            GdipDeleteGraphics(self.graphics);
            GdipDisposeImage(self.image);
            SelectObject(self.memory, self.previous);
            DeleteObject(self.picture);
            DeleteDC(self.memory);
            ReleaseDC(0, self.screen);
        }
    }
}

/// The pixels of an icon at this size: red, green, blue and alpha for each pixel, the top line first. 0 is the icon of a program without an own icon.
/// Windows draws the icon two times, on black and on white. The difference tells the transparency of each pixel, also for an old icon that has only a mask.
pub fn icon_pixels(icon: isize, size: i32) -> Option<Vec<u8>> {
    if size <= 0 {
        return None;
    }
    let icon = if icon == 0 { unsafe { LoadIconW(0, IDI_APPLICATION) } } else { icon };
    let count = (size * size * 4) as usize;
    let draw = |background: u8| unsafe {
        let header = BitmapHeader { size: 40, width: size, height: -size, planes: 1, bit_count: 32, ..BitmapHeader::default() };
        let memory = CreateCompatibleDC(0);
        let mut pixels: *mut u8 = std::ptr::null_mut();
        let picture = CreateDIBSection(memory, &header, 0, &mut pixels, 0, 0);
        if picture == 0 || pixels.is_null() {
            DeleteDC(memory);
            return None;
        }
        let previous = SelectObject(memory, picture);
        std::slice::from_raw_parts_mut(pixels, count).fill(background);
        let is_drawn = DrawIconEx(memory, 0, 0, icon, size, size, 0, 0, DI_NORMAL) != 0;
        GdiFlush();
        let copy = std::slice::from_raw_parts(pixels, count).to_vec();
        SelectObject(memory, previous);
        DeleteObject(picture);
        DeleteDC(memory);
        is_drawn.then_some(copy)
    };
    let (on_black, on_white) = (draw(0)?, draw(255)?);
    let mut rgba = vec![0u8; count];
    for place in (0..count).step_by(4) {
        // The pixels of Windows are blue, green, red. On white a pixel is lighter by the part of the background that shows through.
        let through = (0..3).map(|color| i32::from(on_white[place + color]) - i32::from(on_black[place + color])).max().unwrap_or(0).clamp(0, 255);
        let alpha = 255 - through;
        if alpha > 0 {
            for color in 0..3 {
                rgba[place + 2 - color] = (i32::from(on_black[place + color]) * 255 / alpha).min(255) as u8;
            }
            rgba[place + 3] = alpha as u8;
        }
    }
    Some(rgba)
}

/// The picture of an icon of Windows, ready for a canvas, and a pale copy for a minimized window.
pub struct IconPicture {
    /// The icon that the picture came from. 0 for an icon from a program file.
    pub icon: isize,
    /// The width of the picture.
    pub side: i32,
    pub image: isize,
    pub pale: isize,
    // The two images use these pixels, so they live as long as the images.
    _pixels: Vec<u8>,
    _pale_pixels: Vec<u8>,
}

impl IconPicture {
    /// From the pixels of `icon_pixels`. A picture that is larger than `most` is made smaller once here, so each frame of the dock has less work.
    pub fn from_pixels(mut pixels: Vec<u8>, side: i32, most: i32) -> Option<IconPicture> {
        if side <= 0 || most <= 0 || pixels.len() != (side * side * 4) as usize {
            return None;
        }
        start();
        pixels.as_chunks_mut::<4>().0.iter_mut().for_each(|pixel| pixel.swap(0, 2));
        let mut pale_pixels = pixels.clone();
        pale_pixels.iter_mut().skip(3).step_by(4).for_each(|alpha| *alpha = (f64::from(*alpha) * 0.45) as u8);
        let mut picture = IconPicture { icon: 0, side: side.min(most), image: 0, pale: 0, _pixels: pixels, _pale_pixels: pale_pixels };
        unsafe {
            GdipCreateBitmapFromScan0(side, side, side * 4, FORMAT_ARGB, picture._pixels.as_mut_ptr(), &mut picture.image);
            GdipCreateBitmapFromScan0(side, side, side * 4, FORMAT_ARGB, picture._pale_pixels.as_mut_ptr(), &mut picture.pale);
            if side > most {
                for image in [&mut picture.image, &mut picture.pale] {
                    let (mut small, mut graphics) = (0isize, 0isize);
                    GdipCreateBitmapFromScan0(most, most, 0, FORMAT_ARGB, std::ptr::null_mut(), &mut small);
                    if small == 0 || GdipGetImageGraphicsContext(small, &mut graphics) != 0 {
                        GdipDisposeImage(small);
                        continue;
                    }
                    GdipSetInterpolationMode(graphics, 7);
                    GdipSetPixelOffsetMode(graphics, 4);
                    GdipDrawImageRect(graphics, *image, 0.0, 0.0, most as f32, most as f32);
                    GdipDeleteGraphics(graphics);
                    GdipDisposeImage(*image);
                    *image = small;
                }
            }
        }
        (picture.image != 0).then_some(picture)
    }

    /// GDI+ loses the transparency of modern icons, so the pixels of an icon with transparency are read directly. Old icons have no transparency in their pixels: GDI+ is right for them.
    pub fn new(icon: isize) -> Option<IconPicture> {
        start();
        let mut info = IconInfo::default();
        if icon == 0 || unsafe { GetIconInfo(icon, &mut info) } == 0 {
            return None;
        }
        let mut picture = IconPicture { icon, side: 0, image: 0, pale: 0, _pixels: Vec::new(), _pale_pixels: Vec::new() };
        unsafe {
            let mut bitmap: BitmapInfo = std::mem::zeroed();
            if info.color != 0 && GetObjectW(info.color, std::mem::size_of::<BitmapInfo>() as i32, &mut bitmap as *mut BitmapInfo as *mut std::ffi::c_void) != 0 && bitmap.bits_pixel == 32 && bitmap.width > 0 && bitmap.height > 0 {
                let (width, height) = (bitmap.width, bitmap.height);
                picture.side = width;
                let mut header = BitmapHeader { size: 40, width, height: -height, planes: 1, bit_count: 32, ..BitmapHeader::default() };
                let mut pixels = vec![0u8; (width * height * 4) as usize];
                let screen = GetDC(0);
                GetDIBits(screen, info.color, 0, height as u32, pixels.as_mut_ptr(), &mut header, 0);
                ReleaseDC(0, screen);
                // Each pixel is blue, green, red, alpha.
                if pixels.iter().skip(3).step_by(4).any(|alpha| *alpha != 0) {
                    let mut pale_pixels = pixels.clone();
                    pale_pixels.iter_mut().skip(3).step_by(4).for_each(|alpha| *alpha = (f64::from(*alpha) * 0.45) as u8);
                    GdipCreateBitmapFromScan0(width, height, width * 4, FORMAT_ARGB, pixels.as_mut_ptr(), &mut picture.image);
                    GdipCreateBitmapFromScan0(width, height, width * 4, FORMAT_ARGB, pale_pixels.as_mut_ptr(), &mut picture.pale);
                    picture._pixels = pixels;
                    picture._pale_pixels = pale_pixels;
                }
            }
            if picture.image == 0 {
                GdipCreateBitmapFromHICON(icon, &mut picture.image);
            }
            for object in [info.mask, info.color] {
                if object != 0 {
                    DeleteObject(object);
                }
            }
        }
        (picture.image != 0).then_some(picture)
    }
}

impl Drop for IconPicture {
    fn drop(&mut self) {
        unsafe {
            for image in [self.image, self.pale] {
                if image != 0 {
                    GdipDisposeImage(image);
                }
            }
        }
    }
}
