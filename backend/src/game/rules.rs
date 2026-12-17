use crate::protocol::{HistoryCapture, LegalMove};
use anyhow::{Context, Result};
use shakmaty::{
    fen::Fen, san::SanPlus, uci::UciMove, CastlingMode, Chess, Color, EnPassantMode, File, Move, Position,
    PositionError,
};

/// UCI as Lichess expects it: a castle with the king on the e-file and the rook
/// on a/h is king-two-squares (accepted for standard and fromPosition games);
/// any other castle is king-takes-rook, because king-two-squares would read as
/// an ordinary king step (scalachess Position.castle, isChess960).
pub(crate) fn lichess_uci(m: Move) -> UciMove {
    variant_uci(m, false)
}

/// `lichess_uci` for a game's variant: Chess960 takes every castle as
/// king-takes-rook, even with the king on e1 and its rooks on a and h.
pub(crate) fn variant_uci(m: Move, chess960: bool) -> UciMove {
    match m {
        Move::Castle { king, rook } if chess960 || king.file() != File::E || !matches!(rook.file(), File::A | File::H) => {
            UciMove::from_chess960(m)
        }
        _ => UciMove::from_standard(m),
    }
}

pub struct GameReplay {
    pub position: Chess,
    pub move_history: Vec<String>,
    pub position_history: Vec<String>,
    pub initial_in_check: bool,
    pub capture_history: Vec<HistoryCapture>,
    pub captured_by_white: Vec<String>,
    pub captured_by_black: Vec<String>,
}

pub struct GameAdvance {
    pub position: Chess,
    pub san: String,
    pub fen: String,
    pub captured_piece: Option<String>,
    pub mover: Color,
}

pub fn legal_moves(pos: &Chess) -> Vec<LegalMove> {
    variant_legal_moves(pos, false)
}

/// `legal_moves` with castles spelled for the game's variant (`variant_uci`).
pub(crate) fn variant_legal_moves(pos: &Chess, chess960: bool) -> Vec<LegalMove> {
    pos.legal_moves()
        .iter()
        .map(|&m| {
            // Name each move once per position, as the move list does: the
            // position already holds the candidates that disambiguate it, and
            // playing it on a copy gives the check or mate suffix. Naming it
            // only when a prompt opens would need a request round trip per tap.
            let mut after = pos.clone();
            let san = Some(SanPlus::from_move_and_play_unchecked(&mut after, m).to_string());
            // from_standard (not m.from()/m.to() directly) so castling stays in
            // standard UCI form -- e1g1, not the Chess960 king-takes-rook e1h1 the
            // raw Move carries. Reading the squares straight off the UciMove::Normal
            // fields skips the old to_string()-then-slice, which allocated a UCI
            // String plus three more for from/to/promotion on every legal move.
            match variant_uci(m, chess960) {
                UciMove::Normal { from, to, promotion } => LegalMove {
                    from: from.to_string(),
                    to: to.to_string(),
                    promotion: promotion.map(|role| role.char().to_string()),
                    san,
                },
                // Board API standard play never yields drops/null; keep the old
                // string form as a defensive fallback rather than dropping the move.
                other => {
                    let s = other.to_string();
                    LegalMove {
                        from: s.get(0..2).unwrap_or_default().to_string(),
                        to: s.get(2..4).unwrap_or_default().to_string(),
                        promotion: s.get(4..5).map(str::to_string),
                        san,
                    }
                }
            }
        })
        .collect()
}

// Chess960 plays by standard rules from a shuffled back rank, with the
// king-takes-rook castling a From Position start can also have.
pub(crate) fn supports_variant(key: &str) -> bool {
    matches!(key, "standard" | "fromPosition" | "chess960")
}

/// Lichess's test for a Chess960 start (scalachess Chess960.positionNumber):
/// the FEN exactly as it writes one, Black's back rank mirroring White's, and
/// that rank one of the 960, with the bishops on opposite colours and the
/// king between its rooks.
pub(crate) fn is_chess960_start(fen: &str) -> bool {
    let fields: Vec<&str> = fen.split(' ').collect();
    let [board, "w", "KQkq", "-", "0", "1"] = fields.as_slice() else { return false };
    let ranks: Vec<&str> = board.split('/').collect();
    let [rank8, "pppppppp", "8", "8", "8", "8", "PPPPPPPP", rank1] = ranks.as_slice() else { return false };
    let mut pieces = rank8.as_bytes().to_vec();
    pieces.sort_unstable();
    let at = |piece: u8| rank8.bytes().enumerate().filter(move |&(_, b)| b == piece).map(|(file, _)| file);
    let (bishops, rooks): (Vec<usize>, Vec<usize>) = (at(b'b').collect(), at(b'r').collect());
    let king = at(b'k').next();
    pieces == b"bbknnqrr" && rank1.bytes().all(|b| b.is_ascii_uppercase()) &&
        rank1.to_ascii_lowercase() == *rank8 &&
        bishops[0] % 2 != bishops[1] % 2 && king.is_some_and(|king| rooks[0] < king && king < rooks[1])
}

/// A variant whose games start from their own position, which a replay
/// needs from Lichess rather than assume the standard start.
pub(crate) fn starts_from_own_position(key: &str) -> bool {
    matches!(key, "fromPosition" | "chess960")
}

