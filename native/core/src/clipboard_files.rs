//! The files of the clipboard history: the two lists, the folder with the pictures, and the copies of pictures for editors. It follows `plugins/Clipboard/ClipboardFiles.ahk`, `ClipboardImages.ahk` and `ImageExports.ahk`, and both versions read the same files.

use crate::json::{object, Json};
use crate::png::{base64, from_base64};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime};

/// How long a copy for an editor is watched, and how long it stays on the disk.
const WATCH: Duration = Duration::from_secs(4 * 3600);
const KEEP: Duration = Duration::from_secs(2 * 24 * 3600);

/// The encryption of the system for this user, and the hash of a password.
pub trait Protection {
    fn protect(&self, bytes: &[u8]) -> Result<Vec<u8>, String>;
    fn unprotect(&self, bytes: &[u8]) -> Result<Vec<u8>, String>;
    /// 16 random bytes.
    fn salt(&self) -> Result<Vec<u8>, String>;
    /// A slow hash: the same password and salt give the same bytes.
    fn password_hash(&self, password: &str, salt: &[u8]) -> Result<Vec<u8>, String>;
}

/// The time of the last change and the size of a file. None when there is no file.
pub type FileState = Option<(SystemTime, u64)>;

pub fn state_of(path: &Path) -> FileState {
    let data = fs::metadata(path).ok()?;
    Some((data.modified().ok()?, data.len()))
}

fn problem(what: &str, path: &Path, error: impl std::fmt::Display) -> String {
    format!("cannot {what} {}: {error}", path.display())
}

/// Writes a whole file. After a crash the path has the complete old content or the complete new content.
pub fn write_whole(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let mut temporary = path.as_os_str().to_owned();
    temporary.push(format!(".{}.tmp", std::process::id()));
    let temporary = PathBuf::from(temporary);
    let write = || {
        let mut file = fs::File::create(&temporary)?;
        std::io::Write::write_all(&mut file, bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temporary, path)
    };
    write().map_err(|error| {
        let _ = fs::remove_file(&temporary);
        problem("write", path, error)
    })
}

/// The content of a list file. None when there is no file. An error for a file that cannot be read, so the caller never replaces it with an empty one.
pub fn read_list(path: &Path, protection: &dyn Protection) -> Result<Option<Json>, String> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(problem("read", path, error)),
    };
    let parse = |bytes: &[u8]| std::str::from_utf8(bytes).map_err(|error| error.to_string()).and_then(|text| Json::parse(text.trim_start_matches('\u{FEFF}')));
    let read = || {
        let file = parse(&bytes)?;
        let content = match file.get("protected").and_then(Json::text) {
            Some(text) => parse(&protection.unprotect(&from_base64(text).ok_or("the encrypted text is not Base64")?)?)?,
            None => file.get("content").cloned().unwrap_or(Json::Null),
        };
        if matches!(content, Json::Object(_)) { Ok(Some(content)) } else { Err("the file has no content".to_string()) }
    };
    read().map_err(|error| problem("read", path, error))
}

pub fn write_list(path: &Path, content: &Json, is_protected: bool, protection: &dyn Protection) -> Result<(), String> {
    let part = if is_protected { ("protected", base64(&protection.protect(content.write().as_bytes())?).into()) } else { ("content", content.clone()) };
    write_whole(path, object([("version", 1.into()), part]).write().as_bytes())
}

/// The folder with the pictures of the history: `<hash>.png`, or `<hash>.bin` when it is encrypted.
pub struct PictureFolder {
    folder: PathBuf,
    /// The pictures of this run. Only these can be deleted, so a history file that could not be read never costs its pictures.
    known: HashSet<String>,
}

pub fn is_hash(text: &str) -> bool {
    text.len() == 64 && text.chars().all(|digit| matches!(digit, '0'..='9' | 'a'..='f'))
}

impl PictureFolder {
    pub fn new(folder: PathBuf) -> PictureFolder {
        PictureFolder { folder, known: HashSet::new() }
    }

    fn path(&self, hash: &str, is_protected: bool) -> PathBuf {
        self.folder.join(format!("{hash}.{}", if is_protected { "bin" } else { "png" }))
    }

    /// Remembers a picture of a loaded entry. False when there is no file.
    pub fn know(&mut self, hash: &str) -> bool {
        let is_there = is_hash(hash) && [false, true].iter().any(|form| self.path(hash, *form).exists());
        if is_there {
            self.known.insert(hash.to_string());
        }
        is_there
    }

