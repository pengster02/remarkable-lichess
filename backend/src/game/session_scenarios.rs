//! Scenario backtests for `GameSession`.
//!
//! Each case plays a random legal game and feeds it to a session the way the
//! Lichess Board API would: a `gameFull` (possibly joined mid-game), then one
//! `gameState` per frame, mixed with clock-only duplicates, stale frames,
//! takebacks, reconnects that rebuild the session from a fresh `gameFull`,
//! locally predicted moves and their echoes, and a final frame.
//!
//! After every message a model of the frontend applies the history delivery
//! exactly as `BoardScreen.qml` does (full arrays replace; an append is
//! accepted only when `previous_position_id` names the position the client
//! holds). The model must never fall out of step, and the session must always
//! agree with an independent replay of the moves Lichess sent.

use super::*;
use crate::game::rules::{lichess_uci, replay_uci_game, variant_legal_moves, variant_uci};
use crate::lichess::models::GameWinner;
use shakmaty::fen::Fen;
use shakmaty::{CastlingMode, EnPassantMode};

/// Small deterministic generator: the cases must replay identically on failure.
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        // xorshift64*
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
    fn chance(&mut self, percent: u64) -> bool {
        self.next() % 100 < percent
    }
}

/// Start positions: the standard one plus custom setups that exercise
/// castling encodings, en passant, promotion races and checks.
const START_POSITIONS: &[(&str, &str)] = &[
    ("standard", "startpos"),
    ("fromPosition", "startpos"),
    // Both sides can still castle on both wings.
    ("fromPosition", "r3k2r/pppq1ppp/2npbn2/4p3/4P3/2NPBN2/PPPQ1PPP/R3K2R w KQkq - 4 9"),
    // Chess960 setup: king on f1/f8, rooks on b and g files.
    ("fromPosition", "1r3kr1/pppppppp/8/8/8/8/PPPPPPPP/1R3KR1 w GBgb - 0 1"),
    // Chess960 setup with the king next to its rook.
    ("fromPosition", "rk4r1/pppppppp/8/8/8/8/PPPPPPPP/RK4R1 w GAga - 0 1"),
    // Chess960 itself, which castles only king-takes-rook: from the f-file,
    // from a full back rank, and from e1 with the rooks on a and h.
    ("chess960", "1r3kr1/pppppppp/8/8/8/8/PPPPPPPP/1R3KR1 w GBgb - 0 1"),
    ("chess960", "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1"),
    ("chess960", "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1"),
    // An en passant capture is available at once.
    ("fromPosition", "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3"),
    // Pawns one step from promotion on both sides.
    ("fromPosition", "8/1P4k1/8/8/8/8/1p4K1/8 w - - 0 1"),
    // Black to move, in check.
    ("fromPosition", "rnbqkbnr/ppp2ppp/8/1B1pp3/4P3/8/PPPP1PPP/RNBQK1NR b KQkq - 1 3"),
    ("fromPosition", "4k3/8/8/8/8/8/4q3/4K3 w - - 0 1"),
    // A back-rank mate is one move away for either side.
    ("fromPosition", "r5k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1"),
];

/// UCI as Lichess writes it in the game stream: standard games use
/// king-two-squares for e-file castles, other variants king-takes-rook.
fn wire_uci(variant: &str, m: Move) -> String {
    if variant == "standard" { lichess_uci(m).to_string() } else { UciMove::from_chess960(m).to_string() }
}

fn random_line(rng: &mut Rng, variant: &str, fen: &str, max_plies: usize) -> Vec<String> {
    let mut position = starting_position(fen).unwrap();
    let mut line = Vec::new();
    while line.len() < max_plies && !position.is_game_over() {
        let moves = position.legal_moves();
        // Random play almost never mates; take a mate when there is one so
        // lines also end in checkmate.
        let mating: Vec<Move> = moves.iter().copied().filter(|m| {
            let mut next = position.clone();
            next.play_unchecked(*m);
            next.is_checkmate()
        }).collect();
        // Prefer captures, castles and promotions so short games reach them.
        let interesting: Vec<Move> = moves.iter().copied()
            .filter(|m| m.is_capture() || m.is_castle() || m.is_promotion())
            .collect();
        let chosen = if !mating.is_empty() && rng.chance(60) {
            mating[rng.below(mating.len())]
        } else if !interesting.is_empty() && rng.chance(45) {
            interesting[rng.below(interesting.len())]
        } else {
            moves[rng.below(moves.len())]
        };
        line.push(wire_uci(variant, chosen));
        position.play_unchecked(chosen);
    }
    line
}

fn full_json(variant: &str, fen: &str, moves: &[String], my_color: Color, status: &str, rated: bool) -> GameFull {
    full_json_against(variant, fen, moves, my_color, status, rated, false)
}

