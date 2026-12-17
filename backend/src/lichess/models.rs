use crate::pgn_export::PgnGameId;
use crate::protocol::PairedEvent;
use serde::Deserialize;
use shakmaty::uci::UciMove;
use shakmaty::Color;

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct Perf {
    pub games: u32,
    pub rating: u32,
    pub rd: u32,
    #[serde(default)]
    pub prog: i32,
    // Preserve Lichess's flag. Defaulting to false loses absence, and inferring
    // it from deviation would duplicate a server-side rule.
    #[serde(rename = "prov")]
    pub provisional: Option<bool>,
}

// Only standard speed categories appear in Home's ratings.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct Perfs {
    #[serde(rename = "ultraBullet")]
    pub ultra_bullet: Option<Perf>,
    pub bullet: Option<Perf>,
    pub blitz: Option<Perf>,
    pub rapid: Option<Perf>,
    pub classical: Option<Perf>,
    pub correspondence: Option<Perf>,
    // lila rates every Chess960 game, at any speed, on this one perf.
    pub chess960: Option<Perf>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct Account {
    pub id: String,
    pub username: String,
    #[serde(default)]
    pub perfs: Option<Perfs>,
    /// "BOT" for a bot account (lila `user.JsonView` adds the title).
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub title: Option<String>,
}

/// `GET /api/account/preferences`: the account's site preferences under
/// "prefs" (lila `controllers.Pref.apiGet`).
#[derive(Debug, Deserialize)]
pub struct AccountPreferencesReply {
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub prefs: Option<AccountPreferences>,
}

/// The preferences the tablet has settings for (lila `pref.JsonView`). Each
/// is read on its own: a missing or unexpected value is None, and leaves the
/// tablet's own default in place.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AccountPreferences {
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub theme: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub piece_set: Option<String>,
    /// lila `Pref.AutoQueen`: 1 never, 2 when premoving, 3 always.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub auto_queen: Option<u8>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub premove: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub captured: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub highlight: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub destination: Option<bool>,
    /// lila `Pref.Coords`: 0 none, 1 inside the board, 2 outside it.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub coords: Option<u8>,
    /// lila `Pref.SubmitMove` bits: unlimited 1, correspondence 2,
    /// classical 4, rapid 8, blitz 16.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub submit_move: Option<u32>,
    /// lila `Pref.Takeback`: 1 never, 2 casual games only, 3 always.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub takeback: Option<u8>,
}

// Keep the upstream row separate so only a position-checked move reaches the UI.
// A required SAN would drop usable rows, and a default SAN could leak a blank label.
#[derive(Debug, Deserialize)]
pub struct OpeningExplorerSourceMove {
    pub uci: String,
    pub white: u64,
    pub draws: u64,
    pub black: u64,
}

#[cfg(any(feature = "transport", test))]
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct TokenGrant {
    pub user_id: String,
    pub scopes: String,
}

// Inline schema confirmed against lichess-org/api's api-account-playing.yaml
// (no standalone NowPlayingGame schema file exists) -- `opponent` is still
// added defensively as fully Option, same posture as Player's fields above,
// rather than assumed to always be present despite that spec marking
// id/username required. `ai` is the built-in AI's level (present instead of
// username/rating for those games, same aiLevel-instead-of-user split as
// GamePlayerUser).
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct PlayingOpponent {
    pub username: Option<String>,
    pub rating: Option<u32>,
    pub ai: Option<u8>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct PlayingGame {
    #[serde(rename = "gameId")]
    pub game_id: String,
    #[serde(rename = "isMyTurn")]
    pub is_my_turn: bool,
    pub speed: Option<String>,
    pub source: Option<String>,
    pub variant: Option<Variant>,
    #[serde(rename = "secondsLeft")]
    pub seconds_left: Option<i64>,
    #[serde(default)]
    pub opponent: Option<PlayingOpponent>,
    // Home's board thumbnail and clock. Lichess sends the position's FEN
    // (ownerPreview; all empty squares for blindfold), of which the
    // thumbnail takes the placement field, the account's side, the last move's two squares ("e2e4"), and
    // whether the account has moved yet. Optional like every field here: an
    // older or sparse row keeps its text-only summary.
    pub fen: Option<String>,
    pub color: Option<String>,
    #[serde(rename = "lastMove")]
    pub last_move: Option<String>,
    #[serde(rename = "hasMoved")]
    pub has_moved: Option<bool>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct PlayingResponse {
    #[serde(rename = "nowPlaying")]
    pub now_playing: Vec<PlayingGame>,
    // Counted over every game of the account, listed or not
    // (Account.doNowPlaying).
    #[serde(rename = "nbMyTurn", default)]
    pub nb_my_turn: Option<u32>,
}

// One row from GET /api/users/status. Presence booleans are omitted when false;
// patronColor is the current patron signal while patron remains for older replies.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct UserStatus {
    pub id: String,
    pub name: String,
    pub title: Option<String>,
    pub flair: Option<String>,
    #[serde(default)]
    pub online: bool,
    #[serde(default)]
    pub playing: bool,
    #[serde(default)]
    pub streaming: bool,
    #[serde(default)]
    pub patron: bool,
    #[serde(rename = "patronColor")]
    pub patron_color: Option<u8>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct Clock {
    pub initial: u64,
    pub increment: u64,
}

// Discarding the message loses the final position, while treating an invalid
// value as absent can turn a time forfeit into a draw.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub enum GameWinner {
    #[default]
    Missing,
    Color(Color),
    Invalid,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameState {
    pub moves: String,
    pub wtime: u64,
    pub btime: u64,
    pub winc: u64,
    pub binc: u64,
    pub status: String,
    #[serde(default, deserialize_with = "deserialize_board_winner")]
    pub winner: GameWinner,
    // Confirmed against lichess-org/api's GameStateEvent.yaml schema: all four are
    // `omitted, else false`, i.e. absent on most updates -- #[serde(default)] so a
    // missing key deserializes to `false` instead of failing the whole message.
    #[serde(default)]
    pub wdraw: bool,
    #[serde(default)]
    pub bdraw: bool,
    #[serde(default)]
    pub wtakeback: bool,
    #[serde(default)]
    pub btakeback: bool,
    // Only a deadline: a value the board cannot read costs it, not the frame.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub expiration: Option<GameExpiration>,
}

impl GameState {
    pub fn awaiting_start(&self) -> bool {
        self.status == "created"
    }

    pub fn is_terminal(&self) -> bool {
        // Created has neither playable moves nor a result. A started-only
        // check ends it early, while a fixed list of results misses new endings.
        self.status != "started" && !self.awaiting_start()
    }
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameExpiration {
    // lila writes now minus the last move's time unclamped (JsonView
    // expiration), so a clock step there can make it negative: just moved.
    #[serde(rename = "idleMillis", deserialize_with = "deserialize_elapsed_millis")]
    pub idle_millis: u64,
    #[serde(rename = "millisToMove")]
    pub millis_to_move: u64,
}

// Confirmed against lichess-org/api's OpponentGoneEvent.yaml schema. Sent as its own
// stream event (not folded into GameState) whenever the opponent's connection status
// changes; `claim_win_in_seconds` is only meaningful while `gone` is true.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct OpponentGone {
    pub gone: bool,
    #[serde(rename = "claimWinInSeconds")]
    pub claim_win_in_seconds: Option<u64>,
}

// Confirmed against lichess-org/api's GameEventPlayer.yaml. That schema marks `id`
// and `name` both required, but this project's own live testing already found `id`
// absent for AI opponents (see backend/src/lichess/client.rs's create-seek-adjacent
// testing history) -- specs can overstate what's *actually* always present, so
// `name` gets the same defensive Option treatment rather than trusting the spec's
// "required" at face value. `rating` is genuinely optional per the schema (an AI
// opponent has a level, not a rating).
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct Player {
    pub id: Option<String>,
    pub name: Option<String>,
    pub rating: Option<u32>,
    #[serde(rename = "ratingDiff")]
    pub rating_diff: Option<i32>,
    #[serde(rename = "aiLevel")]
    pub ai_level: Option<u8>,
    pub title: Option<String>,
    pub provisional: Option<bool>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct Variant {
    pub key: String,
    pub name: String,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameFull {
    pub id: String,
    pub variant: Variant,
    pub speed: Option<String>,
    pub rated: bool,
    #[serde(rename = "tournamentId")]
    pub tournament_id: Option<String>,
    #[serde(rename = "daysPerTurn")]
    pub days_per_turn: Option<u32>,
    #[serde(rename = "initialFen")]
    pub initial_fen: String,
    pub clock: Option<Clock>,
    pub white: Player,
    pub black: Player,
    pub state: GameState,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum GameStreamMessage {
    #[serde(rename = "gameFull")]
    Full(Box<GameFull>),
    #[serde(rename = "gameState")]
    State(GameState),
    #[serde(rename = "opponentGone")]
    Gone(OpponentGone),
    #[serde(rename = "chatLine")]
    Chat(ChatLine),
}

// ChatLineEvent.yaml (lichess-org/api 294bdb4): every field is required, and
// `room` is "player" or "spectator". An unknown room drops the whole line.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ChatRoom {
    Player,
    Spectator,
}

/// One line of GET /api/board/game/{id}/chat.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct BoardChatLine {
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub user: String,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct ChatLine {
    pub room: ChatRoom,
    pub username: String,
    pub text: String,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct EventGame {
    pub id: String,
    pub source: Option<String>,
    pub speed: Option<String>,
    pub rated: Option<bool>,
    pub color: Option<String>,
    pub variant: Option<Variant>,
    pub opponent: Option<PlayingOpponent>,
    pub compat: Option<GameCompatibility>,
    pub status: Option<EventGameStatus>,
    #[serde(rename = "isMyTurn")]
    pub is_my_turn: Option<bool>,
    #[serde(rename = "secondsLeft")]
    pub seconds_left: Option<i64>,
    // The same thumbnail fields as PlayingGame (GameEventInfo shares its schema).
    pub fen: Option<String>,
    #[serde(rename = "lastMove")]
    pub last_move: Option<String>,
    #[serde(rename = "hasMoved")]
    pub has_moved: Option<bool>,
    // lila game JsonView.ownerPreview adds these for event games.
    #[serde(rename = "tournamentId", default, deserialize_with = "deserialize_optional_metadata")]
    pub tournament_id: Option<String>,
    #[serde(rename = "swissId", default, deserialize_with = "deserialize_optional_metadata")]
    pub swiss_id: Option<String>,
}

impl EventGame {
    /// The event that paired this game: its source, else the event's ID.
    pub fn paired_event(&self) -> Option<PairedEvent> {
        self.source.as_deref().and_then(PairedEvent::from_source)
            .or_else(|| self.tournament_id.as_deref().filter(|id| !id.is_empty()).map(|_| PairedEvent::Arena))
            .or_else(|| self.swiss_id.as_deref().filter(|id| !id.is_empty()).map(|_| PairedEvent::Swiss))
    }
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct EventGameStatus {
    pub name: String,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameCompatibility {
    pub board: Option<bool>,
}

#[derive(Debug, Deserialize)]
pub struct CreatedGame {
    pub id: String,
    // A sent challenge names its opponent as Lichess writes the name.
    #[serde(default, rename = "destUser", deserialize_with = "deserialize_optional_metadata")]
    pub dest_user: Option<ChallengeUser>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ChallengeResolution {
    Accepted,
    Declined,
    Canceled,
}

#[derive(Debug, Deserialize)]
pub struct ChallengeResult {
    pub done: ChallengeResolution,
}

// The `game` payload of the account event stream's `gameFinish` event
// (confirmed against lichess-org/api's GameEventInfo.yaml -- a much larger
// schema shared with `gameStart`). Deliberately a separate struct from
// `EventGame` rather than adding `rating_diff` there: `gameStart`'s own real
// payload (per that same schema's `stream-gameStart.json.yaml` example) never
// carries a rating change at all (the game just began), so giving `EventGame`
// an always-absent field would be misleading about what `gameStart` can
// actually contain.
//
// IMPORTANT: this is NOT the same stream as the per-game
// `/api/board/game/stream/{id}` this app already reads for live board state
// (see GameState below) -- confirmed by reading GameStateEvent.yaml directly,
// which has no ratingDiff field at all. `ratingDiff` only exists on this
// account-wide event stream's gameFinish, a stream this app already holds
// open (see backend_app.rs's spawn_streams) but previously ignored this
// specific event type on.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameFinishInfo {
    pub id: String,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rated: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_optional_named_object")]
    pub status: Option<EventGameStatus>,
    #[serde(default, rename = "ratingDiff", deserialize_with = "deserialize_optional_metadata")]
    pub rating_diff: Option<i32>,
    // lila JsonView.ownerPreview's winnerColor: the result, for a board whose
    // stream Lichess refuses after the finish.
    #[serde(default, deserialize_with = "deserialize_board_winner")]
    pub winner: GameWinner,
}

// Confirmed against lichess-org/api's ChallengeJson.yaml / ChallengeUser.yaml.
// The rating, its provisional mark and the title are what Lichess shows
// beside a challenger's name (lila challenge JsonView); an unusable value
// drops only itself.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct ChallengeUser {
    pub id: String,
    pub name: String,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub title: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rating: Option<u32>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub provisional: Option<bool>,
}

// Keep the tag and optional details separate. A strict tagged enum would reject
// future or untagged payloads, and clock display strings omit the other modes.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct ChallengeTimeControl {
    #[serde(rename = "type")]
    pub kind: Option<String>,
    pub limit: Option<u32>,
    pub increment: Option<u32>,
    #[serde(rename = "daysPerTurn")]
    pub days_per_turn: Option<i64>,
}

// The list and detail endpoints expose the same terms. Duplicating the fields
// can drift, while using a whole incoming row requires a challenger on details.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct ChallengeTerms {
    #[serde(rename = "timeControl")]
    pub time_control: Option<ChallengeTimeControl>,
    pub variant: Option<Variant>,
    pub speed: Option<String>,
    // The starting position of a From Position challenge.
    #[serde(default, rename = "initialFen", deserialize_with = "deserialize_optional_metadata")]
    pub initial_fen: Option<String>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct IncomingChallenge {
    pub id: String,
    // Null from a challenger who is not signed in (lila Challenger.Anonymous:
    // challenge JsonView writes challengerUser, which lila's own UI types as
    // optional). Required, one such row failed the whole list.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub challenger: Option<ChallengeUser>,
    #[serde(flatten)]
    pub terms: ChallengeTerms,
    pub rated: Option<bool>,
    // A rematch offer's finished game. Lichess sends the offer only as an
    // account-stream challenge event; its id is the next game's.
    #[serde(default, rename = "rematchOf", deserialize_with = "deserialize_optional_metadata")]
    pub rematch_of: Option<String>,
    #[serde(default, rename = "destUser", deserialize_with = "deserialize_optional_metadata")]
    pub dest_user: Option<ChallengeUser>,
    // The challenger's choice ("white", "black", "random") and the side the
    // draw gave the challenger; the account plays the other (lila
    // ChallengeJoiner).
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub color: Option<String>,
    #[serde(default, rename = "finalColor", deserialize_with = "deserialize_optional_metadata")]
    pub final_color: Option<String>,
    // lila GameRule keys the challenger set (noAbort, noEarlyDraw, ...).
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rules: Option<Vec<String>>,
}

#[derive(Debug, Deserialize)]
pub struct ChallengeDetails {
    pub id: String,
    #[serde(flatten)]
    pub terms: ChallengeTerms,
}

// GET /api/challenge: {"in": [...], "out": [...]}, the challenges sent to the
// account and those it sent, each as lila's challenge JSON.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct ChallengeListResponse {
    // A row this app cannot read drops alone; failing the list would hide
    // every other invitation until that one expires (two weeks for an
    // unlimited one).
    #[serde(rename = "in", deserialize_with = "deserialize_readable_rows")]
    pub incoming: Vec<IncomingChallenge>,
    // What the account sent that Lichess still holds as Created (lila
    // ChallengeRepo.createdByChallengerId): a correspondence challenge for
    // two weeks. A real-time one whose sender left goes Offline and drops
    // out, though it stays acceptable for three hours; nor is a link from
    // /api/challenge/open here, as it names no challenger. Missing or
    // unreadable, it reads empty rather than hide the invitations beside it.
    #[serde(default, rename = "out", deserialize_with = "deserialize_any_readable_rows")]
    pub outgoing: Vec<IncomingChallenge>,
}

// A full challenge would reject partial events. A unit variant cannot remove the matching row.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct ChallengeEventRef {
    pub id: String,
    // challengeDeclined's human-readable reason (lichess-org/api
    // ChallengeDeclinedJson). An unusable value drops only the reason.
    #[serde(default, rename = "declineReason", deserialize_with = "deserialize_optional_metadata")]
    pub decline_reason: Option<String>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum EventStreamMessage {
    #[serde(rename = "gameStart")]
    // Boxed: the thumbnail fields made this variant far larger than the rest.
    GameStart { game: Box<EventGame> },
    #[serde(rename = "gameFinish")]
    GameFinish { game: GameFinishInfo },
    // Only a rematch offer needs the payload; a list read finds the rest. An
    // unusable payload still prompts that read.
    #[serde(rename = "challenge")]
    Challenge {
        #[serde(default, deserialize_with = "deserialize_optional_metadata")]
        challenge: Option<Box<IncomingChallenge>>,
    },
    #[serde(rename = "challengeCanceled")]
    ChallengeCanceled {
        #[serde(default, deserialize_with = "deserialize_optional_named_object")]
        challenge: Option<ChallengeEventRef>,
    },
    #[serde(rename = "challengeDeclined")]
    ChallengeDeclined {
        #[serde(default, deserialize_with = "deserialize_optional_named_object")]
        challenge: Option<ChallengeEventRef>,
    },
    #[serde(other)]
    Other,
}

// Confirmed against lichess-org/api's LightUser.yaml. `id` is the canonical
// lowercased username Lichess itself uses for identity comparisons -- used
// server-side to work out your_color for a history entry, rather than `name`
// (display-cased, only used for showing the opponent's name to the user).
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct LightUser {
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub id: Option<String>,
    #[serde(default, deserialize_with = "deserialize_archive_name")]
    pub name: Option<String>,
}

fn deserialize_archive_name<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    Ok(serde_json::Value::deserialize(deserializer)?.as_str()
        .map(str::trim).filter(|name| !name.is_empty()).map(str::to_owned))
}

// Missing counters stay unknown. Defaulting them to zero invents a result,
// and dropping the whole report loses independently valid measurements.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct PlayerAnalysisSummary {
    pub inaccuracy: Option<u32>,
    pub mistake: Option<u32>,
    pub blunder: Option<u32>,
    pub acpl: Option<u32>,
    pub accuracy: Option<u32>,
}

impl From<&PlayerAnalysisSummary> for crate::protocol::GameAnalysisSummary {
    fn from(summary: &PlayerAnalysisSummary) -> Self {
        Self {
            inaccuracies: summary.inaccuracy,
            mistakes: summary.mistake,
            blunders: summary.blunder,
            acpl: summary.acpl,
            accuracy: summary.accuracy,
        }
    }
}

fn deserialize_player_analysis<'de, D>(deserializer: D) -> Result<Option<PlayerAnalysisSummary>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let analysis = serde_json::Value::deserialize(deserializer)?;
    let number = |field| analysis.get(field).and_then(serde_json::Value::as_u64)
        .and_then(|value| u32::try_from(value).ok());
    let summary = PlayerAnalysisSummary {
        inaccuracy: number("inaccuracy"),
        mistake: number("mistake"),
        blunder: number("blunder"),
        acpl: number("acpl"),
        accuracy: number("accuracy").filter(|percent| *percent <= 100),
    };
    Ok((summary != PlayerAnalysisSummary::default()).then_some(summary))
}

// Confirmed against lichess-org/api's GamePlayerUser.yaml. `user` is absent for
// an AI opponent (only `aiLevel` is present then), matching Player's AI-opponent
// posture elsewhere in this file. `ratingDiff` is this side's own rating change
// from this one game (rated games only) -- was already in the real payload but
// unmodeled, so history_game_to_summary had no way to surface it. `analysis`
// arrives on this same object in both GET /api/games/user (history list) and
// GET /api/game/export/{id} (single-game export) responses, since both share
// this schema -- no extra request needed to get it for the history list.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct GamePlayerUser {
    #[serde(default, deserialize_with = "deserialize_optional_named_object")]
    pub user: Option<LightUser>,
    // Nested-only labels lose guests. Treating a stored name as a user ID
    // could attribute someone else's game to the signed-in player.
    #[serde(default, rename = "name", deserialize_with = "deserialize_archive_name")]
    pub stored_name: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rating: Option<u32>,
    #[serde(default, rename = "aiLevel", deserialize_with = "deserialize_optional_metadata")]
    pub ai_level: Option<u8>,
    #[serde(default, rename = "ratingDiff", deserialize_with = "deserialize_optional_metadata")]
    pub rating_diff: Option<i32>,
    // Lichess writes such a rating "1555?" in game lists and analysis.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub provisional: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_player_analysis")]
    pub analysis: Option<PlayerAnalysisSummary>,
}