pub fn starting_position(initial_fen: &str) -> Result<Chess> {
    if initial_fen == "startpos" {
        return Ok(Chess::default());
    }
    let fen: Fen = initial_fen.parse().context("parsing initial FEN")?;
    // Lichess accepts custom setups that strict parsing refuses: Chess960-style
    // castling rights, odds with extra pieces, and impossible checks.
    let mode = CastlingMode::detect(fen.as_setup());
    // Extra material only within scalachess validSide(strict): at most 16 pieces
    // and 8 pawns per side. Within that a side has at most 15 * 27 + 10 legal
    // moves (no piece has more than a queen's 27, a king 8 and two castles),
    // which shakmaty's MoveList holds with its "variant" feature (450), not
    // without it (270: a search found 237 within the limits). Beyond the
    // limits move generation could panic: kBQQQQQB/BR5Q/Q6Q/Q6Q/Q6Q/Q6Q/Q6Q/
    // BQQQQQQK w would. lila takes more in a friend or API challenge (strict
    // only for the computer); the board says it cannot play such a start
    // before it is accepted.
    let board = &fen.as_setup().board;
    let within_lichess_limits = Color::ALL.into_iter()
        .all(|color| board.by_color(color).count() <= 16 && (board.by_color(color) & board.pawns()).count() <= 8);
    let position = fen.into_position(mode);
    let position = if within_lichess_limits {
        position.or_else(PositionError::ignore_too_much_material)
    } else {
        position
    };
    // scalachess also drops castling rights without their king and rook and
    // an en passant square no pawn could have passed, rather than refuse.
    position
        .or_else(PositionError::ignore_invalid_castling_rights)
        .or_else(PositionError::ignore_invalid_ep_square)
        .or_else(PositionError::ignore_impossible_check)
        .context("building position from FEN")
}

pub fn replay_uci_moves(initial_fen: &str, moves: &str) -> Result<Chess> {
    let mut pos = starting_position(initial_fen)?;
    if moves.trim().is_empty() {
        return Ok(pos);
    }
    for uci_str in moves.split_whitespace() {
        pos = apply_uci_move(&pos, uci_str)?;
    }
    Ok(pos)
}

/// Same replay as `replay_uci_moves`, but also collects each move's SAN (e.g.
/// "Nf3", "O-O", "Qxh4#") -- computed once here rather than twice (once to reach
/// the final position, once more to re-derive notation), matching a move list
/// found in trevorbayless/cli-chess (a real terminal Lichess Board API client,
/// the closest reference point for this project's own resource constraints) as
/// a genuinely useful, cheap-on-redraws feature: it's appended to once per move,
/// not something recomputed or ticking every frame.
pub fn replay_uci_moves_with_history(initial_fen: &str, moves: &str) -> Result<(Chess, Vec<String>)> {
    let replay = replay_uci_game(initial_fen, moves)?;
    Ok((replay.position, replay.move_history))
}

pub fn replay_uci_game(initial_fen: &str, moves: &str) -> Result<GameReplay> {
    replay_uci_game_from_position(starting_position(initial_fen)?, moves)
}

pub(crate) fn replay_uci_game_from_position(mut pos: Chess, moves: &str) -> Result<GameReplay> {
    let initial_in_check = pos.is_check();
    let mut history = Vec::new();
    let mut position_history =
        vec![Fen::from_position(&pos, EnPassantMode::Legal).to_string()];
    let mut captured_by_white = Vec::new();
    let mut captured_by_black = Vec::new();
    let mut capture_history = Vec::new();
    for uci_str in moves.split_whitespace() {
        let advance = advance_uci_game(&pos, uci_str)?;
        history.push(advance.san);
        if let Some(code) = advance.captured_piece {
            capture_history.push(HistoryCapture { ply: history.len(), piece: code.clone() });
            if advance.mover == Color::White {
                captured_by_white.push(code);
            } else {
                captured_by_black.push(code);
            }
        }
        pos = advance.position;
        position_history.push(advance.fen);
    }
    Ok(GameReplay {
        position: pos,
        move_history: history,
        position_history,
        initial_in_check,
        capture_history,
        captured_by_white,
        captured_by_black,
    })
}

pub fn advance_uci_game(pos: &Chess, uci_str: &str) -> Result<GameAdvance> {
    let m = resolve_uci_move(pos, uci_str)?;
    let mover = pos.turn();
    let san = SanPlus::from_move(pos.clone(), m).to_string();
    let captured_piece = captured_piece_code(mover, m);
    let mut position = pos.clone();
    position.play_unchecked(m);
    let fen = Fen::from_position(&position, EnPassantMode::Legal).to_string();
    Ok(GameAdvance { position, san, fen, captured_piece, mover })
}

pub(super) fn captured_piece_code(mover: Color, m: Move) -> Option<String> {
    m.capture().map(|role| format!("{}{}", mover.other().char(), role.upper_char()))
}

pub(super) fn resolve_uci_move(pos: &Chess, uci_str: &str) -> Result<Move> {
    let uci: UciMove = uci_str.parse().context("parsing UCI move")?;
    uci.to_move(pos).context("resolving UCI move against position")
}

pub fn apply_uci_move(pos: &Chess, uci_str: &str) -> Result<Chess> {
    let m = resolve_uci_move(pos, uci_str)?;
    let mut new_pos = pos.clone();
    new_pos.play_unchecked(m);
    Ok(new_pos)
}

fn analysis_status(position: &Chess) -> &'static str {
    if position.is_checkmate() {
        "checkmate"
    } else if position.is_stalemate() {
        "stalemate"
    } else if position.is_insufficient_material() {
        "insufficient_material"
    } else if position.halfmoves() >= 100 {
        // Lichess draws automatically here (scalachess autoDraw); mate still wins.
        "fifty_moves"
    } else if position.is_check() {
        "check"
    } else {
        "playing"
    }
}

pub fn analysis_position(fen: &str) -> Result<(String, Vec<LegalMove>, bool, String)> {
    let position = starting_position(fen)?;
    let normalized = Fen::from_position(&position, EnPassantMode::Legal).to_string();
    let status = analysis_status(&position).to_string();
    Ok((normalized, legal_moves(&position), position.is_check(), status))
}

