use std::ffi::OsString;
use std::io;
use std::path::{Path, PathBuf};

pub fn token_path(config_dir: Option<OsString>) -> PathBuf {
    config_dir
        .filter(|path| !path.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/home/root/.config/remarkable-lichess"))
        .join("token")
}

pub(crate) fn save(path: &Path, token: &str) -> io::Result<()> {
    crate::storage::replace(path, token.as_bytes())
}

// Beside the saved token while this app minted it (a QR sign-in): only the
// tablet holds such a token, so a sign-in that replaces it revokes it, while
// a pasted personal token may serve the player's other tools too. Removed
// before a pasted token is saved and written after a minted one, so a crash
// between the two can leave a minted token unmarked but never a pasted one
// marked.
fn minted_marker(path: &Path) -> PathBuf {
    path.with_file_name("token-minted")
}

pub(crate) fn is_marked_minted(path: &Path) -> bool {
    minted_marker(path).is_file()
}

/// The saved token, if this app minted it.
pub(crate) fn saved_minted(path: &Path) -> Option<String> {
    if !is_marked_minted(path) {
        return None;
    }
    let saved = std::fs::read_to_string(path).ok()?;
    let token = saved.trim();
    (!token.is_empty()).then(|| token.to_owned())
}

/// Logged as well as returned: a pasted token is saved only once the mark
/// is gone, so a failure to remove it cannot leave that token marked.
pub(crate) fn mark_minted(path: &Path, minted: bool) -> io::Result<()> {
    let marker = minted_marker(path);
    let result = if minted {
        crate::storage::replace(&marker, b"")
    } else {
        std::fs::remove_file(&marker).or_else(|error| match error.kind() {
            io::ErrorKind::NotFound => Ok(()),
            _ => Err(error),
        })
    };
    if let Err(error) = &result {
        log::warn!("could not update the minted-token marker: {error}");
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn only_a_marked_token_reads_as_minted() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-minted-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("token");
        save(&path, "lio_minted\n").unwrap();
        assert_eq!(saved_minted(&path), None, "unmarked");
        mark_minted(&path, true).unwrap();
        assert_eq!(saved_minted(&path).as_deref(), Some("lio_minted"));
        mark_minted(&path, false).unwrap();
        mark_minted(&path, false).unwrap();
        assert_eq!(saved_minted(&path), None);
        mark_minted(&path, true).unwrap();
        fs::remove_file(&path).unwrap();
        assert_eq!(saved_minted(&path), None, "a marker without a token names none");
        // A marker that cannot be removed says so.
        let blocked = dir.join("token-minted").join("token");
        assert!(mark_minted(&blocked, false).is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn uses_the_configured_directory_or_the_existing_tablet_path() {
        let tablet_path = Path::new("/home/root/.config/remarkable-lichess/token");
        assert_eq!(token_path(None), tablet_path);
        assert_eq!(token_path(Some(OsString::new())), tablet_path);
        let emulator = std::env::temp_dir().join("remarkable-lichess-config");
        assert_eq!(token_path(Some(emulator.clone().into_os_string())), emulator.join("token"));
    }

    #[cfg(unix)]
    #[test]
    fn replacement_makes_an_existing_token_private() {
        use std::os::unix::fs::PermissionsExt;

        let dir = std::env::temp_dir().join(format!("rm-lichess-private-token-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("token");
        fs::write(&path, "old-test-token").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();

        save(&path, "replacement-test-token").unwrap();

        assert_eq!(fs::read_to_string(&path).unwrap(), "replacement-test-token");
        let mode = fs::metadata(&path).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn failed_replacement_removes_its_temporary_token() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-failed-token-{}", std::process::id()));
        let blocked_path = dir.join("token");
        fs::create_dir_all(&blocked_path).unwrap();

        assert!(save(&blocked_path, "test-token").is_err());

        assert!(blocked_path.is_dir());
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(dir).unwrap();
    }
}
