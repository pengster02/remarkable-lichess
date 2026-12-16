use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::Path;

// Lets a test meet a full disk: the next writes on this thread fail as one.
#[cfg(test)]
thread_local! {
    pub(crate) static FAIL_REPLACE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

pub(crate) fn replace(path: &Path, contents: &[u8]) -> io::Result<()> {
    #[cfg(test)]
    if FAIL_REPLACE.with(std::cell::Cell::get) {
        return Err(io::Error::new(io::ErrorKind::StorageFull, "no space left on device"));
    }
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

/// Removes the file, if there is one, and puts the removal on disk: a power
/// cut right after a sign-out must not bring the token back. A file already
/// gone is no error.
#[cfg(any(feature = "transport", test))]
pub(crate) fn remove(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Ok(()) => {
            sync_parent(path);
            Ok(())
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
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

/// Held for the life of a backend: while any backend holds it, no other's
/// start-up removes private siblings, one of which may be a save in flight.
#[cfg(any(feature = "transport", test))]
pub struct ConfigClaim(#[allow(dead_code)] Option<fs::File>);

/// Claims the config folder and, if no other backend has claimed it, removes
/// the private siblings a crash left between writing one and moving it into
/// place, from the folder and the folders saved into beside it: one can hold a
/// token that a sign-out would never otherwise remove. Call it at start-up,
/// before anything is saved. Each backend holds a shared lock; the clean-up
/// takes it alone first, which only a backend with no other alive can do (a
/// second one started while the first still waits to close, say). The kernel
/// lets a lock go with its process, a crashed one's too.
#[cfg(any(feature = "transport", test))]
pub fn claim_and_clean(config_dir: &Path) -> ConfigClaim {
    #[cfg(unix)]
    {
        use std::os::fd::AsRawFd;
        let mut options = OpenOptions::new();
        options.read(true).write(true).create(true).truncate(false);
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        // A lock needs no more than reading: a lock file another user made
        // (a container's, say) is still shared.
        let path = config_dir.join(".remarkable-lichess.lock");
        let Ok(lock) = options.open(&path).or_else(|_| fs::File::open(&path)) else {
            // No lock to be had (a read-only folder saves nothing either).
            remove_stray_temporaries(config_dir);
            return ConfigClaim(None);
        };
        let fd = lock.as_raw_fd();
        // SAFETY: flock on a descriptor this function owns.
        // A file system without locks (some host mounts) cleans as before.
        let alone = unsafe { libc::flock(fd, libc::LOCK_EX | libc::LOCK_NB) } == 0
            || io::Error::last_os_error().raw_os_error() != Some(libc::EWOULDBLOCK);
        if alone {
            remove_stray_temporaries(config_dir);
        } else {
            log::warn!("another backend holds the config folder: leaving its temporary files");
        }
        // SAFETY: as above. Waits at most for another start-up's clean-up.
        if unsafe { libc::flock(fd, libc::LOCK_SH) } != 0 {
            log::warn!("could not hold the config folder: {}", io::Error::last_os_error());
        }
        ConfigClaim(Some(lock))
    }
    #[cfg(not(unix))]
    {
        remove_stray_temporaries(config_dir);
        ConfigClaim(None)
    }
}

#[cfg(any(feature = "transport", test))]
fn remove_stray_temporaries(config_dir: &Path) {
    for directory in [config_dir.to_path_buf(), config_dir.join("review-variations-v1"), config_dir.join("exports")] {
        let Ok(entries) = fs::read_dir(&directory) else { continue };
        for entry in entries.flatten() {
            let name = entry.file_name();
            let stray = name.to_str()
                .is_some_and(|name| name.starts_with(".remarkable-lichess-") && name.ends_with(".tmp"));
            if stray && entry.file_type().is_ok_and(|kind| kind.is_file()) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stray_temporaries_from_a_crash_are_removed_and_nothing_else() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-stray-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("review-variations-v1")).unwrap();
        fs::create_dir_all(dir.join("exports")).unwrap();
        let strays = [
            dir.join(".remarkable-lichess-0123456789abcdef0123456789abcdef.tmp"),
            dir.join("review-variations-v1/.remarkable-lichess-00000000000000000000000000000001.tmp"),
            dir.join("exports/.remarkable-lichess-00000000000000000000000000000002.tmp"),
        ];
        for stray in &strays {
            fs::write(stray, b"lip_secret").unwrap();
        }
        let kept = [dir.join("token"), dir.join("settings.json"), dir.join("notes.tmp"), dir.join("exports/abcd1234.pgn")];
        for file in &kept {
            fs::write(file, b"kept").unwrap();
        }
        fs::create_dir_all(dir.join(".remarkable-lichess-folder.tmp")).unwrap();
        // Another backend alive: its files may be saves in flight.
        let other = claim_and_clean(&dir);
        for stray in &strays {
            fs::write(stray, b"lip_secret").unwrap();
        }
        let second = claim_and_clean(&dir);
        assert!(strays.iter().all(|stray| stray.exists()), "another backend's files are left");
        // The second still holds the folder once the first has gone.
        drop(other);
        drop(claim_and_clean(&dir));
        assert!(strays.iter().all(|stray| stray.exists()), "the second backend's files are left");
        drop(second);
        let claim = claim_and_clean(&dir);
        assert!(strays.iter().all(|stray| !stray.exists()), "{strays:?}");
        assert!(kept.iter().all(|file| file.exists()), "{kept:?}");
        assert!(dir.join(".remarkable-lichess-folder.tmp").is_dir(), "only files are removed");
        assert!(dir.join(".remarkable-lichess.lock").is_file());
        drop(claim);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn remove_takes_the_file_and_a_missing_one_is_no_error() {
        let dir = std::env::temp_dir().join(format!("storage-remove-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("token");
        fs::write(&path, "lip_x").unwrap();
        remove(&path).unwrap();
        assert!(!path.exists());
        remove(&path).unwrap();
        fs::create_dir(&path).unwrap();
        assert!(remove(&path).is_err(), "a folder in its place is not removed");
        fs::remove_dir_all(&dir).unwrap();
    }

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
