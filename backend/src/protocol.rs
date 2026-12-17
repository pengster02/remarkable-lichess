use crate::qr::QrMatrix;
use crate::variations::ReviewVariations;
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::num::NonZeroU32;

pub const MSG_TYPE_FRONTEND_TO_BACKEND: u32 = 1;
pub const MSG_TYPE_BACKEND_TO_FRONTEND: u32 = 2;
/// The backend package version, shown in Settings' About section. The frontend
/// ships in the same bundle, so one version describes both.
pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");

fn default_true() -> bool {
    true
}

fn default_board_theme() -> String {
    "brown".to_owned()
}

fn default_piece_set() -> String {
    "cburnett".to_owned()
}

fn default_random_color() -> String {
    "random".to_owned()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct LegalMove {
    pub from: String,
    pub to: String,
    pub promotion: Option<String>,
    // SAN with its check or mate suffix ("Nf3", "exd6", "O-O", "e8=Q#") lets a
    // move prompt name the move. Squares alone read as "g1–f3", and a second
    // SAN generator in QML would duplicate disambiguation and suffix rules.
    // Optional so older snapshots and hand-written fixtures still parse.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub san: Option<String>,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct HistoryCapture {
    pub ply: usize,
    pub piece: String,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(untagged)]
pub enum CaptureHistoryUpdate {
    Full { capture_history: Box<[HistoryCapture]> },
    Append { appended_capture: String },
}

// A compact integer is exact in QML. FEN alone repeats across lines, and
// sending the whole history with each move would duplicate the board snapshot.
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq, Eq)]
#[serde(transparent)]
pub struct PositionId(pub u32);

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct MoveRequest {
    pub from: String,
    pub to: String,
    pub promotion: Option<String>,
    pub request_id: Option<u32>,
    pub expected_position_id: Option<PositionId>,
}

// These intents keep the user's operation explicit. A bare boolean can change
// meaning in flight, and separate command types would duplicate the reply gate.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum OfferIntent {
    Offer,
    Accept,
    Decline,
    Cancel,
}

#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
pub struct OfferRequest {
    pub accept: bool,
    pub request_id: Option<u32>,
    pub offer_intent: Option<OfferIntent>,
    pub expected_position_id: Option<PositionId>,
}

// The opponents' ratings a seek accepts, both ends included: the API's
// `ratingRange` ("1500-1800"). New game works it out from your rating, as
// Lichess mobile does; the backend checks it before it is sent. Numbers
// instead of the API's string keep a malformed range from reaching Lichess.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
pub struct RatingRange {
    pub min: u32,
    pub max: u32,
}

// The creation routes Lichess rate-limits together per address: seeks and
// computer games (setupPost), challenges and open links (challenge.create.ip).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CreationRoutes {
    SeeksAndComputer,
    ChallengesAndLinks,
}

// A delay alone would label maintenance as rate limiting. A separate
// message would duplicate the game-scoped reconnect lifecycle.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReadWaitReason {
    RateLimited,
    Unavailable,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct GameStreamFinish {
    pub aborted: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rated: Option<bool>,
}

// One envelope carries the board identity without duplicating a field across
// commands. Inferring it from the active session can target a different game.
#[cfg(any(feature = "transport", test))]
#[derive(Deserialize)]
pub(crate) struct FrontendRequest {
    pub expected_game_id: Option<String>,
    #[serde(flatten)]
    pub message: FrontendMessage,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum FrontendMessage {
    StartLogin { request_id: Option<u32> },
    CancelLogin { request_id: Option<u32> },
    // Confirm only the current screen's verified result. Installing from the
    // worker can race a method switch; returning the token exposes a credential.
    CompleteSignIn { request_id: u32 },
    #[serde(alias = "ActivateSavedToken")]
    RetryAuthentication,
    // Still reachable behind "Enter a token instead" on the sign-in screen, for
    // networks where the phone can't reach this tablet (see LoginScreen.qml).
    SaveToken { token: String, request_id: Option<u32> },
    RequestHome {
        request_id: Option<u32>,
        #[serde(default)]
        games_only: bool,
        #[serde(default)]
        replay_cached: bool,
    },
    // A ratings retry leaves games alone. Retrying all of Home repeats unrelated
    // reads, and another flag on RequestHome can conflict with games_only.
    RequestHomeRatings {
        request_id: u32,
        #[serde(default)]
        replay_cached: bool,
    },
    // Attaches this specific game's stream if it isn't already being tracked --
    // replaces the old behavior of RequestHome always auto-attaching whichever
    // game happened to be `now_playing.first()`, which only worked because Home
    // only ever surfaced one resumable game to begin with. Now that Home lists
    // every ongoing game (see HomeState's ongoing_games), the frontend has to
    // say which one the user actually picked.
    ResumeGame { game_id: String },
    RequestBoardSnapshot { game_id: String },
    LeaveGame { game_id: String },
    // `color` is "white"/"black"/"random" -- same enum Lichess's own
    // ChallengeColor.yaml uses for both /api/board/seek and /api/challenge/{username}.
    // `days` (correspondence, days per move) replaces the omitted clock fields.
    // A separate correspondence message would duplicate each action's scoped
    // replies, while an enum on the wire drops a bad value before that reply.
    // A correspondence seek omits `color` too: the spec offers it only for
    // real-time seeks. `rating_range` is left out for any opponent; the spec
    // offers it to both kinds of seek.
    CreateSeek {
        #[serde(default)]
        minutes: u32,
        // A starting time of 15, 30, 45 or 90 s, which `minutes` cannot
        // name, sent with `minutes` 0; every creation message takes it.
        #[serde(default)]
        limit_seconds: Option<u32>,
        #[serde(default)]
        increment: u32,
        #[serde(default)]
        days: Option<u32>,
        rated: bool,
        #[serde(default = "default_random_color")]
        color: String,
        #[serde(default)]
        rating_range: Option<RatingRange>,
        #[serde(default)]
        variant: Option<String>,
        request_id: Option<u32>,
    },
    // `fen` restarts a game from a position (a Rematch of one). The challenge
    // specs take it for unrated games (FromPositionFEN.yaml), and Lichess makes
    // a non-initial position From Position itself (lila ApiConfig.autoVariant).
    // `variant` is "standard" (the default) or "chess960", whose `fen`, if any,
    // must be one of its starts; every creation message takes it.
    CreateChallenge {
        username: String,
        #[serde(default)]
        minutes: u32,
        #[serde(default)]
        limit_seconds: Option<u32>,
        #[serde(default)]
        increment: u32,
        #[serde(default)]
        days: Option<u32>,
        rated: bool,
        color: String,
        #[serde(default)]
        fen: Option<String>,
        #[serde(default)]
        variant: Option<String>,
        request_id: Option<u32>,
    },
    ChallengeAi {
        level: u8,
        #[serde(default)]
        minutes: u32,
        #[serde(default)]
        limit_seconds: Option<u32>,
        #[serde(default)]
        increment: u32,
        #[serde(default)]
        days: Option<u32>,
        // Omission keeps the legacy random choice. A required field breaks older clients, and a wire enum drops invalid choices before the scoped reply.
        color: Option<String>,
        #[serde(default)]
        fen: Option<String>,
        #[serde(default)]
        variant: Option<String>,
        request_id: Option<u32>,
    },
    #[serde(alias = "CancelSeek")]
    CancelMatch { request_id: Option<u32> },
    MakeMove { #[serde(flatten)] request: MoveRequest },
    Resign { request_id: Option<u32> },
    DrawAction { #[serde(flatten)] request: OfferRequest },
    TakebackAction { #[serde(flatten)] request: OfferRequest },
    Abort { request_id: Option<u32> },
    Berserk { request_id: Option<u32> },
    AddTime { seconds: u32, request_id: Option<u32> },
    ClaimVictory { request_id: Option<u32> },
    ClaimDraw { request_id: Option<u32> },
    /// Router scenarios only (test-endpoint builds, which refuse to build
    /// with `production`): a suspend of this long, staged with
    /// `boot_clock::simulate_sleep`. No other build parses it.
    #[cfg(feature = "test-endpoint")]
    SimulateSleep { milliseconds: u64 },
    // One of chat::START_PRESETS or chat::END_PRESETS, to the player room of
    // the open board's game. Any other text is refused before any request.
    // Answered by ChatSent or ChatFailed, keyed by game and text: each preset
    // goes once per game, so the pair names the request.
    SendChat { game_id: String, text: String },
    RequestChallenges {
        // A fresh Home needs the account snapshot. Always replaying adds traffic on
        // manual retry, and a frontend copy misses changes while detached.
        #[serde(default)]
        replay_cached: bool,
    },
    AcceptChallenge { id: String, request_id: Option<u32> },
    DeclineChallenge { id: String, request_id: Option<u32> },
    // Withdraws a challenge the account sent (PendingChallenges.outgoing).
    CancelChallenge { id: String, request_id: Option<u32> },
    RequestSettings,
    SaveSettings {
        // Match each whole-settings write. Untagged echoes can undo newer edits, while waiting for each reply can strand edits on exit.
        #[serde(default)]
        request_id: Option<u32>,
        // Omission preserves an existing choice. Defaulting to light would erase it, while a required field would reject older clients.
        #[serde(default)]
        dark_mode: Option<bool>,
        // "never", "premove" or "always" (settings::AutoQueen), checked by the
        // backend like confirm_moves; older clients send only the switch it
        // replaced, and a save with neither keeps the saved choice.
        #[serde(default)]
        auto_queen: Option<String>,
        #[serde(default)]
        auto_queen_promotion: Option<bool>,
        // "never", "correspondence", "correspondence_unlimited" or "always"
        // (settings::ConfirmMoves), checked by the backend. A string keeps a
        // bad value from rejecting the whole save; older clients send only the
        // switch it replaced.
        #[serde(default)]
        confirm_moves: Option<String>,
        #[serde(default)]
        move_confirmation: Option<bool>,
        #[serde(default)]
        minimal_highlights: bool,
        #[serde(default = "default_true")]
        premoves_enabled: bool,
        #[serde(default = "default_true")]
        live_clock_enabled: bool,
        #[serde(default = "default_board_theme")]
        board_theme: String,
        #[serde(default = "default_piece_set")]
        piece_set: String,
        #[serde(default = "default_true")]
        show_coordinates: bool,
        #[serde(default = "default_true")]
        show_captured_pieces: bool,
        #[serde(default = "default_true")]
        highlight_last_move: bool,
        #[serde(default)]
        confirm_resign: bool,
    },
    // Clears the saved token (see backend/src/settings.rs's sibling token file)
    // and resets to the logged-out state -- there was previously no in-app way
    // to do this at all short of editing files on the device directly. The
    // token is also revoked at Lichess; SignedOut reports whether that worked.
    LogOut,
    // Settings' About section. Asked for on demand: a startup field would sit
    // in main.qml's state only for one screen to read.
    RequestAppInfo,
    // Match replies to one filter request. Comparing filter values fails
    // when a filter is reused, while FIFO replies can expose stale rows.
    RequestGameHistory {
        request_id: Option<u32>,
        #[serde(default)]
        rated: Option<bool>,
        #[serde(default)]
        speed: Option<String>,
        #[serde(default)]
        color: Option<String>,
        #[serde(default)]
        cursor: Option<HistoryCursor>,
    },
    CancelGameHistory { request_id: u32 },
    RequestPgnExport { game_id: String, request_id: u32 },
    CancelPgnExport { request_id: u32 },
    // POST /api/challenge/open -- a shareable link either side can open to start
    // the game, no destination username needed (unlike CreateChallenge). Uses
    // the same minutes/increment/rated fields as CreateSeek/CreateChallenge; no
    // `color` field since the *joiner* picks color by which of urlWhite/urlBlack
    // they open, not the creator (see BackendMessage::OpenChallengeCreated).
    CreateOpenChallenge {
        #[serde(default)]
        minutes: u32,
        #[serde(default)]
        limit_seconds: Option<u32>,
        increment: u32,
        rated: bool,
        #[serde(default)]
        variant: Option<String>,
        request_id: Option<u32>,
    },
    // Sent when GameHistoryScreen's user taps a finished game's row -- backend
    // fetches its full move list and replays it once (see game::replay), so
    // GameReviewScreen can navigate purely by array indexing, no chess logic
    // or network round-trip per step (see the game-review design spec).
    RequestGameMoves {
        game_id: String,
        #[serde(default)]
        request_id: Option<u32>,
        // Source evidence can require an explicit setup even when no Board
        // position was available.
        #[serde(default)]
        requires_initial_fen: bool,
        // An explicit archive position must still agree. Recovering an omitted
        // setup also requires verification against the terminal line digest.
        #[serde(default)]
        expected_initial_fen: Option<String>,
        // A digest also covers terminal deltas. Sending the whole line grows
        // the request, and final-FEN equality misses transpositions.
        #[serde(default)]
        expected_line_hash: Option<String>,
        #[serde(default)]
        retry_from_request_id: Option<u32>,
        // Keeps a local check off the network if the UI's cooldown and the
        // backend's deadline differ. Guessing from the retry ID would also block fresh fallback.
        #[serde(default)]
        local_archive_only: bool,
    },
    CancelGameReview {
        request_id: u32,
        #[serde(default)]
        retain_archive: bool,
    },
    RequestReviewVariations { review_id: u32 },
    SaveReviewVariations { review_id: u32, request_id: u32, variations: ReviewVariations },
    RequestCloudEvaluation { fen: String, request_id: Option<u32>, review_id: Option<u32> },
    CancelCloudEvaluations { review_id: u32 },
    RequestOpeningExplorer {
        #[serde(flatten)]
        request: OpeningExplorerRequest,
    },
    CancelOpeningExplorer { review_id: u32 },
    RequestAnalysisPosition { fen: String, request_id: Option<u32> },
    MakeAnalysisMove {
        fen: String,
        from: String,
        to: String,
        promotion: Option<String>,
        request_id: Option<u32>,
    },
}

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
pub enum GameAction {
    Resign,
    Draw,
    Takeback,
    Abort,
    Berserk,
    AddTime,
    ClaimVictory,
    ClaimDraw,
}

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
pub struct GameActionRequest {
    pub action: GameAction,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub request_id: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub seconds: Option<u32>,
}

/// A board action still on its way, as a resumed board shows it.
#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
pub struct PendingGameActionView {
    #[serde(flatten)]
    pub request: GameActionRequest,
    /// For a takeback or draw: an offer or acceptance (true), or a decline or
    /// withdrawal (false).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub accept: Option<bool>,
}

impl GameActionRequest {
    pub fn new(action: GameAction, request_id: Option<u32>) -> Self {
        Self { action, request_id, seconds: None }
    }
}

// Keep the original clock fields for older frontends. A nested replacement
// would drop them, and formatted strings would make units and localization opaque.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ChallengeTimeControlKind {
    Clock,
    Correspondence,
    Unlimited,
    Unknown,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct ChallengeInfo {
    pub id: String,
    pub challenger: String,
    // Shown beside the name as Lichess does: "IM Owl 1500?".
    #[serde(skip_serializing_if = "Option::is_none")]
    pub challenger_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub challenger_rating: Option<u32>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub challenger_provisional: bool,
    // The side accepting gives the account: "white", "black" or "random",
    // by lila's challenge view.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub your_color: Option<String>,
    // Known lila GameRule keys, in Lichess's order.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub rules: Vec<String>,
    // A From Position challenge's starting placement (the FEN's validated
    // first field), drawn as lila's challenge menu draws it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub initial_placement: Option<String>,
    pub limit_seconds: Option<u32>,
    pub increment_seconds: Option<u32>,
    pub time_control: ChallengeTimeControlKind,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub days_per_turn: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub variant: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rated: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub board_supported: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub board_unavailable_reason: Option<String>,
    // The finished game an opponent's rematch offer follows. Accepting it is
    // the opponent's Rematch; a new challenge would not answer it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rematch_of: Option<String>,
}

// A challenge the account sent that Lichess still holds open. Read back
// from disk for a lost one (lost_challenges).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct OutgoingChallenge {
    pub id: String,
    // Who it was sent to; absent for an open challenge (a link anyone can
    // take), which is then marked `open`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub opponent: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub opponent_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub opponent_rating: Option<u32>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub opponent_provisional: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub open: bool,
    // The side the account asked for: "white", "black" or "random"; from a
    // position, the side drawn for a random choice.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub your_color: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub initial_placement: Option<String>,
    pub limit_seconds: Option<u32>,
    pub increment_seconds: Option<u32>,
    pub time_control: ChallengeTimeControlKind,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub days_per_turn: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub variant: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rated: Option<bool>,
}

// A standard speed rating from a category the account has played.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct RatingSummary {
    pub speed: String,
    pub rating: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub provisional: Option<bool>,
}

// A now-playing row from the account list or an authenticated gameStart.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct OngoingGameSummary {
    pub game_id: String,
    pub opponent_name: Option<String>,
    pub opponent_rating: Option<u32>,
    pub is_my_turn: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub correspondence_seconds_left: Option<u32>,
    // An optional per-game age preserves both clocks' phases. A single age
    // resets one clock, while subtracting whole seconds loses its next tick.
    // A running real-time clock (clock_running) is aged the same way.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub correspondence_age_ms: Option<u64>,
    // As with invitations, keep the label key and the backend's compatibility
    // decision. A QML allowlist could drift and a required flag would lose unknown.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub variant: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub board_supported: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub board_unavailable_reason: Option<String>,
    // Home's board thumbnail: the FEN's validated placement field, the
    // account's side ("white"/"black", the thumbnail's orientation), and the
    // last move's two squares ("e2e4"). Absent fields leave a text-only row.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fen: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_move: Option<String>,
    // A known Lichess speed key. Home names real-time speeds; correspondence
    // keeps its deadline wording.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub speed: Option<String>,
    // The account's real-time clock on its turn, like correspondence_seconds_left
    // for deadlines. It runs only after the account's first move: before that
    // Lichess counts the first-move timer instead, so a ticking label would lie.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clock_seconds_left: Option<u32>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub clock_running: bool,
    // Your time on your turn before your first move (the clock's or the
    // deadline's start), which Lichess sends but its lobby never shows: the
    // first-move timer runs instead. Only for placing a started game where
    // Lichess's order (Pov.priority) would, never for a label.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unstarted_seconds_left: Option<u32>,
    // Your turn before your first move, clock or none (an unlimited game
    // has neither time): Lichess lists such a game ahead of those you have
    // moved in (Pov.priority). For ordering only, like the time above.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub unmoved: bool,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct CachedHomeGames {
    pub games: Vec<OngoingGameSummary>,
    pub age_ms: u64,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct HomeGamesWait {
    pub retry_after_ms: u64,
    pub message: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cached_games: Option<CachedHomeGames>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct HomeRatingsWait {
    pub retry_after_ms: u64,
    pub message: &'static str,
    pub ratings: Vec<RatingSummary>,
}

// Boxed inside BoardState so rich identity stays one typed value without making
// the whole message enum large. Alternatives were ten flat optional fields
// (simpler JSON, larger enum) or an untyped map (smaller API, weaker guarantees).
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct PlayerIdentity {
    pub id: Option<String>,
    pub name: Option<String>,
    pub title: Option<String>,
    pub rating: Option<u32>,
    pub provisional: bool,
    // Stockfish's level (1-8) for a computer opponent. Lichess answers some
    // actions differently there, e.g. it takes a move back at once.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ai_level: Option<u8>,
}

// Delivered separately so optional profile enrichment can never delay or enlarge
// BoardState. Alternatives were nesting it in every BoardState (repeated bytes and
// UI churn) or a generic JSON map (less protocol churn, but no compile-time shape).
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct PlayerStatusSummary {
    pub id: String,
    pub title: Option<String>,
    pub online: bool,
    pub playing: bool,
    pub streaming: bool,
    pub patron: bool,
    pub flair: Option<String>,
}

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
pub struct OpponentDeparture {
    pub claim_win_in_seconds: Option<u64>,
    /// False while the game's rules forbid a draw (noEarlyDraw before ply
    /// 60): Lichess refuses the draw claim then, though not the win claim.
    pub draw_claimable: bool,
}

// Available whole-game measurements for the signed-in player.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct GameAnalysisSummary {
    pub inaccuracies: Option<u32>,
    pub mistakes: Option<u32>,
    pub blunders: Option<u32>,
    pub acpl: Option<u32>,
    pub accuracy: Option<u32>,
}

// One past game from GET /api/games/user/{username} (confirmed against
// lichess-org/api's GameJson.yaml/GamePlayers.yaml/GamePlayerUser.yaml schemas),
// already reduced to this account's point of view server-side (your_color/result)
// so the frontend never needs to know its own username to render this list.
// Lichess can cut between games created in the same millisecond. A bare
// timestamp drops ties, and a row offset assumes a stable order within ties.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct HistoryCursor {
    pub until_ms: i64,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub seen_at_cutoff: BTreeSet<String>,
    // Count observed repeats at this timestamp. A fixed allowance can miss
    // more repeats, while a second fetch would add a request to one tap.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub extra_rows_at_cutoff: Option<NonZeroU32>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct HistoryGameSummary {
    pub game_id: String,
    pub opponent_name: Option<String>,
    pub opponent_rating: Option<u32>,
    // The opponent's rating is provisional ("1555?" on Lichess). Absent otherwise.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub opponent_provisional: bool,
    pub your_color: Option<&'static str>,
    // Neutral winner colors are sent when user perspective is unavailable.
    pub result: String,
    // How the game actually ended -- "Checkmate"/"Resignation"/"Time forfeit"/
    // etc. (see game::outcome::outcome), distinct from `result`
    // above: two "win"s can still differ in how they happened, which
    // win/loss/draw alone can't convey.
    pub termination: String,
    // This account's own rating change from this one game (None for a casual
    // game, which Lichess never rates at all) -- was already present in the
    // GET /api/games/user payload (GamePlayerUser.ratingDiff) but previously
    // unmodeled/unused.
    pub rating_diff: Option<i32>,
    pub your_analysis: Option<GameAnalysisSummary>,
    pub rated: Option<bool>,
    pub variant: Option<String>,
    // Missing metadata still goes to export validation. Assuming Standard can
    // hide the variant, and a second rules table in QML can drift.
    pub review_supported: Option<bool>,
    pub speed: Option<String>,
    pub opening_name: Option<String>,
    pub created_at_ms: Option<i64>,
    // Lichess's clock terms in seconds ("Blitz 3+2"), or correspondence days
    // per move. Omitted when the export has none, so older rows are unchanged;
    // a preformatted label would hide the units from the frontend.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clock_initial_seconds: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clock_increment_seconds: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub days_per_turn: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ReviewGameDetails {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub variant: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub speed: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub opening_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub created_at_ms: Option<i64>,
}

// Aligned with GameMoves.moves. A ply can have a judgment without a usable score.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct MoveAnalysis {
    // Centipawns, from White's perspective (positive favors White).
    pub eval_cp: Option<i32>,
    // Moves to forced mate from White's perspective. Zero means already mated.
    pub mate_in: Option<i32>,
    // "Inaccuracy"/"Mistake"/"Blunder", or None for an unremarkable move.
    pub judgment: Option<String>,
    // e.g. "Blunder. Nxg6 was best." -- Lichess's own ready-made caption,
    // shown as-is rather than reconstructed from the best move and variation.
    pub judgment_comment: Option<String>,
    // Lichess's best move from the position before this ply ("d5e4",
    // "e7e8q"), checked legal there; castling is the king's own move. Review
    // draws it as the judged move's arrow. Omitted when absent or illegal.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub best: Option<String>,
    // Lichess's suggested line from the position before this ply, starting
    // with `best`, in SAN, replayed legal: at most 20 plies, cut at the first
    // move that is not legal. Only judged moves have one. Dropped first when
    // a review is too large to send.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub best_line: Option<Vec<String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct GameOutcome {
    pub result: String,
    pub reason: String,
    // A finished snapshot can recover a missed account event. Replaying an
    // event requires a cache, and a separate lookup adds a request on reopen.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rating_diff: Option<i32>,
}

