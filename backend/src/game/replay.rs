use super::rules::{
    lichess_uci, resolve_uci_move, starting_position, starts_from_own_position, supports_variant, variant_uci,
};
use crate::lichess::models::OpeningExplorerSourceMove;
use crate::protocol::{OpeningExplorerData, OpeningExplorerMove};
use anyhow::{Context, Result};
use shakmaty::{fen::Fen, san::SanPlus, uci::UciMove, Chess, EnPassantMode, Move, Position};
use sha2::{Digest, Sha256};
use std::collections::HashMap;

#[derive(Debug)]
pub struct ExportReplay {
    pub moves: Vec<String>,
    pub fens: Vec<String>,
    pub initial_in_check: bool,
}

pub(crate) fn review_line_hash(initial_fen: &str, moves: &[String]) -> String {
    let mut hash = Sha256::new();
    for part in std::iter::once(initial_fen).chain(moves.iter().map(String::as_str)) {
        hash.update(part.as_bytes());
        hash.update([0]);
    }
    format!("{:x}", hash.finalize())
}

pub fn fens_for_moves(moves: &[String]) -> Result<Vec<String>> {
    fens_for_export(None, None, moves)
}

pub fn fens_for_export(
    variant: Option<&str>,
    initial_fen: Option<&str>,
    moves: &[String],
) -> Result<Vec<String>> {
    replay_export(variant, initial_fen, moves).map(|replay| replay.fens)
}

/// Pure, stateless replay of a *finished* game's SAN move list -- deliberately
/// separate from `game::session::GameSession`, which models live, mutable
/// game state (position/legal-moves cache that changes as new moves arrive
/// over the board stream). A finished game's move list never changes once
/// exported, so there's no session to maintain here, just a one-shot replay.
///
/// `GET /api/game/export/{id}` (JSON) returns moves as a space-separated SAN
/// string (confirmed against lichess-org/api's own
/// `games-exportOneGame.json.yaml` example, e.g. `"d4 d5 c4 c6 Nc3 ..."`) --
/// SAN, not UCI, unlike the live board stream's `GameState.moves`. That's why
/// this doesn't reuse `game::rules`'s `replay_uci_moves_with_history`: that
/// helper parses UCI (`e2e4`), which this input never is.
///
/// Returns canonical SAN, `fens[0]` as the starting position and `fens[i]` as the position
/// after SAN move `moves[i-1]`, so `fens.len() == moves.len() + 1` -- lets a
/// review screen index directly into this array for Prev/Next/jump-to-move,
/// no re-simulation per step.
///
pub fn replay_export(
    variant: Option<&str>,
    initial_fen: Option<&str>,
    moves: &[impl AsRef<str>],
) -> Result<ExportReplay> {
    if let Some(variant) = variant {
        anyhow::ensure!(supports_variant(variant), "Review is unavailable for this variant");
    }
    // Use the supplied starting position. The normal opening can render a legal
    // but wrong line, and parsing a separate PGN duplicates the JSON export.
    let initial = match initial_fen {
        Some(fen) => starting_position(fen)?,
        None if variant.is_some_and(starts_from_own_position) => anyhow::bail!("The game export is missing its starting position"),
        None => Chess::default(),
    };
    replay_from_position(initial, moves)
}

fn replay_from_position(mut pos: Chess, moves: &[impl AsRef<str>]) -> Result<ExportReplay> {
    // Capture this while the starting position is parsed. SAN has no preceding
    // move here, and reparsing the first FEN would duplicate validation.
    let initial_in_check = pos.is_check();
    let mut fens = Vec::with_capacity(moves.len() + 1);
    let mut canonical_moves = Vec::with_capacity(moves.len());
    fens.push(fen_string(&pos));
    for (index, san_str) in moves.iter().enumerate() {
        canonical_moves.push(play_san(&mut pos, san_str.as_ref())
            .with_context(|| format!("archive ply {}", index + 1))?);
        fens.push(fen_string(&pos));
    }
    Ok(ExportReplay { moves: canonical_moves, fens, initial_in_check })
}

pub(crate) fn play_san(pos: &mut Chess, san: &str) -> Result<String> {
    let m = resolve_san(pos, san)?;
    // Raw suffixes can disagree with the board, and a second flag can drift
    // from the move sheet. Derive notation and position from one legal play.
    Ok(SanPlus::from_move_and_play_unchecked(pos, m).to_string())
}

fn resolve_san(pos: &Chess, san: &str) -> Result<Move> {
    // A rejected token has no length limit. Truncating the final log would
    // still build the oversized error and could cut off the parser's cause.
    let parsed = SanPlus::from_ascii(san.as_bytes()).context("parsing SAN move")?;
    parsed.san.to_move(pos)
        .with_context(|| format!("resolving SAN move {parsed} against the current position"))
}