/// One move played on a local board (Explore, or a live move waiting for
/// Confirm): the position after it, named the way the move list names it.
pub struct AnalysisAdvance {
    pub fen: String,
    pub san: String,
    pub legal_moves: Vec<LegalMove>,
    pub in_check: bool,
    pub status: String,
    /// "bN" for a black knight taken, as MovePreview reports a capture.
    pub captured_piece: Option<String>,
}

pub fn analysis_advance(fen: &str, from: &str, to: &str, promotion: Option<&str>) -> Result<AnalysisAdvance> {
    let position = starting_position(fen)?;
    let uci_text = format!("{from}{to}{}", promotion.unwrap_or(""));
    let uci: UciMove = uci_text.parse().context("parsing analysis move")?;
    let chess_move = uci.to_move(&position).context("resolving analysis move")?;
    anyhow::ensure!(position.legal_moves().contains(&chess_move), "that move is not legal");
    let san = SanPlus::from_move(position.clone(), chess_move).to_string();
    let captured_piece = captured_piece_code(position.turn(), chess_move);
    let mut next = position;
    next.play_unchecked(chess_move);
    Ok(AnalysisAdvance {
        fen: Fen::from_position(&next, EnPassantMode::Legal).to_string(),
        san,
        legal_moves: legal_moves(&next),
        in_check: next.is_check(),
        status: analysis_status(&next).to_string(),
        captured_piece,
    })
}

pub fn apply_analysis_move(
    fen: &str,
    from: &str,
    to: &str,
    promotion: Option<&str>,
) -> Result<(String, String, Vec<LegalMove>, bool, String)> {
    let advance = analysis_advance(fen, from, to, promotion)?;
    Ok((advance.fen, advance.san, advance.legal_moves, advance.in_check, advance.status))
}

#[cfg(test)]
mod tests {
    use super::*;

    // shakmaty 0.30 holds at most 270 moves; this many queens make 271, and
    // generating them would panic. The material limit refuses the start
    // instead, while the busiest position a search found within it plays.
    #[test]
    fn a_start_past_the_move_list_is_refused_and_the_limits_play() {
        let overflow = "kBQQQQQB/BR5Q/Q6Q/Q6Q/Q6Q/Q6Q/Q6Q/BQQQQQQK w - - 0 1";
        let error = starting_position(overflow).unwrap_err();
        assert!(format!("{error:#}").contains("too much material"), "{error:#}");
        let busiest = starting_position("kB3Q1Q/4Q3/4Q1Q1/1Q5Q/3Q4/1Q6/4Q3/1QQ1QQ1K w - - 0 1").unwrap();
        assert_eq!(busiest.legal_moves().len(), 200);
        // Odds within the limits: a queen for a knight.
        assert!(starting_position("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RQBQKBNR w KQkq - 0 1").is_ok());
    }

    // Lichess plays a set position whose FEN claims impossible castling
    // rights or en passant square: scalachess drops them, and so does the board.
    #[test]
    fn a_set_position_drops_castling_rights_and_en_passant_it_cannot_have() {
        use shakmaty::{CastlingSide, Color, EnPassantMode};
        let pos = starting_position("r3k2r/8/8/8/8/8/8/4K3 w KQkq - 0 1").unwrap();
        assert!(!pos.castles().has(Color::White, CastlingSide::KingSide));
        assert!(!pos.castles().has(Color::White, CastlingSide::QueenSide));
        assert!(pos.castles().has(Color::Black, CastlingSide::KingSide));
        assert!(pos.castles().has(Color::Black, CastlingSide::QueenSide));
        let pos = starting_position("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq e3 0 1").unwrap();
        assert_eq!(pos.ep_square(EnPassantMode::Always), None);
        assert_eq!(legal_moves(&pos).len(), 20);
        // Both at once, and still nothing beyond what Lichess accepts.
        assert!(starting_position("r3k2r/8/8/8/8/8/8/4K3 b KQkq e6 0 1").is_ok());
        assert!(starting_position("8/8/8/8/8/8/8/8 w - - 0 1").is_err());
    }

    // Of the 5040 back ranks the eight pieces can make, Lichess takes 960.
    #[test]
    fn chess960_starts_are_the_960_lichess_takes() {
        fn arrangements(rest: &mut Vec<u8>, rank: &mut Vec<u8>, out: &mut std::collections::BTreeSet<Vec<u8>>) {
            if rest.is_empty() {
                out.insert(rank.clone());
            }
            for i in 0..rest.len() {
                let piece = rest.remove(i);
                rank.push(piece);
                arrangements(rest, rank, out);
                rank.pop();
                rest.insert(i, piece);
            }
        }
        let mut ranks = std::collections::BTreeSet::new();
        arrangements(&mut b"rrnnbbqk".to_vec(), &mut Vec::new(), &mut ranks);
        assert_eq!(ranks.len(), 5040);
        let fen = |rank: &str| format!("{rank}/pppppppp/8/8/8/8/PPPPPPPP/{} w KQkq - 0 1", rank.to_uppercase());
        let starts = ranks.iter().map(|rank| fen(std::str::from_utf8(rank).unwrap()))
            .filter(|fen| is_chess960_start(fen)).collect::<Vec<_>>();
        assert_eq!(starts.len(), 960);
        assert!(starts.iter().all(|start| starting_position(start).is_ok()));
        assert!(is_chess960_start(&fen("rnbqkbnr")) && is_chess960_start(&fen("bbqnnrkr")));
        // Only Lichess's own spelling: no Shredder letters, no move played, the
        // same rank for both sides, the king between its rooks.
        for fen in [
            "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w HFhf - 0 1",
            "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR b KQkq - 0 1",
            "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 2",
            "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BQBNNRKR w KQkq - 0 1",
            "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/bbqnnrkr w KQkq - 0 1",
            "bbqnnkrr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNKRR w KQkq - 0 1",
            "startpos", "",
        ] {
            assert!(!is_chess960_start(fen), "{fen}");
        }
    }

