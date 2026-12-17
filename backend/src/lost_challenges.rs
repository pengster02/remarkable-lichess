//! Real-time challenges whose connection dropped, kept on disk until the
//! tablet has withdrawn them. Lichess keeps such a challenge acceptable for
//! three hours (it goes Offline and leaves the challenge list), so a player
//! who closes the app after losing the connection could otherwise have a
//! friend start a game nobody is at the board for. The next sign-in of the
//! same account within those hours takes the withdrawal up again.

use std::path::Path;
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::protocol::OutgoingChallenge;

const FILE: &str = "lost-challenges.json";

// One read-modify-write at a time within this backend.
static FILE_LOCK: Mutex<()> = Mutex::new(());

#[derive(Serialize, Deserialize)]
struct Lost {
    account: String,
    challenge: OutgoingChallenge,
    // Wall-clock seconds: the boot clock starts again after a restart.
    lost_at: u64,
}

fn wall_seconds(time: SystemTime) -> u64 {
    time.duration_since(UNIX_EPOCH).map_or(0, |since| since.as_secs())
}

// How long ago it was lost; none for a time ahead of the clock (set back
// since), which counts as just lost.
fn elapsed(lost: &Lost, now: SystemTime) -> Duration {
    Duration::from_secs(wall_seconds(now).saturating_sub(lost.lost_at))
}

// How long a row this version cannot read is kept for the version that
// wrote it: well past the three hours Lichess keeps the challenge.
const OTHER_ROW_LIFETIME: Duration = Duration::from_secs(24 * 60 * 60);

/// The rows on disk, each read on its own so one this version cannot read
/// (another version's) leaves the rest; those come back as they are, to be
/// written back unchanged while the day they were lost lasts. None when the
/// file is there but cannot be read at all, so nothing overwrites it.
fn read(config_dir: &Path) -> Option<(Vec<Lost>, Vec<serde_json::Value>)> {
    let bytes = match std::fs::read(config_dir.join(FILE)) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Some(Default::default()),
        Err(error) => {
            log::warn!("could not read {FILE}: {error}");
            return None;
        }
    };
    let rows = match serde_json::from_slice::<Vec<serde_json::Value>>(&bytes) {
        Ok(rows) => rows,
        Err(error) => {
            log::warn!("ignoring unreadable {FILE}: {error}");
            return Some(Default::default());
        }
    };
    let now = wall_seconds(SystemTime::now());
    let (mut kept, mut other) = (Vec::new(), Vec::new());
    for row in rows {
        match serde_json::from_value::<Lost>(row.clone()) {
            Ok(lost) => kept.push(lost),
            Err(error) => {
                log::warn!("leaving a row of {FILE} this version cannot read: {error}");
                let lost_at = row.get("lost_at").and_then(serde_json::Value::as_u64);
                if lost_at.is_some_and(|at| now.saturating_sub(at) < OTHER_ROW_LIFETIME.as_secs()) {
                    other.push(row);
                }
            }
        }
    }
    Some((kept, other))
}

fn write(config_dir: &Path, kept: &[Lost], other: &[serde_json::Value]) {
    let path = config_dir.join(FILE);
    let result = if kept.is_empty() && other.is_empty() {
        crate::storage::remove(&path)
    } else {
        kept.iter().map(serde_json::to_value).chain(other.iter().cloned().map(Ok))
            .collect::<Result<Vec<_>, _>>()
            .and_then(|rows| serde_json::to_vec(&rows)).map_err(std::io::Error::other)
            .and_then(|contents| crate::storage::replace(&path, &contents))
    };
    if let Err(error) = result {
        log::warn!("could not save {FILE}: {error}");
    }
}

// `change` says whether it changed anything worth writing.
fn update(config_dir: &Path, change: impl FnOnce(&mut Vec<Lost>) -> bool) {
    let _guard = FILE_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some((mut kept, other)) = read(config_dir) else { return };
    if change(&mut kept) {
        write(config_dir, &kept, &other);
    }
}

/// Keeps a lost challenge of the account's until `forget`, dropping any
/// Lichess no longer keeps.
pub(crate) fn keep(config_dir: &Path, account: &str, challenge: &OutgoingChallenge, lifetime: Duration) {
    let now = SystemTime::now();
    update(config_dir, |kept| {
        kept.retain(|lost| lost.challenge.id != challenge.id && elapsed(lost, now) < lifetime);
        kept.push(Lost { account: account.to_owned(), challenge: challenge.clone(), lost_at: wall_seconds(now) });
        true
    });
}

/// Drops a challenge the tablet has withdrawn, or no longer needs to.
pub(crate) fn forget(config_dir: &Path, id: &str) {
    update(config_dir, |kept| {
        let count = kept.len();
        kept.retain(|lost| lost.challenge.id != id);
        kept.len() != count
    });
}