pub struct OpeningExplorerPosition {
    pub root_fen: String,
    pub play: Vec<String>,
    position: Chess,
}

impl OpeningExplorerPosition {
    /// `play` spells castles as the explorer reads them: Chess960 games take
    /// only king-takes-rook, as Lichess plays them.
    pub fn from_replay(root_fen: &str, played_san: &[String], shown_fen: &str, chess960: bool) -> Result<Self> {
        let mut position = starting_position(root_fen)?;
        let root_fen = fen_string(&position);
        let mut play = Vec::with_capacity(played_san.len());
        for san in played_san {
            let chess_move = resolve_san(&position, san)?;
            play.push(variant_uci(chess_move, chess960).to_string());
            position.play_unchecked(chess_move);
        }
        anyhow::ensure!(
            fen_string(&position) == fen_string(&starting_position(shown_fen)?),
            "opening line does not match the displayed position",
        );
        Ok(Self { root_fen, play, position })
    }

    pub fn normalize_moves(&self, data: OpeningExplorerData<OpeningExplorerSourceMove>) -> Result<OpeningExplorerData> {
        let had_moves = !data.moves.is_empty();
        let mut counts_by_move = HashMap::new();
        let mut remaining_counts = [data.white, data.draws, data.black];
        let mut moves = Vec::with_capacity(data.moves.len());
        for row in data.moves {
            let Ok(chess_move) = resolve_uci_move(&self.position, &row.uci) else {
                continue;
            };
            // Castling aliases resolve to the same move. Summing can double-count
            // games, and keeping the first conflicting row guesses which is right.
            let counts = [row.white, row.draws, row.black];
            if let Some(previous) = counts_by_move.insert(chess_move, counts) {
                anyhow::ensure!(previous == counts, "conflicting statistics for one opening move");
                continue;
            }
            // The server aggregates all moves before truncating the returned list.
            anyhow::ensure!(counts != [0; 3], "opening move has no recorded games");
            for (remaining, count) in remaining_counts.iter_mut().zip(counts) {
                *remaining = remaining.checked_sub(count).context("opening moves exceed the position totals")?;
            }
            moves.push(OpeningExplorerMove {
                uci: lichess_uci(chess_move).to_string(),
                san: SanPlus::from_move(self.position.clone(), chess_move).to_string(),
                white: row.white,
                draws: row.draws,
                black: row.black,
            });
        }
        anyhow::ensure!(!had_moves || !moves.is_empty(), "no opening moves are legal in this position");
        Ok(OpeningExplorerData { white: data.white, draws: data.draws, black: data.black, opening: data.opening, moves })
    }
}

/// Lichess's best move for a reviewed ply, kept only if it is legal in
/// `fen_before` (the position the ply was played from). The result is the
/// board-arrow form: from and to squares, castling as the king's own move
/// (`e1g1`, also for a king-takes-rook `e1h1`), plus any promotion.
/// A move that is not legal there is dropped: an arrow from a wrong square
/// would teach the wrong move, while an absent one leaves the caption.
pub fn review_best_move(fen_before: &str, best: &UciMove) -> Option<String> {
    let position = starting_position(fen_before).ok()?;
    let chess_move = best.to_move(&position).ok()?;
    Some(arrow_uci(chess_move).to_string())
}

/// `review_best_move`'s form. A castle whose king stays put (a Chess960 king
/// already on g1 or c1) has no move of its own to draw, so it points at the
/// rook instead of from a square to itself.
fn arrow_uci(chess_move: Move) -> UciMove {
    match UciMove::from_standard(chess_move) {
        UciMove::Normal { from, to, .. } if from == to => UciMove::from_chess960(chess_move),
        uci => uci,
    }
}

/// The most plies of Lichess's suggested line Review shows for a judged move.
pub const REVIEW_BEST_LINE_PLIES: usize = 20;

/// Lichess's suggested line for a judged ply (the export's `variation`, in
/// SAN), replayed from `fen_before`: the legal moves up to the first that is
/// not, at most `REVIEW_BEST_LINE_PLIES`, in the board's own notation. None
/// when its first move is not legal there, or is not Lichess's best move.
pub fn review_best_line(fen_before: &str, variation: &str, best: Option<&str>) -> Option<Vec<String>> {
    let mut position = starting_position(fen_before).ok()?;
    let mut line = Vec::new();
    for san in variation.split_whitespace().take(REVIEW_BEST_LINE_PLIES) {
        let Ok(chess_move) = resolve_san(&position, san) else { break };
        if line.is_empty() && best.is_some_and(|best| arrow_uci(chess_move).to_string() != best) {
            return None;
        }
        line.push(SanPlus::from_move_and_play_unchecked(&mut position, chess_move).to_string());
    }
    (!line.is_empty()).then_some(line)
}