fn full_json_against(variant: &str, fen: &str, moves: &[String], my_color: Color, status: &str, rated: bool,
                     computer: bool) -> GameFull {
    let me = serde_json::json!({"id": "me", "name": "me", "rating": 1500});
    let them = if computer {
        serde_json::json!({"aiLevel": 4})
    } else {
        serde_json::json!({"id": "them", "name": "them", "rating": 1500})
    };
    let (white, black) = match my_color {
        Color::White => (me, them),
        Color::Black => (them, me),
    };
    let name = match variant {
        "standard" => "Standard",
        "chess960" => "Chess960",
        _ => "From Position",
    };
    serde_json::from_value(serde_json::json!({
        "type": "gameFull",
        "id": "scenario",
        "variant": {"key": variant, "name": name},
        "speed": "blitz",
        "rated": rated,
        "initialFen": fen,
        "clock": {"initial": 300000, "increment": 2000},
        "white": white,
        "black": black,
        "state": {
            "type": "gameState",
            "moves": moves.join(" "),
            "wtime": 300000, "btime": 300000, "winc": 2000, "binc": 2000,
            "status": status,
        }
    })).unwrap()
}

fn state_for(moves: &[String], status: &str, winner: GameWinner, tick: u64) -> GameState {
    GameState {
        moves: moves.join(" "),
        wtime: 300_000u64.saturating_sub(tick * 700),
        btime: 300_000u64.saturating_sub(tick * 900),
        winc: 2000,
        binc: 2000,
        status: status.into(),
        winner,
        wdraw: false,
        bdraw: false,
        wtakeback: false,
        btakeback: false,
        expiration: None,
    }
}

/// The frontend's copy of the live line (BoardScreen.qml's BoardState handler).
#[derive(Default)]
struct ClientModel {
    position_id: Option<PositionId>,
    fen: String,
    moves: Vec<String>,
    positions: Vec<String>,
    captures: Option<Vec<HistoryCapture>>,
}

impl ClientModel {
    fn apply(&mut self, message: &BackendMessage, context: &str) {
        let BackendMessage::BoardState {
            position_id, fen, move_history, position_history, appended_move,
            previous_position_id, capture_update, ..
        } = message else { panic!("{context}: expected a BoardState, got {message:?}") };
        if let (Some(moves), Some(positions)) = (move_history, position_history) {
            self.moves = moves.to_vec();
            self.positions = positions.to_vec();
            self.captures = match capture_update.as_deref() {
                Some(CaptureHistoryUpdate::Full { capture_history }) => Some(capture_history.to_vec()),
                _ => None,
            };
        } else if let Some(san) = appended_move {
            assert_eq!(*previous_position_id, self.position_id,
                "{context}: an append must link to the position the client holds");
            self.moves.push(san.to_string());
            self.positions.push(fen.clone());
            if let (Some(captures), Some(CaptureHistoryUpdate::Append { appended_capture })) =
                (self.captures.as_mut(), capture_update.as_deref())
            {
                captures.push(HistoryCapture { ply: self.moves.len(), piece: appended_capture.clone() });
            }
        } else {
            assert!(self.fen.is_empty() || self.fen == *fen,
                "{context}: the board moved without any history ({} -> {fen})", self.fen);
            assert!(self.position_id.is_none() || self.position_id == Some(*position_id),
                "{context}: a history-free update changed the position ID");
        }
        self.position_id = Some(*position_id);
        self.fen = fen.clone();
        assert_eq!(self.positions.last(), Some(fen), "{context}: the last history entry must be the board");
    }
}

/// Every view of the game agrees with an independent replay of `moves`.
fn check(session: &GameSession, client: &ClientModel, message: &BackendMessage,
         variant: &str, fen: &str, moves: &[String], context: &str) {
    let chess960 = variant == "chess960";
    let replay = replay_uci_game(fen, &moves.join(" ")).unwrap();
    let replay_fen = Fen::from_position(&replay.position, EnPassantMode::Legal).to_string();
    assert_eq!(Fen::from_position(&session.position, EnPassantMode::Legal).to_string(), replay_fen,
        "{context}: session board");
    assert_eq!(session.move_history, replay.move_history, "{context}: session SAN");
    assert_eq!(session.position_history, replay.position_history, "{context}: session positions");
    assert_eq!(session.capture_history, replay.capture_history, "{context}: session captures");
    assert_eq!(session.captured_by_white, replay.captured_by_white, "{context}: white captures");
    assert_eq!(session.captured_by_black, replay.captured_by_black, "{context}: black captures");
    assert_eq!(client.moves, replay.move_history, "{context}: client SAN");
    assert_eq!(client.positions, replay.position_history, "{context}: client positions");
    if let Some(captures) = &client.captures {
        assert_eq!(*captures, replay.capture_history, "{context}: client captures");
    }

    let BackendMessage::BoardState { fen: board_fen, turn, legal_moves: legal, last_move, outcome,
        captured_by_white, captured_by_black, in_check, .. } = message else { unreachable!() };
    assert_eq!(*board_fen, replay_fen, "{context}: message board");
    assert_eq!(turn, replay.position.turn().fold_wb("white", "black"), "{context}: turn");
    assert_eq!(*in_check, replay.position.is_check(), "{context}: check flag");
    assert_eq!(captured_by_white.as_ref(), replay.captured_by_white.as_slice(), "{context}: white totals");
    assert_eq!(captured_by_black.as_ref(), replay.captured_by_black.as_slice(), "{context}: black totals");
    if session.state.status == "started" && !session.awaiting_final_position {
        let expected = variant_legal_moves(&replay.position, chess960);
        assert_eq!(legal.as_ref(), expected.as_slice(), "{context}: legal moves");
        assert!(outcome.is_none(), "{context}: an active game has no outcome");
    } else {
        assert!(legal.is_empty(), "{context}: a finished game offers no moves");
    }
    if session.state.is_terminal() {
        assert!(outcome.is_some(), "{context}: a finished game has an outcome");
    }
    check_offers(session, message, context);
    // The highlight names the squares the last move left and reached.
    let start = starting_position(fen).unwrap();
    let mut position = start;
    let mut expected_last = None;
    for uci in moves {
        let m = resolve_uci_move(&position, uci).unwrap();
        let highlighted = session_uci(m, chess960).to_string();
        expected_last = Some((highlighted[0..2].to_owned(), highlighted[2..4].to_owned()));
        position.play_unchecked(m);
    }
    assert_eq!(last_move.as_deref(), expected_last.as_ref(), "{context}: last-move highlight");
}

