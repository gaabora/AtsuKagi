//! The Windows side of the quick panel of the overview: the icon of a target, and the dialog in which the user picks a new program, folder or file.

use crate::api::Hwnd;
use crate::input::InputMessage;
use std::ffi::c_void;
use std::sync::mpsc;

const SHGFI_ICON: u32 = 0x100;
const SHGFI_LARGEICON: u32 = 0;
const OFN_OVERWRITEPROMPT: u32 = 0x2;
const OFN_HIDEREADONLY: u32 = 0x4;
const OFN_NOCHANGEDIR: u32 = 0x8;
const OFN_PATHMUSTEXIST: u32 = 0x800;
const OFN_FILEMUSTEXIST: u32 = 0x1000;
const OFN_EXPLORER: u32 = 0x80000;
const BIF_RETURNONLYFSDIRS: u32 = 0x1;
const BIF_NEWDIALOGSTYLE: u32 = 0x40;
const COINIT_APARTMENTTHREADED: u32 = 0x2;
const PATH_SIZE: usize = 1024;

#[repr(C)]
struct FileInfo {
    icon: isize,
    icon_index: i32,
    attributes: u32,
    display_name: [u16; 260],
    type_name: [u16; 80],
}

/// OPENFILENAMEW.
#[repr(C)]
struct OpenFileName {
    size: u32,
    owner: Hwnd,
    instance: isize,
    filter: *const u16,
    custom_filter: *mut u16,
    custom_filter_size: u32,
    filter_index: u32,
    file: *mut u16,
    file_size: u32,
    file_title: *mut u16,
    file_title_size: u32,
    initial_folder: *const u16,
    title: *const u16,
    flags: u32,
    file_offset: u16,
    file_extension: u16,
    default_extension: *const u16,
    custom_data: isize,
    hook: *const c_void,
    template_name: *const u16,
    reserved_pointer: *mut c_void,
    reserved: u32,
    flags_ex: u32,
}

/// BROWSEINFOW.
#[repr(C)]
struct BrowseInfo {
    owner: Hwnd,
    root: *const c_void,
    display_name: *mut u16,
    title: *const u16,
    flags: u32,
    callback: *const c_void,
    callback_value: isize,
    image: i32,
}

#[link(name = "shell32")]
extern "system" {
    fn SHGetFileInfoW(path: *const u16, attributes: u32, info: *mut FileInfo, info_size: u32, flags: u32) -> usize;
    fn SHBrowseForFolderW(info: *mut BrowseInfo) -> *mut c_void;
    fn SHGetPathFromIDListW(list: *const c_void, path: *mut u16) -> i32;
}

#[link(name = "comdlg32")]
extern "system" {
    fn GetOpenFileNameW(request: *mut OpenFileName) -> i32;
    fn GetSaveFileNameW(request: *mut OpenFileName) -> i32;
}

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *const c_void, model: u32) -> i32;
    fn CoUninitialize();
    fn CoTaskMemFree(memory: *mut c_void);
}

