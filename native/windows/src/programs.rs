//! The programs of Windows for the search (`haribol_core::programs`): the apps that the start menu shows, with the ones of the Store, and the details of a program file.
//! It only reads. Both functions can take long, so call them on an own thread. The COM calls are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use haribol_core::programs::Program;
use std::ffi::c_void;

/// `launch::open_document` starts an app with this text and its name in the folder of the apps.
pub const APPS_FOLDER: &str = r"shell:AppsFolder\";
const APARTMENT_THREADED: u32 = 0x2;
/// SIGDN_NORMALDISPLAY and SIGDN_PARENTRELATIVEPARSING.
const SHOWN_NAME: u32 = 0;
const NAME_IN_FOLDER: u32 = 0x8001_8001;

#[repr(C)]
struct Guid(u32, u16, u16, [u8; 8]);

#[repr(C)]
struct PropertyKey(Guid, u32);

const SHELL_ITEM: Guid = Guid(0x43826d1e, 0xe718, 0x42ee, [0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe]);
const SHELL_ITEM_2: Guid = Guid(0x7e9fb0d3, 0x919f, 0x4307, [0xab, 0x2e, 0x9b, 0x18, 0x60, 0x31, 0x0c, 0x93]);
const ENUM_SHELL_ITEMS: Guid = Guid(0x70629033, 0xe363, 0x4a28, [0xa5, 0x67, 0x0d, 0xb7, 0x80, 0x06, 0xe6, 0xd7]);
/// BHID_EnumItems.
const ITEMS_OF_FOLDER: Guid = Guid(0x94f60519, 0x2850, 0x4924, [0xaa, 0x5a, 0xd1, 0x5e, 0x84, 0x86, 0x80, 0x39]);
/// System.Link.TargetParsingPath and System.Link.Arguments.
const LINK_TARGET: PropertyKey = PropertyKey(Guid(0xb9b4b3fc, 0x2b51, 0x4a42, [0xb5, 0xd8, 0x32, 0x41, 0x46, 0xaf, 0xcf, 0x25]), 2);
const LINK_ARGUMENTS: PropertyKey = PropertyKey(Guid(0x436f2667, 0x14e2, 0x4feb, [0xb3, 0x0a, 0x14, 0x6c, 0x53, 0xb5, 0xb6, 0x74]), 100);

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *const c_void, model: u32) -> i32;
    fn CoUninitialize();
    fn CoTaskMemFree(memory: *mut c_void);
}

#[link(name = "shell32")]
extern "system" {
    fn SHCreateItemFromParsingName(name: *const u16, context: Object, interface: *const Guid, item: *mut Object) -> i32;
    fn ExtractIconExW(path: *const u16, index: i32, large: *mut isize, small: *mut isize, count: u32) -> u32;
}

#[link(name = "version")]
extern "system" {
    fn GetFileVersionInfoSizeW(path: *const u16, ignored: *mut u32) -> u32;
    fn GetFileVersionInfoW(path: *const u16, ignored: u32, size: u32, data: *mut c_void) -> i32;
    fn VerQueryValueW(data: *const c_void, name: *const u16, value: *mut *const u16, length: *mut u32) -> i32;
}

type Object = *mut c_void;
type QueryInterface = unsafe extern "system" fn(Object, *const Guid, *mut Object) -> i32;
type BindToHandler = unsafe extern "system" fn(Object, Object, *const Guid, *const Guid, *mut Object) -> i32;
type GetDisplayName = unsafe extern "system" fn(Object, u32, *mut *mut u16) -> i32;
type GetString = unsafe extern "system" fn(Object, *const PropertyKey, *mut *mut u16) -> i32;
type Next = unsafe extern "system" fn(Object, u32, *mut Object, *mut u32) -> i32;

/// A COM object that goes back to Windows at its end.
struct Held(Object);

impl Held {
    /// The object of a call that writes it, or the number of its error.
    unsafe fn from_call(call: impl FnOnce(*mut Object) -> i32) -> Result<Held, i32> {
        let mut object: Object = std::ptr::null_mut();
        let answer = call(&mut object);
        if answer >= 0 && !object.is_null() { Ok(Held(object)) } else { Err(answer) }
    }