/// The offer buttons match what validate_offer accepts and what Lichess allows.
fn check_offers(session: &GameSession, message: &BackendMessage, context: &str) {
    let BackendMessage::BoardState { position_id, can_offer_draw, can_offer_takeback, draw_offered_by_you,
        draw_offered_by_opponent, takeback_offered_by_you, takeback_offered_by_opponent, can_abort, .. } = message
        else { unreachable!() };
    let active = session.state.status == "started" && !session.awaiting_final_position;
    let plies = session.move_history.len();
    // Draws count lila's absolute ply, from the start position's move number,
    // and need a game no longer abortable (Game.drawable): a mandatory one, or
    // one both players have moved in.
    if !active || session.start_ply + plies < 2 || plies < 2 && !session.is_tournament && session.paired_event.is_none() {
        assert!(!can_offer_draw, "{context}: no draw before ply 2, while abortable, or after the end");
    }
    if !active || plies < 2 && !session.opponent_is_ai {
        assert!(!can_offer_takeback, "{context}: no takeback before both have moved or after the end");
    }
    if session.opponent_is_ai {
        assert!(!can_offer_draw, "{context}: Lichess ignores draw offers to Stockfish");
        // Lichess takes your move back against Stockfish without asking
        // anyone: one ply on its turn, two on yours.
        let ai_to_move = session.position.turn().fold_wb("white", "black") != session.your_color;
        let expected = active && plies >= if ai_to_move { 1 } else { 2 } && !session.is_tournament;
        assert_eq!(*can_offer_takeback, expected, "{context}: takeback against Stockfish");
    }
    if session.rated && !session.opponent_is_ai {
        assert!(!can_offer_takeback, "{context}: rated games against people offer no takeback");
    }
    assert!(!(*can_abort && session.state.moves.split_whitespace().count() >= 2), "{context}: abort ends at ply two");
    for (action, can_offer, by_you, by_opponent) in [
        (GameAction::Draw, *can_offer_draw, *draw_offered_by_you, *draw_offered_by_opponent),
        (GameAction::Takeback, *can_offer_takeback, *takeback_offered_by_you, *takeback_offered_by_opponent),
    ] {
        assert!(!(can_offer && (by_you || by_opponent)), "{context}: {action:?} cannot be offered while one stands");
        if !session.game_stream_connected {
            continue;
        }
        let request = |intent, accept| OfferRequest {
            request_id: Some(1), accept, offer_intent: Some(intent), expected_position_id: Some(*position_id),
        };
        assert_eq!(session.validate_offer(action, request(OfferIntent::Offer, true)).is_ok(), can_offer,
            "{context}: {action:?} offer button and validation agree");
        assert_eq!(session.validate_offer(action, request(OfferIntent::Accept, true)).is_ok(), by_opponent,
            "{context}: {action:?} accept button and validation agree");
    }
}

fn final_status(position: &Chess, rng: &mut Rng) -> (&'static str, GameWinner) {
    if position.is_checkmate() {
        ("mate", GameWinner::Color(position.turn().other()))
    } else if position.is_stalemate() {
        ("stalemate", GameWinner::Missing)
    } else if position.is_insufficient_material() {
        ("draw", GameWinner::Missing)
    } else {
        match rng.below(4) {
            0 => ("resign", GameWinner::Color(position.turn().other())),
            1 => ("outoftime", GameWinner::Color(position.turn())),
            2 => ("draw", GameWinner::Missing),
            _ => ("timeout", GameWinner::Color(position.turn().other())),
        }
    }
}

