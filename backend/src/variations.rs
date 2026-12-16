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

// A ledger this game can no longer use whole (unreadable, or too full of
// another replay's roots to take this one's) is kept beside it under a new
// name rather than deleted or left to block every save.
fn set_aside(file: &Path) -> io::Result<()> {
    let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| since.as_nanos());
    let mut aside = file.as_os_str().to_owned();
    aside.push(format!(".{stamp}.set-aside"));
    fs::rename(file, aside)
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

/// This replay's saved variations, and whether an unreadable ledger was set
/// aside to give them a fresh start.
pub fn load(
    config_dir: &Path, account_id: &str, game_id: &str, archive_fens: &[String],
) -> io::Result<(ReviewVariations, bool)> {
    let Some(mut variations) = read_or_set_aside(&path(config_dir, account_id, game_id))? else {
        return Ok((ReviewVariations::default(), true));
    };
    variations.positions.retain(|position| position.matches_archive(archive_fens));
    Ok((variations, false))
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
    let previous = read_ledger(&file);
    let mut set_aside_previous = matches!(&previous, Err(error) if error.kind() == io::ErrorKind::InvalidData);
    let mut bytes = own.clone();
    if let Ok(previous) = previous {
        // Preserve roots if an export changes again. Replay-hash files hide shared
        // roots, and read-only projection blocks saves on the corrected replay.
        let mut combined = variations.clone();
        combined.positions.extend(previous.positions.into_iter()
            .filter(|position| !position.matches_archive(archive_fens)));
        bytes = serde_json::to_vec(&combined)?;
        set_aside_previous = bytes.len() > MAX_SNAPSHOT_BYTES;
        if set_aside_previous {
            bytes = own;
        }
    } else if !set_aside_previous {
        return previous.map(|_| false);
    }
    fs::create_dir_all(file.parent().expect("variation file has a parent"))?;
    if set_aside_previous {
        log::warn!("setting aside saved review variations this replay cannot keep beside its own");
        set_aside(&file)?;
    }
    crate::storage::replace(&file, &bytes)?;
    Ok(set_aside_previous)
}

#[cfg(test)]
mod tests {
    use super::*;

    const START: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
    const E4: &str = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1";
    const E5: &str = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2";
    const D4: &str = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1";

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
        assert_eq!(load(&dir, account, game, &archive).unwrap().0, ReviewVariations::default());
        save(&dir, account, game, &archive, variations.clone()).unwrap();
        assert_eq!(load(&dir, account, game, &archive).unwrap().0, variations);
        assert_eq!(load(&dir, "bob", game, &archive).unwrap().0, ReviewVariations::default());
        assert_eq!(load(&dir, account, "another-game", &archive).unwrap().0, ReviewVariations::default());
        let mut invalid = variations.clone();
        invalid.positions[0].nodes[0].parent = Some(1);
        assert!(save(&dir, account, game, &archive, invalid).is_err());
        assert_eq!(load(&dir, account, game, &archive).unwrap().0, variations);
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
        assert_eq!(load(&dir, account, game, &corrected).unwrap().0, projected);
        assert_eq!(load(&dir, account, game, &shortened).unwrap().0, projected);
        assert_eq!(fs::read(&file).unwrap(), before);
        assert!(save(&dir, account, game, &corrected, initial).is_err());
        assert_eq!(fs::read(&file).unwrap(), before);

        let updated = ReviewVariations { positions: vec![shared.clone(), after_d4.clone()] };
        save(&dir, account, game, &corrected, updated.clone()).unwrap();
        assert_eq!(load(&dir, account, game, &corrected).unwrap().0, updated);
        assert_eq!(load(&dir, account, game, &original).unwrap().0.positions,
            [shared, after_e4.clone(), later.clone()]);

        save(&dir, account, game, &shortened, ReviewVariations::default()).unwrap();
        assert_eq!(load(&dir, account, game, &corrected).unwrap().0.positions, [after_d4]);
        assert_eq!(load(&dir, account, game, &original).unwrap().0.positions, [after_e4, later]);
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
            assert_eq!(load(&dir, account, game, &archive).unwrap(), (ReviewVariations::default(), true), "{index}");
            assert!(!file.exists());
            assert_eq!(set_aside_files(&file), std::slice::from_ref(bytes), "{index}");
            assert!(!save(&dir, account, game, &archive, fresh.clone()).unwrap());
            assert_eq!(load(&dir, account, game, &archive).unwrap(), (fresh.clone(), false));
            // Damaged between load and save: kept aside by the save.
            fs::write(&file, bytes).unwrap();
            assert!(save(&dir, account, game, &archive, fresh.clone()).unwrap(), "{index}");
            assert_eq!(set_aside_files(&file).len(), 2, "both kept");
            assert_eq!(load(&dir, account, game, &archive).unwrap(), (fresh.clone(), false));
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
        assert_eq!(load(&dir, account, game, &corrected).unwrap(), (active.clone(), false));
        assert_eq!(load(&dir, account, game, &original).unwrap(), (ReviewVariations::default(), false));
        // A replay's own variations past the limit are full, and change nothing.
        let saved = fs::read(&file).unwrap();
        let too_many = ReviewVariations { positions: vec![branch(1, D4, moves.into_iter().cycle().take(1400))] };
        let error = save(&dir, account, game, &corrected, too_many).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::FileTooLarge);
        assert_eq!(fs::read(&file).unwrap(), saved);
        assert_eq!(set_aside_files(&file).len(), 1);
        fs::remove_dir_all(dir).unwrap();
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