    #[test]
    fn starting_position_has_twenty_legal_moves() {
        let pos = starting_position("startpos").unwrap();
        assert_eq!(legal_moves(&pos).len(), 20);
    }

    #[test]
    fn replaying_two_moves_produces_expected_position() {
        let pos = replay_uci_moves("startpos", "e2e4 e7e5").unwrap();
        // After 1. e4 e5, it's White to move again with 29 legal replies (known good position).
        assert_eq!(legal_moves(&pos).len(), 29);
    }

    #[test]
    fn castling_is_reported_in_standard_king_two_squares_form() {
        // White to move with kingside castling available. The move must surface as
        // e1g1 (standard UCI), NOT the Chess960 king-takes-rook e1h1 -- the frontend
        // taps the destination square, so h1 would both mis-highlight and fail to
        // re-validate as a castle.
        let pos = starting_position("r1bqk2r/ppppbppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 1")
            .unwrap();
        let moves = legal_moves(&pos);
        assert!(
            moves.iter().any(|m| m.from == "e1" && m.to == "g1"),
            "kingside castle should be e1g1, got: {:?}",
            moves.iter().filter(|m| m.from == "e1").collect::<Vec<_>>()
        );
    }

    #[test]
    fn promotions_carry_the_lowercase_piece_letter() {
        // White pawn on e7 with a clear e8: the four promotions must each carry a
        // lowercase promotion letter (q/r/b/n), matching the frontend's expectation.
        let pos = starting_position("8/4P3/8/8/8/8/8/4K2k w - - 0 1").unwrap();
        let mut promotions: Vec<String> = legal_moves(&pos)
            .into_iter()
            .filter(|m| m.from == "e7" && m.to == "e8")
            .filter_map(|m| m.promotion)
            .collect();
        promotions.sort();
        assert_eq!(promotions, ["b", "n", "q", "r"]);
    }

    fn san_for(fen: &str, from: &str, to: &str, promotion: Option<&str>) -> Option<String> {
        let moves = legal_moves(&starting_position(fen).unwrap());
        let found = moves.into_iter().find(|m| m.from == from && m.to == to && m.promotion.as_deref() == promotion);
        found.unwrap_or_else(|| panic!("{from}{to} is not legal in {fen}")).san
    }

    #[test]
    fn every_legal_move_carries_its_san() {
        let pos = starting_position("startpos").unwrap();
        let moves = legal_moves(&pos);
        assert!(moves.iter().all(|m| m.san.is_some()), "{moves:?}");
        assert_eq!(san_for("startpos", "g1", "f3", None).as_deref(), Some("Nf3"));
        assert_eq!(san_for("startpos", "e2", "e4", None).as_deref(), Some("e4"));
    }

    #[test]
    fn san_names_castles_in_standard_and_custom_starts() {
        let castle = "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1";
        assert_eq!(san_for(castle, "e1", "g1", None).as_deref(), Some("O-O"));
        assert_eq!(san_for(castle, "e1", "c1", None).as_deref(), Some("O-O-O"));
        // A castle that gives check keeps the suffix.
        assert_eq!(
            san_for("rnbk1b1r/ppp2pp1/5n1p/4p1B1/2P5/2N5/PP2PPPP/R3KBNR w KQ - 0 7", "e1", "c1", None).as_deref(),
            Some("O-O-O+")
        );
        // A Chess960-style start castles king-takes-rook and still reads as O-O.
        assert_eq!(
            san_for("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1", "f1", "h1", None).as_deref(),
            Some("O-O")
        );
    }

    #[test]
    fn san_names_each_promotion_piece_with_its_suffix() {
        let fen = "7k/1p2Npbp/8/2P5/1P1r4/3b2QP/3q1pPK/2RB4 b - - 1 29";
        assert_eq!(san_for(fen, "f2", "f1", Some("q")).as_deref(), Some("f1=Q"));
        assert_eq!(san_for(fen, "f2", "f1", Some("n")).as_deref(), Some("f1=N+"));
        // A capturing promotion names the pawn's file.
        let capture = "k6r/6P1/8/8/8/8/8/4K3 w - - 0 1";
        assert_eq!(san_for(capture, "g7", "h8", Some("q")).as_deref(), Some("gxh8=Q+"));
        assert_eq!(san_for(capture, "g7", "g8", Some("r")).as_deref(), Some("g8=R+"));
    }

    #[test]
    fn san_disambiguates_by_file_rank_or_both() {
        let fen = "N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1";
        assert_eq!(san_for(fen, "c3", "c2", None).as_deref(), Some("Rcc2"));
        assert_eq!(san_for(fen, "b2", "c2", None).as_deref(), Some("Rbc2"));
        assert_eq!(san_for(fen, "a4", "b6", None).as_deref(), Some("N4b6"));
        assert_eq!(san_for(fen, "h8", "g6", None).as_deref(), Some("N8g6"));
        assert_eq!(san_for(fen, "h4", "g6", None).as_deref(), Some("Nh4g6"));
        // A pinned twin cannot reach the square, so no disambiguation is added.
        assert_eq!(san_for("4k3/8/8/8/1b6/8/3N4/4K1N1 w - - 0 1", "g1", "f3", None).as_deref(), Some("Nf3"));
    }

    #[test]
    fn san_marks_check_mate_and_en_passant() {
        // Fool's mate: 2...Qh4#.
        let fool = "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2";
        assert_eq!(san_for(fool, "d8", "h4", None).as_deref(), Some("Qh4#"));
        assert_eq!(san_for("8/8/8/R2nkn2/8/8/2K5/8 b - - 0 1", "f5", "e3", None).as_deref(), Some("Ne3+"));
        assert_eq!(san_for("6bk/7b/8/3pP3/8/8/8/Q3K3 w - d6 0 2", "e5", "d6", None).as_deref(), Some("exd6#"));
        assert_eq!(san_for("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5", "d6", None).as_deref(), Some("exd6"));
    }