fn run_case(seed: u64) {
    let mut rng = Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let (variant, fen) = START_POSITIONS[rng.below(START_POSITIONS.len())];
    let my_color = if rng.chance(50) { Color::White } else { Color::Black };
    let max_plies = 20 + rng.below(140);
    let line = random_line(&mut rng, variant, fen, max_plies);
    let join_ply = if rng.chance(40) { rng.below(line.len() + 1) } else { 0 };
    let computer = rng.chance(25);
    let rated = !computer && rng.chance(30);
    let full_json = |variant: &str, fen: &str, moves: &[String], my_color, status: &str, rated| {
        full_json_against(variant, fen, moves, my_color, status, rated, computer)
    };

    let full = full_json(variant, fen, &line[..join_ply], my_color, "started", rated);
    let (mut session, message) = GameSession::from_game_full(&full, "me")
        .unwrap_or_else(|error| panic!("seed {seed}: gameFull failed: {error}"));
    let mut client = ClientModel::default();
    let context = format!("seed {seed} ({variant} {fen}) join {join_ply}");
    client.apply(&message, &context);
    check(&session, &client, &message, variant, fen, &line[..join_ply], &context);

    let mut ply = join_ply;
    let mut tick = 0;
    let mut takebacks = 0;
    while ply < line.len() {
        tick += 1;
        let context = format!("seed {seed} ({variant} {fen}) ply {ply} tick {tick}");
        let my_turn = session.position.turn() == my_color;
        let roll = rng.below(100);
        let mut delivered: Vec<BackendMessage> = Vec::new();
        if roll < 8 {
            // A clock-only frame repeats the move list, sometimes with offers.
            let mut state = state_for(&line[..ply], "started", GameWinner::Missing, tick);
            if !computer && ply >= 2 {
                state.wdraw = rng.chance(30);
                state.bdraw = !state.wdraw && rng.chance(30);
                state.wtakeback = !rated && rng.chance(20);
                state.btakeback = !rated && !state.wtakeback && rng.chance(20);
            }
            if let Some(message) = session.apply_stream_update(state).unwrap() {
                delivered.push(message);
            }
        } else if roll < 14 && ply >= 2 && takebacks < 4 {
            // Takeback of one or two plies, then the line is replayed.
            takebacks += 1;
            ply -= 1 + rng.below(2);
            let state = state_for(&line[..ply], "started", GameWinner::Missing, tick);
            delivered.push(session.apply_stream_update(state).unwrap().expect("a takeback changes the board"));
        } else if roll < 20 {
            // The stream drops and the app reattaches from a new gameFull.
            session.mark_stream_disconnected();
            delivered.push(session.board_update());
            let full = full_json(variant, fen, &line[..ply], my_color, "started", rated);
            let (mut next, mut message) = GameSession::from_game_full(&full, "me").unwrap();
            next.inherit_pending_requests(&mut session, &mut message);
            session = next;
            delivered.push(message);
        } else if my_turn && roll < 60 {
            // The player moves: the frontend sends a legal move, the POST
            // succeeds, then the stream echoes it (sometimes after a stale frame).
            let position = session.position.clone();
            let chosen = resolve_uci_move(&position, &line[ply]).unwrap();
            let sent = variant_uci(chosen, variant == "chess960").to_string();
            let (from, to, promotion) = (&sent[0..2], &sent[2..4], sent.get(4..5));
            let uci = session.try_move(from, to, promotion)
                .unwrap_or_else(|error| panic!("{context}: legal move {sent} refused: {error}"));
            let (preview, _cancel) = session.begin_move(&uci, Some(tick as u32)).unwrap();
            assert!(matches!(preview, BackendMessage::MovePreview { .. }));
            let expected = session.state.moves.clone();
            let predicted = session.apply_accepted_move(&expected, &uci).unwrap()
                .unwrap_or_else(|| panic!("{context}: accepted move {uci} produced no board"));
            let BackendMessage::BoardState { resolved_move_request_id, position_id: predicted_id, .. } = &predicted
                else { unreachable!() };
            assert_eq!(*resolved_move_request_id, Some(tick as u32), "{context}: prediction resolves the move");
            let predicted_id = *predicted_id;
            delivered.push(predicted);
            ply += 1;
            if rng.chance(30) {
                let stale = state_for(&line[..ply - 1], "started", GameWinner::Missing, tick);
                assert!(session.apply_stream_update(stale).unwrap().is_none(),
                    "{context}: a frame from before the prediction is ignored");
            }
            let echo = state_for(&line[..ply], "started", GameWinner::Missing, tick);
            if let Some(message) = session.apply_stream_update(echo).unwrap() {
                let BackendMessage::BoardState { position_id, .. } = &message else { unreachable!() };
                assert_eq!(*position_id, predicted_id,
                    "{context}: the echo of a predicted move keeps its position ID");
                delivered.push(message);
            }
        } else {
            // lila's stream queue drops its oldest lines when it backs up
            // (Source.queue(32, dropHead)): a frame can be two or three plies on.
            let jump = if rng.chance(12) { 2 + rng.below(2) } else { 1 };
            ply = (ply + jump).min(line.len());
            let mut state = state_for(&line[..ply], "started", GameWinner::Missing, tick);
            // A move frame keeps the flags that stood (lila Game.applyMove).
            if !computer && ply >= 2 && rng.chance(15) {
                state.wdraw = rng.chance(50);
                state.bdraw = !state.wdraw;
                state.wtakeback = !rated && rng.chance(30);
                state.btakeback = !rated && !state.wtakeback && rng.chance(30);
            }
            delivered.push(session.apply_stream_update(state).unwrap().expect("a move changes the board"));
        }
        for message in &delivered {
            client.apply(message, &context);
        }
        if let Some(message) = delivered.last() {
            check(&session, &client, message, variant, fen, &line[..ply], &context);
        }
    }

    // The game ends on the last position.
    let context = format!("seed {seed} ({variant} {fen}) final");
    let position = replay_uci_game(fen, &line.join(" ")).unwrap().position;
    let (status, winner) = final_status(&position, &mut rng);
    let state = state_for(&line, status, winner, tick + 1);
    let message = session.apply_stream_update(state).unwrap().expect("the final frame is delivered");
    client.apply(&message, &context);
    check(&session, &client, &message, variant, fen, &line, &context);
    let BackendMessage::BoardState { outcome: Some(result), .. } = &message else {
        panic!("{context}: the final board carries an outcome")
    };
    if status == "mate" {
        assert_eq!(result.reason, "Checkmate", "{context}");
    }
    if status == "stalemate" {
        assert_eq!(result.reason, "Stalemate", "{context}");
    }
    // Review replays the archive's SAN from its own spelling of the start and
    // must reach the same line hash the finished board announced.
    let BackendMessage::BoardState { terminal_line_hash: Some(board_hash), .. } = &message else {
        panic!("{context}: the final board carries a line hash")
    };
    let archive_fen = (fen != "startpos" || starts_from_own_position(variant)).then_some(fen);
    for spelling in archive_fen.into_iter().flat_map(alternate_spellings).map(Some).chain(
        archive_fen.is_none().then_some(None))
    {
        let replay = crate::game::replay::replay_export(Some(variant), spelling.as_deref(), &client.moves)
            .unwrap_or_else(|error| panic!("{context}: review rejects the finished line from {spelling:?}: {error:#}"));
        assert_eq!(replay.fens, session.position_history, "{context}: review positions from {spelling:?}");
        assert_eq!(&*crate::game::replay::review_line_hash(&replay.fens[0], &replay.moves), &**board_hash,
            "{context}: review line hash from {spelling:?}");
    }
    // A reconnect after the finish still shows the same finished line.
    let full = full_json(variant, fen, &line, my_color, status, rated);
    let (_, message) = GameSession::from_game_full(&full, "me").unwrap();
    let mut fresh = ClientModel::default();
    fresh.apply(&message, &context);
    assert_eq!(fresh.moves, client.moves, "{context}: a finished reload shows the same moves");
}

