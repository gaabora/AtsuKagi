//! SQLite databases through `winsqlite3.dll`, which is a part of Windows 10 and later.

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::path::Path;

const DONE: c_int = 101;
const ROW: c_int = 100;
const READ_ONLY: c_int = 1;
/// Tells SQLite to copy a text before the call ends.
const TRANSIENT: isize = -1;
/// Another program can write to the database at the same moment.
const BUSY_MS: c_int = 2000;

#[link(name = "winsqlite3", kind = "raw-dylib")]
extern "C" {
    fn sqlite3_open16(path: *const u16, database: *mut isize) -> c_int;
    fn sqlite3_open_v2(path: *const c_char, database: *mut isize, flags: c_int, system: *const c_char) -> c_int;
    fn sqlite3_close_v2(database: isize) -> c_int;
    fn sqlite3_busy_timeout(database: isize, milliseconds: c_int) -> c_int;
    fn sqlite3_exec(database: isize, sql: *const c_char, callback: usize, argument: *mut c_void, problem: *mut *mut c_char) -> c_int;
    fn sqlite3_prepare_v2(database: isize, sql: *const c_char, size: c_int, statement: *mut isize, tail: *mut *const c_char) -> c_int;
    fn sqlite3_bind_int64(statement: isize, place: c_int, value: i64) -> c_int;
    fn sqlite3_bind_double(statement: isize, place: c_int, value: f64) -> c_int;
    fn sqlite3_bind_text(statement: isize, place: c_int, value: *const c_char, size: c_int, destructor: isize) -> c_int;
    fn sqlite3_step(statement: isize) -> c_int;
    fn sqlite3_column_count(statement: isize) -> c_int;
    fn sqlite3_column_type(statement: isize, place: c_int) -> c_int;
    fn sqlite3_column_int64(statement: isize, place: c_int) -> i64;
    fn sqlite3_column_double(statement: isize, place: c_int) -> f64;
    fn sqlite3_column_text(statement: isize, place: c_int) -> *const c_char;
    fn sqlite3_finalize(statement: isize) -> c_int;
    fn sqlite3_errmsg(database: isize) -> *const c_char;
}

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Null,
    Integer(i64),
    Real(f64),
    Text(String),
}

impl Value {
    pub fn integer(&self) -> Option<i64> {
        match self {
            Value::Integer(number) => Some(*number),
            Value::Real(number) => Some(number.round() as i64),
            _ => None,
        }
    }

    pub fn number(&self) -> Option<f64> {
        match self {
            Value::Integer(number) => Some(*number as f64),
            Value::Real(number) => Some(*number),
            _ => None,
        }
    }

    pub fn text(&self) -> &str {
        match self {
            Value::Text(text) => text,
            _ => "",
        }
    }
}

/// An open database. A drop closes it.
pub struct Database(isize);

impl Database {
    /// Opens the file and makes it when it is missing.
    pub fn open(path: &Path) -> Result<Database, String> {
        let name: Vec<u16> = path.to_string_lossy().encode_utf16().chain([0]).collect();
        let mut handle = 0;
        let code = unsafe { sqlite3_open16(name.as_ptr(), &mut handle) };
        Database::opened(path, handle, code)
    }

    /// Opens an existing file. Nothing can be written through it.
    pub fn open_to_read(path: &Path) -> Result<Database, String> {
        let name = CString::new(path.to_string_lossy().as_ref()).map_err(|error| error.to_string())?;
        let mut handle = 0;
        let code = unsafe { sqlite3_open_v2(name.as_ptr(), &mut handle, READ_ONLY, std::ptr::null()) };
        Database::opened(path, handle, code)
    }

    fn opened(path: &Path, handle: isize, code: c_int) -> Result<Database, String> {
        let database = Database(handle);
        if code != 0 {
            return Err(format!("cannot open {}: {}", path.display(), database.problem()));
        }
        unsafe { sqlite3_busy_timeout(handle, BUSY_MS) };
        Ok(database)
    }

