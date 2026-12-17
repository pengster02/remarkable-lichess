use crate::game::{replay::{fen_string, play_san}, rules::starting_position};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use shakmaty::Chess;
use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{self, Read};
use std::path::{Path, PathBuf};

// AppLoad sends each JSON payload as one Unix socket packet.
const MAX_SNAPSHOT_BYTES: usize = 96 * 1024;

#[derive(Debug, Default, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct ReviewVariations {
    pub positions: Vec<VariationPosition>,
}

// Keys (ply and FEN, no lines) of other replays' roots that a save had to
// keep aside for want of room. They live in their own small file beside the
// ledger, so they never take a line's room, the ledger keeps the format an
// older build reads, and a damaged record costs only its notice.
const MAX_KEPT_ASIDE_BYTES: usize = 16 * 1024;

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
struct RootKey {
    ply: u32,
    fen: String,
}

impl RootKey {
    fn matches_archive(&self, archive_fens: &[String]) -> bool {
        archive_fens.get(self.ply as usize) == Some(&self.fen)
    }
}

/// What `load` found for this replay.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Loaded {
    pub variations: ReviewVariations,
    /// An unreadable ledger was set aside to give this replay a fresh start.
    pub set_aside: bool,
    /// Lines of this replay were kept aside when another replay's save
    /// found no room for them.
    pub kept_aside: bool,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct VariationPosition {
    pub ply: u32,
    pub fen: String,
    pub nodes: Vec<VariationNode>,
}

// Earlier parent indices share prefixes and rule out cycles. Entire lines
// duplicate prefixes, while FEN keys merge distinct paths and repeated positions.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct VariationNode {
    pub parent: Option<u32>,
    pub san: String,
    pub fen: String,
}

impl ReviewVariations {
    fn normalize_against(&mut self, archive_fens: &[String]) -> io::Result<()> {
        let mut plies = HashSet::new();
        for position in &mut self.positions {
            let expected = archive_fens.get(position.ply as usize)
                .ok_or_else(|| invalid("variation starts outside the archive"))?;
            let root = position.parse_root()?;
            if !plies.insert(position.ply) || fen_string(&root) != *expected {
                return Err(invalid("invalid variation starting position"));
            }
            position.fen.clone_from(expected);
            position.normalize_nodes(&root)?;
        }
        Ok(())
    }
}

impl VariationPosition {
    fn parse_root(&self) -> io::Result<Chess> {
        starting_position(&self.fen).map_err(|_| invalid("invalid variation starting position"))
    }

    fn matches_archive(&self, archive_fens: &[String]) -> bool {
        archive_fens.get(self.ply as usize) == Some(&self.fen)
    }

    fn normalize_nodes(&mut self, root: &Chess) -> io::Result<()> {
        // Reuse verified parent positions. Replaying every prefix repeats
        // work, and using the stored board alone can accept unrelated moves.
        let mut boards: Vec<Chess> = Vec::with_capacity(self.nodes.len());
        for node in &mut self.nodes {
            let parent = match node.parent {
                Some(parent) => boards.get(parent as usize)
                    .ok_or_else(|| invalid("invalid variation parent"))?,
                None => root,
            };
            let mut board = parent.clone();
            let san = play_san(&mut board, &node.san).map_err(|_| invalid("illegal variation move"))?;
            let fen = fen_string(&board);
            if node.fen != fen {
                let stored = starting_position(&node.fen).map_err(|_| invalid("invalid variation position"))?;
                if fen_string(&stored) != fen {
                    return Err(invalid("variation move does not reach its stored position"));
                }
            }
            node.san = san;
            node.fen = fen;
            boards.push(board);
        }
        Ok(())
    }
}

fn invalid(message: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

fn path(config_dir: &Path, account_id: &str, game_id: &str) -> PathBuf {
    // Per-game hashes avoid exposing identifiers in paths or rewriting an account-wide file.
    // A build rewrites a ledger whole, dropping fields it does not know, and
    // sets aside one it cannot read (larger, or with moves it refuses), so a
    // format an older build would read wrongly belongs in a new folder (v2).
    let mut key = Sha256::new();
    key.update((account_id.len() as u64).to_be_bytes());
    key.update(account_id.as_bytes());
    key.update(game_id.as_bytes());
    config_dir.join("review-variations-v1").join(format!("{:x}.json", key.finalize()))
}

fn read_ledger(path: &Path) -> io::Result<ReviewVariations> {
    let file = match File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(ReviewVariations::default()),
        Err(error) => return Err(error),
    };
    let mut bytes = Vec::new();
    file.take((MAX_SNAPSHOT_BYTES + 1) as u64).read_to_end(&mut bytes)?;
    if bytes.len() > MAX_SNAPSHOT_BYTES {
        return Err(invalid("saved variations exceed the supported size"));
    }
    let mut variations: ReviewVariations = serde_json::from_slice(&bytes)
        .map_err(|_| invalid("saved variations are not a variation ledger"))?;
    for position in &mut variations.positions {
        let root = position.parse_root()?;
        position.fen = fen_string(&root);
        position.normalize_nodes(&root)?;
    }
    let mut roots = HashSet::new();
    for position in &variations.positions {
        if !roots.insert((position.ply, &position.fen)) {
            return Err(invalid("duplicate saved variation root"));
        }
    }
    Ok(variations)
}