/// The FEN as written, plus the other common spelling of its castling rights
/// (X-FEN `KQkq` and Shredder file letters), as an export may use either.
fn alternate_spellings(fen: &str) -> Vec<String> {
    let mut spellings = vec![fen.to_owned()];
    if fen == "startpos" {
        return spellings;
    }
    let position = starting_position(fen).unwrap();
    let normalized = Fen::from_position(&position, EnPassantMode::Legal).to_string();
    if !spellings.contains(&normalized) {
        spellings.push(normalized);
    }
    let parts: Vec<&str> = fen.split(' ').collect();
    if parts.len() >= 3 && parts[2] != "-" {
        let castling = parts[2];
        let swapped: String = if castling.chars().all(|c| "KQkq".contains(c)) {
            let board = position.board();
            castling.chars().map(|c| {
                let color = if c.is_ascii_uppercase() { Color::White } else { Color::Black };
                let king = board.king_of(color).unwrap();
                let rooks = board.by_color(color) & board.rooks() & shakmaty::Bitboard::from_rank(king.rank());
                let rook = if c.eq_ignore_ascii_case(&'k') {
                    rooks.into_iter().filter(|r| r.file() > king.file()).max_by_key(|r| r.file())
                } else {
                    rooks.into_iter().filter(|r| r.file() < king.file()).min_by_key(|r| r.file())
                };
                let letter = rook.map_or(c, |r| r.file().char());
                if color == Color::White { letter.to_ascii_uppercase() } else { letter }
            }).collect()
        } else {
            castling.chars().map(|c| {
                let color = if c.is_ascii_uppercase() { Color::White } else { Color::Black };
                let king = position.board().king_of(color).unwrap();
                let file = shakmaty::File::from_char(c.to_ascii_lowercase()).unwrap();
                let letter = if file > king.file() { 'k' } else { 'q' };
                if color == Color::White { letter.to_ascii_uppercase() } else { letter }
            }).collect()
        };
        let mut rewritten = parts.clone();
        rewritten[2] = &swapped;
        let rewritten = rewritten.join(" ");
        if !spellings.contains(&rewritten) {
            spellings.push(rewritten);
        }
    }
    spellings
}

#[test]
fn random_streams_keep_the_session_and_client_in_step() {
    let number = |name: &str, default: u64| std::env::var(name).ok().and_then(|n| n.parse().ok()).unwrap_or(default);
    // SCENARIO_FROM starts later, so a long run tries seeds the default never does.
    let (first, cases) = (number("SCENARIO_FROM", 1), number("SCENARIO_CASES", 120));
    for seed in first..first.saturating_add(cases) {
        run_case(seed);
    }
}

#[test]
fn every_start_position_is_accepted() {
    for (variant, fen) in START_POSITIONS {
        let position = starting_position(fen).unwrap();
        assert!(!position.legal_moves().is_empty(), "{fen}");
        // Chess960 castling rights survive the round trip through FEN.
        if fen.contains("GB") || fen.contains("GA") {
            assert!(position.legal_moves().iter().any(|m| m.is_castle()) || position.castles().any(),
                "{fen}: castling rights survive");
            let parsed: Fen = fen.parse().unwrap();
            assert_eq!(CastlingMode::detect(parsed.as_setup()), CastlingMode::Chess960);
        }
        let full = full_json(variant, fen, &[], Color::White, "started", false);
        GameSession::from_game_full(&full, "me").unwrap();
    }
}