    pub fn save(&mut self, hash: &str, bytes: &[u8], is_protected: bool, protection: &dyn Protection) -> Result<(), String> {
        fs::create_dir_all(&self.folder).map_err(|error| problem("make", &self.folder, error))?;
        let path = self.path(hash, is_protected);
        if !path.exists() {
            if is_protected {
                write_whole(&path, &protection.protect(bytes)?)?;
            } else {
                write_whole(&path, bytes)?;
            }
        }
        self.known.insert(hash.to_string());
        // The other form must not stay: a plain copy of an encrypted picture is a leak.
        Self::remove(&self.path(hash, !is_protected))
    }

    fn remove(path: &Path) -> Result<(), String> {
        match fs::remove_file(path) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(problem("delete", path, error)),
            _ => Ok(()),
        }
    }

    /// The PNG file.
    pub fn read(&self, hash: &str, protection: &dyn Protection) -> Result<Vec<u8>, String> {
        let is_protected = !self.path(hash, false).exists();
        let path = self.path(hash, is_protected);
        let bytes = fs::read(&path).map_err(|error| problem("read", &path, error))?;
        if is_protected { protection.unprotect(&bytes) } else { Ok(bytes) }
    }

    /// Brings the folder in line with the entries. `wanted` has true for a picture that must be encrypted. Known pictures that are not in it are deleted.
    pub fn sync(&mut self, wanted: &HashMap<String, bool>, protection: &dyn Protection) -> Result<(), String> {
        for hash in self.known.clone() {
            match wanted.get(&hash) {
                None => {
                    Self::remove(&self.path(&hash, false))?;
                    Self::remove(&self.path(&hash, true))?;
                    self.known.remove(&hash);
                }
                Some(form) if !self.path(&hash, *form).exists() && self.path(&hash, !form).exists() => {
                    let bytes = self.read(&hash, protection)?;
                    self.save(&hash, &bytes, *form, protection)?;
                }
                Some(_) => {}
            }
        }
        Ok(())
    }
}

struct Watched {
    path: PathBuf,
    state: FileState,
    is_secret: bool,
    until: Instant,
}

/// Copies of pictures for editors. When an editor saves its copy, the changed picture comes back.
pub struct PictureCopies {
    folder: PathBuf,
    watched: Vec<Watched>,
}

impl PictureCopies {
    pub fn new(folder: PathBuf) -> PictureCopies {
        PictureCopies { folder, watched: Vec::new() }
    }

    /// Writes a copy and answers its path. The name has no `.png`.
    pub fn add(&mut self, bytes: &[u8], name: &str, is_secret: bool) -> Result<PathBuf, String> {
        fs::create_dir_all(&self.folder).map_err(|error| problem("make", &self.folder, error))?;
        let mut path = self.folder.join(format!("{name}.png"));
        let mut number = 1;
        while path.exists() {
            number += 1;
            path = self.folder.join(format!("{name} ({number}).png"));
        }
        fs::write(&path, bytes).map_err(|error| problem("write", &path, error))?;
        self.watched.push(Watched { path: path.clone(), state: state_of(&path), is_secret, until: Instant::now() + WATCH });
        Ok(path)
    }

    pub fn is_watching(&self) -> bool {
        !self.watched.is_empty()
    }

    /// The copies that a program saved since the last call, with true for a copy of a secret. A file that is still open for writing waits for the next call.
    pub fn take_changed(&mut self) -> Vec<(Vec<u8>, bool)> {
        let mut changed = Vec::new();
        self.watched.retain_mut(|copy| {
            let state = state_of(&copy.path);
            if state.is_none() || Instant::now() > copy.until {
                return false;
            }
            if state != copy.state {
                if let Ok(bytes) = fs::read(&copy.path) {
                    copy.state = state;
                    changed.push((bytes, copy.is_secret));
                }
            }
            true
        });
        changed
    }

    /// Deletes the old copies of earlier runs.
    pub fn clean(&self) {
        for file in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            let path = file.path();
            let is_old = state_of(&path).and_then(|(time, _)| time.elapsed().ok()).is_some_and(|age| age >= KEEP);
            if is_old && path.extension().is_some_and(|extension| extension == "png") {
                let _ = fs::remove_file(path);
            }
        }
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// Turns each byte around, so a test can see that a file is not plain.
    pub struct TestProtection;

