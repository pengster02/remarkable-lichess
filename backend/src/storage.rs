use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::Path;

pub(crate) fn replace(path: &Path, contents: &[u8]) -> io::Result<()> {
    // A private sibling keeps the old file intact until rename. In-place writes
    // expose partial data, and a shared temporary name races concurrent saves.
    let mut nonce = [0; 16];
    getrandom::fill(&mut nonce).map_err(|error| io::Error::other(error.to_string()))?;
    let temporary = path.with_file_name(format!(".remarkable-lichess-{:032x}.tmp", u128::from_ne_bytes(nonce)));
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    let mut file = options.open(&temporary)?;
    let write = file.write_all(contents).and_then(|()| file.sync_all());
    drop(file);
    let result = write.and_then(|()| fs::rename(&temporary, path));
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    } else {
        sync_parent(path);
    }
    result
}

// A rename lives in the directory: until that is on disk, a power cut (the
// tablet's battery running out) can bring the old file back. Best effort,
// since the file itself is already written.
fn sync_parent(path: &Path) {
    #[cfg(unix)]
    if let Some(directory) = path.parent().filter(|directory| !directory.as_os_str().is_empty()) {
        if let Ok(directory) = fs::File::open(directory) {
            let _ = directory.sync_all();
        }
    }
    #[cfg(not(unix))]
    let _ = path;
}

/// Writes the file only if none exists yet, all at once: false when one does.
/// The contents go to a private sibling first and are linked into place, so
/// a reader never sees part of them and a file saved meanwhile is never
/// replaced.
pub(crate) fn create(path: &Path, contents: &[u8]) -> io::Result<bool> {
    let mut nonce = [0; 16];
    getrandom::fill(&mut nonce).map_err(|error| io::Error::other(error.to_string()))?;
    let temporary = path.with_file_name(format!(".remarkable-lichess-{:032x}.tmp", u128::from_ne_bytes(nonce)));
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    let mut file = options.open(&temporary)?;
    let write = file.write_all(contents).and_then(|()| file.sync_all());
    drop(file);
    let result = write.and_then(|()| match fs::hard_link(&temporary, path) {
        Ok(()) => Ok(true),
        Err(error) if error.kind() == io::ErrorKind::AlreadyExists => Ok(false),
        Err(error) => Err(error),
    });
    let _ = fs::remove_file(&temporary);
    if result.as_ref().is_ok_and(|created| *created) {
        sync_parent(path);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn create_writes_a_new_file_but_never_replaces_one() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-create-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.json");
        assert!(create(&path, b"first").unwrap());
        assert_eq!(fs::read(&path).unwrap(), b"first");
        assert!(!create(&path, b"second").unwrap(), "a saved file is kept");
        assert_eq!(fs::read(&path).unwrap(), b"first");
        let names: Vec<_> = fs::read_dir(&dir).unwrap().map(|entry| entry.unwrap().file_name()).collect();
        assert_eq!(names, ["settings.json"], "no temporary file is left behind");
        fs::remove_dir_all(&dir).unwrap();
    }
}
