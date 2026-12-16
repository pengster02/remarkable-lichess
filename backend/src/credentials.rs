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
// a pasted personal token may serve the player's other tools too. The marker
// holds a digest of the token it marks, so it can be written before that
// token is saved and still never mark another one: a crash between the two,
// or an older build that saves a token without knowing the marker, leaves a
// mark that names no saved token. An empty marker is an earlier build's,
// written once its token was saved, and still marks it.
fn minted_marker(path: &Path) -> PathBuf {
    path.with_file_name("token-minted")
}

fn digest(token: &str) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(token.trim().as_bytes()).iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The marker as it stands, to put back if what it was changed for fails.
pub(crate) fn read_mark(path: &Path) -> Option<Vec<u8>> {
    std::fs::read(minted_marker(path)).ok()
}

/// The saved token, if this app minted it.
pub(crate) fn saved_minted(path: &Path) -> Option<String> {
    let mark = read_mark(path)?;
    let saved = std::fs::read_to_string(path).ok()?;
    let token = saved.trim();
    let mark = String::from_utf8_lossy(&mark);
    let marks_it = mark.trim().is_empty() || mark.trim() == digest(token);
    (!token.is_empty() && marks_it).then(|| token.to_owned())
}

/// Marks the token as minted, or with None removes the mark. Logged as well
/// as returned.
pub(crate) fn mark_minted(path: &Path, token: Option<&str>) -> io::Result<()> {
    let marker = minted_marker(path);
    let result = match token {
        Some(token) => crate::storage::replace(&marker, digest(token).as_bytes()),
        None => crate::storage::remove(&marker),
    };
    if let Err(error) = &result {
        log::warn!("could not update the minted-token marker: {error}");
    }
    result
}

/// Puts back the marker `read_mark` found.
pub(crate) fn restore_mark(path: &Path, mark: Option<Vec<u8>>) {
    let marker = minted_marker(path);
    let result = match mark {
        Some(mark) => crate::storage::replace(&marker, &mark),
        None => crate::storage::remove(&marker),
    };
    if let Err(error) = result {
        log::warn!("could not restore the minted-token marker: {error}");
    }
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
        mark_minted(&path, Some("lio_minted")).unwrap();
        assert_eq!(saved_minted(&path).as_deref(), Some("lio_minted"));
        mark_minted(&path, None).unwrap();
        mark_minted(&path, None).unwrap();
        assert_eq!(saved_minted(&path), None);
        mark_minted(&path, Some("lio_minted")).unwrap();
        fs::remove_file(&path).unwrap();
        assert_eq!(saved_minted(&path), None, "a marker without a token names none");
        // A token saved over a marked one (by an older build, or a crash
        // after the mark was written) is not the one the mark names.
        save(&path, "lip_pasted").unwrap();
        assert_eq!(saved_minted(&path), None, "the mark names another token");
        // An earlier build's empty marker still marks the saved token.
        fs::write(dir.join("token-minted"), b"").unwrap();
        assert_eq!(saved_minted(&path).as_deref(), Some("lip_pasted"));
        // Put back as it was found.
        let mark = read_mark(&path);
        mark_minted(&path, Some("lio_other")).unwrap();
        restore_mark(&path, mark);
        assert_eq!(saved_minted(&path).as_deref(), Some("lip_pasted"));
        restore_mark(&path, None);
        assert_eq!(read_mark(&path), None);
        // A marker that cannot be written or removed says so.
        fs::create_dir(dir.join("token-minted")).unwrap();
        assert!(mark_minted(&path, None).is_err());
        assert!(mark_minted(&path, Some("lio_minted")).is_err());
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