/// The first move of a validated cloud line from `fen`, in the same board-arrow
/// form as `review_best_move`.
pub fn cloud_first_move(fen: &str, line: &str) -> Option<String> {
    let first = line.split_whitespace().next()?;
    let best: UciMove = first.parse().ok()?;
    review_best_move(fen, &best)
}

pub(crate) fn fen_string(pos: &Chess) -> String {
    Fen::from_position(pos, EnPassantMode::Legal).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_best_line_is_replayed_and_cut_at_its_first_illegal_move() {
        let start = fen_string(&Chess::default());
        let line = |variation: &str, best: Option<&str>| review_best_line(&start, variation, best);
        assert_eq!(line("e4 e5 Nf3 Nc6 Bb5", Some("e2e4")).unwrap(), ["e4", "e5", "Nf3", "Nc6", "Bb5"]);
        // The board's own notation: checks marked, as the board marks them.
        assert_eq!(line("e4 f6 d4 g5 Qh5", None).unwrap(), ["e4", "f6", "d4", "g5", "Qh5#"]);
        assert_eq!(line("e4 e5 Ke3 Nc6", Some("e2e4")).unwrap(), ["e4", "e5"], "cut at the illegal move");
        assert_eq!(line("e5 e4", None), None, "a first move that is not legal");
        assert_eq!(line("d4 d5", Some("e2e4")), None, "a line that is not the best move's");
        assert_eq!(line("", None), None);
        let long = ["Nf3", "Nf6", "Ng1", "Ng8"].repeat(8).join(" ");
        assert_eq!(line(&long, Some("g1f3")).unwrap().len(), REVIEW_BEST_LINE_PLIES);
    }

    #[test]
    fn best_move_is_kept_only_when_legal_before_the_ply() {
        let start = fen_string(&Chess::default());
        let best = |uci: &str| review_best_move(&start, &uci.parse().unwrap());
        assert_eq!(best("e2e4").as_deref(), Some("e2e4"));
        assert_eq!(best("g1f3").as_deref(), Some("g1f3"));
        // Shaped like a move, but not legal from the starting position.
        assert_eq!(best("e2e5"), None);
        assert_eq!(best("e7e5"), None);
        assert_eq!(best("d5e4"), None);
        assert_eq!(best("e1g1"), None);
        assert_eq!(best("a1a1"), None);
        assert_eq!(review_best_move("not a fen", &"e2e4".parse().unwrap()), None);
    }

    #[test]
    fn best_move_draws_castling_as_the_kings_move_and_keeps_promotions() {
        let castle = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1";
        for (uci, expected) in [("e1g1", "e1g1"), ("e1h1", "e1g1"), ("e1c1", "e1c1"), ("e1a1", "e1c1")] {
            assert_eq!(review_best_move(castle, &uci.parse().unwrap()).as_deref(), Some(expected), "{uci}");
        }
        let promotion = "8/4P1k1/8/8/8/8/6K1/8 w - - 0 1";
        assert_eq!(review_best_move(promotion, &"e7e8q".parse().unwrap()).as_deref(), Some("e7e8q"));
        assert_eq!(review_best_move(promotion, &"e7e8n".parse().unwrap()).as_deref(), Some("e7e8n"));
        // A promotion piece on a move that does not promote is not the same move.
        assert_eq!(review_best_move(castle, &"a2a3q".parse().unwrap()), None);
        // A pawn reaching the last rank must say what it becomes.
        assert_eq!(review_best_move(promotion, &"e7e8".parse().unwrap()), None);
        // Chess960 castling keeps the king's destination too.
        let chess960 = "1r2k1r1/pppppppp/8/8/8/8/PPPPPPPP/1R2K1R1 w GBgb - 0 1";
        assert_eq!(review_best_move(chess960, &"e1g1".parse().unwrap()).as_deref(), Some("e1g1"));
        assert_eq!(review_best_move(chess960, &"e1b1".parse().unwrap()).as_deref(), Some("e1c1"));
        // A king already on its castled square points at its rook, not at itself.
        let king_g1 = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNN1KR w Kkq - 0 1";
        assert_eq!(review_best_move(king_g1, &"g1h1".parse().unwrap()).as_deref(), Some("g1h1"));
        assert_eq!(cloud_first_move(king_g1, "g1h1 a7a6").as_deref(), Some("g1h1"));
        let line = review_best_line(king_g1, "O-O a5", Some("g1h1")).unwrap();
        assert_eq!(line, ["O-O", "a5"]);
    }

    #[test]
    fn cloud_first_move_takes_the_lines_first_legal_move() {
        let start = fen_string(&Chess::default());
        assert_eq!(cloud_first_move(&start, "e2e4 e7e5 g1f3").as_deref(), Some("e2e4"));
        assert_eq!(cloud_first_move(&start, "  d2d4  ").as_deref(), Some("d2d4"));
        assert_eq!(cloud_first_move(&start, ""), None);
        assert_eq!(cloud_first_move(&start, "e7e5 e2e4"), None);
        assert_eq!(cloud_first_move(&start, "0000"), None);
    }

    #[test]
    fn empty_move_list_produces_only_the_starting_position() {
        let fens = fens_for_moves(&[]).unwrap();
        assert_eq!(fens.len(), 1);
        assert!(fens[0].starts_with("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq"));
    }

    #[test]
    fn one_fen_per_ply_plus_the_starting_position() {
        let moves = vec!["e4".to_string(), "e5".to_string(), "Nf3".to_string()];
        let fens = fens_for_moves(&moves).unwrap();
        assert_eq!(fens.len(), 4);
        // After 1. e4, it's Black to move with the e-pawn on e4.
        assert!(fens[1].contains("4P3") && fens[1].contains(" b "));
        // After 1. e4 e5, White to move again.
        assert!(fens[2].contains(" w "));
        // After 1. e4 e5 2. Nf3, Black to move, knight left g1.
        assert!(fens[3].contains(" b "));
    }

    #[test]
    fn replay_reports_the_failed_ply_without_echoing_rejected_export_fields() {
        let oversized = "Z".repeat(230_000);
        let invalid = replay_export(Some("standard"), None, &["d4", oversized.as_str()]).unwrap_err();
        assert_eq!(format!("{invalid:#}"), "archive ply 2: parsing SAN move: invalid san");

        let illegal = replay_export(Some("standard"), None, &["d4", "e4"]).unwrap_err();
        assert_eq!(format!("{illegal:#}"),
            "archive ply 2: resolving SAN move e4 against the current position: illegal san");

        let invalid_fen = replay_export(Some("fromPosition"), Some(&oversized), &["d4"]).unwrap_err();
        assert_eq!(format!("{invalid_fen:#}"), "parsing initial FEN: invalid board part in fen");

        let variant = replay_export(Some(&oversized), None, &["d4"]).unwrap_err();
        assert_eq!(format!("{variant:#}"), "Review is unavailable for this variant");
    }

    #[test]
    fn opening_explorer_preserves_the_played_path_and_normalizes_castling() {
        let root = "r1bqk2r/ppppbppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 1";
        let explorer = OpeningExplorerPosition::from_replay(root, &[], root, false).unwrap();
        let data = serde_json::from_value(serde_json::json!({
            "white": 4, "draws": 2, "black": 3,
            "moves": [
                {"uci": "e1h1", "white": 4, "draws": 2, "black": 3},
                {"san": "bad", "uci": "a1a8", "white": 0, "draws": 0, "black": 0}
            ]
        })).unwrap();
        let data = explorer.normalize_moves(data).unwrap();
        assert_eq!(data.moves.len(), 1);
        assert_eq!(data.moves[0].uci, "e1g1");
        assert_eq!(data.moves[0].san, "O-O");

        let played = ["O-O".to_owned()];
        let fens = fens_for_export(Some("fromPosition"), Some(root), &played).unwrap();
        let explorer = OpeningExplorerPosition::from_replay(root, &played, &fens[1], false).unwrap();
        assert_eq!(explorer.root_fen, root);
        assert_eq!(explorer.play, ["e1g1"]);
        assert!(OpeningExplorerPosition::from_replay(root, &played, root, false).is_err());
    }

    #[test]
    fn opening_explorer_checks_counts_and_identity_after_resolving_moves() {
        use serde_json::json;

        let root = "r3k2r/ppp1pppp/8/3pP3/8/8/PPPP1PPP/R3K2R w KQkq d6 0 3";
        let explorer = OpeningExplorerPosition::from_replay(root, &[], root, false).unwrap();
        let data = |moves| serde_json::from_value(json!({"white": 10, "draws": 4, "black": 6, "moves": moves})).unwrap();
        let row = |uci, white, draws, black| json!({"uci": uci, "san": "ignored", "white": white, "draws": draws, "black": black});
        let castle = row("e1h1", 8, 2, 3);
        let en_passant = row("e5d6", 2, 1, 3);
        let illegal = row("h8h7", 0, 0, 0);
        let result = explorer.normalize_moves(data(json!([castle, row("e1g1", 8, 2, 3), illegal, en_passant]))).unwrap();
        assert_eq!(result.moves.iter().map(|row| row.san.as_str()).collect::<Vec<_>>(), ["O-O", "exd6"]);
        assert_eq!(result.moves[0].white, 8);
        assert!(explorer.normalize_moves(data(json!([]))).unwrap().moves.is_empty());
        for (moves, error) in [
            (json!([illegal]), "no opening moves are legal"),
            (json!([castle, row("e1g1", 1, 2, 3)]), "conflicting statistics"),
            (json!([castle, row("e5d6", 3, 2, 3)]), "exceed the position totals"),
            (json!([row("e5d6", u64::MAX, 1, 0)]), "exceed the position totals"),
            (json!([row("e5d6", 0, 0, 0)]), "no recorded games"),
        ] {
            assert!(explorer.normalize_moves(data(moves)).unwrap_err().to_string().contains(error), "{error}");
        }
    }

    #[test]
    fn opening_explorer_derives_display_san_without_relaxing_required_move_fields() {
        use serde_json::json;

        let root = "r3k2r/ppp1pppp/8/3pP3/8/8/PPPP1PPP/R3K2R w KQkq d6 0 3";
        let explorer = OpeningExplorerPosition::from_replay(root, &[], root, false).unwrap();
        let row = json!({"uci": "e5d6", "white": 2, "draws": 1, "black": 3});
        let decode = |row| serde_json::from_value(json!({
            "white": 10, "draws": 4, "black": 6, "moves": [row]
        }));

        for san in [None, Some(json!(null)), Some(json!(42)), Some(json!("O-O"))] {
            let mut upstream = row.clone();
            if let Some(san) = san {
                upstream["san"] = san;
            }
            let data = explorer.normalize_moves(decode(upstream).unwrap()).unwrap();
            assert_eq!(serde_json::to_value(data).unwrap(), json!({
                "white": 10, "draws": 4, "black": 6, "opening": null,
                "moves": [{"uci": "e5d6", "san": "exd6", "white": 2, "draws": 1, "black": 3}],
            }));
        }

        for field in ["uci", "white", "draws", "black"] {
            let mut upstream = row.clone();
            upstream[field] = json!(null);
            assert!(decode(upstream.clone()).is_err(), "{field}");
            upstream.as_object_mut().unwrap().remove(field);
            assert!(decode(upstream).is_err(), "{field}");
        }
    }

    #[test]
    fn known_short_game_produces_expected_final_fen() {
        // Scholar's Mate skeleton (not actually mate, just a known short line)
        // used as a fixed-point check against a hand-verified FEN.
        let moves = vec!["e4".to_string(), "e5".to_string(), "Qh5".to_string(), "Nc6".to_string()];
        let fens = fens_for_moves(&moves).unwrap();
        assert_eq!(fens.len(), 5);
        assert_eq!(fens[4], "r1bqkbnr/pppp1ppp/2n5/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 2 3");
    }

    #[test]
    fn canonical_san_and_fens_follow_the_same_legal_moves() {
        for (given, expected) in [
            (&["e4+"][..], &["e4"][..]),
            (&["e4", "f6", "Qh5#"], &["e4", "f6", "Qh5+"]),
            (&["f3", "e5", "g4", "Qh4"], &["f3", "e5", "g4", "Qh4#"]),
            (&["f3", "e5", "g4", "Qh4#"], &["f3", "e5", "g4", "Qh4#"]),
        ] {
            let replay = replay_export(Some("standard"), None, given).unwrap();
            assert_eq!(replay.moves, expected);
            assert_eq!(replay.fens.len(), replay.moves.len() + 1);
            assert_eq!(replay.fens, replay_export(Some("standard"), None, expected).unwrap().fens);
        }
    }

    #[test]
    fn canonical_san_preserves_promotion_castling_and_en_passant() {
        for (initial, given, expected) in [
            ("8/4P3/8/8/8/8/8/4K2k w - - 0 15", "e8=Q#", "e8=Q"),
            ("r3k2r/ppp1pppp/8/3pP3/8/8/PPPP1PPP/R3K2R w KQkq d6 0 3", "O-O#", "O-O"),
            ("r3k2r/ppp1pppp/8/3pP3/8/8/PPPP1PPP/R3K2R w KQkq d6 0 3", "exd6+", "exd6"),
        ] {
            let replay = replay_export(Some("fromPosition"), Some(initial), &[given]).unwrap();
            assert_eq!(replay.moves, [expected]);
            assert_eq!(replay.fens[0], initial);
            let explorer = OpeningExplorerPosition::from_replay(initial, &replay.moves, &replay.fens[1], false).unwrap();
            assert_eq!(explorer.play.len(), 1);
        }
    }

    #[test]
    fn an_unresolvable_san_move_is_a_clean_error_not_a_panic() {
        let result = fens_for_moves(&["Zz9".to_string()]);
        assert!(result.is_err());
    }

    #[test]
    fn replay_uses_the_exported_black_to_move_position() {
        let initial = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17";
        let moves = ["e5", "a4"];
        let replay = replay_export(Some("fromPosition"), Some(initial), &moves).unwrap();
        assert!(!replay.initial_in_check);
        let fens = replay.fens;
        assert_eq!(fens[0], initial);
        assert_eq!(fens[1], "4k3/8/8/4p3/8/8/P7/4K3 w - - 0 18");
        assert_eq!(fens[2], "4k3/8/8/4p3/P7/8/8/4K3 b - - 0 18");
    }

    #[test]
    fn checked_custom_start_is_reported_before_its_first_reply() {
        let initial = "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2";
        let replay = replay_export(Some("fromPosition"), Some(initial), &["g6"]).unwrap();
        assert!(replay.initial_in_check);
        assert_eq!(replay.fens, [
            initial,
            "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3",
        ]);
        assert!(!replay_export(Some("standard"), None, &[] as &[&str]).unwrap().initial_in_check);
    }

    #[test]
    fn an_unknown_variant_or_missing_custom_start_cannot_create_a_wrong_board() {
        assert!(fens_for_export(Some("fromPosition"), None, &[]).is_err());
        assert!(fens_for_export(Some("chess960"), None, &[]).is_err());
        assert!(fens_for_export(Some("atomic"), Some("startpos"), &[]).is_err());
        let shuffled = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        let castled = fens_for_export(Some("chess960"), Some(shuffled), &["O-O".to_owned()]);
        assert!(castled.is_err(), "the king's own rook is in the way at the start");
        assert_eq!(fens_for_export(Some("standard"), None, &[]).unwrap(), fens_for_moves(&[]).unwrap());
    }
}