fn kept_aside_path(ledger: &Path) -> PathBuf {
    ledger.with_extension("kept-aside")
}

/// The keys recorded beside a ledger. They only raise a notice, so a record
/// that does not read as one counts as none, and an entry that does not read
/// as a key is skipped; an error the file system gives stays an error, so a
/// save does not overwrite keys it could not see.
fn read_kept_aside(ledger: &Path) -> io::Result<Vec<RootKey>> {
    let mut bytes = Vec::new();
    let read = File::open(kept_aside_path(ledger))
        .and_then(|file| file.take((MAX_KEPT_ASIDE_BYTES + 1) as u64).read_to_end(&mut bytes));
    let entries = match read {
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(error),
        Ok(_) if bytes.len() > MAX_KEPT_ASIDE_BYTES => Err("past its size limit".into()),
        Ok(_) => serde_json::from_slice::<Vec<serde_json::Value>>(&bytes).map_err(|error| error.to_string()),
    };
    let entries = entries.unwrap_or_else(|error| {
        log::warn!("ignoring the record of review variations kept aside: {error}");
        Vec::new()
    });
    let mut seen = HashSet::new();
    Ok(entries.into_iter()
        .filter_map(|entry| serde_json::from_value::<RootKey>(entry).ok())
        .filter_map(|mut key| {
            key.fen = fen_string(&starting_position(&key.fen).ok()?);
            Some(key)
        })
        .filter(|key| seen.insert(key.clone()))
        .collect())
}

/// Records the keys beside the ledger, the oldest dropped first past the
/// record's limit; none removes the record.
fn write_kept_aside(ledger: &Path, mut keys: Vec<RootKey>) -> io::Result<()> {
    let file = kept_aside_path(ledger);
    let lengths = keys.iter().map(|key| serde_json::to_vec(key).map(|bytes| bytes.len()))
        .collect::<Result<Vec<_>, _>>()?;
    // Brackets, each key, and a comma between each two.
    let mut total = 2 + lengths.iter().sum::<usize>() + keys.len().saturating_sub(1);
    let mut oldest_kept = 0;
    while total > MAX_KEPT_ASIDE_BYTES && oldest_kept < keys.len() {
        total -= lengths[oldest_kept] + usize::from(oldest_kept + 1 < keys.len());
        oldest_kept += 1;
    }
    if oldest_kept > 0 {
        log::warn!("dropping the oldest {oldest_kept} records of review variations kept aside");
        keys.drain(..oldest_kept);
    }
    if keys.is_empty() {
        return match fs::remove_file(&file) {
            Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
            _ => Ok(()),
        };
    }
    crate::storage::replace(&file, &serde_json::to_vec(&keys)?)
}

// A ledger this game can no longer use whole (unreadable, or too full of
// another replay's roots to take this one's) is kept beside it under a new
// name rather than deleted or left to block every save.
fn set_aside(file: &Path) -> io::Result<()> {
    set_aside_at(file, stamp())
}

// Never over another set-aside ledger (a clock that cannot be read stamps
// every one alike).
fn set_aside_at(file: &Path, stamp: u128) -> io::Result<()> {
    let aside = (0..).map(|attempt| aside_name(file, stamp, attempt)).find(|aside| !aside.exists())
        .expect("some name is free");
    fs::rename(file, aside)
}

fn stamp() -> u128 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |since| since.as_nanos())
}

fn aside_name(file: &Path, stamp: u128, attempt: u32) -> PathBuf {
    let mut aside = file.as_os_str().to_owned();
    match attempt {
        0 => aside.push(format!(".{stamp}.set-aside")),
        _ => aside.push(format!(".{stamp}-{attempt}.set-aside")),
    }
    PathBuf::from(aside)
}

// A save that sets the ledger aside keeps it in place until the new one is
// written: moved first, a full disk would leave neither, and every replay's
// lines would vanish with no notice. A link costs no room; a copy, on disk
// before the new ledger replaces this one, serves where the file system has
// no links. Neither ever writes over a file already there.
fn copy_aside(file: &Path) -> io::Result<PathBuf> {
    copy_aside_at(file, stamp())
}

