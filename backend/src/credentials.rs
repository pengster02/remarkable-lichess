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
// holds a digest of each token it marks, one per line, so it never marks
// another token: one an older build saved without knowing the marker, or one
// a crash left saved partway through a sign-in. While a QR sign-in replaces a
// minted token, the marker names both, so whichever is saved when the power
// goes stays marked. An empty marker is an earlier build's, written once its
// token was saved, and still marks it.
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

/// Whether a marker is an earlier build's, which marks whatever is saved.
pub(crate) fn is_earlier_mark(mark: &[u8]) -> bool {
    mark.iter().all(u8::is_ascii_whitespace)
}

/// The saved token, if this app minted it.
pub(crate) fn saved_minted(path: &Path) -> Option<String> {
    let mark = read_mark(path)?;
    let saved = std::fs::read_to_string(path).ok()?;
    let token = saved.trim();
    let named = digest(token);
    let marks_it = is_earlier_mark(&mark)
        || String::from_utf8_lossy(&mark).lines().any(|line| line.trim() == named);
    (!token.is_empty() && marks_it).then(|| token.to_owned())
}

/// Marks these tokens as minted; with none, removes the mark. Logged as well
/// as returned.
pub(crate) fn mark(path: &Path, tokens: &[&str]) -> io::Result<()> {
    let marker = minted_marker(path);
    let result = if tokens.is_empty() {
        crate::storage::remove(&marker)
    } else {
        let lines: Vec<String> = tokens.iter().map(|token| digest(token)).collect();
        crate::storage::replace(&marker, lines.join("\n").as_bytes())
    };
    if let Err(error) = &result {
        log::warn!("could not update the minted-token marker: {error}");
    }
    result
}

/// How a sign-in settles the mark around saving its token, so that a crash
/// at any step leaves the token then saved marked as it should be. Before a
/// QR token is saved, the mark names it beside the minted token it replaces.
/// A pasted token is saved first and the mark removed after, as it names no
/// pasted token; an earlier build's empty marker, which would, is first made
/// to name the token saved now (or else removed).
pub(crate) struct SignInMark {
    found: Option<Vec<u8>>,
    before: Option<Vec<String>>,
    after: Option<Vec<String>>,
    minted: bool,
    /// The minted token the sign-in replaces, to revoke once it is saved.
    pub replaced: Option<String>,
}

impl SignInMark {
    pub(crate) fn new(path: &Path, token: &str, minted: bool) -> Self {
        let replacing = std::fs::read_to_string(path).ok().is_none_or(|saved| saved.trim() != token.trim());
        let replaced = saved_minted(path).filter(|_| replacing);
        let found = read_mark(path);
        let earlier = found.as_deref().is_some_and(is_earlier_mark);
        let (before, after) = if minted {
            (Some(replaced.iter().cloned().chain([token.to_owned()]).collect()), Some(vec![token.to_owned()]))
        } else if replacing && found.is_some() {
            (earlier.then(|| replaced.iter().cloned().collect()), Some(Vec::new()))
        } else {
            (None, None)
        };
        Self { found, before, after, minted, replaced }
    }

    /// A minted token whose mark cannot be written must not be saved; for a
    /// pasted one, an earlier marker that cannot name the saved token is
    /// removed instead.
    pub(crate) fn before_save(&self, path: &Path) -> io::Result<()> {
        let Some(names) = &self.before else { return Ok(()) };
        let names: Vec<&str> = names.iter().map(String::as_str).collect();
        mark(path, &names).or_else(|error| if self.minted { Err(error) } else { mark(path, &[]) })
    }

    /// Best effort: a mark left naming a token no longer saved marks nothing.
    pub(crate) fn after_save(&self, path: &Path) {
        if let Some(names) = &self.after {
            let names: Vec<&str> = names.iter().map(String::as_str).collect();
            let _ = mark(path, &names);
        }
    }

