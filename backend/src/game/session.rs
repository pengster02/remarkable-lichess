use crate::boot_clock;
use crate::game::outcome::{final_position_reason, is_threefold, outcome};
use crate::game::rules::{
    advance_uci_game, apply_uci_move, captured_piece_code, is_chess960_start, replay_uci_game_from_position,
    resolve_uci_move, starting_position, starts_from_own_position, supports_variant, variant_legal_moves,
};
use crate::lichess::client::CORRESPONDENCE_DAYS;
use crate::lichess::models::{GameFull, GameState, ParticipantPerspective};
use crate::protocol::{
    BackendMessage, CaptureHistoryUpdate, GameAction, GameActionRequest, GameOutcome, HistoryCapture,
    LegalMove, OfferIntent, OfferRequest, OpponentDeparture, PairedEvent, PendingGameActionView, PlayerIdentity, PlayerStatusSummary,
    PositionId, RematchTerms,
};
use shakmaty::{uci::UciMove, Chess, Color, Move, Position, Square};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};
use tokio::sync::oneshot;

struct PendingMove {
    request_id: Option<u32>,
    // Closing this channel cancels the HTTP wait. A flag leaves it running and an IPC cancel can arrive out of order.
    _cancel_on_drop: oneshot::Sender<()>,
}

struct PendingGameAction {
    request: GameActionRequest,
    accept: Option<bool>,
    // Keep the action through reconnects and drop it with the session. A detached POST can reply after teardown; a queue can replay duplicate gestures.
    _cancel_on_drop: oneshot::Sender<()>,
}

impl PendingGameAction {
    fn view(&self) -> Box<PendingGameActionView> {
        Box::new(PendingGameActionView { request: self.request, accept: self.accept })
    }
}

pub struct GameSession {
    pub game_id: String,
    pub position_id: PositionId,
    // A POST or cached resume can publish a board while its stream is down.
    // Treating any board as recovery, or sending an independent recovery event,
    // could leave the UI showing a connection that the snapshot did not have.
    game_stream_connected: bool,
    // The account can confirm a finish before the board delivers its moves.
    // A fabricated result would block later reconciliation, and UI state alone
    // cannot stop a queued POST or protect a resumed board.
    awaiting_final_position: bool,
    pub opponent_departure: Option<OpponentDeparture>,
    // When the departure notice now held came: a claim follows it at once.
    departure_noticed_at: Option<Instant>,
    prior_moves_before_prediction: Option<String>,
    // The opponent's draw offer and takeback proposal in frames dropped as
    // older than our predicted move: what that move's own frame may decline.
    offers_before_echo: (bool, bool),
    pending_move: Option<PendingMove>,
    pending_game_action: Option<PendingGameAction>,
    // A takeback offered or accepted, and answered, at this many plies:
    // Lichess answers before its round goes back (BotPlayer.setTakeback tells
    // the round and returns), so moves wait until a board shows it.
    takeback_sent: Option<(usize, Instant)>,
    // A takeback offer or acceptance in flight, at this many plies, and
    // whether a board has shown it since: the opponent's next move can clear
    // the offer before the answer arrives, as the tablet's board also counts.
    takeback_ask: Option<(usize, bool)>,
    // A move whose answer was lost (it may have been played) was rolled
    // back: moves wait until Lichess shows the board. True once the stream
    // has brought a line since (a keep-alive will do): Lichess streams a
    // move it played before anything later, so the stream that brought it
    // would have shown the move.
    move_unseen: Option<bool>,
    pub initial_fen: String,
    review_requires_initial_fen: bool,
    initial_in_check: bool,
    pub position: Chess,
    pub legal: Vec<LegalMove>,
    pub last_move: Option<(String, String)>,
    pub your_color: &'static str,
    your_color_unverified: bool,
    // SAN per move (e.g. "Nf3", "O-O", "Qxh4#"), in play order.
    pub move_history: Vec<String>,
    pub position_history: Vec<String>,
    capture_history: Vec<HistoryCapture>,
    pub captured_by_white: Vec<String>,
    pub captured_by_black: Vec<String>,
    // Fixed for the life of the game (unlike everything above) -- computed once
    // from gameFull, not re-derived on every gameState update.
    pub your_player: PlayerIdentity,
    pub opponent_player: PlayerIdentity,
    your_rating_diff: Option<i32>,
    // A session snapshot avoids refetching on resume and keeps status out of
    // frequent BoardState updates. None means the lookup has yet to succeed.
    pub player_statuses: Option<Box<[PlayerStatusSummary]>>,
    game_details: String,
    pub rated: bool,
    pub is_tournament: bool,
    pub berserked: bool,
    pub opponent_is_human: bool,
    // Lichess takes a move back against Stockfish at once, without asking
    // anyone's takeback preference (lila Takebacker: hasAi, opponent.isAi).
    opponent_is_ai: bool,
    pub state: GameState,
    // Each side's starting allotment in ms, from GameFull.clock.initial -- fixed
    // for the game's lifetime like opponent_player above, unlike
    // the live wtime/btime GameState carries every update. Needed (not just the
    // live remaining time) to compute a "low time" fraction of the *original*
    // allotment (e.g. lichess-org/mobile's own ~1/8-of-total clock warning) --
    // remaining time alone can't tell a 10s-left-out-of-600s game apart from a
    // 10s-left-out-of-30s one. None for the rare case a game has no clock at
    // all (correspondence/untimed) rather than assumed.
    pub initial_clock_ms: Option<u64>,
    // Days per move of a correspondence game, which has no main clock.
    correspondence_days: Option<u32>,
    // Fixed for the game, see board_speed.
    speed: &'static str,
    // From crate::boot_clock: a clock aged after the tablet slept counts the sleep.
    state_received_at: Instant,
    // `state.moves` lists castles from e1/e8 as e1g1. Lichess sends fromPosition
    // castles king-takes-rook, so frames are compared in its own encoding:
    // comparing the rewritten list would rebuild the board on every later frame.
    wire_moves: String,
    king_takes_rook_echo: bool,
    // Chess960 castles only king-takes-rook, from any squares (scalachess
    // Position.castle), so its board offers and keeps no king-two-squares form.
    chess960: bool,
    // scalachess starts the clock with the second ply and Rewind keeps it running.
    // `expiration` covers only lobby, arena, pool and Swiss games.
    clock_started: bool,
    // The draw flag a move has already declined. Lichess builds the move's frame
    // before declining and never streams the decline, so the flag would otherwise
    // outlive the offer until the next move.
    lapsed_draw_offer: Option<(String, Color)>,
    // The opponent's takeback proposal our move declined (lila
    // MovePlayer.postHumanOrBotPlay). The move's frame still carries it, and
    // an accept meanwhile would propose a takeback of ours (Takebacker.yes
    // with none standing); Lichess streams the decline in a frame of its own,
    // which ends this.
    lapsed_takeback_offer: Option<(String, Color)>,
    // The plies of your accepted offers, oldest first (lila GameDrawOffers):
    // Lichess ignores a new offer until 20 plies after your last one, and a
    // takeback forgets only the offers it removes.
    own_draw_offer_plies: Vec<usize>,
    // Kept across a rebuilt session, as Lichess keeps it for the game.
    pub takeback_declines: TakebackDeclines,
    // The account's own takeback preference (lila Pref.Takeback): 1 never,
    // 2 casual games only, 3 always; None until read, or if unreadable.
    pub takeback_preference: Option<u8>,
    // The challenge's own rules, which gameFull leaves out; kept from the
    // challenge the account was sent.
    pub rules: ChallengeRules,
    // An arena created without berserk (lila Tournament.noBerserk), once its
    // tournament is read. Lichess's Board API would still take a berserk
    // there (BotPlayer.berserk and TournamentApi.berserk check only the
    // clock), but its site offers none (tour.berserkable), so neither does
    // the tablet.
    pub berserk_refused: bool,
    // Lichess refused add-time for this sign-in's token (no challenge:write).
    pub give_time_refused: bool,
    // The start position's ply (lila Game.ply counts from the FEN's move
    // number), for rules that count plies that way.
    start_ply: usize,
    // The result card's terms, fixed from gameFull like opponent_player; the
    // mode and seek origin are filled in when the outcome is sent.
    rematch: Option<RematchTerms>,
    // gameFull has no source. The account's game list and gameStart do, so
    // the stream sets this when it builds the session.
    pub from_seek: bool,
    // An event pairing, known the same way (gameFull names only an arena's
    // tournamentId). Every kind is mandatory (Game.isMandatory): no abort,
    // takeback, extra time or rematch, and a Swiss allows no draw before ply 60.
    pub paired_event: Option<PairedEvent>,
}


// lila Game.swissPreventsDraw.
pub const MAX_INCREMENT_SECONDS: u32 = 180;
const SWISS_DRAW_MIN_PLIES: usize = 60;

// Pov.remainingSeconds rounds to whole seconds: a reading this far under the
// initial time is a running clock, not rounding.
const SILENT_CLOCK_START_MARGIN_MS: u64 = 2000;

// How long moves wait for an answered takeback to show before Lichess is
// taken to have dropped it, as it does an offer it cannot take, silently.
const TAKEBACK_ECHO_WAIT: Duration = Duration::from_millis(2500);

// scalachess Clock.moretimeable: a player at 2 hours gets no more.
const MORETIME_LIMIT_MS: u64 = 2 * 60 * 60 * 1000;

fn next_position_id() -> PositionId {
    // Keep the sequence across attachments. A per-session counter can be
    // reused on reattach, and a history hash repeats when a takeback restores it.
    static NEXT: AtomicU32 = AtomicU32::new(1);
    // The locked chess dependency already requires Rust 1.95. The older alias
    // is deprecated, and fetch_add would wrap at the end of the sequence.
    PositionId(NEXT.try_update(Ordering::Relaxed, Ordering::Relaxed, |id| id.checked_add(1))
        .expect("position ID exhausted"))
}

/// King-two-squares for a castle from the standard squares, as Lichess accepts
/// and highlights it outside Chess960. Any other castle only exists as
/// king-takes-rook; rewriting it would read as an ordinary king step.
fn session_uci(m: Move, chess960: bool) -> UciMove {
    match m {
        Move::Castle { king, rook } if !chess960 && matches!((king, rook),
            (Square::E1, Square::A1 | Square::H1) | (Square::E8, Square::A8 | Square::H8)) =>
            UciMove::from_standard(m),
        _ => UciMove::from_chess960(m),
    }
}

/// Rewrites a Board API move list into `session_uci` form.
fn session_uci_moves(mut position: Chess, moves: &str, chess960: bool) -> anyhow::Result<String> {
    let mut normalized = Vec::new();
    for uci in moves.split_whitespace() {
        let m = resolve_uci_move(&position, uci)?;
        normalized.push(session_uci(m, chess960).to_string());
        position.play_unchecked(m);
    }
    Ok(normalized.join(" "))
}

fn appended(moves: &str, uci: &str) -> String {
    if moves.trim().is_empty() { uci.to_owned() } else { format!("{} {uci}", moves.trim()) }
}

fn turn_name(pos: &Chess) -> String {
    use shakmaty::{Color, Position};
    match pos.turn() {
        Color::White => "white".to_string(),
        Color::Black => "black".to_string(),
    }
}

fn known_player_color(full: &GameFull, my_id: &str) -> Option<&'static str> {
    match ParticipantPerspective::from_ids(my_id, full.white.id.as_deref(), full.black.id.as_deref()) {
        ParticipantPerspective::Known(color) => Some(color.fold_wb("white", "black")),
        _ => None,
    }
}

/// The seat across the board from the chosen orientation.
fn opponent<'a>(full: &'a GameFull, your_color: &str) -> &'a crate::lichess::models::Player {
    if your_color == "black" { &full.white } else { &full.black }
}

fn you<'a>(full: &'a GameFull, your_color: &str) -> &'a crate::lichess::models::Player {
    if your_color == "black" { &full.black } else { &full.white }
}

// The same game again with the sides swapped, as lila's ChallengeMaker builds
// a rematch: clock or days, mode, From Position start. None where the account's
// side is a guess, for arena games (no rematch there), and where the API
// cannot carry the time control: unlimited games (no clock and no days, which
// the challenge API takes but New game's form, which a rematch fills, does
// not offer), and starting times lila's API forms refuse. A 15, 30, 45 or 90 s
// start goes as `limit_seconds` (lila ApiConfig.clockLimitSeconds,
// HookConfig.validateTime). The opponent is left out where lila refuses the
// increment (above 180 s), which no Lichess game has.
// lila's absolute ply of a start position: (fullmove - 1) × 2, plus one
// with Black to move. The standard start is ply 0.
fn start_ply(initial_fen: &str) -> usize {
    let mut fields = initial_fen.split_whitespace().skip(1);
    let black = fields.next() == Some("b");
    let fullmove = fields.nth(3).and_then(|field| field.parse::<usize>().ok()).unwrap_or(1).max(1);
    (fullmove - 1) * 2 + usize::from(black)
}

fn rematch_terms(full: &GameFull, known_color: Option<&'static str>) -> Option<RematchTerms> {
    let your_color = known_color?;
    if full.tournament_id.is_some() {
        return None;
    }
    let (minutes, limit_seconds, increment, days) = match (&full.clock, full.days_per_turn) {
        (Some(clock), _) if clock.initial % 60_000 == 0 && clock.increment % 1_000 == 0 => (
            Some(u32::try_from(clock.initial / 60_000).ok()?),
            None,
            Some(u32::try_from(clock.increment / 1_000).ok()?),
            None,
        ),
        // lila ApiConfig.clockLimitSeconds: the starting times under a
        // minute (and 90 s) its API challenges take besides whole minutes.
        (Some(clock), _) if [15_000, 30_000, 45_000, 90_000].contains(&clock.initial) && clock.increment % 1_000 == 0 => (
            None,
            Some(u32::try_from(clock.initial / 1_000).ok()?),
            Some(u32::try_from(clock.increment / 1_000).ok()?),
            None,
        ),
        (None, Some(days)) if CORRESPONDENCE_DAYS.contains(&days) => (None, None, None, Some(days)),
        _ => return None,
    };
    let opponent = opponent(full, your_color);
    let fen = (full.variant.key == "fromPosition" && full.initial_fen != "startpos").then(|| full.initial_fen.clone());
    // A Chess960 rematch repeats the start with the sides swapped, as
    // Lichess's own first one does (lila Rematcher); one Lichess would not
    // take as a Chess960 start is left for it to pick. So is the computer's:
    // lila starts a computer game from a sent position only in From Position
    // (Config.fenGame), and picks a Chess960 one itself.
    let chess960 = full.variant.key == "chess960";
    let chess960_start = chess960.then(|| full.initial_fen.clone())
        .filter(|fen| is_chess960_start(fen) && opponent.ai_level.is_none());
    // lila's API challenge forms take increments up to 180 s, as its lobby
    // does (SetupForm.api.clockMapping, HookConfig.validateIncrement).
    let challengeable = increment.is_none_or(|seconds| seconds <= MAX_INCREMENT_SECONDS);
    // Lichess's own capitalization reads better in the waiting panel; the
    // ID still names the account if the name is something else.
    let username = opponent.id.as_ref()
        .filter(|_| challengeable && opponent.ai_level.is_none())
        .map(|id| opponent.name.clone().filter(|name| name.eq_ignore_ascii_case(id)).unwrap_or_else(|| id.clone()));
    let mut terms = RematchTerms {
        username,
        level: opponent.ai_level.filter(|_| challengeable),
        minutes,
        limit_seconds,
        increment,
        days,
        rated: false,
        color: if your_color == "white" { "black" } else { "white" },
        fen: fen.or(chess960_start),
        variant: chess960.then_some("chess960"),
        new_opponent: false,
    };
    terms.rated = full.rated && terms.may_be_rated();
    Some(terms)
}

struct OfferState {
    by_you: bool,
    by_opponent: bool,
    can_offer: bool,
}

impl OfferState {
    fn new(by_you: bool, by_opponent: bool, eligible: bool) -> Self {
        Self { by_you, by_opponent, can_offer: eligible && !by_you && !by_opponent }
    }
}

struct GameOffers {
    draw: OfferState,
    takeback: OfferState,
    // Takebacks the account could propose but for a recent decline.
    takeback_wait: Option<Duration>,
}

/// The lila GameRules a challenge can set that change what the board offers.
/// noGiveTime does not: the Board API's add-time forces past it
/// (Round.apiAddTime). Nor does noClaimWin: Lichess then streams no departure
/// (Game.forceResignable gates the round's gone notices).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ChallengeRules {
    // Game.abortableByUser; and resign, which aborts in its place, is
    // refused too until both players have moved.
    pub no_abort: bool,
    // Rematcher.couldRematch.
    pub no_rematch: bool,
    // Game.rulePreventsDraw: no draw before ply 60.
    pub no_early_draw: bool,
}

impl ChallengeRules {
    pub fn from_keys<'a>(keys: impl IntoIterator<Item = &'a str>) -> Self {
        let mut rules = Self::default();
        for key in keys {
            match key {
                "noAbort" => rules.no_abort = true,
                "noRematch" => rules.no_rematch = true,
                "noEarlyDraw" => rules.no_early_draw = true,
                _ => {}
            }
        }
        rules
    }
}

/// The account's declined takebacks (lila TakebackState): after one, the
/// proposer waits min(n, 10)² × 10 s, and an accepted takeback starts both
/// sides afresh. Lichess counts a proposal cancelled, or moved over by the
/// opponent, as declined too, and answers 200 to a proposal it drops.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct TakebackDeclines {
    count: u32,
    last: Option<Instant>,
}

/// See `GameSession::memory`.
#[derive(Clone, Debug, PartialEq)]
pub struct GameMemory {
    pub game_id: String,
    start: String,
    clock_started: bool,
    own_draw_offer_plies: Vec<usize>,
    takeback_declines: TakebackDeclines,
    plies: usize,
    berserked: bool,
}

impl TakebackDeclines {
    fn decline(&mut self, at: Instant) {
        self.count += 1;
        self.last = Some(at);
    }

    fn wait(&self, now: Instant) -> Option<Duration> {
        let delay = Duration::from_secs(u64::from(self.count.min(10)).pow(2) * 10);
        self.last.map(|last| (last + delay).saturating_duration_since(now)).filter(|left| !left.is_zero())
    }
}

fn player_identity(player: &crate::lichess::models::Player) -> PlayerIdentity {
    PlayerIdentity {
        id: player.id.clone(),
        name: player.ai_level
            .map(|level| format!("Stockfish level {level}"))
            .or_else(|| player.name.clone()),
        title: player.title.clone(),
        rating: player.rating,
        provisional: player.provisional.unwrap_or(false),
        ai_level: player.ai_level,
    }
}

fn elapsed_whole_millis(since: Instant, now: Instant) -> u64 {
    let elapsed = now.saturating_duration_since(since).as_millis();
    u64::try_from(elapsed / 1000 * 1000).unwrap_or(u64::MAX)
}

// The speed the board scopes move confirmation by, as lila's submitMovePref
// does. Lichess's key names a game with neither a clock nor days per move
// correspondence too; lila tells it apart (Game.isUnlimited), and so does its
// Unlimited choice. A clocked game whose key is missing or unknown takes
// scalachess's Speed.byTime: the limit plus forty increments, in seconds.
fn board_speed(full: &GameFull) -> &'static str {
    let Some(clock) = &full.clock else {
        return if full.days_per_turn.is_some_and(|days| days > 0) { "correspondence" } else { "unlimited" };
    };
    match full.speed.as_deref() {
        Some("ultraBullet") => "ultraBullet",
        Some("bullet") => "bullet",
        Some("blitz") => "blitz",
        Some("rapid") => "rapid",
        Some("classical") => "classical",
        _ => match clock.initial / 1_000 + 40 * (clock.increment / 1_000) {
            0..=29 => "ultraBullet",
            30..=179 => "bullet",
            180..=479 => "blitz",
            480..=1_499 => "rapid",
            _ => "classical",
        },
    }
}

fn game_details(full: &GameFull) -> String {
    let speed = match full.speed.as_deref() {
        // lila files a game with neither clock nor days under correspondence;
        // lichess.org names it unlimited (∞).
        Some("correspondence") if full.clock.is_none() && full.days_per_turn.is_none() => "Unlimited",
        Some("ultraBullet") => "UltraBullet",
        Some("bullet") => "Bullet",
        Some("blitz") => "Blitz",
        Some("rapid") => "Rapid",
        Some("classical") => "Classical",
        Some("correspondence") => "Correspondence",
        _ => "Game",
    };
    let mut parts = vec![speed.to_owned()];
    if full.variant.key != "standard" {
        parts.push(full.variant.name.clone());
    }
    if let Some(clock) = &full.clock {
        let seconds = clock.initial / 1_000;
        // Lichess writes 90 seconds as 1.5 minutes.
        let initial = if seconds >= 60 && seconds % 60 == 0 {
            format!("{} min", seconds / 60)
        } else if seconds >= 60 && seconds % 60 == 30 {
            format!("{}.5 min", seconds / 60)
        } else {
            format!("{seconds} sec")
        };
        parts.push(format!("{initial} + {} sec/move", clock.increment / 1_000));
    } else if let Some(days) = full.days_per_turn {
        parts.push(if days == 1 { "1 day/move".to_owned() } else { format!("{days} days/move") });
    }
    parts.join(" • ")
}

// How a BoardState delivers move/position history. Full sends both arrays whole
// (game load, resume, reconnect, takeback); Append sends only the one new SAN and
// lets the frontend push it plus this message's fen; Unchanged (a clock/offer-only
// update where the move list didn't move) sends no history. See the wire shape on
// protocol::BackendMessage::BoardState.
enum HistoryDelivery<'a> {
    Full,
    Append { san: &'a str, previous_position_id: PositionId },
    Unchanged,
}

fn to_board_state(
    session: &GameSession,
    now: Instant,
    history: HistoryDelivery,
) -> BackendMessage {
    use shakmaty::Position;
    let state = &session.state;
    let (move_history, position_history, appended_move, previous_position_id, capture_update) = match history {
        HistoryDelivery::Full => (
            Some(session.move_history.clone().into_boxed_slice()),
            Some(session.position_history.clone().into_boxed_slice()),
            None,
            None,
            Some(CaptureHistoryUpdate::Full {
                capture_history: session.capture_history.clone().into_boxed_slice(),
            }),
        ),
        HistoryDelivery::Append { san, previous_position_id } => {
            let capture = session.capture_history.last()
                .filter(|capture| capture.ply == session.move_history.len())
                .map(|capture| CaptureHistoryUpdate::Append { appended_capture: capture.piece.clone() });
            (None, None, Some(Box::<str>::from(san)), Some(previous_position_id), capture)
        }
        HistoryDelivery::Unchanged => (None, None, None, None, None),
    };
    let move_count = state.moves.split_whitespace().count();
    let offers = session.game_offers(now);
    let elapsed_ms = elapsed_whole_millis(session.state_received_at, now);
    let awaiting_final_position = session.awaiting_final_position && !state.is_terminal();
    let active = state.status == "started" && !awaiting_final_position;
    let awaiting_start = state.awaiting_start() && !awaiting_final_position;
    // A Swiss game's clock starts when its first-move deadline passes, and
    // Lichess sends no frame for it (see swiss_clock_started_at_deadline).
    let exact_elapsed_ms = session.exact_elapsed_ms(now);
    let swiss_clock_ms = session.swiss_clock_started_at_deadline(exact_elapsed_ms).filter(|_| active);
    let main_clock_paused = awaiting_final_position || awaiting_start ||
        (active && swiss_clock_ms.is_none() && (state.expiration.is_some() || session.clock_waits_for_first_moves()));
    let mut white_time_ms = state.wtime;
    let mut black_time_ms = state.btime;
    if active && session.initial_clock_ms.is_some() && !main_clock_paused {
        let used_ms = swiss_clock_ms.unwrap_or(elapsed_ms);
        match session.position.turn() {
            shakmaty::Color::White => white_time_ms = white_time_ms.saturating_sub(used_ms),
            shakmaty::Color::Black => black_time_ms = black_time_ms.saturating_sub(used_ms),
        }
    }
    // A predicted move preserves the confirmed pause. Reusing its deadline
    // assigns it to the next turn, while clearing the pause starts time early.
    let first_move_time_ms = state.expiration.as_ref()
        .filter(|_| active && swiss_clock_ms.is_none() && session.prior_moves_before_prediction.is_none())
        .map(|expiration| expiration.millis_to_move
            .saturating_sub(expiration.idle_millis)
            .saturating_sub(elapsed_ms));
    // Lichess's add-time endpoint forces past the opponent's preference
    // (Round.apiAddTime), so rated games allow it too. It answers 200 but
    // gives nothing once the opponent has 2 hours (Clock.moretimeable), or in
    // correspondence before they have used an hour of their turn.
    // No frame marks the hour passing (keep-alives are not boards), so a
    // correspondence gift that is only waiting for it says how long.
    let gift_allowed = active && !session.is_mandatory() && session.opponent_is_human && !session.give_time_refused;
    // The wait counts exact milliseconds: the whole seconds the clocks show
    // would hold the gift up to a second past the wait the board named.
    let correspondence_gift = session.correspondence_gift(exact_elapsed_ms).filter(|_| gift_allowed);
    let can_give_time = gift_allowed
        && (session.initial_clock_ms.is_some() && session.opponent_clock_ms() < MORETIME_LIMIT_MS
            || correspondence_gift.is_some_and(|(_, wait_ms)| wait_ms == 0));
    let give_time_resets_days = correspondence_gift.map(|(days, _)| days);
    let give_time_available_in_ms = correspondence_gift.map(|(_, wait_ms)| wait_ms).filter(|&wait_ms| wait_ms > 0);
    let correspondence_time_ms =
        (active && session.correspondence_days.is_some() && session.prior_moves_before_prediction.is_none()).then(|| {
            let remaining = session.position.turn().fold_wb(state.wtime, state.btime);
            Box::new(remaining.saturating_sub(elapsed_ms))
        });
    BackendMessage::BoardState {
        game_id: session.game_id.clone(),
        rated: session.rated,
        variant: if session.chess960 {
            Some("chess960")
        } else {
            session.review_requires_initial_fen.then_some("fromPosition")
        },
        review_requires_initial_fen: session.review_requires_initial_fen.then_some(true),
        terminal_line_hash: state.is_terminal().then(|| {
            super::replay::review_line_hash(&session.position_history[0], &session.move_history).into_boxed_str()
        }),
        terminal_snapshot_available: false,
        position_id: session.position_id,
        game_stream_connected: session.game_stream_connected,
        from_game_stream: None,
        awaiting_final_position: awaiting_final_position.then_some(true),
        awaiting_game_start: awaiting_start.then_some(true),
        resolved_move_request_id: None,
        pending_game_action: session.pending_game_action.as_ref().filter(|_| active).map(PendingGameAction::view),
        opponent_departure: if active { session.claimable_departure().map(Box::new) } else { None },
        fen: shakmaty::fen::Fen::from_position(&session.position, shakmaty::EnPassantMode::Legal)
            .to_string(),
        turn: turn_name(&session.position),
        white_time_ms,
        black_time_ms,
        legal_moves: if active { session.legal.clone().into_boxed_slice() } else { Box::default() },
        last_move: session.last_move.clone().map(Box::new),
        your_color: session.your_color,
        your_color_unverified: session.your_color_unverified,
        in_check: session.position.is_check(),
        draw_offered_by_opponent: offers.draw.by_opponent,
        takeback_offered_by_opponent: offers.takeback.by_opponent,
        draw_offered_by_you: offers.draw.by_you,
        takeback_offered_by_you: offers.takeback.by_you,
        can_abort: active && move_count < 2 && !session.is_mandatory() && !session.rules.no_abort,
        // BotPlayer.resign aborts in place of resigning while the game is
        // abortable, so a noAbort rule leaves neither until both have moved.
        resign_unavailable: active && move_count < 2 && !session.is_mandatory() && session.rules.no_abort,
        // As Lichess (Game.berserkable, ui berserkableBy): until both players
        // have moved, whichever side the start position gives the move.
        // And only with a clock that allows it (Clock.Config.berserkable), in an
        // arena that does (Tournament.berserkable).
        can_berserk: active && session.is_tournament && !session.berserked && move_count < 2
            && session.clock_berserkable() && !session.berserk_refused,
        can_offer_draw: offers.draw.can_offer,
        // Lichess's draw endpoint ends a threefold position at once, but only
        // for a player it would let offer (BotPlayer.offerDraw, Drawer.yes).
        draw_claim: (offers.draw.can_offer && is_threefold(&session.position, &session.position_history))
            .then_some("threefold"),
        can_offer_takeback: offers.takeback.can_offer,
        takeback_available_in_ms: offers.takeback_wait.map(|wait| u64::try_from(wait.as_millis()).unwrap_or(u64::MAX)),
        can_give_time,
        give_time_resets_days,
        give_time_available_in_ms,
        capture_update: capture_update.map(Box::new),
        move_history,
        initial_in_check: position_history.as_ref().map(|_| session.initial_in_check),
        position_history,
        omitted_history_initial_fen: None,
        appended_move,
        previous_position_id,
        captured_by_white: session.captured_by_white.clone().into_boxed_slice(),
        captured_by_black: session.captured_by_black.clone().into_boxed_slice(),
        your_player: Box::new(session.your_player.clone()),
        opponent_player: Box::new(session.opponent_player.clone()),
        // Use the same mode for the label and result. Caching the whole
        // description leaves a stale prefix; rewriting it depends on copy.
        game_description: format!("{} {}", if session.rated { "Rated" } else { "Casual" }, session.game_details).into_boxed_str(),
        game_details: session.game_details.as_str().into(),
        first_move_time_ms: first_move_time_ms.map(Box::new),
        correspondence_time_ms,
        main_clock_paused,
        initial_clock_ms: session.initial_clock_ms.map(Box::new),
        speed: session.speed,
        outcome: state.is_terminal().then(|| {
            let mut result = outcome(&state.status, state.winner);
            if let Some(reason) = final_position_reason(&state.status, state.winner,
                &session.position, &session.position_history, state.wdraw || state.bdraw)
            {
                result.reason = reason;
            }
            Box::new(result.with_rating_diff(session.result_rating_diff()))
        }),
        rematch: state.is_terminal().then(|| session.finished_rematch_terms()).flatten().map(Box::new),
        paired_event: session.event(),
    }
}