#[cfg(any(feature = "transport", test))]
impl GamePlayerUser {
    #[cfg(feature = "transport")]
    pub(crate) fn archive_name(&self) -> Option<String> {
        self.archive_display_name().or_else(|| self.archive_id_label())
    }

    fn archive_display_name(&self) -> Option<String> {
        self.user.as_ref().and_then(|user| user.name.clone())
            .or_else(|| self.ai_level.map(|level| format!("Stockfish level {level}")))
            .or_else(|| self.stored_name.clone())
    }

    fn archive_id_label(&self) -> Option<String> {
        self.user.as_ref()?.id.as_deref().map(str::trim)
            .filter(|id| !id.is_empty()).map(str::to_owned)
    }
}

// Confirmed against lichess-org/api's GamePlayers.yaml.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct GamePlayers {
    #[serde(default, deserialize_with = "deserialize_archive_object_or_default")]
    pub white: GamePlayerUser,
    #[serde(default, deserialize_with = "deserialize_archive_object_or_default")]
    pub black: GamePlayerUser,
}

pub(crate) enum ParticipantPerspective {
    Known(Color),
    Unverified,
    Foreign,
}

impl ParticipantPerspective {
    pub(crate) fn from_ids(account_id: &str, white: Option<&str>, black: Option<&str>) -> Self {
        let white = white.filter(|id| !id.is_empty());
        let black = black.filter(|id| !id.is_empty());
        // An omitted user is weaker evidence than two different IDs. Assuming
        // Black invents a side, while omitting every unmatched game loses old rows.
        match (white == Some(account_id), black == Some(account_id)) {
            (true, false) => Self::Known(Color::White),
            (false, true) => Self::Known(Color::Black),
            (false, false) if white.is_some() && black.is_some() => Self::Foreign,
            _ => Self::Unverified,
        }
    }
}

#[cfg(any(feature = "transport", test))]
impl GamePlayers {
    fn user_id(&self, color: Color) -> Option<&str> {
        self.player(color).user.as_ref()?.id.as_deref().filter(|id| !id.is_empty())
    }

    pub(crate) fn perspective(&self, account_id: &str) -> ParticipantPerspective {
        ParticipantPerspective::from_ids(account_id, self.user_id(Color::White), self.user_id(Color::Black))
    }

    #[cfg(feature = "transport")]
    pub(crate) fn allows_history_side(&self, account_id: &str, side: Color) -> bool {
        match self.perspective(account_id) {
            ParticipantPerspective::Known(color) => color == side,
            ParticipantPerspective::Unverified => match self.user_id(side) {
                Some(id) => id == account_id,
                None => self.player(side).ai_level.is_none(),
            },
            ParticipantPerspective::Foreign => false,
        }
    }

    pub(crate) fn player(&self, color: Color) -> &GamePlayerUser {
        match color {
            Color::White => &self.white,
            Color::Black => &self.black,
        }
    }
}

// Confirmed against lichess-org/api's GameOpening.yaml -- only `name` is shown
// anywhere in this app, `eco`/`ply` aren't modeled.
#[derive(Debug, Clone, PartialEq)]
pub struct GameOpening {
    pub name: String,
}

fn deserialize_archive_opening<'de, D>(deserializer: D) -> Result<Option<GameOpening>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let opening = serde_json::Value::deserialize(deserializer)?;
    Ok(opening_name(&opening).map(|name| GameOpening { name: name.to_owned() }))
}

pub(crate) fn opening_name(opening: &serde_json::Value) -> Option<&str> {
    // Rejecting the response hides usable game data. Truncating the label
    // loses distinctions between named lines. Allow room beyond published names.
    const MAX_OPENING_NAME_BYTES: usize = 256;
    opening.get("name").and_then(serde_json::Value::as_str).map(str::trim)
        .filter(|name| !name.is_empty() && name.len() <= MAX_OPENING_NAME_BYTES)
}

// Keep the exported speed key open to new values. A closed enum needs a
// release per speed, and deriving it from the clock can disagree with Lichess.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct GameHistoryFilters {
    pub rated: Option<bool>,
    pub speed: Option<String>,
    pub color: Option<String>,
}

// One row of GET /api/games/user/{username}'s NDJSON response (Accept:
// application/x-ndjson -- without that header this endpoint returns PGN text
// instead, see lichess::client::get_game_history). Confirmed against
// lichess-org/api's GameJson.yaml; only the fields this app's history list
// actually shows are modeled. `winner`/`opening` are genuinely optional per
// the schema (winner absent on a draw; opening absent for some variants).
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct HistoryGame {
    // Rejecting the object loses valid neighbors; a placeholder ID can merge unrelated games.
    #[serde(default, deserialize_with = "deserialize_history_game_id")]
    pub id: Option<String>,
    // Defaulting to false invents Casual. Strict bool parsing rejects the page
    // when an otherwise usable row has malformed metadata.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rated: Option<bool>,
    // These hints can be unavailable on a usable row. Strict decoding loses
    // the page, while guessing defaults can enable Review for the wrong rules.
    #[serde(default, deserialize_with = "deserialize_optional_archive_key")]
    pub variant: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_archive_key")]
    pub speed: Option<String>,
    #[serde(default, deserialize_with = "deserialize_archive_status")]
    pub status: ArchiveStatus,
    #[serde(default, rename = "createdAt", deserialize_with = "deserialize_archive_date")]
    pub created_at: Option<i64>,
    // What a filtered history read is ordered and cut by (see get_game_history_page).
    #[serde(default, rename = "lastMoveAt", deserialize_with = "deserialize_archive_date")]
    pub last_move_at: Option<i64>,
    // Empty seats carry no identity evidence. Rejecting a missing seat loses
    // the page, while inferring a seat can attribute a game to the wrong account.
    #[serde(default, deserialize_with = "deserialize_archive_object_or_default")]
    pub players: GamePlayers,
    #[serde(default, deserialize_with = "deserialize_archive_winner")]
    pub winner: GameWinner,
    #[serde(default, deserialize_with = "deserialize_archive_opening")]
    pub opening: Option<GameOpening>,
    // Real-time terms for a "Blitz 3+2" label. Speed alone groups many clocks,
    // and deriving terms from the speed would invent them.
    #[serde(default, deserialize_with = "deserialize_optional_named_object")]
    pub clock: Option<ArchiveClock>,
    // Correspondence terms. Unlimited games carry neither field.
    #[serde(default, rename = "daysPerTurn", deserialize_with = "deserialize_archive_days_per_turn")]
    pub days_per_turn: Option<u32>,
    // The final position (GameApiV2's lastFen flag): History asks for no moves.
    #[serde(default, rename = "lastFen", deserialize_with = "deserialize_optional_metadata")]
    pub last_fen: Option<String>,
    // The moves, in SAN, and a set position's start: a drawn game's
    // repetition shows only in them. Never sent on.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub moves: Option<String>,
    #[serde(default, rename = "initialFen", deserialize_with = "deserialize_optional_metadata")]
    pub initial_fen: Option<String>,
}

// Export clocks are whole seconds, unlike the Board stream's milliseconds
// (lichess-org/api GameJson.yaml `clock.initial`/`clock.increment`). Both
// terms are required: a partial clock would show half a time control.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
pub struct ArchiveClock {
    pub initial: u32,
    pub increment: u32,
}

fn deserialize_archive_days_per_turn<'de, D>(deserializer: D) -> Result<Option<u32>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // Zero days is no correspondence term. Keeping it would label "0 days".
    Ok(deserialize_optional_metadata::<_, u32>(deserializer)?.filter(|days| *days > 0))
}

fn deserialize_history_game_id<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    Ok(deserialize_optional_metadata::<_, String>(deserializer)?
        .filter(|id| PgnGameId::is_valid(id)))
}

fn deserialize_archive_date<'de, D>(deserializer: D) -> Result<Option<i64>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // JavaScript Date's limits also keep the exclusive cutoff (date + 1) exact.
    // Clamping invents a date; a string cursor alone still leaves an invalid label.
    const MAX_DATE_MS: i64 = 8_640_000_000_000_000;
    Ok(deserialize_optional_metadata(deserializer)?
        .filter(|date| (-MAX_DATE_MS..=MAX_DATE_MS).contains(date)))
}

#[cfg(any(feature = "transport", test))]
impl HistoryGame {
    pub(crate) fn history_outcome(&self, player_color: Option<Color>) -> (String, String) {
        let (result, termination) = self.archive_outcome(player_color);
        // A draw's repetition shows only in the moves: replay them, as the live
        // board does, for a draw the final position names no other cause of.
        if let (ArchiveStatus::Name(status), Some(moves), false) = (&self.status, &self.moves, termination.is_empty()) {
            let sans = moves.split_whitespace().collect::<Vec<_>>();
            let replay = (status == "draw").then(|| {
                crate::game::replay::replay_export(self.variant.as_deref(), self.initial_fen.as_deref(), &sans).ok()
            }).flatten();
            if let Some(reason) = replay.as_ref()
                .and_then(|replay| crate::game::rules::starting_position(replay.fens.last()?).ok().map(|end| (replay, end)))
                .and_then(|(replay, end)| crate::game::outcome::final_position_reason(status, self.winner, &end, &replay.fens, false))
            {
                return (result, reason);
            }
        }
        // What only the final position tells, as on the live board: who flagged
        // or left in a drawn ending, and a draw's insufficient material or
        // fifty moves (lila GameUi.gameEndStatus).
        if let (ArchiveStatus::Name(status), Some(fen), false) = (&self.status, &self.last_fen, termination.is_empty()) {
            let chess_rules = matches!(self.variant.as_deref(), None | Some("standard" | "fromPosition" | "chess960"));
            if let Some(reason) = crate::game::rules::starting_position(fen).ok().filter(|_| chess_rules)
                .and_then(|position| crate::game::outcome::final_position_reason(status, self.winner, &position, &[], false))
            {
                return (result, reason);
            }
        }
        // A variant's own ending is named after it, as lila's GameUi.gameEndStatus does.
        let ended_by_variant = matches!(&self.status, ArchiveStatus::Name(status) if status == "variantEnd");
        match self.variant.as_deref().filter(|_| ended_by_variant && !termination.is_empty()) {
            Some("kingOfTheHill") => (result, "King in the center".into()),
            Some("threeCheck") => (result, "Three checks".into()),
            Some("racingKings") => (result, "Race finished".into()),
            _ => (result, termination),
        }
    }