#[link(name = "user32")]
extern "system" {
    fn DestroyIcon(icon: isize) -> i32;
    fn FindWindowW(class_name: *const u16, title: *const u16) -> Hwnd;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn text_of(buffer: &[u16]) -> String {
    String::from_utf16_lossy(&buffer[..buffer.iter().position(|unit| *unit == 0).unwrap_or(buffer.len())])
}

/// Runs shell work with COM started in this thread, as Windows wants it for icons and dialogs. A thread that has COM in another mode keeps it.
fn with_com<Answer>(work: impl FnOnce() -> Answer) -> Answer {
    let is_started = unsafe { CoInitializeEx(std::ptr::null(), COINIT_APARTMENTTHREADED) } >= 0;
    let answer = work();
    if is_started {
        unsafe { CoUninitialize() };
    }
    answer
}

/// The value of an environment variable, for `haribol_core::quick::expand`.
pub fn variable(name: &str) -> Option<String> {
    std::env::var(name).ok()
}

/// The picture of the icon that Explorer shows for a file or a folder, as an address for the page. None when the path does not exist.
pub fn icon_address(path: &str, size: i32) -> Option<String> {
    if !std::path::Path::new(path).exists() {
        return None;
    }
    let mut info: FileInfo = unsafe { std::mem::zeroed() };
    let found = with_com(|| unsafe { SHGetFileInfoW(wide(path).as_ptr(), 0, &mut info, std::mem::size_of::<FileInfo>() as u32, SHGFI_ICON | SHGFI_LARGEICON) });
    if found == 0 || info.icon == 0 {
        return None;
    }
    let address = crate::paint::icon_pixels(info.icon, size).and_then(|pixels| haribol_core::png::png_address(size as u32, size as u32, &pixels));
    unsafe { DestroyIcon(info.icon) };
    address
}

/// The dialog of Windows in which the user picks a program (`app`), a `folder` or a `file`. The choice in the dialog is the confirmation.
/// The dialog has its own thread, so the hotkeys work while it is open. The answer comes as `InputMessage::QuickPicked`; without a choice nothing comes.
pub fn pick(kind: &str, sender: mpsc::Sender<InputMessage>) {
    let kind = kind.to_string();
    std::thread::spawn(move || {
        // The dialog belongs to the page of the overview, so it shows above it. The class too: the AutoHotkey version has a window with the same title.
        let owner = unsafe { FindWindowW(wide("HaribolOverview").as_ptr(), wide("Haribol workspace map").as_ptr()) };
        let path = with_com(|| if kind == "folder" { pick_folder(owner, "Add a folder to the quick panel") } else { pick_file(owner, kind == "app") });
        if let Some(path) = path.filter(|path| !path.is_empty()) {
            let _ = sender.send(InputMessage::QuickPicked(kind, path));
        }
    });
}

fn pick_file(owner: Hwnd, is_program: bool) -> Option<String> {
    let title = if is_program { "Add a program to the quick panel" } else { "Add a file or a script to the quick panel" };
    open_file(owner, title, if is_program { "Programs (*.exe; *.lnk)\0*.exe;*.lnk\0\0" } else { "All files\0*.*\0\0" }, None)
}

/// The dialog of Windows in which the user picks a file. It starts in `folder` and waits for the user, so it needs its own thread.
pub fn browse(owner: Hwnd, title: &str, filter: &str, folder: &std::path::Path) -> Option<String> {
    with_com(|| open_file(owner, title, filter, Some(folder)))
}

/// `filter` is pairs of a name and a pattern, each with a zero at its end, and one more zero after the last.
fn open_file(owner: Hwnd, title: &str, filter: &str, folder: Option<&std::path::Path>) -> Option<String> {
    let mut file = [0u16; PATH_SIZE];
    let (title, filter, folder) = (wide(title), wide(filter), folder.map(|folder| wide(&folder.to_string_lossy())));
    let mut request: OpenFileName = unsafe { std::mem::zeroed() };
    request.size = std::mem::size_of::<OpenFileName>() as u32;
    request.owner = owner;
    request.filter = filter.as_ptr();
    request.file = file.as_mut_ptr();
    request.file_size = PATH_SIZE as u32;
    request.title = title.as_ptr();
    request.initial_folder = folder.as_ref().map_or(std::ptr::null(), Vec::as_ptr);
    request.flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_HIDEREADONLY;
    (unsafe { GetOpenFileNameW(&mut request) } != 0).then(|| text_of(&file))
}

/// The dialog of Windows for the place of a new PNG file. It waits for the user, so it needs its own thread.
/// The window `owner` takes no input until the dialog closes; 0 for no owner.
pub fn ask_picture_path(owner: Hwnd, name: &str) -> Option<String> {
    let mut file = [0u16; PATH_SIZE];
    for (unit, letter) in file.iter_mut().zip(wide(name)) {
        *unit = letter;
    }
    let (title, filter, extension) = (wide("Save the picture"), wide("PNG (*.png)\0*.png\0"), wide("png"));
    let mut request: OpenFileName = unsafe { std::mem::zeroed() };
    request.size = std::mem::size_of::<OpenFileName>() as u32;
    request.owner = owner;
    request.filter = filter.as_ptr();
    request.file = file.as_mut_ptr();
    request.file_size = PATH_SIZE as u32;
    request.title = title.as_ptr();
    request.default_extension = extension.as_ptr();
    request.flags = OFN_EXPLORER | OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_HIDEREADONLY;
    with_com(|| unsafe { GetSaveFileNameW(&mut request) } != 0).then(|| text_of(&file))
}

/// The dialog of Windows in which the user picks a folder. It waits for the user, so it needs its own thread.
pub fn browse_folder(owner: Hwnd, title: &str) -> Option<String> {
    with_com(|| pick_folder(owner, title)).filter(|path| !path.is_empty())
}

fn pick_folder(owner: Hwnd, title: &str) -> Option<String> {
    let (mut name, mut path) = ([0u16; PATH_SIZE], [0u16; PATH_SIZE]);
    let title = wide(title);
    unsafe {
        let mut info = BrowseInfo { owner, root: std::ptr::null(), display_name: name.as_mut_ptr(), title: title.as_ptr(), flags: BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE, callback: std::ptr::null(), callback_value: 0, image: 0 };
        let list = SHBrowseForFolderW(&mut info);
        let is_found = !list.is_null() && SHGetPathFromIDListW(list, path.as_mut_ptr()) != 0;
        if !list.is_null() {
            CoTaskMemFree(list);
        }
        is_found.then(|| text_of(&path))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_structures_have_the_sizes_that_windows_wants() {
        assert_eq!(std::mem::size_of::<OpenFileName>(), 152);
        assert_eq!(std::mem::size_of::<BrowseInfo>(), 64);
        assert_eq!(std::mem::size_of::<FileInfo>(), 696);
    }

    #[test]
    fn a_path_that_does_not_exist_has_no_icon() {
        assert_eq!(icon_address(r"Z:\no such folder\no such file.exe", 32), None);
    }

    #[test]
    fn a_program_and_a_folder_have_an_icon() {
        let folder = variable("WINDIR").unwrap();
        for path in [format!(r"{folder}\explorer.exe"), folder] {
            assert!(icon_address(&path, 32).is_some_and(|address| address.starts_with("data:image/png;base64,")), "{path}");
        }
    }
}