    #[test]
    fn illegal_uci_move_is_rejected() {
        let pos = starting_position("startpos").unwrap();
        assert!(apply_uci_move(&pos, "e2e5").is_err());
    }

    #[test]
    fn history_collects_san_for_each_move_in_order() {
        let (_pos, history) = replay_uci_moves_with_history("startpos", "e2e4 e7e5 g1f3").unwrap();
        assert_eq!(history, vec!["e4".to_string(), "e5".to_string(), "Nf3".to_string()]);
    }

    #[test]
    fn history_accepts_cloud_evaluation_castling_notation() {
        let (_, history) = replay_uci_moves_with_history(
            "startpos",
            "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 e1h1",
        )
        .unwrap();
        assert_eq!(history.last().unwrap(), "O-O");
    }

    #[test]
    fn replay_collects_one_position_per_ply_plus_the_start() {
        let replay = replay_uci_game("startpos", "e2e4 e7e5").unwrap();
        assert_eq!(replay.position_history.len(), 3);
        assert!(replay.position_history[0].starts_with("rnbqkbnr/"));
        assert!(replay.position_history[2].contains(" w "));
    }

    #[test]
    fn history_marks_checkmate_with_hash_suffix() {
        // Fool's Mate: 1. f3 e5 2. g4 Qh4#
        let (_pos, history) =
            replay_uci_moves_with_history("startpos", "f2f3 e7e5 g2g4 d8h4").unwrap();
        assert_eq!(history.last().unwrap(), "Qh4#");
    }

    #[test]
    fn replay_tracks_captures_for_both_sides() {
        let replay = replay_uci_game("startpos", "e2e4 d7d5 e4d5 d8d5").unwrap();
        assert_eq!(replay.captured_by_white, vec!["bP"]);
        assert_eq!(replay.captured_by_black, vec!["wP"]);
        assert_eq!(replay.capture_history, [
            HistoryCapture { ply: 3, piece: "bP".into() },
            HistoryCapture { ply: 4, piece: "wP".into() },
        ]);
    }

    #[test]
    fn replay_tracks_en_passant_as_a_pawn_capture() {
        let replay = replay_uci_game("startpos", "e2e4 a7a6 e4e5 d7d5 e5d6").unwrap();
        assert_eq!(replay.captured_by_white, vec!["bP"]);
        assert!(replay.captured_by_black.is_empty());
        assert_eq!(replay.capture_history, [HistoryCapture { ply: 5, piece: "bP".into() }]);
    }

    #[test]
    fn replay_records_the_captured_role_instead_of_the_promoted_pawn() {
        let start = "k6r/6P1/8/8/8/8/8/4K3 w - - 0 1";
        let capture = replay_uci_game(start, "g7h8n").unwrap();
        assert_eq!(capture.capture_history, [HistoryCapture { ply: 1, piece: "bR".into() }]);
        let recapture = replay_uci_game(start, "g7g8n h8g8").unwrap();
        assert_eq!(recapture.capture_history, [HistoryCapture { ply: 2, piece: "wN".into() }]);
    }

    #[test]
    fn analysis_position_returns_legal_moves_for_a_fen() {
        let (fen, moves, in_check, status) = analysis_position(
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        )
        .unwrap();
        assert!(fen.starts_with("rnbqkbnr/"));
        assert_eq!(moves.len(), 20);
        assert!(!in_check);
        assert_eq!(status, "playing");
    }

    #[test]
    fn analysis_move_returns_san_next_fen_and_replies() {
        let (fen, san, moves, in_check, status) = apply_analysis_move(
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
            "e2",
            "e4",
            None,
        )
        .unwrap();
        assert_eq!(san, "e4");
        assert!(fen.contains(" b "));
        assert_eq!(moves.len(), 20);
        assert!(!in_check);
        assert_eq!(status, "playing");
    }

    #[test]
    fn analysis_move_rejects_illegal_moves() {
        assert!(apply_analysis_move(
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
            "e2",
            "e5",
            None,
        )
        .is_err());
    }

    #[test]
    fn analysis_move_supports_promotion_and_san() {
        let (fen, san, _, in_check, status) =
            apply_analysis_move("7k/4P3/8/8/8/8/8/K7 w - - 0 1", "e7", "e8", Some("q"))
                .unwrap();
        assert!(san.starts_with("e8=Q"));
        assert!(fen.starts_with("4Q2k/"));
        assert!(in_check);
        assert_eq!(status, "check");
    }

    #[test]
    fn analysis_advance_names_the_piece_a_move_takes() {
        let quiet = analysis_advance(
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "g1", "f3", None,
        ).unwrap();
        assert_eq!(quiet.captured_piece, None);

        let rook_takes = analysis_advance(
            "r2q1rk1/4bppp/2b5/8/4n3/1BP4P/P4PP1/R2QR1K1 w - - 0 20", "e1", "e4", None,
        ).unwrap();
        assert_eq!(rook_takes.san, "Rxe4");
        assert_eq!(rook_takes.captured_piece.as_deref(), Some("bN"));
        assert_eq!(rook_takes.fen, "r2q1rk1/4bppp/2b5/8/4R3/1BP4P/P4PP1/R2Q2K1 b - - 0 20");

        let en_passant = analysis_advance("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 2", "e5", "d6", None).unwrap();
        assert_eq!(en_passant.captured_piece.as_deref(), Some("bP"));
        assert!(en_passant.fen.starts_with("4k3/8/3P4/8/"));

        let promotes_and_takes =
            analysis_advance("3r3k/4P3/8/8/8/8/8/K7 w - - 0 1", "e7", "d8", Some("n")).unwrap();
        assert_eq!(promotes_and_takes.san, "exd8=N");
        assert_eq!(promotes_and_takes.captured_piece.as_deref(), Some("bR"));
        assert!(promotes_and_takes.fen.starts_with("3N3k/"));
    }