/// Timing probe for the per-frame cost on long games; run with
/// `cargo test --release --lib scenarios::frame_cost -- --ignored --nocapture`.
#[test]
#[ignore]
fn frame_cost() {
    let mut rng = Rng(7);
    let mut line = Vec::new();
    while line.len() < 300 {
        line = random_line(&mut rng, "standard", "startpos", 300);
    }
    let full = full_json("standard", "startpos", &[], Color::White, "started", false);
    let (mut session, _) = GameSession::from_game_full(&full, "me").unwrap();
    let started = std::time::Instant::now();
    let mut bytes = 0;
    for ply in 1..=line.len() {
        let message = session.apply_stream_update(state_for(&line[..ply], "started", GameWinner::Missing, 1))
            .unwrap().unwrap();
        bytes += serde_json::to_vec(&message).unwrap().len();
    }
    let per_append = started.elapsed() / line.len() as u32;
    let started = std::time::Instant::now();
    for _ in 0..50 {
        session.apply_stream_update(state_for(&line[..line.len() - 2], "started", GameWinner::Missing, 1)).unwrap();
        let message = session.board_state();
        bytes += serde_json::to_vec(&message).unwrap().len();
        session.apply_stream_update(state_for(&line, "started", GameWinner::Missing, 1)).unwrap();
    }
    let per_rebuild = started.elapsed() / 100;
    let full_size = serde_json::to_vec(&session.board_state()).unwrap().len();
    println!("append+serialize {per_append:?}/frame, rebuild {per_rebuild:?}, full snapshot {full_size} bytes, total {bytes}");
}