    /// The save failed: the mark goes back as it was found.
    pub(crate) fn undo(self, path: &Path) {
        if self.before.is_some() {
            restore_mark(path, self.found);
        }
    }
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
        mark(&path, &["lio_minted"]).unwrap();
        assert_eq!(saved_minted(&path).as_deref(), Some("lio_minted"));
        mark(&path, &[]).unwrap();
        mark(&path, &[]).unwrap();
        assert_eq!(saved_minted(&path), None);
        mark(&path, &["lio_minted"]).unwrap();
        fs::remove_file(&path).unwrap();
        assert_eq!(saved_minted(&path), None, "a marker without a token names none");
        // A token saved over a marked one (by an older build, or a crash
        // partway through a sign-in) is not the one the mark names.
        save(&path, "lip_pasted").unwrap();
        assert_eq!(saved_minted(&path), None, "the mark names another token");
        // Both tokens of a QR sign-in under way are marked.
        mark(&path, &["lio_old", "lio_new"]).unwrap();
        for token in ["lio_old", "lio_new"] {
            save(&path, token).unwrap();
            assert_eq!(saved_minted(&path).as_deref(), Some(token));
        }
        // An earlier build's empty marker still marks the saved token.
        fs::write(dir.join("token-minted"), b"").unwrap();
        assert!(is_earlier_mark(&read_mark(&path).unwrap()));
        assert_eq!(saved_minted(&path).as_deref(), Some("lio_new"));
        // Put back as it was found.
        let found = read_mark(&path);
        mark(&path, &["lio_other"]).unwrap();
        assert!(!is_earlier_mark(&read_mark(&path).unwrap()));
        restore_mark(&path, found);
        assert_eq!(saved_minted(&path).as_deref(), Some("lio_new"));
        restore_mark(&path, None);
        assert_eq!(read_mark(&path), None);
        // A marker that cannot be written or removed says so.
        fs::create_dir(dir.join("token-minted")).unwrap();
        assert!(mark(&path, &[]).is_err());
        assert!(mark(&path, &["lio_minted"]).is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_crash_at_any_step_of_a_sign_in_leaves_the_saved_token_marked_as_it_should_be() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-mark-steps-{}", std::process::id()));
        let path = dir.join("token");
        // (saved token, its mark, the new token, minted)
        let earlier = Some(Vec::new());
        let cases = [
            ("lio_old", Some(vec!["lio_old"]), "lio_new", true),
            ("lio_old", Some(vec!["lio_old"]), "lip_new", false),
            ("lio_old", earlier.clone(), "lio_new", true),
            ("lio_old", earlier.clone(), "lip_new", false),
            ("lip_old", None, "lio_new", true),
            ("lip_old", None, "lip_new", false),
            ("lip_old", Some(vec!["lio_gone"]), "lip_new", false),
        ];
        for (index, (old, old_mark, new, minted)) in cases.into_iter().enumerate() {
            let set_up = || {
                let _ = fs::remove_dir_all(&dir);
                fs::create_dir_all(&dir).unwrap();
                save(&path, old).unwrap();
                match &old_mark {
                    Some(names) if names.is_empty() => fs::write(dir.join("token-minted"), b"").unwrap(),
                    Some(names) => mark(&path, names).unwrap(),
                    None => {}
                }
                saved_minted(&path)
            };
            let old_minted = set_up();
            let new_minted = minted.then(|| new.to_owned());
            // The power goes before the token is saved...
            let steps = SignInMark::new(&path, new, minted);
            assert_eq!(steps.replaced, old_minted, "{index}");
            steps.before_save(&path).unwrap();
            assert_eq!(saved_minted(&path), old_minted, "{index}: before the save");
            // ...or once it is, before the mark is settled...
            save(&path, new).unwrap();
            assert_eq!(saved_minted(&path), new_minted, "{index}: after the save");
            // ...or not at all.
            steps.after_save(&path);
            assert_eq!(saved_minted(&path), new_minted, "{index}: settled");
            assert_eq!(read_mark(&path), minted.then(|| digest(new).into_bytes()), "{index}: names only what is saved");
            // A save that fails puts the mark back.
            assert_eq!(set_up(), old_minted);
            let found = read_mark(&path);
            let steps = SignInMark::new(&path, new, minted);
            steps.before_save(&path).unwrap();
            steps.undo(&path);
            assert_eq!(read_mark(&path), found, "{index}: undone");
        }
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