#[cfg(test)]
mod conformance_tests {
    use super::*;
    use crate::game::rules::replay_uci_game;

    // lichess.org/TUnYOoXG (O-O-O, O-O, f8=Q#) and lichess.org/4yAi3ry4 (dxe6 e.p.).
    const LICHESS_GAMES: [&str; 2] = [
        "d4 e5 dxe5 d6 exd6 Qxd6 Qxd6 cxd6 g3 Nc6 e3 Be6 Bb5 d5 Nc3 Bb4 a3 a6 Bxc6+ bxc6 Bd2 Bd6 Nf3 Nf6 \
         O-O-O O-O Rde1 Rae8 Nd4 Bd7 f3 c5 Nb3 c4 Nd4 Re7 e4 Rfe8 exd5 Nxd5 Nxd5 Re2 Nxe2 Bf5 c3 g5 Nd4 \
         Be6 Nxe6 fxe6 Nf6+ Kf7 Nxe8 Kxe8 Rxe6+ Kd7 Rhe1 Be7 Rxe7+ Kd8 Bxg5 h6 Bxh6 a5 Bg5 a4 f4 Kc8 f5 \
         Kd8 f6 Kc8 f7 Kb8 f8=Q#",
        "e4 d6 d4 Nf6 Nc3 g6 d5 Bg7 Nf3 e5 dxe6 Bxe6 Bg5 a5 Qe2 O-O O-O-O Na6 e5 dxe5 Rxd8 Raxd8 Bxf6 \
         Bxf6 Qe4 Nc5 Qe1 a4 a3 b5 Bxb5 e4 Nxe4 Bg7 Nxc5 Rb8 Nxe6 Rxb5 Nxf8 Kxf8 c3 Bh6+ Kb1 Rd5",
    ];