fn copy_aside_at(file: &Path, stamp: u128) -> io::Result<PathBuf> {
    for attempt in 0..1000 {
        let aside = aside_name(file, stamp, attempt);
        let error = match fs::hard_link(file, &aside) {
            Ok(()) => return Ok(aside),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => error,
        };
        log::warn!("copying the review variations to set aside, as linking failed: {error}");
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        let mut copy = match options.open(&aside) {
            Ok(copy) => copy,
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        };
        let copied = File::open(file).and_then(|mut source| io::copy(&mut source, &mut copy))
            .and_then(|_| copy.sync_all());
        if let Err(error) = copied {
            drop(copy);
            let _ = fs::remove_file(&aside);
            return Err(error);
        }
        return Ok(aside);
    }
    Err(io::Error::new(io::ErrorKind::AlreadyExists, "no free name to set the review variations aside"))
}

/// The ledger's content, or None (set aside first) when it cannot be read as
/// one; an error the file system gives stays an error.
fn read_or_set_aside(file: &Path) -> io::Result<Option<ReviewVariations>> {
    match read_ledger(file) {
        Ok(variations) => Ok(Some(variations)),
        Err(error) if error.kind() == io::ErrorKind::InvalidData => {
            log::warn!("setting aside saved review variations: {error}");
            set_aside(file)?;
            Ok(None)
        }
        Err(error) => Err(error),
    }
}

/// This replay's saved variations, and what was set aside on their account.
pub fn load(
    config_dir: &Path, account_id: &str, game_id: &str, archive_fens: &[String],
) -> io::Result<Loaded> {
    let file = path(config_dir, account_id, game_id);
    let read = read_or_set_aside(&file)?;
    let kept_aside = read_kept_aside(&file).unwrap_or_else(|error| {
        log::warn!("could not read the record of review variations kept aside: {error}");
        Vec::new()
    }).iter().any(|key| key.matches_archive(archive_fens));
    let Some(mut variations) = read else {
        return Ok(Loaded { variations: ReviewVariations::default(), set_aside: true, kept_aside });
    };
    variations.positions.retain(|position| position.matches_archive(archive_fens));
    Ok(Loaded { variations, set_aside: false, kept_aside })
}

/// The variations as `save` would write them: moves in Lichess's notation and
/// positions as this board writes them, which can be longer than sent.
pub fn normalized(archive_fens: &[String], mut variations: ReviewVariations) -> io::Result<ReviewVariations> {
    variations.normalize_against(archive_fens)?;
    Ok(variations)
}

/// Saves this replay's variations; true when the previous ledger was set
/// aside, unreadable or too full of other replays' roots to keep beside them.
pub fn save(
    config_dir: &Path, account_id: &str, game_id: &str, archive_fens: &[String], mut variations: ReviewVariations,
) -> io::Result<bool> {
    variations.normalize_against(archive_fens)?;
    let full = || io::Error::new(io::ErrorKind::FileTooLarge, "saved variations exceed the supported size");
    let own = serde_json::to_vec(&variations)?;
    if own.len() > MAX_SNAPSHOT_BYTES {
        return Err(full());
    }
    let file = path(config_dir, account_id, game_id);
    let (bytes, set_aside_previous, kept_aside_now) = match read_ledger(&file) {
        Ok(previous) => {
            // Preserve roots if an export changes again. Replay-hash files hide shared
            // roots, and read-only projection blocks saves on the corrected replay.
            let others: Vec<VariationPosition> = previous.positions.into_iter()
                .filter(|position| !position.matches_archive(archive_fens)).collect();
            let mut combined = variations.clone();
            combined.positions.extend(others.iter().cloned());
            let bytes = serde_json::to_vec(&combined)?;
            if bytes.len() <= MAX_SNAPSHOT_BYTES {
                (bytes, false, Vec::new())
            } else {
                (own, true, others)
            }
        }
        Err(error) if error.kind() == io::ErrorKind::InvalidData => (own, true, Vec::new()),
        Err(error) => return Err(error),
    };
    fs::create_dir_all(file.parent().expect("variation file has a parent"))?;
    let aside = if set_aside_previous {
        log::warn!("setting aside saved review variations this replay cannot keep beside its own");
        Some(copy_aside(&file)?)
    } else {
        None
    };
    if let Err(error) = crate::storage::replace(&file, &bytes) {
        if let Some(aside) = aside {
            let _ = fs::remove_file(aside);
        }
        return Err(error);
    }
    // This replay's own save answers the record of its roots kept aside; the
    // other replays' roots that just went aside join it, newest last. The
    // record only raises a notice, so failing to keep it never fails the save.
    let mut keys = match read_kept_aside(&file) {
        Ok(keys) => keys,
        Err(error) => {
            log::warn!("left the record of review variations kept aside unchanged: {error}");
            return Ok(set_aside_previous);
        }
    };
    let recorded = keys.len();
    keys.retain(|key| !key.matches_archive(archive_fens));
    if keys.len() < recorded || !kept_aside_now.is_empty() {
        for position in kept_aside_now {
            let key = RootKey { ply: position.ply, fen: position.fen };
            if !keys.contains(&key) {
                keys.push(key);
            }
        }
        if let Err(error) = write_kept_aside(&file, keys) {
            log::warn!("could not record review variations kept aside: {error}");
        }
    }
    Ok(set_aside_previous)
}

