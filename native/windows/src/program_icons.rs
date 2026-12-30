//! The icons of programs in the size of the dock, from the files of the programs. The icon that a window tells has 32 pixels, so it is not sharp in the dock.
//! The files are read on an own thread, once for each program and size, so a slow disk does not hold the dock back.

use crate::input_api::PostThreadMessageW;
use crate::paint::{icon_pixels, IconPicture};
use crate::clipboard_image::icon_pixels_of;
use crate::programs::store_logo;
use haribol_core::icon_file::best_icon;
use std::collections::HashMap;
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::mpsc;

const WM_APP: u32 = 0x8000;
const LOAD_LIBRARY_AS_DATAFILE: u32 = 0x2;
const LOAD_LIBRARY_AS_IMAGE_RESOURCE: u32 = 0x20;
const RT_ICON: usize = 3;
const RT_GROUP_ICON: usize = 14;
/// The version of the icon format that Windows wants.
const ICON_VERSION: u32 = 0x0003_0000;

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryExW(path: *const u16, file: isize, flags: u32) -> isize;
    fn FreeLibrary(module: isize) -> i32;
    fn EnumResourceNamesW(module: isize, kind: usize, callback: unsafe extern "system" fn(isize, usize, usize, isize) -> i32, value: isize) -> i32;
    fn FindResourceW(module: isize, name: usize, kind: usize) -> isize;
    fn SizeofResource(module: isize, resource: isize) -> u32;
    fn LoadResource(module: isize, resource: isize) -> isize;
    fn LockResource(data: isize) -> *const u8;
}

#[link(name = "user32")]
extern "system" {
    fn CreateIconFromResourceEx(bytes: *const u8, size: u32, is_icon: i32, version: u32, width: i32, height: i32, flags: u32) -> isize;
    fn PrivateExtractIconsW(path: *const u16, index: i32, width: i32, height: i32, icons: *mut isize, numbers: *mut u32, count: u32, flags: u32) -> u32;
    fn DestroyIcon(icon: isize) -> i32;
}

unsafe fn resource(module: isize, name: usize, kind: usize) -> Option<Vec<u8>> {
    let found = FindResourceW(module, name, kind);
    if found == 0 {
        return None;
    }
    let (size, bytes) = (SizeofResource(module, found) as usize, LockResource(LoadResource(module, found)));
    (size > 0 && !bytes.is_null()).then(|| std::slice::from_raw_parts(bytes, size).to_vec())
}

/// Keeps the list of the first icon of the file, the one that Explorer shows, and ends the search.
unsafe extern "system" fn on_icon(module: isize, kind: usize, name: usize, value: isize) -> i32 {
    // The name is only valid here: it can be a text.
    *(value as *mut Option<Vec<u8>>) = resource(module, name, kind);
    0
}

/// The first icon of the file in the best size for `side`, and that size. The caller destroys it.
fn icon_of_file(path: &str, side: i32) -> Option<(isize, i32)> {
    let path: Vec<u16> = path.encode_utf16().chain([0]).collect();
    unsafe {
        let module = LoadLibraryExW(path.as_ptr(), 0, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE);
        if module != 0 {
            let mut directory: Option<Vec<u8>> = None;
            EnumResourceNamesW(module, RT_GROUP_ICON, on_icon, (&mut directory as *mut Option<Vec<u8>>).cast::<c_void>() as isize);
            let choice = directory.and_then(|directory| best_icon(&directory, side));
            let icon = choice.and_then(|choice| {
                let bytes = resource(module, usize::from(choice.number), RT_ICON)?;
                let icon = CreateIconFromResourceEx(bytes.as_ptr(), bytes.len() as u32, 1, ICON_VERSION, choice.side, choice.side, 0);
                (icon != 0).then_some((icon, choice.side))
            });
            FreeLibrary(module);
            if icon.is_some() {
                return icon;
            }
        }
        // Windows keeps the icons of some of its own programs in another file and finds them here.
        let mut icon = 0isize;
        let found = PrivateExtractIconsW(path.as_ptr(), 0, 48, 48, &mut icon, std::ptr::null_mut(), 1, 0);
        (found == 1 && icon != 0).then_some((icon, 48))
    }
}

/// Between an app of the Store and its program file. No file name can have it.
pub(crate) const APP_END: char = '|';

/// The picture of the icon of a program, not larger than `side`. None for a file without an icon. For an app of the Store the text is `app|file`: its logo comes from its package, and only without one from the file.
pub(crate) fn load(path: &str, side: i32) -> Option<IconPicture> {
    let (app, path) = path.split_once(APP_END).unwrap_or(("", path));
    if let Some(logo) = Some(app).filter(|app| !app.is_empty()).and_then(|app| store_logo(app, side)) {
        let pixels = std::fs::read(logo).ok().and_then(|bytes| icon_pixels_of(&bytes));
        if let Some(picture) = pixels.and_then(|(own_side, pixels)| IconPicture::from_pixels(pixels, own_side, side)) {
            return Some(picture);
        }
    }
    if path.is_empty() {
        return None;
    }
    let (icon, own_side) = icon_of_file(path, side)?;
    let pixels = icon_pixels(icon, own_side);
    unsafe { DestroyIcon(icon) };
    IconPicture::from_pixels(pixels?, own_side, side)
}