    #[test]
    fn lichess_games_replay_identically_from_san_and_both_uci_castling_forms() {
        for game in LICHESS_GAMES {
            let sans: Vec<&str> = game.split_whitespace().collect();
            let replay = replay_export(Some("standard"), None, &sans).unwrap();
            assert_eq!(replay.moves, sans);
            let last = replay.fens.last().unwrap();
            let explorer = OpeningExplorerPosition::from_replay(&replay.fens[0], &replay.moves, last, false).unwrap();
            // Board API (standard) sends e1g1; fromPosition games, the explorer
            // and cloud evals send king-takes-rook.
            let rook_form: Vec<String> = explorer.play.iter().zip(&replay.moves).map(|(uci, san)| {
                let rook_file = if san.starts_with("O-O-O") { "a" } else { "h" };
                if san.starts_with("O-O") { format!("{}{rook_file}{}", &uci[..2], &uci[3..]) } else { uci.clone() }
            }).collect();
            for line in [explorer.play.join(" "), rook_form.join(" ")] {
                let uci = replay_uci_game("startpos", &line).unwrap();
                assert_eq!(uci.move_history, replay.moves);
                assert_eq!(uci.position_history, replay.fens);
            }
        }
        // Hand-checked around the en passant capture of 4yAi3ry4 (6. dxe6).
        let sans: Vec<&str> = LICHESS_GAMES[1].split_whitespace().collect();
        let fens = replay_export(Some("standard"), None, &sans).unwrap().fens;
        assert_eq!(fens[10], "rnbqk2r/ppp2pbp/3p1np1/3Pp3/4P3/2N2N2/PPP2PPP/R1BQKB1R w KQkq e6 0 6");
        assert_eq!(fens[11], "rnbqk2r/ppp2pbp/3pPnp1/8/4P3/2N2N2/PPP2PPP/R1BQKB1R b KQkq - 0 6");
    }