#[cfg(test)]
mod tests {
    use super::*;

    const START: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
    const E4: &str = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1";
    const E5: &str = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2";
    const D4: &str = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1";
    const C4: &str = "rnbqkbnr/pppppppp/8/8/2P5/8/PP1PPPPP/RNBQKBNR b KQkq - 0 1";

    fn test_directory() -> PathBuf {
        let mut random = [0; 8];
        getrandom::fill(&mut random).unwrap();
        std::env::temp_dir().join(format!("rm-lichess-variations-{:x}", u64::from_ne_bytes(random)))
    }

    fn branch(ply: u32, fen: &str, moves: impl IntoIterator<Item = &'static str>) -> VariationPosition {
        let mut board = starting_position(fen).unwrap();
        let nodes = moves.into_iter().enumerate().map(|(index, san)| VariationNode {
            parent: index.checked_sub(1).map(|parent| parent as u32),
            san: play_san(&mut board, san).unwrap(),
            fen: fen_string(&board),
        }).collect();
        VariationPosition { ply, fen: fen.into(), nodes }
    }

    #[test]
    fn saves_a_fork_by_account_and_game_and_rejects_a_cyclic_replacement() {
        let dir = test_directory();
        let variations = ReviewVariations { positions: vec![VariationPosition {
            ply: 0, fen: START.to_string(), nodes: vec![
                VariationNode { parent: None, san: "e4".into(), fen: E4.into() },
                VariationNode { parent: Some(0), san: "e5".into(), fen: E5.into() },
                VariationNode { parent: None, san: "d4".into(), fen: D4.into() },
            ],
        }] };
        let account = "alice";
        let game = "example";
        let archive = [START.into(), E4.into(), E5.into()];
        assert_eq!(load(&dir, account, game, &archive).unwrap().variations, ReviewVariations::default());
        save(&dir, account, game, &archive, variations.clone()).unwrap();
        assert_eq!(load(&dir, account, game, &archive).unwrap().variations, variations);
        assert_eq!(load(&dir, "bob", game, &archive).unwrap().variations, ReviewVariations::default());
        assert_eq!(load(&dir, account, "another-game", &archive).unwrap().variations, ReviewVariations::default());
        let mut invalid = variations.clone();
        invalid.positions[0].nodes[0].parent = Some(1);
        assert!(save(&dir, account, game, &archive, invalid).is_err());
        assert_eq!(load(&dir, account, game, &archive).unwrap().variations, variations);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn validates_each_move_and_its_root_against_the_same_archive_ply() {
        let archive = [START.into(), E4.into(), E5.into()];
        let valid = ReviewVariations { positions: vec![VariationPosition {
            ply: 1,
            fen: E4.replace(" - 0 1", " e3 0 1"),
            nodes: vec![VariationNode {
                parent: None, san: "e5#".into(), fen: E5.replace(" - 0 2", " e6 0 2"),
            }],
        }] };
        let mut normalized = valid.clone();
        normalized.normalize_against(&archive).unwrap();
        assert_eq!(normalized.positions[0].fen, E4);
        assert_eq!(normalized.positions[0].nodes[0].fen, E5);
        assert_eq!(normalized.positions[0].nodes[0].san, "e5");

        let mut wrong_ply = valid.clone();
        wrong_ply.positions[0].ply = 2;
        let mut outside_archive = valid.clone();
        outside_archive.positions[0].ply = 3;
        let mut wrong_fen = valid.clone();
        wrong_fen.positions[0].nodes[0].fen = D4.into();
        let mut wrong_counter = valid.clone();
        wrong_counter.positions[0].nodes[0].fen = E5.replace("0 2", "1 2");
        let mut illegal_move = valid.clone();
        illegal_move.positions[0].nodes[0].san = "e4".into();
        let mut duplicate_root = valid.clone();
        duplicate_root.positions.push(normalized.positions[0].clone());

        for mut invalid_tree in [wrong_ply, outside_archive, wrong_fen, wrong_counter, illegal_move, duplicate_root] {
            assert_eq!(invalid_tree.normalize_against(&archive).unwrap_err().kind(), io::ErrorKind::InvalidData);
        }
    }

    #[test]
    fn saves_corrected_roots_and_shares_only_matching_archive_positions() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into(), E5.into()];
        let corrected = [START.into(), D4.into()];
        let shortened = [START.into()];
        let shared = branch(0, START, ["c4"]);
        let after_e4 = branch(1, E4, ["c5"]);
        let after_d4 = branch(1, D4, ["Nf6"]);
        let later = branch(2, E5, ["Nf3"]);
        let initial = ReviewVariations { positions: vec![shared.clone(), after_e4.clone(), later.clone()] };
        save(&dir, account, game, &original, initial.clone()).unwrap();
        let file = path(&dir, account, game);
        let before = fs::read(&file).unwrap();
        let projected = ReviewVariations { positions: vec![shared.clone()] };
        assert_eq!(load(&dir, account, game, &corrected).unwrap().variations, projected);
        assert_eq!(load(&dir, account, game, &shortened).unwrap().variations, projected);
        assert_eq!(fs::read(&file).unwrap(), before);
        assert!(save(&dir, account, game, &corrected, initial).is_err());
        assert_eq!(fs::read(&file).unwrap(), before);