impl GameOutcome {
    pub(crate) fn with_rating_diff(mut self, rating_diff: Option<i32>) -> Self {
        self.rating_diff = rating_diff.filter(|_| self.result != "aborted");
        self
    }
}

// What the result card's Rematch and New opponent send, built from the
// finished game in CreateChallenge/ChallengeAi/CreateSeek's own fields.
// Personal tokens have no rematch offer, so a rematch is an ordinary challenge
// with the sides swapped, as lila's ChallengeMaker builds one. Parsing
// game_details would couple the card to display copy, and a separate message
// could arrive after the card.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct RematchTerms {
    // The opponent's Lichess username, or the computer's level (1-8). Neither
    // for an opponent who cannot be challenged (anonymous), which leaves only
    // a new pairing.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub username: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub level: Option<u8>,
    // The game's clock in whole minutes and seconds per move, or its days per
    // move; never both.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub minutes: Option<u32>,
    // In place of `minutes`, a clock of 15, 30, 45 or 90 s, to send back as
    // the creation message's `limit_seconds`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub limit_seconds: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub increment: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub days: Option<u32>,
    pub rated: bool,
    // The side the account takes in the rematch: the one it did not play.
    pub color: &'static str,
    // A From Position or Chess960 game's start, which its rematch keeps, as
    // Lichess's own first Chess960 rematch does (lila Rematcher).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fen: Option<String>,
    // "chess960" for a Chess960 game, to send back in the creation message;
    // none for Standard and From Position.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub variant: Option<&'static str>,
    // The game came from an open seek (lobby or pool) at a speed this device
    // seeks (Rapid or slower), so a seek with the same clock and mode finds a
    // new opponent.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub new_opponent: bool,
}

impl RematchTerms {
    /// lila ApiConfig.validRated: no rated From Position challenge, and a
    /// variant other than Standard (Chess960) is rated only with a clock.
    pub fn may_be_rated(&self) -> bool {
        match self.variant {
            Some(_) => self.days.is_none(),
            None => self.fen.is_none(),
        }
    }

    pub fn challenges_opponent(&self) -> bool {
        self.username.is_some() || self.level.is_some()
    }
}

// An explicit "aborted" result replaces a stale winner. Omitting the result
// preserves it for incomplete exports, while a separate flag can conflict.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct ReviewOutcome {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<&'static str>,
    pub termination: String,
    // Keep the fallback label in the packet. Omitting it loses the empty-state
    // explanation, while comparing its translated text would couple merging to UI copy.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub termination_unspecified: bool,
    // Reason-only replies need compatibility evidence. Matching display text
    // depends on wording, while a full result would invent the missing winner.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub draw_compatible: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unidentified_sides: Option<UnidentifiedSides>,
}

// The opponent is scoped to the verified seat. Sending both players exposes
// unused fields, while a combined display string cannot preserve sparse fields.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct ReviewOpponent {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rating: Option<u32>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub name_is_fallback: bool,
    // The rating is provisional ("1555?" on Lichess). Absent otherwise.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub provisional: bool,
}

// A side-specific value preserves earlier evidence only where the export lacks
// an ID. A boolean also permits occupied seats, and raw IDs expose account data.
#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum UnidentifiedSides {
    White,
    Black,
    Both,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct CloudEvaluationLine {
    pub eval_cp: Option<i32>,
    pub mate_in: Option<i32>,
    pub depth: u32,
    pub knodes: u64,
    pub best_line: Vec<String>,
    // The line's first move as from-to UCI (castling as the king's move), so
    // Review can draw it: SAN alone does not say which piece moves.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub best_move: Option<String>,
}