    fn archive_outcome(&self, player_color: Option<Color>) -> (String, String) {
        let status = match &self.status {
            ArchiveStatus::Name(status) => status.as_str(),
            ArchiveStatus::Missing => "unknown",
            ArchiveStatus::Invalid => return ("unknown".into(), String::new()),
        };
        match project_archive_outcome(status, self.winner, player_color) {
            ArchiveOutcome::Verified(outcome) => (outcome.result.unwrap_or(status).into(), outcome.termination),
            ArchiveOutcome::Unclassified => {
                // Older History games can carry a usable winner without a status.
                let winner = match self.winner {
                    GameWinner::Color(color) => Some(color),
                    _ => None,
                };
                let mut outcome = crate::game::outcome::outcome(status, self.winner);
                if let Some(winner) = winner {
                    outcome.result = winner_result(winner, player_color).into();
                }
                (outcome.result, outcome.reason)
            }
            ArchiveOutcome::Contradictory => ("unknown".into(), String::new()),
            ArchiveOutcome::InvalidWinner => {
                let termination = match project_archive_outcome(status, GameWinner::Missing, player_color) {
                    ArchiveOutcome::Verified(outcome) if outcome.result.is_none() => outcome.termination,
                    _ => String::new(),
                };
                ("unknown".into(), termination)
            }
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct GameMoveAnalysis {
    pub score: Option<ArchivedScore>,
    pub judgment: Option<MoveJudgment>,
    // Lichess's best move from the position before this ply, as an ordinary
    // from-to UCI move. Only its shape is checked here; Review checks it is
    // legal there before drawing it (`game::replay::review_best_move`).
    pub best: Option<UciMove>,
    // Lichess's suggested line from there, in SAN, starting with `best`.
    // Bounded here; Review replays it before showing it.
    pub variation: Option<String>,
}

// Independent fields admit conflicting scores. Picking a preferred field
// would assign an evaluation without knowing which one Lichess intended.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ArchivedScore {
    Centipawns(i32),
    Mate(i32),
}

#[derive(Debug, Clone, PartialEq)]
pub struct MoveJudgment {
    pub name: String,
    pub comment: Option<String>,
}

// Generated captions are short. Truncating can change the advice, while
// accepting arbitrary lengths can overwhelm the move sheet and its reply.
const MAX_JUDGMENT_COMMENT_BYTES: usize = 512;
// Lichess's variations run to about 20 SAN moves; one far longer is not one.
const MAX_VARIATION_BYTES: usize = 1024;

// GET /game/export/{id} (Accept: application/json) response -- confirmed
// against lichess-org/api's games-exportOneGame.json.yaml example and
// game-export-gameId.yaml's own query params. That endpoint returns dozens of
// fields (players, opening, clock, division, ...); only the ones game review
// actually uses are modeled: `moves` to replay (see
// game::replay::replay_export, confirmed space-separated SAN e.g. "d4 d5 c4
// c6 Nc3 ...", not UCI, unlike the live board stream's GameState.moves),
// `clocks` (remaining time in centiseconds after each ply) and `analysis`
// (per-ply eval/judgment). lila turns `clocks`/`evals`/`opening` on by
// default only for a signed-in request (PgnDump.requestPgnFlags), so
// export_game asks for them outright; each is present whenever Lichess has
// that data for this game.
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct GameExport {
    // The JSON contract requires an ID. An optional ID leaves the replay
    // unverified, and copying the request ID cannot detect a mismatched reply.
    pub id: String,
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub rated: Option<bool>,
    #[serde(default, deserialize_with = "deserialize_export_text")]
    pub variant: ExportText,
    #[serde(default, deserialize_with = "deserialize_optional_archive_key")]
    pub speed: Option<String>,
    #[serde(default, deserialize_with = "deserialize_archive_opening")]
    pub opening: Option<GameOpening>,
    #[serde(default, rename = "createdAt", deserialize_with = "deserialize_archive_date")]
    pub created_at: Option<i64>,
    #[serde(default, deserialize_with = "deserialize_optional_named_object")]
    players: Option<GamePlayers>,
    #[serde(default, deserialize_with = "deserialize_archive_status")]
    status: ArchiveStatus,
    #[serde(default, deserialize_with = "deserialize_archive_winner")]
    winner: GameWinner,
    #[serde(default, rename = "initialFen", deserialize_with = "deserialize_nullable_export_text")]
    pub initial_fen: ExportText,
    // Defaulting to empty invents a replay, while rejecting the export loses scoped PGN recovery.
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub moves: Option<String>,
    #[serde(default, deserialize_with = "deserialize_export_clocks")]
    pub clocks: Vec<Option<u32>>,
    #[serde(default, deserialize_with = "deserialize_export_analysis")]
    pub analysis: Vec<GameMoveAnalysis>,
    // How the game was paired (lila GameApiV2: "lobby", "pool", "friend"...).
    #[serde(default, deserialize_with = "deserialize_optional_metadata")]
    pub source: Option<String>,
}

// Malformed replay data still allows a scoped PGN export. Strict JSON rejection
// loses that action, while defaulting can replay the wrong starting position.
#[derive(Debug, Clone, Default, PartialEq)]
pub enum ExportText {
    #[default]
    Missing,
    Value(String),
    Invalid,
}

impl From<TextValue> for ExportText {
    fn from(text: TextValue) -> Self {
        match text {
            TextValue::Name(value) if !value.trim().is_empty() => Self::Value(value),
            _ => Self::Invalid,
        }
    }
}

fn deserialize_export_text<'de, D>(deserializer: D) -> Result<ExportText, D::Error>
where
    D: serde::Deserializer<'de>,
{
    TextValue::deserialize(deserializer).map(ExportText::from)
}

fn deserialize_nullable_export_text<'de, D>(deserializer: D) -> Result<ExportText, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // A legacy export can use null for an absent FEN.
    Ok(Option::<TextValue>::deserialize(deserializer)?.map(ExportText::from).unwrap_or_default())
}

#[cfg(any(feature = "transport", test))]
impl GameExport {
    fn participant_ids(&self) -> (Option<&str>, Option<&str>) {
        self.players.as_ref().map_or((None, None), |players| {
            (players.user_id(Color::White), players.user_id(Color::Black))
        })
    }

    pub(crate) fn participant_color(&self, account_id: &str) -> Option<Color> {
        match self.players.as_ref()?.perspective(account_id) {
            ParticipantPerspective::Known(color) => Some(color),
            _ => None,
        }
    }

    pub(crate) fn rating_diff(&self, account_id: &str) -> Option<i32> {
        if self.rated == Some(false) || self.status.is_aborted() {
            return None;
        }
        self.players.as_ref()?.player(self.participant_color(account_id)?).rating_diff
    }

    pub(crate) fn review_opponent(&self, account_id: &str) -> Option<crate::protocol::ReviewOpponent> {
        let opponent = self.players.as_ref()?.player(self.participant_color(account_id)?.other());
        let display_name = opponent.archive_display_name();
        let name_is_fallback = display_name.is_none();
        let name = display_name.or_else(|| opponent.archive_id_label());
        let name_is_fallback = name_is_fallback && name.is_some();
        (name.is_some() || opponent.rating.is_some())
            .then_some(crate::protocol::ReviewOpponent {
                name, rating: opponent.rating, name_is_fallback,
                provisional: opponent.rating.is_some() && opponent.provisional == Some(true),
            })
    }

    pub(crate) fn review_analysis(&self, account_id: &str) -> Option<crate::protocol::GameAnalysisSummary> {
        self.players.as_ref()?.player(self.participant_color(account_id)?)
            .analysis.as_ref().map(Into::into)
    }

    // The other seat's summary, once the account's own seat is known.
    pub(crate) fn review_opponent_analysis(&self, account_id: &str) -> Option<crate::protocol::GameAnalysisSummary> {
        self.players.as_ref()?.player(!self.participant_color(account_id)?)
            .analysis.as_ref().map(Into::into)
    }

    pub(crate) fn is_in_progress(&self) -> bool {
        matches!(&self.status, ArchiveStatus::Name(status) if matches!(status.as_str(), "created" | "started"))
    }

    /// The archive names a draw but not its cause; the replayed final position
    /// does (lila Game.drawReason). An agreement leaves no trace in the export,
    /// so a bare draw yields to a reason the live Board already showed.
    pub(crate) fn name_final_position_reason(&self, outcome: &mut crate::protocol::ReviewOutcome, fens: &[String]) {
        let ArchiveStatus::Name(status) = &self.status else { return };
        let Some(position) = fens.last().and_then(|fen| crate::game::rules::starting_position(fen).ok()) else {
            return;
        };
        match crate::game::outcome::final_position_reason(status, self.winner, &position, fens, false) {
            Some(reason) => outcome.termination = reason,
            None if status == "draw" => outcome.termination_unspecified = true,
            None => {}
        }
    }

    pub(crate) fn review_outcome(&self, account_id: &str) -> Option<crate::protocol::ReviewOutcome> {
        use crate::protocol::UnidentifiedSides;

        let ArchiveStatus::Name(status) = &self.status else { return None; };
        let (white, black) = self.participant_ids();
        let perspective = ParticipantPerspective::from_ids(account_id, white, black);
        let color = match perspective {
            ParticipantPerspective::Known(color) => Some(color),
            _ => None,
        };
        let ArchiveOutcome::Verified(mut outcome) = project_archive_outcome(status, self.winner, color)
            else { return None; };
        if matches!(outcome.result, Some("white" | "black")) && matches!(perspective, ParticipantPerspective::Unverified) {
            outcome.unidentified_sides = match (white, black) {
                (None, None) => Some(UnidentifiedSides::Both),
                (None, Some(_)) => Some(UnidentifiedSides::White),
                (Some(_), None) => Some(UnidentifiedSides::Black),
                (Some(_), Some(_)) => None,
            };
        }
        Some(outcome)
    }
}

// Unclassified data supports legacy History rows. Treating it as contradictory
// loses valid old results, while treating contradictions as absent can invent one.
#[cfg(any(feature = "transport", test))]
enum ArchiveOutcome {
    Verified(crate::protocol::ReviewOutcome),
    Unclassified,
    Contradictory,
    InvalidWinner,
}

#[cfg(any(feature = "transport", test))]
fn project_archive_outcome(status: &str, winner: GameWinner, player_color: Option<Color>) -> ArchiveOutcome {
    let color = match winner {
        GameWinner::Missing => None,
        GameWinner::Color(color) => Some(color),
        GameWinner::Invalid => return ArchiveOutcome::InvalidWinner,
    };
    match status {
        "mate" | "resign" | "timeout" | "outoftime" | "cheat" | "noStart" | "variantEnd" | "unknownFinish" => {}
        "aborted" | "draw" | "stalemate" | "insufficientMaterialClaim" => {
            if color.is_some() {
                return ArchiveOutcome::Contradictory;
            }
        }
        "created" | "started" if color.is_some() => return ArchiveOutcome::Contradictory,
        _ => return ArchiveOutcome::Unclassified,
    }
    let settled = crate::game::outcome::outcome(status, winner);
    let result = color.map(|winner| winner_result(winner, player_color))
        .or(match settled.result.as_str() {
            "draw" => Some("draw"),
            "aborted" => Some("aborted"),
            _ => None,
        });
    let draw_compatible = result.is_none().then_some(matches!(status, "unknownFinish" | "variantEnd"));
    ArchiveOutcome::Verified(crate::protocol::ReviewOutcome {
        result, termination: settled.reason, termination_unspecified: status == "unknownFinish",
        draw_compatible, unidentified_sides: None,
    })
}

#[cfg(any(feature = "transport", test))]
fn winner_result(winner: Color, player_color: Option<Color>) -> &'static str {
    match player_color {
        Some(ours) if winner == ours => "win",
        Some(_) => "loss",
        None => winner.fold_wb("white", "black"),
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub enum ArchiveStatus {
    #[default]
    Missing,
    Name(String),
    Invalid,
}

#[cfg(any(feature = "transport", test))]
impl ArchiveStatus {
    pub(crate) fn is_aborted(&self) -> bool {
        matches!(self, Self::Name(name) if name == "aborted")
    }
}

#[derive(Deserialize)]
#[serde(untagged)]
enum TextValue {
    Name(String),
    Other(serde::de::IgnoredAny),
}

fn deserialize_archive_status<'de, D>(deserializer: D) -> Result<ArchiveStatus, D::Error>
where
    D: serde::Deserializer<'de>,
{
    Ok(match Option::<TextValue>::deserialize(deserializer)? {
        Some(TextValue::Name(name)) => ArchiveStatus::Name(name),
        Some(TextValue::Other(_)) => ArchiveStatus::Invalid,
        None => ArchiveStatus::Missing,
    })
}

fn deserialize_archive_winner<'de, D>(deserializer: D) -> Result<GameWinner, D::Error>
where
    D: serde::Deserializer<'de>,
{
    TextValue::deserialize(deserializer).map(GameWinner::from)
}

fn deserialize_board_winner<'de, D>(deserializer: D) -> Result<GameWinner, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // Older Board messages use null where archive messages omit the field.
    Ok(Option::<TextValue>::deserialize(deserializer)?.map(GameWinner::from).unwrap_or_default())
}

impl From<TextValue> for GameWinner {
    fn from(value: TextValue) -> Self {
        match value {
            TextValue::Name(name) if name == "white" => Self::Color(Color::White),
            TextValue::Name(name) if name == "black" => Self::Color(Color::Black),
            _ => Self::Invalid,
        }
    }
}

fn deserialize_readable_rows<'de, D, T>(deserializer: D) -> Result<Vec<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::de::DeserializeOwned,
{
    let rows = Vec::<serde_json::Value>::deserialize(deserializer)?;
    Ok(rows.into_iter().filter_map(|row| serde_json::from_value(row).ok()).collect())
}

// As deserialize_readable_rows, with anything but a list read as none.
fn deserialize_any_readable_rows<'de, D, T>(deserializer: D) -> Result<Vec<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::de::DeserializeOwned,
{
    Ok(match serde_json::Value::deserialize(deserializer)? {
        serde_json::Value::Array(rows) => rows.into_iter().filter_map(|row| serde_json::from_value(row).ok()).collect(),
        _ => Vec::new(),
    })
}

fn deserialize_optional_metadata<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Metadata<T> {
        Valid(T),
        Unusable(serde::de::IgnoredAny),
    }
    Ok(match Metadata::deserialize(deserializer)? {
        Metadata::Valid(value) => Some(value),
        Metadata::Unusable(_) => None,
    })
}

fn deserialize_elapsed_millis<'de, D: serde::Deserializer<'de>>(deserializer: D) -> Result<u64, D::Error> {
    Ok(u64::try_from(i64::deserialize(deserializer)?).unwrap_or(0))
}

fn deserialize_optional_named_object<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    use serde::de::{MapAccess, Visitor, value::MapAccessDeserializer};
    use std::{fmt, marker::PhantomData};

    // Direct struct decoding permits positional identities; a JSON value map can collapse duplicate names.
    struct NamedObject<T>(T);
    struct NamedObjectVisitor<T>(PhantomData<T>);

    impl<'de, T: Deserialize<'de>> Visitor<'de> for NamedObjectVisitor<T> {
        type Value = NamedObject<T>;

        fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
            formatter.write_str("a JSON object")
        }

        fn visit_map<A: MapAccess<'de>>(self, map: A) -> Result<Self::Value, A::Error> {
            T::deserialize(MapAccessDeserializer::new(map)).map(NamedObject)
        }
    }

    impl<'de, T: Deserialize<'de>> Deserialize<'de> for NamedObject<T> {
        fn deserialize<R: serde::Deserializer<'de>>(reader: R) -> Result<Self, R::Error> {
            reader.deserialize_map(NamedObjectVisitor(PhantomData))
        }
    }

    Ok(deserialize_optional_metadata::<_, NamedObject<T>>(deserializer)?.map(|object| object.0))
}