        let updated = ReviewVariations { positions: vec![shared.clone(), after_d4.clone()] };
        save(&dir, account, game, &corrected, updated.clone()).unwrap();
        assert_eq!(load(&dir, account, game, &corrected).unwrap().variations, updated);
        assert_eq!(load(&dir, account, game, &original).unwrap().variations.positions,
            [shared, after_e4.clone(), later.clone()]);

        save(&dir, account, game, &shortened, ReviewVariations::default()).unwrap();
        assert_eq!(load(&dir, account, game, &corrected).unwrap().variations.positions, [after_d4]);
        assert_eq!(load(&dir, account, game, &original).unwrap().variations.positions, [after_e4, later]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn corrupt_ledgers_are_set_aside_and_a_fresh_one_starts() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let archive = [START.into(), D4.into()];
        let file = path(&dir, account, game);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        let shared = branch(0, START, ["e4"]);
        let dormant = branch(1, E4, ["c5"]);
        let mut duplicate = dormant.clone();
        duplicate.fen = E4.replace(" - 0 1", " e3 0 1");
        let mut invalid_fen = dormant.clone();
        invalid_fen.fen = "invalid".into();
        let mut invalid_parent = dormant.clone();
        invalid_parent.nodes[0].parent = Some(0);
        let mut damaged_files: Vec<Vec<u8>> = [duplicate, invalid_fen, invalid_parent].into_iter()
            .map(|damaged| serde_json::to_vec(&ReviewVariations { positions: vec![shared.clone(), dormant.clone(), damaged] }).unwrap())
            .collect();
        let whole = serde_json::to_vec(&ReviewVariations { positions: vec![shared.clone()] }).unwrap();
        damaged_files.push(whole[..whole.len() - 2].to_vec());
        damaged_files.push(vec![b' '; MAX_SNAPSHOT_BYTES + 1]);
        let fresh = ReviewVariations { positions: vec![branch(1, D4, ["d5"])] };
        for (index, bytes) in damaged_files.iter().enumerate() {
            // Opened in Review: kept aside, and the review starts afresh.
            fs::write(&file, bytes).unwrap();
            assert_eq!(load(&dir, account, game, &archive).unwrap(), Loaded { set_aside: true, ..Loaded::default() }, "{index}");
            assert!(!file.exists());
            assert_eq!(set_aside_files(&file), std::slice::from_ref(bytes), "{index}");
            assert!(!save(&dir, account, game, &archive, fresh.clone()).unwrap());
            assert_eq!(load(&dir, account, game, &archive).unwrap(), lines(&fresh));
            // Damaged between load and save: kept aside by the save.
            fs::write(&file, bytes).unwrap();
            assert!(save(&dir, account, game, &archive, fresh.clone()).unwrap(), "{index}");
            assert_eq!(set_aside_files(&file).len(), 2, "both kept");
            assert_eq!(load(&dir, account, game, &archive).unwrap(), lines(&fresh));
            for aside in fs::read_dir(file.parent().unwrap()).unwrap() {
                let aside = aside.unwrap().path();
                if aside != file {
                    fs::remove_file(aside).unwrap();
                }
            }
        }
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn other_replays_roots_that_leave_no_room_are_set_aside() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into()];
        let corrected = [START.into(), D4.into()];
        let moves = ["Nf6", "Nf3", "Ng8", "Ng1"];
        let dormant = ReviewVariations { positions: vec![branch(1, E4, moves.into_iter().cycle().take(650))] };
        let active = ReviewVariations { positions: vec![branch(1, D4, moves.into_iter().cycle().take(650))] };
        assert!(serde_json::to_vec(&active).unwrap().len() <= MAX_SNAPSHOT_BYTES);
        assert!(!save(&dir, account, game, &original, dormant.clone()).unwrap());
        let file = path(&dir, account, game);
        let bytes = fs::read(&file).unwrap();
        assert!(save(&dir, account, game, &corrected, active.clone()).unwrap());
        assert_eq!(set_aside_files(&file), std::slice::from_ref(&bytes), "the whole earlier ledger is kept");
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), lines(&active));
        assert_eq!(load(&dir, account, game, &original).unwrap(), Loaded { kept_aside: true, ..Loaded::default() });
        // A replay's own variations past the limit are full, and change nothing.
        let saved = fs::read(&file).unwrap();
        let too_many = ReviewVariations { positions: vec![branch(1, D4, moves.into_iter().cycle().take(1400))] };
        let error = save(&dir, account, game, &corrected, too_many).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::FileTooLarge);
        assert_eq!(fs::read(&file).unwrap(), saved);
        assert_eq!(set_aside_files(&file).len(), 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_save_that_cannot_be_written_keeps_the_ledger_it_would_set_aside() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into()];
        let corrected = [START.into(), D4.into()];
        let moves = ["Nf6", "Nf3", "Ng8", "Ng1"];
        let dormant = ReviewVariations { positions: vec![branch(1, E4, moves.into_iter().cycle().take(650))] };
        let active = ReviewVariations { positions: vec![branch(1, D4, moves.into_iter().cycle().take(650))] };
        assert!(!save(&dir, account, game, &original, dormant.clone()).unwrap());
        let file = path(&dir, account, game);
        let bytes = fs::read(&file).unwrap();
        // The disk is full: the save fails, and nothing it would set aside moves.
        crate::storage::FAIL_REPLACE.with(|fail| fail.set(true));
        let error = save(&dir, account, game, &corrected, active.clone()).unwrap_err();
        crate::storage::FAIL_REPLACE.with(|fail| fail.set(false));
        assert_eq!(error.kind(), io::ErrorKind::StorageFull);
        assert_eq!(fs::read(&file).unwrap(), bytes);
        assert!(set_aside_files(&file).is_empty());
        assert_eq!(load(&dir, account, game, &original).unwrap(), lines(&dormant));
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), Loaded::default());
        // Room again: the save sets the whole ledger aside, as before.
        assert!(save(&dir, account, game, &corrected, active.clone()).unwrap());
        assert_eq!(set_aside_files(&file), std::slice::from_ref(&bytes));
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), lines(&active));
        assert_eq!(load(&dir, account, game, &original).unwrap(), Loaded { kept_aside: true, ..Loaded::default() });
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn setting_aside_never_writes_over_a_file_already_there() {
        let dir = test_directory();
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("ledger.json");
        fs::write(&file, b"ledger").unwrap();
        // A link a crash left, and an earlier ledger set aside, both stamped 0.
        fs::hard_link(&file, aside_name(&file, 0, 0)).unwrap();
        fs::write(aside_name(&file, 0, 1), b"earlier").unwrap();
        let aside = copy_aside_at(&file, 0).unwrap();
        assert_eq!(aside, aside_name(&file, 0, 2));
        assert_eq!(fs::read(&aside).unwrap(), b"ledger");
        assert_eq!(fs::read(&file).unwrap(), b"ledger");
        assert_eq!(fs::read(aside_name(&file, 0, 0)).unwrap(), b"ledger");
        assert_eq!(fs::read(aside_name(&file, 0, 1)).unwrap(), b"earlier");
        fs::remove_file(&aside).unwrap();
        set_aside_at(&file, 0).unwrap();
        assert!(!file.exists());
        assert_eq!(fs::read(aside_name(&file, 0, 1)).unwrap(), b"earlier");
        assert_eq!(fs::read(aside_name(&file, 0, 2)).unwrap(), b"ledger");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_replay_whose_lines_went_aside_says_so_until_it_saves() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into()];
        let corrected = [START.into(), D4.into()];
        let third = [START.into(), C4.into()];
        let moves = ["Nf6", "Nf3", "Ng8", "Ng1"];
        let long = |fen| ReviewVariations { positions: vec![branch(1, fen, moves.into_iter().cycle().take(650))] };
        let short = |fen| ReviewVariations { positions: vec![branch(1, fen, ["Nf6"])] };
        let file = path(&dir, account, game);
        assert!(!save(&dir, account, game, &original, long(E4)).unwrap());
        assert!(save(&dir, account, game, &corrected, long(D4)).unwrap());
        assert_eq!(load(&dir, account, game, &original).unwrap(), Loaded { kept_aside: true, ..Loaded::default() });
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), lines(&long(D4)));
        // Another replay's save that fits carries the record forward.
        assert!(!save(&dir, account, game, &third, short(C4)).unwrap());
        assert!(load(&dir, account, game, &original).unwrap().kept_aside);
        assert_eq!(load(&dir, account, game, &third).unwrap(), lines(&short(C4)));
        // The saver taking out its own root raises no notice for itself.
        assert!(!save(&dir, account, game, &corrected, ReviewVariations::default()).unwrap());
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), Loaded::default());
        assert!(load(&dir, account, game, &original).unwrap().kept_aside);
        // The replay's own save answers the record; its old lines stay aside.
        assert!(!save(&dir, account, game, &original, short(E4)).unwrap());
        assert_eq!(load(&dir, account, game, &original).unwrap(), lines(&short(E4)));
        assert_eq!(load(&dir, account, game, &third).unwrap(), lines(&short(C4)));
        let asides = set_aside_files(&file);
        assert_eq!(asides.len(), 1);
        assert_eq!(serde_json::from_slice::<ReviewVariations>(&asides[0]).unwrap(), long(E4));

        // The ledger keeps the format an older build reads, and the record
        // is gone once no key is left in it.
        let ledger: serde_json::Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
        assert_eq!(ledger.as_object().unwrap().keys().collect::<Vec<_>>(), ["positions"]);
        assert!(!kept_aside_path(&file).exists());

        // An entry that does not read as a key is skipped, a record that does
        // not read at all counts as none, and neither costs any line; a key
        // written with a needless en passant square still matches.
        let record = kept_aside_path(&file);
        let e4_with_square = E4.replace(" - 0 1", " e3 0 1");
        for (written, kept_aside) in [
            (serde_json::json!([{"ply": 1, "fen": "invalid"}, "junk", null, {"fen": E4}, {"ply": -1, "fen": E4},
                {"ply": 4_294_967_296_u64, "fen": E4}, {"ply": 1, "fen": e4_with_square}]).to_string(), true),
            (serde_json::json!({"ply": 1, "fen": E4}).to_string(), false),
            ("[{\"ply\": 1, \"fen\":".to_string(), false),
            (" ".repeat(MAX_KEPT_ASIDE_BYTES + 1), false),
        ] {
            fs::write(&record, written).unwrap();
            assert_eq!(load(&dir, account, game, &original).unwrap(),
                Loaded { variations: short(E4), set_aside: false, kept_aside });
            assert_eq!(load(&dir, account, game, &third).unwrap(), lines(&short(C4)));
        }
        assert_eq!(set_aside_files(&file).len(), 1, "the ledger itself is not set aside");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_record_of_lines_kept_aside_never_takes_a_lines_room() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into()];
        let corrected = [START.into(), D4.into()];
        let moves = ["Nf6", "Nf3", "Ng8", "Ng1"];
        let long = |fen, count| ReviewVariations { positions: vec![branch(1, fen, moves.into_iter().cycle().take(count))] };
        assert!(!save(&dir, account, game, &original, long(E4, 650)).unwrap());
        assert!(save(&dir, account, game, &corrected, long(D4, 650)).unwrap());
        // The corrected replay fills its lines to the last move that fits.
        let (mut fits, mut too_many) = (650, 1400);
        while too_many - fits > 1 {
            let count = (fits + too_many) / 2;
            if serde_json::to_vec(&long(D4, count)).unwrap().len() <= MAX_SNAPSHOT_BYTES {
                fits = count;
            } else {
                too_many = count;
            }
        }
        assert!(!save(&dir, account, game, &corrected, long(D4, fits)).unwrap());
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), lines(&long(D4, fits)));
        assert!(load(&dir, account, game, &original).unwrap().kept_aside);

        // Past the record's own limit the oldest keys go first.
        let file = path(&dir, account, game);
        let keys: Vec<RootKey> = (0..400).map(|ply| RootKey { ply, fen: E4.into() }).collect();
        write_kept_aside(&file, keys.clone()).unwrap();
        let kept = read_kept_aside(&file).unwrap();
        assert!(!kept.is_empty() && kept.len() < keys.len());
        assert_eq!(kept, keys[keys.len() - kept.len()..]);
        let written = fs::read(kept_aside_path(&file)).unwrap().len();
        let next = serde_json::to_vec(&keys[keys.len() - kept.len() - 1]).unwrap().len();
        assert!(written <= MAX_KEPT_ASIDE_BYTES && written + 1 + next > MAX_KEPT_ASIDE_BYTES, "{written}");

        // A record the file system cannot read is left as it is, and neither
        // a load nor a save fails for it.
        let record = kept_aside_path(&file);
        fs::remove_file(&record).unwrap();
        fs::create_dir(&record).unwrap();
        fs::write(record.join("inside"), b"kept").unwrap();
        assert!(!load(&dir, account, game, &original).unwrap().kept_aside);
        assert!(save(&dir, account, game, &original, long(E4, 650)).unwrap(), "crowded by the corrected lines");
        assert_eq!(load(&dir, account, game, &original).unwrap(), lines(&long(E4, 650)));
        assert_eq!(fs::read(record.join("inside")).unwrap(), b"kept");

        // A link to itself cannot be opened, yet a save that read it as no
        // keys would write the record over it: it is left as it is too.
        #[cfg(unix)]
        {
            fs::remove_dir_all(&record).unwrap();
            std::os::unix::fs::symlink(record.file_name().unwrap(), &record).unwrap();
            assert!(read_kept_aside(&file).is_err());
            assert!(!load(&dir, account, game, &corrected).unwrap().kept_aside);
            assert!(save(&dir, account, game, &corrected, long(D4, 650)).unwrap(), "crowded by the original lines");
            assert!(fs::symlink_metadata(&record).unwrap().file_type().is_symlink(), "the record is not rewritten");
        }
        fs::remove_dir_all(dir).unwrap();
    }

    // One root is keyed once, however the record came to repeat it, and a
    // record past its limit counts as none rather than being read in part.
    #[test]
    fn the_record_keys_each_root_once_and_ignores_one_too_large() {
        let dir = test_directory();
        let account = "alice";
        let game = "example";
        let original = [START.into(), E4.into()];
        let corrected = [START.into(), D4.into()];
        let file = path(&dir, account, game);
        let record = kept_aside_path(&file);
        let key = RootKey { ply: 1, fen: E4.into() };
        let raw = |record: &Path| serde_json::from_slice::<Vec<serde_json::Value>>(&fs::read(record).unwrap()).unwrap();
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        let repeated = serde_json::json!([key, {"ply": 1, "fen": E4.replace(" - 0 1", " e3 0 1")}, "junk", key]);
        fs::write(&record, repeated.to_string()).unwrap();
        assert_eq!(read_kept_aside(&file).unwrap(), std::slice::from_ref(&key));

        // A crowded save keys a root the record already holds: still once.
        let moves = ["Nf6", "Nf3", "Ng8", "Ng1"];
        let long = |fen| ReviewVariations { positions: vec![branch(1, fen, moves.into_iter().cycle().take(650))] };
        fs::write(&record, serde_json::json!([key]).to_string()).unwrap();
        assert!(!save(&dir, account, game, &original, long(E4)).unwrap());
        assert!(!record.exists(), "the replay's own save answered its key");
        fs::write(&record, serde_json::json!([key]).to_string()).unwrap();
        assert!(save(&dir, account, game, &corrected, long(D4)).unwrap());
        assert_eq!(raw(&record), [serde_json::to_value(&key).unwrap()]);
        assert!(load(&dir, account, game, &original).unwrap().kept_aside);

        // Valid JSON one byte past the limit, so only the limit refuses it.
        let mut bytes = serde_json::to_vec(&[&key]).unwrap();
        bytes.resize(MAX_KEPT_ASIDE_BYTES + 1, b' ');
        fs::write(&record, bytes).unwrap();
        assert!(read_kept_aside(&file).unwrap().is_empty());
        assert!(!load(&dir, account, game, &original).unwrap().kept_aside);
        fs::remove_dir_all(dir).unwrap();
    }

    fn lines(variations: &ReviewVariations) -> Loaded {
        Loaded { variations: variations.clone(), ..Loaded::default() }
    }

    fn set_aside_files(file: &Path) -> Vec<Vec<u8>> {
        let name = file.file_name().unwrap().to_str().unwrap().to_owned();
        let mut asides: Vec<_> = fs::read_dir(file.parent().unwrap()).unwrap().map(|entry| entry.unwrap().path())
            .filter(|path| path.file_name().unwrap().to_str().unwrap().strip_prefix(&name)
                .is_some_and(|rest| rest.ends_with(".set-aside")))
            .collect();
        asides.sort();
        asides.into_iter().map(|path| fs::read(path).unwrap()).collect()
    }

    #[test]
    fn an_unopenable_ledger_is_refused_and_kept() {
        let dir = test_directory();
        let archive = [START.into(), E4.into()];
        let file = path(&dir, "alice", "example");
        fs::create_dir_all(&file).unwrap();
        // A ledger the file system cannot open is an error, not an empty one,
        // and it is not set aside.
        assert!(load(&dir, "alice", "example", &archive).is_err());
        assert!(save(&dir, "alice", "example", &archive, ReviewVariations::default()).is_err());
        assert!(file.is_dir() && set_aside_files(&file).is_empty());
        fs::remove_dir_all(dir).unwrap();
    }
}