fn last_move_from_uci_list(moves: &str) -> Option<(String, String)> {
    // Squares are ASCII; a byte range in anything else can split a character.
    let last = moves.split_whitespace().last().filter(|uci| uci.len() >= 4 && uci.is_ascii())?;
    Some((last[0..2].to_owned(), last[2..4].to_owned()))
}

fn single_appended_move<'a>(previous: &str, next: &'a str) -> Option<&'a str> {
    let previous = previous.trim();
    let next = next.trim();
    let suffix = if previous.is_empty() {
        next
    } else {
        next.strip_prefix(previous)?.strip_prefix(char::is_whitespace)?.trim()
    };
    if suffix.is_empty() || suffix.split_whitespace().count() != 1 {
        return None;
    }
    Some(suffix)
}

impl GameSession {
    pub fn from_game_full(full: &GameFull, my_id: &str) -> anyhow::Result<(Self, BackendMessage)> {
        anyhow::ensure!(
            supports_variant(&full.variant.key),
            "{} games are not supported yet",
            full.variant.name
        );
        // The parser's own wording ("building position from FEN") means nothing
        // to a player; a challenge from such a position is refused alike.
        let start = starting_position(&full.initial_fen)
            .map_err(|_| anyhow::anyhow!("its starting position can't be played on the tablet"))?;
        let chess960 = full.variant.key == "chess960";
        let moves = session_uci_moves(start.clone(), &full.state.moves, chess960)?;
        let replay = replay_uci_game_from_position(start, &moves)?;
        let position = replay.position;
        let legal = variant_legal_moves(&position, chess960);
        let last_move = last_move_from_uci_list(&moves);
        let clock_started = replay.move_history.len() >= 2;
        let known_color = known_player_color(full, my_id);
        let your_color = known_color.unwrap_or("white");
        let local_player = you(full, your_color);
        let opp = opponent(full, your_color);
        let mut session = GameSession {
            game_id: full.id.clone(),
            position_id: next_position_id(),
            game_stream_connected: true,
            awaiting_final_position: false,
            opponent_departure: None,
            departure_noticed_at: None,
            prior_moves_before_prediction: None,
            offers_before_echo: (false, false),
            pending_move: None,
            pending_game_action: None,
            takeback_sent: None,
            takeback_ask: None,
            move_unseen: None,
            initial_fen: full.initial_fen.clone(),
            review_requires_initial_fen: starts_from_own_position(&full.variant.key),
            initial_in_check: replay.initial_in_check,
            position,
            legal,
            last_move,
            your_color,
            your_color_unverified: known_color.is_none(),
            move_history: replay.move_history,
            position_history: replay.position_history,
            capture_history: replay.capture_history,
            captured_by_white: replay.captured_by_white,
            captured_by_black: replay.captured_by_black,
            your_player: player_identity(local_player),
            opponent_player: player_identity(opp),
            your_rating_diff: local_player.rating_diff.filter(|_| full.rated && known_color.is_some()),
            player_statuses: None,
            game_details: game_details(full),
            rated: full.rated,
            is_tournament: full.tournament_id.is_some(),
            berserked: false,
            // An anonymous player has no id (BotJsonView.playerJson) but is human.
            opponent_is_human: opp.ai_level.is_none(),
            opponent_is_ai: opp.ai_level.is_some(),
            state: GameState { moves, ..full.state.clone() },
            initial_clock_ms: full.clock.as_ref().map(|c| c.initial),
            correspondence_days: full.days_per_turn.filter(|&days| full.clock.is_none() && days > 0),
            speed: board_speed(full),
            state_received_at: boot_clock::now(),
            wire_moves: full.state.moves.clone(),
            king_takes_rook_echo: full.variant.key != "standard",
            chess960,
            clock_started,
            lapsed_draw_offer: None,
            lapsed_takeback_offer: None,
            own_draw_offer_plies: Vec::new(),
            takeback_declines: TakebackDeclines::default(),
            takeback_preference: None,
            rules: ChallengeRules::default(),
            berserk_refused: false,
            give_time_refused: false,
            start_ply: start_ply(&full.initial_fen),
            rematch: rematch_terms(full, known_color),
            from_seek: false,
            paired_event: None,
        };
        session.note_own_draw_offer();
        session.berserked = session.shows_own_berserk();
        let msg = session.board_state();
        Ok((session, msg))
    }

    pub fn board_state(&self) -> BackendMessage {
        self.board_state_at(boot_clock::now())
    }

    fn result_rating_diff(&self) -> Option<i32> {
        self.your_rating_diff.filter(|_| self.rated)
    }

    // The finish can correct the mode (see the account stream), and only the
    // stream knows the source. Nothing to offer leaves the card as it was.
    fn finished_rematch_terms(&self) -> Option<RematchTerms> {
        // Rematcher.couldRematch needs nonMandatory and no noRematch rule.
        if self.is_mandatory() || self.rules.no_rematch {
            return None;
        }
        let mut terms = self.rematch.clone()?;
        terms.rated = self.rated && terms.may_be_rated();
        terms.new_opponent = self.from_seek;
        (terms.challenges_opponent() || terms.new_opponent).then_some(terms)
    }

    pub fn full_outcome_without_position(full: &GameFull, my_id: &str) -> BackendMessage {
        let your_color = known_player_color(full, my_id);
        let rating_diff = your_color.filter(|_| full.rated).and_then(|color| you(full, color).rating_diff);
        let result = outcome(&full.state.status, full.state.winner).with_rating_diff(rating_diff);
        BackendMessage::FinalPositionUnavailable {
            game_id: full.id.clone(),
            rated: Some(full.rated),
            outcome: Box::new(result),
            review_supported: supports_variant(&full.variant.key),
            review_requires_initial_fen: starts_from_own_position(&full.variant.key).then_some(true),
            your_color,
            opponent: your_color.map(|color| Box::new(player_identity(opponent(full, color)))),
        }
    }

    pub fn outcome_without_position(&self, result: GameOutcome, my_id: &str) -> BackendMessage {
        let your_color = self.verified_local_color(my_id);
        BackendMessage::FinalPositionUnavailable {
            game_id: self.game_id.clone(),
            rated: Some(self.rated),
            outcome: Box::new(result.with_rating_diff(your_color.and(self.result_rating_diff()))),
            review_supported: true,
            review_requires_initial_fen: self.review_requires_initial_fen.then_some(true),
            your_color,
            opponent: your_color.map(|_| Box::new(self.opponent_player.clone())),
        }
    }

    #[cfg(any(feature = "transport", test))]
    pub(crate) fn refused_after_finish(
        game_id: String, session: Option<&Self>, rated: Option<bool>, aborted: bool,
        finish: Option<(&str, crate::lichess::models::GameWinner)>, my_id: &str,
    ) -> BackendMessage {
        let session = session.filter(|session| session.game_id == game_id);
        let your_color = session.and_then(|session| session.verified_local_color(my_id));
        // gameFinish's own status and winner settle a result the board never saw.
        let finished = finish.filter(|(status, _)| !matches!(*status, "started" | "created"))
            .map(|(status, winner)| outcome(status, winner))
            .filter(|settled| !matches!(settled.result.as_str(), "unknown" | "aborted"));
        let result = if aborted {
            outcome("aborted", crate::lichess::models::GameWinner::Missing)
        } else if let Some(settled) = finished {
            settled
        } else {
            GameOutcome { result: "unknown".into(), reason: "Result unavailable".into(), rating_diff: None }
        };
        BackendMessage::FinalPositionUnavailable {
            game_id,
            rated: session.map(|session| session.rated && rated != Some(false)).or(rated),
            outcome: Box::new(result),
            review_supported: true,
            review_requires_initial_fen: session.and_then(|session| session.review_requires_initial_fen.then_some(true)),
            your_color,
            opponent: session.filter(|_| your_color.is_some()).map(|session| Box::new(session.opponent_player.clone())),
        }
    }