// A typed database selects a fixed API route. A free-form path can leave the
// expected host, and one database omits either master or rated-game statistics.
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum OpeningDatabase {
    Masters,
    Lichess,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct OpeningExplorerRequest {
    pub request_id: u32,
    pub review_id: u32,
    pub database: OpeningDatabase,
    pub fen: String,
    pub root_fen: String,
    pub played_san: Vec<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct OpeningExplorerName {
    pub eco: Option<String>,
    pub name: String,
}

fn deserialize_explorer_opening<'de, D>(deserializer: D) -> Result<Option<OpeningExplorerName>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let opening = serde_json::Value::deserialize(deserializer)?;
    Ok(crate::lichess::models::opening_name(&opening).map(|name| {
        let eco = opening.get("eco").and_then(serde_json::Value::as_str).map(str::trim)
            .filter(|code| matches!(code.as_bytes(), [b'A'..=b'E', b'0'..=b'9', b'0'..=b'9']));
        OpeningExplorerName { name: name.to_owned(), eco: eco.map(str::to_owned) }
    }))
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct OpeningExplorerMove {
    pub uci: String,
    pub san: String,
    pub white: u64,
    pub draws: u64,
    pub black: u64,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
pub struct OpeningExplorerData<Move = OpeningExplorerMove> {
    pub white: u64,
    pub draws: u64,
    pub black: u64,
    // Keep the name when the ECO is unusable. Strict decoding loses the
    // continuations, and substituting a code can misidentify the opening.
    #[serde(default, deserialize_with = "deserialize_explorer_opening")]
    pub opening: Option<OpeningExplorerName>,
    pub moves: Vec<Move>,
}

#[cfg(test)]
#[test]
fn opening_explorer_keeps_statistics_when_labels_are_incomplete() {
    use serde_json::json;
    let cases = [
        (json!({"name": " Slav Defense ", "eco": " D10 "}), Some(("Slav Defense", Some("D10")))),
        (json!({"name": "Slav Defense"}), Some(("Slav Defense", None))),
        (json!({"name": "Slav Defense", "eco": 10}), Some(("Slav Defense", None))),
        (json!({"name": "Slav Defense", "eco": "D100"}), Some(("Slav Defense", None))),
        (json!({"eco": "D10"}), None),
        (json!({"name": 10, "eco": "D10"}), None),
        (json!({"name": "   "}), None),
        (json!({"name": "♞".repeat(86)}), None),
        (json!("Slav Defense"), None),
        (json!([]), None),
        (json!(null), None),
    ];
    for (opening, expected) in cases {
        let data: OpeningExplorerData<crate::lichess::models::OpeningExplorerSourceMove> = serde_json::from_value(json!({
            "opening": opening,
            "white": 10, "draws": 4, "black": 6,
            "moves": [{"uci": "e2e4", "san": "e4", "white": 5, "draws": 2, "black": 3}]
        })).unwrap();
        assert_eq!(data.opening.as_ref().map(|label| (label.name.as_str(), label.eco.as_deref())), expected);
        assert_eq!((data.white, data.draws, data.black), (10, 4, 6));
        assert_eq!(data.moves.len(), 1);
        assert_eq!(data.moves[0].uci, "e2e4");
    }
}

// Optional matrices preserve the links if encoding fails. Rejecting the
// creation hides a usable invite, and encoding on demand adds an IPC round trip.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct OpenChallengeQrCodes {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub join: Option<QrMatrix>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub white: Option<QrMatrix>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub black: Option<QrMatrix>,
}

impl OpenChallengeQrCodes {
    pub fn from_links(join: &str, white: &str, black: &str) -> Self {
        Self {
            join: QrMatrix::encode(join).ok(),
            white: QrMatrix::encode(white).ok(),
            black: QrMatrix::encode(black).ok(),
        }
    }
}

// The event that paired a game (lila Source Arena, Swiss, Simul).
#[derive(Clone, Copy, Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum PairedEvent {
    Arena,
    Swiss,
    Simul,
}

impl PairedEvent {
    pub fn from_source(source: &str) -> Option<Self> {
        match source {
            "arena" => Some(Self::Arena),
            "swiss" => Some(Self::Swiss),
            "simul" => Some(Self::Simul),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(tag = "type")]
pub enum BackendMessage {
    // Send the QR capability before authentication replies. Repeating it in
    // each reply risks drift, and guessing from connection status is unreliable.
    SignInOptions { qr_available: bool },
    // Makes startup authentication an explicit state instead of using LoginScreen
    // as a placeholder while a saved token is still being checked. Alternatives:
    // infer this from LoginFailed, or let the frontend start OAuth immediately.
    AuthenticationRequired,
    AuthenticationCheckFailed {
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    LogoutFailed { message: String },
    // The local sign-in is gone either way. `token_revoked` is false only when
    // Lichess could not confirm the revocation, so the old token may still work
    // until it is revoked on the website.
    SignedOut { token_revoked: bool },
    AppInfo { version: String },
    TokenVerified {
        username: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    TokenInvalid { reason: String },
    // Everything the sign-in screen needs to draw itself. `authorize_url` is
    // shown as text too, not just encoded in the QR -- it's the only way in for
    // someone with a laptop and no camera.
    LoginChallenge {
        authorize_url: String,
        qr_size: u32,
        qr_rows: Vec<String>,
        expires_in_secs: u64,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    LoginVerifying { request_id: u32 },
    SignInReady { request_id: u32 },
    LoginFailed {
        reason: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        // The wait holds only the account this sign-in named (Lichess limits
        // the account read per user): another account can still sign in.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        account_only: bool,
    },
    // Separate replies let the game list appear while ratings load. One
    // combined reply blocks resume, and unscoped replies can replace newer data.
    HomeState {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        ongoing_games: Vec<OngoingGameSummary>,
        wifi_connected: Option<bool>,
        // Lichess lists at most 50 games in progress: a full list may leave
        // some out, and this counts those on the player's move it left out.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        more_on_lichess: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        unlisted_my_turn: Option<u32>,
    },
    // A cache replay is scoped to the open read. HomeState would settle it,
    // and an unscoped snapshot could replace a newer screen's data.
    HomeGamesCached { request_id: u32, cached_games: CachedHomeGames },
    HomeRatings {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        ratings: Vec<RatingSummary>,
        #[serde(skip_serializing_if = "Option::is_none")]
        message: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    // Keep the profile read open. HomeRatings settles its retry, and an
    // unscoped snapshot could replace a newer Home's ratings.
    HomeRatingsCached { request_id: u32, ratings: Vec<RatingSummary> },
    HomeReadCooldowns {
        username: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        games: Option<HomeGamesWait>,
        #[serde(skip_serializing_if = "Option::is_none")]
        ratings: Option<HomeRatingsWait>,
    },
    ConnectivityState {
        online: bool,
        wifi_connected: Option<bool>,
        message: Option<String>,
    },
    HomeLoadFailed {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        message: String,
        wifi_connected: Option<bool>,
        // Lichess answered with an error, so the app is not offline.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        lichess_answered: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        // An empty cache differs from no snapshot. A separate event can race the
        // request, and HomeState would clear the error and stop the retry.
        #[serde(skip_serializing_if = "Option::is_none")]
        cached_games: Option<CachedHomeGames>,
    },
    ChallengesLoadFailed {
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retryable: Option<bool>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    ChallengeRetryPending { pending: bool },
    ChallengesLoading { loading: bool },
    SeekCreated {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    SeekFailed {
        request_id: u32,
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // Set when an address-wide wait for a group of routes refused it.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        held_routes: Option<CreationRoutes>,
    },
    SeekEnded {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    // A correspondence seek is posted once and stays open on Lichess until
    // someone joins; the game then arrives like any other on Home. SeekCreated
    // would start a search screen that only a closed connection ends.
    CorrespondenceSeekPosted {
        seek_id: String,
        days: u32,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    // A reloaded frontend never sent this post's id. Announced right after
    // TokenVerified, which resets the screen's seek memory, so the post's
    // CorrespondenceSeekPosted or SeekFailed that follows is accepted.
    CorrespondenceSeekPosting { request_id: u32, days: u32 },
    ChallengeCreated {
        game_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    ChallengeCreateFailed {
        request_id: u32,
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        held_routes: Option<CreationRoutes>,
    },
    ChallengeResolved {
        game_id: String,
        error: Option<String>,
        // Older frontends still show the error. A new message would be ignored,
        // and matching error text would couple recovery to UI wording.
        #[serde(skip_serializing_if = "Option::is_none")]
        connection_lost: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    ChallengeAccepted {
        game_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    ChallengeDeclined {
        challenge_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    // A CancelChallenge Lichess carried out, or found already ended.
    ChallengeCancelled {
        challenge_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    ChallengeActionFailed {
        challenge_id: String,
        request_id: u32,
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        // A general wait disables Decline. A message alone leaves the lookup enabled.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        details_retry_after_ms: Option<u64>,
        // A separate notice can miss a deadline update. Error text is display copy.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // Lichess no longer has the invitation, so no later read brings it
        // back. Omitted when false.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        gone: bool,
    },
    ChallengeActionCooldown {
        retry_after_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
    },
    ChallengeDetailsCooldown {
        retry_after_ms: u64,
        // Unlike action waits, a details wait without a reason is Lichess
        // being unavailable: only a rate limit is named.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
    },
    // Replays a sign-in wait to a reloaded, signed-out screen, whose token
    // prompt would otherwise offer a paste the backend will refuse.
    SignInCooldown {
        retry_after_ms: u64,
        message: String,
        // As on LoginFailed: the wait holds only the account that met it.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        account_only: bool,
    },
    ComputerGameCreated {
        game_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    MatchCreationFailed {
        request_id: u32,
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        // Parsing display text couples Setup to copy. A separate notice could miss a deadline update.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        held_routes: Option<CreationRoutes>,
    },
    MatchCreationCooldown {
        retry_after_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // Set when only challenges to a player wait: Lichess limits those per
        // user, and seeks, computer games and open challenges per address.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        challenges_only: bool,
        // The routes an address-wide wait holds; every route when absent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        held_routes: Option<CreationRoutes>,
    },
    // Keep compatibility separate from origin. Filtering events would drop Home
    // refreshes, and reusing the lobby flag would hide why a link cannot open.
    GameStarted {
        game_id: String,
        from_realtime_lobby: bool,
        // Any lobby or pool start, correspondence included: once someone
        // joins a posted correspondence seek, Lichess has used it up.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        from_lobby: bool,
        // The account's own correspondence clock at a lobby start, whichever
        // side is to move, so a joined seek can be matched by its days.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        seconds_left: Option<u32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        board_supported: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        speed: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        rated: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        color: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        home_game: Option<Box<OngoingGameSummary>>,
        // An arena, Swiss or simul pairing (gameStart's source, tournamentId
        // or swissId). Lichess pairs the next one while the result is shown,
        // and a player who doesn't move in time loses it (Game.timeForFirstMove).
        #[serde(skip_serializing_if = "Option::is_none")]
        paired_event: Option<PairedEvent>,
    },
    GameFinished {
        game_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        rated: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        aborted: Option<bool>,
        // Enrich the existing finish without replaying list or Board transitions.
        // A separate packet splits finish routing; repeating the original event repeats reads.
        #[serde(skip_serializing_if = "Option::is_none")]
        metadata_only: Option<bool>,
    },
    // Keep preview refreshes away from matchmaking. Reusing GameStarted can
    // open a board twice, and sending a full list repeats unchanged cards.
    HomeGameUpdated { game: Box<OngoingGameSummary> },
    AccountEventsResumed,
    BoardState {
        game_id: String,
        // A typed mode can clear buffered deltas. Parsing the description is locale-sensitive,
        // and a finish-only flag can miss the first snapshot or arrive out of order.
        rated: bool,
        // "chess960" or "fromPosition", left out for Standard: a premoved
        // castle is king-takes-rook only in Chess960.
        #[serde(skip_serializing_if = "Option::is_none")]
        variant: Option<&'static str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        review_requires_initial_fen: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        terminal_line_hash: Option<Box<str>>,
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        terminal_snapshot_available: bool,
        position_id: PositionId,
        game_stream_connected: bool,
        // A connected flag is also copied into cached and predicted positions.
        // A separate notice could outlive the Board update that confirmed it.
        #[serde(skip_serializing_if = "Option::is_none")]
        from_game_stream: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        awaiting_final_position: Option<bool>,
        // Keep startup in the board snapshot. A separate event can race a
        // reconnect, and missing legal moves also describe a finished position.
        #[serde(skip_serializing_if = "Option::is_none")]
        awaiting_game_start: Option<bool>,
        // Pair release with its position. A separate acknowledgement can race premoves; last-move squares can match another line.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        resolved_move_request_id: Option<u32>,
        // A resumed board needs the current action. Local-only state forgets it on remount and a separate event can race the snapshot.
        #[serde(skip_serializing_if = "Option::is_none")]
        pending_game_action: Option<Box<PendingGameActionView>>,
        // Include the latest departure in the same snapshot as the position.
        // A separate resume event can arrive late, while inferring it from
        // profile presence can expose claim buttons without a game event.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        opponent_departure: Option<Box<OpponentDeparture>>,
        fen: String,
        turn: String,
        white_time_ms: u64,
        black_time_ms: u64,
        legal_moves: Box<[LegalMove]>,
        last_move: Option<Box<(String, String)>>,
        // Which color the local account is playing in this game -- needed so the
        // frontend can flip board orientation (every reference client does this;
        // ours didn't parse enough of the Lichess payload to know until now).
        // Fixed names keep the packet compact. String reserves extra space, and
        // boxing the name would allocate for each snapshot.
        your_color: &'static str,
        // The fallback still orients the board. Omitting the side breaks legacy
        // clients, while treating the fallback as proof assigns someone else's result.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        your_color_unverified: bool,
        // Whether the side to move is currently in check. The frontend derives
        // *which* square (scanning the FEN for the king matching `turn`) rather
        // than us sending a square, since it already has that FEN-scanning logic.
        in_check: bool,
        // Derived from GameState's wdraw/bdraw/wtakeback/btakeback (confirmed field
        // names against lichess-org/api's GameStateEvent.yaml) relative to your_color,
        // so the frontend only needs one bool each instead of tracking both colors.
        draw_offered_by_opponent: bool,
        takeback_offered_by_opponent: bool,
        draw_offered_by_you: bool,
        takeback_offered_by_you: bool,
        can_abort: bool,
        // A challenge's noAbort rule: Lichess takes neither abort nor resign
        // until both players have moved, so Resign is not offered either.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        resign_unavailable: bool,
        can_berserk: bool,
        can_offer_draw: bool,
        // "threefold" while the draw action would claim a draw instead of
        // offering one. A bool could not name a later kind of claim.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        draw_claim: Option<&'static str>,
        can_offer_takeback: bool,
        // How long until Lichess takes another takeback proposal after one it
        // saw declined (lila TakebackState: min(n, 10)² × 10 s); meanwhile
        // can_offer_takeback is false. No board is sent when it lapses.
        #[serde(skip_serializing_if = "Option::is_none")]
        takeback_available_in_ms: Option<u64>,
        can_give_time: bool,
        // In a correspondence game, the days per move that Give time restores:
        // there it restarts the opponent's turn with the full allowance
        // (lila Moretimer) instead of adding 15 seconds. Absent otherwise.
        #[serde(skip_serializing_if = "Option::is_none")]
        give_time_resets_days: Option<u32>,
        // How long until that correspondence gift is offered: lila gives
        // nothing before the opponent has used an hour of their turn.
        // Meanwhile can_give_time is false. No board is sent when it lapses.
        #[serde(skip_serializing_if = "Option::is_none")]
        give_time_available_in_ms: Option<u64>,
        // Move/position history, delivered incrementally. On a full sync (game
        // load, resume, reconnect, or a takeback that rewrote the line) both
        // arrays are sent whole and the frontend replaces its copy. On a normal
        // one-move advance both are absent and `appended_move` carries just the
        // new SAN -- the frontend pushes it plus this message's `fen`, so an
        // N-move game sends O(N) history bytes total instead of re-sending the
        // whole (growing) line every move. That re-send was O(N^2) and trended a
        // long correspondence game toward the SEQPACKET size cap.
        // Alternatives: (1) keep sending both whole every message -- simplest, but
        // it's the actual perf bug being fixed; (2) a distinct BoardAppend message
        // type rather than optional fields -- cleaner types, but doubles the
        // frontend's board-message handling and main.qml routing for no real gain
        // over three skip-if-None fields.
        #[serde(skip_serializing_if = "Option::is_none", default)]
        move_history: Option<Box<[String]>>,
        #[serde(skip_serializing_if = "Option::is_none", default)]
        position_history: Option<Box<[String]>>,
        // Carry the exact start when the line cannot fit AppLoad. A flag loses
        // Review's starting proof, and a one-position array can look like a full line.
        #[serde(skip_serializing_if = "Option::is_none")]
        omitted_history_initial_fen: Option<Box<str>>,
        // Part of the full history snapshot. Later plies already carry SAN,
        // and re-sending this flag on every move or deriving it in QML is unnecessary.
        #[serde(skip_serializing_if = "Option::is_none", default)]
        initial_in_check: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none", default)]
        appended_move: Option<Box<str>>,
        // IDs can skip on reconnect, while sending another full history can exceed the socket limit.
        #[serde(skip_serializing_if = "Option::is_none")]
        previous_position_id: Option<PositionId>,
        // Sparse capture events come from replay. FEN counts cannot distinguish
        // captures from promotions, and per-ply trays duplicate earlier events.
        // Box the update together. Separate fields enlarge every message, and
        // boxing unrelated fields would change existing callers.
        #[serde(flatten, skip_serializing_if = "Option::is_none")]
        capture_update: Option<Box<CaptureHistoryUpdate>>,
        // Totals per side. The frontend's trays now come from the displayed
        // position (lila getMaterialDiff), so only capture_history is read.
        captured_by_white: Box<[String]>,
        captured_by_black: Box<[String]>,
        // Confirmed against lichess-org/api's GameEventPlayer.yaml. Fixed for the
        // game's lifetime (see game::session::GameSession), unlike every field
        // above -- an AI opponent has no rating, only a name/level, hence Option.
        your_player: Box<PlayerIdentity>,
        opponent_player: Box<PlayerIdentity>,
        game_description: Box<str>,
        // Share the typed rated flag with later finish events. Parsing the old
        // label depends on copy, and replacing it would break legacy readers.
        game_details: Box<str>,
        first_move_time_ms: Option<Box<u64>>,
        // Only the current turn has a deadline. Both wire clocks would expose
        // the idle allowance, and parsing the description loses the live time.
        #[serde(skip_serializing_if = "Option::is_none")]
        correspondence_time_ms: Option<Box<u64>>,
        #[serde(default)]
        main_clock_paused: bool,
        // Each side's starting clock allotment in ms (see
        // game::session::GameSession's own field for why the frontend needs
        // this alongside the live white_time_ms/black_time_ms -- a low-time
        // warning threshold is a fraction of the *original* time, not just a
        // fixed number of seconds remaining). None for an untimed/correspondence
        // game.
        initial_clock_ms: Option<Box<u64>>,
        // The game's speed: lichess's key (ultraBullet, bullet, blitz, rapid,
        // classical, correspondence), with "unlimited" for a game with neither
        // a clock nor days per move, which lichess's own key calls
        // correspondence. Move confirmation is scoped by it, as lila's
        // submitMovePref is; the clock fields alone cannot tell days per move
        // from unlimited, or bullet from blitz without the increment.
        speed: &'static str,
        // Pair the outcome with the final position and clocks. Separate messages can
        // execute a queued premove between updates, while a second snapshot type duplicates board data.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        outcome: Option<Box<GameOutcome>>,
        // Only beside an outcome: the result card is the one reader, and
        // every move's snapshot would otherwise repeat it.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        rematch: Option<Box<RematchTerms>>,
        // An arena, Swiss or simul game. Lichess offers no chat presets there
        // (ui/round round.ts), and its rules apply (Game.isMandatory).
        #[serde(skip_serializing_if = "Option::is_none")]
        paired_event: Option<PairedEvent>,
    },
    // An outcome can be valid even when its position cannot be replayed.
    // BoardState would mislabel the previous position and a stream error loses the result.
    FinalPositionUnavailable {
        game_id: String,
        // A finish can be known before either stream supplies the mode.
        // Defaulting would invent it, and a new message would duplicate Review routing.
        #[serde(skip_serializing_if = "Option::is_none")]
        rated: Option<bool>,
        outcome: Box<GameOutcome>,
        // Use the same verdict as Review. A UI allowlist could drift, while
        // treating all failed positions as unsupported would hide valid reviews.
        review_supported: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        review_requires_initial_fen: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        your_color: Option<&'static str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        opponent: Option<Box<PlayerIdentity>>,
    },
    GameActionCompleted { game_id: String, #[serde(flatten)] request: GameActionRequest },
    GameActionFailed {
        game_id: String,
        #[serde(flatten)]
        request: GameActionRequest,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // The request may have reached Lichess: no answer came back.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        outcome_unknown: bool,
        // The backend held the request itself: nothing went to Lichess.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        held: bool,
    },
    // A failure reply can disappear when the action is settled. The move
    // cooldown would also pause otherwise legal moves.
    GameActionCooldown {
        retry_after_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
    },
    MovePreview {
        game_id: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        fen: String,
        turn: String,
        white_time_ms: u64,
        black_time_ms: u64,
        last_move: Option<Box<(String, String)>>,
        in_check: bool,
        // The piece the pending move takes. The frontend derives its trays
        // from the position (lila getMaterialDiff) and no longer reads this.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        captured_piece: Option<String>,
    },
    MoveSubmitted {
        game_id: String,
        from: String,
        to: String,
        promotion: Option<String>,
    },
    MoveRejected {
        #[serde(skip_serializing_if = "Option::is_none")]
        game_id: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        reason: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // The move may have reached Lichess: no answer came back.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        outcome_unknown: bool,
        // The backend held the move itself: nothing went to Lichess.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        held: bool,
    },
    // A late rejection may no longer have a Board to roll back. A scoped
    // reply alone misses that case, and a board snapshot may never arrive.
    MoveSubmissionCooldown {
        retry_after_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
    },
    GameStreamReconnecting {
        game_id: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
        // Separate finish events can replay Home updates. A terminal failure would stop recovery.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        finish: Option<GameStreamFinish>,
    },
    GameStreamFailed { game_id: String, message: String },
    ErrorMsg { message: String },
    // Lichess refreshes the countdown in these events. Zero enables the claim
    // controls without a local timer, and the endpoint still verifies the claim.
    // draw_claimable comes with a claimable departure: false while the
    // game's rules forbid a draw (OpponentDeparture::draw_claimable).
    OpponentGone {
        game_id: String, gone: bool, claim_win_in_seconds: Option<u64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        draw_claimable: Option<bool>,
    },
    // The opponent's newest player-room line (chat::opponent_line): one
    // plain, untrusted line. Spectator, system and your own lines never come.
    ChatLine { game_id: String, username: String, text: String },
    // A SendChat preset Lichess accepted, now or earlier in the game.
    ChatSent { game_id: String, text: String },
    // A SendChat that was refused or failed; the preset can be tried again.
    ChatFailed {
        game_id: String,
        text: String,
        message: String,
        // A wait Lichess asked chat to keep (a 429, or a 503 naming one): no
        // preset posts until it runs. Omitted for any other failure.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wait_reason: Option<ReadWaitReason>,
    },
    PlayerStatuses { game_id: String, players: Box<[PlayerStatusSummary]> },
    PendingChallenges {
        challenges: Vec<ChallengeInfo>,
        // Challenges the account sent, kept current as `challenges` is.
        // Omitted when there are none.
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        outgoing: Vec<OutgoingChallenge>,
        // Set on every list that is not a read's own reply: the kept list
        // replayed before a read or a failure, and the kept list trimmed by
        // an event or a gone invitation. It proves no read succeeded, so a
        // list error stays shown.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        cached: bool,
    },
    SettingsState {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        // Started from the account's Lichess preferences at a first sign-in:
        // a reply to nothing the screen asked, which a pending save outranks.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        from_lichess: bool,
        // A flat snapshot preserves the wire format. A nested field would break readers, and duplicate fields can drift from the store.
        #[serde(flatten)]
        settings: crate::settings::AppSettings,
    },
    SettingsSaveFailed {
        request_id: u32,
        message: String,
        #[serde(flatten)]
        settings: crate::settings::AppSettings,
    },
    GameHistory {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        games: Vec<HistoryGameSummary>,
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        has_unavailable_games: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        next_cursor: Option<HistoryCursor>,
    },
    GameHistoryFailed {
        request_id: u32,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    // A fresh frontend has no History request ID. Putting the wait on
    // TokenVerified would tie archive controls to authentication.
    GameHistoryCooldown { retry_after_ms: u64, message: String },
    PgnExported { game_id: String, request_id: u32, path: String },
    PgnExportFailed {
        game_id: String,
        request_id: u32,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    // A synthetic failure would need a request ID. Tying the wait to sign-in
    // would make export state depend on authentication replies.
    GameExportCooldown { retry_after_ms: u64 },
    OpenChallengeCreated {
        game_id: String,
        url: String,
        url_white: String,
        url_black: String,
        qr_codes: Box<OpenChallengeQrCodes>,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
    },
    // `moves` is the SAN derived from the replay. `fens[0]` is the starting
    // position and `fens[i]` follows `moves[i-1]`. Thus
    // `fens.len() == moves.len() + 1` (see
    // game::replay::replay_export). Sent once per RequestGameMoves, not
    // streamed -- a finished game's move list never changes. `clock_ms`/
    // `analysis` are each aligned with `moves` (not `fens` -- no entry for the
    // starting position) and may be shorter than `moves` or empty entirely.
    // `clock_ms` may have null entries to preserve the ply of later readings.
    // Lichess only has clock data for timed games and only has analysis for a
    // game that's actually been through its computer review, so the frontend
    // must index defensively rather than assume equal length.
    GameMoves {
        game_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        moves: Vec<String>,
        fens: Vec<String>,
        initial_in_check: bool,
        line_hash: String,
        // A standard-looking FEN can be explicit. Inferring provenance from
        // its text loses that distinction; omitting provenance leaves late
        // custom setup evidence unable to invalidate the replay.
        #[serde(skip_serializing_if = "Option::is_none")]
        initial_fen_inferred: Option<bool>,
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        archive_retained: bool,
        clock_ms: Vec<Option<u64>>,
        analysis: Vec<MoveAnalysis>,
        // Participant IDs can establish a side without establishing an outcome.
        // Putting the side in the outcome loses it on incomplete exports, while
        // sending the IDs asks the frontend to revalidate the account.
        #[serde(skip_serializing_if = "Option::is_none")]
        your_color: Option<&'static str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        archive_opponent: Option<ReviewOpponent>,
        // Reuse History's summary. Sending both seats exposes unrelated totals,
        // and counting replay judgments cannot recover Lichess's accuracy.
        #[serde(skip_serializing_if = "Option::is_none")]
        archive_analysis: Option<GameAnalysisSummary>,
        // The opponent's side of the same summary, when both seats are known.
        // Dropped before the account's own at the byte limit.
        #[serde(skip_serializing_if = "Option::is_none")]
        opponent_analysis: Option<GameAnalysisSummary>,
        // The whole group can be dropped at the byte limit. Loose fields
        // complicate reduction, and a History row implies account perspective.
        #[serde(skip_serializing_if = "Option::is_none")]
        archive_details: Option<ReviewGameDetails>,
        // Inferring mode from a delta can mislabel legacy games. Omitting a known mode can retain a stale delta.
        #[serde(skip_serializing_if = "Option::is_none")]
        archive_rated: Option<bool>,
        // The same export can recover a rating after a missed account event.
        // Waiting for that event can leave it blank, and a separate lookup adds latency.
        #[serde(skip_serializing_if = "Option::is_none")]
        rating_diff: Option<i32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        archive_outcome: Option<ReviewOutcome>,
        // Missing outcomes also occur in old exports. Sending the raw status
        // would make Review duplicate the archive's classification rules.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        archive_in_progress: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        variation_storage: Option<bool>,
    },
    GameMovesFailed {
        request_id: u32,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        review_supported: Option<bool>,
        // A verified export can fail once and replay on retry. Marking it
        // unsupported removes retry, while matching error text is brittle.
        #[serde(skip_serializing_if = "Option::is_none")]
        pgn_fallback: Option<bool>,
        // A text match depends on copy, and a separate message would split
        // the existing scoped retry and PGN fallback behavior.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        missing_initial_fen: bool,
        // Missing setup alone does not prove an archive is available locally.
        // A separate event could race the reply that opens the retry action.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        archive_retained: bool,
    },
    // `set_aside`: this game's saved variations could not be used whole (an
    // unreadable file, or other replays' roots that left this one no room)
    // and were kept under another name; these start afresh or stand alone.
    // `kept_aside`: some of this replay's lines were kept under another name
    // when another replay of the game saved and found no room for them.
    ReviewVariations {
        review_id: u32,
        variations: ReviewVariations,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        set_aside: bool,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        kept_aside: bool,
    },
    ReviewVariationsLoadFailed { review_id: u32, message: String },
    ReviewVariationsSaved {
        review_id: u32,
        request_id: u32,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        set_aside: bool,
    },
    ReviewVariationsSaveFailed {
        review_id: u32,
        request_id: u32,
        message: String,
        // Retrying a full ledger resends a snapshot that cannot fit. Matching
        // the message text would tie the frontend to its wording.
        #[serde(skip_serializing_if = "std::ops::Not::not")]
        full: bool,
    },
    CloudEvaluationCooldown { retry_after_ms: u64, message: String },
    CloudEvaluation {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        requested_fen: String,
        evaluation: CloudEvaluationLine,
    },
    CloudEvaluationUnavailable {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        requested_fen: String,
    },
    CloudEvaluationFailed {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        requested_fen: String,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    OpeningExplorerCooldown { retry_after_ms: u64, message: String },
    OpeningExplorer {
        review_id: u32,
        request_id: u32,
        database: OpeningDatabase,
        fen: String,
        data: OpeningExplorerData,
    },
    OpeningExplorerFailed {
        review_id: u32,
        request_id: u32,
        database: OpeningDatabase,
        fen: String,
        message: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        retry_after_ms: Option<u64>,
    },
    AnalysisPosition {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        requested_fen: String,
        fen: String,
        legal_moves: Box<[LegalMove]>,
        in_check: bool,
        status: String,
    },
    AnalysisMove {
        #[serde(skip_serializing_if = "Option::is_none")]
        request_id: Option<u32>,
        from_fen: String,
        fen: String,
        san: String,
        legal_moves: Box<[LegalMove]>,
        in_check: bool,
        status: String,
        // The piece this move takes ("bN"), as MovePreview names it. The
        // frontend now derives its trays from the position, as lila's
        // getMaterialDiff does, and no longer reads this.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        captured_piece: Option<String>,
    },
    AnalysisFailed { request_id: u32, message: String },
    // Sent when the account event stream's `gameFinish` (see
    // lichess::models::GameFinishInfo) can arrive before or after the final board,
    // whose stream carries no rating change.
    RatingDiff { game_id: String, rating_diff: i32 },
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frontend_message_round_trips_through_json() {
        let json = r#"{"type":"MakeMove","from":"e2","to":"e4","promotion":null}"#;
        let parsed: FrontendMessage = serde_json::from_str(json).unwrap();
        assert_eq!(
            parsed,
            FrontendMessage::MakeMove { request: MoveRequest {
                from: "e2".into(), to: "e4".into(), promotion: None,
                request_id: None, expected_position_id: None,
            }}
        );
        let json = serde_json::to_string(&BackendMessage::MoveSubmitted {
            game_id: "g1".into(),
            from: "e7".into(),
            to: "e8".into(),
            promotion: Some("q".into()),
        })
        .unwrap();
        assert_eq!(
            json,
            r#"{"type":"MoveSubmitted","game_id":"g1","from":"e7","to":"e8","promotion":"q"}"#
        );
    }

    #[test]
    fn interactive_sign_in_confirms_a_verified_request_without_returning_the_token() {
        let reply = serde_json::to_string(&BackendMessage::SignInReady { request_id: 31 }).unwrap();
        assert_eq!(reply, r#"{"type":"SignInReady","request_id":31}"#);
        let request = serde_json::from_str::<FrontendMessage>(
            r#"{"type":"CompleteSignIn","request_id":31}"#,
        ).unwrap();
        assert_eq!(request, FrontendMessage::CompleteSignIn { request_id: 31 });
        assert!(serde_json::from_str::<FrontendMessage>(r#"{"type":"CompleteSignIn"}"#).is_err());
    }

    #[test]
    fn home_games_can_refresh_without_starting_another_rating_read() {
        for (json, games_only, replay_cached) in [
            (r#"{"type":"RequestHome","request_id":3}"#, false, false),
            (r#"{"type":"RequestHome","request_id":3,"games_only":true}"#, true, false),
            (r#"{"type":"RequestHome","request_id":3,"games_only":true,"replay_cached":true}"#, true, true),
        ] {
            assert_eq!(
                serde_json::from_str::<FrontendMessage>(json).unwrap(),
                FrontendMessage::RequestHome { request_id: Some(3), games_only, replay_cached },
            );
        }
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"RequestHomeRatings","request_id":4}"#).unwrap(),
            FrontendMessage::RequestHomeRatings { request_id: 4, replay_cached: false },
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"RequestHomeRatings","request_id":4,"replay_cached":true}"#,
            ).unwrap(),
            FrontendMessage::RequestHomeRatings { request_id: 4, replay_cached: true },
        );
    }

    #[test]
    fn home_game_thumbnail_and_clock_fields_are_optional_on_the_wire() {
        let mut game = OngoingGameSummary {
            game_id: "g1".into(), opponent_name: None, opponent_rating: None, is_my_turn: true,
            correspondence_seconds_left: None, correspondence_age_ms: None, variant: None,
            board_supported: None, board_unavailable_reason: None, fen: None, color: None,
            last_move: None, speed: None, clock_seconds_left: None, clock_running: false,
            unstarted_seconds_left: None,
            unmoved: false,
        };
        // An older-style row serializes exactly as before.
        assert_eq!(serde_json::to_value(&game).unwrap(), serde_json::json!({
            "game_id": "g1", "opponent_name": null, "opponent_rating": null, "is_my_turn": true,
        }));
        game.fen = Some("8/8/8/8/8/8/8/K6k".into());
        game.color = Some("black".into());
        game.last_move = Some("a2a1".into());
        game.speed = Some("blitz".into());
        game.clock_seconds_left = Some(151);
        game.clock_running = true;
        let message = BackendMessage::HomeGameUpdated { game: Box::new(game) };
        assert_eq!(serde_json::to_value(&message).unwrap(), serde_json::json!({
            "type": "HomeGameUpdated",
            "game": {
                "game_id": "g1", "opponent_name": null, "opponent_rating": null, "is_my_turn": true,
                "fen": "8/8/8/8/8/8/8/K6k", "color": "black", "last_move": "a2a1", "speed": "blitz",
                "clock_seconds_left": 151, "clock_running": true,
            },
        }));
    }

    #[test]
    fn a_home_challenge_request_can_opt_into_replaying_the_account_cache() {
        for (json, replay_cached) in [
            (r#"{"type":"RequestChallenges"}"#, false),
            (r#"{"type":"RequestChallenges","replay_cached":true}"#, true),
        ] {
            assert_eq!(
                serde_json::from_str::<FrontendMessage>(json).unwrap(),
                FrontendMessage::RequestChallenges { replay_cached },
            );
        }
    }

    #[test]
    fn analysis_messages_round_trip() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"RequestCloudEvaluation","fen":"startpos","request_id":8,"review_id":2}"#
            )
            .unwrap(),
            FrontendMessage::RequestCloudEvaluation {
                fen: "startpos".into(), request_id: Some(8), review_id: Some(2)
            }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"RequestAnalysisPosition","fen":"startpos"}"#
            )
            .unwrap(),
            FrontendMessage::RequestAnalysisPosition { fen: "startpos".into(), request_id: None }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"MakeAnalysisMove","fen":"startpos","from":"e2","to":"e4","promotion":null,"request_id":7}"#
            )
            .unwrap(),
            FrontendMessage::MakeAnalysisMove {
                fen: "startpos".into(),
                from: "e2".into(),
                to: "e4".into(),
                promotion: None,
                request_id: Some(7),
            }
        );
        let json = serde_json::to_string(&BackendMessage::AnalysisMove {
            request_id: Some(7),
            from_fen: "startpos".into(),
            fen: "after-e4".into(),
            san: "e4".into(),
            legal_moves: vec![LegalMove {
                from: "e7".into(),
                to: "e5".into(),
                promotion: None,
                san: None,
            }]
            .into_boxed_slice(),
            in_check: false,
            status: "playing".into(),
            captured_piece: None,
        })
        .unwrap();
        assert!(json.contains(r#""type":"AnalysisMove""#));
        assert!(json.contains(r#""request_id":7"#));
        assert!(json.contains(r#""san":"e4""#));
        assert!(!json.contains("captured_piece"));
        let capture_json = serde_json::to_string(&BackendMessage::AnalysisMove {
            request_id: Some(8),
            from_fen: "before-exd5".into(),
            fen: "after-exd5".into(),
            san: "exd5".into(),
            legal_moves: vec![].into_boxed_slice(),
            in_check: false,
            status: "playing".into(),
            captured_piece: Some("bP".into()),
        })
        .unwrap();
        assert!(capture_json.contains(r#""captured_piece":"bP""#));
        let position_json = serde_json::to_string(&BackendMessage::AnalysisPosition {
            request_id: None,
            requested_fen: "startpos".into(),
            fen: "normalized".into(),
            legal_moves: vec![].into_boxed_slice(),
            in_check: false,
            status: "playing".into(),
        })
        .unwrap();
        assert!(position_json.contains(r#""requested_fen":"startpos""#));

        let cloud_json = serde_json::to_string(&BackendMessage::CloudEvaluation {
            request_id: Some(8),
            requested_fen: "startpos".into(),
            evaluation: CloudEvaluationLine {
                eval_cp: Some(24),
                mate_in: None,
                depth: 31,
                knodes: 123456,
                best_line: vec!["e4".into(), "e5".into()],
                best_move: Some("e2e4".into()),
            },
        })
        .unwrap();
        assert!(cloud_json.contains(r#""type":"CloudEvaluation""#));
        assert!(cloud_json.contains(r#""request_id":8"#));
        assert!(cloud_json.contains(r#""best_line":["e4","e5"]"#));
        assert!(cloud_json.contains(r#""best_move":"e2e4""#));
    }

    #[test]
    fn new_game_action_frontend_messages_parse() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"DrawAction","accept":true}"#).unwrap(),
            FrontendMessage::DrawAction { request: OfferRequest {
                accept: true, request_id: None, offer_intent: None, expected_position_id: None,
            }}
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"TakebackAction","accept":false}"#).unwrap(),
            FrontendMessage::TakebackAction { request: OfferRequest {
                accept: false, request_id: None, offer_intent: None, expected_position_id: None,
            }}
        );
        assert_eq!(serde_json::from_str::<FrontendMessage>(r#"{"type":"Abort"}"#).unwrap(), FrontendMessage::Abort { request_id: None });
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"Berserk"}"#).unwrap(),
            FrontendMessage::Berserk { request_id: None }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"AddTime","seconds":15}"#).unwrap(),
            FrontendMessage::AddTime { seconds: 15, request_id: None }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"ClaimVictory"}"#).unwrap(),
            FrontendMessage::ClaimVictory { request_id: None }
        );
        let json = serde_json::to_string(&BackendMessage::GameActionCompleted {
            game_id: "g1".into(),
            request: GameActionRequest { action: GameAction::AddTime, request_id: Some(9), seconds: Some(15) },
        })
        .unwrap();
        assert_eq!(json, r#"{"type":"GameActionCompleted","game_id":"g1","action":"AddTime","request_id":9,"seconds":15}"#);
    }

    #[test]
    fn board_request_envelope_preserves_bound_and_legacy_commands() {
        let bound: FrontendRequest = serde_json::from_str(
            r#"{"type":"Resign","expected_game_id":"g1","request_id":7}"#,
        ).unwrap();
        assert_eq!(bound.message, FrontendMessage::Resign { request_id: Some(7) });
        assert_eq!(bound.expected_game_id.as_deref(), Some("g1"));

        let legacy: FrontendRequest = serde_json::from_str(
            r#"{"type":"ResumeGame","game_id":"g2"}"#,
        ).unwrap();
        assert_eq!(legacy.message, FrontendMessage::ResumeGame { game_id: "g2".into() });
        assert_eq!(legacy.expected_game_id, None);
        assert_eq!(serde_json::from_str::<FrontendMessage>(
            r#"{"type":"RequestBoardSnapshot","game_id":"g2"}"#,
        ).unwrap(), FrontendMessage::RequestBoardSnapshot { game_id: "g2".into() });
        assert_eq!(serde_json::from_str::<FrontendMessage>(
            r#"{"type":"LeaveGame","game_id":"g2"}"#,
        ).unwrap(), FrontendMessage::LeaveGame { game_id: "g2".into() });

        let bound_move: FrontendRequest = serde_json::from_str(
            r#"{"type":"MakeMove","from":"e2","to":"e4","promotion":null,"expected_game_id":"g1","expected_position_id":4294967294,"request_id":9}"#,
        ).unwrap();
        assert!(matches!(bound_move.message,
            FrontendMessage::MakeMove { request: MoveRequest {
                expected_position_id: Some(PositionId(4_294_967_294)), request_id: Some(9), ..
            }}));
        assert_eq!(bound_move.expected_game_id.as_deref(), Some("g1"));

        let offer: FrontendRequest = serde_json::from_str(
            r#"{"type":"TakebackAction","accept":false,"offer_intent":"cancel","expected_game_id":"g1","expected_position_id":17,"request_id":10}"#,
        ).unwrap();
        assert_eq!(offer.expected_game_id.as_deref(), Some("g1"));
        assert_eq!(offer.message, FrontendMessage::TakebackAction { request: OfferRequest {
            accept: false, request_id: Some(10), offer_intent: Some(OfferIntent::Cancel),
            expected_position_id: Some(PositionId(17)),
        }});
    }

    #[test]
    fn settings_messages_round_trip() {
        assert_eq!(
            // move_confirmation/minimal_highlights deliberately omitted here
            // -- #[serde(default)] means an older/simpler payload without
            // them still parses, same forward-compat posture as
            // RequestGameHistory's optional filters.
            serde_json::from_str::<FrontendMessage>(r#"{"type":"SaveSettings","auto_queen_promotion":true}"#)
                .unwrap(),
            FrontendMessage::SaveSettings {
                request_id: None,
                dark_mode: None,
                auto_queen: None,
                auto_queen_promotion: Some(true),
                confirm_moves: None,
                move_confirmation: None,
                minimal_highlights: false,
                premoves_enabled: true,
                live_clock_enabled: true,
                board_theme: "brown".to_owned(),
                piece_set: "cburnett".to_owned(),
                show_coordinates: true,
                show_captured_pieces: true,
                highlight_last_move: true,
                confirm_resign: false,
            }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"SaveSettings","request_id":17,"dark_mode":true,"auto_queen_promotion":false,"move_confirmation":true,"minimal_highlights":true,"premoves_enabled":true}"#
            )
            .unwrap(),
            FrontendMessage::SaveSettings {
                request_id: Some(17),
                dark_mode: Some(true),
                auto_queen: None,
                auto_queen_promotion: Some(false),
                confirm_moves: None,
                move_confirmation: Some(true),
                minimal_highlights: true,
                premoves_enabled: true,
                live_clock_enabled: true,
                board_theme: "brown".to_owned(),
                piece_set: "cburnett".to_owned(),
                show_coordinates: true,
                show_captured_pieces: true,
                highlight_last_move: true,
                confirm_resign: false,
            }
        );
        assert_eq!(serde_json::from_str::<FrontendMessage>(r#"{"type":"LogOut"}"#).unwrap(), FrontendMessage::LogOut);
        let json = serde_json::to_string(&BackendMessage::SettingsState {
            request_id: Some(17),
            from_lichess: false,
            settings: crate::settings::AppSettings {
                dark_mode: true,
                auto_queen: crate::settings::AutoQueen::Always,
                confirm_moves: crate::settings::ConfirmMoves::Always,
                minimal_highlights: true,
                premoves_enabled: true,
                live_clock_enabled: false,
                board_theme: "blue".to_owned(),
                piece_set: "merida".to_owned(),
                show_captured_pieces: false,
                confirm_resign: true,
                ..crate::settings::AppSettings::default()
            },
        })
        .unwrap();
        assert!(json.contains(r#""type":"SettingsState""#));
        assert!(json.contains(r#""request_id":17"#));
        assert!(!json.contains("from_lichess"), "only a seed says so");
        assert!(json.contains(r#""dark_mode":true"#));
        assert!(json.contains(r#""auto_queen":"always""#));
        assert!(!json.contains("auto_queen_promotion"));
        assert!(json.contains(r#""confirm_moves":"always""#));
        assert!(!json.contains("move_confirmation"));
        assert!(json.contains(r#""minimal_highlights":true"#));
        assert!(json.contains(r#""premoves_enabled":true"#));
        assert!(json.contains(r#""live_clock_enabled":false"#));
        assert!(json.contains(r#""board_theme":"blue""#));
        assert!(json.contains(r#""piece_set":"merida""#));
    }

    #[test]
    fn save_settings_carries_the_confirm_moves_choice_as_sent() {
        // Any string parses; the backend checks it (settings::ConfirmMoves),
        // so a bad value cannot reject the other settings in the same save.
        for choice in ["never", "correspondence", "correspondence_unlimited", "always", "sometimes"] {
            let message = serde_json::from_str::<FrontendMessage>(&format!(
                r#"{{"type":"SaveSettings","auto_queen":"{choice}","confirm_moves":"{choice}"}}"#
            ))
            .unwrap();
            let FrontendMessage::SaveSettings {
                confirm_moves, move_confirmation, auto_queen, auto_queen_promotion, ..
            } = message
            else {
                panic!("expected SaveSettings");
            };
            assert_eq!(confirm_moves.as_deref(), Some(choice));
            assert_eq!(move_confirmation, None);
            assert_eq!(auto_queen.as_deref(), Some(choice));
            assert_eq!(auto_queen_promotion, None);
        }
    }

    #[test]
    fn request_game_history_parses_with_and_without_filters() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"RequestGameHistory"}"#).unwrap(),
            FrontendMessage::RequestGameHistory {
                request_id: None, rated: None, speed: None, color: None, cursor: None
            }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"RequestGameHistory","request_id":8,"rated":true,"speed":"rapid","color":"white"}"#
            )
            .unwrap(),
            FrontendMessage::RequestGameHistory {
                request_id: Some(8),
                rated: Some(true),
                speed: Some("rapid".into()),
                color: Some("white".into()),
                cursor: None,
            }
        );
    }

    #[test]
    fn request_game_history_accepts_the_returned_cursor() {
        for extra_rows_at_cutoff in [None, NonZeroU32::new(3)] {
            let cursor = HistoryCursor {
                until_ms: 1_765_526_400_000,
                seen_at_cutoff: BTreeSet::from(["arch0001".into()]),
                extra_rows_at_cutoff,
            };
            let response = serde_json::to_value(BackendMessage::GameHistory {
                request_id: Some(1), games: vec![], has_unavailable_games: false, next_cursor: Some(cursor.clone()),
            }).unwrap();
            let wire_cursor = &response["next_cursor"];
            assert_eq!(wire_cursor.get("extra_rows_at_cutoff").and_then(serde_json::Value::as_u64),
                extra_rows_at_cutoff.map(|rows| u64::from(rows.get())));
            let request = serde_json::from_value::<FrontendMessage>(serde_json::json!({
                "type": "RequestGameHistory", "request_id": 2, "cursor": wire_cursor,
            })).unwrap();
            assert!(matches!(request, FrontendMessage::RequestGameHistory { cursor: Some(value), .. } if value == cursor));
        }
    }

    #[test]
    fn history_rows_carry_time_control_terms_only_when_known() {
        let row = HistoryGameSummary {
            game_id: "abcd1234".into(),
            opponent_name: Some("Bob".into()),
            opponent_rating: Some(1500),
            opponent_provisional: false,
            your_color: Some("white"),
            result: "win".into(),
            termination: "Checkmate".into(),
            rating_diff: Some(7),
            your_analysis: None,
            rated: Some(true),
            variant: Some("standard".into()),
            review_supported: Some(true),
            speed: Some("blitz".into()),
            opening_name: None,
            created_at_ms: Some(1),
            clock_initial_seconds: None,
            clock_increment_seconds: None,
            days_per_turn: None,
        };
        let history = |games| serde_json::to_value(BackendMessage::GameHistory {
            request_id: Some(1), games, has_unavailable_games: false, next_cursor: None,
        }).unwrap();

        // Rows without terms keep the earlier wire shape.
        let legacy = history(vec![row.clone()]);
        let fields = legacy["games"][0].as_object().unwrap();
        for key in ["clock_initial_seconds", "clock_increment_seconds", "days_per_turn", "opponent_provisional"] {
            assert!(!fields.contains_key(key), "{key} should be omitted");
        }
        assert_eq!(legacy["games"][0]["speed"], "blitz");
        assert_eq!(legacy["games"][0]["opening_name"], serde_json::Value::Null);

        let clock = HistoryGameSummary {
            clock_initial_seconds: Some(30), clock_increment_seconds: Some(0), opponent_provisional: true, ..row.clone()
        };
        let correspondence = HistoryGameSummary {
            game_id: "corr1234".into(), speed: Some("correspondence".into()), days_per_turn: Some(3), ..row
        };
        let wire = history(vec![clock, correspondence]);
        assert_eq!(wire["games"][0]["clock_initial_seconds"], 30);
        assert_eq!(wire["games"][0]["clock_increment_seconds"], 0);
        assert_eq!(wire["games"][0]["opponent_provisional"], true);
        assert!(wire["games"][0].get("days_per_turn").is_none());
        assert_eq!(wire["games"][1]["days_per_turn"], 3);
        assert!(wire["games"][1].get("clock_initial_seconds").is_none());
        assert!(wire["games"][1].get("clock_increment_seconds").is_none());
    }

    #[test]
    fn computer_challenge_accepts_explicit_and_legacy_color_choices() {
        for color in [None, Some("white"), Some("black"), Some("random")] {
            let mut payload = serde_json::json!({
                "type": "ChallengeAi", "level": 3, "minutes": 10,
                "increment": 2, "request_id": 7,
            });
            if let Some(color) = color {
                payload["color"] = serde_json::json!(color);
            }
            assert_eq!(
                serde_json::from_value::<FrontendMessage>(payload).unwrap(),
                FrontendMessage::ChallengeAi {
                    level: 3,
                    minutes: 10, limit_seconds: None,
                    increment: 2,
                    days: None,
                    color: color.map(str::to_owned),
                    fen: None,
                    variant: None, request_id: Some(7),
                },
            );
        }
    }

    // Correspondence omits the clock, and a seek omits the color it cannot use.
    // The days value is checked later, so a bad one still gets a scoped reply.
    #[test]
    fn match_requests_accept_days_in_place_of_a_clock() {
        let parse = |json: &str| serde_json::from_str::<FrontendMessage>(json).unwrap();
        assert_eq!(
            parse(r#"{"type":"CreateSeek","days":3,"rated":true,"request_id":4}"#),
            FrontendMessage::CreateSeek {
                minutes: 0, limit_seconds: None, increment: 0, days: Some(3), rated: true, color: "random".into(), rating_range: None,
                variant: None, request_id: Some(4),
            },
        );
        assert_eq!(
            parse(r#"{"type":"CreateChallenge","username":"friend","days":7,"rated":false,"color":"white","request_id":5}"#),
            FrontendMessage::CreateChallenge {
                username: "friend".into(), minutes: 0, limit_seconds: None, increment: 0, days: Some(7), rated: false,
                color: "white".into(), fen: None, variant: None, request_id: Some(5),
            },
        );
        assert_eq!(
            parse(r#"{"type":"ChallengeAi","level":2,"days":14,"color":"black","request_id":6}"#),
            FrontendMessage::ChallengeAi {
                level: 2, minutes: 0, limit_seconds: None, increment: 0, days: Some(14), color: Some("black".into()), fen: None, variant: None, request_id: Some(6),
            },
        );
        assert_eq!(
            parse(r#"{"type":"CreateSeek","days":4,"rated":false}"#),
            FrontendMessage::CreateSeek {
                minutes: 0, limit_seconds: None, increment: 0, days: Some(4), rated: false, color: "random".into(), rating_range: None,
                variant: None, request_id: None,
            },
        );
        // Real-time requests are unchanged.
        assert_eq!(
            parse(r#"{"type":"CreateSeek","minutes":10,"increment":5,"rated":false,"color":"black"}"#),
            FrontendMessage::CreateSeek {
                minutes: 10, limit_seconds: None, increment: 5, days: None, rated: false, color: "black".into(), rating_range: None,
                variant: None, request_id: None,
            },
        );
    }

    // A start of 15, 30, 45 or 90 s comes in seconds; older clients send none.
    #[test]
    fn creation_messages_take_a_start_in_seconds() {
        let parse = |json: serde_json::Value| serde_json::from_value::<FrontendMessage>(json).unwrap();
        assert_eq!(
            parse(serde_json::json!({"type": "CreateChallenge", "username": "Friend", "limit_seconds": 90,
                "increment": 3, "rated": true, "color": "white"})),
            FrontendMessage::CreateChallenge {
                username: "Friend".into(), minutes: 0, limit_seconds: Some(90), increment: 3, days: None, rated: true,
                color: "white".into(), fen: None, variant: None, request_id: None,
            },
        );
        for kind in ["CreateSeek", "ChallengeAi", "CreateOpenChallenge"] {
            let message = parse(serde_json::json!({"type": kind, "level": 2, "minutes": 0, "limit_seconds": 45,
                "increment": 10, "rated": false}));
            assert!(matches!(message,
                FrontendMessage::CreateSeek { limit_seconds: Some(45), .. }
                | FrontendMessage::ChallengeAi { limit_seconds: Some(45), .. }
                | FrontendMessage::CreateOpenChallenge { limit_seconds: Some(45), .. }), "{kind}");
        }
    }

    // A Rematch of a From Position game sends its start; older clients send none.
    #[test]
    fn challenges_carry_an_optional_start_position() {
        const ODDS: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";
        let parse = |json: serde_json::Value| serde_json::from_value::<FrontendMessage>(json).unwrap();
        assert_eq!(
            parse(serde_json::json!({"type": "CreateChallenge", "username": "Friend", "minutes": 10, "increment": 5,
                "rated": false, "color": "black", "fen": ODDS, "request_id": 9})),
            FrontendMessage::CreateChallenge {
                username: "Friend".into(), minutes: 10, limit_seconds: None, increment: 5, days: None, rated: false,
                color: "black".into(), fen: Some(ODDS.into()), variant: None, request_id: Some(9),
            },
        );
        assert_eq!(
            parse(serde_json::json!({"type": "ChallengeAi", "level": 4, "days": 3, "color": "white", "fen": ODDS})),
            FrontendMessage::ChallengeAi {
                level: 4, minutes: 0, limit_seconds: None, increment: 0, days: Some(3), color: Some("white".into()),
                fen: Some(ODDS.into()), variant: None, request_id: None,
            },
        );
    }

    // Both kinds of seek may carry a range; leaving it out (or null) means
    // any opponent. Its bounds are checked later, so a bad one still gets a
    // scoped reply.
    #[test]
    fn seeks_take_an_optional_rating_range() {
        let parse = |json: &str| serde_json::from_str::<FrontendMessage>(json);
        assert_eq!(
            parse(r#"{"type":"CreateSeek","minutes":10,"increment":0,"rated":true,"color":"random",
                "rating_range":{"min":1320,"max":1720},"request_id":3}"#).unwrap(),
            FrontendMessage::CreateSeek {
                minutes: 10, limit_seconds: None, increment: 0, days: None, rated: true, color: "random".into(),
                rating_range: Some(RatingRange { min: 1320, max: 1720 }), variant: None, request_id: Some(3),
            },
        );
        assert_eq!(
            parse(r#"{"type":"CreateSeek","days":3,"rated":false,"rating_range":{"min":1300,"max":2100}}"#).unwrap(),
            FrontendMessage::CreateSeek {
                minutes: 0, limit_seconds: None, increment: 0, days: Some(3), rated: false, color: "random".into(),
                rating_range: Some(RatingRange { min: 1300, max: 2100 }), variant: None, request_id: None,
            },
        );
        assert!(matches!(
            parse(r#"{"type":"CreateSeek","minutes":10,"increment":0,"rated":false,"rating_range":null}"#).unwrap(),
            FrontendMessage::CreateSeek { rating_range: None, .. }
        ));
        // Out of order still parses: the match request answers it.
        assert!(matches!(
            parse(r#"{"type":"CreateSeek","minutes":10,"increment":0,"rated":false,"rating_range":{"min":1700,"max":1300}}"#)
                .unwrap(),
            FrontendMessage::CreateSeek { rating_range: Some(RatingRange { min: 1700, max: 1300 }), .. }
        ));
        // The API's own string form, a half range or a negative rating is not a range.
        for range in [r#""1500-1800""#, r#"{"min":1500}"#, r#"{"min":-100,"max":300}"#] {
            let json = format!(r#"{{"type":"CreateSeek","minutes":10,"increment":0,"rated":false,"rating_range":{range}}}"#);
            assert!(parse(&json).is_err(), "{range}");
        }
    }

    #[test]
    fn correspondence_seek_posted_names_the_seek_and_its_days() {
        let reply = BackendMessage::CorrespondenceSeekPosted { seek_id: "seek0001".into(), days: 3, request_id: Some(8) };
        assert_eq!(serde_json::to_value(reply).unwrap(), serde_json::json!({
            "type": "CorrespondenceSeekPosted", "seek_id": "seek0001", "days": 3, "request_id": 8,
        }));
    }

    #[test]
    fn create_open_challenge_parses_and_open_challenge_created_serializes() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"CreateOpenChallenge","minutes":10,"increment":0,"rated":false}"#
            )
            .unwrap(),
            FrontendMessage::CreateOpenChallenge { minutes: 10, limit_seconds: None, increment: 0, rated: false, variant: None, request_id: None }
        );
        let json = serde_json::to_string(&BackendMessage::OpenChallengeCreated {
            game_id: "ovdODEHx".into(),
            url: "https://lichess.org/abc".into(),
            url_white: "https://lichess.org/abc?color=white".into(),
            url_black: "https://lichess.org/abc?color=black".into(),
            qr_codes: Box::new(OpenChallengeQrCodes::from_links(
                "https://lichess.org/abc",
                "https://lichess.org/abc?color=white",
                &"x".repeat(5000),
            )),
            request_id: Some(12),
        })
        .unwrap();
        assert!(json.contains(r#""type":"OpenChallengeCreated""#));
        assert!(json.contains("color=white"));
        assert!(json.contains(r#""request_id":12"#));
        let qr_codes = &serde_json::from_str::<serde_json::Value>(&json).unwrap()["qr_codes"];
        assert!(qr_codes["join"]["size"].as_u64().unwrap() > 0);
        assert!(qr_codes["join"]["rows"].is_array());
        assert!(qr_codes["white"]["rows"].is_array());
        assert_ne!(qr_codes["join"], qr_codes["white"]);
        assert!(qr_codes.get("black").is_none());
    }

    #[test]
    fn request_game_moves_parses_and_game_moves_serializes_with_type_tag() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"RequestGameMoves","game_id":"abcd1234"}"#).unwrap(),
            FrontendMessage::RequestGameMoves {
                game_id: "abcd1234".into(), request_id: None, requires_initial_fen: false,
                expected_initial_fen: None,
                expected_line_hash: None,
                retry_from_request_id: None,
                local_archive_only: false,
            }
        );
        assert_eq!(
            serde_json::from_value::<FrontendMessage>(serde_json::json!({
                "type": "RequestGameMoves", "game_id": "abcd1234", "request_id": 7, "requires_initial_fen": true,
                "expected_initial_fen": "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17",
                "expected_line_hash": "board-digest", "retry_from_request_id": 6, "local_archive_only": true,
            })).unwrap(),
            FrontendMessage::RequestGameMoves {
                game_id: "abcd1234".into(), request_id: Some(7), requires_initial_fen: true,
                expected_initial_fen: Some("4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17".into()),
                expected_line_hash: Some("board-digest".into()),
                retry_from_request_id: Some(6),
                local_archive_only: true,
            }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"CancelGameReview","request_id":7}"#
            ).unwrap(),
            FrontendMessage::CancelGameReview { request_id: 7, retain_archive: false }
        );
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(
                r#"{"type":"CancelGameReview","request_id":7,"retain_archive":true}"#
            ).unwrap(),
            FrontendMessage::CancelGameReview { request_id: 7, retain_archive: true }
        );
        let json = serde_json::to_string(&BackendMessage::GameMoves {
            game_id: "abcd1234".into(),
            request_id: Some(7),
            moves: vec!["e4".into(), "e5".into()],
            fens: vec!["startpos".into(), "after-e4".into(), "after-e5".into()],
            initial_in_check: false,
            line_hash: "archive-digest".into(),
            initial_fen_inferred: None,
            archive_retained: false,
            clock_ms: vec![],
            analysis: vec![],
            your_color: Some("black"),
            archive_opponent: Some(ReviewOpponent {
                name: Some("Archive Owl".into()), rating: Some(1611), name_is_fallback: false, provisional: true,
            }),
            opponent_analysis: None,
            archive_analysis: Some(GameAnalysisSummary {
                inaccuracies: Some(2), mistakes: Some(0), blunders: None, acpl: Some(32), accuracy: Some(89),
            }),
            archive_details: Some(ReviewGameDetails {
                variant: Some("standard".into()), speed: Some("blitz".into()), opening_name: None,
                created_at_ms: Some(0),
            }),
            archive_rated: Some(true),
            rating_diff: Some(0),
            archive_outcome: Some(ReviewOutcome {
                result: Some("loss"), termination: "Resignation".into(),
                termination_unspecified: false, draw_compatible: None, unidentified_sides: None,
            }),
            archive_in_progress: false,
            variation_storage: None,
        })
        .unwrap();
        assert!(json.contains(r#""type":"GameMoves""#));
        assert!(json.contains(r#""game_id":"abcd1234""#));
        assert!(json.contains(r#""request_id":7"#));
        assert!(json.contains(r#""moves":["e4","e5"]"#));
        assert!(json.contains(r#""initial_in_check":false"#));
        assert!(json.contains(r#""line_hash":"archive-digest""#));
        assert!(!json.contains("initial_fen_inferred"));
        assert!(json.contains(r#""rating_diff":0"#));
        assert!(json.contains(r#""archive_rated":true"#));
        assert!(!json.contains("archive_in_progress"));
        assert!(json.contains(r#""your_color":"black""#));
        assert_eq!(serde_json::from_str::<serde_json::Value>(&json).unwrap()["archive_opponent"],
                   serde_json::json!({"name": "Archive Owl", "rating": 1611, "provisional": true}));
        assert_eq!(serde_json::from_str::<serde_json::Value>(&json).unwrap()["archive_analysis"],
                   serde_json::json!({"inaccuracies": 2, "mistakes": 0, "blunders": null, "acpl": 32, "accuracy": 89}));
        assert_eq!(serde_json::from_str::<serde_json::Value>(&json).unwrap()["archive_details"],
                   serde_json::json!({"variant": "standard", "speed": "blitz", "created_at_ms": 0}));
        assert_eq!(serde_json::from_str::<serde_json::Value>(&json).unwrap()["archive_outcome"],
                   serde_json::json!({"result": "loss", "termination": "Resignation"}));

        let failure = serde_json::to_value(BackendMessage::GameMovesFailed {
            request_id: 7,
            message: "unavailable".into(),
            retry_after_ms: None,
            review_supported: None,
            pgn_fallback: None,
            missing_initial_fen: false,
            archive_retained: false,
        }).unwrap();
        assert_eq!(failure, serde_json::json!({
            "type": "GameMovesFailed", "request_id": 7, "message": "unavailable",
        }));
        let limited = serde_json::to_value(BackendMessage::GameMovesFailed {
            request_id: 8,
            message: "limited".into(),
            retry_after_ms: Some(60000),
            review_supported: None,
            pgn_fallback: None,
            missing_initial_fen: false,
            archive_retained: false,
        }).unwrap();
        assert_eq!(limited, serde_json::json!({
            "type": "GameMovesFailed", "request_id": 8, "message": "limited", "retry_after_ms": 60000,
        }));
        let unavailable = serde_json::to_value(BackendMessage::GameMovesFailed {
            request_id: 9,
            message: "too large".into(),
            retry_after_ms: None,
            review_supported: Some(false),
            pgn_fallback: None,
            missing_initial_fen: false,
            archive_retained: false,
        }).unwrap();
        assert_eq!(unavailable, serde_json::json!({
            "type": "GameMovesFailed", "request_id": 9, "message": "too large", "review_supported": false,
        }));
        let fallback = serde_json::to_value(BackendMessage::GameMovesFailed {
            request_id: 10,
            message: "Missing starting position.".into(),
            retry_after_ms: None,
            review_supported: None,
            pgn_fallback: Some(true),
            missing_initial_fen: true,
            archive_retained: true,
        }).unwrap();
        assert_eq!(fallback, serde_json::json!({
            "type": "GameMovesFailed", "request_id": 10, "message": "Missing starting position.",
            "pgn_fallback": true, "missing_initial_fen": true, "archive_retained": true,
        }));
    }

    #[test]
    fn reason_only_review_outcome_explicitly_marks_draw_compatibility() {
        for (compatible, unspecified) in [(false, false), (true, true)] {
            let packet = serde_json::to_value(ReviewOutcome {
                result: None,
                termination: "An ending".into(),
                termination_unspecified: unspecified,
                draw_compatible: Some(compatible),
                unidentified_sides: None,
            }).unwrap();
            let mut expected = serde_json::json!({
                "termination": "An ending", "draw_compatible": compatible,
            });
            if unspecified {
                expected["termination_unspecified"] = serde_json::json!(true);
            }
            assert_eq!(packet, expected);
        }
    }

    #[test]
    fn game_moves_serializes_clock_and_analysis_when_present() {
        let json = serde_json::to_string(&BackendMessage::GameMoves {
            game_id: "abcd1234".into(),
            request_id: None,
            moves: vec!["e4".into(), "e5".into(), "Nf3".into()],
            fens: vec!["startpos".into(), "after-e4".into(), "after-e5".into(), "after-nf3".into()],
            initial_in_check: true,
            line_hash: "archive-digest".into(),
            initial_fen_inferred: Some(true),
            archive_retained: true,
            variation_storage: None,
            clock_ms: vec![Some(4_294_967_300), None, Some(29_900)],
            analysis: vec![MoveAnalysis {
                eval_cp: None,
                mate_in: Some(3),
                judgment: Some("Blunder".into()),
                judgment_comment: Some("Blunder. Nxg6 was best.".into()),
                best: Some("h4g6".into()),
                best_line: Some(vec!["Nxg6".into(), "hxg6".into()]),
            }, MoveAnalysis {
                eval_cp: Some(20),
                mate_in: None,
                judgment: None,
                judgment_comment: None,
                best: None,
                best_line: None,
            }],
            your_color: None,
            archive_opponent: None,
            archive_analysis: None,
            opponent_analysis: None,
            archive_details: None,
            archive_rated: None,
            rating_diff: None,
            archive_outcome: None,
            archive_in_progress: true,
        })
        .unwrap();
        assert!(!json.contains("request_id"));
        assert!(!json.contains("archive_outcome"));
        assert!(json.contains(r#""archive_in_progress":true"#));
        assert!(!json.contains("your_color"));
        assert!(!json.contains("archive_opponent"));
        assert!(!json.contains("archive_analysis"));
        assert!(!json.contains("archive_details"));
        assert!(!json.contains("archive_rated"));
        assert!(json.contains(r#""initial_in_check":true"#));
        assert!(json.contains(r#""initial_fen_inferred":true"#));
        assert!(json.contains(r#""archive_retained":true"#));
        assert!(json.contains(r#""clock_ms":[4294967300,null,29900]"#));
        assert!(json.contains(r#""mate_in":3"#));
        assert!(json.contains(r#""judgment":"Blunder""#));
        // Only the ply with a best move carries one.
        assert!(json.contains(r#""best":"h4g6""#));
        assert_eq!(json.matches(r#""best":"#).count(), 1);
        assert!(json.contains(r#""best_line":["Nxg6","hxg6"]"#));
        assert_eq!(json.matches(r#""best_line":"#).count(), 1);
        assert!(!json.contains("opponent_analysis"));
    }

    #[test]
    fn rating_diff_serializes_with_type_tag_including_negative_values() {
        let json = serde_json::to_string(&BackendMessage::RatingDiff {
            game_id: "g1".into(),
            rating_diff: -9,
        }).unwrap();
        assert!(json.contains(r#""type":"RatingDiff""#));
        assert!(json.contains(r#""game_id":"g1""#));
        assert!(json.contains(r#""rating_diff":-9"#));
    }

    #[test]
    fn chat_messages_keep_their_wire_shape() {
        assert_eq!(
            serde_json::from_str::<FrontendMessage>(r#"{"type":"SendChat","game_id":"g1","text":"Good luck"}"#).unwrap(),
            FrontendMessage::SendChat { game_id: "g1".into(), text: "Good luck".into() }
        );
        assert!(serde_json::from_str::<FrontendMessage>(r#"{"type":"SendChat","text":"Good luck"}"#).is_err());
        let line = BackendMessage::ChatLine { game_id: "g1".into(), username: "MagnusFan".into(), text: "Good luck!".into() };
        assert_eq!(serde_json::to_string(&line).unwrap(),
            r#"{"type":"ChatLine","game_id":"g1","username":"MagnusFan","text":"Good luck!"}"#);
        let sent = BackendMessage::ChatSent { game_id: "g1".into(), text: "Hello".into() };
        assert_eq!(serde_json::to_string(&sent).unwrap(), r#"{"type":"ChatSent","game_id":"g1","text":"Hello"}"#);
        let failed = BackendMessage::ChatFailed {
            game_id: "g1".into(), text: "Hello".into(), message: "Not sent".into(), retry_after_ms: None, wait_reason: None,
        };
        assert_eq!(serde_json::to_string(&failed).unwrap(),
            r#"{"type":"ChatFailed","game_id":"g1","text":"Hello","message":"Not sent"}"#);
    }

    #[test]
    fn opponent_gone_serializes_with_type_tag() {
        let msg = BackendMessage::OpponentGone { game_id: "g1".into(), gone: true, claim_win_in_seconds: Some(8), draw_claimable: Some(false) };
        let json = serde_json::to_string(&msg).unwrap();
        assert!(json.contains(r#""type":"OpponentGone""#));
        assert!(json.contains(r#""claim_win_in_seconds":8"#));
        assert!(json.contains(r#""draw_claimable":false"#));
        let back = BackendMessage::OpponentGone { game_id: "g1".into(), gone: false, claim_win_in_seconds: None, draw_claimable: None };
        assert!(!serde_json::to_string(&back).unwrap().contains("draw_claimable"));
    }

    #[test]
    fn reload_replays_name_the_post_and_the_sign_in_wait() {
        let posting = serde_json::to_string(&BackendMessage::CorrespondenceSeekPosting { request_id: 7, days: 3 }).unwrap();
        assert_eq!(posting, r#"{"type":"CorrespondenceSeekPosting","request_id":7,"days":3}"#);
        let wait = |account_only| serde_json::to_string(&BackendMessage::SignInCooldown {
            retry_after_ms: 4000, message: "Lichess limited sign-in requests.".into(), account_only,
        }).unwrap();
        assert_eq!(wait(false), r#"{"type":"SignInCooldown","retry_after_ms":4000,"message":"Lichess limited sign-in requests."}"#);
        assert_eq!(wait(true),
            r#"{"type":"SignInCooldown","retry_after_ms":4000,"message":"Lichess limited sign-in requests.","account_only":true}"#);
        let failed = serde_json::to_value(BackendMessage::LoginFailed {
            reason: "Lichess limited sign-in requests.".into(), request_id: Some(3), retry_after_ms: Some(4000), account_only: false,
        }).unwrap();
        assert!(failed.get("account_only").is_none(), "{failed}");
    }

    #[test]
    fn a_lobby_start_is_named_only_when_it_came_from_the_lobby() {
        let started = |from_lobby, seconds_left| serde_json::to_string(&BackendMessage::GameStarted {
            game_id: "g1".into(), from_realtime_lobby: false, from_lobby, seconds_left, board_supported: None,
            speed: Some("correspondence".into()), rated: None, color: None, home_game: None, paired_event: None,
        }).unwrap();
        assert_eq!(started(true, None), r#"{"type":"GameStarted","game_id":"g1","from_realtime_lobby":false,"from_lobby":true,"speed":"correspondence"}"#);
        assert_eq!(started(false, None), r#"{"type":"GameStarted","game_id":"g1","from_realtime_lobby":false,"speed":"correspondence"}"#);
        assert_eq!(started(true, Some(432_000)),
            r#"{"type":"GameStarted","game_id":"g1","from_realtime_lobby":false,"from_lobby":true,"seconds_left":432000,"speed":"correspondence"}"#);
        let arena = serde_json::to_string(&BackendMessage::GameStarted {
            game_id: "g2".into(), from_realtime_lobby: false, from_lobby: false, seconds_left: None, board_supported: None,
            speed: None, rated: None, color: None, home_game: None, paired_event: Some(PairedEvent::Arena),
        }).unwrap();
        assert_eq!(arena, r#"{"type":"GameStarted","game_id":"g2","from_realtime_lobby":false,"paired_event":"arena"}"#);
    }

    #[test]
    fn reconnect_signal_is_scoped_to_the_game_stream() {
        let json = serde_json::to_string(&BackendMessage::GameStreamReconnecting {
            game_id: "g1".into(), retry_after_ms: None, wait_reason: None, finish: None,
        }).unwrap();
        assert_eq!(json, r#"{"type":"GameStreamReconnecting","game_id":"g1"}"#);
        let json = serde_json::to_value(BackendMessage::GameStreamReconnecting {
            game_id: "g1".into(), retry_after_ms: Some(5_000_000_000), wait_reason: Some(ReadWaitReason::Unavailable),
            finish: Some(GameStreamFinish { aborted: false, rated: None }),
        }).unwrap();
        assert_eq!(json["retry_after_ms"], 5_000_000_000u64);
        assert_eq!(json["wait_reason"], "unavailable");
        assert_eq!(json["finish"], serde_json::json!({"aborted": false}));
    }

    #[test]
    fn game_creation_cooldown_preserves_ordinary_failure_messages() {
        let reply = BackendMessage::SeekFailed {
            request_id: 9, message: "Denied".into(), retry_after_ms: None, wait_reason: None, held_routes: None,
        };
        assert_eq!(serde_json::to_value(reply).unwrap(), serde_json::json!({
            "type": "SeekFailed", "request_id": 9, "message": "Denied",
        }));
        let reply = BackendMessage::MatchCreationFailed {
            request_id: 9, message: "Try again shortly".into(), retry_after_ms: Some(60000), wait_reason: None,
            held_routes: Some(CreationRoutes::ChallengesAndLinks),
        };
        assert_eq!(serde_json::to_value(reply).unwrap(), serde_json::json!({
            "type": "MatchCreationFailed", "request_id": 9, "message": "Try again shortly", "retry_after_ms": 60000,
            "held_routes": "challenges_and_links",
        }));
        let maintenance = BackendMessage::MatchCreationCooldown {
            retry_after_ms: 4000, wait_reason: Some(ReadWaitReason::Unavailable), challenges_only: false,
            held_routes: None,
        };
        assert_eq!(serde_json::to_value(maintenance).unwrap(), serde_json::json!({
            "type": "MatchCreationCooldown", "retry_after_ms": 4000, "wait_reason": "unavailable",
        }));
        let challenges = BackendMessage::MatchCreationCooldown {
            retry_after_ms: 60000, wait_reason: None, challenges_only: true, held_routes: None,
        };
        assert_eq!(serde_json::to_value(challenges).unwrap(), serde_json::json!({
            "type": "MatchCreationCooldown", "retry_after_ms": 60000, "challenges_only": true,
        }));
        let setups = BackendMessage::MatchCreationCooldown {
            retry_after_ms: 60000, wait_reason: None, challenges_only: false,
            held_routes: Some(CreationRoutes::SeeksAndComputer),
        };
        assert_eq!(serde_json::to_value(setups).unwrap(), serde_json::json!({
            "type": "MatchCreationCooldown", "retry_after_ms": 60000, "held_routes": "seeks_and_computer",
        }));
    }

    #[test]
    fn invitation_cooldown_does_not_change_ordinary_failure_payload() {
        let ordinary = BackendMessage::ChallengeActionFailed {
            challenge_id: "invite01".into(), request_id: 42, message: "Expired".into(), retry_after_ms: None,
            details_retry_after_ms: None, wait_reason: None, gone: false,
        };
        assert_eq!(serde_json::to_value(ordinary).unwrap(), serde_json::json!({
            "type": "ChallengeActionFailed", "challenge_id": "invite01", "request_id": 42, "message": "Expired",
        }));
        let limited = BackendMessage::ChallengeActionFailed {
            challenge_id: "invite01".into(), request_id: 43, message: "Wait".into(), retry_after_ms: Some(60000),
            details_retry_after_ms: None, wait_reason: None, gone: false,
        };
        assert_eq!(serde_json::to_value(limited).unwrap()["retry_after_ms"], 60000);
        let details_wait = BackendMessage::ChallengeActionFailed {
            challenge_id: "invite01".into(), request_id: 44, message: "Unavailable".into(), retry_after_ms: None,
            details_retry_after_ms: Some(4000), wait_reason: None, gone: false,
        };
        assert_eq!(serde_json::to_value(details_wait).unwrap(), serde_json::json!({
            "type": "ChallengeActionFailed", "challenge_id": "invite01", "request_id": 44,
            "message": "Unavailable", "details_retry_after_ms": 4000,
        }));
        let gone = BackendMessage::ChallengeActionFailed {
            challenge_id: "invite01".into(), request_id: 45, message: "Gone".into(), retry_after_ms: None,
            details_retry_after_ms: None, wait_reason: None, gone: true,
        };
        assert_eq!(serde_json::to_value(gone).unwrap()["gone"], true);
        let maintenance = BackendMessage::ChallengeActionCooldown {
            retry_after_ms: 4000, wait_reason: Some(ReadWaitReason::Unavailable),
        };
        assert_eq!(serde_json::to_value(maintenance).unwrap(), serde_json::json!({
            "type": "ChallengeActionCooldown", "retry_after_ms": 4000, "wait_reason": "unavailable",
        }));
        let details = BackendMessage::ChallengeDetailsCooldown { retry_after_ms: 4000, wait_reason: None };
        assert_eq!(serde_json::to_value(details).unwrap(), serde_json::json!({
            "type": "ChallengeDetailsCooldown", "retry_after_ms": 4000,
        }));
        let limited = BackendMessage::ChallengeDetailsCooldown { retry_after_ms: 60000, wait_reason: Some(ReadWaitReason::RateLimited) };
        assert_eq!(serde_json::to_value(limited).unwrap()["wait_reason"], "rate_limited");
    }

    #[test]
    fn challenge_list_failure_distinguishes_rate_limits_from_missing_scope() {
        let unavailable = BackendMessage::ChallengesLoadFailed {
            message: "Missing scope".into(), retryable: Some(false), retry_after_ms: None,
        };
        assert_eq!(serde_json::to_value(unavailable).unwrap(), serde_json::json!({
            "type": "ChallengesLoadFailed", "message": "Missing scope", "retryable": false,
        }));
        let limited = BackendMessage::ChallengesLoadFailed {
            message: "Wait".into(), retryable: None, retry_after_ms: Some(60000),
        };
        assert_eq!(serde_json::to_value(limited).unwrap(), serde_json::json!({
            "type": "ChallengesLoadFailed", "message": "Wait", "retry_after_ms": 60000,
        }));
    }

    #[test]
    fn connectivity_state_preserves_unknown_wifi_link_state() {
        let json = serde_json::to_string(&BackendMessage::ConnectivityState {
            online: false,
            wifi_connected: None,
            message: Some("Can't reach Lichess".into()),
        })
        .unwrap();
        assert!(json.contains(r#""online":false"#));
        assert!(json.contains(r#""wifi_connected":null"#));
    }

    #[test]
    fn backend_message_serializes_with_type_tag() {
        let msg = BackendMessage::BoardState {
            game_id: "g1".into(),
            rated: false,
            variant: None,
            review_requires_initial_fen: None,
            terminal_line_hash: None,
            terminal_snapshot_available: false,
            position_id: PositionId(4_294_967_294),
            game_stream_connected: false,
            from_game_stream: None,
            awaiting_final_position: None,
            awaiting_game_start: None,
            resolved_move_request_id: None,
            pending_game_action: None,
            opponent_departure: None,
            fen: "startpos".into(),
            turn: "white".into(),
            white_time_ms: 600_000,
            black_time_ms: 600_000,
            legal_moves: vec![LegalMove { from: "e2".into(), to: "e4".into(), promotion: None, san: Some("e4".into()) }]
                .into_boxed_slice(),
            last_move: None,
            your_color: "white",
            your_color_unverified: false,
            in_check: false,
            draw_offered_by_opponent: false,
            takeback_offered_by_opponent: false,
            draw_offered_by_you: false,
            takeback_offered_by_you: false,
            can_abort: true,
            resign_unavailable: false,
            can_berserk: false,
            can_offer_draw: false,
            draw_claim: None,
            can_offer_takeback: false,
            takeback_available_in_ms: None,
            can_give_time: true,
            give_time_resets_days: None,
            give_time_available_in_ms: None,
            move_history: Some(vec![].into_boxed_slice()),
            position_history: Some(vec!["startpos".into()].into_boxed_slice()),
            omitted_history_initial_fen: None,
            initial_in_check: Some(false),
            appended_move: None,
            previous_position_id: None,
            capture_update: Some(Box::new(CaptureHistoryUpdate::Full { capture_history: Box::default() })),
            captured_by_white: vec!["bP".into()].into_boxed_slice(),
            captured_by_black: vec![].into_boxed_slice(),
            your_player: Box::new(PlayerIdentity {
                id: Some("alice".into()),
                name: Some("Alice".into()),
                title: Some("IM".into()),
                rating: Some(1700),
                provisional: true,
                ai_level: None,
            }),
            opponent_player: Box::new(PlayerIdentity {
                id: None,
                name: None,
                title: None,
                rating: None,
                provisional: false,
                ai_level: None,
            }),
            game_description: "Casual Rapid • 10 min + 0 sec/move".into(),
            game_details: "Rapid • 10 min + 0 sec/move".into(),
            first_move_time_ms: None,
            correspondence_time_ms: None,
            main_clock_paused: false,
            initial_clock_ms: Some(Box::new(600_000)),
            speed: "rapid",
            outcome: None,
            rematch: None,
            paired_event: None,
        };
        let json = serde_json::to_string(&msg).unwrap();
        assert!(json.contains(r#""speed":"rapid""#));
        assert!(json.contains(r#""type":"BoardState""#));
        assert!(!json.contains("rematch"));
        assert!(!json.contains("paired_event"));
        assert!(json.contains(r#""game_id":"g1""#));
        assert!(json.contains(r#""rated":false"#));
        assert!(json.contains(r#""game_details":"Rapid • 10 min + 0 sec/move""#));
        assert!(json.contains(r#""position_id":4294967294"#));
        assert!(json.contains(r#""game_stream_connected":false"#));
        assert!(json.contains(r#""captured_by_white":["bP"]"#));
        assert!(json.contains(r#""capture_history":[]"#));
        assert!(!json.contains("appended_capture"));
        assert!(json.contains(r#""fen":"startpos""#));
        assert!(json.contains(r#""initial_in_check":false"#));
        assert!(json.contains(r#""your_player":{"id":"alice","name":"Alice","title":"IM","rating":1700,"provisional":true}"#));
        assert!(json.contains(r#""legal_moves":[{"from":"e2","to":"e4","promotion":null,"san":"e4"}]"#));
    }

    #[test]
    fn legal_move_san_is_optional_on_the_wire() {
        let bare = LegalMove { from: "g1".into(), to: "f3".into(), promotion: None, san: None };
        assert_eq!(serde_json::to_string(&bare).unwrap(), r#"{"from":"g1","to":"f3","promotion":null}"#);
        let parsed: LegalMove = serde_json::from_str(r#"{"from":"g1","to":"f3","promotion":null}"#).unwrap();
        assert_eq!(parsed, bare);
        let named: LegalMove =
            serde_json::from_str(r#"{"from":"e7","to":"e8","promotion":"q","san":"e8=Q+"}"#).unwrap();
        assert_eq!(named.san.as_deref(), Some("e8=Q+"));
    }

    #[test]
    fn authentication_required_is_an_explicit_startup_state() {
        let json = serde_json::to_string(&BackendMessage::AuthenticationRequired).unwrap();
        assert_eq!(json, r#"{"type":"AuthenticationRequired"}"#);
        let request = serde_json::from_str::<FrontendMessage>(r#"{"type":"RetryAuthentication"}"#).unwrap();
        assert_eq!(request, FrontendMessage::RetryAuthentication);
    }

    #[test]
    fn signing_out_reports_whether_lichess_revoked_the_token() {
        for revoked in [true, false] {
            let json = serde_json::to_string(&BackendMessage::SignedOut { token_revoked: revoked }).unwrap();
            assert_eq!(json, format!(r#"{{"type":"SignedOut","token_revoked":{revoked}}}"#));
        }
        let json = serde_json::to_string(&BackendMessage::LogoutFailed { message: "denied".into() }).unwrap();
        assert_eq!(json, r#"{"type":"LogoutFailed","message":"denied"}"#);
    }

    #[test]
    fn app_info_carries_the_package_version() {
        let request = serde_json::from_str::<FrontendMessage>(r#"{"type":"RequestAppInfo"}"#).unwrap();
        assert_eq!(request, FrontendMessage::RequestAppInfo);
        assert!(!APP_VERSION.is_empty());
        assert_eq!(APP_VERSION, env!("CARGO_PKG_VERSION"));
        let json = serde_json::to_string(&BackendMessage::AppInfo { version: APP_VERSION.into() }).unwrap();
        assert_eq!(json, format!(r#"{{"type":"AppInfo","version":"{APP_VERSION}"}}"#));
    }

    #[test]
    fn sign_in_options_describes_the_available_method() {
        let message = BackendMessage::SignInOptions { qr_available: false };
        let json = serde_json::to_string(&message).unwrap();
        assert_eq!(json, r#"{"type":"SignInOptions","qr_available":false}"#);
    }

    #[test]
    fn player_statuses_are_scoped_to_the_open_game() {
        let msg = BackendMessage::PlayerStatuses {
            game_id: "g1".into(),
            players: vec![PlayerStatusSummary {
                id: "alice".into(),
                title: Some("IM".into()),
                online: true,
                playing: true,
                streaming: false,
                patron: true,
                flair: Some("symbols.white-heart".into()),
            }]
            .into_boxed_slice(),
        };
        let json = serde_json::to_string(&msg).unwrap();
        assert!(json.contains(r#""type":"PlayerStatuses""#));
        assert!(json.contains(r#""game_id":"g1""#));
        assert!(json.contains(r#""patron":true"#));
    }
}