    #[test]
    fn en_passant_squares_match_the_lichess_fen_writer() {
        for (line, fen) in [
            ("d4 e5 d5 c5", "rnbqkbnr/pp1p1ppp/8/2pPp3/8/8/PPP1PPPP/RNBQKBNR w KQkq c6 0 3"),
            ("e4 c5 e5 f5", "rnbqkbnr/pp1pp1pp/8/2p1Pp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3"),
            ("e4 e5 Nf3 Bc5 c3 Bxf2+ Kxf2 Nf6 Bd3 Ng4+ Kf1 d6 Qe2 O-O Bc2 f5 exf5 Rxf5 Bxf5 Bxf5 Kg1 e4 Nd4 \
              Qd7 Nxf5 Qxf5 b3 Nc6 Bb2 Rf8 Na3 Qc5+ d4",
             "5rk1/ppp3pp/2np4/2q5/3Pp1n1/NPP5/PB2Q1PP/R5KR b - d3 0 17"),
            ("d4 e6 c4 d5 Nf3 Nf6 Nc3 Be7 e3 O-O cxd5 exd5 Bd3 c5 h3 cxd4 Nxd4 Nc6 Nf3 h6 O-O Be6 Nb5 a6 \
              Nbd4 Qd7 Nxe6 fxe6 Bd2 e5 Be2 e4 Nh2 Bd6 Ng4 Bc7 Bc3 Nxg4 Bxg4 Qd6 g3 Ne5 Kg2 g6 f4 Nxg4 hxg4 \
              Bb6 Qd2 Rad8 Rh1 Kh7 g5 h5",
             "3r1r2/1p5k/pb1q2p1/3p2Pp/4pP2/2B1P1P1/PP1Q2K1/R6R w - - 0 28"),
        ] {
            let sans: Vec<&str> = line.split_whitespace().collect();
            assert_eq!(replay_export(Some("standard"), None, &sans).unwrap().fens.last().unwrap(), fen);
        }
    }