/// Real games replayed as the Board API would stream them. Point
/// `REAL_GAMES` at an NDJSON export (`/api/tournament/{id}/games?moves=true&
/// clocks=true`, say): each standard or From Position game is fed move by move with its real
/// clocks, then its real end, and the session, the frontend model and Review
/// must agree with it throughout. A correspondence game, which exports no
/// clocks, streams its full days to move at every ply, and an unlimited one
/// (no days either) lila's Int.MaxValue (BotJsonView.millisOf).
#[test]
#[ignore]
fn real_games_replay_as_lichess_streamed_them() {
    let Ok(path) = std::env::var("REAL_GAMES") else { return };
    let mut reasons = std::collections::BTreeMap::<String, usize>::new();
    let mut played = 0;
    let mut refused = Vec::new();
    for line in std::fs::read_to_string(&path).unwrap().lines().filter(|line| !line.trim().is_empty()) {
        let game: serde_json::Value = serde_json::from_str(line).unwrap();
        let variant = game["variant"].as_str().unwrap_or("").to_owned();
        let days = game["daysPerTurn"].as_u64().filter(|_| game["clock"].is_null());
        let clocked = !game["clock"].is_null();
        if !supports_variant(&variant) {
            continue;
        }
        let fen = game["initialFen"].as_str().unwrap_or("startpos").to_owned();
        let id = game["id"].as_str().unwrap().to_owned();
        let status = game["status"].as_str().unwrap().to_owned();
        // A game still being played has no end to check.
        if matches!(status.as_str(), "created" | "started") {
            continue;
        }
        let winner = match game["winner"].as_str() {
            Some("white") => GameWinner::Color(Color::White),
            Some("black") => GameWinner::Color(Color::Black),
            _ => GameWinner::Missing,
        };
        // Lichess has accepted set positions past its own limits (33 bishops);
        // the board refuses those starts, as the router scenario shows.
        let Ok(mut position) = starting_position(&fen) else {
            refused.push(id);
            continue;
        };
        // SAN from the export, as the stream's UCI.
        let mut uci = Vec::new();
        for san in game["moves"].as_str().unwrap_or("").split_whitespace() {
            let chosen = san.parse::<shakmaty::san::San>().unwrap().to_move(&position)
                .unwrap_or_else(|error| panic!("{id}: {san}: {error}"));
            uci.push(wire_uci(&variant, chosen));
            position.play_unchecked(chosen);
        }
        let (initial, increment) = match days {
            _ if clocked => (game["clock"]["initial"].as_u64().unwrap() * 1000, game["clock"]["increment"].as_u64().unwrap() * 1000),
            Some(days) => (days * 86_400_000, 0),
            None => (i32::MAX as u64, 0),
        };
        let clocks: Vec<u64> = game["clocks"].as_array().map(|clocks| clocks.iter()
            .map(|centis| centis.as_u64().unwrap() * 10).collect()).unwrap_or_default();
        // The export lists each mover's clock after their move, ply by ply.
        let first_mover = starting_position(&fen).unwrap().turn();
        let clock_after = |plies: usize, color: Color| {
            (0..plies).rev().find(|ply| (ply % 2 == 0) == (color == first_mover))
                .and_then(|ply| clocks.get(ply).copied()).unwrap_or(initial)
        };
        let frame = |plies: usize, status: &str, winner: GameWinner| GameState {
            moves: uci[..plies].join(" "),
            wtime: clock_after(plies, Color::White),
            btime: clock_after(plies, Color::Black),
            winc: increment,
            binc: increment,
            status: status.into(),
            winner,
            wdraw: false,
            bdraw: false,
            wtakeback: false,
            btakeback: false,
            expiration: None,
        };
        let player = |color: &str| {
            let side = &game["players"][color];
            serde_json::json!({"id": side["user"]["id"], "name": side["user"]["name"], "rating": side["rating"]})
        };
        let me = game["players"]["white"]["user"]["id"].as_str().unwrap_or("me").to_owned();
        let full: GameFull = serde_json::from_value(serde_json::json!({
            "type": "gameFull", "id": id, "variant": {"key": variant, "name": variant},
            "speed": game["speed"], "rated": game["rated"], "initialFen": fen,
            "clock": clocked.then(|| serde_json::json!({"initial": initial, "increment": increment})),
            "daysPerTurn": days,
            "white": player("white"), "black": player("black"),
            "state": {"type": "gameState", "moves": "", "wtime": initial, "btime": initial,
                      "winc": increment, "binc": increment, "status": "started"},
        })).unwrap();
        let (mut session, message) = GameSession::from_game_full(&full, &me)
            .unwrap_or_else(|error| panic!("{id}: gameFull failed: {error}"));
        let mut client = ClientModel::default();
        client.apply(&message, &id);
        for ply in 1..=uci.len() {
            let context = format!("{id} ply {ply}");
            let sent = frame(ply, "started", GameWinner::Missing);
            let (wtime, btime) = (sent.wtime, sent.btime);
            let message = session.apply_stream_update(sent).unwrap()
                .unwrap_or_else(|| panic!("{context}: a move changes the board"));
            let BackendMessage::BoardState { white_time_ms, black_time_ms, .. } = &message else { unreachable!() };
            assert_eq!((*white_time_ms, *black_time_ms), (wtime, btime), "{context}: the clocks Lichess sent");
            client.apply(&message, &context);
            check(&session, &client, &message, &variant, &fen, &uci[..ply], &context);
        }
        let context = format!("{id} final {status}");
        let message = session.apply_stream_update(frame(uci.len(), &status, winner)).unwrap()
            .unwrap_or_else(|| panic!("{context}: the final frame is delivered"));
        client.apply(&message, &context);
        check(&session, &client, &message, &variant, &fen, &uci, &context);
        let BackendMessage::BoardState { outcome: Some(result), terminal_line_hash, .. } = &message else {
            panic!("{context}: the final board carries an outcome")
        };
        let expected_result = match winner {
            GameWinner::Color(color) => color.fold_wb("white", "black"),
            _ if status == "aborted" => "aborted",
            _ => "draw",
        };
        assert_eq!(result.result, expected_result, "{context}");
        let loser = match winner {
            GameWinner::Color(color) => (!color).fold_wb("White", "Black"),
            _ => "",
        };
        match status.as_str() {
            "mate" => assert_eq!(result.reason, "Checkmate", "{context}"),
            "resign" => assert_eq!(result.reason, format!("{loser} resigned"), "{context}"),
            "outoftime" if !loser.is_empty() => assert_eq!(result.reason, format!("{loser} ran out of time"), "{context}"),
            "timeout" if !loser.is_empty() => assert_eq!(result.reason, format!("{loser} left the game"), "{context}"),
            "noStart" => assert_eq!(result.reason, format!("{loser} didn't move"), "{context}"),
            "stalemate" => assert_eq!(result.reason, "Stalemate", "{context}"),
            _ => {}
        }
        *reasons.entry(format!("{variant} {status}: {}", result.reason)).or_default() += 1;
        // History's row, with the final position and the moves, ends the same
        // way, short of an agreement, which the export does not name.
        let mut row = game.clone();
        row["lastFen"] = Fen::from_position(&session.position, EnPassantMode::Legal).to_string().into();
        let row: crate::lichess::models::HistoryGame = serde_json::from_value(row).unwrap();
        let (_, termination) = row.history_outcome(Some(Color::White));
        let agreed = result.reason == "Draw by agreement";
        assert_eq!(termination, if agreed { "Draw" } else { result.reason.as_str() }, "{context}: History's row");
        // Review of the export reaches the line the finished board announced.
        let archive_fen = starts_from_own_position(&variant).then_some(fen.as_str());
        let replay = crate::game::replay::replay_export(Some(&variant), archive_fen, &client.moves)
            .unwrap_or_else(|error| panic!("{context}: review rejects the line: {error:#}"));
        assert_eq!(replay.fens, session.position_history, "{context}");
        if let Some(hash) = terminal_line_hash {
            assert_eq!(&*crate::game::replay::review_line_hash(&replay.fens[0], &replay.moves), &**hash, "{context}");
        }
        played += 1;
    }
    eprintln!("{played} real games replayed, {} starts refused: {refused:?}", refused.len());
    for (reason, count) in reasons {
        eprintln!("{count:5}  {reason}");
    }
}