    fn verified_local_color(&self, my_id: &str) -> Option<&'static str> {
        (!self.your_color_unverified && self.your_player.id.as_deref() == Some(my_id)).then_some(self.your_color)
    }

    pub fn mark_berserked(&mut self) {
        self.berserked = true;
        // Lichess takes the penalty at once but streams the clock only with the
        // next move. Berserk ends with the opening, and later snapshots include it.
        if let Some((initial, penalty)) = self.berserk_penalty().filter(|_| !self.clock_started) {
            let own = if self.your_color == "black" { &mut self.state.btime } else { &mut self.state.wtime };
            *own = (*own).min(initial.saturating_sub(penalty));
        }
    }

    // scalachess Clock.Config.berserkPenalty, beside the initial time; the
    // stream lists the configured increment.
    fn berserk_penalty(&self) -> Option<(u64, u64)> {
        self.initial_clock_ms.map(|initial| (initial, if initial < 40 * self.state.winc { 0 } else { initial / 2 }))
    }

    // scalachess Clock.Config.berserkable: a clock of increment alone has
    // nothing to halve.
    fn clock_berserkable(&self) -> bool {
        self.initial_clock_ms.is_some_and(|initial| initial > 0 || self.state.winc == 0)
    }

    // A rebuilt session (after a restart) has only the clock: before both
    // players move it stays at the initial time (ClockPlayer.remaining), less
    // the penalty once that player berserks. A penalty-free berserk is unseen.
    fn shows_own_berserk(&self) -> bool {
        let own = if self.your_color == "black" { self.state.btime } else { self.state.wtime };
        self.is_tournament && !self.your_color_unverified && self.move_history.len() < 2
            && self.berserk_penalty().is_some_and(|(initial, penalty)| penalty > 0 && own <= initial - penalty)
    }

    /// The board after a change Lichess does not stream, such as a berserk or a
    /// declined draw. The history is unchanged.
    pub fn board_update(&self) -> BackendMessage {
        to_board_state(self, boot_clock::now(), HistoryDelivery::Unchanged)
    }

    /// Lichess accepts both claims only while the opponent is to move
    /// (Pov.mightClaimWin, DrawForce) and hides the notice on your own turn.
    pub fn claimable_departure(&self) -> Option<OpponentDeparture> {
        self.opponent_departure.filter(|_| self.position.turn().fold_wb("white", "black") != self.your_color)
            .map(|departure| OpponentDeparture { draw_claimable: self.draw_claim_refusal().is_none(), ..departure })
    }

    /// Why Lichess would refuse a draw claim in this game, by its rules
    /// rather than its moment: BotPlayer.claimDraw needs Game.drawable, which
    /// a noEarlyDraw game (or a Swiss, which sends no departure notice) is
    /// not before ply 60 counted from its start.
    pub fn draw_claim_refusal(&self) -> Option<&'static str> {
        let early = self.move_history.len() < SWISS_DRAW_MIN_PLIES;
        (early && (self.rules.no_early_draw || self.paired_event == Some(PairedEvent::Swiss)))
            .then_some("This game allows no draw until each side has made 30 moves.")
    }

    /// Lichess saves a decline without streaming it.
    pub fn mark_draw_declined(&mut self) {
        let opponent = if self.your_color == "black" { Color::White } else { Color::Black };
        self.lapsed_draw_offer = Some((self.state.moves.clone(), opponent));
    }

    /// Records an offer at the current ply, as Lichess's draw offer history does.
    pub fn mark_draw_offered(&mut self) {
        let ply = self.move_history.len();
        if self.own_draw_offer_plies.last().is_none_or(|offered| offered + 20 < ply) {
            self.own_draw_offer_plies.push(ply);
        }
    }

    fn note_own_draw_offer(&mut self) {
        if self.own_draw_flag() {
            self.mark_draw_offered();
        }
    }

    fn own_draw_flag(&self) -> bool {
        let (wdraw, bdraw) = self.draw_flags();
        if self.your_color == "black" { bdraw } else { wdraw }
    }

    fn own_takeback_proposed(&self) -> bool {
        if self.your_color == "black" { self.state.btakeback } else { self.state.wtakeback }
    }

    fn draw_flags(&self) -> (bool, bool) {
        let (wdraw, bdraw) = (self.state.wdraw, self.state.bdraw);
        match &self.lapsed_draw_offer {
            // Lichess refuses that side a new offer for 20 plies, so the same
            // moves with the flag set are always the declined offer.
            Some((moves, side)) if *moves == self.state.moves => side.fold_wb((false, bdraw), (wdraw, false)),
            _ => (wdraw, bdraw),
        }
    }

    fn takeback_flags(&self) -> (bool, bool) {
        let (wtakeback, btakeback) = (self.state.wtakeback, self.state.btakeback);
        match &self.lapsed_takeback_offer {
            Some((moves, side)) if *moves == self.state.moves => side.fold_wb((false, btakeback), (wtakeback, false)),
            _ => (wtakeback, btakeback),
        }
    }

    fn clock_waits_for_first_moves(&self) -> bool {
        // A Swiss game still waiting always names its deadline (Game.expirable),
        // so one without it has had its clock started at the deadline.
        let swiss_started = self.paired_event == Some(PairedEvent::Swiss) && self.state.expiration.is_none();
        self.initial_clock_ms.is_some() && !self.clock_started && !swiss_started
    }

    fn exact_elapsed_ms(&self, now: Instant) -> u64 {
        u64::try_from(now.saturating_duration_since(self.state_received_at).as_millis()).unwrap_or(u64::MAX)
    }

    /// How long a Swiss game's clock has run since its first-move deadline
    /// passed, `exact_elapsed_ms` after this state arrived. At the deadline
    /// lila starts a Swiss game's clock instead of aborting it (RoundAsyncActor
    /// NoStart: `game.startClock`), and pushes nothing to the Board API stream:
    /// a game whose clock runs is no longer expirable, so no frame names it.
    /// A move predicted before the deadline keeps its pause until the stream
    /// answers, as any opening prediction does.
    fn swiss_clock_started_at_deadline(&self, exact_elapsed_ms: u64) -> Option<u64> {
        let expiration = self.state.expiration.as_ref()
            .filter(|_| self.paired_event == Some(PairedEvent::Swiss) && self.initial_clock_ms.is_some())
            .filter(|_| self.prior_moves_before_prediction.is_none())?;
        let deadline_ms = expiration.millis_to_move.saturating_sub(expiration.idle_millis);
        exact_elapsed_ms.checked_sub(deadline_ms)
    }

    /// Whether this board's clock may be running unseen. lila starts a bulk
    /// pairing's clocks at its startClocksAt, and a challenge's at an
    /// organizer's start-clocks call, before either player moves
    /// (RoundAsyncActor StartClock), and tells the Board API stream nothing:
    /// only the round socket reloads. Such a game names no first-move deadline
    /// (Source.expirable leaves out api and friend games), so on the account's
    /// turn before both first moves the board would show its clock standing.
    pub fn needs_clock_start_probe(&self) -> bool {
        self.state.status == "started" && !self.awaiting_final_position && self.state.expiration.is_none()
            && self.clock_waits_for_first_moves() && !self.opponent_to_move()
            && self.prior_moves_before_prediction.is_none()
    }

    /// Starts the account's clock from the playing list's `secondsLeft`
    /// (Pov.remainingSeconds, which counts a running clock), read at
    /// `read_at`: a reading 2 s or more under the held clock means Lichess
    /// runs it. Returns whether the board changed. The held clock, not the
    /// configured initial time: gameFull's `initial` is 0 for a 0+N clock,
    /// which lila starts from its increment (Clock.Config.initTime), and time
    /// added before the start raises the held clock past it.
    pub fn observe_running_clock(&mut self, seconds_left: u64, read_at: Instant) -> bool {
        if self.initial_clock_ms.is_none() || !self.needs_clock_start_probe() {
            return false;
        }
        let left_ms = seconds_left.saturating_mul(1000);
        let held_ms = if self.your_color == "black" { self.state.btime } else { self.state.wtime };
        if held_ms.saturating_sub(left_ms) < SILENT_CLOCK_START_MARGIN_MS {
            return false;
        }
        // The board charges its turn from state_received_at: set that so the
        // charge at `read_at` brings the held clock down to the reading.
        let Some(since) = read_at.checked_sub(Duration::from_millis(held_ms - left_ms)) else {
            return false;
        };
        self.state_received_at = since;
        self.clock_started = true;
        true
    }

    /// Whether this game could carry challenge rules no list has named: a
    /// computer, arena, Swiss or seek game never does (lila sets rules only
    /// from a challenge or a bulk pairing).
    pub fn may_carry_challenge_rules(&self) -> bool {
        !self.opponent_is_ai && !self.is_tournament && self.paired_event.is_none() && !self.from_seek
            && self.rules == ChallengeRules::default()
    }

    /// Takes up the game stream's latest notice of the opponent's departure.
    pub fn note_departure(&mut self, departure: Option<OpponentDeparture>) {
        self.opponent_departure = departure;
        self.departure_noticed_at = departure.map(|_| boot_clock::now());
    }

    /// How long a claim waits before it is sent. lila rounds the countdown
    /// down (RoundAsyncActor: millis / 1000), so a notice of 0 seconds can
    /// come up to a second before Lichess takes the claim (isLongGone), and
    /// one sent sooner is refused as if the opponent were back.
    pub fn claim_wait(&self, now: Instant) -> Option<Duration> {
        let noticed_at = self.departure_noticed_at
            .filter(|_| self.opponent_departure.is_some_and(|gone| gone.claim_win_in_seconds == Some(0)))?;
        (noticed_at + Duration::from_secs(1)).checked_duration_since(now).filter(|wait| !wait.is_zero())
    }

    pub fn mark_stream_disconnected(&mut self) {
        self.game_stream_connected = false;
        // Only a line of the stream that comes back counts.
        if let Some(line_since) = self.move_unseen.as_mut() {
            *line_since = false;
        }
        self.opponent_departure = None;
    }

    pub fn is_stream_connected(&self) -> bool {
        self.game_stream_connected
    }

    pub fn awaiting_final_position(&self) -> bool {
        self.awaiting_final_position
    }

    pub fn wait_for_final_position(&mut self) {
        self.awaiting_final_position = true;
        self.opponent_departure = None;
        self.cancel_move();
        self.cancel_game_action();
    }

    fn event(&self) -> Option<PairedEvent> {
        if self.is_tournament { Some(PairedEvent::Arena) } else { self.paired_event }
    }

    fn opponent_clock_ms(&self) -> u64 {
        if self.your_color == "black" { self.state.wtime } else { self.state.btime }
    }

    fn opponent_to_move(&self) -> bool {
        self.position.turn().fold_wb("white", "black") != self.your_color
    }

    /// lila Moretimer's correspondence branch: on the opponent's turn, once
    /// they have used more than an hour of it (CorrespondenceClock.moretimeable),
    /// add-time restarts their turn with the full days. Returns the days and
    /// how long until then (0 once it is offered). lila counts whole seconds
    /// from the move, so an hour is only past at 3,601 of them; one more
    /// second covers the truncation of the time the stream reported.
    fn correspondence_gift(&self, elapsed_ms: u64) -> Option<(u32, u64)> {
        let days = self.correspondence_days.filter(|_| self.opponent_to_move())?;
        let full_ms = u64::from(days) * 86_400_000;
        let remaining_ms = self.opponent_clock_ms().saturating_sub(elapsed_ms);
        Some((days, remaining_ms.saturating_sub(full_ms.saturating_sub(3_602_000))))
    }

    /// The correspondence gift reaches no stream (lila publishes BoardMoretime
    /// for a real-time clock only), so the opponent's restarted turn is shown
    /// here until their move. A real-time gift comes back on the stream.
    pub fn mark_time_given(&mut self) -> bool {
        let Some(days) = self.correspondence_days.filter(|_| self.opponent_to_move()) else { return false };
        let full_ms = u64::from(days) * 86_400_000;
        if self.your_color == "black" { self.state.wtime = full_ms } else { self.state.btime = full_ms }
        self.state_received_at = boot_clock::now();
        true
    }

    /// RoundGame.hasChat: an event game uses the event's chat, and a
    /// computer opponent has none.
    pub fn has_player_chat(&self) -> bool {
        !self.is_mandatory() && !self.opponent_is_ai
    }

    fn is_mandatory(&self) -> bool {
        self.event().is_some()
    }

    fn game_offers(&self, now: Instant) -> GameOffers {
        let state = &self.state;
        let (wdraw, bdraw) = self.draw_flags();
        let (wtakeback, btakeback) = self.takeback_flags();
        let (draw_yours, draw_theirs, takeback_yours, takeback_theirs) =
            if self.your_color == "black" {
                (bdraw, wdraw, btakeback, wtakeback)
            } else {
                (wdraw, bdraw, wtakeback, btakeback)
            };
        let plies = self.move_history.len();
        let started = state.status == "started" && !self.awaiting_final_position;
        // Lichess ignores draw offers to Stockfish, and in a Swiss before ply
        // 60 (playerCanOfferDraw). Its ply count starts from the position's
        // move number, so a custom start passes that from the first move;
        // but the Board API takes an offer only once the game is drawable,
        // which an abortable game (two plies played, outside events) is not.
        let swiss_prevents_draw = self.paired_event == Some(PairedEvent::Swiss) && plies < SWISS_DRAW_MIN_PLIES;
        let rule_prevents_draw = self.rules.no_early_draw && plies < SWISS_DRAW_MIN_PLIES;
        let abortable = plies < 2 && !self.is_mandatory();
        let eligible = started && self.start_ply + plies >= 2 && !abortable && self.opponent_is_human
            && !swiss_prevents_draw && !rule_prevents_draw;
        // Against Stockfish a takeback needs only your own move: one ply on
        // its turn, two on yours (Takebacker playableByAi, opponent.isAi). A
        // human opponent must have moved too (bothPlayersHaveMoved), and both
        // players' preferences must allow it (isAllowedByPrefs): always, or
        // casual games only. Lichess's default is always, but the opponent's
        // is unseen; the account's own decides, and unread it allows casual
        // games only, as the Board API drops a refused proposal silently.
        let ai_to_move = self.position.turn().fold_wb("white", "black") != self.your_color;
        let takeback_eligible = started && !self.is_mandatory() && if self.opponent_is_ai {
            plies >= if ai_to_move { 1 } else { 2 }
        } else {
            plies >= 2 && self.opponent_is_human && match self.takeback_preference {
                Some(1) => false,
                Some(3) => true,
                _ => !self.rated,
            }
        };
        let takeback_wait = self.takeback_declines.wait(now)
            .filter(|_| takeback_eligible && !takeback_yours && !takeback_theirs);
        // Lichess drops a repeated offer silently (Game.playerHasOfferedDrawRecently).
        let draw_rested = self.own_draw_offer_plies.last().is_none_or(|ply| ply + 20 < plies);
        GameOffers {
            draw: OfferState::new(draw_yours, draw_theirs, eligible && draw_rested),
            takeback: OfferState::new(takeback_yours, takeback_theirs, takeback_eligible && takeback_wait.is_none()),
            takeback_wait,
        }
    }

    pub fn validate_offer(&self, action: GameAction, request: OfferRequest) -> Result<(), &'static str> {
        if request.expected_position_id.is_some_and(|id| id != self.position_id) {
            return Err("Board changed.");
        }
        let Some(intent) = request.offer_intent else { return Ok(()) };
        if !self.is_stream_connected() {
            return Err("Waiting for the game to reconnect.");
        }
        if request.accept != matches!(intent, OfferIntent::Offer | OfferIntent::Accept) {
            return Err("Invalid offer action.");
        }
        let offers = self.game_offers(boot_clock::now());
        let current = match action {
            GameAction::Draw => offers.draw,
            GameAction::Takeback => offers.takeback,
            _ => return Err("Invalid offer action."),
        };
        let matching = match intent {
            OfferIntent::Offer => current.can_offer,
            OfferIntent::Accept => current.by_opponent,
            // Lichess prioritizes canceling your own takeback over declining theirs.
            OfferIntent::Decline => current.by_opponent &&
                (action != GameAction::Takeback || !current.by_you),
            OfferIntent::Cancel => action == GameAction::Takeback && current.by_you,
        };
        if !matching {
            return Err("Offer changed.");
        }
        Ok(())
    }

    fn board_state_at(&self, now: Instant) -> BackendMessage {
        // A standalone re-send of the current state (resume, berserk re-derive) --
        // the frontend may be freshly loaded with no history, so sync it in full.
        to_board_state(self, now, HistoryDelivery::Full)
    }

    pub fn apply_state_update(&mut self, state: GameState) -> anyhow::Result<BackendMessage> {
        let finished = state.status != "started";
        let (mut board, moved) = self.update_state(state, true, None)?;
        if finished || moved {
            self.resolve_move(&mut board);
        }
        if self.state.status != "started" {
            self.cancel_game_action();
        }
        Ok(board)
    }

    pub fn apply_stream_update(&mut self, state: GameState) -> anyhow::Result<Option<BackendMessage>> {
        if state.status == "started" &&
            self.prior_moves_before_prediction.as_deref() == Some(state.moves.as_str())
        {
            let (draw, takeback) = if self.your_color == "black" {
                (state.wdraw, state.wtakeback)
            } else {
                (state.bdraw, state.btakeback)
            };
            self.offers_before_echo.0 |= draw;
            self.offers_before_echo.1 |= takeback;
            return Ok(None);
        }
        self.apply_state_update(state).map(Some)
    }

    fn update_state(
        &mut self,
        mut state: GameState,
        game_stream_connected: bool,
        prior_moves_before_prediction: Option<String>,
    ) -> anyhow::Result<(BackendMessage, bool)> {
        let previous_position_id = self.position_id;
        let previous_plies = self.move_history.len();
        let offering_before = self.own_draw_flag();
        // Our predicted move's frame has not come yet.
        let after_prediction = self.prior_moves_before_prediction.is_some();
        enum Change {
            Appended(String),
            Rebuilt(String, Chess),
            Unchanged,
        }
        enum Delivery {
            Full,
            Append(String),
            Unchanged,
        }
        let wire_moves = std::mem::take(&mut state.moves);
        let change = if wire_moves == self.wire_moves {
            Change::Unchanged
        } else if let Some(uci) = single_appended_move(&self.wire_moves, &wire_moves) {
            Change::Appended(uci.to_owned())
        } else {
            // A frame can spell the predicted line differently. Rebuilding it
            // would issue a new position ID and drop a queued premove.
            let start = starting_position(&self.initial_fen)?;
            let moves = session_uci_moves(start.clone(), &wire_moves, self.chess960)?;
            if moves == self.state.moves {
                Change::Unchanged
            } else if let Some(uci) = single_appended_move(&self.state.moves, &moves) {
                Change::Appended(uci.to_owned())
            } else {
                Change::Rebuilt(moves, start)
            }
        };
        let (moves, delivery) = match change {
            Change::Appended(uci) => {
                let chess_move = resolve_uci_move(&self.position, &uci)?;
                let advance = advance_uci_game(&self.position, &uci)?;
                let san = advance.san.clone();
                self.move_history.push(advance.san);
                self.position_history.push(advance.fen);
                if let Some(piece) = advance.captured_piece {
                    self.capture_history.push(HistoryCapture {
                        ply: self.move_history.len(),
                        piece: piece.clone(),
                    });
                    if advance.mover == shakmaty::Color::White {
                        self.captured_by_white.push(piece);
                    } else {
                        self.captured_by_black.push(piece);
                    }
                }
                self.position = advance.position;
                (Some(appended(&self.state.moves, &session_uci(chess_move, self.chess960).to_string())), Delivery::Append(san))
            }
            Change::Rebuilt(moves, start) => {
                let replay = replay_uci_game_from_position(start, &moves)?;
                self.position = replay.position;
                self.move_history = replay.move_history;
                self.position_history = replay.position_history;
                self.capture_history = replay.capture_history;
                self.captured_by_white = replay.captured_by_white;
                self.captured_by_black = replay.captured_by_black;
                (Some(moves), Delivery::Full)
            }
            Change::Unchanged => (None, Delivery::Unchanged),
        };
        let moved = moves.is_some();
        if let Some(moves) = &moves {
            let previous = &self.state;
            let extends = previous.moves.is_empty() ||
                moves.strip_prefix(previous.moves.as_str()).is_some_and(|rest| rest.starts_with(' '));
            // The side to move just had its standing offer declined by that move.
            let to_move = self.position.turn();
            // Lichess sends no "back" for a Board or bot opponent, only for a
            // web player's socket (RoundAsyncActor.setOnline). Their move is
            // the sign; one still away is re-sent within a tick.
            if extends && to_move.fold_wb("white", "black") == self.your_color {
                self.opponent_departure = None;
            }
            let declined = to_move.fold_wb(previous.wdraw && state.wdraw, previous.bdraw && state.bdraw);
            self.lapsed_draw_offer = (extends && declined).then(|| (moves.clone(), to_move));
            let opponent_to_move = to_move.fold_wb("white", "black") != self.your_color;
            let proposing = to_move.fold_wb(previous.wtakeback && state.wtakeback, previous.btakeback && state.btakeback);
            self.lapsed_takeback_offer = (extends && opponent_to_move && proposing).then(|| (moves.clone(), to_move));
            // A takeback forgets offers from the plies it removes (lila Rewind).
            let plies = self.move_history.len();
            self.own_draw_offer_plies.retain(|&ply| ply < plies);
            self.clock_started |= self.move_history.len() >= 2;
            self.position_id = next_position_id();
            self.legal = variant_legal_moves(&self.position, self.chess960);
            self.last_move = last_move_from_uci_list(moves);
        }
        // A frame that only confirms our predicted move is that move's own
        // frame, which keeps the opponent's flags (lila Game.applyMove). An
        // offer or proposal of theirs in it stood when the move landed, so
        // the move declined it (MovePlayer), although the frame that showed
        // it first matched the moves before the prediction and was dropped.
        // One that came after the move is fresh, shown although the move's
        // own frame was lost (lila's stream queue drops its oldest lines).
        if after_prediction && !moved {
            let to_move = self.position.turn();
            if to_move.fold_wb("white", "black") != self.your_color {
                let (draw_before, takeback_before) = self.offers_before_echo;
                let draw_before = draw_before || to_move.fold_wb(self.state.wdraw, self.state.bdraw);
                let takeback_before = takeback_before || to_move.fold_wb(self.state.wtakeback, self.state.btakeback);
                if draw_before && to_move.fold_wb(state.wdraw, state.bdraw) {
                    self.lapsed_draw_offer = Some((self.state.moves.clone(), to_move));
                }
                if takeback_before && to_move.fold_wb(state.wtakeback, state.btakeback) {
                    self.lapsed_takeback_offer = Some((self.state.moves.clone(), to_move));
                }
            }
        }
        if self.lapsed_takeback_offer.as_ref().is_some_and(|(_, side)| !side.fold_wb(state.wtakeback, state.btakeback)) {
            self.lapsed_takeback_offer = None;
        }
        // A takeback that removes plies was accepted, which resets Lichess's
        // count; a proposal of ours that goes without one was declined.
        let proposing = |state: &GameState| if self.your_color == "black" { state.btakeback } else { state.wtakeback };
        if self.move_history.len() < previous_plies && !self.opponent_is_ai {
            self.takeback_declines = TakebackDeclines::default();
        } else if proposing(&self.state) && !proposing(&state) {
            self.takeback_declines.decline(boot_clock::now());
        }
        state.moves = moves.unwrap_or_else(|| std::mem::take(&mut self.state.moves));
        self.wire_moves = wire_moves;
        self.state = state;
        self.note_takeback_shown();
        self.release_seen_takeback();
        self.move_unseen = None;
        // An offer standing through a takeback is not made again: Lichess
        // keeps the flag but drops the offer's ply (lila Rewind), so another
        // may follow once it lapses.
        if !offering_before {
            self.note_own_draw_offer();
        }
        self.state_received_at = boot_clock::now();
        self.game_stream_connected = game_stream_connected;
        self.prior_moves_before_prediction = prior_moves_before_prediction;
        self.offers_before_echo = (false, false);
        let history = match &delivery {
            Delivery::Append(san) => HistoryDelivery::Append { san, previous_position_id },
            Delivery::Full => HistoryDelivery::Full,
            Delivery::Unchanged => HistoryDelivery::Unchanged,
        };
        Ok((to_board_state(self, self.state_received_at, history), moved))
    }

    pub fn apply_accepted_move(
        &mut self,
        expected_moves: &str,
        uci: &str,
    ) -> anyhow::Result<Option<BackendMessage>> {
        if self.state.moves != expected_moves || self.state.status != "started" || self.awaiting_final_position {
            return Ok(None);
        }
        let chess_move = resolve_uci_move(&self.position, uci)?;
        // Predict the frame Lichess will send: UciDump writes e1g1 only for Standard.
        let echoed = if self.king_takes_rook_echo { UciMove::from_chess960(chess_move) } else { session_uci(chess_move, false) };
        let mut state = self.state.clone();
        (state.wtime, state.btime) = self.predicted_move_clocks();
        // The clock already runs (lila sends no deadline for a running clock).
        if self.swiss_clock_started_at_deadline(self.exact_elapsed_ms(boot_clock::now())).is_some() {
            state.expiration = None;
        }
        (state.wdraw, state.bdraw) = self.draw_flags();
        state.moves = appended(&self.wire_moves, &echoed.to_string());
        let (mut board, _) = self.update_state(
            state, self.game_stream_connected, Some(self.wire_moves.clone()),
        )?;
        self.resolve_move(&mut board);
        Ok(Some(board))
    }

    pub fn begin_move(
        &mut self,
        uci: &str,
        request_id: Option<u32>,
    ) -> anyhow::Result<(BackendMessage, oneshot::Receiver<()>)> {
        anyhow::ensure!(self.pending_move.is_none(), "A move is already being submitted.");
        let preview = self.preview_move(uci, request_id)?;
        let (cancel_on_drop, canceled) = oneshot::channel();
        self.pending_move = Some(PendingMove { request_id, _cancel_on_drop: cancel_on_drop });
        Ok((preview, canceled))
    }

    pub fn cancel_move(&mut self) {
        self.pending_move = None;
    }

    fn resolve_move(&mut self, board: &mut BackendMessage) {
        if let BackendMessage::BoardState { resolved_move_request_id, .. } = board {
            *resolved_move_request_id = self.pending_move.take().and_then(|move_| move_.request_id);
        }
    }

    pub fn inherit_pending_requests(&mut self, previous: &mut Self, board: &mut BackendMessage) {
        if self.position_history.first() == previous.position_history.first() {
            self.takeback_sent = previous.takeback_sent.take();
            self.takeback_ask = previous.takeback_ask.take();
            self.note_takeback_shown();
            self.release_seen_takeback();
        }
        if self.position_history.first() == previous.position_history.first() {
            // A snapshot cannot show that the clock kept running after a takeback
            // into the opening, nor when this player last offered a draw. A
            // takeback while the stream was away forgot the offers from the
            // plies it removed, the one it went back to included (lila Rewind),
            // and an offer of ours standing through it is no new one.
            let plies = self.move_history.len();
            let rewound = previous.move_history.len() > plies;
            let clock_started = self.clock_started || previous.clock_started;
            let mut offered = self.own_draw_offer_plies.clone();
            if rewound && previous.own_draw_flag() {
                offered.retain(|&ply| ply < plies);
            }
            offered.extend(previous.own_draw_offer_plies.iter().copied()
                .filter(|&ply| ply < plies || ply == plies && !rewound));
            offered.sort_unstable();
            offered.dedup();
            // Our proposal gone without a takeback was declined meanwhile, as
            // the stream would have shown.
            let declined = previous.own_takeback_proposed() && !self.own_takeback_proposed()
                && !(rewound && !self.opponent_is_ai);
            if declined {
                self.takeback_declines.decline(boot_clock::now());
            }
            if declined || (clock_started, &offered) != (self.clock_started, &self.own_draw_offer_plies) {
                (self.clock_started, self.own_draw_offer_plies) = (clock_started, offered);
                if let BackendMessage::BoardState { .. } = board {
                    *board = self.board_state();
                }
            }
        }
        let same_position = self.state.moves == previous.state.moves &&
            self.position_history.first() == previous.position_history.first() &&
            self.your_color == previous.your_color;
        if same_position {
            self.position_id = previous.position_id;
            if let BackendMessage::BoardState { position_id, .. } = board {
                *position_id = self.position_id;
            }
        }
        self.pending_move = previous.pending_move.take();
        if self.state.status != "started" || !same_position || self.awaiting_final_position {
            self.resolve_move(board);
        }
        if self.state.status == "started" && !self.awaiting_final_position {
            self.pending_game_action = previous.pending_game_action.take();
            if let BackendMessage::BoardState { pending_game_action, .. } = board {
                *pending_game_action = self.pending_game_action.as_ref().map(PendingGameAction::view);
            }
        } else {
            previous.cancel_game_action();
        }
    }

    /// `accept` says, for a takeback or draw, whether it offers or accepts.
    pub fn begin_game_action(&mut self, request: GameActionRequest, accept: Option<bool>) -> Option<oneshot::Receiver<()>> {
        if self.pending_game_action.is_some() || self.state.status != "started" || self.awaiting_final_position {
            return None;
        }
        let (cancel_on_drop, canceled) = oneshot::channel();
        let takeback_yes = request.action == GameAction::Takeback && accept == Some(true);
        self.takeback_ask = takeback_yes.then_some((self.move_history.len(), false));
        self.pending_game_action = Some(PendingGameAction { request, accept, _cancel_on_drop: cancel_on_drop });
        Some(canceled)
    }

    /// What Lichess keeps for this game but never streams, for a later board
    /// of it: a snapshot after leaving the board or a reload starts afresh.
    pub fn memory(&self) -> GameMemory {
        GameMemory {
            game_id: self.game_id.clone(),
            start: self.position_history.first().cloned().unwrap_or_default(),
            clock_started: self.clock_started,
            own_draw_offer_plies: self.own_draw_offer_plies.clone(),
            takeback_declines: self.takeback_declines,
            plies: self.move_history.len(),
            berserked: self.berserked,
        }
    }

    /// An earlier board's declined takebacks, unless this board shows fewer
    /// plies: a takeback accepted meanwhile resets Lichess's count
    /// (Takebacker.yes).
    pub fn carry_takeback_declines(&mut self, declines: TakebackDeclines, plies: usize) {
        if self.move_history.len() >= plies {
            self.takeback_declines = declines;
        }
    }

    /// Takes up what an earlier board of this game learned, before the first
    /// board is built; offers a takeback has since removed stay forgotten.
    pub fn recall(&mut self, memory: &GameMemory) {
        if memory.game_id != self.game_id || self.position_history.first() != Some(&memory.start) {
            return;
        }
        self.carry_takeback_declines(memory.takeback_declines, memory.plies);
        if memory.berserked && !self.berserked {
            self.mark_berserked();
        }
        self.clock_started |= memory.clock_started;
        let plies = self.move_history.len();
        // A board further on than this one was taken back to it (lila Rewind).
        let rewound = memory.plies > plies;
        self.own_draw_offer_plies.extend(memory.own_draw_offer_plies.iter().copied()
            .filter(|&ply| ply < plies || ply == plies && !rewound));
        self.own_draw_offer_plies.sort_unstable();
        self.own_draw_offer_plies.dedup();
    }

    /// A takeback offer or acceptance Lichess has answered: moves wait until
    /// a board shows it (fewer plies, or this player's offer standing) or
    /// TAKEBACK_ECHO_WAIT passes. `plies` is the count when it was asked for:
    /// Lichess may stream the takeback before the answer is seen here.
    pub fn mark_takeback_sent(&mut self, plies: usize) {
        // Only this ask's own answer marks it: one action is in flight at a time.
        if self.takeback_ask.take().is_some_and(|(_, shown)| shown) {
            return;
        }
        // Moves past the ask came after its answer (a move clears a
        // proposal), so there is nothing left to wait for: a board opened
        // long after the answer landed holds no move for it.
        if self.move_history.len() > plies {
            return;
        }
        self.takeback_sent = Some((plies, boot_clock::now()));
        self.release_seen_takeback();
    }

    pub fn ply_count(&self) -> usize {
        self.move_history.len()
    }

    fn takeback_shows(&self, plies: usize) -> bool {
        let proposing = if self.your_color == "black" { self.state.btakeback } else { self.state.wtakeback };
        self.move_history.len() < plies || proposing
    }

    fn note_takeback_shown(&mut self) {
        if let Some((plies, shown)) = self.takeback_ask {
            self.takeback_ask = Some((plies, shown || self.takeback_shows(plies)));
        }
    }

    // A takeback the board never shows (Lichess dropped it, or it landed back
    // at the asked-for count after moves came between) ends with its wait:
    // a later stream drop does not bring the wait back.
    fn release_seen_takeback(&mut self) {
        if self.takeback_sent.is_some_and(|(plies, _)| self.takeback_shows(plies)) ||
            !self.takeback_unseen(boot_clock::now())
        {
            self.takeback_sent = None;
        }
    }

    // While the stream reconnects the round may already have gone back:
    // only the reconnect's snapshot ends the wait then.
    fn takeback_unseen(&self, now: Instant) -> bool {
        self.takeback_sent.is_some_and(|(_, sent_at)| {
            !self.game_stream_connected || now.saturating_duration_since(sent_at) < TAKEBACK_ECHO_WAIT
        })
    }

    /// A move whose answer was lost may have been played, until a board
    /// shows the game or, the stream up, a line it brings since shows that
    /// Lichess's echo would have come. A stream that has gone quiet (half
    /// open after a network change, say) holds it until it times out and
    /// the reconnect's snapshot shows the board.
    pub fn move_outcome_unseen(&self) -> bool {
        self.move_unseen.is_some_and(|line_since| !self.game_stream_connected || !line_since)
    }

    /// A move whose answer was lost, rolled back: the next waits for a board
    /// from Lichess (a frame, or a reconnect's snapshot).
    pub fn mark_move_unseen(&mut self) {
        self.move_unseen = Some(false);
    }

    /// The game stream brought a line, a keep-alive included.
    pub fn note_stream_line(&mut self) {
        if self.move_unseen.is_some() && self.game_stream_connected {
            self.move_unseen = Some(true);
        }
    }

    pub fn move_pending(&self) -> bool {
        self.pending_move.is_some()
    }

    /// A takeback offered or accepted, not yet answered: a decline or
    /// withdrawal never goes back (Takebacker.no).
    pub fn takeback_pending(&self) -> bool {
        self.pending_game_action.as_ref()
            .is_some_and(|pending| pending.request.action == GameAction::Takeback && pending.accept != Some(false))
    }

    pub fn cancel_game_action(&mut self) {
        self.pending_game_action = None;
    }

    fn predicted_move_clocks(&self) -> (u64, u64) {
        let (white, black) = (self.state.wtime, self.state.btime);
        let now = boot_clock::now();
        // A running clock charges the move and adds the increment at any ply
        // (scalachess Clock.step), so a Swiss game whose deadline started it
        // pays for the time since then.
        let swiss_clock_ms = self.swiss_clock_started_at_deadline(self.exact_elapsed_ms(now));
        // Before the second ply Lichess neither charges time nor adds increment.
        if swiss_clock_ms.is_none() && (self.state.expiration.is_some() || self.clock_waits_for_first_moves()) {
            return (white, black);
        }
        let elapsed_ms = swiss_clock_ms.unwrap_or_else(|| elapsed_whole_millis(self.state_received_at, now));
        let mover = self.position.turn();
        // A berserked player forfeits the increment the stream still lists.
        let increment = if self.berserked && mover.fold_wb("white", "black") == self.your_color {
            0
        } else {
            mover.fold_wb(self.state.winc, self.state.binc)
        };
        match mover {
            Color::White => (white.saturating_sub(elapsed_ms).saturating_add(increment), black),
            Color::Black => (white, black.saturating_sub(elapsed_ms).saturating_add(increment)),
        }
    }

    fn preview_move(&self, uci: &str, request_id: Option<u32>) -> anyhow::Result<BackendMessage> {
        anyhow::ensure!(self.state.status == "started" && !self.awaiting_final_position, "The game is over.");
        let chess_move = resolve_uci_move(&self.position, uci)?;
        let captured_piece = captured_piece_code(self.position.turn(), chess_move);
        let mut position = self.position.clone();
        position.play_unchecked(chess_move);
        let (white_time_ms, black_time_ms) = self.predicted_move_clocks();
        Ok(BackendMessage::MovePreview {
            game_id: self.game_id.clone(),
            request_id,
            fen: shakmaty::fen::Fen::from_position(
                &position,
                shakmaty::EnPassantMode::Legal,
            )
            .to_string(),
            turn: turn_name(&position),
            white_time_ms,
            black_time_ms,
            last_move: last_move_from_uci_list(uci).map(Box::new),
            in_check: position.is_check(),
            captured_piece,
        })
    }

    pub fn try_move(
        &self,
        from: &str,
        to: &str,
        promotion: Option<&str>,
    ) -> Result<String, &'static str> {
        if (self.your_color == "white") != self.position.turn().is_white() {
            return Err("It is not your turn.");
        }
        // The move endpoint names no ply: posted beside a takeback, the move
        // could be played on the position the takeback goes back to.
        // A decline or withdrawal never goes back (Takebacker.no).
        if self.takeback_pending() {
            return Err("Wait for the takeback to be sent.");
        }
        // A move may have been played though its answer was lost: the next
        // one, which names no ply, could land on a board not yet shown.
        if self.move_outcome_unseen() {
            return Err("Wait for the board to show whether your move was played.");
        }
        // Lichess has answered a takeback its round may not have made yet.
        if self.takeback_unseen(boot_clock::now()) {
            return Err("Wait for the takeback to reach the board.");
        }
        // Your takeback offer stands through your moves (lila declines only
        // the opponent's), and an accept goes back from the ply you offered
        // it at: with the stream down, one accepted meanwhile would have the
        // move played on the position it went back to.
        if self.own_takeback_proposed() && !self.game_stream_connected {
            return Err("Wait for the board to show whether your takeback was accepted.");
        }
        let found = self
            .legal
            .iter()
            .find(|m| m.from == from && m.to == to && m.promotion.as_deref() == promotion);
        match found {
            Some(_) => {
                let mut uci = format!("{}{}", from, to);
                if let Some(p) = promotion {
                    uci.push_str(p);
                }
                // Defense in depth: confirm shakmaty still accepts it against our cached position
                // before trusting it, in case of a stale-cache race with an opponent move.
                match apply_uci_move(&self.position, &uci) {
                    Ok(_) => Ok(uci),
                    Err(_) => Err("The board changed. Try again."),
                }
            }
            None => Err("That move is not legal."),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lichess::models::GameWinner;
    use shakmaty::Color;

    #[test]
    fn last_move_squares_come_from_the_final_move_only() {
        let squares = |moves| last_move_from_uci_list(moves);
        assert_eq!(squares("e2e4 e7e8q"), Some(("e7".into(), "e8".into())));
        assert_eq!(squares("e2e4  "), Some(("e2".into(), "e4".into())));
        assert_eq!(squares(""), None);
        assert_eq!(squares("e2e"), None, "too short");
        assert_eq!(squares("e2e4 eé24"), None, "a split character is not a square");
        assert_eq!(squares("e2e4 e2é4"), None, "nor is a whole one");
    }

    impl GameSession {
        // This game's memory, as a board at `moves` (after a takeback) holds it.
        fn clone_for_test(&self, moves: &str) -> GameSession {
            let (mut session, _) = GameSession::from_game_full(&sample_full(moves), "my-id").unwrap();
            let plies = session.move_history.len();
            session.own_draw_offer_plies = self.own_draw_offer_plies.iter().copied().filter(|&ply| ply < plies).collect();
            session.takeback_declines = self.takeback_declines;
            session
        }
    }

    fn sample_full(moves: &str) -> GameFull {
        serde_json::from_value(serde_json::json!({
            "type": "gameFull",
            "id": "g1",
            "variant": {"key": "standard", "name": "Standard"},
            "speed": "rapid",
            "rated": false,
            "initialFen": "startpos",
            "clock": {"initial": 600000, "increment": 0},
            "white": {"id": "my-id"},
            "black": {"id": "opponent-id"},
            "state": {
                "type": "gameState",
                "moves": moves,
                "wtime": 600000,
                "btime": 600000,
                "winc": 0,
                "binc": 0,
                "status": "started",
                "winner": null
            }
        }))
        .unwrap()
    }

    #[test]
    fn from_game_full_produces_board_state_with_twenty_legal_moves() {
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { game_id, legal_moves, turn, .. } => {
                assert_eq!(game_id, "g1");
                assert_eq!(legal_moves.len(), 20);
                assert_eq!(turn, "white");
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn board_state_names_each_legal_move_in_san_after_a_stream_update() {
        let full = sample_full("e2e4 e7e5");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let json = serde_json::to_value(session.board_state()).unwrap();
        let named = |from: &str, to: &str| {
            json["legal_moves"].as_array().unwrap().iter()
                .find(|m| m["from"] == from && m["to"] == to)
                .map(|m| m["san"].clone())
        };
        assert_eq!(named("g1", "f3"), Some(serde_json::json!("Nf3")));
        assert_eq!(named("d1", "h5"), Some(serde_json::json!("Qh5")));
        assert!(json["legal_moves"].as_array().unwrap().iter().all(|m| m["san"].is_string()));

        // The next position's moves are named against that position.
        let mut state = full.state;
        state.moves.push_str(" g1f3");
        let after = serde_json::to_value(session.apply_state_update(state).unwrap()).unwrap();
        let replies = after["legal_moves"].as_array().unwrap();
        assert!(replies.iter().any(|m| m["from"] == "b8" && m["to"] == "c6" && m["san"] == "Nc6"));
        assert!(replies.iter().all(|m| m["san"].is_string()));
    }

    #[test]
    fn a_computer_game_can_take_back_but_not_offer_a_draw() {
        // Lichess takes back your own move at once against Stockfish
        // (Takebacker playableByAi): one ply on its turn, two on yours.
        for (moves, expected) in [("", false), ("e2e4", true), ("e2e4 e7e5", true), ("e2e4 e7e5 g1f3", true)] {
            let mut full = sample_full(moves);
            full.black.id = None;
            full.black.ai_level = Some(3);
            let (session, message) = GameSession::from_game_full(&full, "my-id").unwrap();
            let BackendMessage::BoardState { can_offer_takeback, can_offer_draw, position_id, .. } = message
                else { panic!("expected a board") };
            assert_eq!(can_offer_takeback, expected, "{moves}");
            assert!(!can_offer_draw, "{moves}");
            let offer = OfferRequest {
                request_id: Some(1), accept: true, offer_intent: Some(OfferIntent::Offer),
                expected_position_id: Some(position_id),
            };
            assert_eq!(session.validate_offer(GameAction::Takeback, offer).is_ok(), expected, "{moves}");
            assert!(session.validate_offer(GameAction::Draw, offer).is_err(), "{moves}");
        }
    }

    #[test]
    fn rated_and_tournament_games_offer_no_takeback() {
        for (rated, tournament) in [(true, false), (false, true)] {
            let mut full = sample_full("e2e4 e7e5");
            full.rated = rated;
            full.tournament_id = tournament.then(|| "arena".into());
            let (_, message) = GameSession::from_game_full(&full, "my-id").unwrap();
            let BackendMessage::BoardState { can_offer_takeback, .. } = message else { panic!("expected a board") };
            assert!(!can_offer_takeback, "rated {rated} tournament {tournament}");
        }
    }

    #[test]
    fn correspondence_details_name_one_day_in_the_singular() {
        for (days, expected) in [(Some(1), "Correspondence • 1 day/move"), (Some(3), "Correspondence • 3 days/move"), (None, "Unlimited")] {
            let mut full = sample_full("");
            full.speed = Some("correspondence".into());
            full.clock = None;
            full.days_per_turn = days;
            let (_, message) = GameSession::from_game_full(&full, "my-id").unwrap();
            let BackendMessage::BoardState { game_details, .. } = message else { panic!("expected a board") };
            assert_eq!(&*game_details, expected);
        }
    }

    #[test]
    fn checkmating_move_and_outcome_arrive_in_the_same_board_update() {
        let full = sample_full("f2f3 e7e5 g2g4");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let mut state = full.state;
        state.moves.push_str(" d8h4");
        state.status = "mate".into();
        state.winner = GameWinner::Color(Color::Black);
        state.btime = 598_240;

        let BackendMessage::BoardState { fen, appended_move, outcome, black_time_ms, .. } =
            session.apply_state_update(state).unwrap() else { panic!("expected a board update") };
        assert!(fen.contains("6Pq"));
        assert_eq!(appended_move.as_deref(), Some("Qh4#"));
        assert_eq!(black_time_ms, 598_240);
        let outcome = outcome.unwrap();
        assert_eq!(outcome.result, "black");
        assert_eq!(outcome.reason, "Checkmate");
    }

    #[test]
    fn finished_game_full_contains_a_board_and_disables_play() {
        let mut full = sample_full("e2e4 e7e5");
        full.state.status = "resign".into();
        full.state.winner = GameWinner::Color(Color::White);
        let (_, message) = GameSession::from_game_full(&full, "my-id").unwrap();

        let BackendMessage::BoardState {
            outcome, position_history, legal_moves, can_offer_draw, can_offer_takeback, ..
        } = message else { panic!("expected a full board update") };
        assert_eq!(position_history.unwrap().len(), 3);
        assert!(legal_moves.is_empty());
        assert!(!can_offer_draw);
        assert!(!can_offer_takeback);
        assert_eq!(outcome.unwrap().reason, "Black resigned");
    }

    #[test]
    fn finished_board_contains_only_the_signed_in_players_rating_change() {
        let mut full = sample_full("e2e4 e7e5");
        full.rated = true;
        full.white.rating_diff = Some(0);
        full.black.rating_diff = Some(-7);
        full.state.status = "resign".into();
        full.state.winner = GameWinner::Color(Color::White);
        for (id, expected) in [("my-id", Some(0)), ("opponent-id", Some(-7)), ("unknown", None)] {
            let (_, message) = GameSession::from_game_full(&full, id).unwrap();
            let BackendMessage::BoardState { outcome: Some(result), .. } = message else {
                panic!("expected a finished board update");
            };
            assert_eq!(result.rating_diff, expected);
        }
    }

    #[test]
    fn terminal_perspective_requires_a_unique_match_even_with_usable_moves() {
        let mut full = sample_full("e2e4 e7e5");
        full.rated = true;
        full.state.status = "resign".into();
        full.state.winner = GameWinner::Color(Color::Black);
        full.white.rating_diff = Some(14);
        full.black.rating_diff = Some(-14);
        for (white, black, expected) in [
            (Some("my-id"), None, Some("white")),
            (None, Some("my-id"), Some("black")),
            (None, None, None),
            (Some("my-id"), Some("my-id"), None),
            (Some("white-id"), Some("black-id"), None),
        ] {
            full.white.id = white.map(str::to_owned);
            full.black.id = black.map(str::to_owned);
            let (session, message) = GameSession::from_game_full(&full, "my-id").unwrap();
            let BackendMessage::BoardState { your_color, your_color_unverified, outcome: Some(outcome), .. } = message else {
                panic!("expected terminal Board state");
            };
            assert_eq!(your_color, expected.unwrap_or("white"));
            assert_eq!(your_color_unverified, expected.is_none());
            assert_eq!(outcome.result, "black");
            assert_eq!(outcome.rating_diff, expected.map(|side| if side == "white" { 14 } else { -14 }));

            for fallback in [
                GameSession::full_outcome_without_position(&full, "my-id"),
                session.outcome_without_position((*outcome).clone(), "my-id"),
            ] {
                let BackendMessage::FinalPositionUnavailable { your_color, opponent, outcome: fallback, .. } = fallback else {
                    panic!("expected terminal fallback");
                };
                assert_eq!(your_color, expected);
                assert_eq!(opponent.is_some(), expected.is_some());
                assert_eq!(fallback, outcome);
            }
        }
    }

    #[test]
    fn unreadable_final_position_keeps_outcome_but_never_guesses_the_player() {
        let mut full = sample_full("e2e4 e7e5 invalid");
        full.rated = true;
        full.state.status = "resign".into();
        full.state.winner = GameWinner::Color(Color::Black);
        full.white.rating_diff = Some(-7);
        full.black.rating_diff = Some(0);
        full.white.name = Some("White Player".into());
        full.black.name = Some("Black Player".into());
        assert!(GameSession::from_game_full(&full, "my-id").is_err());
        for (id, expected_color, expected_diff, expected_opponent) in [
            ("my-id", Some("white"), Some(-7), Some("Black Player")),
            ("opponent-id", Some("black"), Some(0), Some("White Player")),
            ("unknown", None, None, None),
        ] {
            let message = GameSession::full_outcome_without_position(&full, id);
            let BackendMessage::FinalPositionUnavailable { game_id, outcome, your_color, opponent, review_supported, rated, .. } = message else {
                panic!("expected outcome without position");
            };
            assert_eq!(game_id, "g1");
            assert_eq!(outcome.result, "black");
            assert_eq!(outcome.reason, "White resigned");
            assert!(review_supported);
            assert_eq!(rated, Some(true));
            assert_eq!(outcome.rating_diff, expected_diff);
            assert_eq!(your_color, expected_color);
            assert_eq!(opponent.as_deref().and_then(|player| player.name.as_deref()), expected_opponent);
        }
        full.variant.key = "atomic".into();
        assert!(matches!(GameSession::full_outcome_without_position(&full, "my-id"),
            BackendMessage::FinalPositionUnavailable { review_supported: false, .. }));
    }

    #[test]
    fn casual_board_and_position_fallbacks_keep_the_result_without_a_rating_delta() {
        let mut full = sample_full("e2e4 e7e5");
        full.rated = false;
        full.white.rating_diff = Some(14);
        full.state.status = "resign".into();
        full.state.winner = GameWinner::Color(Color::White);
        let (session, board) = GameSession::from_game_full(&full, "my-id").unwrap();
        let BackendMessage::BoardState { rated: false, outcome: Some(result), .. } = board else {
            panic!("expected a Casual finished board");
        };
        assert_eq!(result.result, "white");
        assert_eq!(result.rating_diff, None);
        for message in [
            GameSession::full_outcome_without_position(&full, "my-id"),
            session.outcome_without_position(outcome(&full.state.status, full.state.winner), "my-id"),
        ] {
            let BackendMessage::FinalPositionUnavailable { rated: Some(false), outcome, .. } = message else {
                panic!("expected a Casual outcome without a position");
            };
            assert_eq!(outcome.result, "white");
            assert_eq!(outcome.rating_diff, None);
        }
    }

    // As Lichess writes a clock: 90 seconds as 1.5 minutes, under a minute
    // in seconds.
    #[test]
    fn a_part_minute_clock_reads_as_lichess_writes_it() {
        let mut full = sample_full("e2e4");
        for (initial, increment, text) in [(90_000, 0, "1.5 min + 0 sec/move"), (30_000, 1_000, "30 sec + 1 sec/move"),
            (180_000, 2_000, "3 min + 2 sec/move")]
        {
            let clock = full.clock.as_mut().unwrap();
            (clock.initial, clock.increment) = (initial, increment);
            assert!(game_details(&full).ends_with(text), "{}", game_details(&full));
        }
    }

    #[test]
    fn terminal_delta_uses_reconciled_casual_mode_for_the_result_and_description() {
        let mut full = sample_full("e2e4");
        full.rated = true;
        full.white.rating_diff = Some(8);
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();

        let mut terminal = full.state;
        terminal.moves.push_str(" e7e5");
        terminal.status = "resign".into();
        terminal.winner = GameWinner::Color(Color::White);
        session.rated = false;
        let reply = session.apply_state_update(terminal).unwrap();
        let BackendMessage::BoardState { rated: false, game_description, outcome: Some(result), .. } = reply else {
            panic!("expected a Casual finished board");
        };
        assert_eq!(game_description.as_ref(), "Casual Rapid • 10 min + 0 sec/move");
        assert_eq!(session.move_history, ["e4", "e5"]);
        assert_eq!(result.result, "white");
        assert_eq!(result.rating_diff, None);
        assert!(matches!(session.outcome_without_position(*result, "my-id"),
            BackendMessage::FinalPositionUnavailable { rated: Some(false), outcome, .. }
                if outcome.result == "white" && outcome.rating_diff.is_none()));
    }

    #[test]
    fn a_refused_finished_board_uses_only_verified_mode_and_side() {
        let game_id = "finished".to_owned();
        let cold = GameSession::refused_after_finish(game_id.clone(), None, None, false, None, "my-id");
        assert!(matches!(cold, BackendMessage::FinalPositionUnavailable {
            game_id: id, rated: None, outcome, review_supported: true, your_color: None, opponent: None, ..
        } if id == game_id && outcome.result == "unknown" && outcome.rating_diff.is_none()));

        let mut full = sample_full("e2e4");
        full.id = game_id.clone();
        full.rated = true;
        full.white.rating_diff = Some(8);
        full.variant.key = "fromPosition".into();
        let (session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let warm = GameSession::refused_after_finish(game_id.clone(), Some(&session), Some(false), false, None, "my-id");
        assert!(matches!(warm, BackendMessage::FinalPositionUnavailable {
            rated: Some(false), outcome, your_color: Some("white"), opponent: Some(_),
            review_requires_initial_fen: Some(true), ..
        } if outcome.result == "unknown" && outcome.rating_diff.is_none()));
        let unrelated = GameSession::refused_after_finish("another1".into(), Some(&session), None, false, None, "my-id");
        assert!(matches!(unrelated, BackendMessage::FinalPositionUnavailable { rated: None, your_color: None, .. }));
        let aborted = GameSession::refused_after_finish(game_id.clone(), None, Some(true), true, None, "my-id");
        assert!(matches!(aborted, BackendMessage::FinalPositionUnavailable {
            rated: Some(true), outcome, your_color: None, ..
        } if outcome.result == "aborted" && outcome.rating_diff.is_none()));
        // gameFinish named the result, so the refused board still has it.
        use crate::lichess::models::GameWinner::{Color as Won, Invalid, Missing};
        let result = |finish| match GameSession::refused_after_finish(game_id.clone(), None, None, false, Some(finish), "my-id") {
            BackendMessage::FinalPositionUnavailable { outcome, .. } => (outcome.result, outcome.reason),
            other => panic!("{other:?}"),
        };
        assert_eq!(result(("mate", Won(shakmaty::Color::White))), ("white".into(), "Checkmate".into()));
        assert_eq!(result(("resign", Won(shakmaty::Color::White))), ("white".into(), "Black resigned".into()));
        assert_eq!(result(("stalemate", Missing)), ("draw".into(), "Stalemate".into()));
        // An unreadable winner or an unfinished status settles nothing.
        assert_eq!(result(("resign", Invalid)), ("unknown".into(), "Result unavailable".into()));
        assert_eq!(result(("started", Missing)), ("unknown".into(), "Result unavailable".into()));
    }

    #[test]
    fn rated_abort_has_no_winner_or_rating_delta_with_or_without_a_position() {
        let mut full = sample_full("e2e4");
        full.rated = true;
        full.white.rating_diff = Some(14);
        full.state.status = "aborted".into();
        full.state.winner = GameWinner::Color(Color::Black);
        let (session, board) = GameSession::from_game_full(&full, "my-id").unwrap();
        let BackendMessage::BoardState { outcome: Some(result), rated: true, .. } = board else {
            panic!("expected a rated finished board");
        };
        for reply in [
            GameSession::full_outcome_without_position(&full, "my-id"),
            session.outcome_without_position(outcome(&full.state.status, full.state.winner), "my-id"),
        ] {
            let BackendMessage::FinalPositionUnavailable { outcome, rated: Some(true), .. } = reply else {
                panic!("expected a rated outcome without a position");
            };
            assert_eq!(outcome, result);
        }
        assert_eq!(result.result, "aborted");
        assert_eq!(result.reason, "Aborted");
        assert_eq!(result.rating_diff, None);
    }

    #[test]
    fn terminal_delta_carries_the_full_canonical_line_hash() {
        use crate::game::replay::{replay_export, review_line_hash};

        let mut full = sample_full("g1f3 g8f6 b1c3");
        let (mut session, opening) = GameSession::from_game_full(&full, "my-id").unwrap();
        let BackendMessage::BoardState { terminal_line_hash: None, position_id: initial_id, .. } = opening else {
            panic!("expected a full opening snapshot");
        };
        let (mut reconnected, mut snapshot) = GameSession::from_game_full(&full, "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut session, &mut snapshot);
        full.state.moves.push_str(" b8c6");
        full.state.status = "resign".into();
        let terminal = reconnected.apply_state_update(full.state).unwrap();
        let BackendMessage::BoardState {
            terminal_line_hash: Some(hash), position_history: None, appended_move: Some(last_move),
            previous_position_id: Some(previous_position_id), position_id, fen, ..
        } = terminal else { panic!("expected a terminal delta with the full line hash"); };
        assert_eq!(previous_position_id, initial_id);
        assert!(position_id.0 > initial_id.0 + 1);
        assert_eq!(&*last_move, "Nc6");
        let exact = replay_export(None, None, &["Nf3", "Nf6", "Nc3", "Nc6"]).unwrap();
        let prefix = replay_export(None, None, &["Nf3", "Nf6", "Nc3"]).unwrap();
        let transposed = replay_export(None, None, &["Nc3", "Nc6", "Nf3", "Nf6"]).unwrap();
        assert_eq!(exact.fens.last(), Some(&fen));
        assert_eq!(transposed.fens.last(), Some(&fen));
        assert_eq!(&*hash, review_line_hash(&exact.fens[0], &exact.moves));
        assert_ne!(&*hash, review_line_hash(&prefix.fens[0], &prefix.moves));
        assert_ne!(&*hash, review_line_hash(&transposed.fens[0], &transposed.moves));
    }

    #[test]
    fn history_is_full_on_load_then_appended_one_move_at_a_time() {
        let full = sample_full("e2e4");
        let (mut session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { move_history, position_history, appended_move, .. } => {
                assert_eq!(&*move_history.unwrap(), ["e4".to_string()]);
                assert_eq!(position_history.unwrap().len(), 2);
                assert_eq!(appended_move, None);
            }
            _ => panic!("expected BoardState"),
        }
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4 e7e5", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            // The common one-move advance sends neither array, just the new SAN.
            BackendMessage::BoardState { move_history, position_history, appended_move, .. } => {
                assert_eq!(move_history, None);
                assert_eq!(position_history, None);
                assert_eq!(appended_move.as_deref(), Some("e5"));
            }
            _ => panic!("expected BoardState"),
        }
        // The session still holds the whole line for the next full sync.
        assert_eq!(session.move_history, ["e4", "e5"]);
        assert_eq!(session.position_history.len(), 3);
    }

    #[test]
    fn a_non_appending_move_change_resends_the_whole_line() {
        // A takeback shrinks/diverges the move list rather than appending one move,
        // so it can't be an append -- the frontend gets a full sync instead.
        let full = sample_full("e2e4 e7e5");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null
        }))
        .unwrap();
        match session.apply_state_update(state).unwrap() {
            BackendMessage::BoardState { move_history, position_history, appended_move, .. } => {
                assert_eq!(&*move_history.unwrap(), ["e4".to_string()]);
                assert_eq!(position_history.unwrap().len(), 2);
                assert_eq!(appended_move, None);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn initial_check_travels_with_full_history_on_resume_and_takeback() {
        let mut full = sample_full("g7g6");
        full.variant.key = "fromPosition".into();
        full.initial_fen =
            "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2".into();
        let (mut session, initial) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert!(matches!(initial, BackendMessage::BoardState {
            initial_in_check: Some(true), in_check: false, review_requires_initial_fen: Some(true), ..
        }));
        assert!(matches!(GameSession::full_outcome_without_position(&full, "my-id"),
            BackendMessage::FinalPositionUnavailable { review_supported: true, review_requires_initial_fen: Some(true), .. }));
        let mut state = full.state;
        state.moves = "g7g6 h5f3".into();
        assert!(matches!(session.apply_state_update(state.clone()).unwrap(), BackendMessage::BoardState {
            initial_in_check: None, appended_move: Some(_), review_requires_initial_fen: Some(true), ..
        }));
        state.wtime -= 1_000;
        assert!(matches!(session.apply_state_update(state.clone()).unwrap(), BackendMessage::BoardState {
            initial_in_check: None, position_history: None, appended_move: None, ..
        }));
        assert!(matches!(session.board_state(), BackendMessage::BoardState {
            initial_in_check: Some(true), in_check: false, ..
        }));
        state.moves = "g7g6".into();
        assert!(matches!(session.apply_state_update(state).unwrap(), BackendMessage::BoardState {
            initial_in_check: Some(true), position_history: Some(ref fens), ..
        } if fens.len() == 2 && fens[0] == full.initial_fen));
    }

    #[test]
    fn capture_history_is_sparse_across_append_clock_and_takeback() {
        let full = sample_full("e2e4 d7d5");
        let (mut session, initial) = GameSession::from_game_full(&full, "my-id").unwrap();
        let wire = |message| serde_json::to_value(message).unwrap();
        assert_eq!(wire(initial)["capture_history"], serde_json::json!([]));
        let mut state = full.state;
        for (uci, piece) in [(" e4d5", "bP"), (" d8d5", "wP")] {
            state.moves.push_str(uci);
            let append = wire(session.apply_state_update(state.clone()).unwrap());
            assert_eq!(append["appended_capture"], piece);
            assert!(append.get("capture_history").is_none());
        }
        let resumed = wire(session.board_state());
        assert_eq!(resumed["capture_history"], serde_json::json!([
            {"ply": 3, "piece": "bP"}, {"ply": 4, "piece": "wP"}
        ]));
        assert!(resumed.get("appended_capture").is_none());
        state.btime -= 1_000;
        let clock = wire(session.apply_state_update(state.clone()).unwrap());
        assert!(clock.get("capture_history").is_none() && clock.get("appended_capture").is_none());

        state.moves = "e2e4 d7d5 e4d5".into();
        let takeback = wire(session.apply_state_update(state).unwrap());
        assert_eq!(takeback["capture_history"], serde_json::json!([{"ply": 3, "piece": "bP"}]));
        assert!(takeback.get("appended_capture").is_none());
    }

    #[test]
    fn a_clock_only_update_carries_no_history() {
        let full = sample_full("e2e4");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let mut state = session.state.clone();
        state.btime = 599_000;
        match session.apply_state_update(state).unwrap() {
            BackendMessage::BoardState { move_history, position_history, appended_move, .. } => {
                assert_eq!(move_history, None);
                assert_eq!(position_history, None);
                assert_eq!(appended_move, None);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn identical_move_list_updates_do_not_rebuild_position_history() {
        let full = sample_full("e2e4");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let history_ptr = session.position_history.as_ptr();
        let mut state = session.state.clone();
        state.btime = 599_000;
        session.apply_state_update(state).unwrap();
        assert_eq!(session.position_history.as_ptr(), history_ptr);
        assert_eq!(session.position_history.len(), 2);
    }

    #[test]
    fn accepted_move_advances_before_stream_confirmation_without_duplication() {
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let predicted = session.apply_accepted_move("", "e2e4").unwrap().unwrap();
        match predicted {
            BackendMessage::BoardState { turn, last_move, .. } => {
                assert_eq!(turn, "black");
                assert_eq!(*last_move.unwrap(), ("e2".to_string(), "e4".to_string()));
            }
            _ => panic!("expected BoardState"),
        }
        assert_eq!(session.move_history, ["e4"]);
        assert_eq!(session.position_history.len(), 2);

        let mut authoritative = session.state.clone();
        authoritative.wtime = 598_000;
        session.apply_state_update(authoritative).unwrap();
        assert_eq!(session.move_history, ["e4"]);
        assert_eq!(session.position_history.len(), 2);
    }

    #[test]
    fn only_an_authoritative_update_recovers_a_disconnected_board() {
        let full = sample_full("");
        let (mut session, initial) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert!(matches!(initial, BackendMessage::BoardState { game_stream_connected: true, .. }));

        session.mark_stream_disconnected();
        let predicted = session.apply_accepted_move("", "e2e4").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState { game_stream_connected: false, .. }));

        let mut invalid = session.state.clone();
        invalid.moves.push_str(" invalid");
        assert!(session.apply_state_update(invalid).is_err());
        assert!(matches!(
            session.board_state(),
            BackendMessage::BoardState { game_stream_connected: false, .. }
        ));

        let recovered = session.apply_state_update(session.state.clone()).unwrap();
        assert!(matches!(recovered, BackendMessage::BoardState { game_stream_connected: true, .. }));
    }

    #[test]
    fn an_old_frame_cannot_undo_a_prediction_but_a_later_takeback_can() {
        let full = sample_full("");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let initial = session.position_id;
        session.apply_accepted_move("", "e2e4").unwrap().unwrap();
        let accepted = session.position_id;
        assert_ne!(accepted, initial);

        assert!(session.apply_stream_update(full.state.clone()).unwrap().is_none());
        assert_eq!(session.state.moves, "e2e4");
        assert!(session.apply_stream_update(session.state.clone()).unwrap().is_some());
        assert_eq!(session.position_id, accepted);
        assert!(session.apply_stream_update(full.state).unwrap().is_some());
        assert!(session.state.moves.is_empty());
        assert_ne!(session.position_id, accepted);
        assert_ne!(session.position_id, initial);
    }

    #[test]
    fn position_id_changes_when_a_line_is_rewritten_to_the_same_fen() {
        let full = sample_full("g1f3 g8f6 b1c3 b8c6");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let original_id = session.position_id;
        let last_fen = session.position_history.last().unwrap().clone();
        let replacement = sample_full("b1c3 b8c6 g1f3 g8f6");
        let updated = session.apply_state_update(replacement.state).unwrap();
        let BackendMessage::BoardState { fen, position_id, .. } = updated else {
            panic!("expected BoardState");
        };
        assert_eq!(fen, last_fen);
        assert_ne!(position_id, original_id);
        assert_eq!(position_id, session.position_id);
    }

    #[test]
    fn a_terminal_stream_frame_is_authoritative_while_a_move_is_predicted() {
        let full = sample_full("");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.apply_accepted_move("", "e2e4").unwrap().unwrap();
        let mut terminal = full.state;
        terminal.status = "draw".into();

        let result = session.apply_stream_update(terminal).unwrap().unwrap();
        assert!(matches!(result, BackendMessage::BoardState { outcome: Some(_), .. }));
        assert!(session.state.moves.is_empty());
    }

    #[test]
    fn stream_releases_only_the_pending_move_after_a_valid_board_change() {
        let full = sample_full("");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let initial = session.position_id;
        let (preview, mut first) = session.begin_move("e2e4", Some(21)).unwrap();
        assert!(matches!(preview, BackendMessage::MovePreview { request_id: Some(21), .. }));
        assert!(session.begin_move("d2d4", Some(22)).is_err());
        let mut clock_update = full.state.clone();
        clock_update.wtime -= 1000;
        clock_update.bdraw = true;
        let board = session.apply_stream_update(clock_update).unwrap().unwrap();
        assert!(matches!(board,
            BackendMessage::BoardState { position_id, resolved_move_request_id: None, .. }
            if position_id == initial));
        let mut invalid = full.state.clone();
        invalid.moves = "invalid".into();
        assert!(session.apply_stream_update(invalid).is_err());
        assert_eq!(session.position_id, initial);
        assert_eq!(first.try_recv(), Err(oneshot::error::TryRecvError::Empty));

        let mut played = full.state;
        played.moves = "e2e4 e7e5".into();
        let board = session.apply_stream_update(played).unwrap().unwrap();
        assert!(matches!(board, BackendMessage::BoardState { resolved_move_request_id: Some(21), .. }));
        let (_, mut second) = session.begin_move("g1f3", Some(22)).unwrap();
        assert_eq!(first.try_recv(), Err(oneshot::error::TryRecvError::Closed));
        assert_eq!(second.try_recv(), Err(oneshot::error::TryRecvError::Empty));
        let accepted = session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        assert!(matches!(accepted, BackendMessage::BoardState { resolved_move_request_id: Some(22), .. }));
        assert_eq!(second.try_recv(), Err(oneshot::error::TryRecvError::Closed));
    }

    #[test]
    fn reconnect_keeps_pending_move_only_while_the_submitted_position_is_current() {
        let full = sample_full("");
        let (mut previous, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let (_, mut canceled) = previous.begin_move("e2e4", Some(21)).unwrap();
        let (mut reconnected, mut same) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert_ne!(reconnected.position_id, previous.position_id);
        reconnected.inherit_pending_requests(&mut previous, &mut same);
        assert!(matches!(same,
            BackendMessage::BoardState { position_id, resolved_move_request_id: None, .. }
            if position_id == previous.position_id && position_id == reconnected.position_id));
        assert_eq!(canceled.try_recv(), Err(oneshot::error::TryRecvError::Empty));

        let different = sample_full("d2d4 d7d5");
        let (mut replacement, mut changed) = GameSession::from_game_full(&different, "my-id").unwrap();
        replacement.inherit_pending_requests(&mut reconnected, &mut changed);
        assert!(matches!(changed,
            BackendMessage::BoardState { position_id, resolved_move_request_id: Some(21), .. }
            if position_id == replacement.position_id && position_id != reconnected.position_id));
        assert_eq!(canceled.try_recv(), Err(oneshot::error::TryRecvError::Closed));
    }

    #[test]
    fn a_resumed_takeback_says_whether_it_offers_or_declines() {
        use crate::protocol::GameAction;
        let pending = |action, accept| {
            let (mut session, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
            let _canceled = session.begin_game_action(GameActionRequest::new(action, Some(4)), accept).unwrap();
            serde_json::to_value(session.board_state()).unwrap()["pending_game_action"].clone()
        };
        assert_eq!(pending(GameAction::Takeback, Some(false)), serde_json::json!({"action": "Takeback", "request_id": 4, "accept": false}));
        assert_eq!(pending(GameAction::Draw, Some(true))["accept"], true);
        assert!(pending(GameAction::Resign, None).get("accept").is_none());
    }

    #[test]
    fn active_action_is_shared_with_resumed_boards_until_game_end() {
        use crate::protocol::GameAction;

        let full = sample_full("");
        let (mut previous, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let request = GameActionRequest { action: GameAction::AddTime, request_id: Some(21), seconds: Some(15) };
        let mut canceled = previous.begin_game_action(request, None).unwrap();
        assert!(previous.begin_game_action(request, None).is_none());
        assert!(matches!(previous.board_state(),
            BackendMessage::BoardState { pending_game_action: Some(current), .. } if current.request == request && current.accept.is_none()));

        let next = sample_full("e2e4");
        let (mut reconnected, mut snapshot) = GameSession::from_game_full(&next, "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut previous, &mut snapshot);
        assert!(matches!(snapshot,
            BackendMessage::BoardState { pending_game_action: Some(current), .. } if current.request == request && current.accept.is_none()));
        assert_eq!(canceled.try_recv(), Err(oneshot::error::TryRecvError::Empty));

        let mut terminal = next.state;
        terminal.status = "draw".into();
        let snapshot = reconnected.apply_state_update(terminal).unwrap();
        assert!(matches!(snapshot,
            BackendMessage::BoardState { outcome: Some(_), pending_game_action: None, .. }));
        assert_eq!(canceled.try_recv(), Err(oneshot::error::TryRecvError::Closed));
    }

    #[test]
    fn account_finish_cancels_pending_writes_without_consuming_the_final_board() {
        use crate::protocol::GameAction;

        let full = sample_full("");
        let (mut session, original) = GameSession::from_game_full(&full, "my-id").unwrap();
        let (_, mut move_cancel) = session.begin_move("e2e4", Some(11)).unwrap();
        let request = GameActionRequest { action: GameAction::AddTime, request_id: Some(12), seconds: Some(15) };
        let mut action_cancel = session.begin_game_action(request, None).unwrap();
        session.wait_for_final_position();
        assert_eq!(move_cancel.try_recv(), Err(oneshot::error::TryRecvError::Closed));
        assert_eq!(action_cancel.try_recv(), Err(oneshot::error::TryRecvError::Closed));
        assert!(session.begin_move("e2e4", Some(13)).is_err());
        assert!(session.begin_game_action(request, None).is_none());
        assert!(session.apply_accepted_move("", "e2e4").unwrap().is_none());
        let BackendMessage::BoardState { fen, position_id, .. } = original else { panic!("expected BoardState") };
        assert!(matches!(session.board_state(), BackendMessage::BoardState {
            fen: live_fen, position_id: live_id, awaiting_final_position: Some(true), pending_game_action: None,
            main_clock_paused: true, can_give_time: false, outcome: None, legal_moves, ..
        } if live_fen == fen && live_id == position_id && legal_moves.is_empty()));

        let mut terminal = full.state;
        terminal.moves = "f2f3 e7e5 g2g4 d8h4".into();
        terminal.status = "mate".into();
        terminal.winner = GameWinner::Color(Color::Black);
        let final_board = session.apply_stream_update(terminal).unwrap().unwrap();
        assert!(matches!(final_board, BackendMessage::BoardState {
            awaiting_final_position: None, outcome: Some(result), move_history: Some(moves), ..
        } if result.result == "black" && moves.last().is_some_and(|san| san == "Qh4#")));
    }

    #[test]
    fn offer_intents_follow_the_current_side_and_kind() {
        let full = sample_full("e2e4 e7e5");
        let (mut session, _) = GameSession::from_game_full(&full, "opponent-id").unwrap();
        let position_id = session.position_id;
        let request = |intent| OfferRequest {
            accept: matches!(intent, OfferIntent::Offer | OfferIntent::Accept),
            request_id: Some(14),
            offer_intent: Some(intent),
            expected_position_id: Some(position_id),
        };
        for action in [GameAction::Draw, GameAction::Takeback] {
            assert_eq!(session.validate_offer(action, request(OfferIntent::Offer)), Ok(()));
            assert_eq!(session.validate_offer(action, request(OfferIntent::Accept)), Err("Offer changed."));
        }

        let mut both = full.state;
        both.wdraw = true;
        both.wtakeback = true;
        session.apply_state_update(both.clone()).unwrap();
        for action in [GameAction::Draw, GameAction::Takeback] {
            assert_eq!(session.validate_offer(action, request(OfferIntent::Accept)), Ok(()));
            assert_eq!(session.validate_offer(action, request(OfferIntent::Decline)), Ok(()));
            assert_eq!(session.validate_offer(action, request(OfferIntent::Offer)), Err("Offer changed."));
        }
        assert_eq!(session.validate_offer(GameAction::Draw, request(OfferIntent::Cancel)), Err("Offer changed."));
        both.btakeback = true;
        session.apply_state_update(both).unwrap();
        assert_eq!(session.validate_offer(GameAction::Takeback, request(OfferIntent::Decline)), Err("Offer changed."));
        assert_eq!(session.validate_offer(GameAction::Takeback, request(OfferIntent::Cancel)), Ok(()));

        let mismatched = OfferRequest { accept: true, ..request(OfferIntent::Cancel) };
        assert_eq!(session.validate_offer(GameAction::Takeback, mismatched), Err("Invalid offer action."));
        session.mark_stream_disconnected();
        assert_eq!(session.validate_offer(GameAction::Takeback, request(OfferIntent::Cancel)),
            Err("Waiting for the game to reconnect."));
        let legacy = OfferRequest { offer_intent: None, expected_position_id: None, ..mismatched };
        assert_eq!(session.validate_offer(GameAction::Takeback, legacy), Ok(()));
    }

    #[test]
    fn move_preview_does_not_mutate_authoritative_session() {
        let full = sample_full("");
        let (session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let preview = session.preview_move("e2e4", None).unwrap();
        assert!(serde_json::to_value(&preview).unwrap().get("captured_piece").is_none());
        match preview {
            BackendMessage::MovePreview { turn, last_move, .. } => {
                assert_eq!(turn, "black");
                assert_eq!(*last_move.unwrap(), ("e2".to_string(), "e4".to_string()));
            }
            _ => panic!("expected MovePreview"),
        }
        assert!(session.state.moves.is_empty());
        assert!(session.move_history.is_empty());
        assert_eq!(session.position_history.len(), 1);
    }

    #[test]
    fn move_preview_and_confirmation_identify_the_same_capture() {
        for (initial, moves, uci, victim, color) in [
            ("startpos", "e2e4 d7d5", "e4d5", "bP", "white"),
            ("startpos", "e2e4 d7d5 e4d5", "d8d5", "wP", "black"),
            ("startpos", "e2e4 a7a6 e4e5 d7d5", "e5d6", "bP", "white"),
            ("k5rr/6P1/8/8/8/8/8/4K3 w - - 0 1", "", "g7h8n", "bR", "white"),
        ] {
            let mut full = sample_full(moves);
            full.initial_fen = initial.into();
            let (mut session, board) = GameSession::from_game_full(&full, "my-id").unwrap();
            let tray = format!("captured_by_{color}");
            let board = serde_json::to_value(board).unwrap();
            let confirmed = board[&tray].as_array().unwrap();
            let (preview, _canceled) = session.begin_move(uci, Some(42)).unwrap();
            let preview = serde_json::to_value(preview).unwrap();
            assert_eq!(preview["captured_piece"], victim);
            assert_eq!(preview["request_id"], 42);
            assert_eq!(session.state.moves, moves);
            assert_eq!(session.capture_history.len(), board["capture_history"].as_array().unwrap().len());

            let accepted = session.apply_accepted_move(moves, uci).unwrap().unwrap();
            let accepted = serde_json::to_value(accepted).unwrap();
            assert_eq!(accepted["fen"], preview["fen"]);
            assert_eq!(accepted["appended_capture"], victim);
            assert_eq!(accepted["resolved_move_request_id"], 42);
            let mut expected = confirmed.clone();
            expected.push(serde_json::json!(victim));
            assert_eq!(accepted[&tray], serde_json::json!(expected));
        }
    }

    #[test]
    fn try_move_accepts_a_cached_legal_move() {
        let full = sample_full("");
        let (session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let uci = session.try_move("e2", "e4", None).unwrap();
        assert_eq!(uci, "e2e4");
    }

    #[test]
    fn try_move_rejects_a_move_not_in_the_legal_cache() {
        let full = sample_full("");
        let (session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let result = session.try_move("e2", "e5", None);
        assert_eq!(result, Err("That move is not legal."));
    }

    #[test]
    fn try_move_waits_for_the_players_turn() {
        let (session, _msg) = GameSession::from_game_full(&sample_full("e2e4"), "my-id").unwrap();
        assert_eq!(session.try_move("e7", "e5", None), Err("It is not your turn."));
    }

    #[test]
    fn an_offer_made_against_an_older_board_is_refused() {
        let (session, _msg) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
        let request = OfferRequest {
            accept: true,
            request_id: Some(3),
            offer_intent: Some(OfferIntent::Offer),
            expected_position_id: Some(PositionId(session.position_id.0.wrapping_add(1))),
        };
        assert_eq!(session.validate_offer(GameAction::Draw, request), Err("Board changed."));
        let current = OfferRequest { expected_position_id: Some(session.position_id), ..request };
        assert_eq!(session.validate_offer(GameAction::Draw, current), Ok(()));
    }

    #[test]
    fn apply_state_update_advances_position_and_last_move() {
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4",
            "wtime": 598000,
            "btime": 600000,
            "winc": 0,
            "binc": 0,
            "status": "started",
            "winner": null
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            BackendMessage::BoardState { last_move, turn, .. } => {
                assert_eq!(*last_move.unwrap(), ("e2".to_string(), "e4".to_string()));
                assert_eq!(turn, "black");
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn your_color_is_black_when_my_id_matches_the_black_player() {
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "opponent-id").unwrap();
        match msg {
            BackendMessage::BoardState { your_color, .. } => assert_eq!(your_color, "black"),
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn your_color_defaults_to_white_when_my_id_matches_neither_side() {
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "someone-else").unwrap();
        match msg {
            BackendMessage::BoardState { your_color, your_color_unverified, .. } => {
                assert_eq!(your_color, "white");
                assert!(your_color_unverified);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn in_check_is_false_at_game_start() {
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { in_check, .. } => assert!(!in_check),
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn in_check_is_true_after_a_checking_move() {
        // Fool's Mate: 1. f3 e5 2. g4 Qh4#. `apply_state_update` replays the full
        // move list from `initial_fen` every time (matching how Lichess's real
        // `gameState.moves` field always carries the whole game so far, not a
        // delta), so the test just builds that running string up itself.
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let mut moves_so_far = String::new();
        let mut msg = None;
        for uci in ["f2f3", "e7e5", "g2g4", "d8h4"] {
            if !moves_so_far.is_empty() {
                moves_so_far.push(' ');
            }
            moves_so_far.push_str(uci);
            let state: GameState = serde_json::from_value(serde_json::json!({
                "moves": moves_so_far,
                "wtime": 600000,
                "btime": 600000,
                "winc": 0,
                "binc": 0,
                "status": "started",
                "winner": null
            }))
            .unwrap();
            msg = Some(session.apply_state_update(state).unwrap());
        }
        match msg.unwrap() {
            BackendMessage::BoardState { in_check, .. } => assert!(in_check),
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn both_player_names_and_ratings_are_read_from_their_sides() {
        let full: GameFull = serde_json::from_value(serde_json::json!({
            "type": "gameFull",
            "id": "g1",
            "variant": {"key": "standard", "name": "Standard"},
            "speed": "rapid",
            "rated": false,
            "initialFen": "startpos",
            "clock": {"initial": 600000, "increment": 0},
            "white": {"id": "my-id", "name": "MyName", "rating": 1500},
            "black": {"id": "opponent-id", "name": "OpponentName", "rating": 1600},
            "state": {
                "type": "gameState", "moves": "", "wtime": 600000, "btime": 600000,
                "winc": 0, "binc": 0, "status": "started", "winner": null
            }
        }))
        .unwrap();
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState {
                your_player,
                opponent_player,
                ..
            } => {
                assert_eq!(your_player.name.as_deref(), Some("MyName"));
                assert_eq!(your_player.rating, Some(1500));
                assert_eq!(your_player.id.as_deref(), Some("my-id"));
                assert_eq!(your_player.title, None);
                assert!(!your_player.provisional);
                assert_eq!(opponent_player.name.as_deref(), Some("OpponentName"));
                assert_eq!(opponent_player.rating, Some(1600));
                assert_eq!(opponent_player.id.as_deref(), Some("opponent-id"));
                assert_eq!(opponent_player.title, None);
                assert!(!opponent_player.provisional);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn initial_clock_ms_is_read_from_game_full_and_stays_fixed_across_updates() {
        let full = sample_full("");
        let (mut session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { initial_clock_ms, .. } => {
                assert_eq!(initial_clock_ms.as_deref(), Some(&600_000));
            }
            _ => panic!("expected BoardState"),
        }
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4", "wtime": 598000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            // Doesn't drift down with the live clock -- it's the fixed starting
            // allotment, not a re-read of the current remaining time.
            BackendMessage::BoardState { initial_clock_ms, .. } => {
                assert_eq!(initial_clock_ms.as_deref(), Some(&600_000));
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn the_board_names_the_games_speed_with_unlimited_apart() {
        let speed_of = |full: &GameFull| match GameSession::from_game_full(full, "my-id").unwrap().1 {
            BackendMessage::BoardState { speed, .. } => speed,
            _ => panic!("expected BoardState"),
        };
        let mut full = sample_full("");
        full.speed = Some("rapid".into());
        assert_eq!(speed_of(&full), "rapid");
        full.speed = Some("bullet".into());
        assert_eq!(speed_of(&full), "bullet");
        // Lichess calls both of these correspondence; lila tells them apart.
        full.clock = None;
        full.speed = Some("correspondence".into());
        full.days_per_turn = Some(3);
        assert_eq!(speed_of(&full), "correspondence");
        full.days_per_turn = None;
        assert_eq!(speed_of(&full), "unlimited");
        full.days_per_turn = Some(0);
        assert_eq!(speed_of(&full), "unlimited");
        // Without a known key, scalachess's estimate: limit + 40 x increment.
        for (initial, increment, expected) in [
            (15_000, 0, "ultraBullet"), (15_000, 1_000, "bullet"), (60_000, 2_000, "bullet"),
            (120_000, 1_000, "bullet"), (180_000, 0, "blitz"), (120_000, 2_000, "blitz"),
            (300_000, 3_000, "blitz"), (480_000, 0, "rapid"), (600_000, 5_000, "rapid"),
            (900_000, 10_000, "rapid"), (1_500_000, 0, "classical"), (1_800_000, 20_000, "classical"),
        ] {
            let mut clocked = sample_full("");
            clocked.speed = None;
            clocked.clock = Some(crate::lichess::models::Clock { initial, increment });
            assert_eq!(speed_of(&clocked), expected, "{initial}+{increment}");
            clocked.speed = Some("later".into());
            assert_eq!(speed_of(&clocked), expected, "{initial}+{increment} with an unknown key");
        }
        // The key is fixed for the game.
        let mut session = GameSession::from_game_full(&sample_full(""), "my-id").unwrap().0;
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4", "wtime": 598000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null
        }))
        .unwrap();
        let first = speed_of(&sample_full(""));
        assert!(matches!(session.apply_state_update(state).unwrap(), BackendMessage::BoardState { speed, .. } if speed == first));
    }

    #[test]
    fn correspondence_deadline_ages_only_the_confirmed_turn() {
        let mut full = sample_full("");
        full.clock = None;
        full.days_per_turn = Some(3);
        full.state.wtime = 90_061_000;
        full.state.btime = 259_200_000;
        let (mut session, initial) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert!(matches!(initial, BackendMessage::BoardState { correspondence_time_ms: Some(time), .. }
            if *time == 90_061_000));
        let aged = session.board_state_at(session.state_received_at + std::time::Duration::from_millis(2500));
        assert!(matches!(aged, BackendMessage::BoardState { correspondence_time_ms: Some(time), .. }
            if *time == 90_059_000));

        let predicted = session.apply_accepted_move("", "e2e4").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState { correspondence_time_ms: None, .. }));
        let mut confirmed = full.state;
        confirmed.moves = "e2e4".into();
        confirmed.btime -= 123_000;
        let board = session.apply_state_update(confirmed).unwrap();
        assert!(matches!(board, BackendMessage::BoardState { correspondence_time_ms: Some(time), .. }
            if *time == 259_077_000));
    }

    #[test]
    fn game_description_uses_stream_speed_and_time_control() {
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { game_description, game_details, .. } => {
                assert_eq!(game_description.as_ref(), "Casual Rapid • 10 min + 0 sec/move");
                assert_eq!(game_details.as_ref(), "Rapid • 10 min + 0 sec/move");
            }
            _ => panic!("expected BoardState"),
        }

        let mut full = sample_full("");
        full.speed = Some("correspondence".into());
        full.clock = None;
        full.days_per_turn = Some(3);
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { game_description, game_details, .. } => {
                assert_eq!(
                    game_description.as_ref(),
                    "Casual Correspondence • 3 days/move"
                );
                assert_eq!(game_details.as_ref(), "Correspondence • 3 days/move");
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn opponent_info_is_absent_without_error_when_the_payload_omits_it() {
        // AI opponents (and this crate's own defensive Option handling) may have
        // no name/rating at all -- shouldn't fail to parse or panic, just None.
        let full = sample_full("");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { opponent_player, .. } => {
                assert_eq!(opponent_player.name, None);
                assert_eq!(opponent_player.rating, None);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn ai_level_and_player_title_produce_structured_opponent_identity() {
        let mut full = sample_full("");
        full.black.ai_level = Some(3);
        full.black.id = None;
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState { opponent_player, your_player, .. } => {
                assert_eq!(opponent_player.name.as_deref(), Some("Stockfish level 3"));
                assert_eq!(opponent_player.ai_level, Some(3));
                assert_eq!(your_player.ai_level, None);
                let json = serde_json::to_value(&*opponent_player).unwrap();
                assert_eq!(json["ai_level"], 3);
                assert!(serde_json::to_value(&*your_player).unwrap().get("ai_level").is_none());
            }
            _ => panic!("expected BoardState"),
        }

        let mut full = sample_full("");
        full.black.name = Some("OpponentName".into());
        full.black.title = Some("GM".into());
        full.black.provisional = Some(true);
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState {
                opponent_player,
                ..
            } => {
                assert_eq!(opponent_player.name.as_deref(), Some("OpponentName"));
                assert_eq!(opponent_player.title.as_deref(), Some("GM"));
                assert!(opponent_player.provisional);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn cached_board_state_advances_only_the_active_clock() {
        let full = sample_full("e2e4 e7e5");
        let (session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let msg = session.board_state_at(
            session.state_received_at + std::time::Duration::from_millis(3_900),
        );
        match msg {
            BackendMessage::BoardState { white_time_ms, black_time_ms, .. } => {
                assert_eq!(white_time_ms, 597_000);
                assert_eq!(black_time_ms, 600_000);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn cached_first_move_deadline_ages_without_changing_either_main_clock() {
        use std::time::Duration;

        for moves in ["", "e2e4"] {
            let mut full = sample_full(moves);
            full.state.expiration = Some(crate::lichess::models::GameExpiration {
                idle_millis: 4_000,
                millis_to_move: 15_000,
            });
            let (session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
            for (age_ms, expected_deadline) in [(2_400, 9_000), (12_000, 0)] {
                let now = session.state_received_at + Duration::from_millis(age_ms);
                let BackendMessage::BoardState {
                    white_time_ms, black_time_ms, first_move_time_ms, main_clock_paused, ..
                } = session.board_state_at(now) else {
                    panic!("expected BoardState");
                };
                assert_eq!((white_time_ms, black_time_ms), (600_000, 600_000));
                assert_eq!(first_move_time_ms.as_deref(), Some(&expected_deadline));
                assert!(main_clock_paused);
            }
        }
    }

    fn swiss_opening(moves: &str, event: Option<PairedEvent>, expiration: bool) -> GameSession {
        let mut full = sample_full(moves);
        full.state.winc = 1_000;
        full.state.binc = 1_000;
        full.state.expiration = expiration.then_some(crate::lichess::models::GameExpiration {
            idle_millis: 4_000,
            millis_to_move: 15_000,
        });
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.paired_event = event;
        session
    }

    fn clocks(board: BackendMessage) -> (u64, u64, Option<u64>, bool) {
        let BackendMessage::BoardState {
            white_time_ms, black_time_ms, first_move_time_ms, main_clock_paused, ..
        } = board else {
            panic!("expected BoardState");
        };
        (white_time_ms, black_time_ms, first_move_time_ms.as_deref().copied(), main_clock_paused)
    }

    #[test]
    fn a_swiss_first_move_deadline_starts_the_movers_clock() {
        use std::time::Duration;

        // lila starts a Swiss game's clock at the deadline (RoundAsyncActor
        // NoStart) and aborts any other game; neither sends a frame.
        for moves in ["", "e2e4"] {
            let swiss = swiss_opening(moves, Some(PairedEvent::Swiss), true);
            let at = |ms| swiss.state_received_at + Duration::from_millis(ms);
            assert_eq!(clocks(swiss.board_state_at(at(10_000))), (600_000, 600_000, Some(1_000), true));
            let running = if moves.is_empty() { (597_500, 600_000) } else { (600_000, 597_500) };
            assert_eq!(clocks(swiss.board_state_at(at(13_500))), (running.0, running.1, None, false), "{moves:?}");

            for event in [None, Some(PairedEvent::Arena)] {
                let other = swiss_opening(moves, event, true);
                let late = other.state_received_at + Duration::from_millis(13_500);
                assert_eq!(clocks(other.board_state_at(late)), (600_000, 600_000, Some(0), true), "{event:?}");
            }
        }
    }

    #[test]
    fn a_clock_started_without_a_frame_runs_once_the_playing_list_shows_it() {
        use std::time::Duration;

        // A bulk pairing's startClocksAt, or an organizer's start-clocks
        // call: no deadline and no frame, but the playing list counts it.
        let mut session = swiss_opening("", None, false);
        assert!(session.needs_clock_start_probe());
        let read_at = session.state_received_at + Duration::from_millis(1_000);
        assert!(!session.observe_running_clock(599, read_at), "within rounding of the initial time");
        assert!(!session.observe_running_clock(600, read_at));
        assert_eq!(clocks(session.board_state_at(read_at)), (600_000, 600_000, None, true));
        assert!(session.observe_running_clock(590, read_at));
        assert!(!session.needs_clock_start_probe(), "asked once");
        assert_eq!(clocks(session.board_state_at(read_at)), (590_000, 600_000, None, false));
        let later = read_at + Duration::from_millis(3_000);
        assert_eq!(clocks(session.board_state_at(later)), (587_000, 600_000, None, false));
        // The move pays for the time since the clock started, and its
        // increment, as after a Swiss deadline.
        let (preview, _canceled) = session.begin_move("e2e4", Some(8)).unwrap();
        let BackendMessage::MovePreview { white_time_ms, black_time_ms, .. } = preview else {
            panic!("expected MovePreview");
        };
        assert!((591_900..=592_000).contains(&white_time_ms), "{white_time_ms}");
        assert_eq!(black_time_ms, 600_000);

        // Measured from the held clock: time added before the start raises
        // it (lila's moretime), so a reading under the initial time but not
        // under the held clock is a clock still standing.
        let mut added = swiss_opening("", None, false);
        added.state.wtime = 615_000;
        let read_at = added.state_received_at + Duration::from_millis(5_000);
        assert!(!added.observe_running_clock(614, read_at));
        assert!(added.observe_running_clock(612, read_at));
        assert_eq!(clocks(added.board_state_at(read_at + Duration::from_millis(1_000))).0, 611_000);

        // A 0+5 clock: gameFull's initial is 0 (BotJsonView limit.millis),
        // while lila starts the clocks from the increment (initTime).
        let mut full = sample_full("");
        full.clock.as_mut().unwrap().initial = 0;
        full.clock.as_mut().unwrap().increment = 5_000;
        (full.state.wtime, full.state.btime, full.state.winc, full.state.binc) = (5_000, 5_000, 5_000, 5_000);
        let (mut no_base, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert!(no_base.needs_clock_start_probe());
        let read_at = no_base.state_received_at + Duration::from_millis(2_000);
        assert!(!no_base.observe_running_clock(4, read_at), "within rounding of the held clock");
        assert!(no_base.observe_running_clock(3, read_at));
        assert_eq!(clocks(no_base.board_state_at(read_at + Duration::from_millis(1_000))).0, 2_000);

        // Nothing to ask on the opponent's turn, after both first moves, with
        // a deadline, or once a Swiss deadline has started the clock.
        let turn = swiss_opening("e2e4", None, false);
        assert!(!turn.needs_clock_start_probe());
        let both = swiss_opening("e2e4 e7e5", None, false);
        assert!(!both.needs_clock_start_probe());
        let mut deadline = swiss_opening("", None, true);
        assert!(!deadline.needs_clock_start_probe());
        assert!(!deadline.observe_running_clock(590, read_at));
        let swiss = swiss_opening("", Some(PairedEvent::Swiss), false);
        assert!(!swiss.needs_clock_start_probe());
        // Nor once the account's first move is shown, before Lichess echoes it.
        let mut moving = swiss_opening("", None, false);
        let _ = moving.begin_move("e2e4", Some(9)).unwrap();
        assert!(moving.apply_accepted_move("", "e2e4").unwrap().is_some());
        assert!(!moving.needs_clock_start_probe());
    }

    #[test]
    fn a_swiss_opening_without_a_deadline_has_a_running_clock() {
        use std::time::Duration;

        // A reconnect after the deadline: the clock runs, so no expiration.
        for moves in ["", "e2e4"] {
            let swiss = swiss_opening(moves, Some(PairedEvent::Swiss), false);
            let later = swiss.state_received_at + Duration::from_millis(3_400);
            let running = if moves.is_empty() { (597_000, 600_000) } else { (600_000, 597_000) };
            assert_eq!(clocks(swiss.board_state_at(later)), (running.0, running.1, None, false), "{moves:?}");

            let casual = swiss_opening(moves, None, false);
            let later = casual.state_received_at + Duration::from_millis(3_400);
            assert_eq!(clocks(casual.board_state_at(later)), (600_000, 600_000, None, true), "{moves:?}");
        }
    }

    #[test]
    fn a_move_after_a_swiss_deadline_pays_for_the_time_since_it() {
        use std::time::Duration;

        // A running clock charges the move and adds the increment at any ply.
        let mut session = swiss_opening("", Some(PairedEvent::Swiss), true);
        session.state_received_at -= Duration::from_millis(13_000);
        let (preview, _canceled) = session.begin_move("e2e4", Some(8)).unwrap();
        let BackendMessage::MovePreview { white_time_ms, black_time_ms, .. } = preview else {
            panic!("expected MovePreview");
        };
        assert!((598_900..=599_000).contains(&white_time_ms), "{white_time_ms}");
        assert_eq!(black_time_ms, 600_000);

        let (white, black, deadline, paused) = clocks(session.apply_accepted_move("", "e2e4").unwrap().unwrap());
        assert!((598_900..=599_000).contains(&white), "{white}");
        assert_eq!((black, deadline, paused), (600_000, None, false));
        let later = session.state_received_at + Duration::from_millis(3_000);
        let (white_later, black, _, paused) = clocks(session.board_state_at(later));
        assert_eq!((white_later, black, paused), (white, 597_000, false));
    }

    #[test]
    fn a_swiss_move_sent_before_the_deadline_keeps_its_pause() {
        use std::time::Duration;

        let mut session = swiss_opening("", Some(PairedEvent::Swiss), true);
        session.state_received_at -= Duration::from_millis(5_000);
        let _ = session.begin_move("e2e4", Some(8)).unwrap();
        let accepted = clocks(session.apply_accepted_move("", "e2e4").unwrap().unwrap());
        assert_eq!(accepted, (600_000, 600_000, None, true));
        let past_deadline = session.state_received_at + Duration::from_millis(20_000);
        assert_eq!(clocks(session.board_state_at(past_deadline)), (600_000, 600_000, None, true));
    }

    // lila's Rewind drops the draw offers from the ply it goes back to on,
    // that one included, and keeps a standing offer's flag without its ply;
    // a reconnect or a reopened board after it agrees with the live stream.
    #[test]
    fn takebacks_forget_draw_offers_as_lichess_does_however_the_board_learns_of_them() {
        let frame = |moves: &str, wdraw: bool, wtakeback: bool| GameState {
            moves: moves.into(), wdraw, wtakeback, ..sample_full("").state
        };
        let offers = |board: &BackendMessage| match board {
            BackendMessage::BoardState { can_offer_draw, .. } => *can_offer_draw,
            other => panic!("{other:?}"),
        };
        let session = |moves: &str| GameSession::from_game_full(&sample_full(moves), "my-id").unwrap();

        // Offered at ply 2, declined at ply 4, then taken back to ply 2.
        let (mut live, _) = session("e2e4 e7e5");
        live.apply_stream_update(frame("e2e4 e7e5", true, false)).unwrap();
        live.apply_stream_update(frame("e2e4 e7e5 g1f3", true, false)).unwrap();
        live.apply_stream_update(frame("e2e4 e7e5 g1f3 b8c6", false, false)).unwrap();
        assert_eq!(live.own_draw_offer_plies, [2]);
        let mut away = live.clone_for_test("e2e4 e7e5 g1f3 b8c6");
        let memory = away.memory();
        let board = live.apply_stream_update(frame("e2e4 e7e5", false, false)).unwrap().unwrap();
        assert!(live.own_draw_offer_plies.is_empty() && offers(&board));
        let (mut reconnected, mut board) = session("e2e4 e7e5");
        reconnected.inherit_pending_requests(&mut away, &mut board);
        assert!(reconnected.own_draw_offer_plies.is_empty() && offers(&board), "{:?}", reconnected.own_draw_offer_plies);
        let (mut reopened, _) = session("e2e4 e7e5");
        reopened.recall(&memory);
        assert!(reopened.own_draw_offer_plies.is_empty() && offers(&reopened.board_state()));
        // Without a takeback an offer at the board's own ply stays.
        let (mut same, mut board) = session("e2e4 e7e5 g1f3 b8c6");
        let mut away = live.clone_for_test("e2e4 e7e5 g1f3 b8c6");
        away.own_draw_offer_plies = vec![4];
        same.inherit_pending_requests(&mut away, &mut board);
        assert_eq!(same.own_draw_offer_plies, [4]);
        let (mut reopened, _) = session("e2e4 e7e5 g1f3 b8c6");
        reopened.recall(&away.memory());
        assert_eq!(reopened.own_draw_offer_plies, [4]);

        // An offer standing through our takeback is not made again, so
        // another may follow once the opponent's move declines it.
        let (mut live, _) = session("e2e4 e7e5");
        live.apply_stream_update(frame("e2e4 e7e5", true, false)).unwrap();
        live.apply_stream_update(frame("e2e4 e7e5 g1f3", true, false)).unwrap();
        let mut away = live.clone_for_test("e2e4 e7e5 g1f3");
        away.state.wdraw = true;
        live.apply_stream_update(frame("e2e4 e7e5", true, false)).unwrap();
        assert!(live.own_draw_offer_plies.is_empty());
        live.apply_stream_update(frame("e2e4 e7e5 g1f3", true, false)).unwrap();
        let board = live.apply_stream_update(frame("e2e4 e7e5 g1f3 b8c6", false, false)).unwrap().unwrap();
        assert!(live.own_draw_offer_plies.is_empty() && offers(&board));
        // The same seen only by a reconnect's snapshot, its flag still set.
        let (mut reconnected, mut board) = GameSession::from_game_full(&GameFull {
            state: frame("e2e4 e7e5", true, false), ..sample_full("e2e4 e7e5")
        }, "my-id").unwrap();
        assert_eq!(reconnected.own_draw_offer_plies, [2], "a snapshot alone reads the flag as an offer");
        reconnected.inherit_pending_requests(&mut away, &mut board);
        assert!(reconnected.own_draw_offer_plies.is_empty(), "{:?}", reconnected.own_draw_offer_plies);
        // An offer made at the rewound ply after a takeback, from no flag, is new.
        let (mut fresh, mut board) = GameSession::from_game_full(&GameFull {
            state: frame("e2e4 e7e5", true, false), ..sample_full("e2e4 e7e5")
        }, "my-id").unwrap();
        let mut unflagged = live.clone_for_test("e2e4 e7e5 g1f3");
        fresh.inherit_pending_requests(&mut unflagged, &mut board);
        assert_eq!(fresh.own_draw_offer_plies, [2]);
    }

    // A proposal of ours a reconnect no longer shows, with no takeback, was
    // declined while the stream was away: Lichess counts it (Takebacker.no).
    #[test]
    fn a_takeback_declined_while_the_stream_was_away_counts_on_reconnect() {
        let proposal = GameState { moves: "e2e4 e7e5 g1f3 b8c6".into(), wtakeback: true, ..sample_full("").state };
        let takeback = |board: &BackendMessage| match board {
            BackendMessage::BoardState { can_offer_takeback, .. } => *can_offer_takeback,
            other => panic!("{other:?}"),
        };
        let (mut previous, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        previous.apply_stream_update(proposal.clone()).unwrap();
        previous.mark_stream_disconnected();
        let (mut reconnected, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        reconnected.carry_takeback_declines(previous.takeback_declines, previous.ply_count());
        let mut board = reconnected.board_state();
        assert!(takeback(&board));
        reconnected.inherit_pending_requests(&mut previous, &mut board);
        assert_eq!(reconnected.takeback_declines.count, 1);
        assert!(!takeback(&board), "the board waits as the live stream's would");
        // Still standing, or accepted (fewer plies): nothing is declined.
        let (mut previous, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        previous.apply_stream_update(proposal).unwrap();
        let (mut standing, mut board) = GameSession::from_game_full(&GameFull {
            state: GameState { moves: "e2e4 e7e5 g1f3 b8c6".into(), wtakeback: true, ..sample_full("").state },
            ..sample_full("e2e4 e7e5 g1f3 b8c6")
        }, "my-id").unwrap();
        standing.inherit_pending_requests(&mut previous, &mut board);
        assert_eq!(standing.takeback_declines.count, 0);
        let (mut accepted, mut board) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
        accepted.inherit_pending_requests(&mut previous, &mut board);
        assert_eq!(accepted.takeback_declines.count, 0);
    }

    #[test]
    fn a_later_board_recalls_what_lichess_keeps_but_never_streams() {
        // Offered a draw at ply 4 and declined a takeback, then a takeback
        // back to ply 1, where the clock keeps running (Rewind).
        let (mut first, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        first.mark_draw_offered();
        first.takeback_declines.decline(boot_clock::now());
        let memory = first.memory();

        // A snapshot after leaving the board knows none of it.
        let (mut back, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        assert!(back.own_draw_offer_plies.is_empty());
        back.recall(&memory);
        assert_eq!(back.own_draw_offer_plies, [4]);
        assert_eq!(back.takeback_declines, first.takeback_declines);
        // A takeback accepted meanwhile reset Lichess's count of declines.
        let (mut accepted, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
        accepted.recall(&memory);
        assert_eq!(accepted.takeback_declines, TakebackDeclines::default());
        let (mut reconnected, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
        reconnected.carry_takeback_declines(first.takeback_declines, first.ply_count());
        assert_eq!(reconnected.takeback_declines, TakebackDeclines::default());

        let mut rewound_first = first.clone_for_test("e2e4");
        rewound_first.clock_started = true;
        let (mut rewound, _) = GameSession::from_game_full(&sample_full("e2e4"), "my-id").unwrap();
        assert!(!rewound.clock_started);
        rewound.recall(&rewound_first.memory());
        assert!(rewound.clock_started, "the clock kept running");
        assert!(rewound.own_draw_offer_plies.is_empty(), "the takeback removed the offer");

        // Another game, or another start under the same id, recalls nothing.
        let mut other = memory.clone();
        other.game_id = "g2".into();
        let (mut fresh, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        fresh.recall(&other);
        let mut moved = memory.clone();
        moved.start = "8/8/8/8/8/8/8/K6k w - - 0 1".into();
        fresh.recall(&moved);
        assert!(fresh.own_draw_offer_plies.is_empty());
        assert_eq!(fresh.takeback_declines, TakebackDeclines::default());
    }

    #[test]
    fn opening_predictions_keep_the_pause_until_the_stream_confirms_the_clocks() {
        use std::time::Duration;

        for (moves, played, confirmed_moves) in [
            ("", "e2e4", "e2e4"),
            ("e2e4", "e7e5", "e2e4 e7e5"),
        ] {
            let mut full = sample_full(moves);
            full.state.winc = 2_000;
            full.state.binc = 2_000;
            full.state.expiration = Some(crate::lichess::models::GameExpiration {
                idle_millis: 4_000,
                millis_to_move: 15_000,
            });
            let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
            session.state_received_at -= Duration::from_secs(5);
            let (preview, _canceled) = session.begin_move(played, Some(8)).unwrap();
            let BackendMessage::MovePreview { white_time_ms, black_time_ms, .. } = preview else {
                panic!("expected MovePreview");
            };
            assert_eq!((white_time_ms, black_time_ms), (600_000, 600_000));

            let accepted = session.apply_accepted_move(moves, played).unwrap().unwrap();
            assert!(matches!(accepted, BackendMessage::BoardState {
                resolved_move_request_id: Some(8), first_move_time_ms: None,
                main_clock_paused: true, white_time_ms: 600_000, black_time_ms: 600_000, ..
            }));
            assert!(session.apply_stream_update(full.state.clone()).unwrap().is_none());
            let now = session.state_received_at + Duration::from_secs(3);
            assert!(matches!(session.board_state_at(now), BackendMessage::BoardState {
                first_move_time_ms: None, main_clock_paused: true,
                white_time_ms: 600_000, black_time_ms: 600_000, ..
            }));

            let mut confirmed = full.state;
            confirmed.moves = confirmed_moves.to_owned();
            let still_paused = moves.is_empty();
            if still_paused {
                confirmed.expiration.as_mut().unwrap().idle_millis = 1_000;
            } else {
                confirmed.expiration = None;
            }
            session.apply_stream_update(confirmed).unwrap().unwrap();
            let now = session.state_received_at + Duration::from_secs(2);
            let BackendMessage::BoardState {
                white_time_ms, black_time_ms, first_move_time_ms, main_clock_paused, ..
            } = session.board_state_at(now) else {
                panic!("expected confirmed BoardState");
            };
            assert_eq!(main_clock_paused, still_paused);
            assert_eq!(black_time_ms, 600_000);
            if still_paused {
                assert_eq!(white_time_ms, 600_000);
                assert_eq!(first_move_time_ms.as_deref(), Some(&12_000));
            } else {
                assert_eq!(white_time_ms, 598_000);
                assert!(first_move_time_ms.is_none());
            }
        }
    }

    #[test]
    fn unsupported_variants_fail_with_the_variant_name() {
        let mut full = sample_full("");
        full.variant = crate::lichess::models::Variant {
            key: "atomic".into(),
            name: "Atomic".into(),
        };
        let error = GameSession::from_game_full(&full, "my-id").err().unwrap();
        assert_eq!(error.to_string(), "Atomic games are not supported yet");
    }

    #[test]
    fn draw_offer_from_black_surfaces_as_opponent_offer_when_you_are_white() {
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null, "bdraw": true
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            BackendMessage::BoardState { draw_offered_by_opponent, takeback_offered_by_opponent, .. } => {
                assert!(draw_offered_by_opponent);
                assert!(!takeback_offered_by_opponent);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn own_draw_offer_does_not_surface_as_an_opponent_offer() {
        // wdraw=true means *you* (white here) offered -- shouldn't flip
        // draw_offered_by_opponent, or a client would show "accept/decline"
        // buttons for its own outgoing offer.
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null, "wdraw": true
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            BackendMessage::BoardState {
                draw_offered_by_opponent,
                draw_offered_by_you,
                can_offer_draw,
                ..
            } => {
                assert!(!draw_offered_by_opponent);
                assert!(draw_offered_by_you);
                assert!(!can_offer_draw);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn your_standing_takeback_holds_moves_while_the_stream_is_down() {
        let full = sample_full("e2e4 e7e5");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let frame = |wtakeback: bool| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": "e2e4 e7e5", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "wtakeback": wtakeback,
        })).unwrap();
        session.apply_state_update(frame(true)).unwrap();
        // Connected, an accept would show before the move could cross it.
        assert!(session.try_move("g1", "f3", None).is_ok());
        session.mark_stream_disconnected();
        assert_eq!(session.try_move("g1", "f3", None), Err("Wait for the board to show whether your takeback was accepted."));
        // With no offer of yours standing, a move goes as usual.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.apply_state_update(frame(false)).unwrap();
        session.mark_stream_disconnected();
        assert!(session.try_move("g1", "f3", None).is_ok());
    }

    #[test]
    fn takeback_offer_is_relative_to_your_color_when_playing_black() {
        let full = sample_full("");
        // "opponent-id" is black in sample_full(), so playing as "opponent-id" means
        // you're black and white's wtakeback flag is the *opponent's* offer.
        let (mut session, _msg) = GameSession::from_game_full(&full, "opponent-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null, "wtakeback": true
        }))
        .unwrap();
        let msg = session.apply_state_update(state).unwrap();
        match msg {
            BackendMessage::BoardState { takeback_offered_by_opponent, .. } => assert!(takeback_offered_by_opponent),
            _ => panic!("expected BoardState"),
        }
    }

    // A token Lichess refused add-time for keeps the gift off the board.
    #[test]
    fn a_refused_time_gift_is_not_offered_again() {
        let full = sample_full("e2e4");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let can_give_time = |session: &GameSession| match session.board_update() {
            BackendMessage::BoardState { can_give_time, .. } => can_give_time,
            other => panic!("{other:?}"),
        };
        assert!(can_give_time(&session));
        session.give_time_refused = true;
        assert!(!can_give_time(&session));
    }

    #[test]
    fn action_availability_tracks_move_count_and_game_kind() {
        let full = sample_full("e2e4");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState {
                can_abort,
                can_offer_draw,
                can_offer_takeback,
                can_give_time,
                ..
            } => {
                assert!(can_abort);
                assert!(!can_offer_draw);
                assert!(!can_offer_takeback);
                assert!(can_give_time);
            }
            _ => panic!("expected BoardState"),
        }

        let full = sample_full("e2e4 e7e5");
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState {
                can_abort,
                can_offer_draw,
                can_offer_takeback,
                ..
            } => {
                assert!(!can_abort);
                assert!(can_offer_draw);
                assert!(can_offer_takeback);
            }
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn berserk_is_available_until_both_players_have_moved() {
        let berserk = |moves: &str, initial_fen: Option<&str>, player: &str| {
            let mut full = sample_full(moves);
            full.tournament_id = Some("arena-id".into());
            if let Some(fen) = initial_fen {
                full.variant.key = "fromPosition".into();
                full.initial_fen = fen.into();
            }
            match GameSession::from_game_full(&full, player).unwrap().1 {
                BackendMessage::BoardState { can_berserk, .. } => can_berserk,
                _ => panic!("expected BoardState"),
            }
        };
        // Lichess allows it to either player until both have moved.
        for player in ["my-id", "opponent-id"] {
            assert!(berserk("", None, player), "{player}");
            assert!(berserk("e2e4", None, player), "{player}");
            assert!(!berserk("e2e4 e7e5", None, player), "{player}");
        }
        // A start with Black to move: Black's move is the first.
        const BLACK_FIRST: &str = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1";
        for player in ["my-id", "opponent-id"] {
            assert!(berserk("e7e5", Some(BLACK_FIRST), player), "{player}");
            assert!(!berserk("e7e5 g1f3", Some(BLACK_FIRST), player), "{player}");
        }

        let mut full = sample_full("e2e4");
        full.tournament_id = Some("arena-id".into());
        let (mut black_session, _) = GameSession::from_game_full(&full, "opponent-id").unwrap();

        black_session.mark_berserked();
        match black_session.board_state() {
            BackendMessage::BoardState { can_berserk, .. } => assert!(!can_berserk),
            _ => panic!("expected BoardState"),
        }

        // Not with increment alone (Clock.Config.berserkable), nor in an arena
        // made without berserk.
        let can_berserk = |session: &GameSession| matches!(session.board_state(),
            BackendMessage::BoardState { can_berserk: true, .. });
        let mut arena = sample_full("");
        arena.tournament_id = Some("arena-id".into());
        let (mut session, _) = GameSession::from_game_full(&arena, "my-id").unwrap();
        assert!(can_berserk(&session));
        session.berserk_refused = true;
        assert!(!can_berserk(&session), "a no-berserk arena");
        let mut increment_only = arena.clone();
        increment_only.clock.as_mut().unwrap().initial = 0;
        (increment_only.state.wtime, increment_only.state.btime) = (2_000, 2_000);
        (increment_only.state.winc, increment_only.state.binc) = (2_000, 2_000);
        increment_only.clock.as_mut().unwrap().increment = 2_000;
        assert!(!can_berserk(&GameSession::from_game_full(&increment_only, "my-id").unwrap().0), "0+2");
    }

    // After a restart the snapshot's clock is the only record of a berserk:
    // Lichess shows the initial time less the penalty until both have moved.
    #[test]
    fn a_rebuilt_session_remembers_the_players_own_berserk() {
        let rebuilt = |moves: &str, wtime: u64, btime: u64, increment: u64| {
            let mut full = sample_full(moves);
            full.tournament_id = Some("arena-id".into());
            (full.state.wtime, full.state.btime, full.state.winc, full.state.binc) = (wtime, btime, increment, increment);
            full.clock.as_mut().unwrap().increment = increment;
            let (session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
            let BackendMessage::BoardState { can_berserk, .. } = msg else { panic!("expected BoardState") };
            (session.berserked, can_berserk)
        };
        assert_eq!(rebuilt("", 300_000, 600_000, 0), (true, false));
        assert_eq!(rebuilt("e2e4", 300_000, 600_000, 0), (true, false));
        // The opponent's berserk is theirs; a full clock is no berserk.
        assert_eq!(rebuilt("e2e4", 600_000, 300_000, 0), (false, true));
        assert_eq!(rebuilt("", 600_000, 600_000, 0), (false, true));
        // Once both have moved the clock runs, and berserk is over anyway.
        assert_eq!(rebuilt("e2e4 e7e5", 290_000, 600_000, 0), (false, false));
        // A berserk with no penalty (a limit under 40 increments) is unseen.
        assert_eq!(rebuilt("", 600_000, 600_000, 20_000), (false, true));
        assert_eq!(rebuilt("", 300_000, 600_000, 15_000), (true, false));
        let mut unknown = sample_full("");
        unknown.tournament_id = Some("arena-id".into());
        unknown.state.wtime = 300_000;
        assert!(!GameSession::from_game_full(&unknown, "someone-else").unwrap().0.berserked, "guessed side");
        let mut casual = sample_full("");
        casual.state.wtime = 300_000;
        assert!(!GameSession::from_game_full(&casual, "my-id").unwrap().0.berserked, "no arena");
    }

    #[test]
    fn cached_board_state_tracks_the_latest_stream_update() {
        let full = sample_full("");
        let (mut session, _msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        let state: GameState = serde_json::from_value(serde_json::json!({
            "moves": "e2e4", "wtime": 598000, "btime": 600000, "winc": 0, "binc": 0,
            "status": "started", "winner": null
        }))
        .unwrap();
        session.apply_state_update(state).unwrap();
        match session.board_state() {
            BackendMessage::BoardState { last_move, white_time_ms, turn, .. } => {
                assert_eq!(*last_move.unwrap(), ("e2".into(), "e4".into()));
                assert_eq!(white_time_ms, 598_000);
                assert_eq!(turn, "black");
            }
            _ => panic!("expected BoardState"),
        }
    }

    // (can_abort, can_offer_draw, can_offer_takeback, can_give_time)
    fn actions(session: &GameSession) -> (bool, bool, bool, bool) {
        match session.board_state() {
            BackendMessage::BoardState { can_abort, can_offer_draw, can_offer_takeback, can_give_time, .. } =>
                (can_abort, can_offer_draw, can_offer_takeback, can_give_time),
            _ => panic!("expected BoardState"),
        }
    }

    #[test]
    fn rated_games_hide_takeback_but_allow_time_gifts() {
        let mut full = sample_full("e2e4 e7e5");
        full.rated = true;
        let (session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        // Lichess's add-time endpoint forces past preferences (Round.apiAddTime).
        assert_eq!(actions(&session), (false, true, false, true));
    }

    // Takebacker.isAllowedByPrefs: both players' preferences must allow it,
    // always or in casual games only. Only the account's own is known.
    #[test]
    fn takebacks_follow_the_accounts_own_preference() {
        let takeback = |rated: bool, preference: Option<u8>| {
            let mut full = sample_full("e2e4 e7e5");
            full.rated = rated;
            let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
            session.takeback_preference = preference;
            actions(&session).2
        };
        for (preference, rated, casual) in [
            (None, false, true), (Some(1), false, false), (Some(2), false, true), (Some(3), true, true),
        ] {
            assert_eq!((takeback(true, preference), takeback(false, preference)), (rated, casual), "{preference:?}");
        }
    }

    // A challenge's rules, kept from the challenge: lila Game.abortableByUser,
    // BotPlayer.resign, Game.rulePreventsDraw and Rematcher.couldRematch.
    #[test]
    fn a_challenges_rules_limit_what_the_board_offers() {
        let rules = ChallengeRules::from_keys(["noAbort", "noEarlyDraw", "noRematch", "noGiveTime", "future"]);
        assert_eq!(rules, ChallengeRules { no_abort: true, no_rematch: true, no_early_draw: true });
        let shuffle = |plies: usize| ["g1f3", "g8f6", "f3g1", "f6g8"].iter().cycle().take(plies)
            .copied().collect::<Vec<_>>().join(" ");
        let board = |plies: usize, rules: ChallengeRules| {
            let (mut session, _) = GameSession::from_game_full(&sample_full(&shuffle(plies)), "my-id").unwrap();
            session.rules = rules;
            let resign_unavailable = matches!(session.board_state(),
                BackendMessage::BoardState { resign_unavailable: true, .. });
            (actions(&session), resign_unavailable)
        };
        let ((can_abort, _, _, can_give_time), resign_unavailable) = board(0, rules);
        assert_eq!((can_abort, resign_unavailable, can_give_time), (false, true, true), "neither abort nor resign");
        assert!(!board(0, ChallengeRules::default()).1);
        let ((can_abort, can_offer_draw, ..), resign_unavailable) = board(2, rules);
        assert_eq!((can_abort, resign_unavailable, can_offer_draw), (false, false, false));
        assert!(!board(58, rules).0.1, "no draw before ply 60");
        assert!(board(60, rules).0.1);
        assert!(board(2, ChallengeRules::default()).0.1);
    }

    // lila TakebackState: a declined proposal makes the proposer wait
    // min(n, 10)² × 10 s; an accepted takeback starts afresh.
    #[test]
    fn moves_wait_for_an_answered_takeback_to_reach_the_board() {
        let frame = |moves: &str, wtakeback: bool| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": moves, "wtime": 590000, "btime": 590000, "winc": 0, "binc": 0, "status": "started",
            "wtakeback": wtakeback,
        })).unwrap();
        let wait = Err("Wait for the takeback to reach the board.");
        // Lichess answers "Take back" against the computer before its round
        // goes back; the computer's reply can land first. Neither move is
        // posted until the board shows the takeback.
        let mut full = sample_full("e2e4");
        full.rated = false;
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_takeback_sent(session.ply_count());
        session.apply_state_update(frame("e2e4 e7e5", false)).unwrap();
        assert_eq!(session.try_move("d2", "d4", None), wait, "the reply does not show the takeback");
        session.apply_state_update(frame("", false)).unwrap();
        assert_eq!(session.try_move("d2", "d4", None), Ok("d2d4".into()));
        // A later move by the opponent does not bring the wait back.
        session.apply_state_update(frame("d2d4 d7d5", false)).unwrap();
        assert!(session.try_move("c2", "c4", None).is_ok());
        // The board can go back before the answer is seen here.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let asked_at = session.ply_count();
        session.apply_state_update(frame("", false)).unwrap();
        session.mark_takeback_sent(asked_at);
        assert_eq!(session.try_move("d2", "d4", None), Ok("d2d4".into()));

        // An offer to a person shows as this player's standing proposal.
        let mut full = sample_full("e2e4 e7e5");
        full.rated = false;
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_takeback_sent(session.ply_count());
        assert_eq!(session.try_move("g1", "f3", None), wait);
        session.apply_state_update(frame("e2e4 e7e5", true)).unwrap();
        assert!(session.try_move("g1", "f3", None).is_ok());
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.apply_state_update(frame("e2e4 e7e5", true)).unwrap();
        session.mark_takeback_sent(session.ply_count());
        assert!(session.try_move("g1", "f3", None).is_ok(), "the offer already shows");
        // It can show while the answer is on its way, and the opponent's move
        // clear it before the answer lands; a board shows it either way.
        let offer = || GameActionRequest::new(GameAction::Takeback, Some(7));
        let mut full = sample_full("e2e4");
        full.rated = false;
        for shown in ["e2e4", ""] {
            let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
            let asked_at = session.ply_count();
            let _canceled = session.begin_game_action(offer(), Some(true)).unwrap();
            session.apply_state_update(frame(shown, shown == "e2e4")).unwrap();
            session.apply_state_update(frame("e2e4 e7e5", false)).unwrap();
            session.cancel_game_action();
            session.mark_takeback_sent(asked_at);
            assert_eq!(session.try_move("g1", "f3", None), Ok("g1f3".into()), "{shown:?}");
        }
        // Only a board since this ask counts, and across a reconnect too.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.apply_state_update(frame("e2e4", true)).unwrap();
        session.apply_state_update(frame("e2e4 e7e5", false)).unwrap();
        let asked_at = session.ply_count();
        let _canceled = session.begin_game_action(offer(), Some(true)).unwrap();
        session.cancel_game_action();
        session.mark_takeback_sent(asked_at);
        assert_eq!(session.try_move("g1", "f3", None), wait);
        let (mut asking, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let asked_at = asking.ply_count();
        let _canceled = asking.begin_game_action(offer(), Some(true)).unwrap();
        asking.apply_state_update(frame("e2e4", true)).unwrap();
        let (mut reconnected, mut board) = GameSession::from_game_full(&sample_full("e2e4 e7e5"), "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut asking, &mut board);
        reconnected.cancel_game_action();
        reconnected.mark_takeback_sent(asked_at);
        assert!(reconnected.try_move("g1", "f3", None).is_ok());
        let (mut asking, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let _canceled = asking.begin_game_action(offer(), Some(true)).unwrap();
        let (mut reconnected, mut board) = GameSession::from_game_full(&sample_full(""), "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut asking, &mut board);
        reconnected.apply_state_update(frame("d2d4 d7d5", false)).unwrap();
        reconnected.cancel_game_action();
        reconnected.mark_takeback_sent(asked_at);
        assert!(reconnected.try_move("g1", "f3", None).is_ok(), "the snapshot went back");
        let full = sample_full("e2e4 e7e5");

        // A reconnect's snapshot before the takeback keeps the wait.
        let (mut sent, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        sent.mark_takeback_sent(sent.ply_count());
        let (mut reconnected, mut board) = GameSession::from_game_full(&full, "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut sent, &mut board);
        assert_eq!(reconnected.try_move("g1", "f3", None), wait);

        // One Lichess dropped never shows: the wait ends on its own.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_takeback_sent(session.ply_count());
        assert_eq!(session.try_move("g1", "f3", None), wait);
        session.takeback_sent = session.takeback_sent.map(|(plies, at)| (plies, at - TAKEBACK_ECHO_WAIT));
        assert!(session.try_move("g1", "f3", None).is_ok());
        // Once a board has come in after the wait, a later stream drop does
        // not bring the wait back, though no board ever showed the takeback.
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap();
        session.mark_stream_disconnected();
        assert_eq!(session.try_move("d2", "d4", None), Ok("d2d4".into()));
        // An answer taken up by a board that has since gone past the ask
        // (one left, opened again later) holds no move.
        let (mut later, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        later.mark_takeback_sent(2);
        assert_eq!(later.try_move("d2", "d4", None), Ok("d2d4".into()));
        let (mut at_ask, _) = GameSession::from_game_full(&sample_full("e2e4 e7e5 g1f3 b8c6"), "my-id").unwrap();
        at_ask.mark_takeback_sent(4);
        assert_eq!(at_ask.try_move("d2", "d4", None), wait);
        // Nor does one taken back to the count it was asked at, after moves
        // came between the ask and the takeback.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_takeback_sent(session.ply_count());
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap();
        session.apply_state_update(frame("e2e4 e7e5", false)).unwrap();
        session.takeback_sent = session.takeback_sent.map(|(plies, at)| (plies, at - TAKEBACK_ECHO_WAIT));
        assert!(session.try_move("g1", "f3", None).is_ok());
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap();
        session.mark_stream_disconnected();
        assert_eq!(session.try_move("f1", "b5", None), Ok("f1b5".into()));

        // While the stream reconnects only its snapshot ends the wait, even
        // one that shows no takeback once the wait has passed.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_takeback_sent(session.ply_count());
        session.takeback_sent = session.takeback_sent.map(|(plies, at)| (plies, at - TAKEBACK_ECHO_WAIT));
        session.mark_stream_disconnected();
        assert_eq!(session.try_move("g1", "f3", None), wait);
        let (mut reconnected, mut board) = GameSession::from_game_full(&full, "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut session, &mut board);
        assert!(reconnected.try_move("g1", "f3", None).is_ok());
    }

    #[test]
    fn a_move_goes_beside_a_takeback_decline_but_not_an_offer() {
        use crate::protocol::GameAction;
        let mut full = sample_full("e2e4 e7e5");
        full.rated = false;
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let declining = session.begin_game_action(GameActionRequest::new(GameAction::Takeback, Some(1)), Some(false)).unwrap();
        assert!(session.try_move("g1", "f3", None).is_ok(), "a decline never goes back");
        drop(declining);
        session.cancel_game_action();
        let _offering = session.begin_game_action(GameActionRequest::new(GameAction::Takeback, Some(2)), Some(true)).unwrap();
        assert_eq!(session.try_move("g1", "f3", None), Err("Wait for the takeback to be sent."));
    }

    #[test]
    fn a_move_whose_answer_was_lost_holds_the_next_until_a_board_shows() {
        let frame = |moves: &str| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": moves, "wtime": 590000, "btime": 590000, "winc": 0, "binc": 0, "status": "started",
        })).unwrap();
        let wait = Err("Wait for the board to show whether your move was played.");
        let full = sample_full("e2e4 e7e5");
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_move_unseen();
        assert_eq!(session.try_move("g1", "f3", None), wait);
        // Lichess shows the board: the lost move was not played.
        session.apply_state_update(frame("e2e4 e7e5")).unwrap();
        assert!(session.try_move("g1", "f3", None).is_ok());

        // A connected stream that brings a line (a keep-alive) since: the
        // move would have come before it. One that stays quiet holds it.
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        session.mark_move_unseen();
        assert_eq!(session.try_move("g1", "f3", None), wait);
        session.note_stream_line();
        assert!(session.try_move("g1", "f3", None).is_ok());
        // A stream down keeps it until the reconnect's snapshot, whatever
        // came before the drop.
        session.mark_move_unseen();
        session.mark_stream_disconnected();
        session.note_stream_line();
        assert_eq!(session.try_move("g1", "f3", None), wait);
        let (mut reconnected, mut board) = GameSession::from_game_full(&full, "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut session, &mut board);
        assert!(reconnected.try_move("g1", "f3", None).is_ok());
    }

    // lila's order when the opponent moves over our proposal: the move's
    // frame keeps our flag (Game.applyMove), then MovePlayer declines it in
    // a frame of its own. One decline, counted once, on the second frame.
    #[test]
    fn a_takeback_declined_by_a_move_counts_once_on_its_own_frame() {
        let mut full = sample_full("e2e4 e7e5 g1f3 b8c6");
        full.rated = false;
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let frame = |moves: &str, wtakeback: bool| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": moves, "wtime": 590000, "btime": 590000, "winc": 0, "binc": 0, "status": "started",
            "wtakeback": wtakeback,
        })).unwrap();
        let takeback = |board: BackendMessage| match board {
            BackendMessage::BoardState { can_offer_takeback, takeback_available_in_ms, .. } =>
                (can_offer_takeback, takeback_available_in_ms.map(|ms| ms.div_ceil(1000))),
            _ => panic!("expected BoardState"),
        };
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4", true)).unwrap();
        assert_eq!(takeback(session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", true)).unwrap()), (false, None),
            "still standing on the move's own frame, so no wait yet");
        assert_eq!(takeback(session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", false)).unwrap()), (false, Some(10)));
        // The next decline is the second: 40 s.
        session.takeback_declines.last = session.takeback_declines.last.map(|last| last - Duration::from_secs(10));
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", true)).unwrap();
        assert_eq!(takeback(session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", false)).unwrap()), (false, Some(40)));
    }

    #[test]
    fn a_declined_takeback_waits_as_lichess_does() {
        let mut full = sample_full("e2e4 e7e5 g1f3 b8c6");
        full.rated = false;
        let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        let frame = |moves: &str, wtakeback: bool| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": moves, "wtime": 590000, "btime": 590000, "winc": 0, "binc": 0, "status": "started",
            "wtakeback": wtakeback,
        })).unwrap();
        let takeback = |board: BackendMessage| match board {
            BackendMessage::BoardState { can_offer_takeback, takeback_available_in_ms, .. } =>
                (can_offer_takeback, takeback_available_in_ms.map(|ms| ms.div_ceil(1000))),
            _ => panic!("expected BoardState"),
        };
        let offer = OfferRequest {
            request_id: Some(1), accept: true, offer_intent: Some(OfferIntent::Offer), expected_position_id: None,
        };
        assert_eq!(takeback(session.board_state()), (true, None));
        // Our proposal, then the opponent's decline: 10 s for the first.
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", true)).unwrap();
        assert_eq!(takeback(session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap()), (false, Some(10)));
        assert!(session.validate_offer(GameAction::Takeback, offer).is_err());
        // Once the wait is over the button is back; a second decline waits 40 s.
        let aged = |session: &mut GameSession, seconds: u64| {
            session.takeback_declines.last = session.takeback_declines.last.map(|last| last - Duration::from_secs(seconds));
        };
        aged(&mut session, 10);
        assert_eq!(takeback(session.board_state()), (true, None));
        assert!(session.validate_offer(GameAction::Takeback, offer).is_ok());
        // The opponent moving over our proposal declines it too (MovePlayer).
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4", true)).unwrap();
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", false)).unwrap();
        assert_eq!(takeback(session.board_state()), (false, Some(40)));
        aged(&mut session, 40);
        assert_eq!(takeback(session.board_state()), (true, None));
        // An accepted takeback (plies removed) resets the count to 10 s next time.
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6 f1c4 g8f6", true)).unwrap();
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap();
        assert_eq!(takeback(session.board_state()), (true, None));
        session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", true)).unwrap();
        assert_eq!(takeback(session.apply_state_update(frame("e2e4 e7e5 g1f3 b8c6", false)).unwrap()), (false, Some(10)));
        // The wait caps at the tenth decline: 1000 s.
        session.takeback_declines.count = 14;
        assert_eq!(takeback(session.board_state()).1, Some(1000));
    }

    // lila Game.playerCanOfferDraw counts g.ply from the start position's
    // move number, so a thematic arena allows one at once; any other game is
    // abortable, and so not drawable, until both have moved in it.
    #[test]
    fn a_draw_can_be_offered_from_the_first_move_of_a_later_position() {
        assert_eq!(start_ply("startpos"), 0);
        assert_eq!(start_ply("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"), 1);
        assert_eq!(start_ply("r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"), 4);
        assert_eq!(start_ply("8/8/8/8/8/8/8/K1k5 w - - 0 0"), 0);
        let draw = |fen: Option<&str>, moves: &str, arena: bool| {
            let mut full = sample_full(moves);
            if let Some(fen) = fen {
                full.variant.key = "fromPosition".into();
                full.initial_fen = fen.into();
            }
            if arena {
                full.tournament_id = Some("arena-id".into());
            }
            actions(&GameSession::from_game_full(&full, "my-id").unwrap().0).1
        };
        assert!(!draw(None, "e2e4", false));
        assert!(draw(None, "e2e4 e7e5", false));
        // An arena game is never abortable (lila nonMandatory), so a later
        // position allows a draw from its first move.
        let later = "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3";
        assert!(draw(Some(later), "", true));
        assert!(draw(Some(later), "f1c4", true));
        assert!(!draw(None, "e2e4", true));
        // Elsewhere the first two plies leave the game abortable, which lila's
        // Board API takes no draw offer in (Game.drawable needs !abortable).
        assert!(!draw(Some(later), "", false));
        assert!(!draw(Some(later), "f1c4", false));
        assert!(draw(Some(later), "f1c4 g8f6", false));
    }

    // Clock.moretimeable: Lichess answers 200 but gives nothing to a player
    // with 2 hours left, as in a 180-minute game.
    #[test]
    fn no_time_gift_once_the_opponent_has_two_hours() {
        let gift = |your_id: &str, wtime: u64, btime: u64| {
            let mut full = sample_full("e2e4 e7e5");
            full.clock.as_mut().unwrap().initial = 10_800_000;
            (full.state.wtime, full.state.btime) = (wtime, btime);
            actions(&GameSession::from_game_full(&full, your_id).unwrap().0).3
        };
        assert!(!gift("my-id", 7_100_000, 7_200_000));
        assert!(gift("my-id", 7_200_000, 7_199_999));
        assert!(!gift("opponent-id", 7_200_000, 7_100_000));
        assert!(gift("opponent-id", 7_199_999, 7_200_000));
    }

    // Moretimer's correspondence branch: once the opponent has used an hour of
    // their turn, add-time restarts it with the full days (CorrespondenceClock
    // .moretimeable). Lichess streams nothing back, so the board shows it.
    #[test]
    fn a_correspondence_gift_restarts_the_opponents_turn() {
        const DAY_MS: u64 = 86_400_000;
        let board = |session: &GameSession| match session.board_update() {
            BackendMessage::BoardState {
                can_give_time, give_time_resets_days, give_time_available_in_ms, correspondence_time_ms, ..
            } => (can_give_time, give_time_resets_days, give_time_available_in_ms, correspondence_time_ms.map(|time| *time)),
            _ => panic!("expected BoardState"),
        };
        let opened = |moves: &str, wtime: u64, btime: u64| {
            let mut full = sample_full(moves);
            full.clock = None;
            full.speed = Some("correspondence".into());
            full.days_per_turn = Some(3);
            (full.state.wtime, full.state.btime) = (wtime, btime);
            GameSession::from_game_full(&full, "my-id").unwrap().0
        };
        // Black to move, with more than an hour of the 3 days used: lila
        // counts whole seconds, so that is 3,601 of them, and one more covers
        // the truncated time the stream reported.
        let mut session = opened("e2e4", 3 * DAY_MS, 3 * DAY_MS - 3_602_000);
        assert_eq!(board(&session), (true, Some(3), None, Some(3 * DAY_MS - 3_602_000)));
        // Within the first hour of their turn Lichess gives nothing: the board
        // says when it will, since no frame marks the hour passing.
        let early = board(&opened("e2e4", 3 * DAY_MS, 3 * DAY_MS - 3_600_000));
        assert_eq!((early.0, early.1), (false, Some(3)), "the label is ready");
        assert!(early.2.is_some_and(|wait| (1_000..=2_000).contains(&wait)), "{early:?}");
        // Nor on our own turn.
        assert_eq!(board(&opened("e2e4 e7e5", DAY_MS, 3 * DAY_MS)), (false, None, None, Some(DAY_MS)));
        // Nor against a refusal, which leaves nothing to wait for.
        let mut refused = opened("e2e4", 3 * DAY_MS, 3 * DAY_MS - 60_000);
        refused.give_time_refused = true;
        assert_eq!(board(&refused), (false, None, None, Some(3 * DAY_MS - 60_000)));

        assert!(session.mark_time_given());
        let (can_give, days, wait, shown) = board(&session);
        assert_eq!((can_give, days), (false, Some(3)), "their turn starts again");
        assert!(wait.is_some_and(|wait| wait > 3_600_000 && wait <= 3_602_000), "{wait:?}");
        assert!(shown.is_some_and(|time| time > 3 * DAY_MS - 1_000), "{shown:?}");
        // A real-time gift comes back on the stream instead.
        let (mut timed, _) = GameSession::from_game_full(&sample_full("e2e4"), "my-id").unwrap();
        assert!(!timed.mark_time_given());
        assert_eq!((board(&timed).1, board(&timed).2), (None, None));
    }

    #[test]
    fn an_anonymous_opponent_is_a_human_one() {
        // BotJsonView.playerJson names no id for a player who isn't signed in.
        let mut full = sample_full("e2e4 e7e5");
        full.black.id = None;
        full.black.name = None;
        let (session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
        assert_eq!(actions(&session), (false, true, true, true));
    }

    #[test]
    fn swiss_and_simul_games_follow_lichess_mandatory_rules() {
        // Game.isMandatory: no abort, takeback or extra time; a Swiss also
        // allows no draw before ply 60 (swissPreventsDraw).
        let opened = |moves: &str, event: PairedEvent| {
            let (mut session, _) = GameSession::from_game_full(&sample_full(moves), "my-id").unwrap();
            session.paired_event = Some(event);
            actions(&session)
        };
        assert_eq!(opened("", PairedEvent::Swiss), (false, false, false, false));
        assert_eq!(opened("e2e4 e7e5", PairedEvent::Swiss), (false, false, false, false));
        assert_eq!(opened("", PairedEvent::Simul), (false, false, false, false));
        assert_eq!(opened("e2e4 e7e5", PairedEvent::Simul), (false, true, false, false));
        let sixty = ["g1f3", "g8f6", "f3g1", "f6g8"].iter().cycle().take(60).copied().collect::<Vec<_>>().join(" ");
        assert!(!opened(&sixty[..sixty.len() - 5], PairedEvent::Swiss).1, "59 plies");
        assert!(opened(&sixty, PairedEvent::Swiss).1, "60 plies");
        // The same game without an event offers them all.
        let (session, _) = GameSession::from_game_full(&sample_full(""), "my-id").unwrap();
        assert!(actions(&session).0);
        assert_eq!(PairedEvent::from_source("swiss"), Some(PairedEvent::Swiss));
        assert_eq!(PairedEvent::from_source("simul"), Some(PairedEvent::Simul));
        assert_eq!(PairedEvent::from_source("arena"), Some(PairedEvent::Arena));
        // RoundGame.hasChat: no player chat in an event or computer game.
        let chat = |event: Option<PairedEvent>, tournament: bool, ai: bool| {
            let mut full = sample_full("");
            full.tournament_id = tournament.then(|| "arena-id".into());
            if ai {
                full.black.id = None;
                full.black.ai_level = Some(2);
            }
            let (mut session, _) = GameSession::from_game_full(&full, "my-id").unwrap();
            session.paired_event = event;
            session.has_player_chat()
        };
        assert!(chat(None, false, false));
        assert!(!chat(Some(PairedEvent::Swiss), false, false));
        assert!(!chat(Some(PairedEvent::Simul), false, false));
        assert!(!chat(None, true, false));
        assert!(!chat(None, false, true));
    }

    #[test]
    fn ai_games_hide_negotiation_actions() {
        let mut full = sample_full("e2e4 e7e5");
        full.black.id = None;
        full.black.ai_level = Some(3);
        let (_session, msg) = GameSession::from_game_full(&full, "my-id").unwrap();
        match msg {
            BackendMessage::BoardState {
                can_offer_draw,
                can_offer_takeback,
                can_give_time,
                ..
            } => {
                assert!(!can_offer_draw);
                // Lichess takes a move back against Stockfish at once.
                assert!(can_offer_takeback);
                assert!(!can_give_time);
            }
            _ => panic!("expected BoardState"),
        }
    }
}

// Behavior checked against lila and scalachess rather than this app's history.
#[cfg(test)]
mod lichess_round_tests {
    use super::*;
    use crate::lichess::models::GameWinner;
    use std::time::Duration;

    const CASTLE_START: &str = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1";
    const SHUFFLE: &str = "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8";

    fn full(variant: &str, initial_fen: &str, moves: &str) -> GameFull {
        serde_json::from_value(serde_json::json!({
            "type": "gameFull", "id": "g1", "variant": {"key": variant, "name": variant},
            "speed": "rapid", "rated": false, "initialFen": initial_fen,
            "clock": {"initial": 600000, "increment": 2000},
            "white": {"id": "my-id"}, "black": {"id": "opponent-id"},
            "state": {"type": "gameState", "moves": moves, "wtime": 600000, "btime": 600000,
                      "winc": 2000, "binc": 2000, "status": "started", "winner": null}
        })).unwrap()
    }

    fn standard(moves: &str) -> GameFull {
        full("standard", "startpos", moves)
    }

    fn state(moves: &str) -> GameState {
        GameState { moves: moves.into(), ..standard("").state }
    }

    fn board(message: BackendMessage) -> BackendMessage {
        assert!(matches!(message, BackendMessage::BoardState { .. }), "expected BoardState");
        message
    }

    fn offer(session: &GameSession, intent: OfferIntent) -> OfferRequest {
        OfferRequest {
            accept: matches!(intent, OfferIntent::Offer | OfferIntent::Accept),
            request_id: Some(1),
            offer_intent: Some(intent),
            expected_position_id: Some(session.position_id),
        }
    }

    fn confirm_castle(variant: &str, stream_uci: &str) -> (GameSession, PositionId, Option<BackendMessage>) {
        let (mut session, _) = GameSession::from_game_full(&full(variant, CASTLE_START, ""), "my-id").unwrap();
        session.apply_accepted_move("", "e1g1").unwrap().unwrap();
        let predicted = session.position_id;
        let confirmed = session.apply_stream_update(state(stream_uci)).unwrap();
        (session, predicted, confirmed)
    }

    #[test]
    fn standard_castle_confirmed_by_the_stream_keeps_the_predicted_board() {
        let (session, predicted, confirmed) = confirm_castle("standard", "e1g1");
        assert_eq!(session.position_id, predicted);
        assert!(matches!(confirmed, Some(BackendMessage::BoardState { move_history: None, .. })));
        assert_eq!(session.last_move, Some(("e1".into(), "g1".into())));
    }

    // Lichess sends fromPosition castles king-takes-rook: UciDump writes the
    // legacy e1g1 only for variant standard.
    #[test]
    fn from_position_castle_confirmed_as_king_takes_rook_keeps_the_predicted_board() {
        let (mut session, predicted, confirmed) = confirm_castle("fromPosition", "e1h1");
        assert_eq!(session.position_id, predicted);
        assert!(matches!(confirmed, None | Some(BackendMessage::BoardState {
            move_history: None, appended_move: None, ..
        })));
        assert_eq!(session.state.moves, "e1g1");
        assert_eq!(session.last_move, Some(("e1".into(), "g1".into())));

        // Later frames still append one ply instead of rebuilding the line.
        let reply = board(session.apply_stream_update(state("e1h1 a7a6")).unwrap().unwrap());
        assert!(matches!(reply, BackendMessage::BoardState {
            move_history: None, appended_move: Some(ref san), ..
        } if &**san == "a6"));
        assert_eq!(session.state.moves, "e1g1 a7a6");
    }

    // The predicted echo can guess the spelling wrong; the board must not be
    // rebuilt, which would issue a new position ID and drop a queued premove.
    #[test]
    fn a_castle_echo_in_the_other_spelling_keeps_the_predicted_board() {
        let (session, predicted, confirmed) = confirm_castle("fromPosition", "e1g1");
        assert_eq!(session.position_id, predicted);
        assert!(matches!(confirmed, None | Some(BackendMessage::BoardState {
            move_history: None, appended_move: None, ..
        })));
        assert_eq!(session.state.moves, "e1g1");

        let (mut session, _) = GameSession::from_game_full(&full("fromPosition", CASTLE_START, ""), "my-id").unwrap();
        session.apply_accepted_move("", "e1g1").unwrap().unwrap();
        let reply = board(session.apply_stream_update(state("e1g1 a7a6")).unwrap().unwrap());
        assert!(matches!(reply, BackendMessage::BoardState {
            move_history: None, appended_move: Some(ref san), ..
        } if &**san == "a6"));
        assert_eq!(session.state.moves, "e1g1 a7a6");
    }

    #[test]
    fn a_castle_echo_that_overtakes_the_post_releases_the_move_once() {
        let (mut session, _) = GameSession::from_game_full(&full("fromPosition", CASTLE_START, ""), "my-id").unwrap();
        let (_preview, mut canceled) = session.begin_move("e1g1", Some(5)).unwrap();
        let echo = session.apply_stream_update(state("e1h1")).unwrap().unwrap();
        assert!(matches!(echo, BackendMessage::BoardState {
            resolved_move_request_id: Some(5), appended_move: Some(ref san), last_move: Some(ref last), ..
        } if &**san == "O-O" && **last == ("e1".to_string(), "g1".to_string())));
        assert_eq!(canceled.try_recv(), Err(oneshot::error::TryRecvError::Closed));
        assert!(session.apply_accepted_move("", "e1g1").unwrap().is_none());
    }

    #[test]
    fn from_position_castle_highlights_the_king_destination() {
        let (session, _) = GameSession::from_game_full(&full("fromPosition", CASTLE_START, "e1h1"), "my-id").unwrap();
        assert_eq!(session.last_move, Some(("e1".into(), "g1".into())));
        assert!(matches!(session.board_state(), BackendMessage::BoardState { variant: Some("fromPosition"), .. }));

        let (mut session, _) = GameSession::from_game_full(&full("fromPosition", CASTLE_START, "a2a3"), "my-id").unwrap();
        let reply = board(session.apply_stream_update(state("a2a3 e8a8")).unwrap().unwrap());
        assert!(matches!(reply, BackendMessage::BoardState {
            appended_move: Some(ref san), last_move: Some(ref last), move_history: None, ..
        } if &**san == "O-O-O" && **last == ("e8".to_string(), "c8".to_string())));
        assert_eq!(session.state.moves, "a2a3 e8c8");
    }

    // e1h1 and e8a8 are castles only when the king moves to its own rook.
    #[test]
    fn back_rank_rook_moves_that_look_like_castles_stay_rook_moves() {
        for (fen, moves, after, last) in [
            ("3k4/8/8/8/8/8/8/K3R3 w - - 0 1", "e1h1", "3k4/8/8/8/8/8/8/K6R b - - 1 1", ("e1", "h1")),
            ("4r2k/8/8/8/8/8/8/K7 b - - 0 1", "e8a8", "r6k/8/8/8/8/8/8/K7 w - - 1 2", ("e8", "a8")),
        ] {
            let (session, _) = GameSession::from_game_full(&full("fromPosition", fen, moves), "my-id").unwrap();
            assert_eq!(session.position_history.last().unwrap(), after);
            assert_eq!(session.last_move, Some((last.0.into(), last.1.into())));
            assert_eq!(session.state.moves, moves);
        }
    }

    #[test]
    fn only_castles_from_the_standard_squares_take_the_two_square_form() {
        let uci = |king, rook| session_uci(Move::Castle { king, rook }, false).to_string();
        assert_eq!(uci(Square::E1, Square::H1), "e1g1");
        assert_eq!(uci(Square::E8, Square::A8), "e8c8");
        // Lichess knows only king-takes-rook for these; f1g1 would be a king step.
        assert_eq!(uci(Square::F1, Square::H1), "f1h1");
        assert_eq!(uci(Square::B1, Square::A1), "b1a1");
        assert_eq!(uci(Square::E1, Square::G1), "e1g1");
        // Chess960 has no two-square form, even from the standard squares.
        assert_eq!(session_uci(Move::Castle { king: Square::E1, rook: Square::H1 }, true).to_string(), "e1h1");
    }

    // A Chess960 start can put the king on e1 and its rooks on a and h; Lichess
    // still takes only king-takes-rook there (scalachess Position.castle).
    #[test]
    fn a_chess960_castle_from_the_standard_squares_is_offered_and_kept_as_king_takes_rook() {
        let (mut session, _) = GameSession::from_game_full(&full("chess960", CASTLE_START, ""), "my-id").unwrap();
        let mut castles: Vec<(&str, &str)> = session.legal.iter()
            .filter(|m| m.san.as_deref().is_some_and(|san| san.starts_with("O-O")))
            .map(|m| (m.from.as_str(), m.to.as_str())).collect();
        castles.sort_unstable();
        assert_eq!(castles, [("e1", "a1"), ("e1", "h1")]);
        assert_eq!(session.try_move("e1", "g1", None), Err("That move is not legal."));
        assert_eq!(session.try_move("e1", "h1", None).as_deref(), Ok("e1h1"));
        session.apply_accepted_move("", "e1h1").unwrap().unwrap();
        let predicted = session.position_id;
        assert!(session.apply_stream_update(state("e1h1")).unwrap().is_none_or(|reply| matches!(reply,
            BackendMessage::BoardState { move_history: None, appended_move: None, .. })));
        assert_eq!(session.position_id, predicted);
        assert_eq!(session.state.moves, "e1h1");
        assert_eq!(session.last_move, Some(("e1".into(), "h1".into())));
        let reply = board(session.apply_stream_update(state("e1h1 e8a8")).unwrap().unwrap());
        assert!(matches!(reply, BackendMessage::BoardState {
            appended_move: Some(ref san), move_history: None, ..
        } if &**san == "O-O-O"));
        assert_eq!(session.state.moves, "e1h1 e8a8");
        assert_eq!(session.position_history.last().unwrap(), "2kr3r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 w - - 2 2");
        assert!(matches!(reply, BackendMessage::BoardState { variant: Some("chess960"), .. }));
    }

    // scalachess starts the clock with the second ply; expiration only exists
    // for lobby, arena, pool and Swiss games.
    #[test]
    fn the_clock_waits_for_both_first_moves_then_survives_a_takeback() {
        for (moves, me, first) in [("", "my-id", "e2e4"), ("e2e4", "opponent-id", "e7e5")] {
            let (mut session, _) = GameSession::from_game_full(&standard(moves), me).unwrap();
            let later = session.state_received_at + Duration::from_secs(7);
            assert!(matches!(session.board_state_at(later), BackendMessage::BoardState {
                main_clock_paused: true, white_time_ms: 600_000, black_time_ms: 600_000, ..
            }), "{moves}");
            // Neither time nor increment is booked for an opening move.
            session.state_received_at -= Duration::from_secs(5);
            let (preview, _canceled) = session.begin_move(first, Some(1)).unwrap();
            assert!(matches!(preview, BackendMessage::MovePreview {
                white_time_ms: 600_000, black_time_ms: 600_000, ..
            }), "{moves}");
        }

        let (mut session, _) = GameSession::from_game_full(&standard("e2e4"), "opponent-id").unwrap();
        session.apply_accepted_move("e2e4", "e7e5").unwrap().unwrap();
        let later = session.state_received_at + Duration::from_secs(3);
        assert!(matches!(session.board_state_at(later), BackendMessage::BoardState {
            main_clock_paused: false, white_time_ms: 597_000, black_time_ms: 600_000, ..
        }));

        // lila Rewind keeps the running clock, also across a reconnect.
        session.apply_stream_update(state("e2e4 e7e5")).unwrap().unwrap();
        let mut takeback = state("e2e4");
        takeback.btime = 590_000;
        session.apply_stream_update(takeback.clone()).unwrap().unwrap();
        let later = session.state_received_at + Duration::from_secs(2);
        assert!(matches!(session.board_state_at(later), BackendMessage::BoardState {
            main_clock_paused: false, black_time_ms: 588_000, ..
        }));
        let snapshot = GameFull { state: takeback, ..standard("e2e4") };
        let (mut reconnected, mut resumed) = GameSession::from_game_full(&snapshot, "opponent-id").unwrap();
        assert!(matches!(resumed, BackendMessage::BoardState { main_clock_paused: true, .. }));
        reconnected.inherit_pending_requests(&mut session, &mut resumed);
        assert!(matches!(resumed, BackendMessage::BoardState { main_clock_paused: false, .. }));

        // Correspondence deadlines run from the start.
        let mut correspondence = standard("");
        correspondence.clock = None;
        correspondence.days_per_turn = Some(3);
        correspondence.state.wtime = 259_200_000;
        let (session, _) = GameSession::from_game_full(&correspondence, "my-id").unwrap();
        let later = session.state_received_at + Duration::from_secs(2);
        assert!(matches!(session.board_state_at(later), BackendMessage::BoardState {
            correspondence_time_ms: Some(time), ..
        } if *time == 259_198_000));
    }

    // A move declines the other side's offer after its frame is built, and
    // Lichess never streams a decline (MovePlayer, Drawer.no).
    #[test]
    fn a_move_lapses_the_other_sides_draw_offer() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let mut offered = state("e2e4 e7e5");
        offered.bdraw = true;
        session.apply_stream_update(offered.clone()).unwrap();
        assert!(matches!(session.board_state(), BackendMessage::BoardState {
            draw_offered_by_opponent: true, can_offer_draw: false, ..
        }));

        let predicted = session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState {
            draw_offered_by_opponent: false, can_offer_draw: true, ..
        }));
        offered.moves.push_str(" g1f3");
        let echo = session.apply_stream_update(offered.clone()).unwrap().unwrap();
        assert!(matches!(echo, BackendMessage::BoardState { draw_offered_by_opponent: false, .. }));
        // Accepting would now send a fresh offer of our own.
        assert_eq!(session.validate_offer(GameAction::Draw, offer(&session, OfferIntent::Accept)),
            Err("Offer changed."));
        assert_eq!(session.validate_offer(GameAction::Draw, offer(&session, OfferIntent::Offer)), Ok(()));

        // The mask belongs to that position only.
        offered.moves.push_str(" b8c6");
        session.apply_stream_update(offered).unwrap();
        assert!(matches!(session.board_state(), BackendMessage::BoardState { draw_offered_by_opponent: true, .. }));
    }

    // Lichess keeps the opponent's takeback proposal in our move's frame and
    // declines it in a frame of its own (MovePlayer, Takebacker.no); a
    // mover's own proposal stands through the move.
    #[test]
    fn our_move_lapses_the_opponents_takeback_proposal_until_its_decline_frame() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let theirs = |session: &GameSession| match session.board_state() {
            BackendMessage::BoardState { takeback_offered_by_opponent, .. } => takeback_offered_by_opponent,
            other => panic!("{other:?}"),
        };
        let mut proposed = state("e2e4 e7e5");
        proposed.btakeback = true;
        session.apply_stream_update(proposed.clone()).unwrap();
        assert!(theirs(&session));

        let predicted = session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState { takeback_offered_by_opponent: false, .. }));
        proposed.moves.push_str(" g1f3");
        session.apply_stream_update(proposed.clone()).unwrap();
        assert!(!theirs(&session));
        // Accepting would now propose a takeback of our own.
        assert_eq!(session.validate_offer(GameAction::Takeback, offer(&session, OfferIntent::Accept)),
            Err("Offer changed."));

        // Lichess's decline frame, then a new proposal on the same moves.
        let mut declined = proposed.clone();
        declined.btakeback = false;
        session.apply_stream_update(declined).unwrap();
        session.apply_stream_update(proposed.clone()).unwrap();
        assert!(theirs(&session));
        assert_eq!(session.validate_offer(GameAction::Takeback, offer(&session, OfferIntent::Accept)), Ok(()));

        // Their own move leaves their proposal standing.
        proposed.moves.push_str(" b8c6");
        session.apply_stream_update(proposed).unwrap();
        assert!(theirs(&session));
    }

    // The opponent's proposal or draw offer can reach Lichess just before our
    // move does, and its frame reach us after our move's answer: the
    // prediction drops that frame, and our move's own frame, which keeps
    // their flag, is the first to show it. Our move declined it there too.
    #[test]
    fn our_moves_frame_lapses_what_a_dropped_frame_offered_before_it() {
        let flags = |session: &GameSession| match session.board_state() {
            BackendMessage::BoardState { takeback_offered_by_opponent, draw_offered_by_opponent, .. } =>
                (takeback_offered_by_opponent, draw_offered_by_opponent),
            other => panic!("{other:?}"),
        };
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        let mut offered = state("e2e4 e7e5");
        offered.btakeback = true;
        offered.bdraw = true;
        assert!(session.apply_stream_update(offered.clone()).unwrap().is_none(), "held back by the prediction");
        offered.moves.push_str(" g1f3");
        session.apply_stream_update(offered.clone()).unwrap().unwrap();
        assert_eq!(flags(&session), (false, false));
        assert_eq!(session.validate_offer(GameAction::Takeback, offer(&session, OfferIntent::Accept)),
            Err("Offer changed."));
        assert_eq!(session.validate_offer(GameAction::Draw, offer(&session, OfferIntent::Accept)),
            Err("Offer changed."));

        // Lichess's takeback decline frame; then a proposal made after our
        // move, on a later frame, shows.
        let mut declined = offered.clone();
        declined.btakeback = false;
        session.apply_stream_update(declined).unwrap();
        session.apply_stream_update(offered).unwrap();
        assert_eq!(flags(&session), (true, false));

        // Once our move's own frame has come, a later frame with a new
        // proposal of theirs shows: only that first frame is the move's.
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        let mut moved = state("e2e4 e7e5 g1f3");
        session.apply_stream_update(moved.clone()).unwrap().unwrap();
        moved.btakeback = true;
        session.apply_stream_update(moved).unwrap().unwrap();
        assert_eq!(flags(&session), (true, false));
    }

    // lila's stream queue drops its oldest lines when it backs up: when our
    // move's own frame is lost, an offer made after the move comes first,
    // and it shows, as our move declined nothing.
    #[test]
    fn an_offer_after_our_lost_moves_frame_shows() {
        let flags = |session: &GameSession| match session.board_state() {
            BackendMessage::BoardState { takeback_offered_by_opponent, draw_offered_by_opponent, .. } =>
                (takeback_offered_by_opponent, draw_offered_by_opponent),
            other => panic!("{other:?}"),
        };
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        let mut offered = state("e2e4 e7e5 g1f3");
        offered.bdraw = true;
        offered.btakeback = true;
        session.apply_stream_update(offered).unwrap().unwrap();
        assert_eq!(flags(&session), (true, true));
        session.validate_offer(GameAction::Draw, offer(&session, OfferIntent::Accept)).unwrap();
    }

    // Only the opponent's proposal our move declined is hidden, and only on
    // that move's moves: ours shows until Lichess's own decline frame, and a
    // later move ends the lapse even with no decline frame between.
    #[test]
    fn a_lapsed_takeback_proposal_is_only_theirs_and_only_on_its_move() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let flags = |session: &GameSession| match session.board_state() {
            BackendMessage::BoardState { takeback_offered_by_you, takeback_offered_by_opponent, .. } =>
                (takeback_offered_by_you, takeback_offered_by_opponent),
            other => panic!("{other:?}"),
        };
        let mut ours = state("e2e4 e7e5 g1f3");
        ours.wtakeback = true;
        session.apply_stream_update(ours.clone()).unwrap();
        ours.moves.push_str(" b8c6");
        session.apply_stream_update(ours).unwrap();
        assert_eq!(flags(&session), (true, false), "ours shows through their move");

        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let mut theirs = state("e2e4 e7e5");
        theirs.btakeback = true;
        session.apply_stream_update(theirs.clone()).unwrap();
        theirs.moves.push_str(" g1f3");
        session.apply_stream_update(theirs.clone()).unwrap();
        assert_eq!(flags(&session), (false, false), "lapsed by our move");
        theirs.moves.push_str(" b8c6");
        session.apply_stream_update(theirs).unwrap();
        assert_eq!(flags(&session), (false, true), "proposed again with their move");
    }

    #[test]
    fn own_offer_lapses_when_the_opponent_moves_but_not_when_we_do() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let mut offered = state("e2e4 e7e5");
        offered.wdraw = true;
        session.apply_stream_update(offered.clone()).unwrap();
        // An offer made on our own turn stands through our move.
        let predicted = session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState { draw_offered_by_you: true, .. }));
        offered.moves.push_str(" g1f3 b8c6");
        let replied = session.apply_stream_update(offered).unwrap().unwrap();
        assert!(matches!(replied, BackendMessage::BoardState { draw_offered_by_you: false, .. }));
        // Our next prediction does not revive the stale flag.
        let predicted = session.apply_accepted_move("e2e4 e7e5 g1f3 b8c6", "f1c4").unwrap().unwrap();
        assert!(matches!(predicted, BackendMessage::BoardState { draw_offered_by_you: false, .. }));
    }

    #[test]
    fn a_declined_draw_stays_hidden_until_the_position_changes() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let mut offered = state("e2e4 e7e5");
        offered.bdraw = true;
        session.apply_stream_update(offered.clone()).unwrap();
        session.mark_draw_declined();
        assert!(matches!(session.board_update(), BackendMessage::BoardState {
            draw_offered_by_opponent: false, move_history: None, ..
        }));
        offered.btime -= 1_000;
        session.apply_stream_update(offered).unwrap();
        assert!(matches!(session.board_state(), BackendMessage::BoardState { draw_offered_by_opponent: false, .. }));
        assert_eq!(session.validate_offer(GameAction::Draw, offer(&session, OfferIntent::Accept)),
            Err("Offer changed."));
    }

    // Game.playerHasOfferedDrawRecently: a new offer needs 20 more plies.
    #[test]
    fn a_new_draw_offer_waits_twenty_plies_like_lichess() {
        let line: Vec<&str> = "e2e4 e7e5".split(' ')
            .chain(std::iter::repeat_n(SHUFFLE.split(' '), 3).flatten()).collect();
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        let mut frame = state("e2e4 e7e5");
        frame.wdraw = true;
        session.apply_stream_update(frame.clone()).unwrap();
        for ply in 3..=23 {
            frame.moves = line[..ply].join(" ");
            // Black's reply declines it; the flag is gone after that frame.
            frame.wdraw = ply <= 4;
            let BackendMessage::BoardState { can_offer_draw, draw_offered_by_you, .. } =
                session.apply_stream_update(frame.clone()).unwrap().unwrap() else { panic!() };
            assert_eq!(can_offer_draw, ply == 23, "ply {ply}");
            assert_eq!(draw_offered_by_you, ply == 3, "ply {ply}");
        }

        // A takeback forgets offers from the removed plies (lila Rewind).
        session.apply_stream_update(state("e2e4 e7e5 g1f3 g8f6 f3g1")).unwrap();
        session.mark_draw_offered();
        assert!(matches!(session.board_update(), BackendMessage::BoardState { can_offer_draw: false, .. }));
        let reply = session.apply_stream_update(state("e2e4 e7e5 g1f3 g8f6")).unwrap().unwrap();
        assert!(matches!(reply, BackendMessage::BoardState { can_offer_draw: false, .. }));
        let reply = session.apply_stream_update(state("e2e4 e7e5")).unwrap().unwrap();
        assert!(matches!(reply, BackendMessage::BoardState { can_offer_draw: true, .. }));

        // A reconnect keeps the rest period.
        session.apply_stream_update(state("e2e4 e7e5 g1f3")).unwrap();
        session.mark_draw_offered();
        let (mut reconnected, mut resumed) =
            GameSession::from_game_full(&standard("e2e4 e7e5 g1f3 g8f6"), "my-id").unwrap();
        assert!(matches!(resumed, BackendMessage::BoardState { can_offer_draw: true, .. }));
        reconnected.inherit_pending_requests(&mut session, &mut resumed);
        assert!(matches!(resumed, BackendMessage::BoardState { can_offer_draw: false, .. }));
    }

    // GameDrawOffers keeps every offer and Rewind drops only the later ones, so
    // an older offer still counts once a takeback removes the newer one.
    #[test]
    fn a_takeback_over_the_latest_draw_offer_brings_back_the_one_before() {
        let line: Vec<&str> = "e2e4 e7e5".split(' ')
            .chain(std::iter::repeat_n(SHUFFLE.split(' '), 3).flatten()).collect();
        let can_offer = |message: BackendMessage| match message {
            BackendMessage::BoardState { can_offer_draw, .. } => can_offer_draw,
            _ => panic!("expected BoardState"),
        };
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        session.mark_draw_offered();
        session.apply_stream_update(state(&line[..23].join(" "))).unwrap();
        session.mark_draw_offered();
        assert!(!can_offer(session.board_update()), "just offered at ply 23");
        // Back to ply 22: the ply-23 offer is gone, the ply-2 one is 20 plies back.
        assert!(!can_offer(session.apply_stream_update(state(&line[..22].join(" "))).unwrap().unwrap()));
        assert!(can_offer(session.apply_stream_update(state(&line[..23].join(" "))).unwrap().unwrap()));
        // A reconnect keeps both.
        session.mark_draw_offered();
        let (mut reconnected, mut resumed) = GameSession::from_game_full(&standard(&line[..23].join(" ")), "my-id").unwrap();
        reconnected.inherit_pending_requests(&mut session, &mut resumed);
        assert!(!can_offer(resumed), "the reconnect keeps the ply-23 offer");
        assert!(!can_offer(reconnected.apply_stream_update(state(&line[..22].join(" "))).unwrap().unwrap()),
            "and the ply-2 one under it");
    }

    // Drawer.yes ends a threefold position at once, for a player BotPlayer
    // lets offer a draw.
    #[test]
    fn a_threefold_repetition_turns_the_draw_offer_into_a_claim() {
        let claim = |message: BackendMessage| match message {
            BackendMessage::BoardState { draw_claim, can_offer_draw, .. } => (draw_claim, can_offer_draw),
            _ => panic!("expected BoardState"),
        };
        let (mut session, repeated) = GameSession::from_game_full(&standard(SHUFFLE), "my-id").unwrap();
        assert_eq!(claim(repeated), (Some("threefold"), true));
        let wire = serde_json::to_value(session.board_state()).unwrap();
        assert_eq!(wire["draw_claim"], "threefold");
        let (_, twice) = GameSession::from_game_full(&standard(&SHUFFLE[..SHUFFLE.len() - 5]), "my-id").unwrap();
        assert_eq!(claim(twice), (None, true));
        assert!(serde_json::to_value(session.board_state()).unwrap().get("can_offer_draw").is_some());

        session.mark_draw_offered();
        assert_eq!(claim(session.board_update()), (None, false));

        let mut ai = standard(SHUFFLE);
        ai.black.id = None;
        ai.black.ai_level = Some(3);
        let (_, against_ai) = GameSession::from_game_full(&ai, "my-id").unwrap();
        assert_eq!(claim(against_ai), (None, false));

        // The opponent's standing offer is accepted instead.
        let mut offered = standard(SHUFFLE);
        offered.state.bdraw = true;
        let (_, standing) = GameSession::from_game_full(&offered, "my-id").unwrap();
        assert_eq!(claim(standing), (None, false));
    }

    #[test]
    fn a_finished_draw_names_its_cause_like_lichess() {
        let reason = |game: GameFull| match GameSession::from_game_full(&game, "my-id").unwrap().1 {
            BackendMessage::BoardState { outcome: Some(outcome), .. } => (outcome.result, outcome.reason),
            _ => panic!("expected a finished board"),
        };
        let finished = |mut game: GameFull, status: &str, winner| {
            game.state.status = status.into();
            game.state.winner = winner;
            game
        };
        let draw = |reason: &str| ("draw".to_string(), reason.to_string());
        assert_eq!(reason(finished(full("fromPosition", "4k3/8/8/8/8/8/4q3/4K3 w - - 0 1", "e1e2"),
            "draw", GameWinner::Missing)), draw("Insufficient material"));
        assert_eq!(reason(finished(full("fromPosition", "8/8/8/8/8/5k2/8/R3K3 w - - 99 80", "a1a2"),
            "draw", GameWinner::Missing)), draw("Fifty moves without progress"));
        assert_eq!(reason(finished(standard(SHUFFLE), "draw", GameWinner::Missing)), draw("Threefold repetition"));
        let mut agreed = finished(standard("e2e4 e7e5"), "draw", GameWinner::Missing);
        agreed.state.wdraw = true;
        assert_eq!(reason(agreed), draw("Draw by agreement"));
        assert_eq!(reason(finished(standard("e2e4 e7e5"), "draw", GameWinner::Missing)), draw("Draw"));
        assert_eq!(reason(finished(standard("e2e4"), "timeout", GameWinner::Missing)), draw("Black left the game"));
        assert_eq!(reason(finished(standard("e2e4"), "timeout", GameWinner::Color(Color::White))),
            ("white".into(), "Black left the game".into()));
        assert_eq!(reason(finished(standard("e2e4"), "stalemate", GameWinner::Missing)), draw("Stalemate"));
    }

    // Pov.mightClaimWin and DrawForce both require the opponent to be on move.
    #[test]
    fn departure_claims_appear_only_on_the_opponents_turn() {
        let gone = OpponentDeparture { claim_win_in_seconds: Some(0), draw_claimable: true };
        for (moves, claimable) in [("e2e4 e7e5", false), ("e2e4", true)] {
            let (mut session, _) = GameSession::from_game_full(&standard(moves), "my-id").unwrap();
            session.opponent_departure = Some(gone);
            assert_eq!(session.claimable_departure(), claimable.then_some(gone), "{moves}");
            assert!(matches!(session.board_state(), BackendMessage::BoardState { opponent_departure, .. }
                if opponent_departure.is_some() == claimable), "{moves}");
        }
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4 e7e5"), "my-id").unwrap();
        session.opponent_departure = Some(gone);
        let moved = session.apply_accepted_move("e2e4 e7e5", "g1f3").unwrap().unwrap();
        assert!(matches!(moved, BackendMessage::BoardState { opponent_departure: Some(_), .. }));
        // The opponent's own move shows they are back (Lichess sends no
        // "back" for a Board or bot player), so the claim goes with it.
        let state = |moves: &str| serde_json::from_value::<GameState>(serde_json::json!({
            "moves": moves, "wtime": 590000, "btime": 590000, "winc": 0, "binc": 0, "status": "started",
        })).unwrap();
        session.apply_state_update(state("e2e4 e7e5 g1f3 b8c6")).unwrap();
        assert_eq!(session.opponent_departure, None);
        // Our own move keeps a standing departure, and a takeback does too.
        session.opponent_departure = Some(gone);
        session.apply_state_update(state("e2e4 e7e5 g1f3 b8c6 f1c4")).unwrap();
        assert_eq!(session.claimable_departure(), Some(gone));
        session.apply_state_update(state("e2e4 e7e5 g1f3")).unwrap();
        assert_eq!(session.opponent_departure, Some(gone));
    }

    // BotPlayer.claimDraw needs Game.drawable, which a noEarlyDraw game is
    // not before ply 60; the win claim (forceResignable) has no such rule.
    #[test]
    fn a_no_early_draw_game_offers_no_draw_claim_before_ply_60() {
        let gone = OpponentDeparture { claim_win_in_seconds: Some(0), draw_claimable: true };
        let shuffle = "g1f3 g8f6 f3g1 f6g8 ".repeat(15);
        for (moves, drawable) in [("e2e4".to_owned(), false), (format!("{shuffle}e2e4"), true)] {
            let (mut session, _) = GameSession::from_game_full(&standard(&moves), "my-id").unwrap();
            session.rules.no_early_draw = true;
            session.opponent_departure = Some(gone);
            let departure = session.claimable_departure().expect("the opponent is to move");
            assert_eq!(departure.draw_claimable, drawable, "{moves}");
            assert_eq!(session.draw_claim_refusal().is_none(), drawable, "{moves}");
            session.rules.no_early_draw = false;
            assert_eq!(session.claimable_departure(), Some(gone), "no rule, no limit: {moves}");
        }
    }

    // lila's countdown rounds down: a notice of 0 seconds can come up to a
    // second before Lichess takes the claim.
    #[test]
    fn a_claim_waits_out_the_second_a_notice_of_zero_may_round_down() {
        let (mut session, _) = GameSession::from_game_full(&standard("e2e4"), "my-id").unwrap();
        assert_eq!(session.claim_wait(boot_clock::now()), None, "no departure");
        session.note_departure(Some(OpponentDeparture { claim_win_in_seconds: Some(0), draw_claimable: true }));
        let now = boot_clock::now();
        let wait = session.claim_wait(now).expect("a notice of 0 just now");
        assert!(wait <= Duration::from_secs(1) && wait > Duration::from_millis(900), "{wait:?}");
        assert_eq!(session.claim_wait(now + Duration::from_secs(1)), None, "a second on");
        session.note_departure(Some(OpponentDeparture { claim_win_in_seconds: Some(4), draw_claimable: true }));
        assert_eq!(session.claim_wait(boot_clock::now()), None, "no claim before the countdown ends");
        session.note_departure(None);
        assert_eq!(session.claim_wait(boot_clock::now()), None);
    }

    #[test]
    fn berserk_halves_the_clock_at_once_and_forfeits_the_increment() {
        for (initial, increment, me, expected) in [
            (180_000, 0, "my-id", 90_000),
            (180_000, 2_000, "opponent-id", 90_000),
            // scalachess waives the penalty when the increment outweighs the base.
            (60_000, 2_000, "my-id", 60_000),
        ] {
            let mut game = standard(if me == "my-id" { "" } else { "e2e4" });
            game.tournament_id = Some("arena".into());
            game.clock = Some(serde_json::from_value(serde_json::json!({"initial": initial, "increment": increment})).unwrap());
            (game.state.wtime, game.state.btime, game.state.winc, game.state.binc) = (initial, initial, increment, increment);
            let (mut session, _) = GameSession::from_game_full(&game, me).unwrap();
            session.mark_berserked();
            let BackendMessage::BoardState { white_time_ms, black_time_ms, can_berserk, .. } =
                session.board_update() else { panic!() };
            let (own, other) = if me == "my-id" { (white_time_ms, black_time_ms) } else { (black_time_ms, white_time_ms) };
            assert_eq!((own, other, can_berserk), (expected, initial, false), "{initial}+{increment}");
            session.mark_berserked();
            assert_eq!(session.state.wtime.min(session.state.btime), expected);
        }

        for (berserked, expected) in [(false, 299_000), (true, 297_000)] {
            let mut game = standard("e2e4 e7e5");
            game.tournament_id = Some("arena".into());
            game.state.wtime = 300_000;
            let (mut session, _) = GameSession::from_game_full(&game, "my-id").unwrap();
            if berserked {
                session.mark_berserked();
            }
            session.state_received_at -= Duration::from_secs(3);
            let (preview, _canceled) = session.begin_move("g1f3", Some(4)).unwrap();
            assert!(matches!(preview, BackendMessage::MovePreview { white_time_ms, .. } if white_time_ms == expected));
        }
    }

    #[test]
    fn custom_setups_lichess_accepts_load_and_keep_non_standard_castles() {
        // Odds with an extra queen, a castling king on f1, and a Chess960 start.
        for (fen, legal) in [
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1", 18),
            ("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1", 25),
            ("nbbrknrq/pppppppp/8/8/8/8/PPPPPPPP/NBBRKNRQ w KQkq - 0 1", 19),
        ] {
            let loaded = GameSession::from_game_full(&full("fromPosition", fen, ""), "my-id");
            assert_eq!(loaded.map(|(session, _)| session.legal.len()).ok(), Some(legal), "{fen}");
        }
        // A castle with the king on f1 exists only as king-takes-rook, so the
        // predicted move and Lichess's echo agree without a rebuild.
        let king_f1 = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4K1R w KQkq - 0 1";
        let (mut session, _) = GameSession::from_game_full(&full("fromPosition", king_f1, ""), "my-id").unwrap();
        assert!(session.legal.iter().any(|m| m.from == "f1" && m.to == "h1"));
        session.apply_accepted_move("", "f1h1").unwrap().unwrap();
        let predicted = session.position_id;
        session.apply_stream_update(state("f1h1")).unwrap();
        assert_eq!(session.position_id, predicted);
        assert_eq!(session.state.moves, "f1h1");
    }
}

#[cfg(test)]
mod rematch_tests {
    use super::*;
    use crate::lichess::models::GameWinner;
    use serde_json::{json, Value};

    const ODDS: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";

    // A rated 10+5 game the account won as White against Bob.
    fn finished(changes: Value) -> GameFull {
        let mut game = json!({
            "type": "gameFull", "id": "g1", "variant": {"key": "standard", "name": "Standard"},
            "speed": "rapid", "rated": true, "initialFen": "startpos",
            "clock": {"initial": 600000, "increment": 5000},
            "white": {"id": "my-id", "name": "My-Id"}, "black": {"id": "bob", "name": "Bob"},
            "state": {"type": "gameState", "moves": "e2e4 e7e5", "wtime": 600000, "btime": 600000,
                      "winc": 5000, "binc": 5000, "status": "resign", "winner": "white"}
        });
        for (key, value) in changes.as_object().unwrap() {
            game[key] = value.clone();
        }
        serde_json::from_value(game).unwrap()
    }

    fn board_json(full: &GameFull, from_seek: bool) -> String {
        let (mut session, _) = GameSession::from_game_full(full, "my-id").unwrap();
        session.from_seek = from_seek;
        serde_json::to_string(&session.board_state()).unwrap()
    }

    fn rematch(full: &GameFull, from_seek: bool) -> Value {
        serde_json::from_str::<Value>(&board_json(full, from_seek)).unwrap()["rematch"].clone()
    }

    fn in_progress(full: &GameFull) -> GameFull {
        let mut live = full.clone();
        live.state.status = "started".into();
        live.state.winner = GameWinner::Missing;
        live
    }

    #[test]
    fn a_finished_friend_game_offers_the_same_terms_with_the_sides_swapped() {
        assert!(board_json(&finished(json!({})), false).contains(
            r#""rematch":{"username":"Bob","minutes":10,"increment":5,"rated":true,"color":"black"}"#));
        // As Black the rematch is played as White. A display name that is not
        // the account's own spelling is not trusted as its username.
        let as_black = finished(json!({
            "white": {"id": "bob", "name": "Robert"}, "black": {"id": "my-id"},
        }));
        assert_eq!(rematch(&as_black, false),
            json!({"username": "bob", "minutes": 10, "increment": 5, "rated": true, "color": "white"}));
    }

    #[test]
    fn a_game_in_progress_carries_no_rematch() {
        assert!(!board_json(&in_progress(&finished(json!({}))), true).contains("rematch"));
    }

    #[test]
    fn the_board_update_that_ends_the_game_carries_the_rematch() {
        let full = finished(json!({}));
        let (mut session, _) = GameSession::from_game_full(&in_progress(&full), "my-id").unwrap();
        // Lichess can correct the mode at the finish (the account stream).
        session.rated = false;
        let reply = serde_json::to_value(session.apply_state_update(full.state).unwrap()).unwrap();
        assert_eq!(reply["rematch"],
            json!({"username": "Bob", "minutes": 10, "increment": 5, "rated": false, "color": "black"}));
    }

    #[test]
    fn a_computer_rematch_keeps_the_level_and_clock() {
        let full = finished(json!({"rated": false, "black": {"aiLevel": 3}}));
        assert_eq!(rematch(&full, false),
            json!({"level": 3, "minutes": 10, "increment": 5, "rated": false, "color": "black"}));
        // Lichess picks a computer game's Chess960 start whatever is sent.
        let start = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        let chess960 = finished(json!({
            "rated": false, "black": {"aiLevel": 3}, "variant": {"key": "chess960", "name": "Chess960"}, "initialFen": start,
        }));
        assert_eq!(rematch(&chess960, false), json!({
            "level": 3, "minutes": 10, "increment": 5, "rated": false, "color": "black", "variant": "chess960",
        }));
        // From Position it keeps.
        let odds = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBN1 w Qkq - 0 1";
        let from_position = finished(json!({
            "rated": false, "black": {"aiLevel": 3}, "variant": {"key": "fromPosition", "name": "From Position"}, "initialFen": odds,
        }));
        assert_eq!(rematch(&from_position, false)["fen"], odds);
    }

    #[test]
    fn a_correspondence_rematch_keeps_the_days_per_move() {
        let full = finished(json!({"speed": "correspondence", "clock": null, "daysPerTurn": 3}));
        assert_eq!(rematch(&full, false), json!({"username": "Bob", "days": 3, "rated": true, "color": "black"}));
        // Days outside the challenge set cannot be sent back.
        let odd = finished(json!({"speed": "correspondence", "clock": null, "daysPerTurn": 4}));
        assert!(rematch(&odd, true).is_null());
    }

    #[test]
    fn a_from_position_rematch_restarts_from_the_same_position() {
        let full = finished(json!({
            "rated": false, "variant": {"key": "fromPosition", "name": "From Position"}, "initialFen": ODDS,
        }));
        assert_eq!(rematch(&full, false),
            json!({"username": "Bob", "minutes": 10, "increment": 5, "rated": false, "color": "black", "fen": ODDS}));
        // Lichess refuses a rated From Position challenge, so one is never sent.
        let rated = finished(json!({
            "rated": true, "variant": {"key": "fromPosition", "name": "From Position"}, "initialFen": ODDS,
        }));
        assert_eq!(rematch(&rated, false)["rated"], false);
    }

    // As Lichess's own first Chess960 rematch: the same start, sides swapped.
    #[test]
    fn a_chess960_rematch_repeats_its_start_as_chess960() {
        let start = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        let chess960 = json!({"key": "chess960", "name": "Chess960"});
        assert_eq!(rematch(&finished(json!({"variant": chess960, "initialFen": start})), false), json!({
            "username": "Bob", "minutes": 10, "increment": 5, "rated": true, "color": "black",
            "fen": start, "variant": "chess960",
        }));
        // Lichess rates a Chess960 challenge only with a clock.
        let correspondence = finished(json!({
            "variant": chess960, "initialFen": start, "speed": "correspondence", "clock": null, "daysPerTurn": 3,
        }));
        assert_eq!(rematch(&correspondence, false)["rated"], false);
        // A start Lichess would not take as Chess960 is left for it to pick.
        let unknown = finished(json!({"variant": chess960, "initialFen": "startpos"}));
        let terms = rematch(&unknown, false);
        assert_eq!((terms.get("fen"), &terms["variant"]), (None, &json!("chess960")), "{terms}");
    }

    // lila's API takes a 15, 30, 45 or 90 s start (ApiConfig.clockLimitSeconds,
    // HookConfig.validateTime), which goes as seconds in place of minutes.
    #[test]
    fn a_start_under_whole_minutes_is_repeated_in_seconds() {
        assert_eq!(rematch(&finished(json!({"clock": {"initial": 90000, "increment": 3000}})), false),
            json!({"username": "Bob", "limit_seconds": 90, "increment": 3, "rated": true, "color": "black"}));
        for (initial, seconds) in [(15_000, 15), (30_000, 30), (45_000, 45)] {
            let full = finished(json!({"clock": {"initial": initial, "increment": 10_000}, "black": {"aiLevel": 2}, "rated": false}));
            assert_eq!(rematch(&full, false),
                json!({"level": 2, "limit_seconds": seconds, "increment": 10, "rated": false, "color": "black"}));
        }
        // A seek takes the same starts, so a new opponent is offered too.
        assert_eq!(rematch(&finished(json!({"clock": {"initial": 90000, "increment": 10000}})), true),
            json!({"username": "Bob", "limit_seconds": 90, "increment": 10, "rated": true, "color": "black", "new_opponent": true}));
        // A minute is a whole minute.
        assert_eq!(rematch(&finished(json!({"clock": {"initial": 60000, "increment": 3000}})), false)["minutes"], json!(1));
    }

    #[test]
    fn games_the_challenge_form_cannot_repeat_offer_nothing() {
        for changes in [
            // Arena games have no rematch on Lichess either.
            json!({"tournamentId": "arena001"}),
            // Unlimited time: no clock and no days.
            json!({"speed": "correspondence", "clock": null}),
            // Clocks lila's API forms would refuse: a start that is neither
            // whole minutes nor 15, 30, 45 or 90 s, or a part-second increment.
            json!({"clock": {"initial": 20000, "increment": 5000}}),
            json!({"clock": {"initial": 150000, "increment": 5000}}),
            json!({"clock": {"initial": 90500, "increment": 5000}}),
            json!({"clock": {"initial": 600000, "increment": 500}}),
            // An anonymous opponent cannot be challenged.
            json!({"black": {"name": "Anonymous"}}),
            // The account's side is a guess.
            json!({"white": {"id": "someone"}}),
        ] {
            assert!(rematch(&finished(changes.clone()), false).is_null(), "{changes}");
        }
        // A seek cannot repeat a guessed side or an arena pairing either.
        assert!(rematch(&finished(json!({"tournamentId": "arena001"})), true).is_null());
        assert!(rematch(&finished(json!({"white": {"id": "someone"}})), true).is_null());
    }

    // Rematcher.couldRematch needs nonMandatory, and the board names the event.
    #[test]
    fn an_event_game_offers_no_rematch() {
        let board = |changes: Value, event: Option<PairedEvent>| {
            let (mut session, _) = GameSession::from_game_full(&finished(changes), "my-id").unwrap();
            session.paired_event = event;
            session.from_seek = true;
            serde_json::to_value(session.board_state()).unwrap()
        };
        for (event, name) in [(PairedEvent::Swiss, "swiss"), (PairedEvent::Simul, "simul")] {
            let finished = board(json!({}), Some(event));
            assert!(finished["rematch"].is_null(), "{name}");
            assert_eq!(finished["paired_event"], name);
        }
        let arena = board(json!({"tournamentId": "arena001"}), None);
        assert_eq!((&arena["paired_event"], &arena["rematch"]), (&json!("arena"), &Value::Null));
        let friend = board(json!({}), None);
        assert!(friend.get("paired_event").is_none() && friend["rematch"].is_object(), "{friend}");
    }

    #[test]
    fn a_no_rematch_challenge_offers_no_rematch() {
        let rematch = |rules: ChallengeRules| {
            let (mut session, _) = GameSession::from_game_full(&finished(json!({})), "my-id").unwrap();
            session.rules = rules;
            serde_json::to_value(session.board_state()).unwrap()["rematch"].clone()
        };
        assert!(rematch(ChallengeRules { no_rematch: true, ..ChallengeRules::default() }).is_null());
        assert!(rematch(ChallengeRules { no_abort: true, no_early_draw: true, ..ChallengeRules::default() }).is_object());
    }

    // GameSource.yaml's lobby and pool games can seek again with the same
    // clock and mode. Challenges and seeks take up to 180 s per move.
    #[test]
    fn a_seek_game_also_offers_a_new_opponent() {
        assert_eq!(rematch(&finished(json!({})), true), json!({
            "username": "Bob", "minutes": 10, "increment": 5, "rated": true, "color": "black", "new_opponent": true,
        }));
        let slow_increment = finished(json!({"clock": {"initial": 600000, "increment": 120000}}));
        assert_eq!(rematch(&slow_increment, false),
            json!({"username": "Bob", "minutes": 10, "increment": 120, "rated": true, "color": "black"}));
        assert_eq!(rematch(&slow_increment, true),
            json!({"username": "Bob", "minutes": 10, "increment": 120, "rated": true, "color": "black", "new_opponent": true}));
        let beyond = finished(json!({"clock": {"initial": 600000, "increment": 181000}}));
        assert!(rematch(&beyond, false).is_null());
        let anonymous = finished(json!({"black": {"name": "Anonymous"}}));
        assert_eq!(rematch(&anonymous, true),
            json!({"minutes": 10, "increment": 5, "rated": true, "color": "black", "new_opponent": true}));
    }
}

#[cfg(test)]
#[path = "session_scenarios.rs"]
mod scenarios;