    #[test]
    fn san_input_is_canonicalized_or_rejected_like_the_references() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        for (fen, given, canonical) in [
            (start, "Ngf3", Some("Nf3")),
            (start, "N1f3", Some("Nf3")),
            (start, "Ng1f3", Some("Nf3")),
            (start, "Pe4", Some("e4")),
            (start, "Nf3#", Some("Nf3")),
            ("4k3/8/8/8/8/8/8/R3K2R w - - 0 1", "Rad1", Some("Rd1")),
            ("4k3/R7/8/8/8/8/8/R3K3 w - - 0 1", "R1a4", Some("R1a4")),
            ("4k3/R7/8/8/8/8/8/R3K3 w - - 0 1", "Ra4", None),
            ("8/8/8/3R1P2/8/2k2K2/3p4/r7 b - - 0 82", "d1=Q", Some("d1=Q+")),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e8=Q#", Some("e8=Q")),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e8=K", None),
            ("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "O-O+", Some("O-O")),
            ("rnbk1b1r/ppp2pp1/5n1p/4p1B1/2P5/2N5/PP2PPPP/R3KBNR w KQ - 0 7", "O-O-O", Some("O-O-O+")),
            ("4k3/8/8/8/8/8/8/4K2R w K - 0 1", "O-O", Some("O-O")),
            ("4k3/8/8/8/8/8/8/4K2R w K - 0 1", "Kg1", None),
            ("4k3/8/8/8/8/8/8/4K2R w K - 0 1", "Kh1", None),
            ("2rq1rk1/pb2bppp/1p2p3/n1ppPn2/2PP4/PP3N2/1B1NQPPP/RB3RK1 b - - 4 13", "c4", None),
            ("4k3/8/8/4Pp2/8/8/8/4K3 w - f6 0 2", "f6", None),
            ("rnbqk2r/ppppppbp/5np1/8/8/5NP1/PPPPPPBP/RNBQK2R w KQkq - 2 4", "O-O\n", None),
            (start, "--", None),
            (start, "N@f3", None),
            (start, "", None),
        ] {
            let mut pos = starting_position(fen).unwrap();
            assert_eq!(play_san(&mut pos, given).ok().as_deref(), canonical, "{fen} {given:?}");
        }
    }