    /// The method at this place of the interface.
    unsafe fn method<Function: Copy>(&self, place: usize) -> Function {
        let table = *(self.0 as *const *const *const c_void);
        std::mem::transmute_copy(&*table.add(place))
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        unsafe { self.method::<unsafe extern "system" fn(Object) -> u32>(2)(self.0) };
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// The text of a call that writes a text of COM. A missing text is empty.
unsafe fn text_from(call: impl FnOnce(*mut *mut u16) -> i32) -> String {
    let mut text: *mut u16 = std::ptr::null_mut();
    if call(&mut text) < 0 || text.is_null() {
        return String::new();
    }
    let length = (0..).take_while(|place| *text.add(*place) != 0).count();
    let result = String::from_utf16_lossy(std::slice::from_raw_parts(text, length));
    CoTaskMemFree(text.cast());
    result
}

/// The apps that the start menu can show, with the ones of the Store.
pub fn system_apps() -> Result<Vec<Program>, String> {
    unsafe {
        // A thread that has COM in another mode keeps it.
        let is_started = CoInitializeEx(std::ptr::null(), APARTMENT_THREADED) >= 0;
        let apps = read_apps().map_err(|error| format!("Windows does not give the list of the apps (0x{error:08X})"));
        if is_started {
            CoUninitialize();
        }
        apps
    }
}

unsafe fn read_apps() -> Result<Vec<Program>, i32> {
    let folder = Held::from_call(|object| SHCreateItemFromParsingName(wide(APPS_FOLDER.trim_end_matches('\\')).as_ptr(), std::ptr::null_mut(), &SHELL_ITEM, object))?;
    let items = Held::from_call(|object| folder.method::<BindToHandler>(3)(folder.0, std::ptr::null_mut(), &ITEMS_OF_FOLDER, &ENUM_SHELL_ITEMS, object))?;
    let mut apps = Vec::new();
    while let Ok(item) = Held::from_call(|object| items.method::<Next>(3)(items.0, 1, object, std::ptr::null_mut())) {
        let name = text_from(|text| item.method::<GetDisplayName>(5)(item.0, SHOWN_NAME, text));
        let id = text_from(|text| item.method::<GetDisplayName>(5)(item.0, NAME_IN_FOLDER, text));
        if name.is_empty() || id.is_empty() {
            continue;
        }
        let mut app = Program { name, path: format!("{APPS_FOLDER}{id}"), ..Program::default() };
        if let Ok(details) = Held::from_call(|object| item.method::<QueryInterface>(0)(item.0, &SHELL_ITEM_2, object)) {
            app.target = text_from(|text| details.method::<GetString>(17)(details.0, &LINK_TARGET, text));
            app.has_arguments = !text_from(|text| details.method::<GetString>(17)(details.0, &LINK_ARGUMENTS, text)).is_empty();
        }
        apps.push(app);
    }
    Ok(apps)
}

/// Reads the description of the file, and for a program of a folder if the file has an icon. A shortcut and a script get no answer about the icon, and an app of the system list too: its shortcut can have an icon of its own.
pub fn read_details(program: &mut Program) {
    program.description = description(program.file()).unwrap_or_default();
    if program.target.is_empty() && program.path.to_lowercase().ends_with(".exe") {
        let count = unsafe { ExtractIconExW(wide(&program.path).as_ptr(), -1, std::ptr::null_mut(), std::ptr::null_mut(), 0) };
        program.has_icon = Some(count > 0);
    }
}

/// `FileDescription` in the first language of the file.
fn description(path: &str) -> Option<String> {
    let path = wide(path);
    unsafe {
        let size = GetFileVersionInfoSizeW(path.as_ptr(), std::ptr::null_mut());
        // The data has numbers of 32 bits.
        let mut data = vec![0u32; (size as usize).div_ceil(4)];
        if size == 0 || GetFileVersionInfoW(path.as_ptr(), 0, size, data.as_mut_ptr().cast()) == 0 {
            return None;
        }
        let value = |name: &str| {
            let (mut value, mut length) = (std::ptr::null(), 0);
            let is_found = VerQueryValueW(data.as_ptr().cast(), wide(name).as_ptr(), &mut value, &mut length) != 0;
            (is_found && !value.is_null() && length > 0).then_some((value, length as usize))
        };
        let (language, bytes) = value(r"\VarFileInfo\Translation")?;
        if bytes < 4 {
            return None;
        }
        let (text, length) = value(&format!(r"\StringFileInfo\{:04x}{:04x}\FileDescription", *language, *language.add(1)))?;
        let text = String::from_utf16_lossy(std::slice::from_raw_parts(text, length));
        Some(text.trim_end_matches('\0').trim().to_string()).filter(|text| !text.is_empty())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_program_of_windows_has_a_description_and_a_missing_file_has_none() {
        let mut explorer = Program::from_path(&format!(r"{}\explorer.exe", std::env::var("WINDIR").unwrap()));
        read_details(&mut explorer);
        assert!(!explorer.description.is_empty() && explorer.has_icon == Some(true));
        let mut missing = Program::from_path(r"C:\no such folder\nothing.exe");
        read_details(&mut missing);
        assert_eq!((missing.description.as_str(), missing.has_icon), ("", Some(false)));
    }

    #[test]
    fn windows_gives_its_apps_with_a_name_and_a_path() {
        let apps = system_apps().unwrap();
        assert!(!apps.is_empty() && apps.iter().all(|app| !app.name.is_empty() && app.path.len() > APPS_FOLDER.len()));
        assert!(apps.iter().any(|app| !app.target.is_empty()), "the shortcuts of the start menu have a target");
    }
}