/// The account's lost challenges Lichess may still keep, with how long ago
/// each was lost. They stay on disk until forgotten; those past `lifetime`
/// are dropped.
pub(crate) fn of_account(config_dir: &Path, account: &str, lifetime: Duration) -> Vec<(OutgoingChallenge, Duration)> {
    let now = SystemTime::now();
    let mut found = Vec::new();
    update(config_dir, |kept| {
        let count = kept.len();
        kept.retain(|lost| elapsed(lost, now) < lifetime);
        found = kept.iter().filter(|lost| lost.account.eq_ignore_ascii_case(account))
            .map(|lost| (lost.challenge.clone(), elapsed(lost, now))).collect();
        kept.len() != count
    });
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::ChallengeTimeControlKind;

    fn row(id: &str) -> OutgoingChallenge {
        OutgoingChallenge {
            id: id.into(), opponent: Some("Friend".into()), opponent_title: None, opponent_rating: Some(1600),
            opponent_provisional: true, open: false, your_color: Some("white".into()), initial_placement: None,
            limit_seconds: Some(300), increment_seconds: Some(3), time_control: ChallengeTimeControlKind::Clock,
            days_per_turn: None, variant: Some("standard".into()), rated: Some(false),
        }
    }

    fn folder(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("lost-challenges-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    const HOURS: Duration = Duration::from_secs(3 * 60 * 60);

    #[test]
    fn a_lost_challenge_is_kept_for_its_account_until_forgotten() {
        let dir = folder("kept");
        keep(&dir, "me", &row("lost0001"), HOURS);
        keep(&dir, "other", &row("lost0002"), HOURS);
        let mine = of_account(&dir, "Me", HOURS);
        assert_eq!(mine.len(), 1);
        assert_eq!(mine[0].0, row("lost0001"), "kept whole");
        assert!(mine[0].1 < Duration::from_secs(60));
        assert_eq!(of_account(&dir, "me", HOURS).len(), 1, "reading keeps it");
        // Kept again (a second loss of the same id): once.
        keep(&dir, "me", &row("lost0001"), HOURS);
        assert_eq!(of_account(&dir, "me", HOURS).len(), 1);
        forget(&dir, "lost0001");
        assert!(of_account(&dir, "me", HOURS).is_empty());
        forget(&dir, "lost0002");
        assert!(!dir.join(FILE).exists(), "nothing left, no file");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    // A row this version cannot read (another version's) leaves the rest.
    #[test]
    fn an_unreadable_row_leaves_the_others() {
        let dir = folder("unreadable-row");
        keep(&dir, "me", &row("lost0001"), HOURS);
        let mut rows: Vec<serde_json::Value> = serde_json::from_slice(&std::fs::read(dir.join(FILE)).unwrap()).unwrap();
        // Another version's row, lost an hour ago, and an old one.
        let other = serde_json::json!({"account": "me", "challenge": {"id": 7},
            "lost_at": wall_seconds(SystemTime::now()) - 3600});
        rows.insert(0, other.clone());
        rows.insert(0, serde_json::json!({"account": "me", "challenge": {"id": 8}, "lost_at": 1}));
        std::fs::write(dir.join(FILE), serde_json::to_vec(&rows).unwrap()).unwrap();
        let mine = of_account(&dir, "me", HOURS);
        assert_eq!(mine.len(), 1);
        assert_eq!(mine[0].0, row("lost0001"));
        // A write keeps the other version's row as it was, not the old one.
        forget(&dir, "lost0001");
        let rows: Vec<serde_json::Value> = serde_json::from_slice(&std::fs::read(dir.join(FILE)).unwrap()).unwrap();
        assert_eq!(rows, [other]);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn one_lichess_no_longer_keeps_is_dropped() {
        let dir = folder("expired");
        let old = Lost { account: "me".into(), challenge: row("old00001"), lost_at: wall_seconds(SystemTime::now()) - HOURS.as_secs() };
        let ahead = Lost { account: "me".into(), challenge: row("ahead001"), lost_at: wall_seconds(SystemTime::now()) + 600 };
        write(&dir, &[old, ahead], &[]);
        let mine = of_account(&dir, "me", HOURS);
        assert_eq!(mine.iter().map(|(sent, _)| sent.id.as_str()).collect::<Vec<_>>(), ["ahead001"]);
        assert_eq!(mine[0].1, Duration::ZERO, "a time ahead of the clock counts as just lost");
        assert_eq!(read(&dir).unwrap().0.len(), 1, "the expired one is dropped from disk");
        std::fs::write(dir.join(FILE), b"not json").unwrap();
        assert!(of_account(&dir, "me", HOURS).is_empty());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