    // Exports of Lichess fromPosition games with extra material or a castling
    // king off the e-file must replay for Review.
    #[test]
    fn from_position_exports_that_lichess_accepts_replay() {
        let odds = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";
        assert_eq!(fens_for_export(Some("fromPosition"), Some(odds), &["Nc3".to_string(), "Nc6".to_string()]).ok(), Some(vec![
            odds.to_string(),
            "rnbqkbnr/pppppppp/8/8/8/2N5/PPPPPPPP/R1BQKBQR b KQkq - 1 1".to_string(),
            "r1bqkbnr/pppppppp/2n5/8/8/2N5/PPPPPPPP/R1BQKBQR w KQkq - 2 2".to_string(),
        ]));
        let king_f1 = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1";
        let replay = replay_export(Some("fromPosition"), Some(king_f1), &["O-O", "O-O-O"]).unwrap();
        assert_eq!(replay.fens[1..], [
            "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 b kq - 1 1",
            "2kr3r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 w - - 2 2",
        ]);
        // The Board API sends both castles king-takes-rook in fromPosition games.
        assert_eq!(replay_uci_game(king_f1, "f1h1 e8a8").unwrap().position_history, replay.fens);
        let explorer = OpeningExplorerPosition::from_replay(king_f1, &replay.moves, &replay.fens[2], false).unwrap();
        assert_eq!(explorer.play[0], "f1h1");
    }

    // A Chess960 line reaches the explorer as Lichess plays it: king-takes-rook
    // even from e1, while its replies keep the board's own spelling.
    #[test]
    fn a_chess960_line_asks_the_explorer_in_king_takes_rook() {
        let start = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1";
        let replay = replay_export(Some("chess960"), Some(start), &["O-O", "O-O-O"]).unwrap();
        let shown = &replay.fens[2];
        let standard = OpeningExplorerPosition::from_replay(start, &replay.moves, shown, false).unwrap();
        assert_eq!(standard.play, ["e1g1", "e8c8"]);
        let chess960 = OpeningExplorerPosition::from_replay(start, &replay.moves, shown, true).unwrap();
        assert_eq!(chess960.play, ["e1h1", "e8a8"]);
    }

    /// Real Lichess PGN, standard and Chess960, replays as Review replays an
    /// export, and every move comes back spelled as Lichess spelled it
    /// (checks and mates included, annotation marks aside). REAL_PGNS names a folder of .pgn files,
    /// as for pgn_export's real_lichess_exports_are_kept.
    #[test]
    #[ignore = "needs REAL_PGNS"]
    fn real_pgn_moves_replay_as_lichess_wrote_them() {
        let folder = std::env::var("REAL_PGNS").expect("REAL_PGNS");
        let header = |game: &str, name: &str| game.lines()
            .find_map(|line| line.strip_prefix(&format!("[{name} \"")[..])?.strip_suffix("\"]").map(str::to_owned));
        let (mut games, mut plies, mut refused) = (0, 0, Vec::new());
        for entry in std::fs::read_dir(folder).unwrap() {
            let path = entry.unwrap().path();
            if path.extension().is_none_or(|extension| extension != "pgn") {
                continue;
            }
            let text = std::fs::read_to_string(&path).unwrap();
            for game in text.split("\n\n[Event ").filter(|game| !game.trim().is_empty()) {
                let variant = header(game, "Variant").unwrap_or_else(|| "Standard".into());
                let variant = match variant.as_str() {
                    "Standard" => None,
                    "Chess960" => Some("chess960"),
                    "From Position" => Some("fromPosition"),
                    _ => continue,
                };
                let fen = header(game, "FEN");
                let movetext = game.split("\n\n").nth(1).unwrap_or_default();
                let (mut comment, mut variation) = (false, 0usize);
                let sans: Vec<&str> = movetext.split_whitespace().filter(|token| {
                    if comment { comment = !token.ends_with('}'); return false; }
                    if token.starts_with('{') { comment = !token.ends_with('}'); return false; }
                    // An analysed game's suggested lines, in parentheses.
                    let (opens, closes) = (token.matches('(').count(), token.matches(')').count());
                    if variation > 0 || opens > 0 {
                        variation = (variation + opens).saturating_sub(closes);
                        return false;
                    }
                    !(token.ends_with('.') || ["1-0", "0-1", "1/2-1/2", "*"].contains(token))
                // An analysed game's PGN marks moves (?!, ??); the JSON export
                // Review reads has none.
                }).map(|token| token.trim_end_matches(['!', '?'])).collect();
                games += 1;
                plies += sans.len();
                match replay_export(variant, fen.as_deref(), &sans) {
                    Ok(replay) if replay.moves == sans => {}
                    Ok(replay) => {
                        let at = replay.moves.iter().zip(&sans).position(|(ours, theirs)| ours != theirs);
                        refused.push(format!("{:?}: spelled differently at {at:?}", header(game, "Site")));
                    }
                    Err(error) => refused.push(format!("{:?}: {error:#}", header(game, "Site"))),
                }
            }
        }
        println!("{games} real games, {plies} plies replayed, {} refused", refused.len());
        assert!(refused.is_empty(), "{}", refused[..refused.len().min(5)].join("\n"));
        assert!(games > 0);
    }
}