/// Every field of a real export, gameFull and gameState, replaced in turn by
/// a value of another shape or out of range: whatever parses must neither
/// panic the session, History nor Review. Point `REAL_GAMES` at an export
/// as for the replay above; `MANGLE_GAMES` caps the games (300 by default).
#[test]
#[ignore]
fn real_games_survive_mangled_fields() {
    use serde_json::{json, Value};
    let Ok(path) = std::env::var("REAL_GAMES") else { return };
    let limit = std::env::var("MANGLE_GAMES").ok().and_then(|limit| limit.parse().ok()).unwrap_or(300);
    let odd = [
        json!(null), json!(-1), json!(0), json!(i64::MAX), json!(u64::MAX), json!(1e300), json!(""), json!("zz"),
        json!("e2e4 e2e4 e9e9"), json!("8/8/8/8/8/8/8/8 w - - 0 1"), json!([]), json!({}), json!(true),
    ];
    fn leaves(value: &Value, path: &mut Vec<String>, out: &mut Vec<Vec<String>>) {
        if let Value::Object(map) = value {
            for (key, child) in map {
                path.push(key.clone());
                out.push(path.clone());
                leaves(child, path, out);
                path.pop();
            }
        }
    }
    fn with(value: &Value, path: &[String], replacement: &Value) -> Value {
        let mut value = value.clone();
        let mut slot = &mut value;
        for key in path {
            slot = &mut slot[key.as_str()];
        }
        *slot = replacement.clone();
        value
    }
    let paths_of = |value: &Value| {
        let mut out = Vec::new();
        leaves(value, &mut Vec::new(), &mut out);
        out
    };
    let mut panics = Vec::<String>::new();
    let mut tried = 0usize;
    let mut probe = |what: String, run: &mut dyn FnMut()| {
        tried += 1;
        if std::panic::catch_unwind(std::panic::AssertUnwindSafe(run)).is_err() {
            panics.push(what);
        }
    };
    let quiet = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    for line in std::fs::read_to_string(&path).unwrap().lines().filter(|line| !line.trim().is_empty()).take(limit) {
        let game: Value = serde_json::from_str(line).unwrap();
        let id = game["id"].as_str().unwrap_or("?").to_owned();
        // History's row and Review's replay of the export.
        for path in paths_of(&game) {
            for value in &odd {
                let row = with(&game, &path, value);
                probe(format!("{id} history {path:?} = {value}"), &mut || {
                    if let Ok(row) = serde_json::from_value::<crate::lichess::models::HistoryGame>(row.clone()) {
                        let _ = row.history_outcome(Some(Color::White));
                    }
                    let moves: Vec<&str> = row["moves"].as_str().unwrap_or("").split_whitespace().collect();
                    let _ = crate::game::replay::replay_export(row["variant"].as_str(), row["initialFen"].as_str(), &moves);
                });
            }
        }
        // The stream: the game's start, then its moves one frame each.
        let fen = game["initialFen"].as_str().unwrap_or("startpos").to_owned();
        let variant = game["variant"].as_str().unwrap_or("standard").to_owned();
        let Ok(mut position) = starting_position(&fen) else { continue };
        let mut uci = Vec::new();
        for san in game["moves"].as_str().unwrap_or("").split_whitespace() {
            let Ok(chosen) = san.parse::<shakmaty::san::San>().map_err(|_| ()).and_then(|san| san.to_move(&position).map_err(|_| ())) else { break };
            uci.push(wire_uci(&variant, chosen));
            position.play_unchecked(chosen);
        }
        let frame = |plies: usize| json!({
            "type": "gameState", "moves": uci[..plies].join(" "), "wtime": 60_000, "btime": 60_000,
            "winc": 0, "binc": 0, "status": "started",
        });
        let full = json!({
            "type": "gameFull", "id": id, "variant": {"key": variant, "name": variant}, "speed": game["speed"],
            "rated": game["rated"], "initialFen": fen, "clock": game["clock"], "daysPerTurn": game["daysPerTurn"],
            "white": {"id": "me", "name": "Me", "rating": 1500}, "black": {"id": "opp", "name": "Opp", "rating": 1500},
            "state": frame(0),
        });
        let play = |full: Value, frames: Vec<Value>| {
            let Ok(full) = serde_json::from_value::<GameFull>(full) else { return };
            let Ok((mut session, _)) = GameSession::from_game_full(&full, "me") else { return };
            for frame in frames {
                if let Ok(state) = serde_json::from_value::<GameState>(frame) {
                    let _ = session.apply_stream_update(state);
                    let _ = session.board_state();
                }
            }
        };
        let frames: Vec<Value> = (1..=uci.len()).map(frame).collect();
        for path in paths_of(&full) {
            for value in &odd {
                let mangled = with(&full, &path, value);
                probe(format!("{id} gameFull {path:?} = {value}"), &mut || play(mangled.clone(), frames.clone()));
            }
        }
        // One mid-game frame mangled, then the rest as sent.
        let middle = uci.len() / 2;
        for path in paths_of(&frame(middle)) {
            for value in &odd {
                let mut mangled = frames.clone();
                if let Some(slot) = mangled.get_mut(middle.saturating_sub(1)) {
                    *slot = with(slot, &path, value);
                }
                probe(format!("{id} gameState {path:?} = {value}"), &mut || play(full.clone(), mangled.clone()));
            }
        }
    }
    std::panic::set_hook(quiet);
    eprintln!("{tried} mangled inputs, {} panics", panics.len());
    for panic in panics.iter().take(20) {
        eprintln!("  {panic}");
    }
    assert!(panics.is_empty());
}