    #[test]
    fn analysis_advance_castles_from_the_king_move() {
        let castled = analysis_advance(
            "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1", "e8", "c8", None,
        ).unwrap();
        assert_eq!(castled.san, "O-O-O");
        assert_eq!(castled.captured_piece, None);
        assert!(castled.fen.starts_with("2kr3r/"));
    }

    #[test]
    fn analysis_position_distinguishes_checkmate_and_stalemate() {
        let (_, moves, in_check, status) =
            analysis_position("7k/6Q1/5K2/8/8/8/8/8 b - - 0 1").unwrap();
        assert!(moves.is_empty());
        assert!(in_check);
        assert_eq!(status, "checkmate");

        let (_, moves, in_check, status) =
            analysis_position("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1").unwrap();
        assert!(moves.is_empty());
        assert!(!in_check);
        assert_eq!(status, "stalemate");
    }
}

#[cfg(test)]
mod conformance_tests {
    use super::*;
    use shakmaty::{Role, Square};
    use std::collections::HashSet;

    fn uci(m: &LegalMove) -> String {
        format!("{}{}{}", m.from, m.to, m.promotion.as_deref().unwrap_or(""))
    }

    // Perft through the app's own mapping: every LegalMove goes back in as UCI.
    fn app_perft(pos: &Chess, depth: u32) -> u64 {
        let moves = legal_moves(pos);
        let mut seen = HashSet::new();
        for m in &moves {
            let text = uci(m);
            assert!(seen.insert(text.clone()), "duplicate {text}");
            let (from, to): (Square, Square) = (m.from.parse().unwrap(), m.to.parse().unwrap());
            assert!(!pos.us().contains(to), "{text} lands on an own piece");
            if pos.board().role_at(from) == Some(Role::King) && from.distance(to) == 2 {
                assert!(matches!(resolve_uci_move(pos, &text), Ok(Move::Castle { .. })), "{text}");
            }
            assert!(m.promotion.as_deref().is_none_or(|p| matches!(p, "q" | "r" | "b" | "n")));
        }
        if depth <= 1 {
            return moves.len() as u64;
        }
        moves.iter().map(|m| app_perft(&apply_uci_move(pos, &uci(m)).unwrap(), depth - 1)).sum()
    }

    #[test]
    fn perft_through_legal_moves_and_uci_matches_reference_counts() {
        for (fen, counts) in [
            ("startpos", &[20, 400, 8902][..]),
            ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq -", &[48, 2039]),
            ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - -", &[14, 191, 2812]),
            ("r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ -", &[6, 264, 9467]),
            ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ -", &[44, 1486]),
            ("r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - -", &[46, 2079]),
            ("8/8/8/5k2/3p4/8/4P3/4K3 w - -", &[6, 54, 343, 2810]),
            ("2b5/kpPp4/1p1P4/1P6/6p1/4p1P1/4PpPK/5B2 w - -", &[1, 1]),
            ("8/8/8/B2p3Q/2qPp1P1/b7/2P2PkP/4K2R b K -", &[26, 611]),
            ("R6R/3Q4/1Q4Q1/4Q3/2Q4Q/Q4Q2/pp1Q4/kBNN1KB1 w - -", &[218, 99]),
        ] {
            let pos = starting_position(fen).unwrap();
            assert_eq!(analysis_position(fen).unwrap().1.len() as u64, counts[0], "{fen}");
            for (depth, &nodes) in (1..).zip(counts) {
                assert_eq!(app_perft(&pos, depth), nodes, "{fen} depth {depth}");
            }
        }
    }

    // A start Lichess takes (16 pieces a side at most) fits the move list:
    // no piece has more moves than a queen's 27, nor a king than 8 and two
    // castles. This one, found by search, has 237 legal moves.
    #[test]
    fn the_move_list_holds_every_start_within_lichess_limits() {
        assert!(shakmaty::MoveList::new().capacity() >= 15 * 27 + 10);
        let fen = "2QbQ1nk/Q5Rb/3Q1Q2/1Q5Q/4Q3/1Q5Q/3Q3n/QbQ3QK w - - 0 1";
        assert_eq!(legal_moves(&starting_position(fen).unwrap()).len(), 237);
    }

    #[test]
    fn every_legal_move_round_trips_through_the_analysis_board() {
        for fen in [
            "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
            "r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1",
            "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
            "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3",
            "8/8/8/4k3/3Pp3/8/8/4K3 b - d3 0 1",
        ] {
            let pos = starting_position(fen).unwrap();
            for m in legal_moves(&pos) {
                let advance = advance_uci_game(&pos, &uci(&m)).unwrap();
                let (next, san, replies, in_check, _) =
                    apply_analysis_move(fen, &m.from, &m.to, m.promotion.as_deref()).unwrap();
                assert_eq!((next.as_str(), san.as_str()), (advance.fen.as_str(), advance.san.as_str()), "{fen} {m:?}");
                assert_eq!((replies, in_check), (legal_moves(&advance.position), advance.position.is_check()));
                assert!(analysis_position(&next).is_ok(), "{next}");
            }
        }
    }