    fn problem(&self) -> String {
        let text = if self.0 == 0 { std::ptr::null() } else { unsafe { sqlite3_errmsg(self.0) } };
        if text.is_null() { "unknown SQLite error".to_string() } else { unsafe { CStr::from_ptr(text) }.to_string_lossy().into_owned() }
    }

    /// Runs statements without values and without an answer.
    pub fn run(&self, sql: &str) -> Result<(), String> {
        let text = CString::new(sql).map_err(|error| error.to_string())?;
        match unsafe { sqlite3_exec(self.0, text.as_ptr(), 0, std::ptr::null_mut(), std::ptr::null_mut()) } {
            0 => Ok(()),
            _ => Err(self.problem()),
        }
    }

    /// Runs one statement with a value for each `?` and gives its rows.
    pub fn rows(&self, sql: &str, values: &[Value]) -> Result<Vec<Vec<Value>>, String> {
        let text = CString::new(sql).map_err(|error| error.to_string())?;
        let mut statement = Statement(0);
        if unsafe { sqlite3_prepare_v2(self.0, text.as_ptr(), -1, &mut statement.0, std::ptr::null_mut()) } != 0 {
            return Err(self.problem());
        }
        for (place, value) in (1..).zip(values) {
            let code = unsafe {
                match value {
                    Value::Null => 0,
                    Value::Integer(number) => sqlite3_bind_int64(statement.0, place, *number),
                    Value::Real(number) => sqlite3_bind_double(statement.0, place, *number),
                    Value::Text(text) => sqlite3_bind_text(statement.0, place, text.as_ptr().cast(), text.len() as c_int, TRANSIENT),
                }
            };
            if code != 0 {
                return Err(self.problem());
            }
        }
        let mut rows = Vec::new();
        loop {
            match unsafe { sqlite3_step(statement.0) } {
                DONE => return Ok(rows),
                ROW => rows.push((0..unsafe { sqlite3_column_count(statement.0) }).map(|place| statement.value(place)).collect()),
                _ => return Err(self.problem()),
            }
        }
    }
}

impl Drop for Database {
    fn drop(&mut self) {
        unsafe { sqlite3_close_v2(self.0) };
    }
}

struct Statement(isize);

impl Statement {
    fn value(&self, place: c_int) -> Value {
        unsafe {
            match sqlite3_column_type(self.0, place) {
                1 => Value::Integer(sqlite3_column_int64(self.0, place)),
                2 => Value::Real(sqlite3_column_double(self.0, place)),
                3 => {
                    let text = sqlite3_column_text(self.0, place);
                    if text.is_null() { Value::Null } else { Value::Text(CStr::from_ptr(text).to_string_lossy().into_owned()) }
                }
                _ => Value::Null,
            }
        }
    }
}

impl Drop for Statement {
    fn drop(&mut self) {
        unsafe { sqlite3_finalize(self.0) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn values_come_back_from_a_database() {
        let database = Database::open(Path::new(":memory:")).unwrap();
        database.run("CREATE TABLE notes (number INTEGER, share REAL, text TEXT); CREATE INDEX by_number ON notes(number);").unwrap();
        let first = vec![Value::Integer(1 << 40), Value::Real(0.5), Value::Text("Заметка 'один'".to_string())];
        assert_eq!(database.rows("INSERT INTO notes VALUES (?, ?, ?)", &first), Ok(vec![]));
        database.rows("INSERT INTO notes VALUES (?, ?, ?)", &[Value::Integer(2), Value::Null, Value::Null]).unwrap();
        assert_eq!(database.rows("SELECT * FROM notes ORDER BY number DESC", &[]), Ok(vec![first, vec![Value::Integer(2), Value::Null, Value::Null]]));
        assert!(database.run("SELECT * FROM nothing").unwrap_err().contains("nothing"));
        assert!(database.rows("SELEC", &[]).is_err());
    }
}