    impl Protection for TestProtection {
        fn protect(&self, bytes: &[u8]) -> Result<Vec<u8>, String> {
            Ok(std::iter::once(b'x').chain(bytes.iter().map(|byte| !byte)).collect())
        }
        fn unprotect(&self, bytes: &[u8]) -> Result<Vec<u8>, String> {
            match bytes.split_first() {
                Some((b'x', rest)) => Ok(rest.iter().map(|byte| !byte).collect()),
                _ => Err("wrong data".to_string()),
            }
        }
        fn salt(&self) -> Result<Vec<u8>, String> {
            Ok(vec![7; 16])
        }
        fn password_hash(&self, password: &str, salt: &[u8]) -> Result<Vec<u8>, String> {
            Ok([password.as_bytes(), salt].concat())
        }
    }

    /// An own empty folder in the temporary folder. It goes away with this value.
    pub struct TestFolder(pub PathBuf);

    impl TestFolder {
        pub fn new(name: &str) -> TestFolder {
            let folder = std::env::temp_dir().join(format!("haribol-{name}-{}", std::process::id()));
            let _ = fs::remove_dir_all(&folder);
            fs::create_dir_all(&folder).unwrap();
            TestFolder(folder)
        }
    }

    impl Drop for TestFolder {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn a_list_is_plain_or_encrypted_and_a_damaged_file_is_an_error() {
        let folder = TestFolder::new("clipboard-list");
        let (path, content) = (folder.0.join("list.json"), object([("clips", vec!["секрет".into()].into())]));
        assert_eq!(read_list(&path, &TestProtection), Ok(None));
        write_list(&path, &content, false, &TestProtection).unwrap();
        assert!(fs::read_to_string(&path).unwrap().contains("секрет"));
        assert_eq!(read_list(&path, &TestProtection), Ok(Some(content.clone())));
        write_list(&path, &content, true, &TestProtection).unwrap();
        assert!(!fs::read_to_string(&path).unwrap().contains("секрет"));
        assert_eq!(read_list(&path, &TestProtection), Ok(Some(content)));
        for text in ["{", "{}", "[1]", "{\"protected\":\"%\"}", "{\"protected\":\"QUJD\"}"] {
            fs::write(&path, text).unwrap();
            assert!(read_list(&path, &TestProtection).is_err(), "{text}");
        }
        assert_eq!(fs::read_dir(&folder.0).unwrap().count(), 1, "no temporary file stays");
    }

    #[test]
    fn picture_files_follow_the_entries() {
        let folder = TestFolder::new("clipboard-pictures");
        let (hash, other) = ("a".repeat(64), "b".repeat(64));
        let file = |name: &str, extension: &str| folder.0.join(format!("{name}.{extension}"));
        let mut pictures = PictureFolder::new(folder.0.clone());
        pictures.save(&hash, &[7; 1000], false, &TestProtection).unwrap();
        assert!(file(&hash, "png").exists());
        pictures.sync(&HashMap::from([(hash.clone(), true)]), &TestProtection).unwrap();
        assert!(!file(&hash, "png").exists() && file(&hash, "bin").exists());
        assert_eq!(pictures.read(&hash, &TestProtection), Ok(vec![7; 1000]));
        // A picture that no loaded entry named stays.
        fs::write(file(&other, "png"), "x").unwrap();
        pictures.sync(&HashMap::new(), &TestProtection).unwrap();
        assert!(!file(&hash, "bin").exists() && file(&other, "png").exists());
        assert!(pictures.know(&other) && !pictures.know(&hash) && !pictures.know("not a hash"));
    }

    #[test]
    fn a_changed_copy_comes_back_once() {
        let folder = TestFolder::new("clipboard-copies");
        let mut copies = PictureCopies::new(folder.0.join("copies"));
        let (first, second) = (copies.add(&[1; 10], "Picture", true).unwrap(), copies.add(&[1; 10], "Picture", false).unwrap());
        assert!(first != second && copies.take_changed().is_empty());
        fs::write(&first, [2; 20]).unwrap();
        assert_eq!((copies.take_changed(), copies.take_changed()), (vec![(vec![2; 20], true)], vec![]));
        fs::remove_file(&first).unwrap();
        fs::remove_file(&second).unwrap();
        assert!(copies.take_changed().is_empty() && !copies.is_watching());
    }
}