    #[test]
    fn uci_input_edge_cases() {
        let castle = "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1";
        for (fen, uci, after) in [
            (castle, "e1g1", Some("r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1")),
            (castle, "e1h1", Some("r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1")),
            (castle, "e1c1", Some("r3k2r/8/8/8/8/8/8/2KR3R b kq - 1 1")),
            (castle, "e1a1", Some("r3k2r/8/8/8/8/8/8/2KR3R b kq - 1 1")),
            (castle, "e1b1", None),
            ("r3k2r/8/8/8/8/8/8/R3K2R w - - 0 1", "e1g1", None),
            ("r3k2r/8/8/8/8/8/8/R3K2R w - - 0 1", "e1h1", None),
            ("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", "e8h8", Some("r4rk1/8/8/8/8/8/8/R3K2R w KQ - 1 2")),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e7e8", None),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e7e8q", Some("4Q3/8/8/8/8/8/8/k3K3 b - - 0 1")),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e7e8k", None),
            ("8/4P3/8/8/8/8/8/k3K3 w - - 0 1", "e7e8p", None),
            ("startpos", "e2e4q", None),
            ("startpos", "g1f3q", None),
            ("startpos", "0000", None),
            ("startpos", "E2E4", None),
            ("startpos", "P@e4", None),
            ("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5d6", Some("4k3/8/3P4/8/8/8/8/4K3 b - - 0 1")),
            ("4k3/8/8/3pP3/8/8/8/4K3 w - - 0 1", "e5d6", None),
        ] {
            let pos = starting_position(fen).unwrap();
            let got = apply_uci_move(&pos, uci).ok().map(|next| Fen::from_position(&next, EnPassantMode::Legal).to_string());
            assert_eq!(got.as_deref(), after, "{fen} {uci}");
        }
        // Scalachess FenTest: a castling right whose path is blocked yields no castle.
        for fen in ["4k3/8/8/8/8/8/8/4K1RR w K - 0 1", "4k3/8/8/8/8/8/8/RR2K3 w Q - 0 1"] {
            assert!(legal_moves(&starting_position(fen).unwrap()).iter().all(|m| m.from != "e1" || !["g1", "c1"].contains(&m.to.as_str())));
        }
    }

    #[test]
    fn san_generation_matches_python_chess() {
        for (fen, uci, san) in [
            ("rnbk1b1r/ppp2pp1/5n1p/4p1B1/2P5/2N5/PP2PPPP/R3KBNR w KQ - 0 7", "e1a1", "O-O-O+"),
            ("rnbk1b1r/ppp2pp1/5n1p/4p1B1/2P5/2N5/PP2PPPP/R3KBNR w KQ - 0 7", "e1c1", "O-O-O+"),
            ("6bk/7b/8/3pP3/8/8/8/Q3K3 w - d6 0 2", "e5d6", "exd6#"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "e1f1", "Kf1"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "c3c2", "Rcc2"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "b2c2", "Rbc2"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "a4b6", "N4b6"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "h8g6", "N8g6"),
            ("N3k2N/8/8/3N4/N4N1N/2R5/1R6/4K3 w - - 0 1", "h4g6", "Nh4g6"),
            ("8/2KN1p2/5p2/3N1B1k/5PNp/7P/7P/8 w - - 0 1", "d5f6", "N5xf6#"),
            ("8/8/8/R2nkn2/8/8/2K5/8 b - - 0 1", "f5e3", "Ne3+"),
            ("7k/1p2Npbp/8/2P5/1P1r4/3b2QP/3q1pPK/2RB4 b - - 1 29", "f2f1q", "f1=Q"),
            ("7k/1p2Npbp/8/2P5/1P1r4/3b2QP/3q1pPK/2RB4 b - - 1 29", "f2f1n", "f1=N+"),
        ] {
            assert_eq!(advance_uci_game(&starting_position(fen).unwrap(), uci).unwrap().san, san, "{fen} {uci}");
        }
        for (fen, moves, after) in [
            ("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 1 1", "e1g1 e8c8", "2kr3r/8/8/8/8/8/8/R4RK1 w - - 3 2"),
            ("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 1 1", "e1c1 e8g8", "r4rk1/8/8/8/8/8/8/2KR3R w - - 3 2"),
            ("8/6P1/2p5/1Pqk4/6P1/2P1RKP1/4P1P1/8 w - - 0 1", "g7g8q", "6Q1/8/2p5/1Pqk4/6P1/2P1RKP1/4P1P1/8 b - - 0 1"),
            ("8/8/8/3R1P2/8/2k2K2/3p4/r7 b - - 0 82", "d2d1q", "8/8/8/3R1P2/8/2k2K2/8/r2q4 w - - 0 83"),
            ("2r1k2r/2qbbpp1/p2pp3/1p3PP1/Pn2P3/1PN1B3/1P3QB1/1K1R3R b k - 0 22", "h8h1",
             "2r1k3/2qbbpp1/p2pp3/1p3PP1/Pn2P3/1PN1B3/1P3QB1/1K1R3r w - - 0 23"),
            ("6k1/pb3pp1/1p2p2p/1Bn1P3/8/5N2/PP1q1PPP/6K1 w - - 0 24", "f3d2", "6k1/pb3pp1/1p2p2p/1Bn1P3/8/8/PP1N1PPP/6K1 b - - 0 24"),
            // chessops chess.test.ts "king captures unmoved rook".
            ("8/8/8/B2p3Q/2qPp1P1/b7/2P2PkP/4K2R b K - 0 1", "g2h1", "8/8/8/B2p3Q/2qPp1P1/b7/2P2P1P/4K2k w - - 0 2"),
        ] {
            assert_eq!(replay_uci_game(fen, moves).unwrap().position_history.last().unwrap(), after, "{fen} {moves}");
        }
    }

    #[test]
    fn fen_input_is_normalized_like_lichess() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        for (input, normalized) in [
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR  w  KQkq  -  0  1", start),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR_w_KQkq_-_0_1", start),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -", start),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w HAha - 0 1", start),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w qkQK - 0 0", start),
            ("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
             "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"),
            ("rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3",
             "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3"),
            ("8/8/8/4k3/3Pp3/8/8/4K3 b - d3 0 1", "8/8/8/4k3/3Pp3/8/8/4K3 b - d3 0 1"),
        ] {
            assert_eq!(analysis_position(input).unwrap().0, normalized, "{input}");
        }
        // Rejected by chessops/scalachess too.
        for input in [
            "4k3/4Q3/8/8/8/8/8/4K3 w - - 0 1",
            "4k2P/8/8/8/8/8/8/4K3 w - - 0 1",
            "4k3/8/8/8/8/8/8/8 w - - 0 1",
            "4k3/8/8/8/8/8/8/3KK3 w - - 0 1",
            "8/8/8/8/8/8/8/8 w - - 0 1",
            "4k3/8/8/8/8/8/4K3 w - - 0 1",
            "4k3/8/8/8/8/8/8/4K2X w - - 0 1",
            "4k3/8/8/8/8/8/8/4K3 x - - 0 1",
        ] {
            assert!(analysis_position(input).is_err(), "{input}");
        }
    }

    #[test]
    fn analysis_status_follows_reference_end_rules() {
        for (fen, status, in_check) in [
            ("k1K1B1B1/8/8/8/8/8/8/8 w - - 7 32", "insufficient_material", false),
            ("kbK1B1B1/8/8/8/8/8/8/8 w - - 7 32", "playing", false),
            ("8/3k4/8/8/2N5/8/3K4/8 b - - 0 1", "insufficient_material", false),
            ("8/4rk2/8/8/8/8/3K4/8 w - - 0 1", "playing", false),
            ("8/4bk2/8/8/8/8/3KB3/8 w - - 0 1", "playing", false),
            ("8/5k2/8/8/8/4B3/3K1B2/8 w - - 0 1", "insufficient_material", false),
            ("5K2/8/8/1B6/8/k7/6b1/8 w - - 0 39", "insufficient_material", false),
            ("3b4/8/8/6b1/8/8/R7/K1k5 w - - 0 1", "playing", false),
            ("4k3/8/8/8/8/8/2NN4/4K3 w - - 0 1", "playing", false),
            // Insufficient material ends the game even in check; stalemate is reported first.
            ("8/8/8/8/8/5N2/7k/4K3 b - - 0 1", "insufficient_material", true),
            ("k7/2K5/1B6/8/8/8/8/8 b - - 0 1", "stalemate", false),
        ] {
            let (_, _, check, got) = analysis_position(fen).unwrap();
            assert_eq!((got.as_str(), check), (status, in_check), "{fen}");
        }
    }

    // Lichess fromPosition positions that scalachess
    // and chessops accept but `starting_position` rejects. Counts: tricky.perft,
    // chess960.perft, or hand-counted (odds: 16 pawn + 2 knight moves; king f1:
    // 16 + Ra1x4 + Rh1g1 + Ke1/Kg1 + two castles; double check: Kd8/Kf8/Ke7).
    #[test]
    fn lichess_from_position_starts_load_with_reference_move_counts() {
        for (fen, count) in [
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1", 18),
            ("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1", 25),
            ("r2r3k/p7/3p4/8/8/P6P/8/R3K2R b KQq - 0 4", 14),
            ("bqnb1rkr/pp3ppp/3ppn2/2p5/5P2/P2P4/NPP1P1PP/BQ1BNRKR w KQkq - 2 9", 21),
            ("bqnb1rkr/pp3ppp/3ppn2/2p5/5P2/P2P4/NPP1P1PP/BQ1BNRKR w HFhf - 2 9", 21),
            ("r1k1r2q/p1ppp1pp/8/8/8/8/P1PPP1PP/R1K1R2Q w KQkq - 0 1", 23),
            ("2r5/8/8/8/8/8/6PP/k2KR3 w K - 0 1", 17),
            ("4k3/8/3N1N2/8/8/8/8/4K3 b - - 0 1", 3),
            ("8/8/8/1k6/3Pp3/8/8/4KQ2 b - d3 0 1", 6),
        ] {
            let moves = analysis_position(fen).map(|(_, moves, ..)| moves);
            assert_eq!(moves.as_ref().map(Vec::len).ok(), Some(count), "{fen}: {:?}", moves.err());
        }
        // A non-standard castle must be king-takes-rook: f1g1 is an ordinary
        // king step on Lichess (scalachess Position.castle, isChess960).
        let moves = analysis_position("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1").unwrap().1;
        let from_f1: Vec<_> = moves.iter().filter(|m| m.from == "f1").map(|m| m.to.as_str()).collect();
        assert_eq!(from_f1.len(), 4);
        for to in ["e1", "g1", "h1", "a1"] {
            assert!(from_f1.contains(&to), "{from_f1:?}");
        }
    }

    // Lichess ends the game at halfmove 100
    // (scalachess Variant.autoDraw/fiftyMoves); mate on that move still wins.
    #[test]
    fn explore_status_reports_the_fifty_move_rule() {
        for (fen, status) in [
            ("4k3/8/8/8/8/8/8/R3K3 w Q - 99 80", "playing"),
            ("4k3/8/8/8/8/8/8/R3K3 w Q - 100 80", "fifty_moves"),
            ("7k/6Q1/5K2/8/8/8/8/8 b - - 100 90", "checkmate"),
        ] {
            assert_eq!(analysis_position(fen).unwrap().3, status, "{fen}");
        }
        let (.., status) = apply_analysis_move("4k3/8/8/8/8/8/8/R3K3 w Q - 99 80", "a1", "a2", None).unwrap();
        assert_eq!(status, "fifty_moves");
    }

    // shakmaty 0.30's MoveList holds 270 moves; this setup has 271 and more than
    // 16 pieces a side, so it must be refused rather than panic.
    #[test]
    fn oversized_material_is_refused_without_panicking() {
        assert!(analysis_position("kBQQQQQQ/BR5Q/Q6Q/Q6Q/Q6Q/Q6Q/Q6Q/BQQQQQQK w - - 0 1").is_err());
    }
}