fn deserialize_optional_archive_key<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let key: Option<String> = deserialize_optional_metadata(deserializer)?;
    Ok(key.filter(|key| !key.trim().is_empty()))
}

fn deserialize_archive_object_or_default<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::de::DeserializeOwned + Default,
{
    deserialize_optional_named_object(deserializer).map(Option::unwrap_or_default)
}

fn deserialize_export_clocks<'de, D>(deserializer: D) -> Result<Vec<Option<u32>>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // An absent clock leaves its ply slot intact. Dropping the slot shifts
    // later clocks onto the wrong moves, while using zero invents a time forfeit.
    let serde_json::Value::Array(clocks) = serde_json::Value::deserialize(deserializer)? else {
        return Ok(Vec::new());
    };
    Ok(clocks.into_iter()
        .map(|clock| clock.as_u64().and_then(|centis| u32::try_from(centis).ok()))
        .collect())
}

fn deserialize_export_analysis<'de, D>(deserializer: D) -> Result<Vec<GameMoveAnalysis>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    // Keep empty ply slots. Filtering rows shifts annotations, and strict
    // row parsing can discard otherwise usable annotations and the replay.
    let serde_json::Value::Array(analysis) = serde_json::Value::deserialize(deserializer)? else {
        return Ok(Vec::new());
    };
    Ok(analysis.iter().map(|entry| {
        let integer = |key| entry.get(key).and_then(serde_json::Value::as_i64)
            .and_then(|value| i32::try_from(value).ok());
        let score = match (integer("eval"), integer("mate")) {
            (Some(cp), None) => Some(ArchivedScore::Centipawns(cp)),
            (None, Some(mate)) => Some(ArchivedScore::Mate(mate)),
            _ => None,
        };
        let judgment = entry.get("judgment").and_then(|judgment| {
            let name = judgment.get("name")?.as_str()?;
            if !matches!(name, "Inaccuracy" | "Mistake" | "Blunder") {
                return None;
            }
            let comment = judgment.get("comment").and_then(serde_json::Value::as_str)
                .filter(|comment| comment.len() <= MAX_JUDGMENT_COMMENT_BYTES && !comment.trim().is_empty())
                .map(str::to_owned);
            Some(MoveJudgment { name: name.into(), comment })
        });
        // A drop or null move has no board arrow, so only a from-to move is kept.
        let best = entry.get("best").and_then(serde_json::Value::as_str)
            .and_then(|uci| uci.parse::<UciMove>().ok())
            .filter(|uci| matches!(uci, UciMove::Normal { .. }));
        let variation = entry.get("variation").and_then(serde_json::Value::as_str)
            .filter(|variation| variation.len() <= MAX_VARIATION_BYTES && !variation.trim().is_empty())
            .map(str::to_owned);
        GameMoveAnalysis { score, judgment, best, variation }
    }).collect())
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct CloudEvaluation {
    pub depth: u32,
    pub fen: String,
    pub knodes: u64,
    pub pvs: Vec<CloudEvaluationPv>,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct CloudEvaluationPv {
    pub cp: Option<i32>,
    pub mate: Option<i32>,
    pub moves: String,
}

// Confirmed against lichess-org/api's ChallengeOpenJson.yaml -- only the fields
// needed to show/share the created link are modeled (variant/perf/timeControl
// etc. aren't shown anywhere in this app).
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct ChallengeOpenJson {
    pub id: String,
    pub url: String,
    #[serde(rename = "urlWhite")]
    pub url_white: String,
    #[serde(rename = "urlBlack")]
    pub url_black: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_expiration_lichess_dates_ahead_or_garbles_costs_only_the_deadline() {
        let full = |expiration: &str| format!(
            r#"{{"type":"gameFull","id":"abcd1234","variant":{{"key":"standard","name":"Standard"}},"speed":"rapid","rated":false,"initialFen":"startpos","clock":{{"initial":600000,"increment":0}},"white":{{"id":"myid"}},"black":{{"id":"oppid"}},"state":{{"type":"gameState","moves":"","wtime":600000,"btime":600000,"winc":0,"binc":0,"status":"started","expiration":{expiration}}}}}"#
        );
        let expiration_of = |expiration: &str| match crate::lichess::stream::parse_ndjson_line::<GameStreamMessage>(&full(expiration)) {
            Some(GameStreamMessage::Full(full)) => full.state.expiration,
            other => panic!("the snapshot was dropped for {expiration}: {other:?}"),
        };
        // lila's clock stepped back between the move and the frame.
        assert_eq!(expiration_of(r#"{"idleMillis":-12,"millisToMove":30000}"#),
            Some(GameExpiration { idle_millis: 0, millis_to_move: 30000 }));
        assert_eq!(expiration_of(r#"{"idleMillis":7,"millisToMove":30000}"#),
            Some(GameExpiration { idle_millis: 7, millis_to_move: 30000 }));
        assert_eq!(expiration_of(r#"{"idleMillis":7,"millisToMove":-1}"#), None);
        assert_eq!(expiration_of(r#""soon""#), None);
        assert_eq!(expiration_of("null"), None);
        let state = r#"{"type":"gameState","moves":"e2e4","wtime":598000,"btime":600000,"winc":0,"binc":0,"status":"started","expiration":{"idleMillis":-3,"millisToMove":30000}}"#;
        assert!(matches!(crate::lichess::stream::parse_ndjson_line::<GameStreamMessage>(state),
            Some(GameStreamMessage::State(GameState { expiration: Some(GameExpiration { idle_millis: 0, .. }), .. }))));
    }

    #[test]
    fn parses_game_full_then_game_state() {
        let full_json = r#"{"type":"gameFull","id":"abcd1234","variant":{"key":"standard","name":"Standard"},"speed":"rapid","rated":false,"initialFen":"startpos","clock":{"initial":600000,"increment":0},"white":{"id":"myid"},"black":{"id":"oppid"},"state":{"type":"gameState","moves":"","wtime":600000,"btime":600000,"winc":0,"binc":0,"status":"started","winner":null}}"#;
        let msg: GameStreamMessage = serde_json::from_str(full_json).unwrap();
        match msg {
            GameStreamMessage::Full(full) => {
                assert_eq!(full.id, "abcd1234");
                assert_eq!(full.state.status, "started");
                assert_eq!(full.state.winner, GameWinner::Missing);
            }
            _ => panic!("expected Full variant"),
        }

        let state_json = r#"{"type":"gameState","moves":"e2e4","wtime":598000,"btime":600000,"winc":0,"binc":0,"status":"started","winner":null}"#;
        let msg: GameStreamMessage = serde_json::from_str(state_json).unwrap();
        match msg {
            GameStreamMessage::State(state) => assert_eq!(state.moves, "e2e4"),
            _ => panic!("expected State variant"),
        }
    }

    #[test]
    fn board_state_keeps_terminal_moves_and_distinguishes_winner_shapes() {
        use serde_json::json;

        for (value, expected) in [
            (None, GameWinner::Missing),
            (Some(json!(null)), GameWinner::Missing),
            (Some(json!("white")), GameWinner::Color(Color::White)),
            (Some(json!("black")), GameWinner::Color(Color::Black)),
            (Some(json!({"color": "white"})), GameWinner::Invalid),
            (Some(json!(["black"])), GameWinner::Invalid),
            (Some(json!("aborted")), GameWinner::Invalid),
            (Some(json!(false)), GameWinner::Invalid),
            (Some(json!(1)), GameWinner::Invalid),
        ] {
            let mut payload = json!({"type":"gameState","moves":"e2e4 e7e5",
                "wtime":0,"btime":598000,"winc":0,"binc":0,"status":"outoftime"});
            if let Some(value) = value {
                payload["winner"] = value;
            }
            let GameStreamMessage::State(state) = serde_json::from_value(payload).unwrap() else {
                panic!("expected Board state");
            };
            assert_eq!(state.winner, expected);
            assert!(state.is_terminal());
            assert_eq!(state.moves, "e2e4 e7e5");
            assert_eq!(state.wtime, 0);
        }
    }

    #[test]
    fn parses_game_start_event() {
        let json = r#"{"type":"gameStart","game":{"id":"abcd1234","gameId":"abcd1234","source":"friend","speed":"correspondence","rated":false,"color":"white","variant":{"key":"standard","name":"Standard"},"compat":{"board":true,"bot":false},"status":{"id":20,"name":"started"},"isMyTurn":true,"secondsLeft":7200}}"#;
        let msg: EventStreamMessage = serde_json::from_str(json).unwrap();
        assert_eq!(msg, EventStreamMessage::GameStart {
            game: Box::new(EventGame {
                id: "abcd1234".into(),
                source: Some("friend".into()),
                speed: Some("correspondence".into()),
                rated: Some(false),
                color: Some("white".into()),
                variant: Some(Variant { key: "standard".into(), name: "Standard".into() }),
                opponent: None,
                compat: Some(GameCompatibility { board: Some(true) }),
                status: Some(EventGameStatus { name: "started".into() }),
                is_my_turn: Some(true),
                seconds_left: Some(7200),
                fen: None,
                last_move: None,
                has_moved: None,
                tournament_id: None,
                swiss_id: None,
            }),
        });
    }

    #[test]
    fn a_game_start_names_the_event_that_paired_it() {
        let event = |game: &str| match serde_json::from_str(&format!(r#"{{"type":"gameStart","game":{game}}}"#)).unwrap() {
            EventStreamMessage::GameStart { game } => game.paired_event(),
            other => panic!("{other:?}"),
        };
        assert_eq!(event(r#"{"id":"a","source":"arena","tournamentId":"t1"}"#), Some(PairedEvent::Arena));
        assert_eq!(event(r#"{"id":"a","source":"swiss","swissId":"s1"}"#), Some(PairedEvent::Swiss));
        assert_eq!(event(r#"{"id":"a","source":"simul"}"#), Some(PairedEvent::Simul));
        // The event's ID alone still names it, and an unusable one does not.
        assert_eq!(event(r#"{"id":"a","tournamentId":"t1"}"#), Some(PairedEvent::Arena));
        assert_eq!(event(r#"{"id":"a","swissId":"s1"}"#), Some(PairedEvent::Swiss));
        assert_eq!(event(r#"{"id":"a","source":"lobby","tournamentId":"","swissId":7}"#), None);
        assert_eq!(event(r#"{"id":"a","source":"friend"}"#), None);
    }

    #[test]
    fn parses_game_finish_event_with_rating_diff_ignoring_extra_fields() {
        // Real payload has dozens more fields (fen/opponent/status/clock/...) --
        // confirmed against lichess-org/api's stream-gameFinish.json.yaml example.
        let json = r#"{"type":"gameFinish","game":{"fullId":"0FgNPGRzhDaW","gameId":"0FgNPGRz","id":"0FgNPGRz","rated":true,"winner":"black","rating":724,"ratingDiff":-9}}"#;
        let msg: EventStreamMessage = serde_json::from_str(json).unwrap();
        assert_eq!(
            msg,
            EventStreamMessage::GameFinish { game: GameFinishInfo {
                id: "0FgNPGRz".into(), rated: Some(true), status: None, rating_diff: Some(-9),
                winner: GameWinner::Color(Color::Black),
            } }
        );
    }

    #[test]
    fn game_finish_event_defaults_rating_diff_to_none_for_a_casual_game() {
        let json = r#"{"type":"gameFinish","game":{"id":"abcd1234","rated":false}}"#;
        let msg: EventStreamMessage = serde_json::from_str(json).unwrap();
        assert_eq!(
            msg,
            EventStreamMessage::GameFinish { game: GameFinishInfo {
                id: "abcd1234".into(), rated: Some(false), status: None, rating_diff: None,
                winner: GameWinner::Missing,
            } }
        );
    }

    #[test]
    fn game_finish_keeps_its_identity_when_optional_rating_metadata_is_unusable() {
        for (body, rated, rating_diff, winner) in [
            (r#"{"id":"abcd1234","rated":false,"ratingDiff":[]}"#, Some(false), None, GameWinner::Missing),
            (r#"{"id":"abcd1234","rated":"false","ratingDiff":0,"winner":null}"#, None, Some(0), GameWinner::Missing),
            (r#"{"id":"abcd1234","ratingDiff":-3,"winner":7}"#, None, Some(-3), GameWinner::Invalid),
        ] {
            let game: GameFinishInfo = serde_json::from_str(body).unwrap();
            assert_eq!(game, GameFinishInfo { id: "abcd1234".into(), rated, status: None, rating_diff, winner });
        }
    }

    #[test]
    fn game_finish_status_requires_a_named_object() {
        for (status, expected) in [
            (r#"{"id":25,"name":"aborted"}"#, Some("aborted")),
            (r#"{"id":31,"name":"resign"}"#, Some("resign")),
            (r#"{"id":25}"#, None),
            (r#"{"name":"aborted","name":"resign"}"#, None),
            (r#"["aborted"]"#, None),
            (r#""aborted""#, None),
        ] {
            let game: GameFinishInfo = serde_json::from_str(&format!(
                r#"{{"id":"abcd1234","status":{status},"ratingDiff":0}}"#
            )).unwrap();
            assert_eq!(game.status.as_ref().map(|status| status.name.as_str()), expected);
            assert_eq!(game.rating_diff, Some(0));
        }
    }

    #[test]
    fn parses_challenge_lifecycle_events_ignoring_extra_fields() {
        let json = r#"{"type":"challenge","challenge":{"id":"H9fIRZUk","challenger":{"id":"bot1","name":"Bot1"}}}"#;
        let EventStreamMessage::Challenge { challenge: Some(challenge) } = serde_json::from_str::<EventStreamMessage>(json).unwrap() else {
            panic!("a challenge event keeps its challenge");
        };
        assert_eq!((challenge.id.as_str(), challenge.rematch_of.as_deref()), ("H9fIRZUk", None));
        // Without a challenger it is one who is not signed in, as Lichess sends it.
        let json = r#"{"type":"challenge","challenge":{"id":"H9fIRZUk","challenger":null}}"#;
        let EventStreamMessage::Challenge { challenge: Some(anonymous) } = serde_json::from_str::<EventStreamMessage>(json).unwrap() else {
            panic!("an anonymous challenge keeps its challenge");
        };
        assert_eq!((anonymous.id.as_str(), anonymous.challenger.as_ref()), ("H9fIRZUk", None));
        // An unusable payload still reads as a challenge event, which prompts a list read.
        for payload in [r#"{"challenger":{"id":"bot1","name":"Bot1"}}"#, "42", "null"] {
            let json = format!(r#"{{"type":"challenge","challenge":{payload}}}"#);
            assert_eq!(serde_json::from_str::<EventStreamMessage>(&json).unwrap(), EventStreamMessage::Challenge { challenge: None }, "{payload}");
        }
        assert_eq!(serde_json::from_str::<EventStreamMessage>(r#"{"type":"challenge"}"#).unwrap(), EventStreamMessage::Challenge { challenge: None });
        // Lichess's rematch offer (EventStream's "pretend like the rematch is a challenge").
        let json = r##"{"type":"challenge","challenge":{"id":"next1234","url":"https://lichess.org/next1234","status":"created",
            "challenger":{"id":"opp","name":"Opp","rating":1500},"destUser":{"id":"me","name":"Me","rating":1500},
            "variant":{"key":"standard","name":"Standard"},"rated":false,"speed":"rapid",
            "timeControl":{"type":"clock","limit":600,"increment":0,"show":"10+0"},"color":"random",
            "perf":{"icon":"#","name":"Rapid"},"rematchOf":"g1"},"compat":{"bot":false,"board":true}}"##;
        let EventStreamMessage::Challenge { challenge: Some(offer) } = serde_json::from_str::<EventStreamMessage>(json).unwrap() else {
            panic!("a rematch offer keeps its challenge");
        };
        assert_eq!((offer.rematch_of.as_deref(), offer.dest_user.map(|dest| dest.id)), (Some("g1"), Some("me".to_owned())));

        let json = r#"{"type":"challengeCanceled","challenge":{"id":"H9fIRZUk","timeControl":[]}}"#;
        assert_eq!(serde_json::from_str::<EventStreamMessage>(json).unwrap(), EventStreamMessage::ChallengeCanceled {
            challenge: Some(ChallengeEventRef { id: "H9fIRZUk".into(), decline_reason: None }),
        });

        let json = r#"{"type":"challengeDeclined","challenge":{"id":"H9fIRZUk","declineReasonKey":"later"}}"#;
        assert_eq!(serde_json::from_str::<EventStreamMessage>(json).unwrap(), EventStreamMessage::ChallengeDeclined {
            challenge: Some(ChallengeEventRef { id: "H9fIRZUk".into(), decline_reason: None }),
        });

        // The reason comes with the decline; one that is not text drops only the reason.
        for (reason, expected) in [(r#""I'm not accepting challenges at the moment.""#, Some("I'm not accepting challenges at the moment.")),
                                   ("42", None), ("null", None)] {
            let json = format!(r#"{{"type":"challengeDeclined","challenge":{{"id":"H9fIRZUk","declineReason":{reason},"declineReasonKey":"generic"}}}}"#);
            assert_eq!(serde_json::from_str::<EventStreamMessage>(&json).unwrap(), EventStreamMessage::ChallengeDeclined {
                challenge: Some(ChallengeEventRef { id: "H9fIRZUk".into(), decline_reason: expected.map(str::to_owned) }),
            }, "{json}");
        }
    }

    #[test]
    fn challenge_resolution_preserves_the_event_without_a_named_identity() {
        for details in ["", r#","challenge":null"#, r#","challenge":["H9fIRZUk"]"#,
            r#","challenge":{"id":12}"#, r#","challenge":{"id":"one","id":"two"}"#] {
            let canceled = format!(r#"{{"type":"challengeCanceled"{details}}}"#);
            let declined = format!(r#"{{"type":"challengeDeclined"{details}}}"#);
            assert_eq!(serde_json::from_str::<EventStreamMessage>(&canceled).unwrap(),
                EventStreamMessage::ChallengeCanceled { challenge: None });
            assert_eq!(serde_json::from_str::<EventStreamMessage>(&declined).unwrap(),
                EventStreamMessage::ChallengeDeclined { challenge: None });
        }
    }

    #[test]
    fn parses_playing_response() {
        let json = r#"{"nowPlaying":[{"gameId":"abcd1234","isMyTurn":true}]}"#;
        let parsed: PlayingResponse = serde_json::from_str(json).unwrap();
        assert_eq!(parsed.now_playing.len(), 1);
        assert_eq!(parsed.now_playing[0].game_id, "abcd1234");
        assert!(parsed.now_playing[0].is_my_turn);
        assert_eq!(parsed.now_playing[0].opponent, None);
        assert_eq!(parsed.now_playing[0].variant, None);
    }

    #[test]
    fn parses_playing_response_with_opponent_info() {
        let json = r#"{"nowPlaying":[{"gameId":"abcd1234","isMyTurn":false,"variant":{"key":"atomic","name":"Atomic"},"opponent":{"username":"Bob","rating":1500}}]}"#;
        let parsed: PlayingResponse = serde_json::from_str(json).unwrap();
        let game = &parsed.now_playing[0];
        let opponent = game.opponent.as_ref().unwrap();
        assert_eq!(opponent.username.as_deref(), Some("Bob"));
        assert_eq!(opponent.rating, Some(1500));
        assert_eq!(game.variant.as_ref().unwrap().key, "atomic");
    }

    #[test]
    fn parses_playing_response_with_ai_opponent() {
        // Confirmed against lichess-org/api's api-account-playing.yaml -- the
        // built-in AI has no username, only `ai` (its level).
        let json = r#"{"nowPlaying":[{"gameId":"abcd1234","isMyTurn":true,"opponent":{"ai":5,"rating":1500}}]}"#;
        let parsed: PlayingResponse = serde_json::from_str(json).unwrap();
        let opponent = parsed.now_playing[0].opponent.as_ref().unwrap();
        assert_eq!(opponent.username, None);
        assert_eq!(opponent.ai, Some(5));
    }

    #[test]
    fn parses_playing_response_thumbnail_fields() {
        // Shape of lila's GameJsonView.ownerPreview, which backs nowPlaying and gameStart.
        let json = r#"{"nowPlaying":[{"fullId":"abcd1234wxyz","gameId":"abcd1234","color":"black",
            "fen":"rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR","hasMoved":true,"isMyTurn":false,
            "lastMove":"e7e5","speed":"blitz","perf":"blitz","rated":true,"secondsLeft":151,
            "source":"friend","variant":{"key":"standard","name":"Standard"}}]}"#;
        let game = &serde_json::from_str::<PlayingResponse>(json).unwrap().now_playing[0];
        assert_eq!(game.fen.as_deref(), Some("rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR"));
        assert_eq!(game.color.as_deref(), Some("black"));
        assert_eq!(game.last_move.as_deref(), Some("e7e5"));
        assert_eq!(game.has_moved, Some(true));
        assert_eq!(game.seconds_left, Some(151));

        let start = r#"{"type":"gameStart","game":{"id":"abcd1234","fen":"8/8/8/8/8/8/8/K6k",
            "lastMove":"a2a1","hasMoved":false}}"#;
        let EventStreamMessage::GameStart { game } = serde_json::from_str(start).unwrap() else {
            panic!("expected gameStart");
        };
        assert_eq!(game.fen.as_deref(), Some("8/8/8/8/8/8/8/K6k"));
        assert_eq!(game.last_move.as_deref(), Some("a2a1"));
        assert_eq!(game.has_moved, Some(false));
    }

    #[test]
    fn parses_account_with_perfs() {
        let json = r#"{"id":"myid","username":"MyUser","perfs":{
            "ultraBullet":{"games":3,"rating":1688,"rd":364,"prov":true},
            "blitz":{"games":44,"rating":1510,"rd":65,"prov":false},
            "rapid":{"games":42,"rating":1600,"rd":45,"prog":12},
            "chess960":{"games":5,"rating":1450,"rd":120,"prog":0,"prov":true},
            "puzzle":{"games":1,"rating":1000,"rd":300,"prog":0}
        }}"#;
        let account: Account = serde_json::from_str(json).unwrap();
        let perfs = account.perfs.unwrap();
        let ultra_bullet = perfs.ultra_bullet.unwrap();
        assert_eq!(ultra_bullet.rating, 1688);
        assert_eq!(ultra_bullet.provisional, Some(true));
        assert_eq!(perfs.blitz.unwrap().provisional, Some(false));
        let rapid = perfs.rapid.unwrap();
        assert_eq!(rapid.rating, 1600);
        assert_eq!(rapid.provisional, None);
        assert_eq!(perfs.chess960.unwrap().rating, 1450);
        // bullet wasn't in the payload at all -- must default to None, not error.
        assert_eq!(perfs.bullet, None);
    }

    #[test]
    fn parses_account_without_perfs() {
        let json = r#"{"id":"myid","username":"MyUser"}"#;
        let account: Account = serde_json::from_str(json).unwrap();
        assert_eq!(account.perfs, None);
    }

    #[test]
    fn parses_sparse_and_enriched_user_status_rows() {
        let json = r#"[
            {"id":"quiet","name":"Quiet"},
            {"id":"ana","name":"Ana","title":"IM","online":true,"playing":true,
             "streaming":true,"flair":"symbols.white-heart","patronColor":3}
        ]"#;
        let statuses: Vec<UserStatus> = serde_json::from_str(json).unwrap();
        assert!(!statuses[0].online);
        assert_eq!(statuses[1].title.as_deref(), Some("IM"));
        assert!(statuses[1].online && statuses[1].playing && statuses[1].streaming);
        assert_eq!(statuses[1].flair.as_deref(), Some("symbols.white-heart"));
        assert_eq!(statuses[1].patron_color, Some(3));
    }

    #[test]
    fn parses_history_game_ndjson_line() {
        let json = r#"{"id":"abcd1234","rated":true,"variant":"standard","speed":"rapid","perf":"rapid","createdAt":1700000000000,"lastMoveAt":1700000600000,"status":"mate","players":{"white":{"user":{"id":"myuser","name":"MyUser"},"rating":1600},"black":{"user":{"id":"bob","name":"Bob"},"rating":1580}},"winner":"white","opening":{"eco":"C50","name":"Italian Game","ply":4},"clock":{"initial":600,"increment":5,"totalTime":800}}"#;
        let game: HistoryGame = serde_json::from_str(json).unwrap();
        assert_eq!(game.id.as_deref(), Some("abcd1234"));
        assert_eq!(game.clock, Some(ArchiveClock { initial: 600, increment: 5 }));
        assert_eq!(game.days_per_turn, None);
        assert_eq!(game.rated, Some(true));
        assert_eq!(game.variant.as_deref(), Some("standard"));
        assert_eq!(game.speed.as_deref(), Some("rapid"));
        assert_eq!(game.winner, GameWinner::Color(Color::White));
        assert_eq!(game.players.white.user.as_ref().unwrap().id.as_deref(), Some("myuser"));
        assert_eq!(game.opening.unwrap().name, "Italian Game");
    }

    #[test]
    fn exact_review_distinguishes_missing_and_invalid_variant_keys() {
        let row = serde_json::json!({"id": "abcd1234", "moves": "d4 d5"});
        let absent: GameExport = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(absent.variant, ExportText::Missing);
        for (value, expected) in [
            (serde_json::json!("standard"), ExportText::Value("standard".into())),
            (serde_json::json!("someFutureVariant"), ExportText::Value("someFutureVariant".into())),
            (serde_json::json!({"key": "standard"}), ExportText::Invalid),
            (serde_json::json!(["standard"]), ExportText::Invalid),
            (serde_json::json!(false), ExportText::Invalid),
            (serde_json::Value::Null, ExportText::Invalid),
            (serde_json::json!(" "), ExportText::Invalid),
        ] {
            let mut game = row.clone();
            game["variant"] = value;
            let parsed: GameExport = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.variant, expected);
            assert_eq!(parsed.moves.as_deref(), Some("d4 d5"));
        }
    }

    #[test]
    fn exact_review_preserves_legacy_null_and_rejects_invalid_position_shapes() {
        let row = serde_json::json!({"id": "abcd1234", "moves": "d4 d5"});
        let absent: GameExport = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(absent.initial_fen, ExportText::Missing);
        for (value, expected) in [
            (serde_json::Value::Null, ExportText::Missing),
            (serde_json::json!("startpos"), ExportText::Value("startpos".into())),
            (serde_json::json!({"fen": "startpos"}), ExportText::Invalid),
            (serde_json::json!(["startpos"]), ExportText::Invalid),
            (serde_json::json!(true), ExportText::Invalid),
            (serde_json::json!(" "), ExportText::Invalid),
        ] {
            let mut game = row.clone();
            game["initialFen"] = value;
            let parsed: GameExport = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.initial_fen, expected);
        }
    }

    #[test]
    fn exact_review_distinguishes_unusable_moves_from_an_empty_replay() {
        let row = serde_json::json!({"id": "abcd1234"});
        let absent: GameExport = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(absent.moves, None);
        for (value, expected) in [
            (serde_json::Value::Null, None),
            (serde_json::json!(["d4", "d5"]), None),
            (serde_json::json!({"san": "d4 d5"}), None),
            (serde_json::json!(false), None),
            (serde_json::json!(12), None),
            (serde_json::json!(""), Some("")),
            (serde_json::json!(" \t"), Some(" \t")),
            (serde_json::json!("d4 d5"), Some("d4 d5")),
        ] {
            let mut game = row.clone();
            game["moves"] = value;
            let parsed: GameExport = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.moves.as_deref(), expected);
        }
    }

    #[test]
    fn history_games_preserve_only_explicit_rating_booleans() {
        let row = serde_json::json!({"id": "abcd1234", "players": {"white": {}, "black": {}}});
        let missing: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(missing.rated, None);
        for (flag, expected) in [
            (serde_json::json!(true), Some(true)),
            (serde_json::json!(false), Some(false)),
            (serde_json::Value::Null, None),
            (serde_json::json!(0), None),
            (serde_json::json!("false"), None),
            (serde_json::json!({"flag": true}), None),
        ] {
            let mut game = row.clone();
            game["rated"] = flag;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.rated, expected);
        }
    }

    #[test]
    fn history_classifications_preserve_only_nonblank_strings() {
        let row = serde_json::json!({"id": "abcd1234", "createdAt": 123});
        let absent: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!((absent.variant, absent.speed), (None, None));
        for (variant, speed, expected) in [
            (serde_json::json!("standard"), serde_json::json!("rapid"), (Some("standard"), Some("rapid"))),
            (serde_json::json!("newVariant"), serde_json::json!("newSpeed"), (Some("newVariant"), Some("newSpeed"))),
            (serde_json::json!({"key": "standard"}), serde_json::json!("rapid"), (None, Some("rapid"))),
            (serde_json::json!("atomic"), serde_json::json!(["rapid"]), (Some("atomic"), None)),
            (serde_json::Value::Null, serde_json::json!(" "), (None, None)),
        ] {
            let mut game = row.clone();
            game["variant"] = variant;
            game["speed"] = speed;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!((parsed.variant.as_deref(), parsed.speed.as_deref()), expected);
        }
    }

    #[test]
    fn history_recovers_each_usable_participant_field() {
        let row = serde_json::json!({"id": "abcd1234", "createdAt": 123});
        let missing: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(missing.players, GamePlayers::default());
        for players in [serde_json::Value::Null, serde_json::json!("unavailable"), serde_json::json!([{}, {}])] {
            let mut game = row.clone();
            game["players"] = players;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.players, GamePlayers::default());
        }

        let own_fields = serde_json::json!({
            "user": {"id": "player", "name": []}, "rating": "unavailable",
            "aiLevel": {}, "ratingDiff": -3, "analysis": {"accuracy": 90, "acpl": "invalid"},
        });
        for black in [None, Some(serde_json::Value::Null), Some(serde_json::json!([["other", "Other"]]))] {
            let mut game = row.clone();
            game["players"] = serde_json::json!({"white": own_fields});
            if let Some(black) = black {
                game["players"]["black"] = black;
            }
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            let white = parsed.players.white;
            assert_eq!(white.user, Some(LightUser { id: Some("player".into()), name: None }));
            assert_eq!(white.rating, None);
            assert_eq!(white.ai_level, None);
            assert_eq!(white.rating_diff, Some(-3));
            assert_eq!(white.analysis, Some(PlayerAnalysisSummary { accuracy: Some(90), ..Default::default() }));
            assert_eq!(parsed.players.black, GamePlayerUser::default());
        }

        let malformed_id: HistoryGame = serde_json::from_value(serde_json::json!({
            "id": "abcd1234",
            "players": {"white": {"user": {"id": {}, "name": "Visible name"}}, "black": {"user": ["player", "Player"]}},
        })).unwrap();
        assert_eq!(malformed_id.players.white.user, Some(LightUser { id: None, name: Some("Visible name".into()) }));
        assert_eq!(malformed_id.players.black.user, None);
    }

    #[test]
    fn history_preserves_row_metadata_without_a_verified_id() {
        let row = serde_json::json!({"createdAt": 123, "speed": "rapid"});
        let missing: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(missing.id, None);
        assert_eq!(missing.created_at, Some(123));
        for (id, expected) in [
            (serde_json::Value::Null, None),
            (serde_json::json!(["MiX_ed01"]), None),
            (serde_json::json!({"id": "MiX_ed01"}), None),
            (serde_json::json!(12345678), None),
            (serde_json::json!(true), None),
            (serde_json::json!(""), None),
            (serde_json::json!(" MiX_ed01"), None),
            (serde_json::json!("MiX_ed01"), Some("MiX_ed01")),
        ] {
            let mut game = row.clone();
            game["id"] = id;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.id.as_deref(), expected);
            assert_eq!(parsed.created_at, Some(123));
            assert_eq!(parsed.speed.as_deref(), Some("rapid"));
        }
    }

    #[test]
    fn an_anonymous_challenger_or_an_unreadable_row_keeps_the_rest_of_the_list() {
        let json = r#"{"in":[
            {"id":"anon0001","status":"created","challenger":null,"destUser":{"id":"me","name":"Me"},
             "variant":{"key":"standard","name":"Standard"},"rated":false,"speed":"correspondence",
             "timeControl":{"type":"unlimited"},"color":"random","finalColor":"white"},
            {"id":"named001","challenger":{"id":"owl","name":"Owl","rating":1500,"provisional":true},
             "timeControl":{"type":"clock","limit":600,"increment":5}},
            {"challenger":{"id":"noid","name":"No id"}},
            {"id":"nouser01"},
            {"id":"badchall","challenger":"someone"}
        ],"out":[
            {"id":"sent0001","challenger":{"id":"me","name":"Me"},"destUser":{"id":"owl","name":"Owl","rating":1500},
             "timeControl":{"type":"correspondence","daysPerTurn":3}},
            {"challenger":{"id":"me","name":"Me"}}
        ]}"#;
        let parsed: ChallengeListResponse = serde_json::from_str(json).unwrap();
        let ids = parsed.incoming.iter().map(|c| c.id.as_str()).collect::<Vec<_>>();
        assert_eq!(ids, ["anon0001", "named001", "nouser01", "badchall"]);
        assert_eq!(parsed.incoming[0].challenger, None);
        assert_eq!(parsed.incoming[1].challenger.as_ref().map(|user| user.name.as_str()), Some("Owl"));
        assert_eq!(parsed.incoming[2].challenger, None);
        assert_eq!(parsed.incoming[3].challenger, None);
        let sent = parsed.outgoing.iter().map(|c| c.id.as_str()).collect::<Vec<_>>();
        assert_eq!(sent, ["sent0001"]);
        assert_eq!(parsed.outgoing[0].dest_user.as_ref().map(|user| user.name.as_str()), Some("Owl"));
        // An answer without "out" lists nothing sent.
        for list in [r#"{"in":[]}"#, r#"{"in":[],"out":null}"#, r#"{"in":[],"out":{}}"#] {
            assert!(serde_json::from_str::<ChallengeListResponse>(list).unwrap().outgoing.is_empty(), "{list}");
        }
        // Not a list at all is still an error.
        assert!(serde_json::from_str::<ChallengeListResponse>(r#"{"in":{}}"#).is_err());
    }

    #[test]
    fn parses_challenge_open_json_ignoring_unmodeled_fields() {
        let json = r#"{"id":"ovdODEHx","url":"https://lichess.org/ovdODEHx","status":"created","challenger":null,"destUser":null,"variant":{"key":"standard","name":"Standard"},"rated":false,"speed":"rapid","timeControl":{"type":"clock","limit":600,"increment":0,"show":"10+0"},"color":"random","urlWhite":"https://lichess.org/ovdODEHx?color=white","urlBlack":"https://lichess.org/ovdODEHx?color=black"}"#;
        let parsed: ChallengeOpenJson = serde_json::from_str(json).unwrap();
        assert_eq!(parsed.id, "ovdODEHx");
        assert_eq!(parsed.url_white, "https://lichess.org/ovdODEHx?color=white");
        assert_eq!(parsed.url_black, "https://lichess.org/ovdODEHx?color=black");
    }

    #[test]
    fn parses_history_game_with_player_analysis_summary() {
        // Present once this specific game has gone through Lichess's computer
        // analysis -- absent (None) otherwise, which must not fail to parse.
        let json = r#"{"id":"abcd1234","rated":true,"variant":"standard","speed":"blitz","perf":"blitz","createdAt":1,"lastMoveAt":2,"status":"mate","players":{"white":{"user":{"id":"myuser","name":"MyUser"},"rating":1600,"analysis":{"inaccuracy":5,"mistake":2,"blunder":1,"acpl":26,"accuracy":90}},"black":{"user":{"id":"bob","name":"Bob"},"rating":1580}},"winner":"white"}"#;
        let game: HistoryGame = serde_json::from_str(json).unwrap();
        let summary = game.players.white.analysis.unwrap();
        assert_eq!(summary.blunder, Some(1));
        assert_eq!(summary.accuracy, Some(90));
        assert_eq!(game.players.black.analysis, None);
    }

    #[test]
    fn parses_history_game_with_ai_opponent_and_no_winner() {
        // Draws (and AI opponents) omit `winner`/`user` -- must not fail to parse.
        let json = r#"{"id":"xyz","rated":false,"variant":"standard","speed":"blitz","perf":"blitz","createdAt":1,"lastMoveAt":2,"status":"draw","players":{"white":{"user":{"id":"myuser","name":"MyUser"},"rating":1600},"black":{"aiLevel":5}}}"#;
        let game: HistoryGame = serde_json::from_str(json).unwrap();
        assert_eq!(game.winner, GameWinner::Missing);
        assert_eq!(game.players.black.user, None);
        assert_eq!(game.players.black.ai_level, Some(5));
    }

    #[test]
    fn game_state_defaults_draw_and_takeback_flags_to_false_when_absent() {
        let json = r#"{"moves":"","wtime":600000,"btime":600000,"winc":0,"binc":0,"status":"started","winner":null}"#;
        let state: GameState = serde_json::from_str(json).unwrap();
        assert!(!state.wdraw && !state.bdraw && !state.wtakeback && !state.btakeback);
    }

    #[test]
    fn game_state_parses_draw_and_takeback_offer_flags() {
        let json = r#"{"moves":"","wtime":600000,"btime":600000,"winc":0,"binc":0,"status":"started","winner":null,"wdraw":false,"bdraw":true,"wtakeback":true,"btakeback":false}"#;
        let state: GameState = serde_json::from_str(json).unwrap();
        assert!(!state.wdraw);
        assert!(state.bdraw);
        assert!(state.wtakeback);
        assert!(!state.btakeback);
    }

    #[test]
    fn parses_game_export_moves_as_space_separated_san_ignoring_extra_fields() {
        // Unmodeled export fields never prevent parsing the identity and moves.
        let json = r#"{"id":"abcd1234","rated":true,"variant":"standard","speed":"blitz","perf":"blitz","createdAt":1,"lastMoveAt":2,"status":"mate","players":{"white":{"user":{"name":"A","id":"a"},"rating":1600},"black":{"user":{"name":"B","id":"b"},"rating":1580}},"winner":"white","moves":"e4 e5 Nf3 Nc6"}"#;
        let export: GameExport = serde_json::from_str(json).unwrap();
        assert_eq!(export.id, "abcd1234");
        assert_eq!(export.moves.as_deref(), Some("e4 e5 Nf3 Nc6"));
        // Neither field was in this payload -- must default to empty, not error,
        // for the (common) case of an untimed or never-analyzed game.
        assert!(export.clocks.is_empty());
        assert_eq!(export.analysis, Vec::new());
    }

    #[test]
    fn archive_identity_requires_named_player_objects_without_duplicate_fields() {
        use serde_json::json;

        for (players, side, rating) in [
            (r#"[[["player"],137],[["opponent"],-137]]"#, None, None),
            (r#"{"white":[["player"],137]}"#, None, None),
            (r#"{"white":{"user":["player"],"ratingDiff":137}}"#, None, None),
            (r#"{"white":{"user":{"id":"opponent","id":"player"},"ratingDiff":137}}"#, None, None),
            (r#"{"white":{"user":{"id":"player"},"ratingDiff":0,"ratingDiff":137}}"#, None, None),
            (r#"{"white":{"user":["player"]},"black":{"user":{"id":"player"},"ratingDiff":-4}}"#,
                Some(Color::Black), Some(-4)),
            (r#"{"white":{"user":{"id":"other","id":"player"}},"black":{"user":{"id":"player"},"ratingDiff":0}}"#,
                Some(Color::Black), Some(0)),
        ] {
            let body = format!(r#"{{"id":"abcd1234","moves":"e4 e5","players":{players}}}"#);
            let export: GameExport = serde_json::from_str(&body).unwrap();
            assert_eq!(export.participant_color("player"), side, "{players}");
            assert_eq!(export.rating_diff("player"), rating, "{players}");
            assert_eq!(export.moves.as_deref(), Some("e4 e5"));

            let history: HistoryGame = serde_json::from_str(&body).unwrap();
            let white = history.players.white.user.as_ref().and_then(|user| user.id.as_deref());
            assert_eq!(white, None, "{players}");
        }
        let export: GameExport = serde_json::from_value(json!({
            "id": "abcd1234", "moves": "",
            "players": {"white": {"user": {"id": "player"}, "ratingDiff": [137]}, "black": [null, -137]}
        })).unwrap();
        assert_eq!(export.participant_color("player"), Some(Color::White));
        assert_eq!(export.rating_diff("player"), None);
        assert_eq!(export.moves.as_deref(), Some(""));
    }

    #[test]
    fn exact_archive_rating_respects_only_explicit_casual_mode() {
        use serde_json::json;

        let row = json!({"id": "abcd1234", "moves": "e4 e5",
            "players": {"white": {"user": {"id": "player"}, "ratingDiff": 0}}});
        let absent: GameExport = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(absent.rated, None);
        assert_eq!(absent.rating_diff("player"), Some(0));
        for (value, rated, rating_diff) in [
            (json!(false), Some(false), None),
            (json!(true), Some(true), Some(0)),
            (json!(null), None, Some(0)),
            (json!({"rated": false}), None, Some(0)),
            (json!("false"), None, Some(0)),
        ] {
            let mut game = row.clone();
            game["rated"] = value;
            let parsed: GameExport = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.rated, rated);
            assert_eq!(parsed.participant_color("player"), Some(Color::White));
            assert_eq!(parsed.rating_diff("player"), rating_diff);
            assert_eq!(parsed.moves.as_deref(), Some("e4 e5"));
        }
        let mut aborted = row;
        aborted["rated"] = json!(true);
        aborted["status"] = json!("aborted");
        let verified: GameExport = serde_json::from_value(aborted.clone()).unwrap();
        assert_eq!(verified.review_outcome("player").unwrap().result, Some("aborted"));
        assert_eq!(verified.rating_diff("player"), None);
        aborted["winner"] = json!("white");
        let contradictory: GameExport = serde_json::from_value(aborted).unwrap();
        assert!(contradictory.review_outcome("player").is_none());
        assert_eq!(contradictory.rating_diff("player"), None);
    }

    #[test]
    fn game_export_preserves_replay_and_only_attributes_a_unique_account_rating() {
        use serde_json::json;

        let player = json!({"user": {"id": "player", "name": false}, "ratingDiff": -7, "rating": "bad"});
        let foreign = json!({"user": {"id": "opponent"}, "ratingDiff": 12});
        let cases = [
            (json!({"white": player, "black": foreign}), Some(-7)),
            (json!({"white": foreign, "black": player}), Some(-7)),
            (json!({"white": player, "black": {"user": {"id": 19}, "ratingDiff": 9}}), Some(-7)),
            (json!({"white": player, "black": false}), Some(-7)),
            (json!({"black": player}), Some(-7)),
            (json!({"white": {"user": {"id": "player"}, "ratingDiff": 0}}), Some(0)),
            (json!({"white": player, "black": {"user": {"id": "player"}, "ratingDiff": "bad"}}), None),
            (json!({"white": {"user": {"id": "other"}}, "black": foreign}), None),
            (json!({"white": {"user": {"id": "Player"}, "ratingDiff": 7}}), None),
            (json!({"white": {"user": {"name": "player"}, "ratingDiff": 7}}), None),
            (json!({"white": {"user": {"id": "player"}, "ratingDiff": "-7"}, "black": foreign}), None),
            (json!({"white": {"user": {"id": "player"}, "ratingDiff": 2147483648_u32}}), None),
            (json!({"white": {"user": {"id": "player"}}, "black": foreign}), None),
            (json!(null), None),
            (json!("bad"), None),
        ];
        for (players, expected) in cases {
            let export: GameExport = serde_json::from_value(json!({
                "id": "abcd1234", "moves": "e4 e5", "players": players,
                "clocks": [3000, 2990], "analysis": [{"eval": 25}, {"mate": -2}],
            })).unwrap();
            assert_eq!(export.rating_diff("player"), expected, "{players}");
            assert_eq!(export.moves.as_deref(), Some("e4 e5"));
            assert_eq!(export.clocks, [Some(3000), Some(2990)]);
            assert_eq!(export.analysis[0].score, Some(ArchivedScore::Centipawns(25)));
            assert_eq!(export.analysis[1].score, Some(ArchivedScore::Mate(-2)));
        }
    }

    #[test]
    fn exact_archive_opponent_requires_a_unique_account_seat() {
        use serde_json::json;

        let account = json!({"user": {"id": "player"}, "rating": 1430, "ratingDiff": 0});
        let display = json!({"user": {"id": "owl", "name": " Archive Owl "}, "rating": 1611});
        for (players, name, rating) in [
            (json!({"white": display, "black": account}), Some("Archive Owl"), Some(1611)),
            (json!({"white": account, "black": {"name": " Guest ", "rating": false}}), Some("Guest"), None),
            (json!({"white": account, "black": {"rating": 1790}}), None, Some(1790)),
            (json!({"white": account, "black": {"aiLevel": 4}}), Some("Stockfish level 4"), None),
            (json!({"white": account, "black": {"user": {"id": "owl", "name": []}}}), Some("owl"), None),
            (json!({"white": account, "black": [null, "False name", 1700]}), None, None),
            (json!({"white": account, "black": account}), None, None),
            (json!({"white": display, "black": {"user": ["player"]}}), None, None),
            (json!({"white": display, "black": {"user": {"id": "foreign"}}}), None, None),
        ] {
            let export: GameExport = serde_json::from_value(json!({
                "id": "abcd1234", "moves": "e4 e5", "players": players,
            })).unwrap();
            let opponent = export.review_opponent("player");
            assert_eq!(opponent.is_some(), name.is_some() || rating.is_some(), "{players}");
            assert_eq!(opponent.as_ref().and_then(|player| player.name.as_deref()), name);
            assert_eq!(opponent.as_ref().is_some_and(|player| player.name_is_fallback), name == Some("owl"));
            assert_eq!(opponent.and_then(|player| player.rating), rating);
            assert_eq!(export.moves.as_deref(), Some("e4 e5"));
        }
        // A provisional rating ("1611?" on Lichess) is marked, only beside a
        // rating and only for the opponent.
        let provisional = json!({"user": {"id": "owl", "name": "Owl"}, "rating": 1611, "provisional": true});
        let unrated = json!({"user": {"id": "owl", "name": "Owl"}, "provisional": true});
        let unsure_me = json!({"user": {"id": "player"}, "rating": 1430, "provisional": true});
        for (players, marked) in [
            (json!({"white": provisional, "black": account}), true),
            (json!({"white": unrated, "black": account}), false),
            (json!({"white": display, "black": unsure_me}), false),
        ] {
            let export: GameExport = serde_json::from_value(json!({"id": "abcd1234", "players": players})).unwrap();
            assert_eq!(export.review_opponent("player").unwrap().provisional, marked, "{players}");
        }
        let duplicate: GameExport = serde_json::from_str(r#"{
            "id":"abcd1234","moves":"e4 e5",
            "players":{"white":{"rating":1400,"rating":2000},"black":{"user":{"id":"player"},"ratingDiff":0}}
        }"#).unwrap();
        assert_eq!(duplicate.review_opponent("player"), None);
        assert_eq!(duplicate.participant_color("player"), Some(Color::Black));
        assert_eq!(duplicate.rating_diff("player"), Some(0));
    }

    #[test]
    fn exact_review_analysis_requires_the_unique_account_seat() {
        use crate::protocol::GameAnalysisSummary;
        use serde_json::json;

        let account = json!({"user": {"id": "player"}, "analysis": {"mistake": 0, "acpl": 32, "accuracy": 89}});
        let opponent = json!({"user": {"id": "owl"}, "analysis": {"blunder": 12, "accuracy": 46}});
        let expected = GameAnalysisSummary {
            inaccuracies: None, mistakes: Some(0), blunders: None, acpl: Some(32), accuracy: Some(89),
        };
        let theirs = GameAnalysisSummary {
            inaccuracies: None, mistakes: None, blunders: Some(12), acpl: None, accuracy: Some(46),
        };
        for (players, summary, opponent_summary) in [
            (json!({"white": account, "black": opponent}), Some(expected.clone()), Some(theirs.clone())),
            (json!({"white": opponent, "black": account}), Some(expected), Some(theirs.clone())),
            (json!({"white": account, "black": account}), None, None),
            (json!({"white": opponent, "black": opponent}), None, None),
            (json!({"white": opponent, "black": {"name": "player", "analysis": {"accuracy": 99}}}), None, None),
            // The seat is known though its own summary is not valid.
            (json!({"white": opponent, "black": {"user": {"id": "player"}, "analysis": {"accuracy": 101}}}), None, Some(theirs)),
        ] {
            let export: GameExport = serde_json::from_value(json!({
                "id": "abcd1234", "moves": "e4 e5", "rated": false, "players": players,
            })).unwrap();
            assert_eq!(export.review_analysis("player"), summary, "{players}");
            assert_eq!(export.review_opponent_analysis("player"), opponent_summary, "{players}");
        }
    }

    #[test]
    fn exact_archive_context_preserves_usable_fields_without_player_identity() {
        use serde_json::json;

        let export: GameExport = serde_json::from_value(json!({
            "id": "arch0001", "moves": "e4 e5", "variant": "standard",
            "speed": "ultraBullet", "opening": {"name": "  King's Pawn Game  "}, "createdAt": 0,
        })).unwrap();
        assert_eq!(export.participant_color("player"), None);
        assert_eq!(export.speed.as_deref(), Some("ultraBullet"));
        assert_eq!(export.opening.unwrap().name, "King's Pawn Game");
        assert_eq!(export.created_at, Some(0));

        let sparse: GameExport = serde_json::from_value(json!({
            "id": "arch0001", "moves": "e4 e5", "speed": "rapid", "opening": ["Bogus opening"],
            "createdAt": 8_640_000_000_000_001_i64,
        })).unwrap();
        assert_eq!(sparse.variant, ExportText::Missing);
        assert_eq!(sparse.moves.as_deref(), Some("e4 e5"));
        assert_eq!(sparse.speed.as_deref(), Some("rapid"));
        assert_eq!(sparse.opening, None);
        assert_eq!(sparse.created_at, None);
    }

    #[test]
    fn player_analysis_keeps_available_measurements_without_affecting_identity() {
        for (analysis, expected) in [
            (r#"{"inaccuracy":2,"mistake":0,"accuracy":100,"acpl":"invalid"}"#, Some(PlayerAnalysisSummary {
                inaccuracy: Some(2), mistake: Some(0), accuracy: Some(100), ..PlayerAnalysisSummary::default()
            })),
            (r#"{"accuracy":0,"acpl":0,"blunder":-1,"mistake":1.5}"#, Some(PlayerAnalysisSummary {
                acpl: Some(0), accuracy: Some(0), ..PlayerAnalysisSummary::default()
            })),
            (r#"{"accuracy":101,"blunder":7}"#, Some(PlayerAnalysisSummary {
                blunder: Some(7), ..PlayerAnalysisSummary::default()
            })),
            (r#"{"accuracy":-1,"inaccuracy":4294967296,"blunder":null}"#, None),
            (r#"["invalid"]"#, None),
            ("null", None),
            ("{}", None),
        ] {
            let json = format!(r#"{{"user":{{"id":"player"}},"ratingDiff":-7,"analysis":{analysis}}}"#);
            let player: GamePlayerUser = serde_json::from_str(&json).unwrap();
            assert_eq!(player.user.unwrap().id.as_deref(), Some("player"));
            assert_eq!(player.rating_diff, Some(-7));
            assert_eq!(player.analysis, expected, "{analysis}");
        }
    }

    #[test]
    fn archive_player_names_decode_separately_from_account_id() {
        let player: GamePlayerUser = serde_json::from_str(
            r#"{"name":"  Archived Name  ","user":{"id":"canonical","name":{}}, "rating":1600}"#,
        ).unwrap();
        assert_eq!(player.stored_name.as_deref(), Some("Archived Name"));
        assert_eq!(player.rating, Some(1600));
        let user = player.user.unwrap();
        assert_eq!(user.id.as_deref(), Some("canonical"));
        assert_eq!(user.name, None);
    }

    #[test]
    fn history_preserves_only_displayable_integer_timestamps() {
        let row = serde_json::json!({"id": "abcd1234"});
        let undated: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!(undated.created_at, None);
        for (date, expected) in [
            (serde_json::Value::Null, None),
            (serde_json::json!("1760000000000"), None),
            (serde_json::json!({"ms": 1760000000000_i64}), None),
            (serde_json::json!([1760000000000_i64]), None),
            (serde_json::json!(false), None),
            (serde_json::json!(0.5), None),
            (serde_json::json!(u64::MAX), None),
            (serde_json::json!(i64::MIN), None),
            (serde_json::json!(-8_640_000_000_000_001_i64), None),
            (serde_json::json!(8_640_000_000_000_001_i64), None),
            (serde_json::json!(i64::MAX), None),
            (serde_json::json!(-8_640_000_000_000_000_i64), Some(-8_640_000_000_000_000)),
            (serde_json::json!(0), Some(0)),
            (serde_json::json!(8_640_000_000_000_000_i64), Some(8_640_000_000_000_000)),
            (serde_json::json!(1760000000000_i64), Some(1760000000000)),
        ] {
            let mut game = row.clone();
            game["createdAt"] = date;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.id.as_deref(), Some("abcd1234"));
            assert_eq!(parsed.created_at, expected);
        }
    }

    #[test]
    fn history_keeps_the_game_when_optional_opening_details_are_unusable() {
        let at_limit = "♞".repeat(85) + "!";
        for (opening, expected) in [
            (serde_json::json!({"name": "  Italian Game  "}), Some("Italian Game")),
            (serde_json::json!({"name": at_limit}), Some(at_limit.as_str())),
            (serde_json::json!({"name": format!("{at_limit}!")}), None),
            (serde_json::json!({"name": 123}), None),
            (serde_json::json!({"name": " \t "}), None),
            (serde_json::json!({"eco": "C20"}), None),
            (serde_json::json!("Italian Game"), None),
            (serde_json::json!(["Italian Game"]), None),
            (serde_json::Value::Null, None),
        ] {
            let game: HistoryGame = serde_json::from_value(serde_json::json!({
                "id": "abcd1234", "createdAt": 7, "players": {"white":{"user":{"id":"player"}},"black":{}},
                "winner": "white", "opening": opening,
            })).unwrap();
            assert_eq!(game.id.as_deref(), Some("abcd1234"));
            assert_eq!(game.created_at, Some(7));
            assert_eq!(game.winner, GameWinner::Color(Color::White));
            assert_eq!(game.opening.as_ref().map(|opening| opening.name.as_str()), expected);
        }
    }

    #[test]
    fn history_reads_clock_terms_in_seconds_and_correspondence_days() {
        let row = serde_json::json!({"id": "abcd1234", "createdAt": 7, "speed": "blitz"});
        let absent: HistoryGame = serde_json::from_value(row.clone()).unwrap();
        assert_eq!((absent.clock, absent.days_per_turn), (None, None));
        for (clock, expected) in [
            (serde_json::json!({"initial": 180, "increment": 2, "totalTime": 260}),
                Some(ArchiveClock { initial: 180, increment: 2 })),
            (serde_json::json!({"initial": 30, "increment": 0}), Some(ArchiveClock { initial: 30, increment: 0 })),
            (serde_json::json!({"initial": 0, "increment": 1}), Some(ArchiveClock { initial: 0, increment: 1 })),
            (serde_json::json!({"initial": 180}), None),
            (serde_json::json!({"initial": -1, "increment": 2}), None),
            (serde_json::json!({"initial": 1.5, "increment": 2}), None),
            (serde_json::json!({"initial": "180", "increment": 2}), None),
            (serde_json::json!([180, 2]), None),
            (serde_json::json!("3+2"), None),
            (serde_json::Value::Null, None),
        ] {
            let mut game = row.clone();
            game["clock"] = clock;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.id.as_deref(), Some("abcd1234"));
            assert_eq!(parsed.speed.as_deref(), Some("blitz"));
            assert_eq!(parsed.clock, expected);
        }
        for (days, expected) in [
            (serde_json::json!(3), Some(3)),
            (serde_json::json!(14), Some(14)),
            (serde_json::json!(0), None),
            (serde_json::json!(-2), None),
            (serde_json::json!("3"), None),
            (serde_json::Value::Null, None),
        ] {
            let mut game = row.clone();
            game["daysPerTurn"] = days;
            let parsed: HistoryGame = serde_json::from_value(game).unwrap();
            assert_eq!(parsed.id.as_deref(), Some("abcd1234"));
            assert_eq!(parsed.days_per_turn, expected);
        }
    }

    #[test]
    fn history_keeps_a_game_with_malformed_outcome_fields() {
        for winner in [serde_json::json!(null), serde_json::json!(false), serde_json::json!({"color": "black"})] {
            let game: HistoryGame = serde_json::from_value(serde_json::json!({
                "id": "abcd1234", "status": "outoftime", "winner": winner,
                "players": {"white": {"user": {"id": "player"}}, "black": {}}
            })).unwrap();
            assert_eq!(game.id.as_deref(), Some("abcd1234"));
            assert_eq!(game.winner, GameWinner::Invalid);
            assert_eq!(game.history_outcome(Some(Color::White)), ("unknown".into(), String::new()));
        }
        let game: HistoryGame = serde_json::from_str(r#"{
            "id": "abcd1234", "status": [], "winner": "white",
            "players": {"white": {"user": {"id": "player"}}, "black": {}}
        }"#).unwrap();
        assert_eq!(game.id.as_deref(), Some("abcd1234"));
        assert_eq!(game.status, ArchiveStatus::Invalid);
        assert_eq!(game.history_outcome(Some(Color::White)), ("unknown".into(), String::new()));
    }

    // The final position names who flagged or left in a drawn ending, as the
    // live board does (lila GameUi.gameEndStatus), and a draw's material.
    #[test]
    fn history_names_drawn_endings_from_the_final_position() {
        let row = |status: &str, winner: Option<&str>, fen: Option<&str>, variant: &str| {
            let mut row = serde_json::json!({
                "id": "abcd1234", "status": status, "variant": variant,
                "players": {"white": {"user": {"id": "player"}}, "black": {}},
            });
            if let Some(winner) = winner {
                row["winner"] = winner.into();
            }
            if let Some(fen) = fen {
                row["lastFen"] = fen.into();
            }
            serde_json::from_value::<HistoryGame>(row).unwrap().history_outcome(Some(Color::White))
        };
        // Black flags against a lone king: a draw, Black to move.
        let lone = "8/8/8/4k3/8/8/2q5/K7 b - - 10 60";
        assert_eq!(row("outoftime", None, Some(lone), "standard"), ("draw".into(), "Black ran out of time".into()));
        assert_eq!(row("timeout", None, Some(lone), "standard"), ("draw".into(), "Black left the game".into()));
        assert_eq!(row("outoftime", None, None, "standard"), ("draw".into(), "Time expired".into()));
        // A decided flag keeps its winner's wording.
        assert_eq!(row("outoftime", Some("black"), Some(lone), "standard"), ("loss".into(), "White ran out of time".into()));
        assert_eq!(row("draw", None, Some("8/8/8/4k3/8/8/8/K7 w - - 0 70"), "standard"),
            ("draw".into(), "Insufficient material".into()));
        assert_eq!(row("draw", None, Some("8/8/8/4k3/8/8/3r4/K7 w - - 100 90"), "fromPosition"),
            ("draw".into(), "Fifty moves without progress".into()));
        // Repetition and agreement need the moves; other rules are not read as chess.
        assert_eq!(row("draw", None, Some("r3k3/8/8/8/8/8/8/R3K3 w - - 4 30"), "standard"), ("draw".into(), "Draw".into()));
        assert_eq!(row("outoftime", None, Some(lone), "atomic"), ("draw".into(), "Time expired".into()));
        assert_eq!(row("outoftime", None, Some("not a fen"), "standard"), ("draw".into(), "Time expired".into()));
    }

    #[test]
    fn history_names_a_repetition_from_the_moves() {
        let row = |status: &str, moves: &str, extra: serde_json::Value| {
            let mut row = serde_json::json!({
                "id": "abcd1234", "status": status, "variant": "standard", "moves": moves,
                "players": {"white": {"user": {"id": "player"}}, "black": {}},
            });
            row.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
            serde_json::from_value::<HistoryGame>(row).unwrap().history_outcome(Some(Color::White))
        };
        let shuffle = "Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 Ng1 Ng8";
        let none = serde_json::json!({});
        assert_eq!(row("draw", shuffle, none.clone()), ("draw".into(), "Threefold repetition".into()));
        // Short of a third time it is an agreement, which the export does not name.
        assert_eq!(row("draw", "Nf3 Nf6 Ng1 Ng8", none.clone()), ("draw".into(), "Draw".into()));
        // A set position replays from its own start.
        let start = "4k3/8/8/8/8/8/8/R3K3 w - - 0 1";
        let rook = "Ra2 Kd8 Ra1 Ke8 Ra2 Kd8 Ra1 Ke8";
        let set = serde_json::json!({"variant": "fromPosition", "initialFen": start});
        assert_eq!(row("draw", rook, set.clone()), ("draw".into(), "Threefold repetition".into()));
        // Without its start, or with moves that do not replay, the row keeps
        // what the final position says.
        let unset = serde_json::json!({"variant": "fromPosition"});
        assert_eq!(row("draw", rook, unset), ("draw".into(), "Draw".into()));
        assert_eq!(row("draw", "Nf3 Qxh7", none.clone()), ("draw".into(), "Draw".into()));
        // Other endings are not replayed for.
        assert_eq!(row("resign", shuffle, serde_json::json!({"winner": "white"})), ("win".into(), "Black resigned".into()));
    }

    #[test]
    fn history_names_a_variant_ending_after_its_variant() {
        for (variant, winner, expected) in [
            ("kingOfTheHill", Some("white"), ("win", "King in the center")),
            ("threeCheck", Some("black"), ("loss", "Three checks")),
            ("racingKings", Some("white"), ("win", "Race finished")),
            ("racingKings", None, ("variantEnd", "Race finished")),
            ("atomic", Some("white"), ("win", "Variant ending")),
            ("horde", Some("black"), ("loss", "Variant ending")),
        ] {
            let mut row = serde_json::json!({
                "id": "abcd1234", "status": "variantEnd", "variant": variant,
                "players": {"white": {"user": {"id": "player"}}, "black": {}},
            });
            if let Some(winner) = winner {
                row["winner"] = winner.into();
            }
            let game: HistoryGame = serde_json::from_value(row).unwrap();
            assert_eq!(game.history_outcome(Some(Color::White)), (expected.0.into(), expected.1.into()), "{variant} {winner:?}");
        }
        // Another status keeps its own label whatever the variant.
        let game: HistoryGame = serde_json::from_value(serde_json::json!({
            "id": "abcd1234", "status": "mate", "variant": "kingOfTheHill", "winner": "white",
            "players": {"white": {"user": {"id": "player"}}, "black": {}},
        })).unwrap();
        assert_eq!(game.history_outcome(Some(Color::White)), ("win".into(), "Checkmate".into()));
    }

    #[test]
    fn history_names_unfinished_and_unknown_games_that_have_no_winner() {
        for (status, expected) in [
            (Some("started"), ("started", "In progress")),
            (Some("someFutureStatus"), ("someFutureStatus", "Some Future Status")),
            (None, ("unknown", "Unknown")),
        ] {
            let mut row = serde_json::json!({"id": "abcd1234", "players": {"white": {"user": {"id": "player"}}, "black": {}}});
            if let Some(status) = status {
                row["status"] = status.into();
            }
            let game: HistoryGame = serde_json::from_value(row).unwrap();
            assert_eq!(game.history_outcome(Some(Color::White)), (expected.0.into(), expected.1.into()), "{status:?}");
        }
    }

    #[test]
    fn parses_game_export_clocks_and_analysis_when_present() {
        // Trimmed real shape (see games-exportOneGame.json.yaml's own example) --
        // one inaccuracy-judged move, one plain eval, one forced-mate eval.
        let json = r#"{"id":"abcd1234","moves":"e4 e5 Qh5","clocks":[3000,2990,2980],"analysis":[
            {"eval":25},
            {"eval":85,"best":"d5e4","variation":"dxe4","judgment":{"name":"Inaccuracy","comment":"Inaccuracy. dxe4 was best."}},
            {"mate":3}
        ]}"#;
        let export: GameExport = serde_json::from_str(json).unwrap();
        assert_eq!(export.clocks, vec![Some(3000), Some(2990), Some(2980)]);
        assert_eq!(export.analysis.len(), 3);
        assert_eq!(export.analysis[0].score, Some(ArchivedScore::Centipawns(25)));
        assert_eq!(export.analysis[1].judgment.as_ref().unwrap().name, "Inaccuracy");
        assert_eq!(export.analysis[2].score, Some(ArchivedScore::Mate(3)));
    }

    #[test]
    fn game_export_keeps_only_well_formed_best_moves() {
        use shakmaty::{Role, Square};
        let export: GameExport = serde_json::from_str(r#"{
            "id":"abcd1234","moves":"e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1",
            "analysis":[
                {"eval":25},
                {"eval":85,"best":"d5e4","judgment":{"name":"Inaccuracy"}},
                {"eval":90,"best":"e7e8q"},
                {"eval":10,"best":"e1h1"},
                {"eval":10,"best":"0000"},
                {"eval":10,"best":"Q@e4"},
                {"eval":10,"best":"e9e4"},
                {"eval":10,"best":"d5e4x"},
                {"eval":10,"best":""},
                {"eval":10,"best":42},
                {"eval":10,"best":null}
            ]
        }"#).unwrap();
        let best: Vec<_> = export.analysis.iter().map(|entry| entry.best).collect();
        assert_eq!(best, [
            None,
            Some(UciMove::Normal { from: Square::D5, to: Square::E4, promotion: None }),
            Some(UciMove::Normal { from: Square::E7, to: Square::E8, promotion: Some(Role::Queen) }),
            Some(UciMove::Normal { from: Square::E1, to: Square::H1, promotion: None }),
            None, None, None, None, None, None, None,
        ]);
        // A rejected best move leaves the rest of its ply intact.
        assert_eq!(export.analysis[4].score, Some(ArchivedScore::Centipawns(10)));
        assert_eq!(export.analysis[1].judgment.as_ref().unwrap().name, "Inaccuracy");
    }

    #[test]
    fn archive_identifies_only_explicit_active_status() {
        use serde_json::json;

        for (status, active) in [
            (json!("created"), true), (json!("started"), true),
            (json!("resign"), false), (json!("noStart"), false),
            (json!("unrecognized"), false), (json!([]), false), (json!(null), false),
        ] {
            let export: GameExport = serde_json::from_value(json!({"id": "game0001", "status": status})).unwrap();
            assert_eq!(export.is_in_progress(), active);
        }
        let legacy: GameExport = serde_json::from_value(json!({"id": "game0001"})).unwrap();
        assert!(!legacy.is_in_progress());
    }

    #[test]
    fn review_names_a_draw_from_the_replayed_final_position() {
        use serde_json::json;

        for (status, moves, reason, unspecified) in [
            ("draw", "Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 Ng1 Ng8", "Threefold repetition", false),
            // An agreement is not in the export; a Board reason may still explain it.
            ("draw", "e4 e5", "Draw", true),
            ("timeout", "e4", "Black left the game", false),
            ("resign", "e4 e5", "Resignation", false),
        ] {
            let export: GameExport = serde_json::from_value(json!({"id": "abcd1234", "status": status, "moves": moves}))
                .unwrap();
            let sans: Vec<&str> = moves.split(' ').collect();
            let fens = crate::game::replay::replay_export(None, None, &sans).unwrap().fens;
            let mut outcome = export.review_outcome("player").unwrap();
            export.name_final_position_reason(&mut outcome, &fens);
            assert_eq!(outcome.termination, reason, "{status} {moves}");
            assert_eq!(outcome.termination_unspecified, unspecified, "{status} {moves}");
        }
    }

    #[test]
    fn archive_marks_which_partial_reasons_can_describe_a_draw() {
        use serde_json::json;

        for (status, result, reason, draw_compatible) in [
            ("resign", None, "Resignation", Some(false)),
            ("mate", None, "Checkmate", Some(false)),
            ("noStart", None, "First move deadline missed", Some(false)),
            ("cheat", None, "Cheat detected", Some(false)),
            ("unknownFinish", None, "Finished", Some(true)),
            ("variantEnd", None, "Variant ending", Some(true)),
            ("timeout", Some("draw"), "Disconnection", None),
            ("outoftime", Some("draw"), "Time expired", None),
        ] {
            let export: GameExport = serde_json::from_value(json!({
                "id": "abcd1234", "status": status, "moves": "e4 e5",
            })).unwrap();
            let outcome = export.review_outcome("player").unwrap();
            assert_eq!(outcome.result, result, "{status}");
            assert_eq!(outcome.termination, reason, "{status}");
            assert_eq!(outcome.termination_unspecified, status == "unknownFinish", "{status}");
            assert_eq!(outcome.draw_compatible, draw_compatible, "{status}");
        }
    }

    // lila ParseImport keeps an imported result's winner under unknownFinish.
    #[test]
    fn an_archived_unknown_finish_keeps_its_winner() {
        let export: GameExport = serde_json::from_value(serde_json::json!({
            "id": "abcd1234", "status": "unknownFinish", "winner": "white", "moves": "e4 e5",
            "players": {"white": {"user": {"id": "white-user"}}, "black": {"user": {"id": "black-user"}}},
        })).unwrap();
        let outcome = export.review_outcome("black-user").unwrap();
        assert_eq!((outcome.result, outcome.termination.as_str()), (Some("loss"), "Finished"));
        assert!(outcome.termination_unspecified);
        assert_eq!(outcome.draw_compatible, None);
    }

    #[test]
    fn game_export_projects_only_supported_archive_results() {
        use crate::protocol::UnidentifiedSides::{Black, Both, White};

        let export = |outcome: serde_json::Value| {
            let mut json = serde_json::json!({
                "id": "abcd1234", "moves": "d4 d5",
                "players": {"white": {"user": {"id": "white-user"}},
                            "black": {"user": {"id": "black-user"}}},
            });
            json.as_object_mut().unwrap().extend(outcome.as_object().unwrap().clone());
            serde_json::from_value::<GameExport>(json).unwrap()
        };
        let resigned = export(serde_json::json!({"status": "resign", "winner": "black"}));
        for (id, result) in [("white-user", "loss"), ("black-user", "win"), ("other", "black")] {
            let outcome = resigned.review_outcome(id).unwrap();
            assert_eq!(outcome.result, Some(result));
            assert_eq!(outcome.termination, "White resigned");
            assert_eq!(outcome.unidentified_sides, None);
        }
        let white = export(serde_json::json!({"status": "mate", "winner": "white", "players": false}));
        assert_eq!(white.review_outcome("white-user").unwrap().result, Some("white"));
        assert_eq!(white.review_outcome("white-user").unwrap().unidentified_sides, Some(Both));
        for (players, unidentified_sides) in [
            (serde_json::json!({"black": {"user": {"id": "black-user"}}}), Some(White)),
            (serde_json::json!({"white": {"user": {"id": "other"}}}), Some(Black)),
            (serde_json::json!({"white": {"user": {"id": "white-user"}}, "black": {"user": {"id": "white-user"}}}), None),
        ] {
            let outcome = export(serde_json::json!({"status": "resign", "winner": "black", "players": players}))
                .review_outcome("white-user").unwrap();
            assert_eq!(outcome.result, Some("black"), "{players}");
            assert_eq!(outcome.unidentified_sides, unidentified_sides, "{players}");
        }

        for (status, result, reason) in [
            ("draw", Some("draw"), "Draw"),
            ("outoftime", Some("draw"), "Time expired"),
            ("resign", None, "Resignation"),
            ("aborted", Some("aborted"), "Aborted"),
        ] {
            let outcome = export(serde_json::json!({"status": status})).review_outcome("white-user").unwrap();
            assert_eq!(outcome.result, result, "{status}");
            assert_eq!(outcome.termination, reason);
            assert_eq!(outcome.unidentified_sides, None);
        }
        for fields in [
            serde_json::json!({}),
            serde_json::json!({"status": false, "winner": "black"}),
            serde_json::json!({"status": "started", "winner": "black"}),
            serde_json::json!({"status": "draw", "winner": "black"}),
            serde_json::json!({"status": "aborted", "winner": "black"}),
            serde_json::json!({"status": "outoftime", "winner": null}),
            serde_json::json!({"status": "outoftime", "winner": {"color": "black"}}),
            serde_json::json!({"status": "outoftime", "winner": "red"}),
        ] {
            let decoded = export(fields);
            assert!(decoded.review_outcome("white-user").is_none());
            assert_eq!(decoded.moves.as_deref(), Some("d4 d5"));
        }
    }

    #[test]
    fn game_export_salvages_analysis_by_field_without_reassigning_plies() {
        let export: GameExport = serde_json::from_str(r#"{
            "id":"abcd1234","moves":"e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6",
            "analysis":[
                {"eval":0}, null, 4,
                {"eval":68,"mate":-2,"judgment":{"name":"Mistake"}},
                {"eval":"+0.12","mate":3,"judgment":{"name":"Blunder","comment":false}},
                {"eval":-77,"judgment":{"name":"Unknown","comment":"Ignored"}},
                {"eval":2147483648,"mate":-2147483649},
                {"mate":0,"judgment":{"name":"Inaccuracy","comment":"  "}}
            ]
        }"#).unwrap();
        let scores: Vec<_> = export.analysis.iter().map(|entry| entry.score).collect();
        assert_eq!(scores, [Some(ArchivedScore::Centipawns(0)), None, None, None,
            Some(ArchivedScore::Mate(3)), Some(ArchivedScore::Centipawns(-77)),
            None, Some(ArchivedScore::Mate(0))]);
        for (index, name) in [(3, "Mistake"), (4, "Blunder"), (7, "Inaccuracy")] {
            assert_eq!(export.analysis[index].judgment, Some(MoveJudgment {
                name: name.into(), comment: None,
            }));
        }
        for index in [0, 1, 2, 5, 6] {
            assert_eq!(export.analysis[index].judgment, None);
        }
        for analysis in ["null", "{}", "false"] {
            let body = format!(r#"{{"id":"abcd1234","moves":"e4","analysis":{analysis}}}"#);
            let export: GameExport = serde_json::from_str(&body).unwrap();
            assert_eq!(export.moves.as_deref(), Some("e4"));
            assert!(export.analysis.is_empty());
        }
    }

    #[test]
    fn game_export_bounds_caption_bytes_without_losing_the_judgment() {
        let caption = "♞".repeat(170) + "!!";
        assert_eq!(caption.len(), MAX_JUDGMENT_COMMENT_BYTES);
        let export: GameExport = serde_json::from_value(serde_json::json!({
            "id": "abcd1234", "moves": "e4 e5", "analysis": [
                {"eval": 0, "judgment": {"name": "Mistake", "comment": caption}},
                {"eval": 25, "judgment": {"name": "Blunder", "comment": format!("{caption}!")}}
            ]
        })).unwrap();
        assert_eq!(export.analysis[0].judgment.as_ref().unwrap().comment.as_deref(), Some(caption.as_str()));
        let oversized = &export.analysis[1];
        assert_eq!(oversized.score, Some(ArchivedScore::Centipawns(25)));
        let judgment = oversized.judgment.as_ref().unwrap();
        assert_eq!(judgment.name, "Blunder");
        assert_eq!(judgment.comment, None);
    }

    #[test]
    fn game_export_preserves_clock_positions_when_optional_data_is_bad() {
        let export: GameExport = serde_json::from_str(r#"{
            "id":"abcd1234","moves":"e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6",
            "clocks":[4294967295,-1,2980,null,0,1.5,"2970",4294967296]
        }"#).unwrap();
        assert_eq!(export.clocks, [Some(u32::MAX), None, Some(2980), None, Some(0), None, None, None]);
        for clocks in ["null", "{}", "30"] {
            let body = format!(r#"{{"id":"abcd1234","moves":"e4","clocks":{clocks}}}"#);
            let export: GameExport = serde_json::from_str(&body).unwrap();
            assert_eq!(export.moves.as_deref(), Some("e4"));
            assert!(export.clocks.is_empty());
        }
    }

    #[test]
    fn parses_opponent_gone_event() {
        let json = r#"{"type":"opponentGone","gone":true,"claimWinInSeconds":8}"#;
        let msg: GameStreamMessage = serde_json::from_str(json).unwrap();
        match msg {
            GameStreamMessage::Gone(gone) => {
                assert!(gone.gone);
                assert_eq!(gone.claim_win_in_seconds, Some(8));
            }
            _ => panic!("expected Gone variant"),
        }
    }

    #[test]
    fn chat_events_parse_with_their_room_author_and_text() {
        let json =
            r#"{"type":"chatLine","room":"player","username":"opponent","text":"gg"}"#;
        let msg: GameStreamMessage = serde_json::from_str(json).unwrap();
        assert_eq!(msg, GameStreamMessage::Chat(ChatLine {
            room: ChatRoom::Player, username: "opponent".into(), text: "gg".into(),
        }));
        let json = r#"{"type":"chatLine","room":"spectator","username":"Kenneth","text":"Good luck"}"#;
        let msg: GameStreamMessage = serde_json::from_str(json).unwrap();
        assert!(matches!(msg, GameStreamMessage::Chat(ChatLine { room: ChatRoom::Spectator, .. })));
        // Both the room and the text are required, and no other room exists.
        for json in [r#"{"type":"chatLine","username":"opponent","text":"gg"}"#,
                     r#"{"type":"chatLine","room":"player","username":"opponent"}"#,
                     r#"{"type":"chatLine","room":"team","username":"opponent","text":"gg"}"#] {
            assert!(serde_json::from_str::<GameStreamMessage>(json).is_err(), "{json}");
        }
    }
}