type Answer = (String, i32, Option<IconPicture>);

/// The icons that the dock knows. The thread that reads the files ends when this value is dropped.
pub(crate) struct ProgramIcons {
    orders: mpsc::Sender<(String, i32)>,
    answers: mpsc::Receiver<Answer>,
    /// For each program and size. None: the file has no icon, or it is not read yet.
    known: HashMap<(String, i32), Option<Rc<IconPicture>>>,
}

impl ProgramIcons {
    /// `thread_id`: the thread that gets a message when an icon is ready.
    pub(crate) fn start(thread_id: u32) -> ProgramIcons {
        let (orders, receiver) = mpsc::channel::<(String, i32)>();
        let (sender, answers) = mpsc::channel::<Answer>();
        std::thread::spawn(move || {
            for (path, side) in receiver {
                let picture = load(&path, side);
                if sender.send((path, side, picture)).is_err() {
                    return;
                }
                unsafe { PostThreadMessageW(thread_id, WM_APP, 0, 0) };
            }
        });
        ProgramIcons { orders, answers, known: HashMap::new() }
    }

    /// The icon of a program, or None and it is on its way.
    pub(crate) fn of(&mut self, path: &str, side: i32) -> Option<Rc<IconPicture>> {
        if let Some(picture) = self.known.get(&(path.to_string(), side)) {
            return picture.clone();
        }
        // The size changes only with the settings of the dock.
        self.known.retain(|(_, known_side), _| *known_side == side);
        self.known.insert((path.to_string(), side), None);
        let _ = self.orders.send((path.to_string(), side));
        None
    }

    /// Takes the icons that are ready. True when there was one.
    pub(crate) fn take_ready(&mut self) -> bool {
        let mut is_new = false;
        for (path, side, picture) in self.answers.try_iter() {
            if let (Some(place), Some(picture)) = (self.known.get_mut(&(path, side)), picture) {
                *place = Some(Rc::new(picture));
                is_new = true;
            }
        }
        is_new
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    #[test]
    fn a_program_gives_its_icon_in_the_wanted_size() {
        let windows = std::env::var("WINDIR").unwrap();
        for program in ["explorer.exe", "System32\\notepad.exe", "System32\\cmd.exe"] {
            let picture = load(&format!("{windows}\\{program}"), 60).unwrap_or_else(|| panic!("{program}"));
            assert!((32..=60).contains(&picture.side), "{program}: {}", picture.side);
        }
        assert_eq!(load(&format!("{windows}\\explorer.exe"), 60).map(|picture| picture.side), Some(60));
        assert!(load(&format!("{windows}\\no such program.exe"), 60).is_none());
        assert!(load(&format!("{windows}\\win.ini"), 60).is_none());
    }

    #[test]
    fn an_app_of_the_store_gives_the_logo_of_its_package() {
        let apps = crate::programs::system_apps().unwrap();
        let names = apps.iter().filter_map(|app| app.path.strip_prefix(crate::programs::APPS_FOLDER)).filter(|name| name.contains('!'));
        // Not each app has such a logo, and a Windows without the Store has none.
        for (name, logo) in names.filter_map(|name| Some((name, store_logo(name, 60)?))) {
            let picture = load(&format!("{name}{APP_END}"), 60).unwrap_or_else(|| panic!("{name}: {}", logo.display()));
            assert!((16..=60).contains(&picture.side), "{name}: {}", picture.side);
        }
        let explorer = format!("no.such.app!App{APP_END}{}\\explorer.exe", std::env::var("WINDIR").unwrap());
        assert_eq!(load(&explorer, 60).map(|picture| picture.side), Some(60), "without a logo the file has the icon");
        assert!(load(&format!("no.such.app!App{APP_END}"), 60).is_none());
        assert_eq!(crate::programs::store_app_of(0), None);
    }

    #[test]
    fn an_icon_is_read_once_and_comes_later() {
        let mut icons = ProgramIcons::start(0);
        let path = format!("{}\\explorer.exe", std::env::var("WINDIR").unwrap());
        assert!(icons.of(&path, 48).is_none());
        let started = Instant::now();
        while !icons.take_ready() && started.elapsed() < Duration::from_secs(5) {
            std::thread::sleep(Duration::from_millis(5));
        }
        let first = icons.of(&path, 48).unwrap();
        assert!(Rc::ptr_eq(&first, &icons.of(&path, 48).unwrap()));
        // Another size is another picture, and the old one goes.
        assert!(icons.of(&path, 64).is_none() && icons.known.len() == 1);
    }
}