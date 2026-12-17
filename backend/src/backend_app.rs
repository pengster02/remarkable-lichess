use crate::chat::{self, ChatPace, ChatPreset, PresetClaim, SentPresets};
use crate::credentials;
use crate::game::outcome::outcome;
use crate::game::replay::{
    cloud_first_move, replay_export, review_best_move, review_line_hash, ExportReplay, OpeningExplorerPosition,
};
use crate::game::session::{ChallengeRules, GameMemory, GameSession};
use crate::game::rules::{analysis_advance, analysis_position, replay_uci_game_from_position, starting_position, starts_from_own_position, supports_variant};
use crate::lichess::client::{
    board_stream_rejection, challenge_gone, challenge_response_reason, lichess_bad_request, is_auth_rejection, is_challenge_read_denial, is_departure_claim_refusal, is_missing_challenge_write, lichess_not_found,
    is_rate_limited, is_seek_already_open, is_too_many_downloads, is_unauthorized, http_retry_after, lichess_answered, router_base_url,
    outcome_unknown, seek_rating_range_error, user_facing_reason, DeclineReason, GameClock, LichessClient, CORRESPONDENCE_DAYS,
    PLAYING_LIST_LIMIT, TOO_MANY_DOWNLOADS_MESSAGE, TOO_MANY_DOWNLOADS_RETRY,
};
use crate::lichess::oauth;
use crate::lichess::models::{
    BoardChatLine, ChallengeResolution, ChallengeResult, ChallengeTerms, ChatLine, ChatRoom, EventGame, EventStreamMessage, GameStreamMessage,
    Account, ArchivedScore, ExportText, GameExport, GameMoveAnalysis, ChallengeListResponse, IncomingChallenge, ParticipantPerspective, PlayingGame, PlayingOpponent, PlayingResponse, Variant,
};
use crate::lichess::stream::parse_ndjson_line;
use crate::lichess::models::{AccountPreferences, GameHistoryFilters, HistoryGame, Perfs};
use crate::pgn_export::PgnGameId;
use crate::protocol::{
    BackendMessage, CachedHomeGames, ChallengeInfo, OutgoingChallenge, CreationRoutes, CloudEvaluationLine, FrontendMessage, FrontendRequest,
    GameAction, GameActionRequest, GameStreamFinish, HistoryCursor, HistoryGameSummary, HomeGamesWait, HomeRatingsWait,
    MoveAnalysis, OngoingGameSummary,
    OpeningDatabase, OpeningExplorerRequest, RatingRange, RatingSummary, ReadWaitReason, ReviewGameDetails,
    MoveRequest, OfferRequest, OpenChallengeQrCodes, OpponentDeparture, PairedEvent, PlayerStatusSummary,
    APP_VERSION, MSG_TYPE_BACKEND_TO_FRONTEND,
};
use crate::qr::QrMatrix;
use crate::variations::{self, ReviewVariations};
use appload_client::{AppLoadBackend, BackendReplier, Message, MSG_SYSTEM_NEW_COORDINATOR, MSG_SYSTEM_TERMINATE};
use async_trait::async_trait;
use shakmaty::{Color, Position};
use std::collections::{HashMap, HashSet, VecDeque};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, oneshot, Mutex, Notify};

type LineStream = Pin<Box<dyn futures_util::Stream<Item = String> + Send>>;
const STREAM_IDLE_TIMEOUT: Duration = Duration::from_secs(30);
// A sent challenge's stream stays quiet until the answer: Lichess writes only
// a blank keep-alive line every 50 s there (and Play drops a socket idle for 75 s).
const CHALLENGE_STREAM_IDLE_TIMEOUT: Duration = Duration::from_secs(75);
// lila's Rematches cache keeps an offer an hour after writing it.
const REMATCH_OFFER_LIFETIME: Duration = Duration::from_secs(60 * 60);
// Lichess answers a rematch accept before it creates the game (BotPlayer
// creates it about 100 ms later), so the game's stream may not exist yet.
const ACCEPTED_GAME_CREATION_WINDOW: Duration = Duration::from_secs(3);
const ACCEPTED_GAME_RETRY_DELAY: Duration = Duration::from_millis(250);
const MOVE_RECONCILIATION_TIMEOUT: Duration = Duration::from_secs(2);
const FINAL_POSITION_REFRESH_INTERVAL: Duration = Duration::from_secs(5);
// Lichess re-sends opponentGone every round tick (RoundSocket tickSeconds = 5)
// while the opponent is away, and sends no "back" for a Board or bot player
// who returns. A departure not refreshed within two ticks has ended. The
// router tests (test-endpoint builds only) wait out a shorter window.
#[cfg(not(feature = "test-endpoint"))]
const DEPARTURE_REFRESH_WINDOW: Duration = Duration::from_secs(12);
#[cfg(feature = "test-endpoint")]
const DEPARTURE_REFRESH_WINDOW: Duration = Duration::from_secs(4);
const START_SNAPSHOT_REFRESH_INTERVAL: Duration = Duration::from_secs(5);
// How long the first line of a game stream, which Lichess sends at once, is
// waited for when reading a game's rules.
const GAME_RULES_READ_TIMEOUT: Duration = Duration::from_secs(10);
// How soon after a board opens, and then how often while its clock may be
// running unseen (GameSession::needs_clock_start_probe), the playing list is
// read for the account's clock. The router tests wait out a shorter interval.
const SILENT_CLOCK_FIRST_PROBE: Duration = Duration::from_secs(2);
#[cfg(not(feature = "test-endpoint"))]
const SILENT_CLOCK_PROBE_INTERVAL: Duration = Duration::from_secs(20);
#[cfg(feature = "test-endpoint")]
const SILENT_CLOCK_PROBE_INTERVAL: Duration = Duration::from_secs(2);
const INITIAL_RECONNECT_DELAY: Duration = Duration::from_secs(1);
const CLOUD_QUEUE_CAPACITY: usize = 4;
const LICHESS_RATE_LIMIT_DELAY: Duration = Duration::from_secs(60);
const CLOUD_RATE_LIMIT_MESSAGE: &str = "Lichess is limiting cloud evaluations. Try again shortly.";
const SEEK_STILL_CLOSING: &str = "Lichess is still closing your last seek. Try again in a few seconds.";
// lila sends a blank line every 10 s on a seek's stream; a hang-up it has
// not seen by then shows on that write.
const SEEK_CLOSE_LAG: Duration = Duration::from_secs(15);
const HISTORY_RATE_LIMIT_MESSAGE: &str = "Lichess limited game history requests.";
const HISTORY_UNAVAILABLE_MESSAGE: &str = "Lichess game history is temporarily unavailable.";
const OPENING_RATE_LIMIT_MESSAGE: &str = "Lichess limited opening statistics requests.";
const GAME_EXPORT_RATE_LIMIT_MESSAGE: &str = "Lichess limited game export requests.";
const GAME_EXPORT_UNAVAILABLE_MESSAGE: &str = "Lichess game exports are temporarily unavailable. Try again shortly.";
// AppLoad sends JSON as one Unix socket record after the size header. Its
// 10 MiB protocol limit exceeds the measured Linux socket capacity (208 KiB).
// Reject before sending the header, since a failed body cannot be retried in place.
const MAX_APPLOAD_REPLY_BYTES: usize = 192 * 1024;
// Lowered at start when the socket's send buffer cannot hold that much.
static APPLOAD_REPLY_LIMIT: AtomicUsize = AtomicUsize::new(MAX_APPLOAD_REPLY_BYTES);

/// Widens the AppLoad socket's send buffer for the largest reply, and fits
/// the reply limit to the record the kernel then allows: on a 32-bit kernel
/// the default buffer is smaller than that reply. Call once AppLoad has
/// connected.
pub fn fit_replies_to_appload_socket() {
    // AppLoad passes its socket's path as the first argument.
    let Some(socket) = std::env::args().nth(1).and_then(|path| crate::appload_socket::appload_socket(&path)) else {
        log::warn!("no AppLoad socket found to fit replies to");
        return;
    };
    match crate::appload_socket::widen_send_buffer(socket, MAX_APPLOAD_REPLY_BYTES) {
        Ok(fits) if fits < MAX_APPLOAD_REPLY_BYTES => {
            log::warn!("the AppLoad socket holds replies of {fits} bytes at most");
            APPLOAD_REPLY_LIMIT.store(fits, Ordering::Relaxed);
        }
        Ok(_) => {}
        Err(error) => log::warn!("could not read the AppLoad socket's send buffer: {error}"),
    }
}
const MOVE_RATE_LIMIT_MESSAGE: &str = "Lichess is limiting moves. Wait before trying again.";
const GAME_ACTION_RATE_LIMIT_MESSAGE: &str = "Lichess is limiting game actions. Wait before trying again.";
const CHAT_RATE_LIMIT_MESSAGE: &str = "Lichess is limiting chat. Wait before trying again.";
const BOARD_BLITZ_MIN_ESTIMATE_SECONDS: u64 = 180;
// The starting times under a minute that lila's API challenge forms take
// (ApiConfig.clockLimitSeconds), which a whole number of minutes cannot name.
const SUB_MINUTE_CLOCK_LIMITS: [u32; 4] = [15, 30, 45, 90];
const BOARD_RAPID_MIN_ESTIMATE_SECONDS: u64 = 480;

struct StreamReconnectDelay {
    next: Duration,
    maximum: Duration,
    // The last attempt's end, on the monotonic clock and on the boot clock.
    last_attempt: Option<(Instant, Instant)>,
}

impl StreamReconnectDelay {
    fn new(maximum: Duration) -> Self {
        Self { next: INITIAL_RECONNECT_DELAY, maximum, last_attempt: None }
    }

    fn after_attempt(&mut self, received_for: Duration) -> Duration {
        // A fixed delay retries dead streams too quickly. Resetting at HTTP
        // 200 does the same when the server closes before delivering events.
        // A sleep since the last attempt (in its wait, or in the attempt that
        // failed at the wake, before the Wi-Fi was back) starts over too: a
        // long outage before it would otherwise leave the next try at the cap.
        let delay = if received_for >= STREAM_IDLE_TIMEOUT || self.last_attempt.is_some_and(slept_since) {
            INITIAL_RECONNECT_DELAY
        } else {
            self.next
        };
        self.next = (delay * 2).min(self.maximum);
        self.last_attempt = Some((Instant::now(), crate::boot_clock::now()));
        delay
    }
}

/// More boot-clock time than monotonic time since then: the tablet slept.
fn slept_since((at, by_boot_clock): (Instant, Instant)) -> bool {
    crate::boot_clock::now().saturating_duration_since(by_boot_clock) >= at.elapsed() + SLEEP_NOTICED
}

/// What a stream delivered, for the reconnect backoff.
#[derive(Default)]
struct StreamDelivery {
    received_for: Duration,
    // The connection or its last line, on the monotonic clock and on the
    // boot clock: a sleep before the first line counts too.
    last_line: Option<(Instant, Instant)>,
}

/// More boot-clock time than monotonic time since a line: the tablet slept.
const SLEEP_NOTICED: Duration = Duration::from_secs(2);

impl StreamDelivery {
    fn connected() -> Self {
        Self { received_for: Duration::ZERO, last_line: Some((Instant::now(), crate::boot_clock::now())) }
    }

    fn line(&mut self, connected_at: Instant) {
        self.received_for = connected_at.elapsed();
        self.last_line = Some((Instant::now(), crate::boot_clock::now()));
    }

    /// A stream the tablet slept on after its last line was lost to the
    /// sleep, not to Lichess, and counts as one that lasted: otherwise each
    /// short wake doubles the delay, and events after the next wake come
    /// up to the cap late.
    fn received_for(&self) -> Duration {
        match self.last_line {
            Some(line) if slept_since(line) => self.received_for.max(STREAM_IDLE_TIMEOUT),
            _ => self.received_for,
        }
    }
}

// Keep the optional lookup's wait across Boards. A per-Board wait lets a switch
// repeat the 429, and sharing the stream's wait could delay live updates.
#[derive(Clone, Default)]
struct BoardReadCooldowns {
    stream: HeaderRetryCooldown,
    player_statuses: HeaderRetryCooldown,
    // Home's wait on the playing list, which the silent clock-start probe
    // reads too: the same route, so the same wait.
    playing: HeaderRetryCooldown,
}

// Home and sign-in share the same profile route. Independent waits let one
// repeat the other's request early, and a global gate would also interrupt Board work.
#[derive(Default)]
struct AccountProfile {
    read_lock: Mutex<()>,
    cooldown: std::sync::Mutex<ProfileWaits>,
}

// Lichess limits /api/account per user (Limiters.apiMe), so a rate limit met
// by a known account holds that account only, under any token, and another
// account's leaves it in place. One met before the account is known (a
// sign-in), and an outage, hold every sign-in.
#[derive(Default)]
struct ProfileWaits {
    everyone: Option<RetryWait>,
    accounts: HashMap<String, RetryWait>,
    // The account limited last, which a reloaded sign-in screen is told of.
    last_account: Option<String>,
}

#[derive(Clone)]
struct ProfileWait {
    wait: RetryWait,
    // The account the wait holds alone, if it does.
    account: Option<String>,
}

#[derive(Clone, Copy)]
enum SignInWaitFor {
    // A sign-in not yet verified: its account is unknown, so only a wait that
    // holds everyone applies here. verify_sign_in checks an account's own.
    NewSignIn,
    // A reloaded sign-in screen is told of any wait: it most likely retries
    // the account that met it.
    Screen,
}

enum AccountProfileError {
    // The wait, and whether it holds only the account that met it.
    CoolingDown(RetryWait, bool),
    Read(anyhow::Error),
}

impl AccountProfile {
    // `account` is the account the read is for, if it is known yet.
    fn pending_cooldown(&self, account: Option<&str>) -> Option<RetryWait> {
        self.pending_hold(account).map(|held| held.wait)
    }

    // A wait that holds everyone comes first: it names no account.
    fn pending_hold(&self, account: Option<&str>) -> Option<ProfileWait> {
        let waits = self.cooldown.lock().expect("profile retry lock poisoned");
        let live = |wait: &RetryWait| wait.remaining_duration().is_some();
        waits.everyone.filter(live).map(|wait| ProfileWait { wait, account: None }).or_else(|| {
            let account = account?;
            waits.accounts.get(account).copied().filter(live)
                .map(|wait| ProfileWait { wait, account: Some(account.to_owned()) })
        })
    }

    fn pending_wait(&self) -> Option<ProfileWait> {
        let last = self.cooldown.lock().expect("profile retry lock poisoned").last_account.clone();
        self.pending_hold(last.as_deref())
    }

    // Whether a pending rate limit holds some account alone.
    fn holds_an_account(&self) -> bool {
        self.cooldown.lock().expect("profile retry lock poisoned").accounts.values()
            .any(|wait| wait.remaining_duration().is_some())
    }

    // The read runs in its own task, so a sign-out or switch that aborts the
    // caller after Lichess has answered still keeps the wait it named.
    async fn read(self: &Arc<Self>, client: &LichessClient, account: Option<&str>) -> Result<Account, AccountProfileError> {
        let (profile, client, account) = (self.clone(), client.clone(), account.map(str::to_owned));
        tokio::spawn(async move { profile.read_now(&client, account.as_deref()).await }).await
            .unwrap_or_else(|error| Err(AccountProfileError::Read(anyhow::anyhow!("account read stopped: {error}"))))
    }

    async fn read_now(&self, client: &LichessClient, account: Option<&str>) -> Result<Account, AccountProfileError> {
        let _guard = self.read_lock.lock().await;
        if let Some(held) = self.pending_hold(account) {
            return Err(AccountProfileError::CoolingDown(held.wait, held.account.is_some()));
        }
        match client.get_account().await {
            Ok(read) => Ok(read),
            Err(error) => {
                let Some(wait) = RetryWait::after_error(&error) else {
                    return Err(AccountProfileError::Read(error));
                };
                let account = account.filter(|_| wait.reason == ReadWaitReason::RateLimited);
                let mut waits = self.cooldown.lock().expect("profile retry lock poisoned");
                match account {
                    Some(account) => {
                        waits.accounts.retain(|_, held| held.remaining_duration().is_some());
                        waits.accounts.insert(account.to_owned(), wait);
                        waits.last_account = Some(account.to_owned());
                    }
                    None => waits.everyone = Some(wait),
                }
                Err(AccountProfileError::CoolingDown(wait, account.is_some()))
            }
        }
    }
}

struct GameStream {
    game_id: String,
    task: tokio::task::JoinHandle<()>,
    // An account-wide cache could outlive the attachment. Keeping the finished
    // session in the live slot would also keep it visible to game actions.
    finished_board: Arc<OnceLock<Box<str>>>,
    // Whether Lichess shows this game's player chat (RoundGame.hasChat): not
    // in an arena, Swiss or simul game, which use the event's chat, nor
    // against the computer. Set once the snapshot names the game's kind.
    player_chat: Arc<AtomicBool>,
    // The opponent's chat read after the end, once the stream has closed.
    after_game_chat: AfterGameChat,
}

/// The task that reads a finished game's chat, stopped with its board.
#[derive(Clone, Default)]
struct AfterGameChat(Arc<std::sync::Mutex<Option<tokio::task::JoinHandle<()>>>>);

impl AfterGameChat {
    fn start(&self, task: impl Future<Output = ()> + Send + 'static) {
        let handle = tokio::spawn(task);
        if let Some(earlier) = self.0.lock().expect("after-game chat lock poisoned").replace(handle) {
            earlier.abort();
        }
    }

    /// Joined, as abort alone lets a read already answered still send its
    /// lines after the board, or the account, has changed.
    async fn stop(&self) {
        let task = self.0.lock().expect("after-game chat lock poisoned").take();
        if let Some(mut task) = task {
            abort_task(&mut task).await;
        }
    }
}

/// Lichess closes a game's stream at the end (lila GameStateStream stops at
/// FinishGame) while its players can still chat: the gaps between reads of
/// the game's chat after that, two minutes in all.
const AFTER_GAME_CHAT_GAPS: [Duration; 6] = [
    Duration::from_secs(3), Duration::from_secs(4), Duration::from_secs(8),
    Duration::from_secs(15), Duration::from_secs(30), Duration::from_secs(60),
];

/// The lines of a chat read that the last read lacked. Lichess keeps a
/// game's latest lines only, so the two reads overlap where the end of the
/// last meets the start of this one; a line said again is new.
fn new_chat_lines<'a>(seen: &[BoardChatLine], lines: &'a [BoardChatLine]) -> &'a [BoardChatLine] {
    let overlap = (0..=lines.len().min(seen.len())).rev()
        .find(|&shared| seen.ends_with(&lines[..shared]))
        .unwrap_or(0);
    &lines[overlap..]
}

/// Where the game stream's own player-room lines end in a chat read: the
/// longest run of the stream's latest lines found in the read, at its latest
/// place. None when no line matches.
/// Lichess's own lines are left out on both sides: the stream shows notices
/// Lichess never keeps ("Black + 15 seconds", a takeback proposed), which a
/// read cannot have.
fn after_stream_lines(shown: &[BoardChatLine], lines: &[BoardChatLine]) -> Option<usize> {
    let said = |line: &&BoardChatLine| line.user != LICHESS_CHAT_USER;
    let shown: Vec<&BoardChatLine> = shown.iter().filter(said).collect();
    let (at, read): (Vec<usize>, Vec<&BoardChatLine>) =
        lines.iter().enumerate().filter(|(_, line)| said(line)).unzip();
    (1..=shown.len().min(read.len())).rev().find_map(|run| {
        let tail = &shown[shown.len() - run..];
        read.windows(run).rposition(|window| window == tail).map(|start| at[start + run - 1] + 1)
    })
}

/// Who Lichess's own notices in a game chat are from.
const LICHESS_CHAT_USER: &str = "lichess";

/// How long the end waits for a mid-game board's read as it opened.
const CHAT_BEFORE_BOARD_WAIT: Duration = Duration::from_secs(2);
// The reads of the chat as a board opened mid-game, and the pause between
// two when Lichess named no wait.
const CHAT_BEFORE_BOARD_TRIES: usize = 3;
const CHAT_BEFORE_BOARD_RETRY: Duration = Duration::from_secs(5);

/// How many of the game stream's latest player-room lines are kept to find
/// where they end in the first chat read.
const STREAM_CHAT_KEPT: usize = 16;

/// What a finished game's chat is read for after its stream closed.
struct AfterGameChatRead {
    client: LichessClient,
    game_id: String,
    opponent_id: String,
    opponent_name: Option<String>,
    player_id: String,
    presets: SentPresets,
    credential_rejected: Arc<AtomicBool>,
    // The game stream's latest player-room lines, user IDs lowercased.
    shown: Vec<BoardChatLine>,
    // Whether the stream was there from the start, so no line came before
    // it: one opened mid-game cannot tell earlier lines from new ones.
    from_start: bool,
    // For a board opened mid-game, the chat as it opened, when read.
    before_board: Option<Vec<BoardChatLine>>,
    // The account's wait on chat reads (AccountGames::chat_read_wait).
    read_wait: HeaderRetryCooldown,
}

/// The chat as a board opened mid-game, which tells the lines said before
/// it from those after it at the end. A read that has to wait out the
/// account's limit, or that failed on the way, is made once the wait runs
/// out (or a few seconds later): a game that ends after it still has it,
/// where giving up would leave nothing at the end to take as new. Lichess
/// refusing the token or the game ends the reads; so does the game's end,
/// which drops the task.
async fn read_chat_before_board(
    client: LichessClient,
    game_id: String,
    read_wait: HeaderRetryCooldown,
) -> Option<Vec<BoardChatLine>> {
    for attempt in 0..CHAT_BEFORE_BOARD_TRIES {
        let pause = if attempt == 0 { Duration::ZERO } else { CHAT_BEFORE_BOARD_RETRY };
        crate::wake_timer::sleep(read_wait.remaining().unwrap_or(pause)).await;
        match client.game_chat(&game_id).await {
            Ok(lines) => return Some(lines),
            Err(error) => {
                log::info!("game {game_id}'s chat unread as the board opened: {error}");
                read_wait.start_wait(&error);
                if is_auth_rejection(&error) || lichess_not_found(&error) || lichess_bad_request(&error) {
                    return None;
                }
            }
        }
    }
    None
}

/// Shows the opponent's chat lines the game stream did not, as it closed at
/// the end (lila stops at FinishGame, with lines said meanwhile still
/// queued, or the end came while the stream was down), and confirms a
/// preset of ours whose answer was lost, as the stream did. A failed read
/// is tried again at the next; a refused token or a rate limit ends them.
async fn follow_after_game_chat(
    read: AfterGameChatRead,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
) {
    let AfterGameChatRead {
        client, game_id, opponent_id, opponent_name, player_id, presets, credential_rejected, shown, from_start,
        before_board, read_wait,
    } = read;
    let mut seen: Option<Vec<BoardChatLine>> = None;
    let mut gaps = AFTER_GAME_CHAT_GAPS.into_iter();
    let window_end = crate::boot_clock::now() + AFTER_GAME_CHAT_GAPS.iter().sum::<Duration>();
    loop {
        // A wait Lichess asked is waited out, unless it outlasts the window.
        if let Some(left) = read_wait.remaining() {
            if crate::boot_clock::now() + left > window_end {
                return;
            }
            crate::wake_timer::sleep(left).await;
        }
        match client.game_chat(&game_id).await {
            Ok(lines) => {
                // The first read: what follows the stream's own lines, or all
                // of it when the stream showed none from the start. With no
                // line of the stream's there, a board opened mid-game takes
                // what followed its read as it opened; without that read (or
                // with lines deleted), nothing is taken as new.
                let after_open = || before_board.as_ref()
                    .map_or(lines.len(), |before| lines.len() - new_chat_lines(before, &lines).len());
                let new_from = match &seen {
                    Some(seen) => lines.len() - new_chat_lines(seen, &lines).len(),
                    None if shown.is_empty() && from_start => 0,
                    None => after_stream_lines(&shown, &lines).unwrap_or_else(after_open),
                };
                for (index, line) in lines.iter().enumerate() {
                    // The read names the author by user ID, the stream by name.
                    let username = opponent_name.clone().filter(|name| name.eq_ignore_ascii_case(&line.user))
                        .unwrap_or_else(|| line.user.clone());
                    let line = ChatLine { room: ChatRoom::Player, username, text: line.text.clone() };
                    // Our own line confirms a preset wherever it is: only one
                    // not yet logged as sent is reported.
                    let reply = match chat::own_preset(&line, &player_id) {
                        Some(preset) => presets.confirm(&game_id, preset).then(|| {
                            BackendMessage::ChatSent { game_id: game_id.clone(), text: preset.text().to_owned() }
                        }),
                        None if index >= new_from => chat::opponent_line(&game_id, &line, Some(&opponent_id)),
                        None => None,
                    };
                    if let Some(reply) = reply {
                        send_locked(&replier, &write_lock, &reply);
                    }
                }
                seen = Some(lines);
            }
            Err(error) if is_unauthorized(&error) => {
                report_account_rejection(&replier, &credential_rejected);
                return;
            }
            Err(error) => {
                log::info!("game {game_id}'s chat unread after the end: {error}");
                read_wait.start_wait(&error);
            }
        }
        // The window counts the time the tablet slept: a read at a wake past
        // it is the last.
        if crate::boot_clock::now() >= window_end {
            return;
        }
        let Some(gap) = gaps.next() else { return };
        crate::wake_timer::sleep(gap).await;
    }
}

// An idle timeout restarts on keepalives. Applying deltas before gameFull would reuse a previous connection's board.
// Its deadlines are on the boot clock.
enum GameStreamReadiness {
    AwaitingSnapshot(Instant),
    Ready(Option<Instant>),
}

impl GameStreamReadiness {
    fn read_timeout(&self, now: Instant) -> Duration {
        let deadline = match *self {
            Self::AwaitingSnapshot(deadline) => Some(deadline),
            Self::Ready(deadline) => deadline,
        };
        deadline.map_or(STREAM_IDLE_TIMEOUT, |deadline| deadline.saturating_duration_since(now))
    }

    fn schedule_resync(&mut self, now: Instant) {
        // Waiting for socket expiry stalls stale boards. Reopening immediately interrupts recoverable streams.
        if let Self::Ready(deadline) = self {
            deadline.get_or_insert(now + MOVE_RECONCILIATION_TIMEOUT);
        }
    }

    fn accept_state(&mut self, awaiting_start: bool, now: Instant) {
        if awaiting_start {
            // Start can go unannounced on this stream. Waiting for a move
            // blocks White, and reopening immediately can churn the endpoint.
            if !matches!(self, Self::Ready(Some(_))) {
                *self = Self::Ready(Some(now + START_SNAPSHOT_REFRESH_INTERVAL));
            }
        } else {
            *self = Self::Ready(None);
        }
    }
}

struct AccountStream {
    task: tokio::task::JoinHandle<()>,
    challenge_refresh: mpsc::Sender<()>,
    challenge_list: Arc<std::sync::Mutex<ChallengeList>>,
    challenge_read_denied: Arc<AtomicBool>,
    home_games: Arc<AccountGames>,
    ratings: Arc<std::sync::Mutex<Vec<RatingSummary>>>,
    // Each sign-in owns its own flag. A shared flag can invalidate a replacement,
    // and a username cannot distinguish successive sign-ins to the same account.
    credential_rejected: Arc<AtomicBool>,
    challenge_declines: Arc<ChallengeDeclines>,
}

// Lichess names a decline's reason on the account stream, not on the
// challenge's own stream, and either can arrive first. The latest few wait
// here for the challenge that is awaiting its answer.
#[derive(Default)]
struct ChallengeDeclines {
    reasons: std::sync::Mutex<VecDeque<(String, String)>>,
    recorded: Notify,
    // Challenges the player is withdrawing from the tablet: their own stream
    // then ends as canceled, which is the player's doing, not Lichess's.
    withdrawn: std::sync::Mutex<VecDeque<String>>,
}

const KEPT_DECLINE_REASONS: usize = 8;
const MAX_DECLINE_REASON_CHARS: usize = 200;
// A challenge's own stream ends first when the account stream is slower, or down.
const DECLINE_REASON_WAIT: Duration = Duration::from_secs(1);

impl ChallengeDeclines {
    fn mark_withdrawn(&self, id: &str, withdrawn: bool) {
        let mut kept = self.withdrawn.lock().expect("withdrawn challenges lock poisoned");
        kept.retain(|kept| kept != id);
        if withdrawn {
            if kept.len() == KEPT_DECLINE_REASONS {
                kept.pop_front();
            }
            kept.push_back(id.to_owned());
        }
    }

    fn withdrawn_here(&self, id: &str) -> bool {
        self.withdrawn.lock().expect("withdrawn challenges lock poisoned").iter().any(|kept| kept == id)
    }

    fn record(&self, id: &str, reason: &str) {
        let reason = reason.split_whitespace().collect::<Vec<_>>().join(" ");
        if reason.is_empty() {
            return;
        }
        let reason: String = reason.chars().take(MAX_DECLINE_REASON_CHARS).collect();
        let mut reasons = self.reasons.lock().expect("decline reasons lock poisoned");
        reasons.retain(|(kept, _)| kept != id);
        if reasons.len() == KEPT_DECLINE_REASONS {
            reasons.pop_front();
        }
        reasons.push_back((id.to_owned(), reason));
        drop(reasons);
        self.recorded.notify_waiters();
    }

    fn take(&self, id: &str) -> Option<String> {
        let mut reasons = self.reasons.lock().expect("decline reasons lock poisoned");
        let index = reasons.iter().position(|(kept, _)| kept == id)?;
        reasons.remove(index).map(|(_, reason)| reason)
    }

    async fn wait_for(&self, id: &str, wait: Duration) -> Option<String> {
        let deadline = tokio::time::Instant::now() + wait;
        loop {
            // Registered before looking, so a reason recorded in between still wakes us.
            let recorded = self.recorded.notified();
            tokio::pin!(recorded);
            recorded.as_mut().enable();
            if let Some(reason) = self.take(id) {
                return Some(reason);
            }
            if tokio::time::timeout_at(deadline, recorded).await.is_err() {
                return self.take(id);
            }
        }
    }
}

// Lichess's reason is its fixed sentence for the one the friend picked, in
// the account's language (lila JsonView), quoted as the friend's answer.
fn declined_message(username: &str, reason: Option<String>) -> String {
    match reason {
        Some(reason) => format!("Declined: \u{201c}{reason}\u{201d}"),
        None => format!("{username} declined the challenge."),
    }
}

// Lichess keeps a correspondence challenge open without the stream, and
// lists it on Home; a real-time one goes offline soon after its stream
// closes, still acceptable, so the tablet withdraws it (withdraw_lost_challenge).
/// `listed`: Home can list the challenge, which a token without
/// challenge:read cannot read.
fn challenge_connection_lost_message(correspondence: bool, listed: bool) -> &'static str {
    if correspondence && listed {
        "Lost the connection. The challenge stays open on Lichess; Home lists it, where you can withdraw it."
    } else if correspondence {
        "Lost the connection. The challenge stays open on lichess.org, where you can withdraw it."
    } else {
        "Lost the challenge connection. It is withdrawn once Lichess can be reached, unless the game started."
    }
}

// Capture the sign-in's shared state. Looking up the current account can mutate
// a replacement, and Board-local state cannot update Home or sign out.
struct BoardStreamAccount {
    player_id: String,
    home_games: Arc<AccountGames>,
    credential_rejected: Arc<AtomicBool>,
    game_memory: GameMemories,
    chat_presets: SentPresets,
}

// What Lichess keeps for each recent game but never streams (see
// GameSession::memory), per account: the board that learned it is dropped
// when the player leaves the game or the screen reloads.
#[derive(Clone, Default)]
struct GameMemories(
    Arc<std::sync::Mutex<VecDeque<(String, GameMemory)>>>,
    // Answers to requests sent from boards since left, for the next board
    // of their game, per account.
    Arc<std::sync::Mutex<VecDeque<(String, String, LeftOutcome)>>>,
);

const REMEMBERED_GAMES: usize = 16;

/// What Lichess took from a request sent on a board since left, that a
/// board of the game opened since, or the next, must hold to as that board
/// would have: Lichess streams none of it before the next move, or at once.
#[derive(Clone, Debug, PartialEq)]
enum LeftOutcome {
    /// A move answered, or whose answer was lost, from `expected_moves`.
    MaybePlayed { expected_moves: String },
    /// A takeback offered or accepted at `asked_at_ply`, answered or lost.
    TakebackSent { asked_at_ply: usize },
    /// The opponent's offer declined at `moves`: one they make later is
    /// another offer (Lichess clears an offer with the next move).
    DrawDeclined { moves: String },
    Berserked,
}

/// Takes up `outcome` on a board of its game; true when the board shown changes.
fn learn_left_outcome(game: &mut GameSession, outcome: &LeftOutcome) -> bool {
    if game.state.status != "started" || game.awaiting_final_position() {
        return false;
    }
    match outcome {
        // A board that shows the move needs no wait for it.
        LeftOutcome::MaybePlayed { expected_moves } => {
            if game.state.moves == *expected_moves {
                game.mark_move_unseen();
            }
            false
        }
        LeftOutcome::TakebackSent { asked_at_ply } => { game.mark_takeback_sent(*asked_at_ply); false }
        LeftOutcome::DrawDeclined { moves } => {
            let answered = game.state.moves == *moves;
            if answered {
                game.mark_draw_declined();
            }
            answered
        }
        LeftOutcome::Berserked => { game.mark_berserked(); true }
    }
}

impl GameMemories {
    fn note_left(&self, account_id: &str, game_id: &str, outcome: LeftOutcome) {
        let mut left = self.1.lock().expect("game memory lock poisoned");
        if left.len() == REMEMBERED_GAMES {
            left.pop_front();
        }
        left.push_back((account_id.to_owned(), game_id.to_owned(), outcome));
    }

    fn take_left(&self, account_id: &str, game_id: &str) -> Vec<LeftOutcome> {
        let mut left = self.1.lock().expect("game memory lock poisoned");
        let mut taken = Vec::new();
        left.retain(|(account, game, outcome)| {
            let ours = account == account_id && game == game_id;
            if ours {
                taken.push(outcome.clone());
            }
            !ours
        });
        taken
    }

    fn remember(&self, account_id: &str, memory: GameMemory) {
        let mut games = self.0.lock().expect("game memory lock poisoned");
        games.retain(|(account, kept)| !(account == account_id && kept.game_id == memory.game_id));
        if games.len() == REMEMBERED_GAMES {
            games.pop_front();
        }
        games.push_back((account_id.to_owned(), memory));
    }

    fn recall(&self, account_id: &str, game_id: &str) -> Option<GameMemory> {
        self.0.lock().expect("game memory lock poisoned").iter()
            .find(|(account, kept)| account == account_id && kept.game_id == game_id)
            .map(|(_, kept)| kept.clone())
    }
}

#[derive(Default)]
struct AccountGames {
    list: std::sync::Mutex<HomeGameList>,
    finish_observed: Notify,
    // Challenges this sign-in accepted, by game id, when Lichess said so.
    accepted_at: std::sync::Mutex<HashMap<String, Instant>>,
    // The account's takeback preference (lila Pref.Takeback 1-3), 0 until
    // read; read once per sign-in, as boards open after it.
    takeback_preference: std::sync::atomic::AtomicU8,
    // The rules of challenges the account was sent, by game id (a challenge's
    // id is its game's). gameFull leaves them out; newest last, bounded.
    challenge_rules: std::sync::Mutex<VecDeque<(String, ChallengeRules)>>,
    // Games whose rules were read from Lichess's game stream this sign-in
    // (read_game_rules), so a reconnect does not read them again.
    rules_read: std::sync::Mutex<VecDeque<String>>,
    // Arenas read as made without berserk, by tournament id.
    arenas_without_berserk: std::sync::Mutex<HashSet<String>>,
    // Arena games to read their tournament for, as (game, tournament): a
    // board asks too, since lila keeps only the last 32 announcements of the
    // account stream's connect burst, which leads with clock games.
    arena_reads: std::sync::OnceLock<mpsc::Sender<(String, String)>>,
    // Lichess refused add-time for want of challenge:write: a pasted token
    // may hold only board:play. Scopes alone can miss other grants.
    give_time_denied: std::sync::atomic::AtomicBool,
    // The wait Lichess last asked of the account's game chat reads: a board
    // opened mid-game skips its read while it runs, and the reads after the
    // end wait it out within their two minutes.
    chat_read_wait: HeaderRetryCooldown,
}

const KEPT_CHALLENGE_RULES: usize = 32;

impl AccountGames {
    fn record_challenge_rules(&self, id: &str, rules: ChallengeRules) {
        let mut kept = self.challenge_rules.lock().expect("challenge rules lock poisoned");
        kept.retain(|(kept_id, _)| kept_id != id);
        if rules != ChallengeRules::default() {
            kept.push_back((id.to_owned(), rules));
            while kept.len() > KEPT_CHALLENGE_RULES {
                kept.pop_front();
            }
        }
    }

    /// Claims the one read of a game's rules: false once claimed.
    fn claim_rules_read(&self, id: &str) -> bool {
        let mut read = self.rules_read.lock().expect("rules read lock poisoned");
        if read.iter().any(|known| known == id) {
            return false;
        }
        if read.len() == KEPT_CHALLENGE_RULES {
            read.pop_front();
        }
        read.push_back(id.to_owned());
        true
    }

    /// A read that failed or was cut off is tried again at the board's next
    /// start.
    fn release_rules_read(&self, id: &str) {
        self.rules_read.lock().expect("rules read lock poisoned").retain(|known| known != id);
    }

    fn arena_refuses_berserk(&self, tournament_id: &str) -> bool {
        self.arenas_without_berserk.lock().expect("arena lock poisoned").contains(tournament_id)
    }

    /// Asks for an arena's berserk rule, read once per arena and sign-in.
    fn read_arena(&self, game_id: &str, tournament_id: &str) {
        if let Some(reads) = self.arena_reads.get() {
            let _ = reads.try_send((game_id.to_owned(), tournament_id.to_owned()));
        }
    }

    fn challenge_rules(&self, id: &str) -> ChallengeRules {
        self.challenge_rules.lock().expect("challenge rules lock poisoned").iter()
            .find(|(kept_id, _)| kept_id == id).map(|(_, rules)| *rules).unwrap_or_default()
    }

    fn takeback_preference(&self) -> Option<u8> {
        Some(self.takeback_preference.load(Ordering::Relaxed)).filter(|value| *value != 0)
    }

    fn has_finished(&self, id: &str) -> bool {
        self.list.lock().expect("home game list lock poisoned").has_finished(id)
    }

    fn record_accept(&self, id: &str, now: Instant) {
        let mut accepted = self.accepted_at.lock().expect("accepted game lock poisoned");
        accepted.retain(|_, at| now.saturating_duration_since(*at) < ACCEPTED_GAME_CREATION_WINDOW);
        accepted.insert(id.to_owned(), now);
    }

    // A game Lichess may still be creating after accepting its challenge.
    fn may_be_starting(&self, id: &str, now: Instant) -> bool {
        self.accepted_at.lock().expect("accepted game lock poisoned").get(id)
            .is_some_and(|at| now.saturating_duration_since(*at) < ACCEPTED_GAME_CREATION_WINDOW)
    }
}

// The account owns the last read. A screen-local cache misses reloads, and
// persisting it on disk would retain game data after sign-out.
#[derive(Default)]
struct HomeGameList {
    snapshot: Option<HomeGameSnapshot>,
    previews: Vec<HomeGamePreview>,
    // A bounded finish record survives Board teardown. Session-only data misses late
    // account events, while a second cache could expire the same game at a different time.
    finished: VecDeque<FinishedHomeGame>,
    // Games paired from an open seek (source lobby or pool), for the result
    // card's New opponent. gameFull has no source; the account's list and
    // gameStart do, and a resumed game may have only one of them.
    seek_games: VecDeque<String>,
    event_games: VecDeque<(String, PairedEvent)>,
}

struct FinishedHomeGame {
    id: String,
    aborted: bool,
    // gameFinish's status and winner, for a board Lichess then refuses.
    result: Option<(String, crate::lichess::models::GameWinner)>,
    // Partial repeats must preserve known mode. Using just the latest event
    // loses casual exclusions; a separate mode cache could expire independently.
    rated: Option<bool>,
}

struct FinishObservation {
    first: bool,
    metadata_changed: bool,
    aborted: bool,
    rated: Option<bool>,
}

// Every time in the list comes from crate::boot_clock, so that ages count
// time the tablet slept.
struct HomeGameSnapshot {
    requested_at: Instant,
    received_at: Instant,
    games: Vec<OngoingGameSummary>,
}

struct HomeGamePreview {
    // Order replays by attachment, and age the clock from receipt. Receipt
    // order can revive older data, while attachment time over-ages delayed clocks.
    replay_requested_at: Option<Instant>,
    received_at: Instant,
    game: OngoingGameSummary,
}

impl HomeGamePreview {
    fn observed_after(&self) -> Instant {
        self.replay_requested_at.unwrap_or(self.received_at)
    }
}

fn fill_home_preview_details(game: &mut OngoingGameSummary, known: &OngoingGameSummary) {
    // Sparse events still own the turn and deadline. Replacing the whole row loses
    // opponent details; copying every absent field can revive an expired clock.
    if game.opponent_name.is_none() {
        game.opponent_name.clone_from(&known.opponent_name);
    }
    if game.opponent_rating.is_none() {
        game.opponent_rating = known.opponent_rating;
    }
    if game.board_supported.is_none() {
        game.board_supported = known.board_supported;
        game.board_unavailable_reason.clone_from(&known.board_unavailable_reason);
    }
    // Side and speed never change within a game. The position and last move
    // belong to the event: copying them would pair an old board with a new turn.
    if game.color.is_none() {
        game.color.clone_from(&known.color);
    }
    if game.speed.is_none() {
        game.speed.clone_from(&known.speed);
    }
}

impl HomeGameList {
    fn record(&mut self, requested_at: Instant, received_at: Instant, games: Vec<OngoingGameSummary>) -> Vec<OngoingGameSummary> {
        self.previews.retain(|preview| preview.observed_after() > requested_at
            && (preview.replay_requested_at.is_some()
                || !games.iter().any(|listed| listed.game_id == preview.game.game_id)));
        let games: Vec<_> = games.into_iter().filter(|game| !self.has_finished(&game.game_id)).collect();
        self.snapshot = Some(HomeGameSnapshot { requested_at, received_at, games: games.clone() });
        self.include_previews(games, received_at)
    }

    fn record_preview(&mut self, attachment_requested_at: Instant, received_at: Instant,
        mut game: OngoingGameSummary, previously_announced: bool,
    ) -> Option<OngoingGameSummary> {
        if self.has_finished(&game.game_id) {
            return None;
        }
        let existing = self.previews.iter().position(|preview| preview.game.game_id == game.game_id);
        let listed = self.snapshot.as_ref().and_then(|snapshot| {
            snapshot.games.iter().find(|listed| listed.game_id == game.game_id)
        });
        let replay_requested_at = (previously_announced || listed.is_some() || existing.is_some()).then_some(attachment_requested_at);
        if replay_requested_at.is_some()
            && (self.snapshot.as_ref().is_some_and(|snapshot| snapshot.requested_at >= attachment_requested_at)
                || existing.is_some_and(|index| self.previews[index].observed_after() >= attachment_requested_at))
        {
            return None;
        }
        if let Some(index) = existing {
            fill_home_preview_details(&mut game, &self.previews[index].game);
        }
        if let Some(listed) = listed {
            fill_home_preview_details(&mut game, listed);
        }
        let preview = HomeGamePreview { replay_requested_at, received_at, game: game.clone() };
        if let Some(index) = existing {
            self.previews[index] = preview;
        } else {
            // Match the list limit. Finish notifications can be missed, while
            // removing every preview on reconnect would discard usable data.
            if self.previews.len() == 50 {
                self.previews.remove(0);
            }
            self.previews.push(preview);
        }
        Some(game)
    }

    fn has_finished(&self, id: &str) -> bool {
        self.finished_game(id).is_some()
    }

    fn note_event(&mut self, id: &str, event: Option<PairedEvent>) {
        if let Some(event) = event.filter(|_| self.paired_event(id).is_none()) {
            if self.event_games.len() == 128 {
                self.event_games.pop_front();
            }
            self.event_games.push_back((id.to_owned(), event));
        }
    }

    fn note_source(&mut self, id: &str, source: Option<&str>) {
        if let Some(event) = source.and_then(PairedEvent::from_source) {
            self.note_event(id, Some(event));
            return;
        }
        if !matches!(source, Some("lobby" | "pool")) || self.paired_by_seek(id) {
            return;
        }
        // The finish record's bound: a game ends long before 128 newer ones start.
        if self.seek_games.len() == 128 {
            self.seek_games.pop_front();
        }
        self.seek_games.push_back(id.to_owned());
    }

    fn paired_by_seek(&self, id: &str) -> bool {
        self.seek_games.iter().any(|known| known == id)
    }

    fn paired_event(&self, id: &str) -> Option<PairedEvent> {
        self.event_games.iter().find(|(known, _)| known == id).map(|(_, event)| *event)
    }

    fn finished_game(&self, id: &str) -> Option<&FinishedHomeGame> {
        self.finished.iter().find(|finished| finished.id == id)
    }

    fn note_finish_result(&mut self, id: &str, status: &str, winner: crate::lichess::models::GameWinner) {
        if let Some(finished) = self.finished.iter_mut().find(|finished| finished.id == id) {
            finished.result = Some((status.to_owned(), winner));
        }
    }

    fn finish(&mut self, id: &str, rated: Option<bool>, aborted: bool) -> FinishObservation {
        if let Some(previous) = self.finished.iter_mut().find(|finished| finished.id == id) {
            let rated = if rated == Some(false) { rated } else { previous.rated.or(rated) };
            let aborted = previous.aborted || aborted;
            let metadata_changed = aborted != previous.aborted ||
                (rated != previous.rated && (!aborted || rated == Some(false)));
            previous.aborted = aborted;
            previous.rated = rated;
            return FinishObservation { first: false, metadata_changed, aborted, rated };
        }
        if self.finished.len() == 128 {
            self.finished.pop_front();
        }
        self.finished.push_back(FinishedHomeGame { id: id.to_owned(), aborted, rated, result: None });
        if let Some(snapshot) = self.snapshot.as_mut() {
            snapshot.games.retain(|game| game.game_id != id);
        }
        self.previews.retain(|preview| preview.game.game_id != id);
        FinishObservation { first: true, metadata_changed: false, aborted, rated }
    }

    fn replay(&self, now: Instant) -> Option<CachedHomeGames> {
        if self.snapshot.is_none() && self.previews.is_empty() {
            return None;
        }
        let (received_at, games) = self.snapshot.as_ref()
            .map_or_else(|| (now, Vec::new()), |snapshot| (snapshot.received_at, snapshot.games.clone()));
        Some(CachedHomeGames {
            games: self.include_previews(games, now),
            // Replaying original times resets clocks. Wall time can jump when Wi-Fi returns.
            age_ms: now.saturating_duration_since(received_at).as_millis() as u64,
        })
    }

    fn include_previews(&self, mut games: Vec<OngoingGameSummary>, now: Instant) -> Vec<OngoingGameSummary> {
        // Listed rows' times date from the list; a preview's from its event.
        let listed_age_ms = self.snapshot.as_ref()
            .map_or(0, |snapshot| now.saturating_duration_since(snapshot.received_at).as_millis() as u64);
        let time_left = |game: &OngoingGameSummary| home_turn_time(game, game.correspondence_age_ms.unwrap_or(listed_age_ms));
        for preview in &self.previews {
            let mut game = preview.game.clone();
            let unmoved_deadline = game.unstarted_seconds_left.is_some() && game.speed.as_deref() == Some("correspondence");
            game.correspondence_age_ms = (game.correspondence_seconds_left.is_some() || game.clock_running || unmoved_deadline)
                .then(|| now.saturating_duration_since(preview.received_at).as_millis() as u64);
            if let Some(listed) = games.iter_mut().find(|listed| listed.game_id == game.game_id) {
                fill_home_preview_details(&mut game, listed);
                *listed = game;
            } else {
                let left = time_left(&game);
                let at = games.iter()
                    .position(|listed| home_goes_before(&game, left, listed, time_left(listed)))
                    .unwrap_or(games.len());
                games.insert(at, game);
            }
        }
        games
    }
}

// Where a game a start event adds goes among the listed ones, which keep
// Lichess's order: lila's Pov.priority puts real-time games before the rest
// and, within each, your turn first.
fn home_rank(game: &OngoingGameSummary) -> u8 {
    let realtime = game.speed.as_deref().is_some_and(|speed| speed != "correspondence");
    u8::from(!realtime) * 2 + u8::from(!game.is_my_turn)
}

// The account's time on its turn, aged to now, and whether it has moved:
// a summary shows its running time only after its first move, and before
// it the time it starts from (unstarted_seconds_left). That stands still
// for a real-time clock, but a deadline already runs: lila's
// CorrespondenceClock counts from the game's last move, or its start. No
// time for a game with no clock.
#[derive(Clone, Copy, Debug, PartialEq)]
struct HomeTurnTime {
    left_ms: Option<i64>,
    moved: bool,
}

fn home_turn_time(game: &OngoingGameSummary, age_ms: u64) -> HomeTurnTime {
    let aged = i64::try_from(age_ms).unwrap_or(i64::MAX);
    if let Some(seconds) = game.clock_seconds_left.or(game.correspondence_seconds_left) {
        let ages = game.clock_running || game.correspondence_seconds_left.is_some();
        return HomeTurnTime { left_ms: Some(i64::from(seconds) * 1000 - if ages { aged } else { 0 }), moved: true };
    }
    let deadline = game.speed.as_deref() == Some("correspondence");
    HomeTurnTime {
        left_ms: game.unstarted_seconds_left.map(|seconds| i64::from(seconds) * 1000 - if deadline { aged } else { 0 }),
        moved: !game.unmoved && game.unstarted_seconds_left.is_none(),
    }
}

// lila's Pov.priority between a started game and a listed one: whether the
// started game goes first. On the opponent's turn the freshest leads, which
// a game that has just started is. On yours, a game under 30 seconds comes
// before one over, then one you have not moved in, then the one with less
// time, where no clock counts as endless time. Two games with no time
// known keep the new one first.
fn home_goes_before(game: &OngoingGameSummary, time: HomeTurnTime, listed: &OngoingGameSummary, listed_time: HomeTurnTime) -> bool {
    let (rank, listed_rank) = (home_rank(game), home_rank(listed));
    if rank != listed_rank {
        return rank < listed_rank;
    }
    if !game.is_my_turn {
        return true;
    }
    let under = |time: HomeTurnTime| time.left_ms.is_some_and(|ms| ms < 30_000);
    let over = |time: HomeTurnTime| time.left_ms.is_none_or(|ms| ms > 30_000);
    if under(time) && over(listed_time) {
        return true;
    }
    if under(listed_time) && over(time) {
        return false;
    }
    if time.moved != listed_time.moved {
        return !time.moved;
    }
    match (time.left_ms, listed_time.left_ms) {
        (Some(ms), Some(listed_ms)) => ms < listed_ms,
        (None, Some(_)) => false,
        (_, None) => true,
    }
}

// Keep replay and acceptance on the same snapshot. A UI-only copy loses reloads,
// while separate caches can show an invitation that the current terms omit.
#[derive(Default)]
struct ChallengeList {
    snapshot: Option<Vec<ChallengeInfo>>,
    support: HashMap<String, BoardSupport>,
    resolved: HashSet<String>,
    // Reuse the active read for ordinary loading. A second flag can drift, and
    // snapshot messages can also come from a cancellation during the read.
    read_resolutions: Option<HashSet<String>>,
    // Timers can expire before the reply. Screen state also loses pending work on navigation.
    retry_pending: bool,
    // Reuse the stream's active IDs for late list reads. Screen-only removal
    // misses replays, and polling for every start adds unrelated requests.
    announced_games: HashSet<String>,
    // Opponents' rematch offers, which the account stream announces: a list
    // read never shows a game's own offer, so each read keeps it listed.
    // A withdrawn offer comes back as challengeCanceled (lila's EventStream
    // passes RematchCancel on as one), which removes it like any challenge;
    // nothing announces one that expires or whose cancel was missed, so a
    // newer offer for the game replaces it and age ends it.
    rematch_offers: Vec<(ChallengeInfo, BoardSupport, Instant)>,
    // Offers a list read has shown: a stored challenge that names a game
    // (Lichess mobile's offerRematchForGame) rather than a game's own offer.
    // Lichess can drop one with no event (a newer challenge from the same
    // player replaces it, or it expires), so a later read without it ends it.
    listed_offers: HashSet<String>,
    // What the account sent, from the same reads, kept as the snapshot is:
    // an answer or a start takes a row off, and a read under way cannot
    // bring it back.
    outgoing: Vec<OutgoingChallenge>,
    // Real-time challenges this tablet sent whose connection dropped. Lichess
    // marks one Offline 20 s after its sender stops answering and leaves it
    // out of the list ("out" holds only challenges still Created), yet keeps
    // it acceptable, and withdrawable, for three hours (lila
    // ChallengeRepo.offline). Kept here for that long, from when it was lost
    // (a boot clock reading, which counts the tablet's sleep).
    remembered: Vec<(OutgoingChallenge, Instant)>,
    // Lichess refused the last read for want of challenge:read: Home shows
    // that, not a list, while lost challenges are still withdrawn.
    read_denied: bool,
    // Its sign-in has ended: a withdrawal finishing later shows nothing,
    // even once the same account signs in again with a list of its own.
    retired: bool,
    // Games against the computer the account stream announced first, with
    // the level and when (boot clock), newest last: a computer game whose
    // creation answer was lost is found among them (lost_computer_game).
    computer_starts: VecDeque<(String, u8, Instant)>,
    // When each recent computer game request was sent, newest last: a
    // request left before its answer was lost can still be searching when
    // the next one starts, and a game announced after the next one was
    // sent may be that one's.
    computer_requests: VecDeque<Instant>,
}

/// How many announced computer games are kept for a lost creation answer.
const KEPT_COMPUTER_STARTS: usize = 8;

/// How long Lichess keeps a real-time challenge whose sender left.
const OFFLINE_CHALLENGE_LIFETIME: Duration = Duration::from_secs(3 * 60 * 60);

/// How long a lost challenge is kept on disk: past Lichess's three hours by
/// the wall clock, which a tablet can have wrong until it syncs, so that one
/// lost under a clock far behind is still asked about. Lichess's answer (it
/// no longer has an expired one) settles it.
const LOST_CHALLENGE_DISK_LIFETIME: Duration = Duration::from_secs(2 * 24 * 60 * 60);

impl ChallengeList {
    /// Keeps a sent challenge Lichess's list will not show, and lists it:
    /// None for one already kept, answered or started. One a read listed
    /// while it was Created (the account stream announces the challenger's
    /// own challenge too, which starts a read) is kept as Lichess showed it.
    fn remember_sent(&mut self, row: OutgoingChallenge, now: Instant) -> Option<Vec<ChallengeInfo>> {
        if self.resolved.contains(&row.id) || self.announced_games.contains(&row.id)
            || self.remembered.iter().any(|(kept, _)| kept.id == row.id) {
            return None;
        }
        match self.outgoing.iter().find(|sent| sent.id == row.id) {
            Some(listed) => self.remembered.push((listed.clone(), now)),
            None if self.read_denied => self.remembered.push((row, now)),
            None => {
                self.remembered.push((row.clone(), now));
                self.outgoing.push(row);
            }
        }
        Some(self.snapshot.clone().unwrap_or_default())
    }

    fn expire_remembered(&mut self, now: Instant) {
        let (kept, expired): (Vec<_>, Vec<_>) = std::mem::take(&mut self.remembered).into_iter()
            .partition(|(_, lost_at)| now.saturating_duration_since(*lost_at) < OFFLINE_CHALLENGE_LIFETIME);
        self.remembered = kept;
        self.outgoing.retain(|sent| !expired.iter().any(|(gone, _)| gone.id == sent.id));
    }

    fn pending_message(&self, challenges: Vec<ChallengeInfo>, cached: bool) -> BackendMessage {
        BackendMessage::PendingChallenges { challenges, outgoing: self.outgoing.clone(), cached }
    }

    fn loading_message(&self) -> Option<BackendMessage> {
        if self.retry_pending {
            Some(BackendMessage::ChallengeRetryPending { pending: true })
        } else {
            self.read_resolutions.as_ref().map(|_| BackendMessage::ChallengesLoading { loading: true })
        }
    }

    fn remove(&mut self, id: &str) -> bool {
        self.support.remove(id);
        self.rematch_offers.retain(|(offer, _, _)| offer.id != id);
        self.listed_offers.remove(id);
        let sent = self.outgoing.len();
        self.outgoing.retain(|challenge| challenge.id != id);
        self.remembered.retain(|(challenge, _)| challenge.id != id);
        let received = self.snapshot.as_mut().is_some_and(|snapshot| {
            let previous = snapshot.len();
            snapshot.retain(|challenge| challenge.id != id);
            snapshot.len() != previous
        });
        received || self.outgoing.len() != sent
    }

    // Kept resolved, so a read already under way cannot bring the row back.
    fn resolve(&mut self, id: &str) -> bool {
        let removed = self.remove(id);
        self.resolved.insert(id.to_owned());
        removed
    }

    // Tells the challenger why the board cannot take a listed invitation.
    fn decline_reason(&self, id: &str) -> Option<DeclineReason> {
        let challenge = self.snapshot.as_ref()?.iter().find(|challenge| challenge.id == id)?;
        // lila's "variant" reason also covers a starting position.
        let too_fast = matches!(challenge.board_unavailable_reason.as_deref(), Some(TOO_FAST_FOR_THE_BOARD | SEEK_REMATCH_TOO_FAST));
        (challenge.board_supported == Some(false))
            .then_some(if too_fast { DeclineReason::TooFast } else { DeclineReason::Variant })
    }

    fn observe_resolution(&mut self, id: &str) -> Option<Vec<ChallengeInfo>> {
        let removed = self.remove(id);
        if removed {
            self.resolved.insert(id.to_owned());
        } else if let Some(read_resolutions) = self.read_resolutions.as_mut() {
            // Remember unseen IDs only while an older read can introduce them.
            read_resolutions.insert(id.to_owned());
        }
        if removed { self.snapshot.clone() } else { None }
    }

    fn finish_read(&mut self, succeeded: bool) {
        let read_resolutions = self.read_resolutions.take();
        if succeeded {
            self.resolved.extend(read_resolutions.into_iter().flatten());
        }
    }

    // A fresh offer counts even under an id an earlier answer resolved.
    fn offer_rematch(&mut self, offer: ChallengeInfo, support: BoardSupport, now: Instant) -> Option<Vec<ChallengeInfo>> {
        self.expire_rematch_offers(now);
        if self.announced_games.contains(&offer.id) {
            return None;
        }
        self.resolved.remove(&offer.id);
        if let Some(read_resolutions) = self.read_resolutions.as_mut() {
            read_resolutions.remove(&offer.id);
        }
        let replaced: Vec<String> = self.rematch_offers.iter()
            .filter(|(kept, _, _)| kept.id == offer.id || kept.rematch_of == offer.rematch_of)
            .map(|(kept, _, _)| kept.id.clone())
            .collect();
        for id in replaced {
            self.remove(&id);
        }
        if support.summary_fields().0.is_some() {
            self.support.insert(offer.id.clone(), support.clone());
        }
        let snapshot = self.snapshot.get_or_insert_with(Vec::new);
        snapshot.retain(|listed| listed.id != offer.id);
        snapshot.push(offer.clone());
        let challenges = snapshot.clone();
        self.rematch_offers.push((offer, support, now));
        Some(challenges)
    }

    // Lichess forgets an offer an hour after making it, with no event. An
    // offer only the stream showed leaves the shown list then; one Lichess's
    // own list showed stays until a read leaves it out. `now` is a boot clock
    // reading, which counts the tablet's sleep.
    fn expire_rematch_offers(&mut self, now: Instant) {
        let (offers, expired): (Vec<_>, Vec<_>) = std::mem::take(&mut self.rematch_offers).into_iter()
            .partition(|(_, _, received_at)| now.saturating_duration_since(*received_at) < REMATCH_OFFER_LIFETIME);
        self.rematch_offers = offers;
        let listed = &self.listed_offers;
        if let Some(snapshot) = self.snapshot.as_mut() {
            snapshot.retain(|shown| !expired.iter().any(|(offer, _, _)| offer.id == shown.id && !listed.contains(&offer.id)));
        }
        let offers = &self.rematch_offers;
        self.listed_offers.retain(|id| offers.iter().any(|(offer, _, _)| offer.id == *id));
    }

    fn note_computer_start(&mut self, id: &str, level: u8, at: Instant) {
        if self.computer_starts.len() >= KEPT_COMPUTER_STARTS {
            self.computer_starts.pop_front();
        }
        self.computer_starts.push_back((id.to_owned(), level, at));
    }

    fn note_computer_request(&mut self, at: Instant) {
        if self.computer_requests.len() >= KEPT_COMPUTER_STARTS {
            self.computer_requests.pop_front();
        }
        self.computer_requests.push_back(at);
    }

    /// Takes a computer game at `level` first announced at or after `since`,
    /// the request's sending, and before the next request was sent.
    fn take_computer_start(&mut self, level: u8, since: Instant) -> Option<String> {
        let until = self.computer_requests.iter().copied().filter(|sent| *sent > since).min();
        let index = self.computer_starts.iter().position(|(_, at_level, at)| {
            *at_level == level && *at >= since && until.is_none_or(|until| *at < until)
        })?;
        self.computer_starts.remove(index).map(|(id, _, _)| id)
    }

    fn observe_start(&mut self, id: &str) -> (bool, Option<Vec<ChallengeInfo>>) {
        let first = self.announced_games.insert(id.to_owned());
        (first, self.observe_resolution(id))
    }
}

// Preserve the reason for both Home and the preflight reply. A bool loses the
// reason, while treating incomplete terms as a rejection would bypass lookup.
#[derive(Clone, Debug, PartialEq, Eq)]
enum BoardSupport {
    Playable,
    Unavailable(String),
    Unknown,
}

impl BoardSupport {
    fn summary_fields(&self) -> (Option<bool>, Option<String>) {
        match self {
            Self::Playable => (Some(true), None),
            Self::Unavailable(reason) => (Some(false), Some(reason.clone())),
            Self::Unknown => (None, None),
        }
    }
}

// Inline waits delay unrelated requests. Detached tasks can outlive the account
// or screen that owns the work.
// A correspondence post outlives a frontend reload, but the reloaded screen
// never sent its id and drops its outcome. Kept so the reload can announce it.
struct CorrespondencePost {
    account_id: String,
    request_id: u32,
    days: u32,
    outcome: Option<(BackendMessage, Instant)>,
}

// An outcome sent while the old screen was closing, or before the new one
// had signed in, is lost. Covers a reload's start-up on the device.
const POSTED_SEEK_REPLAY_WINDOW: Duration = Duration::from_secs(30);

// How a match request ends: freeing an exclusive slot, and recording a
// correspondence post's outcome for a reload.
struct MatchCompletion {
    creation_done: Option<oneshot::Sender<()>>,
    correspondence_post: Arc<std::sync::Mutex<Option<CorrespondencePost>>>,
    challenge_declines: Option<Arc<ChallengeDeclines>>,
    // Where a real-time challenge whose connection dropped is kept, to be
    // listed and withdrawn on Home.
    challenge_list: Option<Arc<std::sync::Mutex<ChallengeList>>>,
    // Whose list it is: a withdrawal finishing after a switch shows nothing.
    signed_in: SignedInAccount,
    // Where a lost challenge is kept until withdrawn, across a restart.
    config_dir: PathBuf,
}

struct GameRequest {
    request_id: Option<u32>,
    task: tokio::task::JoinHandle<()>,
    // An exclusive POST releases its slot before sending the reply. Joining
    // inline blocks the dispatcher, and is_finished can lag the UI reply.
    completion: Option<oneshot::Receiver<()>>,
}

struct ReviewScope {
    review_id: u32,
    game_id: String,
    // A boolean cannot verify a branch root. A second export can drift from
    // the replay already on screen, so publish that replay's positions once.
    archive_line: Arc<OnceLock<ReviewedLine>>,
    // A process-wide cache could cross sign-ins. Re-reading can exhaust the
    // export quota before Review can verify the exact response it already has.
    retained_archive: Arc<OnceLock<GameExport>>,
    loaded_variations: bool,
}

/// The replay a review shows: its positions, and whether it is a Chess960
/// game, which the opening explorer keeps apart and spells castles for.
struct ReviewedLine {
    fens: Vec<String>,
    chess960: bool,
}

// Keeping a closed ReviewScope would still authorize analysis or variation writes.
// Fetching again may be blocked by the export cooldown.
struct RetainedReviewArchive {
    review_id: u32,
    game_id: String,
    export: GameExport,
}

// Keep the rating lookup and rejection tied to the sign-in that requested
// the review. Reading live state can switch accounts, and an ID alone can't distinguish re-logins.
struct GameReviewRequest {
    game_id: String,
    request_id: Option<u32>,
    proof: ReviewReplayProof,
    player_id: String,
    credential_rejected: Arc<AtomicBool>,
    archive_line: Option<Arc<OnceLock<ReviewedLine>>>,
    retain_for_retry: Option<Arc<OnceLock<GameExport>>>,
    retained_archive: Option<GameExport>,
    local_archive_only: bool,
}

struct ReviewReplayProof {
    requires_initial_fen: bool,
    expected_initial_fen: Option<String>,
    expected_line_hash: Option<String>,
}

struct VerifiedArchiveReplay {
    replay: ExportReplay,
    line_hash: String,
    initial_fen_inferred: bool,
    variant: Option<String>,
}

enum ReviewReplayError {
    InvalidVariant,
    MissingInitialFen,
    InvalidInitialFen,
    MissingMoves,
    IllegalLine(anyhow::Error),
    DifferentStart,
    DifferentLine,
}

impl ReviewReplayProof {
    fn terminal_initial_fen(&self) -> Option<&str> {
        self.expected_initial_fen.as_deref().filter(|fen| {
            !fen.is_empty() && self.expected_line_hash.as_ref().is_some_and(|hash| !hash.is_empty())
        })
    }

    fn verify(&self, export: &GameExport) -> Result<VerifiedArchiveReplay, ReviewReplayError> {
        let variant = match &export.variant {
            ExportText::Missing => None,
            ExportText::Value(key) => Some(key.as_str()),
            ExportText::Invalid => return Err(ReviewReplayError::InvalidVariant),
        };
        let initial_fen = match &export.initial_fen {
            ExportText::Missing if self.requires_initial_fen || variant.is_some_and(starts_from_own_position) => {
                // The starting position alone can replay a shorter legal line. The
                // terminal digest verifies it without asking the export to repeat it.
                Some(self.terminal_initial_fen().ok_or(ReviewReplayError::MissingInitialFen)?)
            }
            ExportText::Missing => None,
            ExportText::Value(fen) => Some(fen.as_str()),
            ExportText::Invalid => return Err(ReviewReplayError::InvalidInitialFen),
        };
        let moves = export.moves.as_deref().ok_or(ReviewReplayError::MissingMoves)?;
        let moves: Vec<&str> = moves.split_whitespace().collect();
        let replay = replay_export(variant, initial_fen, &moves).map_err(ReviewReplayError::IllegalLine)?;
        if self.expected_initial_fen.as_ref().is_some_and(|expected| replay.fens.first() != Some(expected)) {
            return Err(ReviewReplayError::DifferentStart);
        }
        let line_hash = review_line_hash(&replay.fens[0], &replay.moves);
        if self.expected_line_hash.as_ref().is_some_and(|expected| expected != &line_hash) {
            return Err(ReviewReplayError::DifferentLine);
        }
        Ok(VerifiedArchiveReplay { replay, line_hash, initial_fen_inferred: initial_fen.is_none(),
                                   variant: variant.map(str::to_owned) })
    }
}

impl GameRequest {
    fn matches(&self, request_id: Option<u32>) -> bool {
        request_id.is_some() && self.request_id == request_id
    }

    fn in_flight(&mut self) -> bool {
        self.completion.as_mut().is_some_and(|completion| {
            completion.try_recv() == Err(oneshot::error::TryRecvError::Empty)
        })
    }
}

// `fen` (a From Position start) belongs to the two challenges that take it;
// the seek and link specs have no such field.
#[derive(Clone)]
enum MatchKind {
    // `rating_range` limits the opponents; None seeks anyone.
    Seek { rated: bool, color: String, rating_range: Option<RatingRange> },
    Direct { username: String, rated: bool, color: String, fen: Option<String> },
    Computer { level: u8, color: String, fen: Option<String> },
    Open { rated: bool },
}

impl MatchKind {
    fn start_fen(&self) -> Option<&str> {
        match self {
            Self::Direct { fen, .. } | Self::Computer { fen, .. } => fen.as_deref(),
            Self::Seek { .. } | Self::Open { .. } => None,
        }
    }
}

struct MatchRequest {
    kind: MatchKind,
    minutes: u32,
    // A 15, 30, 45 or 90 s starting time in place of `minutes`.
    limit_seconds: Option<u32>,
    increment: u32,
    // Correspondence days per move, sent instead of the clock.
    days: Option<u32>,
    // As the creation message named it: "standard" (or none) or "chess960".
    variant: Option<String>,
    request_id: Option<u32>,
}

// The standard start as Lichess writes it (scalachess Fen.initial).
const STANDARD_START_FEN: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

// Match Lichess's speed estimate. Base time alone rejects valid increment
// clocks, and one speed floor cannot cover both public seeks and friend games.
fn board_clock_estimate_seconds(limit_seconds: u64, increment_seconds: u32) -> u64 {
    limit_seconds + 40 * u64::from(increment_seconds)
}

impl MatchRequest {
    // A correspondence seek is one POST that returns its ID, like a computer
    // game or a link. Replacing it mid-request could post it unseen.
    fn is_creation(&self) -> bool {
        match self.kind {
            MatchKind::Computer { .. } | MatchKind::Open { .. } => true,
            MatchKind::Seek { .. } => self.days.is_some(),
            MatchKind::Direct { .. } => false,
        }
    }

    fn chess960(&self) -> bool {
        self.variant.as_deref() == Some("chess960")
    }

    fn clock(&self) -> GameClock {
        match self.days {
            Some(days) => GameClock::Correspondence { days },
            None => GameClock::RealTime { limit_seconds: self.clock_limit_seconds(), increment: self.increment },
        }
    }

    fn clock_limit_seconds(&self) -> u32 {
        // Saturates: an unchecked request's minutes can be anything.
        self.limit_seconds.unwrap_or(self.minutes.saturating_mul(60))
    }

    fn validate(&self) -> Result<(), &'static str> {
        // lila's API forms take increments up to 180 s for seeks and every
        // challenge alike (HookConfig.validateIncrement); its API docs' 60 is
        // stricter than the server.
        let (min_estimate, speed_error) = match self.kind {
            MatchKind::Seek { .. } => (BOARD_RAPID_MIN_ESTIMATE_SECONDS,
                "Choose Rapid or slower for matchmaking, such as 8+0 or 5+5."),
            _ => (BOARD_BLITZ_MIN_ESTIMATE_SECONDS,
                "Choose Blitz or slower for tablet play, such as 3+0 or 1+3."),
        };
        if let Some(days) = self.days {
            if !CORRESPONDENCE_DAYS.contains(&days) {
                return Err("Choose 1, 2, 3, 5, 7, 10 or 14 days per move.");
            }
            // The specs say the clock must be omitted with `days`.
            if self.minutes != 0 || self.increment != 0 || self.limit_seconds.is_some() {
                return Err("Choose a clock or days per move, not both.");
            }
            // The seek spec offers `color` only for real-time seeks.
            if matches!(&self.kind, MatchKind::Seek { color, .. } if color != "random") {
                return Err("Lichess picks your color in a correspondence seek.");
            }
        } else {
            if self.minutes > 180 || self.increment > crate::game::session::MAX_INCREMENT_SECONDS {
                return Err("Time control is outside the allowed range.");
            }
            if let Some(seconds) = self.limit_seconds {
                if self.minutes != 0 {
                    return Err("Choose the starting time in minutes or seconds, not both.");
                }
                // lila ApiConfig.clockLimitSeconds: whole minutes go in `minutes`.
                if !SUB_MINUTE_CLOCK_LIMITS.contains(&seconds) {
                    return Err("Choose 15, 30, 45 or 90 seconds, or whole minutes.");
                }
            }
            if self.clock_limit_seconds() == 0 && self.increment == 0 {
                return Err("Choose some starting time or an increment.");
            }
        }
        // Both kinds of seek take a range; answer a bad one before posting.
        if let MatchKind::Seek { rating_range: Some(range), .. } = &self.kind {
            if let Some(error) = seek_rating_range_error(*range) {
                return Err(error);
            }
        }
        if let MatchKind::Computer { level, color, .. } = &self.kind {
            if !(1..=8).contains(level) {
                return Err("Computer level must be a whole number from 1 to 8.");
            }
            if !matches!(color.as_str(), "white" | "black" | "random") {
                return Err("Choose White, Black, or Random.");
            }
        }
        if !matches!(self.variant.as_deref(), None | Some("standard" | "chess960")) {
            return Err("Choose Standard or Chess960 for tablet play.");
        }
        let rated_challenge = matches!(self.kind, MatchKind::Direct { rated: true, .. } | MatchKind::Open { rated: true });
        // lila ApiConfig.validRated: a variant other than Standard is rated
        // only with a clock.
        if self.chess960() && rated_challenge && self.days.is_some() {
            return Err("Lichess rates a Chess960 challenge only with a clock.");
        }
        if let Some(fen) = self.kind.start_fen() {
            // lila starts a computer game from a sent position only in From
            // Position (Config.fenGame): a Chess960 one it would swap unsaid.
            if self.chess960() && matches!(self.kind, MatchKind::Computer { .. }) {
                return Err("Lichess picks the computer's Chess960 start itself.");
            }
            if self.chess960() {
                // lila Variant.isValidInitialFen: one of the 960 starts, as
                // Lichess writes it.
                if !crate::game::rules::is_chess960_start(fen) {
                    return Err("That is not a Chess960 starting position.");
                }
            } else {
                // FromPositionFEN.yaml: "the game cannot be rated" (lila
                // ApiConfig.validRated). The standard start itself is no
                // position game: lila keeps it Standard (ApiConfig.autoVariant).
                if rated_challenge && fen.trim() != STANDARD_START_FEN {
                    return Err("A game from a position cannot be rated.");
                }
                // The same check the board makes before playing such a game.
                if fen == "startpos" || starting_position(fen).is_err() {
                    return Err("That starting position is not valid.");
                }
            }
        }
        if self.days.is_none() &&
                board_clock_estimate_seconds(u64::from(self.clock_limit_seconds()), self.increment) < min_estimate {
            return Err(speed_error);
        }
        Ok(())
    }

    fn failure(&self, message: String) -> BackendMessage {
        self.failed_reply(message, None, None, None)
    }

    fn cooling_down(
        &self, remaining: Duration, reason: ReadWaitReason, held_routes: Option<CreationRoutes>,
    ) -> BackendMessage {
        let retry_after_ms = retry_wait_ms(remaining);
        self.failed_reply(
            game_creation_wait_message(reason, Some(retry_after_ms)), Some(retry_after_ms),
            reason.explicit_unavailability(), held_routes,
        )
    }

    fn failed_reply(
        &self, message: String, retry_after_ms: Option<u64>, wait_reason: Option<ReadWaitReason>,
        held_routes: Option<CreationRoutes>,
    ) -> BackendMessage {
        match (self.request_id, &self.kind) {
            (Some(request_id), MatchKind::Seek { .. }) => {
                BackendMessage::SeekFailed { request_id, message, retry_after_ms, wait_reason, held_routes }
            }
            (Some(request_id), MatchKind::Direct { .. }) => {
                BackendMessage::ChallengeCreateFailed { request_id, message, retry_after_ms, wait_reason, held_routes }
            }
            (Some(request_id), _) => {
                BackendMessage::MatchCreationFailed { request_id, message, retry_after_ms, wait_reason, held_routes }
            }
            (None, _) => BackendMessage::ErrorMsg { message },
        }
    }
}

#[cfg(test)]
mod match_clock_tests {
    use super::*;

    #[test]
    fn validates_match_clocks_using_the_selected_action() {
        let seek = MatchKind::Seek { rated: false, color: "random".into(), rating_range: None };
        let direct = MatchKind::Direct { username: "opponent".into(), rated: false, color: "black".into(), fen: None };
        let open = MatchKind::Open { rated: false };
        let computer = MatchKind::Computer { level: 3, color: "white".into(), fen: None };
        for (kind, minutes, below, valid, speed) in [
            (seek, 0, 11, 12, "Rapid"),
            (direct, 1, 2, 3, "Blitz"),
            (open, 2, 1, 2, "Blitz"),
            (computer, 0, 4, 5, "Blitz"),
        ] {
            let mut request = MatchRequest { kind, minutes, limit_seconds: None, increment: below, days: None, variant: None, request_id: Some(1) };
            assert!(request.validate().unwrap_err().contains(speed));
            request.increment = valid;
            assert_eq!(request.validate(), Ok(()));
        }
    }

    // Lichess's own clock limits: 180 minutes, and an increment of 180 s for
    // a seek or 60 s for a challenge; a clock needs some time on it.
    #[test]
    fn real_time_clocks_stay_within_lichess_limits() {
        let seek = || MatchKind::Seek { rated: false, color: "random".into(), rating_range: None };
        let direct = || MatchKind::Direct { username: "opponent".into(), rated: false, color: "black".into(), fen: None };
        let request = |kind, minutes, increment| MatchRequest { kind, minutes, limit_seconds: None, increment, days: None, variant: None, request_id: Some(1) };
        for (kind, minutes, increment, expected) in [
            (seek(), 180, 180, Ok(())),
            (seek(), 181, 0, Err("Time control is outside the allowed range.")),
            (seek(), 10, 181, Err("Time control is outside the allowed range.")),
            (direct(), 180, 60, Ok(())),
            (direct(), 10, 180, Ok(())),
            (direct(), 10, 181, Err("Time control is outside the allowed range.")),
            (direct(), 0, 0, Err("Choose some starting time or an increment.")),
        ] {
            assert_eq!(request(kind, minutes, increment).validate(), expected, "{minutes}+{increment}");
        }
        let computer = |color: &str| request(MatchKind::Computer { level: 3, color: color.into(), fen: None }, 10, 0);
        assert_eq!(computer("random").validate(), Ok(()));
        assert_eq!(computer("purple").validate(), Err("Choose White, Black, or Random."));
    }

    // lila ApiConfig.clockLimitSeconds and HookConfig.validateTime: 15, 30,
    // 45 and 90 s besides whole minutes, for challenges and seeks alike.
    #[test]
    fn a_start_in_seconds_takes_only_the_ones_lichess_offers() {
        let direct = || MatchKind::Direct { username: "opponent".into(), rated: false, color: "black".into(), fen: None };
        let seek = || MatchKind::Seek { rated: false, color: "random".into(), rating_range: None };
        let request = |kind, minutes, seconds, increment| MatchRequest {
            kind, minutes, limit_seconds: Some(seconds), increment, days: None, variant: None, request_id: Some(1),
        };
        let blitz = request(direct(), 0, 90, 3);
        assert_eq!(blitz.validate(), Ok(()));
        assert_eq!(blitz.clock(), GameClock::RealTime { limit_seconds: 90, increment: 3 });
        for seconds in SUB_MINUTE_CLOCK_LIMITS {
            assert_eq!(request(direct(), 0, seconds, 5).validate(), Ok(()), "{seconds}");
        }
        // 15 + 40 × 4 = 175 s is Bullet; a seek needs Rapid.
        assert!(request(direct(), 0, 15, 4).validate().unwrap_err().contains("Blitz"));
        assert!(request(seek(), 0, 90, 9).validate().unwrap_err().contains("Rapid"));
        assert_eq!(request(seek(), 0, 90, 10).validate(), Ok(()));
        for seconds in [0, 20, 60, 120, 600] {
            assert_eq!(request(direct(), 0, seconds, 10).validate(),
                Err("Choose 15, 30, 45 or 90 seconds, or whole minutes."), "{seconds}");
        }
        assert_eq!(request(direct(), 1, 30, 10).validate(),
            Err("Choose the starting time in minutes or seconds, not both."));
        let mut by_days = request(direct(), 0, 30, 0);
        by_days.days = Some(3);
        assert_eq!(by_days.validate(), Err("Choose a clock or days per move, not both."));
    }

    fn correspondence(kind: MatchKind, days: u32) -> MatchRequest {
        MatchRequest { kind, minutes: 0, limit_seconds: None, increment: 0, days: Some(days), variant: None, request_id: Some(1) }
    }

    fn every_correspondence_kind() -> [MatchKind; 3] {
        [
            MatchKind::Seek { rated: true, color: "random".into(), rating_range: None },
            MatchKind::Direct { username: "opponent".into(), rated: false, color: "black".into(), fen: None },
            MatchKind::Computer { level: 3, color: "white".into(), fen: None },
        ]
    }

    // Days replace the clock, so no speed floor applies, but only Lichess's
    // own choices leave the device.
    #[test]
    fn validates_days_per_move_against_the_lichess_set() {
        for days in CORRESPONDENCE_DAYS {
            for kind in every_correspondence_kind() {
                let request = correspondence(kind, days);
                assert_eq!(request.validate(), Ok(()), "{days}");
                assert_eq!(request.clock(), GameClock::Correspondence { days });
            }
        }
        for days in [0, 4, 6, 8, 15, 30] {
            for kind in every_correspondence_kind() {
                assert_eq!(correspondence(kind, days).validate(),
                    Err("Choose 1, 2, 3, 5, 7, 10 or 14 days per move."), "{days}");
            }
        }
    }

    #[test]
    fn correspondence_requests_carry_no_clock() {
        for kind in every_correspondence_kind() {
            let mut request = correspondence(kind, 3);
            request.minutes = 10;
            assert_eq!(request.validate(), Err("Choose a clock or days per move, not both."));
            request.minutes = 0;
            request.increment = 5;
            assert_eq!(request.validate(), Err("Choose a clock or days per move, not both."));
        }
        let real_time = MatchRequest {
            kind: MatchKind::Computer { level: 3, color: "white".into(), fen: None },
            minutes: 5, limit_seconds: None, increment: 3, days: None, variant: None, request_id: None,
        };
        assert_eq!(real_time.clock(), GameClock::RealTime { limit_seconds: 300, increment: 3 });
    }

    // A seek's color is real-time only; a challenge keeps the chosen side.
    #[test]
    fn correspondence_seek_leaves_the_color_to_lichess() {
        for color in ["white", "black"] {
            let seek = correspondence(MatchKind::Seek { rated: false, color: color.into(), rating_range: None }, 3);
            assert_eq!(seek.validate(), Err("Lichess picks your color in a correspondence seek."));
            let direct = correspondence(MatchKind::Direct { username: "friend".into(), rated: false, color: color.into(), fen: None }, 3);
            assert_eq!(direct.validate(), Ok(()));
            let computer = correspondence(MatchKind::Computer { level: 1, color: color.into(), fen: None }, 3);
            assert_eq!(computer.validate(), Ok(()));
        }
        let computer = correspondence(MatchKind::Computer { level: 9, color: "white".into(), fen: None }, 3);
        assert_eq!(computer.validate(), Err("Computer level must be a whole number from 1 to 8."));
    }

    // One POST returns the seek's ID; a second request must not replace it
    // mid-flight. A real-time seek is a held-open search that may be replaced.
    #[test]
    fn a_correspondence_seek_is_a_one_shot_creation() {
        assert!(correspondence(MatchKind::Seek { rated: false, color: "random".into(), rating_range: None }, 3).is_creation());
        let real_time = MatchRequest {
            kind: MatchKind::Seek { rated: false, color: "random".into(), rating_range: None },
            minutes: 10, limit_seconds: None, increment: 0, days: None, variant: None, request_id: Some(1),
        };
        assert!(!real_time.is_creation());
        assert!(!correspondence(MatchKind::Direct { username: "friend".into(), rated: false, color: "white".into(), fen: None }, 3)
            .is_creation());
        assert!(correspondence(MatchKind::Computer { level: 3, color: "white".into(), fen: None }, 3).is_creation());
    }

    // A Rematch of a From Position game restarts from its position. Lichess
    // refuses a rated one (FromPositionFEN.yaml), and the board must load it.
    #[test]
    fn a_position_start_is_casual_and_must_load() {
        const ODDS: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";
        let direct = |rated: bool, fen: &str| MatchRequest {
            kind: MatchKind::Direct { username: "friend".into(), rated, color: "black".into(), fen: Some(fen.into()) },
            minutes: 10, limit_seconds: None, increment: 0, days: None, variant: None, request_id: Some(1),
        };
        assert_eq!(direct(false, ODDS).validate(), Ok(()));
        assert_eq!(direct(true, ODDS).validate(), Err("A game from a position cannot be rated."));
        // The standard start is a Standard game to Lichess, and may be rated.
        assert_eq!(direct(true, STANDARD_START_FEN).validate(), Ok(()));
        assert_eq!(direct(true, "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1").validate(),
            Err("A game from a position cannot be rated."));
        assert_eq!(direct(false, "startpos").validate(), Err("That starting position is not valid."));
        assert_eq!(direct(false, "8/8/8/8 w - - 0 1").validate(), Err("That starting position is not valid."));
        let computer = |fen: &str| correspondence(MatchKind::Computer { level: 2, color: "white".into(), fen: Some(fen.into()) }, 3);
        assert_eq!(computer(ODDS).validate(), Ok(()));
        assert_eq!(computer("not a position").validate(), Err("That starting position is not valid."));
        // The speed floor still applies to a position start.
        let mut fast = direct(false, ODDS);
        fast.minutes = 1;
        assert!(fast.validate().unwrap_err().contains("Blitz"));
        assert_eq!(MatchKind::Seek { rated: false, color: "random".into(), rating_range: None }.start_fen(), None);
    }

    // Chess960 is the one variant besides Standard the board plays. Its start
    // must be one Lichess takes, and Lichess rates it only with a clock
    // (lila ApiConfig.validRated), a start of its own included.
    #[test]
    fn a_chess960_game_needs_one_of_its_starts_and_a_clock_to_be_rated() {
        const START: &str = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        const ODDS: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";
        let direct = |rated: bool, fen: Option<&str>, days: Option<u32>, variant: &str| MatchRequest {
            kind: MatchKind::Direct { username: "friend".into(), rated, color: "black".into(), fen: fen.map(str::to_owned) },
            minutes: if days.is_some() { 0 } else { 10 }, limit_seconds: None, increment: 0, days, variant: Some(variant.into()), request_id: Some(1),
        };
        assert_eq!(direct(true, Some(START), None, "chess960").validate(), Ok(()));
        assert_eq!(direct(true, None, None, "chess960").validate(), Ok(()));
        assert_eq!(direct(false, None, Some(3), "chess960").validate(), Ok(()));
        assert_eq!(direct(true, None, Some(3), "chess960").validate(),
            Err("Lichess rates a Chess960 challenge only with a clock."));
        assert_eq!(direct(false, Some(ODDS), None, "chess960").validate(), Err("That is not a Chess960 starting position."));
        assert_eq!(direct(false, Some(ODDS), None, "standard").validate(), Ok(()));
        assert_eq!(direct(false, None, None, "atomic").validate(), Err("Choose Standard or Chess960 for tablet play."));
        let mut open = direct(true, None, None, "chess960");
        open.kind = MatchKind::Open { rated: true };
        assert_eq!(open.validate(), Ok(()));
        // A correspondence seek is rated as Lichess's lobby rates it.
        let mut seek = correspondence(MatchKind::Seek { rated: true, color: "random".into(), rating_range: None }, 3);
        seek.variant = Some("chess960".into());
        assert_eq!(seek.validate(), Ok(()));
        let mut computer = correspondence(MatchKind::Computer { level: 2, color: "white".into(), fen: Some(START.into()) }, 3);
        computer.variant = Some("chess960".into());
        assert_eq!(computer.validate(), Err("Lichess picks the computer's Chess960 start itself."));
        computer.kind = MatchKind::Computer { level: 2, color: "white".into(), fen: None };
        assert_eq!(computer.validate(), Ok(()));
    }

    fn seek_in_range(days: Option<u32>, min: u32, max: u32) -> MatchRequest {
        MatchRequest {
            kind: MatchKind::Seek { rated: true, color: "random".into(), rating_range: Some(RatingRange { min, max }) },
            minutes: if days.is_some() { 0 } else { 10 }, limit_seconds: None, increment: 0, days, variant: None, request_id: Some(1),
        }
    }

    // Real-time and correspondence seeks both take a range. One Lichess
    // would refuse is answered on the form instead of being posted.
    #[test]
    fn seeks_check_their_rating_range_before_posting() {
        for days in [None, Some(3)] {
            assert_eq!(seek_in_range(days, 1320, 1720).validate(), Ok(()), "{days:?}");
            assert_eq!(seek_in_range(days, 400, 800).validate(), Ok(()), "{days:?}");
            for (min, max) in [(1720, 1320), (1500, 1500)] {
                assert_eq!(seek_in_range(days, min, max).validate(),
                    Err("Choose a lower opponent rating before a higher one."), "{days:?} {min}-{max}");
            }
            for (min, max) in [(0, 600), (399, 800), (3700, 4100)] {
                assert_eq!(seek_in_range(days, min, max).validate(),
                    Err("Opponent ratings must be between 400 and 4000."), "{days:?} {min}-{max}");
            }
            // The failure is the seek's own, so it lands beside Find an opponent.
            assert!(matches!(seek_in_range(days, 1720, 1320).failure("No".into()),
                BackendMessage::SeekFailed { request_id: 1, .. }));
        }
        // A seek for any opponent is unchanged.
        let mut any = seek_in_range(None, 1320, 1720);
        any.kind = MatchKind::Seek { rated: true, color: "random".into(), rating_range: None };
        assert_eq!(any.validate(), Ok(()));
    }

    #[test]
    fn correspondence_seek_failures_reply_as_seek_failures() {
        let request = correspondence(MatchKind::Seek { rated: false, color: "random".into(), rating_range: None }, 3);
        assert!(matches!(request.failure("No".into()),
            BackendMessage::SeekFailed { request_id: 1, ref message, .. } if message == "No"));
    }
}

struct CloudEvaluationRequest {
    requested_fen: String,
    request_id: Option<u32>,
}

impl CloudEvaluationRequest {
    fn unavailable(self) -> BackendMessage {
        BackendMessage::CloudEvaluationUnavailable {
            request_id: self.request_id,
            requested_fen: self.requested_fen,
        }
    }

    fn failed(self, message: String, retry_after: Option<Duration>) -> BackendMessage {
        BackendMessage::CloudEvaluationFailed {
            request_id: self.request_id,
            requested_fen: self.requested_fen,
            message,
            retry_after_ms: retry_after.map(retry_wait_ms),
        }
    }

    fn cooling_down(self, remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
        self.failed(reason.cloud_message().into(), Some(remaining))
    }
}

// One worker per review preserves separate positions. Inline requests delay
// board actions, while concurrent cloud lookups can exhaust API limits.
struct CloudEvaluationQueue {
    review_id: Option<u32>,
    requests: mpsc::Sender<CloudEvaluationRequest>,
    task: tokio::task::JoinHandle<()>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SignInMethod {
    Saved,
    Qr,
    Token,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct SignInRequest {
    method: SignInMethod,
    request_id: Option<u32>,
}

struct VerifiedSignIn {
    token: String,
    client: LichessClient,
    my_id: String,
    username: String,
    ratings: Vec<RatingSummary>,
    // Set for a token this sign-in minted; revoked unless it is installed.
    minted: Option<MintedToken>,
}

/// A token the QR sign-in minted. Lichess keeps it 12 months, past any cap
/// on the tablet's ever-changing redirect origin (lila AccessTokenApi.create),
/// and only the tablet holds it: one never installed is revoked, not dropped.
/// A pasted token is the player's own and is never revoked here. It holds
/// its revocation's place among those the backend's exit waits for.
struct MintedToken(Option<String>, Option<RevocationOut>);

impl MintedToken {
    fn new(token: Option<String>) -> Self {
        Self(token, revocation_out())
    }

    fn keep(mut self) {
        self.0 = None;
    }
}

type RevocationOut = tokio::sync::OwnedRwLockReadGuard<()>;

// Revocations still out at Lichess each hold a read guard; the backend's exit
// takes the write side, so an app closed right after a sign-out or a dropped
// QR sign-in still revokes the token. A QR code's trade holds one too, since
// the token Lichess issues for it is revoked unused: the wait covers that
// trade and the revocation after it.
static REVOCATIONS_OUT: std::sync::LazyLock<Arc<tokio::sync::RwLock<()>>> = std::sync::LazyLock::new(Default::default);
const REVOCATION_EXIT_WAIT: Duration = Duration::from_secs(
    oauth::TOKEN_EXCHANGE_TIMEOUT.as_secs() + crate::lichess::client::TOKEN_REVOKE_TIMEOUT.as_secs() + 1,
);

fn revocation_out() -> Option<RevocationOut> {
    REVOCATIONS_OUT.clone().try_read_owned().ok()
}

// What a creation leaves to withdraw at Lichess (a real-time challenge
// dropped unresolved, a computer game or link no one claimed) is counted
// from the creation's start until the withdrawal is answered: a sign-out or
// switch revokes the token only after, or the withdrawal would meet a
// revoked token and leave the challenge open; exit waits for it too. Every
// creation counts, one started while a sign-out already waits included, so
// none is left out of a later wait. Each is counted under the token it is
// sent with (by its digest): a revocation waits only for its own token's,
// so a seek the next sign-in opens meanwhile does not hold it.
static WITHDRAWALS_OUT: std::sync::LazyLock<tokio::sync::watch::Sender<Vec<u64>>> =
    std::sync::LazyLock::new(|| tokio::sync::watch::Sender::new(Vec::new()));

struct WithdrawalOut(u64);

impl Drop for WithdrawalOut {
    fn drop(&mut self) {
        WITHDRAWALS_OUT.send_modify(|out| {
            if let Some(index) = out.iter().position(|token| *token == self.0) {
                out.swap_remove(index);
            }
        });
    }
}

fn withdrawal_out(client: &LichessClient) -> WithdrawalOut {
    let token = client.token_digest();
    WITHDRAWALS_OUT.send_modify(|out| out.push(token));
    WithdrawalOut(token)
}

/// Lost challenges waiting out a retry: each gets one more attempt, counted
/// as out from the moment it is woken.
static LOST_CHALLENGE_SLEEPERS: std::sync::Mutex<Vec<(LichessClient, oneshot::Sender<WithdrawalOut>)>> = std::sync::Mutex::new(Vec::new());
/// Counts wake_lost_challenges calls: one that came while an attempt was on
/// its way, with no sleeper to wake, still has the next attempt made at once.
static LOST_CHALLENGE_WAKES: AtomicUsize = AtomicUsize::new(0);

/// Has every lost challenge waiting out a retry try again now: before a
/// sign-out revokes the token or the app exits, as the network may be back,
/// and once the account stream is back after an outage.
fn wake_lost_challenges() {
    LOST_CHALLENGE_WAKES.fetch_add(1, Ordering::SeqCst);
    let sleepers = std::mem::take(&mut *LOST_CHALLENGE_SLEEPERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()));
    for (client, sleeper) in sleepers {
        // One already awake drops the count it was handed.
        let _ = sleeper.send(withdrawal_out(&client));
    }
}

/// Every withdrawal sent with this token (by its digest) is answered; with
/// none given, every withdrawal at all.
async fn withdrawals_answered(token: Option<u64>) {
    let _ = WITHDRAWALS_OUT.subscribe().wait_for(|out| token.map_or(out.is_empty(), |token| !out.contains(&token))).await;
}

async fn wait_for_revocations() {
    // A sign-out may first wait for what its board had sent.
    if tokio::time::timeout(REVOCATION_EXIT_WAIT + SENT_BOARD_REQUEST_WAIT, REVOCATIONS_OUT.write()).await.is_err() {
        log::warn!("exiting before a token revocation finished");
    }
}

impl Drop for MintedToken {
    fn drop(&mut self) {
        let Some(token) = self.0.take() else { return };
        let Ok(runtime) = tokio::runtime::Handle::try_current() else { return };
        let out = self.1.take();
        runtime.spawn(async move {
            if let Err(error) = LichessClient::for_router(token).revoke_token().await {
                log::warn!("could not revoke an unused sign-in token: {error}");
            }
            drop(out);
        });
    }
}

// Keep verified credentials in memory until the screen confirms. Saving first
// can restore an abandoned login; keeping both stages alive retains old secrets.
enum SignInAttempt {
    Working { request: SignInRequest, task: tokio::task::JoinHandle<()> },
    Ready { request: SignInRequest, verified: Box<VerifiedSignIn> },
}

impl SignInAttempt {
    fn request(&self) -> SignInRequest {
        match self {
            Self::Working { request, .. } | Self::Ready { request, .. } => *request,
        }
    }
}

enum SignInError {
    /// Lichess's reason when it answered; `None` when it could not be reached.
    Verification(Option<String>),
    Rejected,
    MissingBoardScope,
    // lila refuses every Board API call from a bot account (NoBot).
    BotAccount,
    CredentialCoolingDown(RetryWait),
    // The wait, and whether it holds only the account that met it.
    ProfileCoolingDown(RetryWait, bool),
    Qr(String),
}

impl From<anyhow::Error> for SignInError {
    fn from(error: anyhow::Error) -> Self {
        if let Some(wait) = RetryWait::after_error(&error) {
            Self::CredentialCoolingDown(wait)
        } else if is_unauthorized(&error) {
            // lila answers 403 only for a missing scope (LilaController
            // handleScopedFail), which neither sign-in read needs: a 403
            // there is a block in front of Lichess, not a bad token.
            Self::Rejected
        } else {
            Self::Verification(lichess_answered(&error).then(|| user_facing_reason(&error)))
        }
    }
}

// A sign-in wait that holds only the account that met it: the screen stays
// open for another, so this reason is all the player is told.
const ACCOUNT_SIGN_IN_WAIT: &str = "Lichess is limiting this account's requests. Try again in a minute or sign in with another account.";

impl SignInRequest {
    fn cooling_down(self, remaining: Duration, wait_reason: ReadWaitReason, account_only: bool) -> BackendMessage {
        let message = if account_only { ACCOUNT_SIGN_IN_WAIT } else { wait_reason.sign_in_message() };
        let retry_after_ms = Some(retry_wait_ms(remaining));
        if self.method == SignInMethod::Saved {
            return BackendMessage::AuthenticationCheckFailed { message: message.into(), retry_after_ms };
        }
        if self.method == SignInMethod::Token && self.request_id.is_none() {
            let seconds = remaining.as_secs().saturating_add(u64::from(remaining.subsec_nanos() > 0));
            let message = match wait_reason {
                ReadWaitReason::RateLimited => "Lichess is limiting sign-in requests.",
                ReadWaitReason::Unavailable => message,
            };
            let reason = format!("{message} Wait {seconds}s before trying again.");
            return BackendMessage::TokenInvalid { reason };
        }
        BackendMessage::LoginFailed { reason: message.into(), request_id: self.request_id, retry_after_ms, account_only }
    }

    fn failure(self, error: SignInError) -> BackendMessage {
        let reason = match error {
            SignInError::Qr(reason) => reason,
            SignInError::ProfileCoolingDown(wait, account_only) => {
                return self.cooling_down(wait.remaining_duration().unwrap_or_default(), wait.reason, account_only);
            }
            SignInError::CredentialCoolingDown(wait) => {
                return self.cooling_down(wait.remaining_duration().unwrap_or_default(), wait.reason, false);
            }
            SignInError::Rejected => {
                if self.method == SignInMethod::Saved || self.request_id.is_none() {
                    return BackendMessage::TokenInvalid { reason: "Lichess rejected the sign-in.".into() };
                }
                "Lichess rejected this sign-in. Check the token and its permissions.".into()
            }
            SignInError::MissingBoardScope => {
                let reason = "Create a Lichess token with Board play (board:play) permission.".into();
                if self.request_id.is_none() {
                    return BackendMessage::TokenInvalid { reason };
                }
                reason
            }
            SignInError::BotAccount => {
                let reason = "This is a Lichess BOT account, which cannot play on a board. Sign in with a regular account.".into();
                if self.request_id.is_none() {
                    return BackendMessage::TokenInvalid { reason };
                }
                reason
            }
            SignInError::Verification(answer) if self.method == SignInMethod::Saved => {
                return BackendMessage::AuthenticationCheckFailed {
                    message: sign_in_check_message("Could not verify your saved Lichess sign-in.", answer.as_deref()),
                    retry_after_ms: None,
                };
            }
            SignInError::Verification(_) if self.request_id.is_none() && self.method == SignInMethod::Token => {
                return BackendMessage::TokenInvalid { reason: "Could not verify the token.".into() };
            }
            SignInError::Verification(answer) => sign_in_check_message("Could not verify your sign-in.", answer.as_deref()),
        };
        BackendMessage::LoginFailed { reason, request_id: self.request_id, retry_after_ms: None, account_only: false }
    }
}

/// A game creation refusal names its wait while it runs, and only its
/// cause, in the past tense, once it is over.
fn game_creation_wait_message(reason: ReadWaitReason, left_ms: Option<u64>) -> String {
    match (reason, left_ms) {
        (ReadWaitReason::RateLimited, Some(ms)) => format!("Lichess is limiting game creation. Try again in {}s.", ms.div_ceil(1000)),
        (ReadWaitReason::Unavailable, Some(ms)) => {
            format!("Lichess game creation is temporarily unavailable. Try again in {}s.", ms.div_ceil(1000))
        }
        (ReadWaitReason::RateLimited, None) => "Lichess was limiting game creation.".into(),
        (ReadWaitReason::Unavailable, None) => "Lichess game creation was temporarily unavailable.".into(),
    }
}

/// A replayed outcome tells the wait left now, not the wait when it was
/// first sent; one that has run out is dropped, and its message says so.
/// Only a wait names its time, and only an outage names its reason
/// (`explicit_unavailability`), so a timed refusal without one is a rate limit.
fn aged_outcome(outcome: &BackendMessage, elapsed: Duration) -> BackendMessage {
    let mut outcome = outcome.clone();
    if let BackendMessage::SeekFailed { retry_after_ms, wait_reason, message, held_routes, .. } = &mut outcome {
        if let Some(wait) = *retry_after_ms {
            let elapsed_ms = u64::try_from(elapsed.as_millis()).unwrap_or(u64::MAX);
            *retry_after_ms = Some(wait.saturating_sub(elapsed_ms)).filter(|&left| left > 0);
            *message = game_creation_wait_message(wait_reason.unwrap_or(ReadWaitReason::RateLimited), *retry_after_ms);
            *held_routes = held_routes.filter(|_| retry_after_ms.is_some());
        }
    }
    outcome
}

/// The system's own words ("Read-only file system (os error 30)") mean
/// nothing on the tablet, so a failed sign-out says what went wrong plainly.
fn sign_in_removal_failure(kind: std::io::ErrorKind) -> &'static str {
    use std::io::ErrorKind::{PermissionDenied, ReadOnlyFilesystem};
    match kind {
        PermissionDenied | ReadOnlyFilesystem => "The tablet would not let the app remove its saved sign-in.",
        _ => "Could not remove the saved sign-in from this tablet.",
    }
}

/// A failed sign-in check, with what to do next: Lichess's reason when it
/// answered, and connection advice only when it could not be reached.
fn sign_in_check_message(failed: &str, answer: Option<&str>) -> String {
    match answer {
        Some(reason) => format!("{failed} {reason}"),
        None => format!("{failed} Check your connection and try again."),
    }
}

enum ChallengeAction {
    Accept,
    Decline,
    // Withdraws one the account sent.
    Withdraw,
}

struct ChallengeRequest {
    challenge_id: String,
    request_id: Option<u32>,
    action: ChallengeAction,
}

enum ChallengeResponseError {
    Request(anyhow::Error),
    DetailsCoolingDown(Duration, ReadWaitReason),
    // A withdrawal of a challenge whose game has started: Lichess would
    // abort it, if it still could, rather than withdraw anything.
    GameStarted,
}

const WITHDRAWN_GAME_STARTED: &str = "This challenge was accepted, and its game has started.";

impl ChallengeRequest {
    fn failure(&self, message: String) -> BackendMessage {
        self.failed_reply(message, None, None, None)
    }

    fn cooling_down(&self, remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
        let retry_after_ms = retry_wait_ms(remaining);
        let seconds = retry_after_ms.div_ceil(1000);
        let message = match reason {
            ReadWaitReason::RateLimited => "Lichess is limiting challenge responses.",
            ReadWaitReason::Unavailable => "Lichess challenge responses are temporarily unavailable.",
        };
        self.failed_reply(
            format!("{message} Try again in {seconds}s."),
            Some(retry_after_ms), None, reason.explicit_unavailability(),
        )
    }

    fn details_cooling_down(&self, remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
        let retry_after_ms = retry_wait_ms(remaining);
        let seconds = retry_after_ms.div_ceil(1000);
        let cause = match reason {
            ReadWaitReason::RateLimited => "Lichess is limiting challenge details.",
            ReadWaitReason::Unavailable => "Lichess challenge details are temporarily unavailable.",
        };
        self.failed_reply(format!("{cause} Try again in {seconds}s."), None, Some(retry_after_ms), reason.explicit_rate_limit())
    }

    fn failed_reply(
        &self, message: String, retry_after_ms: Option<u64>, details_retry_after_ms: Option<u64>,
        wait_reason: Option<ReadWaitReason>,
    ) -> BackendMessage {
        match self.request_id {
            Some(request_id) => BackendMessage::ChallengeActionFailed {
                challenge_id: self.challenge_id.clone(), request_id, message, retry_after_ms, details_retry_after_ms, wait_reason,
                gone: false,
            },
            None => BackendMessage::ErrorMsg { message },
        }
    }
}

struct MoveSubmission {
    game_id: String,
    expected_moves: String,
    uci: String,
    request: MoveRequest,
    canceled: oneshot::Receiver<()>,
    // Where the answer goes for a board of this game opened after this one
    // is left, by account.
    memories: Option<(String, GameMemories)>,
    signed_in: SignedInAccount,
}

// Keep the typed HTTP failure until the worker decides its scope. Formatting
// it early loses the status, and treating every denial as sign-out loses valid sessions.
enum GameActionFailure {
    Rejected(anyhow::Error),
    // Refused here before anything went to Lichess.
    Held(String),
    // Keep the full wait until IPC encoding. u32 milliseconds truncate long
    // hints, and wall clock timestamps can shift while the backend is waiting.
    // A wait Lichess asked for; `held` when it ran already and this request
    // was not sent.
    CoolingDown(Duration, ReadWaitReason, bool),
}

impl GameActionFailure {
    fn reply(self, game_id: Option<&str>, request: GameActionRequest) -> BackendMessage {
        let unknown = matches!(&self, Self::Rejected(error) if outcome_unknown(error));
        let held = matches!(self, Self::Held(_) | Self::CoolingDown(_, _, true));
        let (message, retry_after_ms, wait_reason) = match self {
            Self::Rejected(error) => (user_facing_reason(&error), None, None),
            Self::Held(reason) => (reason, None, None),
            Self::CoolingDown(wait, reason, _) => {
                let notice = match reason {
                    ReadWaitReason::RateLimited => GAME_ACTION_RATE_LIMIT_MESSAGE,
                    ReadWaitReason::Unavailable => "Lichess game actions are temporarily unavailable. Wait before trying again.",
                };
                (notice.into(), Some(retry_wait_ms(wait)), reason.explicit_unavailability())
            }
        };
        match game_id {
            Some(id) => BackendMessage::GameActionFailed {
                game_id: id.to_owned(), request, message, retry_after_ms, wait_reason, outcome_unknown: unknown, held,
            },
            None => BackendMessage::ErrorMsg { message },
        }
    }
}

fn game_action_wait(remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
    BackendMessage::GameActionCooldown {
        retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_unavailability(),
    }
}

fn game_for_request<'a>(
    active: Option<&'a GameSession>,
    expected_game_id: Option<&str>,
) -> Result<&'a GameSession, &'static str> {
    let game = active.ok_or("No active game")?;
    if expected_game_id.is_some_and(|id| id != game.game_id) {
        return Err("The active game changed before this request could be sent.");
    }
    if game.awaiting_final_position() {
        return Err("The game ended. Waiting for the final position.");
    }
    Ok(game)
}

/// A game stream's chat line as the board shows it: only the opponent's
/// player-room lines, the opponent named by this game's own snapshot.
fn chat_line_reply(game_id: &str, line: &ChatLine, session: Option<&GameSession>) -> Option<BackendMessage> {
    let session = session.filter(|session| session.game_id == game_id)?;
    chat::opponent_line(game_id, line, session.opponent_player.id.as_deref())
}

/// Why a SendChat posts nothing.
#[derive(Debug, PartialEq, Eq)]
enum ChatRefusal {
    /// Not a preset, no account, or not the open board's game.
    Failed(&'static str),
    /// The same preset is already on its way: its own reply will answer.
    InFlight,
    /// Already sent in this game.
    Sent,
    /// Lichess asked for a wait (a 429, or a 503 naming one) that has not run.
    CoolingDown(Duration, ReadWaitReason),
}

impl ChatRefusal {
    /// The reply that answers the refused SendChat at once, if any.
    fn reply(self, game_id: &str, text: &str) -> Option<BackendMessage> {
        let (game_id, text) = (game_id.to_owned(), text.to_owned());
        match self {
            Self::Failed(message) => Some(BackendMessage::ChatFailed {
                game_id, text, message: message.to_owned(), retry_after_ms: None, wait_reason: None,
            }),
            Self::InFlight => None,
            Self::Sent => Some(BackendMessage::ChatSent { game_id, text }),
            Self::CoolingDown(wait, reason) => Some(chat_wait_failure(game_id, text, wait, reason)),
        }
    }
}

/// A preset refused for a wait Lichess asked for, with the wait, so the
/// board can hold the presets until it runs.
fn chat_wait_failure(game_id: String, text: String, wait: Duration, reason: ReadWaitReason) -> BackendMessage {
    let message = match reason {
        ReadWaitReason::RateLimited => CHAT_RATE_LIMIT_MESSAGE,
        ReadWaitReason::Unavailable => "Lichess chat is temporarily unavailable. Wait before trying again.",
    };
    BackendMessage::ChatFailed {
        game_id, text, message: message.into(),
        retry_after_ms: Some(retry_wait_ms(wait)), wait_reason: reason.explicit_unavailability(),
    }
}

/// Whether a SendChat may post its preset. Claims the preset when it may.
/// `wait` is what is left of a wait Lichess asked chat to keep.
fn admit_chat(
    game_id: &str,
    text: &str,
    connected: bool,
    attached: Option<(&str, bool)>,
    wait: Option<(Duration, ReadWaitReason)>,
    presets: &SentPresets,
) -> Result<ChatPreset, ChatRefusal> {
    let preset = ChatPreset::parse(text).ok_or(ChatRefusal::Failed("Only the preset messages can be sent."))?;
    if !connected {
        return Err(ChatRefusal::Failed("Not connected to Lichess"));
    }
    // The open board's game, playing or finished: Lichess takes player chat
    // after the end, when the session itself is gone.
    let Some((_, player_chat)) = attached.filter(|(attached, _)| *attached == game_id) else {
        return Err(ChatRefusal::Failed("This game is no longer open."));
    };
    // Lichess takes the line but shows it to no one (RoundGame.hasChat).
    if !player_chat {
        return Err(ChatRefusal::Failed("Lichess has no player chat in this game."));
    }
    // Already sent stays sent; anything else would post into the wait.
    if let Some((remaining, reason)) = wait {
        return match presets.claim(game_id, preset) {
            PresetClaim::Sent => Err(ChatRefusal::Sent),
            PresetClaim::InFlight => Err(ChatRefusal::InFlight),
            PresetClaim::Post => {
                presets.settle(game_id, preset, false);
                Err(ChatRefusal::CoolingDown(remaining, reason))
            }
        };
    }
    match presets.claim(game_id, preset) {
        PresetClaim::Post => Ok(preset),
        PresetClaim::InFlight => Err(ChatRefusal::InFlight),
        PresetClaim::Sent => Err(ChatRefusal::Sent),
    }
}

/// Posts a claimed preset and settles its claim. `None` when Lichess refused
/// the credential, which signs the account out instead of answering. A wait
/// Lichess asks for starts `cooldown` while the account that posted is still
/// the one signed in.
async fn settle_chat(
    client: &LichessClient,
    game_id: String,
    preset: ChatPreset,
    presets: &SentPresets,
    cooldown: &HeaderRetryCooldown,
    pace: Option<(&ChatPace, Instant)>,
) -> Option<BackendMessage> {
    let result = client.write_player_chat(&game_id, preset).await;
    let sent = presets.settle(&game_id, preset, result.is_ok());
    // A line Lichess refused is not in its flood count; one whose answer
    // was lost may be.
    if let (Some((pace, noted)), Err(error)) = (pace, &result) {
        if !sent && !outcome_unknown(error) {
            pace.forget(noted);
        }
    }
    let text = preset.text().to_owned();
    // The wait holds the next preset even when the stream showed this one.
    // It is the posting account's own, kept for it through a switch or a
    // sign-out.
    let wait = match &result {
        Err(error) if !is_unauthorized(error) => cooldown.start_wait(error),
        _ => None,
    };
    match result {
        Ok(()) => Some(BackendMessage::ChatSent { game_id, text }),
        Err(error) if is_unauthorized(&error) => None,
        // The game stream showed it posted before the lost answer failed.
        Err(_) if sent => Some(BackendMessage::ChatSent { game_id, text }),
        Err(error) => match wait {
            Some((wait, reason)) => Some(chat_wait_failure(game_id, text, wait, reason)),
            // Shown on the board after "Not sent ·", so in words, not as a URL and status.
            None => Some(BackendMessage::ChatFailed {
                game_id, text, message: user_facing_reason(&error), retry_after_ms: None, wait_reason: None,
            }),
        },
    }
}

fn wifi_link_state_at(network_root: &Path) -> Option<bool> {
    let mut found = false;
    let mut connected = false;
    for entry in std::fs::read_dir(network_root).ok()?.flatten() {
        let path = entry.path();
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if !path.join("wireless").exists()
            && !name.starts_with("wlan")
            && !name.starts_with("wlp")
        {
            continue;
        }
        found = true;
        let operstate = std::fs::read_to_string(path.join("operstate"))
            .unwrap_or_default();
        let carrier = std::fs::read_to_string(path.join("carrier"))
            .unwrap_or_else(|_| "1".to_string());
        if operstate.trim() == "up" && carrier.trim() != "0" {
            connected = true;
        }
    }
    found.then_some(connected)
}

// Why sign-in may not get through: a down link says so, not Lichess.
fn connectivity_message(online: bool, wifi_connected: Option<bool>) -> Option<String> {
    if online {
        None
    } else if wifi_connected == Some(false) {
        Some("Wi-Fi is disconnected".to_owned())
    } else {
        Some("Can't reach Lichess".to_owned())
    }
}

fn wifi_link_state() -> Option<bool> {
    wifi_link_state_at(Path::new("/sys/class/net"))
}

pub struct LichessBackend {
    qr_sign_in_available: bool,
    sign_in_connectivity: Option<tokio::task::JoinHandle<()>>,
    token_path: PathBuf,
    // Sibling file next to the token (see settings::load/save) -- app-level
    // preferences (see backend/src/settings.rs), not per-account like the token.
    settings_path: PathBuf,
    client: Option<LichessClient>,
    my_id: Option<String>,
    // Cached so a NEW_COORDINATOR after a frontend reload can re-send
    // TokenVerified without an extra get_account() round trip (see handle_message).
    username: Option<String>,
    session: Arc<Mutex<Option<GameSession>>>,
    pending_match: Option<GameRequest>,
    // A correspondence seek exists once Lichess has the POST, and the API
    // cannot withdraw it: a cancel or reload lets it finish and report.
    pending_match_posts_seek: bool,
    correspondence_post: Arc<std::sync::Mutex<Option<CorrespondencePost>>>,
    // Per-form state can be bypassed by switching actions. An account-wide
    // deadline would also block requests needed for games already in progress.
    // Per-method waits let a different creation route submit early. A global
    // gate would also pause live play and invitation responses.
    match_creation_waits: MatchWaits,
    own_seek_hung_up: SeekHangUps,
    // Lichess limits challenges to a player per user (Limiters.challengeUser),
    // so a rate-limited challenge holds only challenges, and only for the
    // account that met it, through a switch to another.
    challenge_creation_cooldown: AccountWait,
    // Each account's sent chat presets, kept through sign-outs and switches:
    // `chat_presets` is the signed-in account's.
    account_chat_presets: HashMap<String, SentPresets>,
    // Each account's game-action and chat waits, as Lichess limits each
    // user: another account signing in does not inherit them.
    account_game_waits: HashMap<String, (HeaderRetryCooldown, HeaderRetryCooldown, ChatPace)>,
    account_stream: Option<AccountStream>,
    // A task-local deadline is lost on replacement. A shared limit across stream
    // families could block a Board connection when only account events were limited.
    // Lichess limits the event stream per user (Limiters.eventStreamApi), so
    // each account keeps its own wait: another account's stream connects.
    account_stream_cooldowns: Arc<std::sync::Mutex<HashMap<String, HeaderRetryCooldown>>>,
    board_read_cooldowns: BoardReadCooldowns,
    game_memory: GameMemories,
    pending_challenge_action: Option<GameRequest>,
    // Per-invitation deadlines let the next response bypass the wait. Sharing
    // this deadline with list reads would also prevent Home from refreshing.
    // Per-action waits allow a switch to submit early. A single wait for
    // responses and reads would also pause the incoming list.
    challenge_action_cooldown: HeaderRetryCooldown,
    challenge_details_cooldown: HeaderRetryCooldown,
    challenge_list_cooldown: HeaderRetryCooldown,
    home_games: Option<tokio::task::JoinHandle<()>>,
    home_ratings: Option<tokio::task::JoinHandle<()>>,
    // Record the wait without yielding to a replacement Home request. A
    // screen-local wait loses reloads, and a shared gate would also block ratings.
    home_games_cooldown: HeaderRetryCooldown,
    account_profile: Arc<AccountProfile>,
    history_load: Option<GameRequest>,
    // A screen-local timer loses the History wait on reentry, while an
    // API-wide gate would also block independent game reads. Lichess limits
    // these downloads by address (api.ip.download) as well as by user, so
    // this wait, and the export one, outlast a switch of account.
    history_retry_after: Arc<Mutex<Option<RetryWait>>>,
    pgn_export: Option<GameRequest>,
    // Serialize both formats of the same export route. Per-format gates allow
    // bypasses, while an API-wide gate could interrupt live moves.
    game_export_retry_after: Arc<Mutex<Option<RetryWait>>>,
    review_export: Option<GameRequest>,
    review_scope: Option<ReviewScope>,
    retained_review_archive: Option<RetainedReviewArchive>,
    opening_explorer: Option<tokio::task::JoinHandle<()>>,
    // Switching databases must retain the Explorer wait. Per-database waits
    // would allow more requests, while sharing with cloud would block evaluations.
    opening_cooldown: HeaderRetryCooldown,
    cloud_evaluations: Option<CloudEvaluationQueue>,
    // A per-review wait could be bypassed by opening another game. Sharing
    // it with other analysis would also stop unrelated requests. Lichess
    // limits cloud evaluations by address (cloud-eval.api.ip), not account.
    cloud_cooldown: HeaderRetryCooldown,
    // A screen timer misses reloads and separate timers let method switches bypass the wait.
    // A profile-wide gate would hold back Home ratings. Separate grant and
    // OAuth gates would let a different sign-in method repeat a throttled attempt.
    sign_in_retry_after: Arc<std::sync::Mutex<Option<RetryWait>>>,
    pending_sign_in: Option<SignInAttempt>,
    // Revokes a signed-out token at Lichess. The local sign-in is already gone,
    // so this never holds the backend lock during network I/O.
    // The sign-out under way, which reports whether its revocations worked,
    // and its number: a later one takes over its reply.
    sign_out: Option<tokio::task::JoinHandle<bool>>,
    sign_out_generation: u64,
    // A revocation that failed once another account had signed in, with no
    // sign-in screen to say so: the next sign-out reports it.
    revocation_unreported: bool,
    move_submission: Option<tokio::task::JoinHandle<()>>,
    // Per-game waits let a Board change repeat the limit. Sharing this wait
    // with streams or other actions would block updates or leaving the game.
    // A per-board wait would allow a switch to submit early. Sharing this
    // with game actions would also disable unrelated actions.
    move_submission_cooldown: HeaderRetryCooldown,
    game_action: Option<tokio::task::JoinHandle<()>>,
    /// Moves and takebacks sent from boards since left, still on their way.
    left_requests: Vec<LeftRequest>,
    // Left requests a sign-out or switch took to finish under their own
    // token, by account: the same account signed in again before they are
    // answered still holds that game's next move behind them.
    held_past_sign_out: Vec<(String, String, LeftHold, tokio::task::AbortHandle)>,
    // What the board had sent when its account was signed out, for the
    // sign-out to see answered before it revokes the token.
    sent_at_sign_out: Vec<tokio::task::JoinHandle<()>>,
    signed_in: SignedInAccount,
    // Switching actions or games can repeat a wait scoped to one operation.
    // Sharing the wait with moves would interfere with play during the pause.
    game_action_cooldown: HeaderRetryCooldown,
    // A wait Lichess asked player chat to keep.
    chat_cooldown: HeaderRetryCooldown,
    // When the account's latest chat lines went out, to keep a line out of
    // Lichess's flood window, where it would be dropped unseen.
    chat_pace: ChatPace,
    game_stream: Option<GameStream>,
    // Chat presets already sent in the newest game that sent one. Outside the
    // stream, so leaving and reopening a board cannot send a preset twice.
    chat_presets: SentPresets,
    // appload-client's own send_message does two unsynchronized raw libc::send()
    // calls (header, then payload) with no locking at all -- confirmed by reading
    // its source. We spawn multiple concurrent tasks that each hold a cloned
    // BackendReplier over the same fd (the account event stream, plus one per
    // in-progress game), so without this, two tasks sending at the same instant
    // can interleave their header/payload writes and corrupt the framing --
    // reproduced live as a real "Message exceeds MAX_MESSAGE_LENGTH" crash.
    // Every outgoing send in this file must use send_json_locked() below.
    write_lock: Arc<std::sync::Mutex<()>>,
}

impl LichessBackend {
    pub fn new(token_path: PathBuf) -> Self {
        let settings_path = token_path.with_file_name("settings.json");
        let home_games_cooldown = HeaderRetryCooldown::default();
        Self {
            qr_sign_in_available: true,
            sign_in_connectivity: None,
            token_path,
            settings_path,
            client: None,
            my_id: None,
            username: None,
            session: Arc::new(Mutex::new(None)),
            pending_match: None,
            pending_match_posts_seek: false,
            correspondence_post: Arc::new(std::sync::Mutex::new(None)),
            match_creation_waits: MatchWaits::default(),
            own_seek_hung_up: SeekHangUps::default(),
            challenge_creation_cooldown: AccountWait::default(),
            account_chat_presets: HashMap::new(),
            account_game_waits: HashMap::new(),
            account_stream: None,
            account_stream_cooldowns: Arc::default(),
            board_read_cooldowns: BoardReadCooldowns { playing: home_games_cooldown.clone(), ..Default::default() },
            game_memory: GameMemories::default(),
            pending_challenge_action: None,
            challenge_action_cooldown: HeaderRetryCooldown::default(),
            challenge_details_cooldown: HeaderRetryCooldown::default(),
            challenge_list_cooldown: HeaderRetryCooldown::default(),
            home_games: None,
            home_ratings: None,
            home_games_cooldown,
            account_profile: Arc::new(AccountProfile::default()),
            history_load: None,
            history_retry_after: Arc::new(Mutex::new(None)),
            pgn_export: None,
            game_export_retry_after: Arc::new(Mutex::new(None)),
            review_export: None,
            review_scope: None,
            retained_review_archive: None,
            opening_explorer: None,
            opening_cooldown: HeaderRetryCooldown::default(),
            cloud_evaluations: None,
            cloud_cooldown: HeaderRetryCooldown::default(),
            sign_in_retry_after: Arc::new(std::sync::Mutex::new(None)),
            pending_sign_in: None,
            sign_out: None,
            sign_out_generation: 0,
            revocation_unreported: false,
            move_submission: None,
            move_submission_cooldown: HeaderRetryCooldown::default(),
            game_action: None,
            left_requests: Vec::new(),
            held_past_sign_out: Vec::new(),
            sent_at_sign_out: Vec::new(),
            signed_in: SignedInAccount::default(),
            game_action_cooldown: HeaderRetryCooldown::default(),
            chat_cooldown: HeaderRetryCooldown::default(),
            chat_pace: ChatPace::default(),
            game_stream: None,
            chat_presets: SentPresets::default(),
            write_lock: Arc::new(std::sync::Mutex::new(())),
        }
    }

    pub fn with_qr_sign_in_available(mut self, available: bool) -> Self {
        self.qr_sign_in_available = available;
        self
    }

    fn send(&self, replier: &BackendReplier<Self>, msg: &BackendMessage) {
        send_locked(replier, &self.write_lock, msg);
    }

    fn spawn_sign_in(
        &mut self,
        replier: &BackendReplier<Self>,
        request: SignInRequest,
        verify: impl Future<Output = Result<VerifiedSignIn, SignInError>> + Send + 'static,
    ) {
        let replier = replier.clone();
        let retry_after = self.sign_in_retry_after.clone();
        let task = tokio::spawn(async move {
            let result = verify.await;
            // A shared profile gate blocks ratings. Keeping the wait on the attempt loses it on screen switches.
            if let Err(SignInError::CredentialCoolingDown(wait)) = &result {
                *retry_after.lock().expect("sign-in retry deadline lock poisoned") = Some(*wait);
            }
            // AppLoad also uses this mutex for incoming commands. A worker
            // waits for it only after network I/O, so stop_sign_in can abort it
            // while it waits, and completion cannot overtake account teardown.
            let mut backend = replier.backend.lock().await;
            backend.sign_in_finished(&replier, request, result).await;
        });
        self.pending_sign_in = Some(SignInAttempt::Working { request, task });
    }

    async fn sign_in_finished(
        &mut self,
        replier: &BackendReplier<Self>,
        request: SignInRequest,
        result: Result<VerifiedSignIn, SignInError>,
    ) {
        if !matches!(&self.pending_sign_in, Some(SignInAttempt::Working { request: active, .. }) if *active == request) {
            return;
        }
        self.pending_sign_in = None;
        match (result, request.request_id) {
            (Ok(verified), Some(request_id)) => {
                self.pending_sign_in = Some(SignInAttempt::Ready { request, verified: Box::new(verified) });
                self.send(replier, &BackendMessage::SignInReady { request_id });
            }
            (Ok(verified), None) => self.install_sign_in(replier, request, verified).await,
            (Err(error), _) => self.send(replier, &request.failure(error)),
        }
    }

    async fn complete_sign_in(&mut self, replier: &BackendReplier<Self>, request_id: u32) {
        if !matches!(&self.pending_sign_in,
            Some(SignInAttempt::Ready { request, .. }) if request.request_id == Some(request_id))
        {
            return;
        }
        if let Some(SignInAttempt::Ready { request, verified }) = self.pending_sign_in.take() {
            self.install_sign_in(replier, request, *verified).await;
        }
    }

    async fn install_sign_in(&mut self, replier: &BackendReplier<Self>, request: SignInRequest, verified: VerifiedSignIn) {
        let VerifiedSignIn { token, client, my_id, username, ratings, minted } = verified;
        // A pasted token this replaces is not revoked: unlike at sign-out,
        // nothing has told the player, and a personal token may serve their
        // other tools too. One this app minted only the tablet holds, so it is
        // revoked once the new one is saved rather than left live unseen.
        let mark = credentials::SignInMark::new(&self.token_path, &token, minted.is_some());
        let replaced = mark.replaced.clone();
        let saved = mark.before_save(&self.token_path).and_then(|()| credentials::save(&self.token_path, &token));
        if let Err(error) = &saved {
            log::warn!("could not persist verified sign-in: {error}");
            mark.undo(&self.token_path);
            // A minted token is never kept unsaved, as only the tablet holds
            // it: dropped, it is revoked.
            if request.request_id.is_some() || minted.is_some() {
                self.send(replier, &BackendMessage::LoginFailed {
                    request_id: request.request_id,
                    reason: "Could not save the verified sign-in on this device.".into(),
                    retry_after_ms: None, account_only: false,
                });
                return;
            }
        } else {
            mark.after_save(&self.token_path);
        }
        if let Some(minted) = minted {
            minted.keep();
        }
        // What the old account's board had sent still goes, with its token:
        // a replaced token is revoked once that is answered. The wait is for
        // the old token's withdrawals alone, a pasted one kept unrevoked too:
        // the new account's own are no reason to hold its revocation.
        let replaced = replaced.filter(|_| saved.is_ok());
        let revoked = self.client.as_ref().map(LichessClient::token_digest)
            .or_else(|| replaced.as_deref().map(crate::lichess::client::token_digest));
        let replaced = MintedToken::new(replaced);
        let sent = self.take_sent_board_requests().await;
        tokio::spawn(async move {
            finish_sent_board_requests(sent, revoked).await;
            drop(replaced);
        });
        self.stop_account_activity().await;
        // The account's own log: a reply still on its way for another
        // account settles that account's log, not this one.
        self.chat_presets = self.account_chat_presets.entry(my_id.clone()).or_default().clone();
        (self.game_action_cooldown, self.chat_cooldown, self.chat_pace) =
            self.account_game_waits.entry(my_id.clone()).or_default().clone();
        self.client = Some(client);
        // Switched and announced under one hold of the write lock, so no
        // reply for this account reaches the screen before its sign-in.
        self.signed_in.announce(my_id.clone(), replier, &self.write_lock, &BackendMessage::TokenVerified {
            username: username.clone(), request_id: request.request_id,
        });
        self.my_id = Some(my_id);
        self.username = Some(username);
        // An account signing back in finds its own challenge and board
        // action waits again.
        self.send_challenge_wait(replier);
        if let Some((remaining, reason)) = self.game_action_cooldown.remaining_with_reason() {
            self.send(replier, &game_action_wait(remaining, reason));
        }
        let seed = self.settings_seed(request.method);
        self.spawn_account_stream(replier.clone(), ratings, seed);
    }

    /// Where a new sign-in notes the account whose Lichess preferences are
    /// still to become the tablet's settings.
    fn settings_seed_path(&self) -> PathBuf {
        self.settings_path.with_file_name("settings-seed")
    }

    /// The account whose preferences this sign-in seeds the settings from. A
    /// new sign-in on a tablet with nothing chosen yet starts from them rather
    /// than the tablet's defaults; a restart from the saved token before
    /// Lichess answered the first read (a sign-in with the network down, the
    /// battery out) still owes that seed. A tablet signed in long ago keeps the
    /// defaults it has played with.
    fn settings_seed(&self, method: SignInMethod) -> Option<String> {
        let account_id = self.my_id.clone()?;
        let marker = self.settings_seed_path();
        if self.settings_path.exists() {
            let _ = crate::storage::remove(&marker);
            return None;
        }
        if method != SignInMethod::Saved {
            if let Err(error) = crate::storage::replace(&marker, account_id.as_bytes()) {
                log::warn!("could not note the settings still to seed: {error}");
            }
            return Some(account_id);
        }
        let owed = std::fs::read_to_string(&marker).is_ok_and(|noted| noted.trim() == account_id);
        owed.then_some(account_id)
    }

    fn seed_settings(&self, replier: &BackendReplier<Self>, account_id: &str, prefs: &AccountPreferences) {
        if self.my_id.as_deref() != Some(account_id) {
            return;
        }
        let settings = settings_from_account_preferences(prefs);
        let seeded = crate::settings::seed(&self.settings_path, &settings);
        if seeded.is_ok() {
            let _ = crate::storage::remove(&self.settings_seed_path());
        }
        match seeded {
            Ok(true) => self.send(replier, &BackendMessage::SettingsState { request_id: None, from_lichess: true, settings }),
            Ok(false) => {}
            Err(error) => log::warn!("could not save the account's Lichess preferences: {error}"),
        }
    }

    fn is_current_sign_in(&self, request: SignInRequest) -> bool {
        self.pending_sign_in.as_ref().is_some_and(|pending| pending.request() == request)
    }

    // After TokenVerified, which resets a reloaded screen's seek memory. The
    // post lock is held while sending, so the task's outcome cannot slip
    // between the check and the announcement.
    fn replay_correspondence_post(&self, replier: &BackendReplier<Self>) {
        let post = self.correspondence_post.lock().expect("correspondence post lock poisoned");
        for message in self.correspondence_post_replay(post.as_ref()) {
            self.send(replier, &message);
        }
    }

    fn correspondence_post_replay(&self, post: Option<&CorrespondencePost>) -> Vec<BackendMessage> {
        let Some(post) = post.filter(|post| self.my_id.as_deref() == Some(post.account_id.as_str())) else {
            return Vec::new();
        };
        let announcement = BackendMessage::CorrespondenceSeekPosting { request_id: post.request_id, days: post.days };
        match &post.outcome {
            // A post stopped without an outcome (a sign-out) is announced to no one.
            None if self.pending_match.as_ref().is_some_and(|pending| {
                pending.request_id == Some(post.request_id) && !pending.task.is_finished()
            }) => vec![announcement],
            Some((outcome, sent_at)) if crate::boot_clock::now().saturating_duration_since(*sent_at) < POSTED_SEEK_REPLAY_WINDOW => {
                vec![announcement, aged_outcome(outcome, crate::boot_clock::now().saturating_duration_since(*sent_at))]
            }
            _ => Vec::new(),
        }
    }

    // The longest gate, and whether it holds only the account that met it
    // (so another account's sign-in is not held while it runs).
    fn sign_in_wait(&self, credential: SignInWaitFor) -> Option<(Duration, ReadWaitReason, bool)> {
        let sign_in_wait = self.sign_in_retry_after.lock().expect("sign-in retry deadline lock poisoned")
            .as_ref().and_then(RetryWait::remaining).map(|(remaining, reason)| (remaining, reason, false));
        let profile_wait = match credential {
            SignInWaitFor::NewSignIn => self.account_profile.pending_hold(None),
            SignInWaitFor::Screen => self.account_profile.pending_wait(),
        }.and_then(|held| held.wait.remaining().map(|(remaining, reason)| (remaining, reason, held.account.is_some())));
        // Carry the reason for the longest gate. A shorter wait unlocks early,
        // while defaulting to the sign-in reason can mislabel a profile outage.
        // Gates that hold everyone decide alone: an account's longer wait
        // would hold every account past them, and holds its own at sign-in.
        let gates = || sign_in_wait.into_iter().chain(profile_wait);
        let everyone = gates().filter(|(_, _, account_only)| !account_only).max_by_key(|(remaining, _, _)| *remaining);
        everyone.or_else(|| gates().max_by_key(|(remaining, _, _)| *remaining))
    }

    fn sign_in_allowed(&self, replier: &BackendReplier<Self>, request: SignInRequest) -> bool {
        let Some((remaining, reason, account_only)) = self.sign_in_wait(SignInWaitFor::NewSignIn) else {
            return true;
        };
        self.send(replier, &request.cooling_down(remaining, reason, account_only));
        false
    }

    async fn start_token_sign_in(&mut self, replier: &BackendReplier<Self>, mut token: String, request_id: Option<u32>) {
        let request = SignInRequest { method: SignInMethod::Token, request_id };
        if self.is_current_sign_in(request) {
            return;
        }
        self.stop_sign_in(None).await;
        if token.trim() != token {
            token = token.trim().to_owned();
        }
        if token.is_empty() {
            self.send(replier, &BackendMessage::LoginFailed {
                request_id, reason: "Enter a personal access token.".into(), retry_after_ms: None, account_only: false,
            });
            return;
        }
        if !self.sign_in_allowed(replier, request) {
            return;
        }
        self.spawn_sign_in(replier, request, verify_sign_in(token, self.account_profile.clone(), self.sign_in_retry_after.clone()));
    }

    // Awaiting the probe would hold up sign-in. Detaching it lets an old
    // Offline report arrive after sign-in or frontend replacement.
    fn spawn_connectivity_report(&mut self, replier: &BackendReplier<Self>) {
        if self.client.is_some() || self.sign_in_connectivity.as_ref().is_some_and(|task| !task.is_finished()) {
            return;
        }
        let replier = replier.clone();
        let write_lock = Arc::clone(&self.write_lock);
        self.sign_in_connectivity = Some(tokio::spawn(async move {
            let wifi_connected = wifi_link_state();
            // No point probing Lichess when the link itself is down, and the
            // wait would be a timeout rather than an answer.
            let online = wifi_connected != Some(false)
                && crate::lichess::client::is_reachable(&router_base_url()).await;
            let message = connectivity_message(online, wifi_connected);
            send_locked(
                &replier,
                &write_lock,
                &BackendMessage::ConnectivityState { online, wifi_connected, message },
            );
        }));
    }

    async fn start_qr_sign_in(&mut self, replier: &BackendReplier<Self>, request_id: Option<u32>) {
        if !self.qr_sign_in_available {
            self.send(replier, &BackendMessage::LoginFailed {
                request_id,
                reason: "Use a personal access token to sign in with the emulator.".into(),
                retry_after_ms: None, account_only: false,
            });
            return;
        }
        let request = SignInRequest { method: SignInMethod::Qr, request_id };
        if request_id.is_some() && self.is_current_sign_in(request) {
            return;
        }
        self.stop_sign_in(None).await;
        if !self.sign_in_allowed(replier, request) {
            return;
        }
        self.spawn_connectivity_report(replier);
        let base_url = router_base_url();
        let pending = match oauth::begin(&base_url).await {
            Ok(pending) => pending,
            Err(e) => {
                log::warn!("start_login: {e}");
                self.send(replier, &BackendMessage::LoginFailed { request_id, reason: e.to_string(), retry_after_ms: None, account_only: false });
                return;
            }
        };
        let qr = match QrMatrix::encode(&pending.authorize_url) {
            Ok(qr) => qr,
            Err(e) => {
                log::warn!("start_login: {e}");
                self.send(replier, &BackendMessage::LoginFailed { request_id, reason: e.to_string(), retry_after_ms: None, account_only: false });
                return;
            }
        };
        // The code's five minutes run from when it is shown, on the boot
        // clock: a sleep before the wait below begins counts too.
        let expires_at = crate::boot_clock::now() + oauth::LOGIN_TIMEOUT;
        self.send(
            replier,
            &BackendMessage::LoginChallenge {
                authorize_url: pending.authorize_url.clone(),
                qr_size: qr.size,
                qr_rows: qr.rows,
                expires_in_secs: oauth::LOGIN_TIMEOUT.as_secs(),
                request_id,
            },
        );

        let progress_replier = replier.clone();
        let write_lock = Arc::clone(&self.write_lock);
        let profile = self.account_profile.clone();
        let sign_in_wait = self.sign_in_retry_after.clone();
        self.spawn_sign_in(replier, request, async move {
            let refused = |error: anyhow::Error| RetryWait::after_error(&error)
                .map(SignInError::CredentialCoolingDown)
                .unwrap_or_else(|| SignInError::Qr(error.to_string()));
            let code = match crate::wake_timer::timeout_at(expires_at, pending.wait_for_code()).await {
                Ok(Ok(code)) => code,
                Ok(Err(error)) => return Err(refused(error)),
                Err(_) => return Err(SignInError::Qr("The sign-in code expired. Start again.".into())),
            };
            // Lichess issues the token whether or not this attempt is still
            // waiting: the trade runs on its own. The token travels as a
            // MintedToken, so one left unread, by a cancel that drops this
            // task before or after it arrives, is revoked; so is a failure.
            let exchange = pending.exchange(&base_url, code);
            drop(pending);
            let (issued, minted) = oneshot::channel();
            let out = revocation_out();
            tokio::spawn(async move {
                let _ = issued.send(exchange.await.map(|token| MintedToken(Some(token), out)));
            });
            let minted = match minted.await {
                Ok(Ok(minted)) => minted,
                Ok(Err(error)) => return Err(refused(error)),
                Err(_) => return Err(SignInError::Qr("The sign-in did not finish. Start again.".into())),
            };
            let token = minted.0.clone().unwrap_or_default();
            if let Some(request_id) = request_id {
                send_locked(&progress_replier, &write_lock, &BackendMessage::LoginVerifying { request_id });
            }
            let mut verified = verify_sign_in(token, profile, sign_in_wait).await?;
            verified.minted = Some(minted);
            Ok(verified)
        });
    }

    async fn stop_sign_in(&mut self, request_id: Option<u32>) {
        if request_id.is_some() &&
            !self.pending_sign_in.as_ref().is_some_and(|pending| pending.request().request_id == request_id)
        {
            return;
        }
        if let Some(SignInAttempt::Working { task, .. }) = self.pending_sign_in.as_mut() {
            abort_task(task).await;
        }
        self.pending_sign_in = None;
    }

    fn check_saved_sign_in(&mut self, replier: &BackendReplier<Self>) {
        if self.pending_sign_in.is_some() {
            return;
        }
        match std::fs::read_to_string(&self.token_path) {
            Ok(token) if !token.trim().is_empty() => {
                let request = SignInRequest { method: SignInMethod::Saved, request_id: None };
                if self.sign_in_allowed(replier, request) {
                    self.spawn_sign_in(replier, request, verify_sign_in(
                        token.trim().to_owned(), self.account_profile.clone(), self.sign_in_retry_after.clone(),
                    ));
                }
            }
            Ok(_) => self.send(replier, &BackendMessage::AuthenticationRequired),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                self.send(replier, &BackendMessage::AuthenticationRequired);
            }
            Err(error) => {
                log::warn!("could not read saved sign-in: {error}");
                self.send(replier, &BackendMessage::AuthenticationCheckFailed {
                    message: "Could not read your saved Lichess sign-in.".into(),
                    retry_after_ms: None,
                });
            }
        }
    }

    fn reattach_home(&self, replier: &BackendReplier<Self>, username: String) {
        if let Some(account) = &self.account_stream {
            let challenges = account.challenge_list.lock().expect("challenge list lock poisoned");
            let games_wait = self.home_games_cooldown.remaining_with_reason();
            // Keep game events ordered with the cache and sign-in. Replaying a scoped
            // failure needs a request ID, and publishing after sign-in races Home's first read.
            let list = games_wait.map(|_| account.home_games.list.lock().expect("home game list lock poisoned"));
            let games = games_wait.zip(list.as_ref()).map(|((remaining, reason), list)| HomeGamesWait {
                retry_after_ms: retry_wait_ms(remaining),
                message: reason.home_games_message(),
                cached_games: list.replay(crate::boot_clock::now()),
            });
            let ratings = self.account_profile.pending_cooldown(self.my_id.as_deref()).and_then(|wait| wait.remaining())
                .map(|(remaining, reason)| HomeRatingsWait {
                    retry_after_ms: retry_wait_ms(remaining),
                    message: reason.home_ratings_message(),
                    ratings: account.ratings.lock().expect("home ratings lock poisoned").clone(),
                });
            if games.is_some() || ratings.is_some() {
                self.send(replier, &BackendMessage::HomeReadCooldowns { username: username.clone(), games, ratings });
            }
            if let Some(message) = challenges.loading_message() {
                self.send(replier, &message);
            }
            self.send(replier, &BackendMessage::TokenVerified { username, request_id: None });
        } else {
            self.send(replier, &BackendMessage::TokenVerified { username, request_id: None });
        }
    }

    async fn start_home_refresh(
        &mut self, replier: &BackendReplier<Self>, request_id: Option<u32>, games_only: bool, replay_cached: bool,
    ) {
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            // A queued Home refresh must not replace the sign-in message after the account is cleared.
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        let game_list = account.home_games.clone();
        // A game event replaces just the game-list read. Joining it with ratings
        // can abandon an unrelated read, and fetching ratings again wastes a request.
        stop_task(&mut self.home_games).await;
        if let (true, Some(request_id)) = (replay_cached, request_id) {
            if self.home_games_cooldown.remaining().is_none() && !credential_rejected.load(Ordering::Relaxed) {
                let list = game_list.list.lock().expect("home game list lock poisoned");
                if let Some(cached_games) = list.replay(crate::boot_clock::now()) {
                    self.send(replier, &BackendMessage::HomeGamesCached { request_id, cached_games });
                }
            }
        }
        self.home_games = Some(tokio::spawn(refresh_home_games(
            client.clone(), replier.clone(), self.write_lock.clone(), self.home_games_cooldown.clone(),
            HomeGamesTarget { games: game_list, board_session: self.session.clone() }, credential_rejected.clone(), request_id,
        )));
        if !games_only {
            self.start_home_ratings(replier, request_id, replay_cached).await;
        }
    }

    async fn start_home_ratings(&mut self, replier: &BackendReplier<Self>, request_id: Option<u32>, replay_cached: bool) {
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            return;
        };
        let ratings = account.ratings.clone();
        let credential_rejected = account.credential_rejected.clone();
        stop_task(&mut self.home_ratings).await;
        if let (true, Some(request_id)) = (replay_cached, request_id) {
            if self.account_profile.pending_cooldown(self.my_id.as_deref()).is_none() && !credential_rejected.load(Ordering::Relaxed) {
                let ratings = ratings.lock().expect("home ratings lock poisoned").clone();
                self.send(replier, &BackendMessage::HomeRatingsCached { request_id, ratings });
            }
        }
        self.home_ratings = Some(tokio::spawn(refresh_home_ratings(
            client, replier.clone(), self.write_lock.clone(),
            ProfileRead { profile: self.account_profile.clone(), account_id: self.my_id.clone() },
            ratings, credential_rejected, request_id,
        )));
    }

    async fn send_cached_board(&self, replier: &BackendReplier<Self>, game_id: &str) -> bool {
        let current = self.session.lock().await;
        let Some(session) = current.as_ref().filter(|session| session.game_id == game_id) else {
            return false;
        };
        // Keep snapshot publication in session order with the stream task.
        send_board_update_locked(replier, &self.write_lock, session.board_state());
        if let Some(players) = &session.player_statuses {
            self.send(replier, &BackendMessage::PlayerStatuses {
                game_id: game_id.to_owned(),
                players: players.clone(),
            });
        }
        true
    }

    async fn handle_resume_game(&mut self, replier: &BackendReplier<Self>, game_id: String) {
        let (Some(client), Some(player_id), Some(account)) =
            (self.client.clone(), self.my_id.clone(), self.account_stream.as_ref())
        else { return };
        let account = BoardStreamAccount {
            player_id,
            home_games: account.home_games.clone(),
            credential_rejected: account.credential_rejected.clone(),
            game_memory: self.game_memory.clone(),
            chat_presets: self.chat_presets.clone(),
        };
        if self.send_cached_board(replier, &game_id).await { return; }
        if self.game_stream.as_ref().is_some_and(|stream| {
            stream.game_id == game_id && !stream.task.is_finished()
        }) {
            return;
        }
        self.leave_game_stream().await;
        self.game_stream = Some(spawn_game_stream(
            client, game_id, replier.clone(), self.session.clone(), account, self.write_lock.clone(),
            self.board_read_cooldowns.clone(),
        ));
    }

    async fn start_game_history(
        &mut self,
        replier: &BackendReplier<Self>,
        request_id: Option<u32>,
        filters: GameHistoryFilters,
        cursor: Option<HistoryCursor>,
    ) {
        let (Some(client), Some(my_id), Some(account)) =
            (self.client.clone(), self.my_id.clone(), self.account_stream.as_ref())
        else {
            let reply = match request_id {
                Some(request_id) => BackendMessage::GameHistoryFailed {
                    request_id, message: "Not signed in to Lichess".into(), retry_after_ms: None,
                },
                None => BackendMessage::TokenInvalid { reason: "no token saved".into() },
            };
            self.send(replier, &reply);
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        stop_game_request(&mut self.history_load).await;
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let retry_after = self.history_retry_after.clone();
        let task = tokio::spawn(async move {
            let pending = retry_after.lock().await.as_ref().and_then(RetryWait::remaining);
            if let Some((remaining, reason)) = pending {
                let reply = history_wait_reply(request_id, remaining, reason);
                send_locked(&replier, &write_lock, &reply);
                return;
            }
            let reply = match client.get_game_history_page(&my_id, &filters, cursor).await {
                Ok((games, next_cursor)) => {
                    let side = match filters.color.as_deref() {
                        Some("white") => Some(Color::White),
                        Some("black") => Some(Color::Black),
                        _ => None,
                    };
                    // The remote filter can return rows that contradict its filter.
                    // Rechecking raw rows before paging would lose the cutoff.
                    // Keep the first eligible summary. Deduplicating before
                    // pagination could move the cursor, and merging rows could mix participants.
                    let mut seen = HashSet::new();
                    let mut has_unavailable_games = false;
                    let games = games.into_iter()
                        .filter(|game| filters.rated.zip(game.rated).is_none_or(|(required, actual)| required == actual))
                        .filter(|game| side.is_none_or(|side| game.players.allows_history_side(&my_id, side)))
                        .filter(|game| {
                            if game.id.is_none() {
                                has_unavailable_games |= !matches!(game.players.perspective(&my_id), ParticipantPerspective::Foreign);
                            }
                            game.id.is_some()
                        })
                        .filter_map(|game| history_game_to_summary(game, &my_id))
                        .filter(|game| seen.insert(game.game_id.clone()))
                        .collect();
                    BackendMessage::GameHistory { request_id, games, has_unavailable_games, next_cursor }
                }
                Err(error) if is_unauthorized(&error) => {
                    report_account_rejection(&replier, &credential_rejected);
                    return;
                }
                Err(error) if is_too_many_downloads(&error) => {
                    // Kept out of the history wait: the next read may go
                    // as soon as another download ends.
                    history_failure(request_id, TOO_MANY_DOWNLOADS_MESSAGE.into(),
                        Some(retry_wait_ms(TOO_MANY_DOWNLOADS_RETRY)))
                }
                Err(error) => {
                    if let Some(cooldown) = RetryWait::after_error(&error) {
                        let reply = history_wait_reply(request_id, cooldown.duration, cooldown.reason);
                        *retry_after.lock().await = Some(cooldown);
                        reply
                    } else {
                        // Retain the cause in the log without displaying raw HTTP details.
                        log::warn!("could not load game history: {error:#}");
                        history_failure(request_id, "Could not load games from Lichess. Try again.".into(), None)
                    }
                }
            };
            if let Some(json) = encode_bounded_reply(&reply) {
                send_json_locked(&replier, &write_lock, &json);
            } else {
                // A partial reply can lose the paging boundary. Sending the
                // full frame risks breaking the connection for the next request.
                let failure = history_failure(request_id,
                    "This History page is too large to load. Change filters and try again.".into(), None);
                send_locked(&replier, &write_lock, &failure);
            }
        });
        self.history_load = Some(GameRequest { request_id, task, completion: None });
    }

    async fn start_pgn_export(
        &mut self, replier: &BackendReplier<Self>, game_id: String, request_id: u32,
    ) {
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            self.send(replier, &pgn_export_failure(&game_id, request_id, "Not signed in to Lichess", None));
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        stop_game_request(&mut self.pgn_export).await;
        let config_dir = self.token_path.parent().unwrap_or_else(|| Path::new(".")).to_owned();
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let retry_after = self.game_export_retry_after.clone();
        let task = tokio::spawn(async move {
            let reply = match export_pgn(&client, &config_dir, &game_id, request_id, &retry_after).await {
                Ok(reply) => reply,
                Err(GameExportFailure::CoolingDown { remaining, reason }) => {
                    pgn_export_failure(&game_id, request_id, reason.export_message(), Some(remaining))
                }
                Err(GameExportFailure::Request(error)) if is_unauthorized(&error) => {
                    report_account_rejection(&replier, &credential_rejected);
                    return;
                }
                Err(GameExportFailure::Request(error)) if lichess_not_found(&error) => {
                    pgn_export_failure(&game_id, request_id, GAME_NOT_FOUND, None)
                }
                Err(GameExportFailure::Request(error)) => {
                    log::warn!("could not download game PGN: {error}");
                    pgn_export_failure(&game_id, request_id, "Could not download the game's PGN from Lichess.", None)
                }
            };
            send_locked(&replier, &write_lock, &reply);
        });
        self.pgn_export = Some(GameRequest { request_id: Some(request_id), task, completion: None });
    }

    async fn start_game_review_export(
        &mut self,
        replier: &BackendReplier<Self>,
        game_id: String,
        request_id: Option<u32>,
        proof: ReviewReplayProof,
        retry_from_request_id: Option<u32>,
        local_archive_only: bool,
    ) {
        let (Some(client), Some(player_id), Some(account)) =
            (self.client.clone(), self.my_id.clone(), self.account_stream.as_ref())
        else {
            let reply = match request_id {
                Some(request_id) => BackendMessage::GameMovesFailed {
                    request_id, message: "Not signed in to Lichess".into(), retry_after_ms: None,
                    review_supported: None, pgn_fallback: None,
                    missing_initial_fen: false,
                    archive_retained: false,
                },
                None => BackendMessage::TokenInvalid { reason: "no token saved".into() },
            };
            self.send(replier, &reply);
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        stop_game_request(&mut self.review_export).await;
        stop_task(&mut self.opening_explorer).await;
        // The replaced review's lookups would only be answered for a review
        // that is gone, as a cancel already ensures.
        if self.cloud_evaluations.as_ref().is_some_and(|queue| queue.review_id.is_some()) {
            self.stop_cloud_evaluations().await;
        }
        let active = self.review_scope.take();
        let closed = self.retained_review_archive.take();
        let matches_retry = |review_id, archived_game: &str| {
            retry_from_request_id == Some(review_id) && archived_game == game_id
        };
        let retained_archive = if request_id.is_some() && request_id != retry_from_request_id &&
            proof.requires_initial_fen && proof.terminal_initial_fen().is_some() &&
            !credential_rejected.load(Ordering::Relaxed)
        {
            active.filter(|scope| matches_retry(scope.review_id, &scope.game_id))
                .and_then(|scope| Arc::into_inner(scope.retained_archive)?.into_inner())
                .or_else(|| closed.filter(|archive| matches_retry(archive.review_id, &archive.game_id))
                    .map(|archive| archive.export))
        } else {
            None
        };
        // Scope writes to the backend's reviewed game. A front-end game ID can
        // outlive an account change, while a token-derived key breaks on re-login.
        self.review_scope = request_id.map(|review_id| ReviewScope {
            review_id, game_id: game_id.clone(), archive_line: Arc::new(OnceLock::new()),
            retained_archive: Arc::new(OnceLock::new()), loaded_variations: false,
        });
        let retain_for_retry = self.review_scope.as_ref().filter(|_| {
            proof.terminal_initial_fen().is_none() &&
                self.game_stream.as_ref().is_some_and(|stream| stream.game_id == game_id)
        }).map(|scope| scope.retained_archive.clone());
        let request = GameReviewRequest {
            game_id, request_id, proof, player_id, credential_rejected, retain_for_retry, retained_archive, local_archive_only,
            archive_line: self.review_scope.as_ref().map(|scope| scope.archive_line.clone()),
        };
        let task = tokio::spawn(Self::fetch_game_review(
            client, request, replier.clone(), self.write_lock.clone(), self.game_export_retry_after.clone(),
        ));
        self.review_export = Some(GameRequest { request_id, task, completion: None });
    }

    async fn fetch_game_review(
        client: LichessClient,
        request: GameReviewRequest,
        replier: BackendReplier<Self>,
        write_lock: Arc<std::sync::Mutex<()>>,
        retry_after: Arc<Mutex<Option<RetryWait>>>,
    ) {
        let GameReviewRequest {
            game_id, request_id, proof, player_id, credential_rejected, archive_line,
            retain_for_retry, retained_archive, local_archive_only,
        } = request;
        // Raw errors can overflow History, and truncating them can hide the recovery action.
        let send_failure = |message: &str, delay: Option<Duration>, review_supported, pgn_fallback, missing_initial_fen, archive_retained| {
            let message = message.into();
            let reply = match request_id {
                Some(request_id) => BackendMessage::GameMovesFailed {
                    request_id, message, retry_after_ms: delay.map(retry_wait_ms), review_supported,
                    pgn_fallback, missing_initial_fen, archive_retained,
                },
                None => BackendMessage::ErrorMsg { message },
            };
            send_locked(&replier, &write_lock, &reply);
        };
        let fail = |message, delay, supported, fallback| send_failure(message, delay, supported, fallback, false, false);
        let verified_retained = retained_archive.and_then(|export| {
            proof.verify(&export).ok().map(|verified| (export, verified))
        });
        let (export, verified) = if let Some(retained) = verified_retained {
            retained
        } else if local_archive_only {
            // Never queue behind an export in flight: one only starts with no
            // wait running, so a held lock means there is none to name.
            let wait = retry_after.try_lock().ok().and_then(|deadline| deadline.as_ref().and_then(RetryWait::remaining));
            if let Some((remaining, reason)) = wait {
                fail(reason.export_message(), Some(remaining), None, None);
            } else {
                fail("Could not verify the saved replay. Try again.", None, None, None);
            }
            return;
        } else {
            let export = match request_game_export(&retry_after, client.export_game(&game_id)).await {
                Ok(export) => export,
                Err(GameExportFailure::CoolingDown { remaining, reason }) => {
                    fail(reason.export_message(), Some(remaining), None, None);
                    return;
                }
                Err(GameExportFailure::Request(error)) if is_unauthorized(&error) => {
                    report_account_rejection(&replier, &credential_rejected);
                    return;
                }
                Err(GameExportFailure::Request(error)) if lichess_not_found(&error) => {
                    fail(GAME_NOT_FOUND, None, None, None);
                    return;
                }
                Err(GameExportFailure::Request(error)) => {
                    log::warn!("could not open game for review: {error:#}");
                    fail("Could not open this game. Try again.", None, None, None);
                    return;
                }
            };
            let verified = match proof.verify(&export) {
                Ok(verified) => verified,
                Err(error) => {
                    let (message, pgn_fallback) = match error {
                        ReviewReplayError::InvalidVariant =>
                            ("Could not verify this game's variant. Try again or export its PGN.", Some(true)),
                        ReviewReplayError::MissingInitialFen => {
                            let archive_retained = retain_for_retry.filter(|_| export.moves.is_some())
                                .is_some_and(|cache| cache.set(export).is_ok());
                            send_failure("Lichess did not provide this game's starting position. Try again or export its PGN.",
                                None, None, Some(true), true, archive_retained);
                            return;
                        }
                        ReviewReplayError::InvalidInitialFen =>
                            ("Could not read this game's starting position. Try again or export its PGN.", Some(true)),
                        ReviewReplayError::MissingMoves =>
                            ("Could not read this game's moves. Try again or export its PGN.", Some(true)),
                        ReviewReplayError::IllegalLine(error) => {
                            log::warn!("could not replay game for review: {error:#}");
                            ("Could not replay this game. Try again or export its PGN.", Some(true))
                        }
                        ReviewReplayError::DifferentStart =>
                            ("Lichess's export starts from a different position than this game. Try again or export its PGN.", Some(true)),
                        ReviewReplayError::DifferentLine if export.is_in_progress() =>
                            ("Lichess is still updating this game's replay. Try again shortly.", None),
                        ReviewReplayError::DifferentLine =>
                            ("Lichess's export has different moves than this game. Try again or export its PGN.", Some(true)),
                    };
                    fail(message, None, None, pgn_fallback);
                    return;
                }
            };
            (export, verified)
        };
        let VerifiedArchiveReplay { replay, line_hash, initial_fen_inferred, variant } = verified;
        let chess960 = variant.as_deref() == Some("chess960");
        let your_color = export.participant_color(&player_id).map(|color| color.fold_wb("white", "black"));
        let archive_in_progress = export.is_in_progress();
        let archive_opponent = export.review_opponent(&player_id);
        let archive_analysis = export.review_analysis(&player_id);
        let opponent_analysis = export.review_opponent_analysis(&player_id);
        let rating_diff = export.rating_diff(&player_id);
        let mut archive_outcome = export.review_outcome(&player_id);
        if let Some(outcome) = archive_outcome.as_mut() {
            export.name_final_position_reason(outcome, &replay.fens);
        }
        let details = ReviewGameDetails {
            variant,
            speed: export.speed.clone(),
            opening_name: export.opening.as_ref().map(|opening| opening.name.clone()),
            created_at_ms: export.created_at,
        };
        let archive_details = (details.variant.is_some() || details.speed.is_some() ||
            details.opening_name.is_some() || details.created_at_ms.is_some()).then_some(details);
        // Widen before scaling. A 32-bit product wraps, and saturating would
        // display the wrong duration. The full result is exact in QML.
        let mut clock_ms: Vec<Option<u64>> = export.clocks.iter().copied().take(replay.moves.len())
            .map(|clock| clock.map(|cs| u64::from(cs) * 10)).collect();
        while clock_ms.last() == Some(&None) {
            clock_ms.pop();
        }
        let analysis = review_move_analysis(&export.analysis, &replay.fens, replay.moves.len());
        let mut reply = BackendMessage::GameMoves {
            game_id: export.id.clone(), request_id, moves: replay.moves, fens: replay.fens, initial_in_check: replay.initial_in_check,
            line_hash,
            initial_fen_inferred: initial_fen_inferred.then_some(true),
            archive_retained: initial_fen_inferred && retain_for_retry.is_some(),
            clock_ms, analysis, your_color, archive_opponent, archive_analysis, opponent_analysis, archive_details,
            archive_rated: export.rated,
            rating_diff, archive_outcome, archive_in_progress,
            variation_storage: request_id.map(|_| true),
        };
        let Some(json) = encode_review_reply(&mut reply) else {
            fail("This game is too large for Review. Export its PGN instead.", None, Some(false), None);
            return;
        };
        if let Some(cache) = retain_for_retry.filter(|_| initial_fen_inferred) {
            let _ = cache.set(export);
        }
        if let (Some(archive_line), BackendMessage::GameMoves { fens, .. }) = (archive_line, reply) {
            archive_line.get_or_init(|| ReviewedLine { fens, chess960 });
        }
        send_json_locked(&replier, &write_lock, &json);
    }

    fn handle_load_variations(&mut self, replier: &BackendReplier<Self>, review_id: u32) {
        if let Some(reply) = self.load_variations_reply(review_id) {
            self.send(replier, &reply);
        }
    }

    // Replies are built apart from sending so the review-scope rules can be
    // tested without an AppLoad socket.
    fn load_variations_reply(&mut self, review_id: u32) -> Option<BackendMessage> {
        let config_dir = self.token_path.parent().unwrap_or_else(|| Path::new("."));
        let (Some(scope), Some(account_id)) = (&mut self.review_scope, &self.my_id) else {
            return None;
        };
        if scope.review_id != review_id {
            return None;
        }
        let Some(archive_line) = scope.archive_line.get() else {
            return Some(BackendMessage::ReviewVariationsLoadFailed {
                review_id, message: "Open this game in Review before loading saved variations.".into(),
            });
        };
        Some(match variations::load(config_dir, account_id, &scope.game_id, &archive_line.fens) {
            Ok(variations::Loaded { variations, set_aside, kept_aside }) => {
                let reply = BackendMessage::ReviewVariations { review_id, variations, set_aside, kept_aside };
                // A reply past what the AppLoad socket holds is dropped on
                // the way, and Review would wait on it for good. Saves stay
                // refused, so the lines are not overwritten unseen.
                if encode_bounded_reply(&reply).is_none() {
                    scope.loaded_variations = false;
                    log::warn!("saved review variations exceed the AppLoad reply limit");
                    return Some(BackendMessage::ReviewVariationsLoadFailed {
                        review_id, message: "Saved variations are too large to open on this tablet.".into(),
                    });
                }
                scope.loaded_variations = true;
                reply
            }
            Err(error) => {
                scope.loaded_variations = false;
                log::warn!("could not read saved review variations: {error}");
                BackendMessage::ReviewVariationsLoadFailed {
                    review_id, message: "Could not load saved variations.".into(),
                }
            }
        })
    }

    fn handle_save_variations(
        &self, replier: &BackendReplier<Self>, review_id: u32, request_id: u32,
        variations: ReviewVariations,
    ) {
        if let Some(reply) = self.save_variations_reply(review_id, request_id, variations) {
            self.send(replier, &reply);
        }
    }

    fn save_variations_reply(
        &self, review_id: u32, request_id: u32, variations: ReviewVariations,
    ) -> Option<BackendMessage> {
        let config_dir = self.token_path.parent().unwrap_or_else(|| Path::new("."));
        let (Some(scope), Some(account_id)) = (&self.review_scope, &self.my_id) else {
            return None;
        };
        if scope.review_id != review_id {
            return None;
        }
        // Lines this tablet could not load again are not saved, measured as
        // they would be written; lines that cannot be written fail below.
        let reloadable = |fens: &[String]| variations::normalized(fens, variations.clone()).map_or(true, |written| {
            encode_bounded_reply(&BackendMessage::ReviewVariations {
                review_id, variations: written, set_aside: true, kept_aside: true,
            }).is_some()
        });
        if scope.archive_line.get().filter(|_| scope.loaded_variations).is_some_and(|line| !reloadable(&line.fens)) {
            return Some(BackendMessage::ReviewVariationsSaveFailed {
                review_id, request_id, message: "Saved variations are full for this game.".into(), full: true,
            });
        }
        Some(match scope.archive_line.get().filter(|_| scope.loaded_variations) {
            Some(archive_line) => match variations::save(config_dir, account_id, &scope.game_id, &archive_line.fens, variations) {
                Ok(set_aside) => BackendMessage::ReviewVariationsSaved { review_id, request_id, set_aside },
                Err(error) => {
                    log::warn!("could not save review variations: {error}");
                    let full = error.kind() == std::io::ErrorKind::FileTooLarge;
                    let message = if full {
                        "Saved variations are full for this game."
                    } else {
                        "Could not save variations."
                    };
                    BackendMessage::ReviewVariationsSaveFailed {
                        review_id, request_id, message: message.into(), full,
                    }
                }
            },
            None => BackendMessage::ReviewVariationsSaveFailed {
                review_id, request_id, message: "Reload the review before saving variations.".into(), full: false,
            },
        })
    }

    fn has_ready_review(&self, review_id: u32) -> bool {
        self.review_scope.as_ref().is_some_and(|scope| {
            scope.review_id == review_id && scope.archive_line.get().is_some()
        })
    }

    async fn cancel_game_review(&mut self, review_id: u32, retain_archive: bool) {
        cancel_game_request(&mut self.review_export, review_id).await;
        if self.review_scope.as_ref().is_some_and(|scope| scope.review_id == review_id) {
            self.retained_review_archive = self.review_scope.take().filter(|scope| {
                retain_archive && scope.archive_line.get().is_some()
            }).and_then(|scope| Some(RetainedReviewArchive {
                review_id, game_id: scope.game_id,
                export: Arc::into_inner(scope.retained_archive)?.into_inner()?,
            }));
            stop_task(&mut self.opening_explorer).await;
        } else if !retain_archive && self.retained_review_archive.as_ref()
            .is_some_and(|archive| archive.review_id == review_id)
        {
            self.retained_review_archive = None;
        }
        if self.cloud_evaluations.as_ref().is_some_and(|queue| queue.review_id == Some(review_id)) {
            self.stop_cloud_evaluations().await;
        }
    }

    async fn start_opening_explorer(
        &mut self, replier: &BackendReplier<Self>, request: OpeningExplorerRequest,
    ) {
        if !self.has_ready_review(request.review_id) {
            return;
        }
        let Some(client) = self.client.clone() else { return };
        let chess960 = self.review_scope.as_ref()
            .and_then(|scope| scope.archive_line.get()).is_some_and(|line| line.chess960);
        // One visible lookup owns the slot. A queue can outlast source switches,
        // and parallel calls compete for the same explorer rate limit.
        stop_task(&mut self.opening_explorer).await;
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let cooldown = self.opening_cooldown.clone();
        self.opening_explorer = Some(tokio::spawn(async move {
            let reply = fetch_opening_explorer(&client, request, chess960, &cooldown).await;
            send_locked(&replier, &write_lock, &reply);
        }));
    }

    async fn queue_cloud_evaluation(
        &mut self,
        replier: &BackendReplier<Self>,
        requested_fen: String,
        request_id: Option<u32>,
        review_id: Option<u32>,
    ) {
        let request = CloudEvaluationRequest { requested_fen, request_id };
        let Some(client) = self.client.clone() else {
            let reply = if request_id.is_some() {
                request.failed("Not signed in to Lichess".into(), None)
            } else {
                BackendMessage::TokenInvalid { reason: "no token saved".into() }
            };
            self.send(replier, &reply);
            return;
        };
        if review_id.is_some_and(|id| !self.has_ready_review(id)) {
            return;
        }
        if self.cloud_evaluations.as_ref().is_some_and(|queue| {
            queue.review_id != review_id || queue.task.is_finished()
        }) {
            self.stop_cloud_evaluations().await;
        }
        let queue = self.cloud_evaluations.get_or_insert_with(|| {
            let (requests, mut pending) = mpsc::channel::<CloudEvaluationRequest>(CLOUD_QUEUE_CAPACITY);
            let replier = replier.clone();
            let write_lock = self.write_lock.clone();
            let cooldown = self.cloud_cooldown.clone();
            let task = tokio::spawn(async move {
                while let Some(request) = pending.recv().await {
                    let reply = Self::fetch_cloud_evaluation(&client, request, &cooldown).await;
                    send_locked(&replier, &write_lock, &reply);
                }
            });
            CloudEvaluationQueue { review_id, requests, task }
        });
        if let Err(error) = queue.requests.try_send(request) {
            self.send(replier, &error.into_inner().failed("Cloud evaluation is busy. Try again shortly.".into(), None));
        }
    }

    async fn stop_cloud_evaluations(&mut self) {
        if let Some(queue) = self.cloud_evaluations.as_mut() {
            abort_task(&mut queue.task).await;
            self.cloud_evaluations = None;
        }
    }

    async fn fetch_cloud_evaluation(
        client: &LichessClient,
        request: CloudEvaluationRequest,
        cooldown: &HeaderRetryCooldown,
    ) -> BackendMessage {
        // A position the tablet cannot read, or one with no move to suggest,
        // is answered without spending Lichess's evaluation budget. The legacy
        // MateGiven score omits both fields, so a finished position is
        // checked here rather than guessed from that omission.
        let Ok(position) = starting_position(&request.requested_fen) else {
            return request.failed("Could not read this position.".into(), None);
        };
        if position.legal_moves().is_empty() {
            return request.unavailable();
        }
        if let Some((remaining, reason)) = cooldown.remaining_with_reason() {
            return request.cooling_down(remaining, reason);
        }
        match client.get_cloud_evaluation(&request.requested_fen).await {
            Ok(Some(cloud)) => {
                let Some(pv) = cloud.pvs.into_iter().next() else {
                    return request.unavailable();
                };
                if pv.cp.is_some() == pv.mate.is_some() || pv.mate == Some(0) {
                    return request.failed("Invalid cloud score. Try again.".into(), None);
                }
                if pv.moves.trim().is_empty() {
                    return request.failed("Cloud best line is empty. Try again.".into(), None);
                }
                match replay_uci_game_from_position(position, &pv.moves) {
                    Ok(replay) => BackendMessage::CloudEvaluation {
                        request_id: request.request_id,
                        evaluation: CloudEvaluationLine {
                            eval_cp: pv.cp,
                            mate_in: pv.mate,
                            depth: cloud.depth,
                            knodes: cloud.knodes,
                            best_line: replay.move_history,
                            best_move: cloud_first_move(&request.requested_fen, &pv.moves),
                        },
                        requested_fen: request.requested_fen,
                    },
                    Err(error) => {
                        log::warn!("could not replay cloud best line: {error:#}");
                        request.failed("Invalid cloud best line. Try again.".into(), None)
                    }
                }
            }
            Ok(None) => request.unavailable(),
            Err(error) => {
                if let Some((remaining, reason)) = cooldown.start_wait(&error) {
                    return request.cooling_down(remaining, reason);
                }
                // Raw provider errors can overflow Review. A silent failure hides the retry.
                log::warn!("could not load cloud evaluation: {error:#}");
                request.failed("Could not load cloud evaluation. Try again.".into(), None)
            }
        }
    }

    /// Stops a match request the player has left, unless it is a correspondence
    /// seek Lichess may already hold: that one still reports, so Home can say so.
    async fn release_match_request(&mut self, request_id: Option<u32>) {
        if self.pending_match_posts_seek && self.pending_match.as_mut().is_some_and(GameRequest::in_flight) {
            return;
        }
        match request_id {
            Some(request_id) => cancel_game_request(&mut self.pending_match, request_id).await,
            None => stop_game_request(&mut self.pending_match).await,
        }
    }

    async fn start_match_request(
        &mut self,
        replier: &BackendReplier<Self>,
        request: MatchRequest,
    ) {
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            self.send(replier, &request.failure("Sign in to Lichess to find an opponent.".into()));
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        if let Err(message) = request.validate() {
            self.send(replier, &request.failure(message.into()));
            return;
        }
        if let Some(pending) = self.pending_match.as_mut() {
            if pending.matches(request.request_id) {
                return;
            }
            if pending.in_flight() {
                self.send(replier, &request.failure("Another game or link is being created.".into()));
                return;
            }
        }
        stop_game_request(&mut self.pending_match).await;
        let challenge_wait = matches!(request.kind, MatchKind::Direct { .. })
            .then(|| self.challenge_creation_cooldown.remaining_for(self.my_id.as_deref())).flatten()
            .map(|(remaining, reason)| (remaining, reason, None));
        let wait = self.match_creation_waits.remaining_for(&request).into_iter().chain(challenge_wait)
            .max_by_key(|(remaining, ..)| *remaining);
        if let Some((remaining, reason, held_routes)) = wait {
            self.send(replier, &request.cooling_down(remaining, reason, held_routes));
            return;
        }
        let request_id = request.request_id;
        self.pending_match_posts_seek = matches!(request.kind, MatchKind::Seek { .. }) && request.days.is_some();
        let post = match (&request.kind, request.days, request_id, &self.my_id) {
            (MatchKind::Seek { .. }, Some(days), Some(request_id), Some(account_id)) => Some(CorrespondencePost {
                account_id: account_id.clone(), request_id, days, outcome: None,
            }),
            _ => None,
        };
        *self.correspondence_post.lock().expect("correspondence post lock poisoned") = post;
        let (creation_done, completion) = if request.is_creation() {
            let (done, in_flight) = oneshot::channel();
            (Some(done), Some(in_flight))
        } else {
            (None, None)
        };
        let task = tokio::spawn(run_match_request(
            client, replier.clone(), self.write_lock.clone(), request,
            MatchCompletion {
                creation_done, correspondence_post: self.correspondence_post.clone(),
                challenge_declines: self.account_stream.as_ref().map(|account| account.challenge_declines.clone()),
                challenge_list: self.account_stream.as_ref().map(|account| account.challenge_list.clone()),
                signed_in: self.signed_in.clone(),
                config_dir: self.token_path.parent().unwrap_or_else(|| Path::new(".")).to_owned(),
            },
            MatchCooldowns {
                waits: self.match_creation_waits.clone(),
                challenges: self.challenge_creation_cooldown.clone(),
                account_id: self.my_id.clone(),
                seek_hang_ups: self.own_seek_hung_up.clone(),
            },
            credential_rejected,
        ));
        self.pending_match = Some(GameRequest { request_id, task, completion });
    }

    // The signed-in account's own challenge wait, if one is pending.
    fn send_challenge_wait(&self, replier: &BackendReplier<Self>) {
        if let Some((remaining, reason)) = self.challenge_creation_cooldown.remaining_for(self.my_id.as_deref()) {
            self.send(replier, &BackendMessage::MatchCreationCooldown {
                retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_unavailability(),
                challenges_only: true, held_routes: None,
            });
        }
    }

    fn handle_request_settings(&self, replier: &BackendReplier<Self>) {
        let settings = crate::settings::load(&self.settings_path);
        self.send(replier, &BackendMessage::SettingsState { request_id: None, from_lichess: false, settings });
    }

    fn send_analysis_failure(&self, replier: &BackendReplier<Self>, request_id: Option<u32>, message: String) {
        let reply = match request_id {
            Some(request_id) => BackendMessage::AnalysisFailed { request_id, message },
            None => BackendMessage::ErrorMsg { message },
        };
        self.send(replier, &reply);
    }

    fn handle_request_analysis_position(&self, replier: &BackendReplier<Self>, fen: String, request_id: Option<u32>) {
        match analysis_position(&fen) {
            Ok((normalized_fen, legal_moves, in_check, status)) => self.send(
                replier,
                &BackendMessage::AnalysisPosition {
                    request_id,
                    requested_fen: fen,
                    fen: normalized_fen,
                    legal_moves: legal_moves.into_boxed_slice(),
                    in_check,
                    status,
                },
            ),
            // The frontend asks only for positions it was shown, so a refusal
            // is a fault: the log keeps its cause, the screen says what failed.
            Err(error) => {
                log::warn!("analysis position {:?} refused: {error:#}", fen.chars().take(100).collect::<String>());
                self.send_analysis_failure(replier, request_id, "This position can't be explored.".into());
            }
        }
    }

    fn handle_make_analysis_move(
        &self,
        replier: &BackendReplier<Self>,
        fen: String,
        from: String,
        to: String,
        promotion: Option<String>,
        request_id: Option<u32>,
    ) {
        match analysis_advance(&fen, &from, &to, promotion.as_deref()) {
            Ok(advance) => self.send(
                replier,
                &BackendMessage::AnalysisMove {
                    request_id,
                    from_fen: fen,
                    fen: advance.fen,
                    san: advance.san,
                    legal_moves: advance.legal_moves.into_boxed_slice(),
                    in_check: advance.in_check,
                    status: advance.status,
                    captured_piece: advance.captured_piece,
                },
            ),
            Err(error) => {
                log::warn!("analysis move {:?} from {:?} refused: {error:#}", format!("{from}{to}").chars().take(12).collect::<String>(), fen.chars().take(100).collect::<String>());
                self.send_analysis_failure(replier, request_id, "That move can't be played here.".into());
            }
        }
    }

    fn handle_save_settings(
        &self,
        replier: &BackendReplier<Self>,
        request_id: Option<u32>,
        settings: crate::settings::AppSettings,
    ) {
        let settings = settings.normalized();
        if let Err(e) = crate::settings::save(&self.settings_path, &settings) {
            let message = format!("failed to save settings: {e}");
            let reply = match request_id {
                Some(request_id) => BackendMessage::SettingsSaveFailed {
                    request_id,
                    message,
                    settings: crate::settings::load(&self.settings_path),
                },
                None => BackendMessage::ErrorMsg { message },
            };
            self.send(replier, &reply);
            return;
        }
        // Echoed back rather than assumed -- the frontend already optimistically
        // shows the new toggle state, but this confirms the write actually
        // succeeded instead of silently drifting from what's on disk.
        self.send(replier, &BackendMessage::SettingsState { request_id, from_lichess: false, settings });
    }

    async fn handle_log_out(&mut self, replier: &BackendReplier<Self>) {
        // The first request already holds the token to revoke; a repeat would
        // find none and report a clean sign-out before that revocation ends.
        // An account signed in since (after a frontend reload) is signed out
        // in turn, and its reply waits for the first revocation too.
        let earlier = self.sign_out.take_if(|task| !task.is_finished());
        if earlier.is_some() && self.client.is_none() {
            self.sign_out = earlier;
            return;
        }
        let revocation = match self.remove_sign_in().await {
            Ok(revocation) => revocation,
            Err(message) => {
                self.sign_out = earlier;
                self.send(replier, &BackendMessage::LogoutFailed { message });
                return;
            }
        };
        self.sign_out_generation += 1;
        let generation = self.sign_out_generation;
        let unreported = std::mem::take(&mut self.revocation_unreported);
        let replier = replier.clone();
        let out = revocation.as_ref().and_then(|_| revocation_out());
        let sent = std::mem::take(&mut self.sent_at_sign_out);
        let revoked = revocation.as_ref().map(LichessClient::token_digest);
        self.sign_out = Some(tokio::spawn(async move {
            // A move, resignation or claim already handed over goes first,
            // with the token it was sent under.
            finish_sent_board_requests(sent, revoked).await;
            let mut token_revoked = revoke_signed_out_token(revocation).await && !unreported;
            drop(out);
            if let Some(earlier) = earlier {
                token_revoked &= earlier.await.unwrap_or(false);
            }
            let mut backend = replier.backend.lock().await;
            if backend.sign_out_generation != generation {
                return token_revoked;
            }
            backend.sign_out = None;
            // A sign-in that completed meanwhile (after a frontend reload) owns
            // the screen; returning to sign-in would discard it.
            if backend.client.is_none() {
                backend.send(&replier, &BackendMessage::SignedOut { token_revoked });
            } else {
                backend.revocation_unreported |= !token_revoked;
            }
            token_revoked
        }));
    }

    /// Removes this tablet's sign-in: the saved token first, so a failure leaves
    /// the account signed in and usable, then every account activity. Returns a
    /// client for the token still to revoke at Lichess: the signed-in one, or the
    /// saved token when no account was installed.
    async fn remove_sign_in(&mut self) -> Result<Option<LichessClient>, String> {
        self.stop_sign_in(None).await;
        let orphan = orphaned_minted_token(&self.token_path, self.client.as_ref());
        let revocation = self.client.clone().or_else(|| {
            let saved = std::fs::read_to_string(&self.token_path).ok()?;
            let token = saved.trim();
            (!token.is_empty()).then(|| LichessClient::for_router(token.to_owned()))
        });
        if let Err(error) = crate::storage::remove(&self.token_path) {
            log::warn!("could not remove the saved sign-in: {error}");
            return Err(sign_in_removal_failure(error.kind()).into());
        }
        // A marker left behind is removed by the next pasted sign-in.
        let _ = credentials::mark(&self.token_path, &[]);
        drop(MintedToken::new(orphan));
        self.sent_at_sign_out = self.take_sent_board_requests().await;
        self.clear_authenticated_account().await;
        Ok(revocation)
    }

    async fn reject_authenticated_account(&mut self, replier: &BackendReplier<Self>) {
        self.clear_authenticated_account().await;
        self.send(replier, &BackendMessage::TokenInvalid {
            reason: "Lichess rejected the current sign-in. Sign in again.".into(),
        });
    }

    async fn clear_authenticated_account(&mut self) {
        self.stop_account_activity().await;
        self.client = None;
        self.signed_in.set(None);
        self.my_id = None;
        self.username = None;
    }

    async fn stop_account_activity(&mut self) {
        stop_task(&mut self.sign_in_connectivity).await;
        self.review_scope = None;
        self.retained_review_archive = None;
        stop_task(&mut self.opening_explorer).await;
        stop_game_request(&mut self.pgn_export).await;
        stop_task(&mut self.home_games).await;
        stop_task(&mut self.home_ratings).await;
        stop_game_request(&mut self.history_load).await;
        stop_game_request(&mut self.review_export).await;
        self.stop_cloud_evaluations().await;
        stop_game_request(&mut self.pending_match).await;
        stop_game_request(&mut self.pending_challenge_action).await;
        if let Some(account) = self.account_stream.as_mut() {
            abort_task(&mut account.task).await;
            account.challenge_list.lock().expect("challenge list lock poisoned").retired = true;
            self.account_stream = None;
        }
        self.stop_game_stream().await;
    }

    async fn stop_game_stream(&mut self) {
        stop_task(&mut self.move_submission).await;
        stop_task(&mut self.game_action).await;
        for mut left in std::mem::take(&mut self.left_requests) {
            abort_task(&mut left.task).await;
        }
        self.drop_game_stream().await;
    }

    /// Leaves the board but not what was asked on it: a move, offer or
    /// resignation already handed over still reaches Lichess, as a chat preset
    /// does, and only its reply to this board is dropped.
    async fn leave_game_stream(&mut self) {
        let unanswered = self.session.lock().await.as_ref()
            .map(|game| (game.game_id.clone(), game.move_pending(), game.takeback_pending()));
        self.left_requests.retain(|left| !left.task.is_finished());
        let (move_task, action_task) = (self.move_submission.take(), self.game_action.take());
        let (game_id, move_pending, takeback_pending) = unanswered.unwrap_or_default();
        let left = [
            (move_task, move_pending.then_some(LeftHold::Move)),
            (action_task, takeback_pending.then_some(LeftHold::Takeback)),
        ];
        for (task, hold) in left {
            if let Some(task) = task.filter(|task| !task.is_finished()) {
                self.left_requests.push(LeftRequest { game_id: game_id.clone(), hold, task });
            }
        }
        self.drop_game_stream().await;
    }

    /// Leaves the board as Back does and takes what it had sent, from this
    /// board and boards left before, out of the account's activity: an abort
    /// at sign-out or a switch would drop a move, resignation or claim not
    /// yet on its way, while the board's own Back lets it go.
    async fn take_sent_board_requests(&mut self) -> Vec<tokio::task::JoinHandle<()>> {
        self.leave_game_stream().await;
        self.held_past_sign_out.retain(|(.., task)| !task.is_finished());
        let account_id = self.my_id.clone().unwrap_or_default();
        std::mem::take(&mut self.left_requests).into_iter().map(|left| {
            if let Some(hold) = left.hold {
                self.held_past_sign_out.push((account_id.clone(), left.game_id, hold, left.task.abort_handle()));
            }
            left.task
        }).collect()
    }

    /// Why a move or takeback of this game waits for one sent from a board
    /// left: each names no ply, and could land beside it on a board not
    /// shown. A takeback waits behind a takeback too, so each answer marks
    /// the board with its own ask.
    fn left_request_hold(&self, game_id: &str) -> Option<&'static str> {
        let account_id = self.my_id.as_deref().unwrap_or_default();
        let left = self.left_requests.iter()
            .filter(|left| left.game_id == game_id && !left.task.is_finished())
            .filter_map(|left| left.hold);
        let past_sign_out = self.held_past_sign_out.iter()
            .filter(|(account, game, _, task)| account == account_id && game == game_id && !task.is_finished())
            .map(|(_, _, hold, _)| *hold);
        let mut out = left.chain(past_sign_out);
        out.next().map(|hold| match hold {
            LeftHold::Move => "Wait for your move to be sent.",
            LeftHold::Takeback => "Wait for the takeback to be sent.",
        })
    }

    async fn drop_game_stream(&mut self) {
        if let Some(stream) = self.game_stream.as_mut() {
            abort_task(&mut stream.task).await;
            stream.after_game_chat.stop().await;
            self.game_stream = None;
        }
        let left = self.session.lock().await.take();
        if let (Some(session), Some(account_id)) = (left, self.my_id.as_deref()) {
            self.game_memory.remember(account_id, session.memory());
        }
    }

    // Chat runs beside board actions, not through their one-at-a-time gate:
    // a preset never waits for, or holds up, a draw offer or a resignation.
    fn start_chat(&mut self, replier: &BackendReplier<Self>, game_id: String, text: String) {
        let account = self.client.clone()
            .zip(self.account_stream.as_ref().map(|account| account.credential_rejected.clone()));
        let attached = self.game_stream.as_ref()
            .map(|stream| (stream.game_id.as_str(), stream.player_chat.load(Ordering::Relaxed)));
        // Lichess's flood rule drops a line its POST still answers ok: held
        // here as a limit, as the line would be.
        let now = crate::boot_clock::now();
        let flood = self.chat_pace.wait(now).map(|wait| (wait, ReadWaitReason::RateLimited));
        let wait = self.chat_cooldown.remaining_with_reason().into_iter().chain(flood).max_by_key(|(wait, _)| *wait);
        let preset = match admit_chat(&game_id, &text, account.is_some(), attached, wait, &self.chat_presets) {
            Ok(preset) => {
                self.chat_pace.note(now);
                preset
            }
            Err(refusal) => {
                if let Some(reply) = refusal.reply(&game_id, &text) {
                    self.send(replier, &reply);
                }
                return;
            }
        };
        let Some((client, credential_rejected)) = account else { return };
        let presets = self.chat_presets.clone();
        let cooldown = self.chat_cooldown.clone();
        let pace = self.chat_pace.clone();
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let (signed_in, account_id) = (self.signed_in.clone(), self.my_id.clone());
        // Not tied to the board: a preset tapped just before leaving still
        // goes, within the one-shot request deadline.
        tokio::spawn(async move {
            match settle_chat(&client, game_id, preset, &presets, &cooldown, Some((&pace, now))).await {
                // The answer settles the account's own log either way; on
                // screen it would be filed under another account signed in since.
                Some(reply) => {
                    signed_in.send_while(account_id.as_deref(), &replier, &write_lock, &reply);
                }
                None => report_account_rejection(&replier, &credential_rejected),
            }
        });
    }

    async fn start_game_action<F, Fut>(
        &mut self,
        replier: &BackendReplier<Self>,
        request: GameActionRequest,
        expected_game_id: Option<&str>,
        offer: Option<OfferRequest>,
        post: F,
    )
    where
        F: FnOnce(LichessClient, String) -> Fut + Send + 'static,
        Fut: Future<Output = anyhow::Result<()>> + Send,
    {
        let rejected = |reason: &str| GameActionFailure::Held(reason.to_owned());
        let fail = |reason| {
            self.send(replier, &rejected(reason).reply(expected_game_id, request));
        };
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            fail("Not connected to Lichess");
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        let home_games = account.home_games.clone();
        if request.seconds.is_some_and(|seconds| !(5..=60).contains(&seconds)) {
            fail("Time gift must be between 5 and 60 seconds");
            return;
        }
        // Lichess streams neither a declined draw nor when this player last offered one.
        let draw_answer = offer.filter(|_| request.action == GameAction::Draw).map(|offer| offer.accept);
        // A takeback offered or accepted, as opposed to declined or withdrawn.
        let takeback_yes = request.action == GameAction::Takeback && !offer.is_some_and(|offer| !offer.accept);
        let declines = offer.is_some_and(|offer| !offer.accept);
        let offer = offer.filter(|offer| offer.offer_intent.is_some() || offer.expected_position_id.is_some());
        let scoped = expected_game_id.is_some() || request.request_id.is_some();
        let (game_id, mut canceled, asked_at_ply, asked_at_moves, claim_wait) = {
            let mut guard = self.session.lock().await;
            match game_for_request(guard.as_ref(), expected_game_id) {
                Ok(_) => {}
                Err(reason) => {
                    fail(reason);
                    return;
                }
            }
            let game = guard.as_mut().expect("active game checked above");
            if let Some(offer) = offer {
                if let Err(reason) = game.validate_offer(request.action, offer) {
                    fail(reason);
                    return;
                }
            }
            if let Some((remaining, reason)) = self.game_action_cooldown.remaining_with_reason() {
                self.send(replier, &GameActionFailure::CoolingDown(remaining, reason, true)
                    .reply(scoped.then_some(game.game_id.as_str()), request));
                return;
            }
            // A takeback beside a move in flight could land first, and the
            // move, which names no ply, would be played where it went back to.
            if request.action == GameAction::Takeback && !declines {
                let held = game.move_pending().then_some("Wait for your move to be sent.")
                    .or_else(|| self.left_request_hold(&game.game_id));
                if let Some(reason) = held {
                    fail(reason);
                    return;
                }
            }
            // A move whose answer was lost may have been played, declining the
            // opponent's proposal (MovePlayer.postHumanOrBotPlay): an accept
            // would then propose a takeback of ours, and an offer would take
            // back from a board not yet shown.
            if request.action == GameAction::Takeback && !declines && game.move_outcome_unseen() {
                fail("Wait for the board to show whether your move was played.");
                return;
            }
            if request.action == GameAction::ClaimDraw {
                if let Some(reason) = game.draw_claim_refusal() {
                    fail(reason);
                    return;
                }
            }
            let accept = matches!(request.action, GameAction::Takeback | GameAction::Draw).then_some(!declines);
            let Some(canceled) = game.begin_game_action(request, accept) else {
                fail("A board action is already in progress.");
                return;
            };
            let claim_wait = matches!(request.action, GameAction::ClaimVictory | GameAction::ClaimDraw)
                .then(|| game.claim_wait(crate::boot_clock::now())).flatten();
            (game.game_id.clone(), canceled, game.ply_count(), game.state.moves.clone(), claim_wait)
        };
        stop_task(&mut self.game_action).await;
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let session = self.session.clone();
        let cooldown = self.game_action_cooldown.clone();
        let memories = self.game_memory.clone();
        let account_id = self.my_id.clone();
        let signed_in = self.signed_in.clone();
        self.game_action = Some(tokio::spawn(async move {
            // A settled or abandoned action still runs to Lichess's answer:
            // aborting a sent request would not unsend it, only lose word of it.
            let result = async {
                if let Some(wait) = claim_wait {
                    crate::wake_timer::sleep(wait).await;
                }
                if let Some(offer) = offer {
                    // Recheck at dispatch after yielding to the stream.
                    // An enqueue-only check goes stale, and locking through
                    // HTTP would block authoritative board updates.
                    let guard = session.lock().await;
                    let game = game_for_request(guard.as_ref(), Some(&game_id))
                        .map_err(rejected)?;
                    game.validate_offer(request.action, offer).map_err(rejected)?;
                }
                if let Some((remaining, reason)) = cooldown.remaining_with_reason() {
                    return Err(GameActionFailure::CoolingDown(remaining, reason, true));
                }
                post(client, game_id.clone()).await.map_err(|error| {
                    // The account's own wait, kept for it through a switch
                    // or a sign-out; shown only while it is signed in.
                    if let Some((remaining, reason)) = cooldown.start_wait(&error) {
                        // Record and publish before the Board can settle this action.
                        signed_in.send_while(account_id.as_deref(), &replier, &write_lock, &game_action_wait(remaining, reason));
                        GameActionFailure::CoolingDown(remaining, reason, false)
                    } else {
                        GameActionFailure::Rejected(error)
                    }
                })
            }.await;
            if matches!(&result, Err(GameActionFailure::Rejected(error)) if is_unauthorized(error)) {
                report_account_rejection(&replier, &credential_rejected);
                return;
            }
            let mut guard = session.lock().await;
            let open = guard.as_mut().filter(|game| game.game_id == game_id);
            let own_board = open.is_some() && canceled.try_recv() == Err(oneshot::error::TryRecvError::Empty);
            let Some(game) = open.filter(|_| own_board) else {
                // Settled on a board that ended, or sent from a board since
                // left: a board of this game opened since, or the next, holds
                // to what Lichess took as this one would have.
                let learned = match (&result, request.action) {
                    (Ok(()), GameAction::Takeback) if takeback_yes => Some(LeftOutcome::TakebackSent { asked_at_ply }),
                    (Err(GameActionFailure::Rejected(error)), GameAction::Takeback) if takeback_yes && outcome_unknown(error) =>
                        Some(LeftOutcome::TakebackSent { asked_at_ply }),
                    (Ok(()), GameAction::Draw) if draw_answer == Some(false) =>
                        Some(LeftOutcome::DrawDeclined { moves: asked_at_moves }),
                    (Ok(()), GameAction::Berserk) => Some(LeftOutcome::Berserked),
                    (Err(GameActionFailure::Rejected(error)), GameAction::AddTime) if is_missing_challenge_write(error) => {
                        home_games.give_time_denied.store(true, Ordering::Relaxed);
                        None
                    }
                    _ => None,
                };
                let Some(outcome) = learned else { return };
                match guard.as_mut().filter(|game| game.game_id == game_id) {
                    Some(game) => {
                        if learn_left_outcome(game, &outcome) {
                            send_board_update_locked(&replier, &write_lock, game.board_update());
                        }
                    }
                    None => if let Some(account_id) = &account_id {
                        memories.note_left(account_id, &game_id, outcome);
                    },
                }
                return;
            };
            game.cancel_game_action();
            let (reply, board) = match result {
                Ok(()) => {
                    // Neither reaches the game stream before the next move. An
                    // offer does (BoardDrawOffer), and only if Lichess took it:
                    // it answers 200 to one it drops (BotPlayer.offerDraw).
                    let marked = match (request.action, draw_answer) {
                        (GameAction::Berserk, _) => { game.mark_berserked(); true }
                        (GameAction::AddTime, _) => game.mark_time_given(),
                        (GameAction::Draw, Some(false)) => { game.mark_draw_declined(); true }
                        (GameAction::Takeback, _) if takeback_yes => { game.mark_takeback_sent(asked_at_ply); false }
                        _ => false,
                    };
                    (BackendMessage::GameActionCompleted { game_id, request }, marked.then(|| game.board_update()))
                }
                Err(GameActionFailure::Rejected(error)) if request.action == GameAction::AddTime && is_missing_challenge_write(&error) => {
                    home_games.give_time_denied.store(true, Ordering::Relaxed);
                    game.give_time_refused = true;
                    let failure = GameActionFailure::Rejected(anyhow::anyhow!(GIVE_TIME_NEEDS_SCOPE));
                    (failure.reply(scoped.then_some(game_id.as_str()), request), Some(game.board_update()))
                }
                // A Board API opponent who comes back streams no "gone: false"
                // (RoundAsyncActor.setBotConnected), so the claims would stay up
                // until the notice lapses. A notice re-sent while they are still
                // away brings them back.
                Err(GameActionFailure::Rejected(error)) if matches!(request.action, GameAction::ClaimVictory | GameAction::ClaimDraw)
                    && is_departure_claim_refusal(&error) && game.opponent_departure.is_some() => {
                    game.opponent_departure = None;
                    send_locked(&replier, &write_lock, &BackendMessage::OpponentGone {
                        game_id: game_id.clone(), gone: false, claim_win_in_seconds: None, draw_claimable: None,
                    });
                    let failure = GameActionFailure::Rejected(error);
                    (failure.reply(scoped.then_some(game_id.as_str()), request), Some(game.board_update()))
                }
                // Lichess may have taken it and be going back already
                // (BotPlayer.setTakeback): moves wait as after an answer.
                Err(GameActionFailure::Rejected(error)) if takeback_yes && outcome_unknown(&error) => {
                    game.mark_takeback_sent(asked_at_ply);
                    (GameActionFailure::Rejected(error).reply(scoped.then_some(game_id.as_str()), request), None)
                }
                Err(error) => (error.reply(scoped.then_some(game_id.as_str()), request), None),
            };
            send_locked(&replier, &write_lock, &reply);
            if let Some(board) = board {
                send_board_update_locked(&replier, &write_lock, board);
            }
        }));
    }

    async fn handle_make_move(
        &mut self,
        replier: &BackendReplier<Self>,
        expected_game_id: Option<&str>,
        request: MoveRequest,
    ) {
        let request_id = request.request_id;
        // Every refusal here comes before the move is sent.
        let reject = |game_id, reason| BackendMessage::MoveRejected {
            game_id, request_id, reason, retry_after_ms: None, wait_reason: None, outcome_unknown: false, held: true,
        };
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            self.send(replier, &reject(expected_game_id.map(str::to_owned), "Not connected to Lichess".into()));
            return;
        };
        let credential_rejected = account.credential_rejected.clone();
        let submission = {
            let mut guard = self.session.lock().await;
            if let Err(reason) = game_for_request(guard.as_ref(), expected_game_id) {
                self.send(replier, &reject(expected_game_id.map(str::to_owned), reason.into()));
                return;
            }
            let session = guard.as_mut().expect("active game checked above");
            // The stream can change positions after the UI sends. Checking
            // there misses queued updates, and checking after preview is too late.
            if request.expected_position_id.is_some_and(|id| id != session.position_id) {
                self.send(replier, &reject(Some(session.game_id.clone()), "Board changed.".into()));
                return;
            }
            let uci = match session.try_move(&request.from, &request.to, request.promotion.as_deref()) {
                Ok(uci) => uci,
                Err(reason) => {
                    self.send(replier, &reject(Some(session.game_id.clone()), reason.into()));
                    return;
                }
            };
            if let Some(reason) = self.left_request_hold(&session.game_id) {
                self.send(replier, &reject(Some(session.game_id.clone()), reason.into()));
                return;
            }
            if let Some((remaining, reason)) = self.move_submission_cooldown.remaining_with_reason() {
                self.send(replier, &move_cooling_down(&session.game_id, request_id, remaining, reason, true));
                return;
            }
            let (preview, canceled) = match session.begin_move(&uci, request_id) {
                Ok(pending) => pending,
                Err(error) => {
                    self.send(replier, &reject(Some(session.game_id.clone()), error.to_string()));
                    return;
                }
            };
            // A streamed update must not overtake the preview of this position.
            self.send(replier, &preview);
            MoveSubmission {
                game_id: session.game_id.clone(),
                expected_moves: session.state.moves.clone(),
                uci,
                request,
                canceled,
                memories: self.my_id.clone().map(|account_id| (account_id, self.game_memory.clone())),
                signed_in: self.signed_in.clone(),
            }
        };
        // Only a settled request can reach here with an earlier task still present.
        stop_task(&mut self.move_submission).await;
        self.move_submission = Some(tokio::spawn(submit_move(
            client, submission, self.session.clone(), replier.clone(), self.write_lock.clone(),
            self.move_submission_cooldown.clone(), credential_rejected,
        )));
    }

    /// `seed` names the account whose Lichess preferences become the
    /// tablet's settings, read with the sign-in's one preferences read.
    fn spawn_account_stream(&mut self, replier: BackendReplier<Self>, ratings: Vec<RatingSummary>, seed: Option<String>) {
        let Some(client) = self.client.clone() else { return };
        let write_lock = self.write_lock.clone();
        // Keep one refresh queued behind the active fetch. Awaiting it inside the
        // stream blocked game events, and spawning per event overlaps requests.
        let (challenge_refresh, mut refreshes) = mpsc::channel(1);
        // Arena games to read their tournament for, as (game, tournament).
        let (arena_reads, mut arena_games) = mpsc::channel::<(String, String)>(8);
        let event_refresh = challenge_refresh.clone();
        let challenge_list = Arc::new(std::sync::Mutex::new(ChallengeList::default()));
        self.resume_lost_challenges(&client, &replier, &challenge_list);
        let list = challenge_list.clone();
        let home_games = Arc::new(AccountGames::default());
        let _ = home_games.arena_reads.set(arena_reads.clone());
        let games = home_games.clone();
        let board_session = self.session.clone();
        // Only an explicit server denial proves the list is unavailable.
        // Guessing from scopes can miss alternate grants, and every 403 is too broad.
        let challenge_read_denied = Arc::new(AtomicBool::new(false));
        let denied = challenge_read_denied.clone();
        let credential_rejected = Arc::new(AtomicBool::new(false));
        let rejected = credential_rejected.clone();
        let challenge_declines = Arc::new(ChallengeDeclines::default());
        let declines = challenge_declines.clone();
        let player_id = self.my_id.clone().unwrap_or_default();
        let cooldown = self.account_stream_cooldowns.lock().expect("account stream wait lock poisoned")
            .entry(player_id.clone()).or_default().clone();
        let list_cooldown = self.challenge_list_cooldown.clone();
        let task = tokio::spawn(async move {
            // Both futures drop together when the account is replaced or signed out.
            let refresh = async {
                let mut retry_queued = false;
                while wait_for_challenge_refresh(&list_cooldown, &mut refreshes, retry_queued).await {
                    let ordinary = {
                        let mut list = list.lock().expect("challenge list lock poisoned");
                        // This read covers wakes before it starts. Draining after the
                        // HTTP call or ignoring stream wakes could lose a newer event.
                        let _ = refreshes.try_recv();
                        list.read_resolutions = Some(HashSet::new());
                        let ordinary = !list.retry_pending;
                        if ordinary {
                            send_locked(&replier, &write_lock, &BackendMessage::ChallengesLoading { loading: true });
                        }
                        ordinary
                    };
                    let result = client.get_challenges().await;
                    let mut list = list.lock().expect("challenge list lock poisoned");
                    list.finish_read(result.is_ok());
                    // Report before mapping to a list failure. A generic error
                    // keeps a revoked session active, and treating 403 as global loses Board access.
                    if result.as_ref().err().is_some_and(is_unauthorized) {
                        report_account_rejection(&replier, &rejected);
                        break;
                    }
                    let stop = if let Some((remaining, reason)) = result.as_ref().err().and_then(|error| list_cooldown.start_wait(error)) {
                        send_challenge_list_failure(&replier, &write_lock, &list, &challenge_list_wait(remaining, reason));
                        set_challenge_retry_pending(&replier, &write_lock, &mut list, true);
                        retry_queued = true;
                        false
                    } else {
                        retry_queued = false;
                        let reply = challenge_list_reply(result, &mut list, &games);
                        let stop = match &reply {
                            BackendMessage::ChallengesLoadFailed { retryable: Some(false), .. } => {
                                denied.store(true, Ordering::Relaxed);
                                send_locked(&replier, &write_lock, &reply);
                                true
                            }
                            BackendMessage::ChallengesLoadFailed { .. } => {
                                send_challenge_list_failure(&replier, &write_lock, &list, &reply);
                                false
                            }
                            _ => {
                                send_locked(&replier, &write_lock, &reply);
                                false
                            }
                        };
                        set_challenge_retry_pending(&replier, &write_lock, &mut list, false);
                        stop
                    };
                    if ordinary {
                        send_locked(&replier, &write_lock, &BackendMessage::ChallengesLoading { loading: false });
                    }
                    if stop { break; }
                }
            };
            // One preferences read per sign-in. Rated takebacks follow the
            // account's takeback preference; a failed read (a token without
            // preference:read) keeps casual games only, and the tablet's
            // own settings.
            // Set once the account stream is back after an outage, which
            // every wake from sleep brings: a tablet stays signed in for
            // weeks, and the preference may have changed on Lichess.
            let preferences_stale = Notify::new();
            let preferences = async {
                let mut seed = seed;
                loop {
                    // Read again until Lichess answers: without the takeback
                    // preference a rated board offers no takeback for the whole
                    // sign-in, and a first sign-in would seed no settings.
                    let mut wait = PREFERENCES_RETRY;
                    let prefs = loop {
                        match client.get_account_preferences().await {
                            Ok(Some(prefs)) => break prefs,
                            Ok(None) => return,
                            // Refused, or not there: asking again changes nothing.
                            Err(error) if is_auth_rejection(&error) || lichess_not_found(&error) || lichess_bad_request(&error) => {
                                log::info!("Lichess preferences unavailable: {error}");
                                return;
                            }
                            Err(error) => {
                                log::info!("Lichess preferences unavailable, reading again: {error}");
                                let asked = RetryWait::after_error(&error).map_or(Duration::ZERO, |retry| retry.duration);
                                // The account stream back after an outage reads
                                // again at once, as the network is back, unless
                                // Lichess asked for the wait.
                                if asked.is_zero() {
                                    tokio::select! {
                                        () = crate::wake_timer::sleep(wait) => {}
                                        () = preferences_stale.notified() => {}
                                    }
                                } else {
                                    crate::wake_timer::sleep(wait.max(asked)).await;
                                }
                                wait = (wait * 2).min(PREFERENCES_RETRY_MAX);
                            }
                        }
                    };
                    if let Some(value) = prefs.takeback.filter(|value| (1..=3).contains(value)) {
                        games.takeback_preference.store(value, Ordering::Relaxed);
                        // A board opened before the reply takes it now.
                        if let Some(session) = board_session.lock().await.as_mut() {
                            if session.takeback_preference != Some(value) {
                                session.takeback_preference = Some(value);
                                send_board_update_locked(&replier, &write_lock, session.board_update());
                            }
                        }
                    }
                    // Settings are seeded from the first read only.
                    if let Some(account_id) = seed.take() {
                        // Under the backend lock, so no settings save or sign-out
                        // is handled between the check and the reply.
                        let backend = replier.backend.lock().await;
                        backend.seed_settings(&replier, &account_id, &prefs);
                    }
                    preferences_stale.notified().await;
                }
            };
            // One read per arena. A failed read keeps berserk on offer, as
            // before the read; Lichess itself still takes a berserk there.
            let arenas = async {
                let mut read = HashSet::new();
                while let Some((game_id, tournament_id)) = arena_games.recv().await {
                    if !read.insert(tournament_id.clone()) {
                        continue;
                    }
                    match client.get_arena_berserkable(&tournament_id).await {
                        Ok(true) => {}
                        Ok(false) => {
                            games.arenas_without_berserk.lock().expect("arena lock poisoned").insert(tournament_id);
                            if let Some(session) = board_session.lock().await.as_mut().filter(|session| session.game_id == game_id) {
                                if !session.berserk_refused {
                                    session.berserk_refused = true;
                                    send_board_update_locked(&replier, &write_lock, session.board_update());
                                }
                            }
                        }
                        Err(error) => log::info!("arena {tournament_id} unavailable: {error}"),
                    }
                }
            };
            tokio::join!(
                read_account_events(&client, &replier, &write_lock, &event_refresh, AccountEventScope {
                    games: &games, challenges: &list, board_session: &board_session,
                    credential_rejected: &rejected, cooldown: &cooldown, declines: &declines,
                    player_id: &player_id, arena_reads: &arena_reads, preferences_stale: &preferences_stale,
                }),
                refresh,
                preferences,
                arenas,
            );
        });
        self.account_stream = Some(AccountStream {
            task, challenge_refresh, challenge_list, challenge_read_denied, home_games,
            // The verified profile can cover a first Home failure. A screen
            // cache misses reloads, and a process cache can leak across accounts.
            ratings: Arc::new(std::sync::Mutex::new(ratings)), credential_rejected, challenge_declines,
        });
    }

    /// Takes up the withdrawal of the account's challenges whose connection
    /// dropped before a restart or sign-out, while Lichess may keep them;
    /// the first list read shows them on Home.
    fn resume_lost_challenges(
        &self, client: &LichessClient, replier: &BackendReplier<Self>, challenge_list: &Arc<std::sync::Mutex<ChallengeList>>,
    ) {
        let Some(account) = self.my_id.clone() else { return };
        let config_dir = self.token_path.parent().unwrap_or_else(|| Path::new(".")).to_owned();
        let now = crate::boot_clock::now();
        for (row, ago) in crate::lost_challenges::of_account(&config_dir, &account, LOST_CHALLENGE_DISK_LIFETIME) {
            // A boot clock younger than the loss (the tablet restarted) counts
            // from now, as does a loss past Lichess's three hours by a wall
            // clock that may have been wrong: Lichess's answer settles it.
            let lost_at = Some(ago).filter(|ago| *ago < OFFLINE_CHALLENGE_LIFETIME)
                .and_then(|ago| now.checked_sub(ago)).unwrap_or(now);
            let id = row.id.clone();
            if challenge_list.lock().expect("challenge list lock poisoned").remember_sent(row, lost_at).is_some() {
                tokio::spawn(withdraw_lost_challenge(LostChallenge {
                    client: client.clone(), id, list: challenge_list.clone(),
                    replier: replier.clone(), write_lock: self.write_lock.clone(),
                    account: (self.signed_in.clone(), Some(account.clone())),
                    config_dir: config_dir.clone(), lost_at,
                }));
            }
        }
    }

    fn queue_challenge_refresh(&self, replier: &BackendReplier<Self>, replay_cached: bool) {
        if let Some(account) = &self.account_stream {
            let mut list = account.challenge_list.lock().expect("challenge list lock poisoned");
            if account.credential_rejected.load(Ordering::Relaxed) {
                return;
            }
            if account.challenge_read_denied.load(Ordering::Relaxed) {
                // Without the list, the stream's rematch offers are all a
                // reloaded screen can see, after the denial as they came.
                list.expire_rematch_offers(crate::boot_clock::now());
                self.send(replier, &challenge_read_denial());
                if list.snapshot.as_ref().is_some_and(|offers| !offers.is_empty()) {
                    send_cached_challenges(replier, &self.write_lock, &list);
                }
            } else {
                if let Some((remaining, reason)) = self.challenge_list_cooldown.remaining_with_reason() {
                    send_challenge_list_failure(replier, &self.write_lock, &list, &challenge_list_wait(remaining, reason));
                    set_challenge_retry_pending(replier, &self.write_lock, &mut list, true);
                } else if let Some(message) = list.loading_message() {
                    send_cached_challenges(replier, &self.write_lock, &list);
                    self.send(replier, &message);
                    return;
                } else if replay_cached {
                    send_cached_challenges(replier, &self.write_lock, &list);
                }
                let _ = account.challenge_refresh.try_send(());
            }
        }
    }

    async fn start_challenge_action(
        &mut self,
        replier: &BackendReplier<Self>,
        request: ChallengeRequest,
    ) {
        let (Some(client), Some(account)) = (self.client.clone(), self.account_stream.as_ref()) else {
            self.send(replier, &request.failure("Sign in to Lichess to respond to challenges.".into()));
            return;
        };
        let refresh = account.challenge_refresh.clone();
        let list = account.challenge_list.clone();
        let games = account.home_games.clone();
        let credential_rejected = account.credential_rejected.clone();
        let declines = account.challenge_declines.clone();
        if let Some(pending) = self.pending_challenge_action.as_mut() {
            if pending.matches(request.request_id) {
                return;
            }
            if pending.in_flight() {
                self.send(replier, &request.failure("A challenge response is already in progress.".into()));
                return;
            }
        }
        stop_game_request(&mut self.pending_challenge_action).await;
        if let Some((remaining, reason)) = self.challenge_action_cooldown.remaining_with_reason() {
            self.send(replier, &request.cooling_down(remaining, reason));
            return;
        }
        let request_id = request.request_id;
        let replier = replier.clone();
        let write_lock = self.write_lock.clone();
        let cooldown = self.challenge_action_cooldown.clone();
        let details_cooldown = self.challenge_details_cooldown.clone();
        let export_wait = self.game_export_retry_after.clone();
        let (done, completion) = oneshot::channel();
        let task = tokio::spawn(async move {
            let rematch = list.lock().expect("challenge list lock poisoned").rematch_offers.iter()
                .any(|(offer, _, _)| offer.id == request.challenge_id);
            let result = match request.action {
                ChallengeAction::Accept => {
                    accept_playable_challenge(&client, &list, &games, &request.challenge_id, &details_cooldown, &export_wait).await
                }
                ChallengeAction::Decline => {
                    let reason = list.lock().expect("challenge list lock poisoned").decline_reason(&request.challenge_id);
                    match client.decline_challenge(&request.challenge_id, reason).await {
                        // An invitation Lichess no longer has is as good as
                        // declined, unless it is gone because it was accepted
                        // (on the phone, say), which Lichess answers alike.
                        Err(error) if challenge_gone(&error) => {
                            let announced = list.lock().expect("challenge list lock poisoned").announced_games.contains(&request.challenge_id);
                            if announced || matches!(sent_challenge_open(&client, &request.challenge_id).await, Ok(SentChallenge::Started)) {
                                Err(ChallengeResponseError::GameStarted)
                            } else {
                                Ok(())
                            }
                        }
                        result => result.map_err(ChallengeResponseError::Request),
                    }
                }
                ChallengeAction::Withdraw => {
                    let started = list.lock().expect("challenge list lock poisoned").announced_games.contains(&request.challenge_id);
                    if started {
                        Err(ChallengeResponseError::GameStarted)
                    } else {
                        declines.mark_withdrawn(&request.challenge_id, true);
                        // Lichess's cancel aborts the game of a challenge the friend
                        // just accepted, before the account stream says so; reading
                        // its status first leaves that game alone.
                        let result = match sent_challenge_open(&client, &request.challenge_id).await {
                            Ok(SentChallenge::Open) => withdraw_sent_challenge(&client, &request.challenge_id).await,
                            Ok(SentChallenge::Started) => Err(ChallengeResponseError::GameStarted),
                            // Declined, canceled or gone already: nothing left to withdraw.
                            Ok(SentChallenge::Settled) => Ok(()),
                            Err(error) => Err(ChallengeResponseError::Request(error)),
                        };
                        if result.is_err() {
                            declines.mark_withdrawn(&request.challenge_id, false);
                        }
                        result
                    }
                }
            };
            // An accept Lichess can't find may never get a cancel event.
            let gone = matches!(&result, Err(ChallengeResponseError::Request(error)) if challenge_gone(error))
                || matches!(&result, Err(ChallengeResponseError::GameStarted));
            let (failure, reread) = match result {
                Ok(()) => (None, false),
                Err(ChallengeResponseError::Request(error)) if is_unauthorized(&error) => {
                    report_account_rejection(&replier, &credential_rejected);
                    return;
                }
                Err(ChallengeResponseError::Request(error)) => match cooldown.start_wait(&error) {
                    Some((remaining, reason)) => (Some(request.cooling_down(remaining, reason)), false),
                    // Lichess's refusal may mean the list is stale; a local one does not.
                    None if gone && rematch => (Some(request.failure("This rematch offer is no longer available.".into())), true),
                    None => (Some(request.failure(challenge_response_reason(&error))), lichess_answered(&error)),
                },
                Err(ChallengeResponseError::DetailsCoolingDown(remaining, reason)) => {
                    (Some(request.details_cooling_down(remaining, reason)), false)
                }
                Err(ChallengeResponseError::GameStarted) => (Some(request.failure(WITHDRAWN_GAME_STARTED.into())), false),
            };
            if let Some(mut reply) = failure {
                drop(done);
                if let BackendMessage::ChallengeActionFailed { gone: reply_gone, .. } = &mut reply {
                    *reply_gone = gone;
                }
                send_locked(&replier, &write_lock, &reply);
                if gone {
                    let mut list = list.lock().expect("challenge list lock poisoned");
                    if list.resolve(&request.challenge_id) {
                        if let Some(challenges) = list.snapshot.clone() {
                            send_locked(&replier, &write_lock, &list.pending_message(challenges, true));
                        }
                    }
                }
                if reread {
                    let _ = refresh.try_send(());
                }
                return;
            }
            let challenge_id = request.challenge_id;
            list.lock().expect("challenge list lock poisoned").resolve(&challenge_id);
            drop(done);
            let reply = match request.action {
                ChallengeAction::Accept => {
                    games.record_accept(&challenge_id, Instant::now());
                    BackendMessage::ChallengeAccepted { game_id: challenge_id, request_id }
                }
                ChallengeAction::Decline => BackendMessage::ChallengeDeclined { challenge_id, request_id },
                ChallengeAction::Withdraw => BackendMessage::ChallengeCancelled { challenge_id, request_id },
            };
            send_locked(&replier, &write_lock, &reply);
            let _ = refresh.try_send(());
        });
        self.pending_challenge_action = Some(GameRequest { request_id, task, completion: Some(completion) });
    }
}

async fn accept_playable_challenge(
    client: &LichessClient,
    list: &std::sync::Mutex<ChallengeList>,
    games: &AccountGames,
    id: &str,
    details_cooldown: &HeaderRetryCooldown,
    export_wait: &Mutex<Option<RetryWait>>,
) -> Result<(), ChallengeResponseError> {
    // Challenge IDs keep their terms. Reading every invite again adds latency,
    // while trusting the frontend can accept a game the board cannot open.
    let cached = list.lock().expect("challenge list lock poisoned").support.get(id).cloned();
    let board_support = match cached {
        Some(support) => support,
        None => {
            if let Some((remaining, reason)) = details_cooldown.remaining_with_reason() {
                return Err(ChallengeResponseError::DetailsCoolingDown(remaining, reason));
            }
            // A wait on the read holds only reads of terms: an accept of a
            // listed invitation, and any decline, go to other routes.
            let terms = client.get_challenge_terms(id).await.map_err(|error| {
                if let Some(wait) = RetryWait::after_error(&error) {
                    details_cooldown.set(wait);
                    return ChallengeResponseError::DetailsCoolingDown(wait.duration, wait.reason);
                }
                ChallengeResponseError::Request(error.context("Couldn't verify the challenge details"))
            })?;
            challenge_board_support(&terms)
        }
    };
    let board_support = match board_support {
        BoardSupport::Playable => settle_unseen_rematch(client, list, games, id, export_wait).await,
        support => support,
    };
    let result = match board_support {
        BoardSupport::Playable => match client.accept_challenge(id).await {
            // The accept may have gone through though its answer was lost:
            // a retry would find the challenge gone. Only the accept's own
            // answer counts, not a read of the terms before it.
            Err(error) if outcome_unknown(&error) && accept_went_through(client, list, id).await => Ok(()),
            result => result,
        },
        BoardSupport::Unavailable(reason) => Err(anyhow::anyhow!(reason)),
        BoardSupport::Unknown => {
            Err(anyhow::anyhow!("Couldn't check whether this challenge can be played on the tablet. Try again."))
        }
    };
    result.map_err(ChallengeResponseError::Request)
}

fn board_support(variant: Option<&Variant>, clock: BoardSupport) -> BoardSupport {
    match variant {
        Some(variant) if !supports_variant(&variant.key) => {
            BoardSupport::Unavailable(format!("{} games can't be played on the tablet.", variant.name))
        }
        None if clock == BoardSupport::Playable => BoardSupport::Unknown,
        _ => clock,
    }
}

fn challenge_board_support(terms: &ChallengeTerms) -> BoardSupport {
    let from_clock = terms.time_control.as_ref().and_then(|time_control| {
        match time_control.kind.as_deref() {
            Some("correspondence" | "unlimited") => Some(true),
            Some("clock") | None => time_control.limit.zip(time_control.increment).map(|(limit, increment)| {
                board_clock_estimate_seconds(u64::from(limit), increment) >= BOARD_BLITZ_MIN_ESTIMATE_SECONDS
            }),
            _ => None,
        }
    });
    let clock_supported = from_clock.or(match terms.speed.as_deref() {
        Some("ultraBullet" | "bullet") => Some(false),
        Some("blitz" | "rapid" | "classical" | "correspondence") => Some(true),
        _ => None,
    });
    let clock = match clock_supported {
        Some(false) => BoardSupport::Unavailable(TOO_FAST_FOR_THE_BOARD.into()),
        Some(true) => BoardSupport::Playable,
        None => BoardSupport::Unknown,
    };
    // Lichess checks a setup with scalachess's own limits; the board refuses
    // what it cannot replay, rather than accept a game it then cannot open.
    let from_position = terms.variant.as_ref().is_some_and(|variant| starts_from_own_position(&variant.key));
    let unplayable_start = from_position && terms.initial_fen.as_deref()
        .is_some_and(|fen| crate::game::rules::starting_position(fen).is_err());
    match board_support(terms.variant.as_ref(), clock) {
        BoardSupport::Unavailable(reason) => BoardSupport::Unavailable(reason),
        _ if unplayable_start => BoardSupport::Unavailable(UNPLAYABLE_START.into()),
        support => support,
    }
}

const MASTERS_HAS_NO_CHESS960: &str = "The Masters database has no Chess960 games. Choose Lichess games.";
const GIVE_TIME_NEEDS_SCOPE: &str = "Giving time needs a Lichess token with challenge:write permission.";
const OPEN_LINK_NEEDS_SCOPE: &str = "Sharing a link needs a Lichess token with challenge:write permission.";
// A 404 from an export: the game is gone (deleted, or never there), so no retry.
const GAME_NOT_FOUND: &str = "Lichess couldn't find this game.";
const TOO_FAST_FOR_THE_BOARD: &str = "Lichess allows Blitz or slower for challenges played on the tablet.";
const SEEK_REMATCH_TOO_FAST: &str = "Lichess allows Rapid or slower for a rematch of a lobby game on the tablet.";

// A game's own rematch offer, accepted, is made under that game's source
// (Rematcher.rematch), and lila keeps a Blitz game paired by a seek off the
// Board API. An unknown source stays playable. A stored challenge naming a
// game (offerRematchForGame) is joined as a Friend game instead
// (ChallengeJoiner.createGame), which plays at Blitz: only offers the
// stream alone has shown are limited, never a row a list read has listed.
fn stream_rematch_offer(challenge: IncomingChallenge, list: &ChallengeList, games: &HomeGameList) -> (ChallengeInfo, BoardSupport) {
    let (mut offer, mut support) = challenge_info(challenge);
    if !list.listed_offers.contains(&offer.id) {
        limit_seek_rematch(&mut offer, &mut support, games);
    }
    (offer, support)
}

// A stream-only rematch of a game not seen paired is read before it is
// accepted: lila keeps a Blitz rematch of a lobby or pool game off the
// Board API (Rematcher.rematch keeps the source). A read that fails leaves
// the accept to Lichess, as before.
async fn settle_unseen_rematch(
    client: &LichessClient,
    list: &std::sync::Mutex<ChallengeList>,
    games: &AccountGames,
    id: &str,
    export_wait: &Mutex<Option<RetryWait>>,
) -> BoardSupport {
    let unseen = {
        let list = list.lock().expect("challenge list lock poisoned");
        let home = games.list.lock().expect("home game list lock poisoned");
        unseen_rematch_source(&list, &home, id)
    };
    let Some(game_id) = unseen else { return BoardSupport::Playable };
    // The game export's own wait holds this read too, and a limit it meets
    // holds the other exports.
    let source = match request_game_export(export_wait, client.export_game(&game_id)).await {
        Ok(export) => export.source,
        Err(GameExportFailure::CoolingDown { remaining, .. }) => {
            log::debug!("couldn't read how game {game_id} was paired for {remaining:?} more");
            return BoardSupport::Playable;
        }
        Err(GameExportFailure::Request(error)) => {
            log::debug!("couldn't read how game {game_id} was paired: {error}");
            return BoardSupport::Playable;
        }
    };
    let mut list = list.lock().expect("challenge list lock poisoned");
    let mut home = games.list.lock().expect("home game list lock poisoned");
    home.note_source(&game_id, source.as_deref());
    let Some((offer, _, _)) = list.rematch_offers.iter().find(|(offer, _, _)| offer.id == id) else {
        return BoardSupport::Playable;
    };
    let mut offer = offer.clone();
    let mut support = BoardSupport::Playable;
    limit_seek_rematch(&mut offer, &mut support, &home);
    if support != BoardSupport::Playable {
        list.support.insert(id.to_owned(), support.clone());
    }
    support
}

fn rematch_is_blitz(info: &ChallengeInfo) -> bool {
    info.time_control == crate::protocol::ChallengeTimeControlKind::Clock &&
        info.limit_seconds.zip(info.increment_seconds).is_some_and(|(limit, increment)| {
            board_clock_estimate_seconds(u64::from(limit), increment) < BOARD_RAPID_MIN_ESTIMATE_SECONDS
        })
}

// The game a stream-only Blitz rematch offer names, when this sign-in never
// saw how it was paired (played elsewhere, or before the app started): its
// source decides whether the rematch plays on the board.
fn unseen_rematch_source(list: &ChallengeList, games: &HomeGameList, id: &str) -> Option<String> {
    if list.listed_offers.contains(id) {
        return None;
    }
    let (offer, _, _) = list.rematch_offers.iter().find(|(offer, _, _)| offer.id == id)?;
    let game_id = offer.rematch_of.as_deref().filter(|game_id| !game_id.trim().is_empty())?;
    let seen = games.paired_by_seek(game_id) || games.paired_event(game_id).is_some() || games.finished_game(game_id).is_some();
    (rematch_is_blitz(offer) && !seen).then(|| game_id.to_owned())
}

fn limit_seek_rematch(info: &mut ChallengeInfo, decision: &mut BoardSupport, games: &HomeGameList) {
    let blitz = rematch_is_blitz(info);
    if matches!(decision, BoardSupport::Playable) && blitz &&
        info.rematch_of.as_deref().is_some_and(|game_id| games.paired_by_seek(game_id)) {
        *decision = BoardSupport::Unavailable(SEEK_REMATCH_TOO_FAST.into());
        (info.board_supported, info.board_unavailable_reason) = decision.summary_fields();
    }
}
const UNPLAYABLE_START: &str = "This starting position can't be played on the tablet.";

#[cfg(test)]
mod challenge_board_support_tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn invitation_eligibility_uses_the_friend_clock_and_preserves_unknown_terms() {
        use BoardSupport::{Playable, Unavailable, Unknown};
        let standard = json!({"key": "standard", "name": "Standard"});
        let atomic = json!({"key": "atomic", "name": "Atomic"});
        let from_position = json!({"key": "fromPosition", "name": "From Position"});
        let chess960 = json!({"key": "chess960", "name": "Chess960"});
        let unplayable = Unavailable(UNPLAYABLE_START.into());
        let too_fast = Unavailable("Lichess allows Blitz or slower for challenges played on the tablet.".into());
        for (terms, expected) in [
            (json!({"variant": standard, "timeControl": {"type": "clock", "limit": 99, "increment": 2}}), too_fast.clone()),
            (json!({"variant": standard, "timeControl": {"limit": 100, "increment": 2}}), Playable),
            (json!({"variant": standard, "timeControl": {"type": "clock", "limit": 0, "increment": 5}}), Playable),
            (json!({"variant": standard, "speed": "ultraBullet"}), too_fast.clone()),
            (json!({"speed": "bullet"}), too_fast),
            (json!({"variant": standard, "speed": "blitz", "timeControl": {"type": "clock", "limit": 60}}), Playable),
            (json!({"variant": standard, "timeControl": {"type": "unlimited"}}), Playable),
            (json!({"variant": standard, "timeControl": {"type": "correspondence", "daysPerTurn": 3}}), Playable),
            (json!({"variant": standard, "speed": "newSpeed"}), Unknown),
            (json!({"variant": standard, "timeControl": {"type": "future", "limit": 600, "increment": 0}}), Unknown),
            (json!({"speed": "rapid"}), Unknown),
            (json!({"variant": atomic}), Unavailable("Atomic games can't be played on the tablet.".into())),
            (json!({"variant": from_position, "speed": "rapid", "initialFen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/R1BQKBNR w KQkq - 0 1"}), Playable),
            (json!({"variant": from_position, "speed": "rapid", "initialFen": "4k3/8/8/8/8/8/8/8 w - - 0 1"}), unplayable.clone()),
            (json!({"variant": from_position, "speed": "rapid", "initialFen": "not a fen"}), unplayable.clone()),
            (json!({"variant": from_position, "initialFen": "4k3/8/8/8/8/8/8/8 w - - 0 1"}), unplayable.clone()),
            (json!({"variant": chess960, "speed": "rapid", "initialFen": "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1"}), Playable),
            (json!({"variant": chess960, "speed": "rapid", "initialFen": "4k3/8/8/8/8/8/8/8 w - - 0 1"}), unplayable),
            (json!({"variant": chess960, "speed": "bullet"}), Unavailable("Lichess allows Blitz or slower for challenges played on the tablet.".into())),
            // The position matters only to a game that starts from its own.
            (json!({"variant": standard, "speed": "rapid", "initialFen": "4k3/8/8/8/8/8/8/8 w - - 0 1"}), Playable),
        ] {
            let actual = challenge_board_support(&serde_json::from_value(terms.clone()).unwrap());
            assert_eq!(actual, expected, "{terms}");
        }
    }
}

/// The tablet settings an account's Lichess preferences make: the defaults,
/// with each preference the tablet has a setting for and a value it knows.
/// Dark mode stays as it is: it inverts an e-ink screen, which a site theme
/// says nothing about. So does the live clock, which Lichess has no
/// preference for, and the extra resign guard: Lichess's confirmResign asks
/// for the one confirmation the tablet always asks for, not a second.
fn settings_from_account_preferences(prefs: &AccountPreferences) -> crate::settings::AppSettings {
    use crate::settings::{AutoQueen, ConfirmMoves};
    let mut settings = crate::settings::AppSettings::default();
    if let Some(choice) = prefs.auto_queen.and_then(AutoQueen::from_lichess) {
        settings.auto_queen = choice;
    }
    if let Some(bits) = prefs.submit_move {
        settings.confirm_moves = ConfirmMoves::from_lichess(bits);
    }
    if let Some(premove) = prefs.premove {
        settings.premoves_enabled = premove;
    }
    // lila Pref.Coords: 0 none, 1 inside, 2 outside; the tablet draws them inside.
    if let Some(coords) = prefs.coords {
        settings.show_coordinates = coords != 0;
    }
    if let Some(highlight) = prefs.highlight {
        settings.highlight_last_move = highlight;
    }
    if let Some(captured) = prefs.captured {
        settings.show_captured_pieces = captured;
    }
    if let Some(destination) = prefs.destination {
        settings.minimal_highlights = !destination;
    }
    // A theme or piece set the tablet lacks keeps its default.
    if let Some(theme) = &prefs.theme {
        settings.board_theme = theme.clone();
    }
    if let Some(piece_set) = &prefs.piece_set {
        settings.piece_set = piece_set.clone();
    }
    settings.normalized()
}

// The token check runs in its own task and records a wait there, so a sign-in
// cancelled after Lichess has answered still keeps it. Only the check: a QR
// sign-in's wait for the phone must stop with its cancel.
async fn checked_token_grant(
    client: &LichessClient,
    sign_in_wait: &Arc<std::sync::Mutex<Option<RetryWait>>>,
) -> Result<Option<crate::lichess::models::TokenGrant>, SignInError> {
    let (client, sign_in_wait) = (client.clone(), sign_in_wait.clone());
    tokio::spawn(async move {
        client.get_token_grant().await.map_err(|error| {
            let error = SignInError::from(error);
            if let SignInError::CredentialCoolingDown(wait) = &error {
                *sign_in_wait.lock().expect("sign-in retry deadline lock poisoned") = Some(*wait);
            }
            error
        })
    }).await.unwrap_or_else(|error| Err(SignInError::Verification(Some(format!("The token check stopped: {error}")))))
}

async fn verify_sign_in(
    token: String,
    profile: Arc<AccountProfile>,
    sign_in_wait: Arc<std::sync::Mutex<Option<RetryWait>>>,
) -> Result<VerifiedSignIn, SignInError> {
    let client = LichessClient::for_router(token.clone());
    // lila reads the grant from a replica (AccessTokenApi.test): no grant yet
    // is lag, not refusal.
    let unconfirmed = || SignInError::Verification(Some("Lichess has not confirmed this token yet. Try again in a moment.".into()));
    // While one account's profile read is rate-limited, the token check
    // (another limit) names this token's account first, so that account
    // waits under a new token too while another account signs in. No grant
    // yet names no account: the account read then answers a wrong token
    // (401) and gives a fresh one the replica time, as without a wait.
    let early_grant = if profile.holds_an_account() { checked_token_grant(&client, &sign_in_wait).await? } else { None };
    let account = profile.read(&client, early_grant.as_ref().map(|grant| grant.user_id.as_str())).await
        .map_err(|error| match error {
            AccountProfileError::CoolingDown(wait, account_only) => SignInError::ProfileCoolingDown(wait, account_only),
            AccountProfileError::Read(error) => error.into(),
        })?;
    // Account access needs no scope. A live Board stream needs a game, and
    // attempting matchmaking to check the scope would change account state.
    // Otherwise the account read has just taken the token, giving the
    // replica time.
    let grant = match early_grant {
        Some(grant) => grant,
        None => checked_token_grant(&client, &sign_in_wait).await?.ok_or_else(unconfirmed)?,
    };
    if grant.user_id != account.id {
        return Err(SignInError::Verification(Some("Lichess named another account for this token.".into())));
    }
    if !grant.scopes.split(',').any(|scope| scope.trim() == "board:play") {
        return Err(SignInError::MissingBoardScope);
    }
    if account.title.as_deref() == Some("BOT") {
        return Err(SignInError::BotAccount);
    }
    Ok(VerifiedSignIn {
        token, client, my_id: account.id, username: account.username, ratings: ratings_from_perfs(account.perfs),
        minted: None,
    })
}

/// Revokes the signed-out token at Lichess. Without a token there is nothing
/// left to revoke. A failure is only a note for the sign-in screen: the saved
/// sign-in is already gone, and retrying would need the credential kept.
/// A move or action's request times out within this; a claim waits up to a
/// second before it posts.
const SENT_BOARD_REQUEST_WAIT: Duration = Duration::from_secs(22);

/// A token this app minted that stays saved under the signed-in one: a
/// pasted token whose save failed (from a frontend that sent no request id)
/// is used unsaved. Removed with the sign-in, it is to be revoked too, or it
/// would stay live at Lichess for its year.
fn orphaned_minted_token(token_path: &Path, signed_in: Option<&LichessClient>) -> Option<String> {
    let client = signed_in?;
    credentials::saved_minted(token_path).filter(|saved| !client.uses_token(saved))
}

/// Waits for what the account's board had sent, and for what its game
/// creation left to withdraw with the token to revoke (by its digest; any
/// token when there is none), before that token is revoked.
async fn finish_sent_board_requests(mut sent: Vec<tokio::task::JoinHandle<()>>, revoked: Option<u64>) {
    wake_lost_challenges();
    let answered = async {
        for task in &mut sent {
            let _ = task.await;
        }
        withdrawals_answered(revoked).await;
    };
    if crate::wake_timer::timeout(SENT_BOARD_REQUEST_WAIT, answered).await.is_err() {
        log::warn!("a move or board action sent before a sign-out was not answered in time");
        sent.iter().for_each(tokio::task::JoinHandle::abort);
    }
}

async fn revoke_signed_out_token(revocation: Option<LichessClient>) -> bool {
    match revocation {
        None => true,
        Some(client) => match client.revoke_token().await {
            Ok(()) => true,
            Err(error) => {
                log::warn!("could not revoke the signed-out token: {error}");
                false
            }
        },
    }
}

struct AccountEventScope<'a> {
    games: &'a AccountGames,
    challenges: &'a std::sync::Mutex<ChallengeList>,
    board_session: &'a Mutex<Option<GameSession>>,
    credential_rejected: &'a Arc<AtomicBool>,
    cooldown: &'a HeaderRetryCooldown,
    declines: &'a ChallengeDeclines,
    player_id: &'a str,
    arena_reads: &'a mpsc::Sender<(String, String)>,
    preferences_stale: &'a Notify,
}

async fn read_account_events(
    client: &LichessClient,
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    refresh_challenges: &mpsc::Sender<()>,
    scope: AccountEventScope<'_>,
) {
    let AccountEventScope {
        games, challenges, board_session, credential_rejected, cooldown, declines, player_id, arena_reads,
        preferences_stale,
    } = scope;
    let mut reconnect = StreamReconnectDelay::new(Duration::from_secs(30));
    let mut reconnecting = false;
    loop {
        reconnecting |= cooldown.wait_until_ready().await;
        let mut delivery = StreamDelivery::default();
        let attachment_requested_at = crate::boot_clock::now();
        let response = client.stream_lines("/api/stream/event").await;
        if let Err(error) = &response {
            if is_unauthorized(error) {
                report_account_rejection(replier, credential_rejected);
                return;
            }
            if cooldown.start_wait(error).is_some() {
                continue;
            }
        }
        if let Ok(mut lines) = response {
            let connected_at = Instant::now();
            delivery = StreamDelivery::connected();
            let mut previewed_games = HashSet::new();
            let mut last_line = attachment_requested_at;
            while let Ok(Some(line)) = next_stream_line_since(&mut lines, STREAM_IDLE_TIMEOUT, &mut last_line).await {
                delivery.line(connected_at);
                if reconnecting {
                    reconnecting = false;
                    send_locked(replier, write_lock, &BackendMessage::AccountEventsResumed);
                    // Lichess is reachable again: a lost challenge's
                    // withdrawal need not wait out its backoff.
                    wake_lost_challenges();
                    preferences_stale.notify_one();
                    // Home-only refresh misses other screens. Fetching here would stall game events.
                    let _ = refresh_challenges.try_send(());
                }
                match parse_ndjson_line::<EventStreamMessage>(&line) {
                    Some(EventStreamMessage::GameStart { game }) => {
                        // Lichess announces each game on connecting, so a
                        // resumed arena game is read too.
                        if let Some(tournament_id) = game.tournament_id.as_deref().map(str::trim).filter(|id| !id.is_empty()) {
                            let _ = arena_reads.try_send((game.id.clone(), tournament_id.to_owned()));
                        }
                        let first_announcement = {
                            let mut list = challenges.lock().expect("challenge list lock poisoned");
                            let (first, changed) = list.observe_start(&game.id);
                            // Only a game the player has not moved in: an older one, first
                            // announced by a reconnect's replay, is not taken for a new request.
                            let fresh = first && game.has_moved == Some(false);
                            if let Some(level) = game.opponent.as_ref().and_then(|opponent| opponent.ai).filter(|_| fresh) {
                                list.note_computer_start(&game.id, level, crate::boot_clock::now());
                            }
                            if let Some(challenges) = changed {
                                send_locked(replier, write_lock, &list.pending_message(challenges, true));
                            }
                            first
                        };
                        if !first_announcement && previewed_games.contains(&game.id) {
                            continue;
                        }
                        let board_supported = game_start_board_support(&game);
                        let paired_event = game.paired_event();
                        let home_game = {
                            let mut list = games.list.lock().expect("home game list lock poisoned");
                            list.note_source(&game.id, game.source.as_deref());
                            list.note_event(&game.id, paired_event);
                            ongoing_game_from_start(&game, board_supported)
                                .filter(|_| previewed_games.insert(game.id.clone()))
                                .and_then(|preview| list.record_preview(attachment_requested_at, crate::boot_clock::now(), preview, !first_announcement))
                                .map(Box::new)
                        };
                        // A game's own stream names an arena (tournamentId) but
                        // never a Swiss, nor a seek, so a board opened before
                        // this announcement (from Home's cache, just after
                        // start-up) takes them now: an event's rules and
                        // first-move clock, and a seek's New opponent at the end.
                        let from_seek = matches!(game.source.as_deref(), Some("lobby" | "pool")) &&
                            matches!(game.speed.as_deref(), Some("rapid" | "classical" | "correspondence"));
                        if paired_event.is_some() || from_seek {
                            if let Some(session) = board_session.lock().await.as_mut().filter(|session| session.game_id == game.id) {
                                session.from_seek |= from_seek;
                                if let Some(event) = paired_event.filter(|_| session.paired_event.is_none()) {
                                    session.paired_event = Some(event);
                                    send_board_update_locked(replier, write_lock, session.board_update());
                                }
                            }
                        }
                        if !first_announcement {
                            if let Some(game) = home_game {
                                send_locked(replier, write_lock, &BackendMessage::HomeGameUpdated { game });
                            }
                            continue;
                        }
                        // Real-time seeks return no game ID. Match lobby/pool
                        // events, since using any start can open a challenge
                        // and requiring all seekers to Resume adds a tap.
                        let from_lobby = matches!(game.source.as_deref(), Some("lobby" | "pool"));
                        let from_realtime_lobby = from_lobby &&
                            game.speed.as_deref().is_some_and(|speed| speed != "correspondence");
                        // A joined correspondence seek is told apart by its days,
                        // whichever side moves first; the Home row shows them only
                        // on the account's own turn.
                        let seconds_left = game.seconds_left
                            .filter(|_| from_lobby && game.speed.as_deref() == Some("correspondence"))
                            .and_then(|seconds| u32::try_from(seconds).ok());
                        send_locked(replier, write_lock, &BackendMessage::GameStarted {
                            game_id: game.id,
                            from_realtime_lobby,
                            from_lobby,
                            seconds_left,
                            board_supported,
                            speed: game.speed.filter(|speed| matches!(speed.as_str(),
                                "ultraBullet" | "bullet" | "blitz" | "rapid" | "classical" | "correspondence"
                            )),
                            rated: game.rated,
                            color: game.color.filter(|color| matches!(color.as_str(), "white" | "black")),
                            home_game,
                            paired_event,
                        });
                    }
                    Some(EventStreamMessage::Challenge { challenge }) => {
                        // Lichess sends an offer only to the one it is for.
                        let offer = challenge.filter(|challenge| challenge.rematch_of.as_deref().is_some_and(|game_id| !game_id.trim().is_empty()) &&
                            !challenge.id.trim().is_empty() &&
                            (player_id.is_empty() || challenge.dest_user.as_ref().is_none_or(|dest| dest.id.eq_ignore_ascii_case(player_id))));
                        if let Some(offer) = offer {
                            // The list's lock first, as a list read takes them.
                            let mut list = challenges.lock().expect("challenge list lock poisoned");
                            let home = games.list.lock().expect("home game list lock poisoned");
                            let (offer, support) = stream_rematch_offer(*offer, &list, &home);
                            drop(home);
                            if let Some(challenges) = list.offer_rematch(offer, support, crate::boot_clock::now()) {
                                send_locked(replier, write_lock, &list.pending_message(challenges, true));
                            }
                        }
                        let _ = refresh_challenges.try_send(());
                    }
                    Some(EventStreamMessage::ChallengeCanceled { challenge })
                    | Some(EventStreamMessage::ChallengeDeclined { challenge }) => {
                        if let Some(challenge) = challenge.filter(|challenge| !challenge.id.trim().is_empty()) {
                            if let Some(reason) = &challenge.decline_reason {
                                declines.record(&challenge.id, reason);
                            }
                            let mut list = challenges.lock().expect("challenge list lock poisoned");
                            if let Some(challenges) = list.observe_resolution(&challenge.id) {
                                send_locked(replier, write_lock, &list.pending_message(challenges, true));
                            }
                        }
                        let _ = refresh_challenges.try_send(());
                    }
                    Some(EventStreamMessage::GameFinish { game }) => {
                        let mut board = board_session.lock().await;
                        let mut session = board.as_mut().filter(|session| session.game_id == game.id);
                        let board_rated = session.as_mut().map(|session| {
                            session.wait_for_final_position();
                            session.rated
                        });
                        // Trusting only the event can contradict the Board. Defaulting missing mode to Casual loses legacy deltas.
                        let rated = if game.rated == Some(false) || board_rated == Some(false) {
                            Some(false)
                        } else {
                            game.rated.or(board_rated)
                        };
                        let aborted = game.status.as_ref().is_some_and(|status| status.name == "aborted");
                        let finish = report_game_finish(replier, write_lock, &games.list, &game.id, rated, aborted, game.rating_diff);
                        if let Some(status) = &game.status {
                            games.list.lock().expect("home game list lock poisoned").note_finish_result(&game.id, &status.name, game.winner);
                        }
                        if let (Some(session), Some(rated)) = (session, finish.rated) {
                            session.rated = rated;
                        }
                        // Record the finish first so a list read cannot see the ID disappear between stores.
                        challenges.lock().expect("challenge list lock poisoned").announced_games.remove(&game.id);
                        if finish.first {
                            games.finish_observed.notify_one();
                        }
                    }
                    _ => {}
                }
            }
        }
        reconnecting = true;
        let delay = reconnect.after_attempt(delivery.received_for());
        log::warn!("account event stream ended; retrying in {delay:?}");
        crate::wake_timer::sleep(delay).await;
    }
}

fn report_game_finish(
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    game_list: &std::sync::Mutex<HomeGameList>,
    game_id: &str,
    rated: Option<bool>,
    aborted: bool,
    rating_diff: Option<i32>,
) -> FinishObservation {
    // Serialize both messages with snapshots and finish corrections. Unlocking
    // between them could send a delta after another stream establishes Casual.
    let mut list = game_list.lock().expect("home game list lock poisoned");
    let finish = list.finish(game_id, rated, aborted);
    if finish.first || finish.metadata_changed {
        send_locked(replier, write_lock, &BackendMessage::GameFinished {
            game_id: game_id.to_owned(),
            rated: finish.rated,
            aborted: finish.aborted.then_some(true),
            metadata_only: (!finish.first).then_some(true),
        });
    }
    if let Some(rating_diff) = rating_diff.filter(|_| finish.rated != Some(false) && !finish.aborted) {
        send_locked(replier, write_lock, &BackendMessage::RatingDiff { game_id: game_id.to_owned(), rating_diff });
    }
    finish
}

fn report_account_rejection(replier: &BackendReplier<LichessBackend>, rejected: &Arc<AtomicBool>) {
    if rejected.swap(true, Ordering::Relaxed) {
        return;
    }
    let replier = replier.clone();
    let rejected = rejected.clone();
    // The reporting worker is on the shutdown list, so it cannot await teardown itself.
    tokio::spawn(async move {
        let mut backend = replier.backend.lock().await;
        if backend.account_stream.as_ref().is_some_and(|account| Arc::ptr_eq(&account.credential_rejected, &rejected)) {
            backend.reject_authenticated_account(&replier).await;
        }
    });
}

fn send_locked(replier: &BackendReplier<LichessBackend>, lock: &Arc<std::sync::Mutex<()>>, msg: &BackendMessage) {
    debug_assert!(!matches!(msg, BackendMessage::BoardState { .. }), "use send_board_update_locked for BoardState");
    let json = serde_json::to_string(msg).expect("BackendMessage always serializes");
    send_json_locked(replier, lock, &json);
}

fn send_board_update_locked(
    replier: &BackendReplier<LichessBackend>,
    lock: &Arc<std::sync::Mutex<()>>,
    msg: BackendMessage,
) {
    if !matches!(msg, BackendMessage::BoardState { .. }) {
        send_locked(replier, lock, &msg);
    } else if let Some(json) = encode_board_reply(msg) {
        send_json_locked(replier, lock, &json);
    } else {
        log::warn!("BoardState exceeds AppLoad's frame limit after omitting history");
    }
}

fn send_json_locked(replier: &BackendReplier<LichessBackend>, lock: &Arc<std::sync::Mutex<()>>, json: &str) {
    let _guard = lock.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let _ = replier.send_message(MSG_TYPE_BACKEND_TO_FRONTEND, json);
}

#[cfg(test)]
thread_local! {
    // A test's own reply limit, apart from the limit other tests read.
    static TEST_REPLY_LIMIT: std::cell::Cell<Option<usize>> = const { std::cell::Cell::new(None) };
}

fn reply_limit() -> usize {
    #[cfg(test)]
    if let Some(limit) = TEST_REPLY_LIMIT.with(std::cell::Cell::get) {
        return limit;
    }
    APPLOAD_REPLY_LIMIT.load(Ordering::Relaxed)
}

fn encode_bounded_reply(reply: &BackendMessage) -> Option<String> {
    let json = serde_json::to_string(reply).expect("BackendMessage always serializes");
    (json.len() <= reply_limit()).then_some(json)
}

fn retain_finished_board(cache: &OnceLock<Box<str>>, reply: &BackendMessage) {
    if matches!(reply, BackendMessage::BoardState { outcome: Some(_), position_history: Some(_), .. }) {
        if let Some(json) = encode_bounded_reply(reply) {
            let _ = cache.set(json.into_boxed_str());
        }
    }
}

fn encode_board_reply(mut reply: BackendMessage) -> Option<String> {
    if let Some(json) = encode_bounded_reply(&reply) { return Some(json); }
    let BackendMessage::BoardState {
        position_history, move_history, capture_update, initial_in_check, omitted_history_initial_fen, ..
    } = &mut reply else { return None; };
    // AppLoad sends the header before its body. Retrying after a failed send
    // leaves an orphan header, and a move-count cap cannot predict encoded bytes.
    let initial_fen = position_history.take()?.into_vec().into_iter().next()?;
    *omitted_history_initial_fen = Some(initial_fen.into_boxed_str());
    *move_history = None;
    *capture_update = None;
    *initial_in_check = None;
    encode_bounded_reply(&reply)
}

// Per-ply analysis for Review, aligned with the replay's moves. `fens[ply]` is
// the position ply `ply` was played from, where Lichess's best move must be
// legal to be drawn.
fn review_move_analysis(analysis: &[GameMoveAnalysis], fens: &[String], plies: usize) -> Vec<MoveAnalysis> {
    analysis.iter().take(plies).enumerate()
        .map(|(ply, entry)| {
            let (eval_cp, mate_in) = match entry.score {
                Some(ArchivedScore::Centipawns(cp)) => (Some(cp), None),
                Some(ArchivedScore::Mate(mate)) => (None, Some(mate)),
                None => (None, None),
            };
            let (judgment, judgment_comment) = entry.judgment.as_ref()
                .map_or((None, None), |judgment| (Some(judgment.name.clone()), judgment.comment.clone()));
            let best = entry.best.as_ref()
                .and_then(|best| review_best_move(fens.get(ply)?, best));
            // A best move Lichess named that is not legal here leaves its line unchecked: none.
            let best_line = entry.variation.as_deref().filter(|_| judgment.is_some() && (entry.best.is_none() || best.is_some()))
                .and_then(|variation| crate::game::replay::review_best_line(fens.get(ply)?, variation, best.as_deref()));
            MoveAnalysis { eval_cp, mate_in, judgment, judgment_comment, best, best_line }
        })
        .collect()
}

fn encode_review_reply(reply: &mut BackendMessage) -> Option<String> {
    if let Some(json) = encode_bounded_reply(reply) {
        return Some(json);
    }
    let BackendMessage::GameMoves { archive_retained, .. } = reply else { return None; };
    if std::mem::take(archive_retained) {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    // Suggested lines first: the arrow and caption still name the best move.
    let BackendMessage::GameMoves { analysis, .. } = reply else { return None; };
    let mut removed_lines = false;
    for entry in analysis.iter_mut() {
        removed_lines |= entry.best_line.take().is_some();
    }
    if removed_lines {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { opponent_analysis, .. } = reply else { return None; };
    if opponent_analysis.take().is_some() {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { archive_opponent, .. } = reply else { return None; };
    if archive_opponent.take().is_some() {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { archive_details, .. } = reply else { return None; };
    if archive_details.take().is_some() {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { archive_analysis, .. } = reply else { return None; };
    if archive_analysis.take().is_some() {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    // Dropping optional data keeps every ply. Truncating the replay hides the
    // ending, while splitting it requires a different frontend protocol.
    // Best-move arrows go first: the caption still names the move, and a
    // packet that fitted before they were sent keeps everything it had.
    let BackendMessage::GameMoves { analysis, .. } = reply else { return None; };
    let mut removed_best_moves = false;
    for entry in analysis.iter_mut() {
        removed_best_moves |= entry.best.take().is_some();
    }
    if removed_best_moves {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { analysis, .. } = reply else { return None; };
    let mut removed_captions = false;
    for entry in analysis {
        removed_captions |= entry.judgment_comment.take().is_some();
    }
    if removed_captions {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { analysis, .. } = reply else { return None; };
    if !analysis.is_empty() {
        analysis.clear();
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { clock_ms, .. } = reply else { return None; };
    if !clock_ms.is_empty() {
        clock_ms.clear();
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    // Dropping the outcome early can restore stale results. Requiring it at
    // the byte limit can reject an otherwise playable replay.
    let BackendMessage::GameMoves { your_color, .. } = reply else { return None; };
    let side = your_color.take();
    if side.is_some() {
        if let Some(json) = encode_bounded_reply(reply) {
            return Some(json);
        }
    }
    let BackendMessage::GameMoves { archive_outcome, your_color, .. } = reply else { return None; };
    archive_outcome.take()?;
    *your_color = side;
    if let Some(json) = encode_bounded_reply(reply) {
        return Some(json);
    }
    let BackendMessage::GameMoves { your_color, .. } = reply else { return None; };
    your_color.take()?;
    encode_bounded_reply(reply)
}

fn challenge_info(c: IncomingChallenge) -> (ChallengeInfo, BoardSupport) {
    use crate::protocol::ChallengeTimeControlKind;
    let decision = challenge_board_support(&c.terms);
    let (board_supported, board_unavailable_reason) = decision.summary_fields();
    let clock = c.terms.time_control.unwrap_or_default();
    let time_control = match clock.kind.as_deref() {
        Some("clock") => ChallengeTimeControlKind::Clock,
        Some("correspondence") => ChallengeTimeControlKind::Correspondence,
        Some("unlimited") => ChallengeTimeControlKind::Unlimited,
        None if clock.limit.is_some() && clock.increment.is_some() => {
            ChallengeTimeControlKind::Clock
        }
        _ => ChallengeTimeControlKind::Unknown,
    };
    let days_per_turn = clock.days_per_turn
        .filter(|_| time_control == ChallengeTimeControlKind::Correspondence)
        .and_then(|days| u32::try_from(days).ok())
        .filter(|days| *days > 0);
    let variant = c.terms.variant.map(|variant| variant.key);
    let your_color = challenge_your_color(c.color.as_deref(), c.final_color.as_deref(), variant.as_deref());
    let rules = CHALLENGE_RULES.iter()
        .filter(|rule| c.rules.as_ref().is_some_and(|rules| rules.iter().any(|set| set == *rule)))
        .map(|rule| (*rule).to_owned())
        .collect();
    let challenger = c.challenger;
    let info = ChallengeInfo {
        id: c.id,
        // As Lichess's challenge menu names a challenger who is not signed in.
        challenger: challenger.as_ref().map(|user| user.name.clone()).unwrap_or_else(|| "Anonymous".to_owned()),
        challenger_title: challenger.as_ref().and_then(|user| user.title.as_deref())
            .map(str::trim).filter(|title| !title.is_empty()).map(str::to_owned),
        challenger_rating: challenger.as_ref().and_then(|user| user.rating).filter(|rating| *rating > 0),
        challenger_provisional: challenger.as_ref().and_then(|user| user.provisional).unwrap_or(false),
        your_color,
        rules,
        initial_placement: c.terms.initial_fen.as_deref()
            .filter(|_| variant.as_deref() == Some("fromPosition"))
            .and_then(thumbnail_placement),
        limit_seconds: clock.limit,
        increment_seconds: clock.increment,
        time_control,
        days_per_turn,
        variant,
        rated: c.rated,
        board_supported,
        board_unavailable_reason,
        rematch_of: c.rematch_of.filter(|game_id| !game_id.trim().is_empty()),
    };
    (info, decision)
}

/// A row of what the account sent, read as lila's challenge JSON: the
/// destination user is the opponent, and the account's own choice of side.
fn outgoing_challenge(c: IncomingChallenge) -> OutgoingChallenge {
    let dest = c.dest_user.clone();
    let color = match c.color.as_deref() {
        Some("random") if c.terms.variant.as_ref().map(|variant| variant.key.as_str()) != Some("fromPosition") => Some("random".to_owned()),
        Some("random" | "white" | "black") | None => c.final_color.clone().filter(|side| matches!(side.as_str(), "white" | "black"))
            .or_else(|| c.color.clone().filter(|side| matches!(side.as_str(), "white" | "black"))),
        Some(_) => None,
    };
    let (info, _) = challenge_info(c);
    OutgoingChallenge {
        open: dest.is_none(),
        opponent: dest.as_ref().map(|user| user.name.clone()),
        opponent_title: dest.as_ref().and_then(|user| user.title.as_deref())
            .map(str::trim).filter(|title| !title.is_empty()).map(str::to_owned),
        opponent_rating: dest.as_ref().and_then(|user| user.rating).filter(|rating| *rating > 0),
        opponent_provisional: dest.as_ref().and_then(|user| user.provisional).unwrap_or(false),
        your_color: color,
        id: info.id,
        initial_placement: info.initial_placement,
        limit_seconds: info.limit_seconds,
        increment_seconds: info.increment_seconds,
        time_control: info.time_control,
        days_per_turn: info.days_per_turn,
        variant: info.variant,
        rated: info.rated,
    }
}

/// What withdrawing a lost challenge needs besides the client, gathered
/// where the challenge is made: for when its connection drops, or the
/// withdrawal on leaving it fails.
#[derive(Clone)]
struct LostHandOff {
    list: Option<Arc<std::sync::Mutex<ChallengeList>>>,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    signed_in: SignedInAccount,
    account_id: Option<String>,
    config_dir: PathBuf,
}

/// Keeps a real-time challenge Lichess may still hold, lists it on Home and
/// on disk, and withdraws it once Lichess can be reached.
fn start_lost_withdrawal(client: LichessClient, row: OutgoingChallenge, hand_off: LostHandOff) {
    let LostHandOff { list, replier, write_lock, signed_in, account_id, config_dir } = hand_off;
    let list = list.unwrap_or_default();
    let lost_at = crate::boot_clock::now();
    let id = row.id.clone();
    let kept = {
        let mut kept_list = list.lock().expect("challenge list lock poisoned");
        let Some(challenges) = kept_list.remember_sent(row, lost_at) else { return };
        if !kept_list.read_denied && !kept_list.retired {
            signed_in.send_while(account_id.as_deref(), &replier, &write_lock, &kept_list.pending_message(challenges, true));
        }
        kept_list.remembered.last().map(|(kept, _)| kept.clone())
    };
    // On disk, without holding the list.
    if let (Some(account), Some(kept)) = (&account_id, kept) {
        crate::lost_challenges::keep(&config_dir, account, &kept, LOST_CHALLENGE_DISK_LIFETIME);
    }
    tokio::spawn(withdraw_lost_challenge(LostChallenge {
        client, id, list, replier, write_lock, account: (signed_in, account_id), config_dir, lost_at,
    }));
}

struct LostChallenge {
    client: LichessClient,
    id: String,
    list: Arc<std::sync::Mutex<ChallengeList>>,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    account: (SignedInAccount, Option<String>),
    // Where it is kept on disk until withdrawn (lost_challenges).
    config_dir: PathBuf,
    // When it was lost, on the boot clock.
    lost_at: Instant,
}

/// The first wait before reading the account's preferences again after a
/// failed read, doubled each time up to the last.
const PREFERENCES_RETRY: Duration = Duration::from_secs(2);
const PREFERENCES_RETRY_MAX: Duration = Duration::from_secs(5 * 60);

/// The first wait before trying again to withdraw a lost challenge, doubled
/// each time up to the last.
const LOST_CHALLENGE_RETRY: Duration = Duration::from_secs(2);
const LOST_CHALLENGE_RETRY_MAX: Duration = Duration::from_secs(5 * 60);

/// Where a challenge the account sent stands, from Lichess.
enum SentChallenge {
    /// Created or Offline: a cancel withdraws it.
    Open,
    /// Accepted: a cancel would abort its game.
    Started,
    /// Declined, canceled, or no longer held.
    Settled,
}

/// Reads where a sent challenge stands. A token without challenge:read
/// (a pasted board:play one can still challenge and cancel) cannot ask;
/// the games in progress, which any token can read, show whether it was
/// accepted (an accepted challenge's game has its id), and otherwise it
/// counts as open.
async fn sent_challenge_open(client: &LichessClient, id: &str) -> anyhow::Result<SentChallenge> {
    match client.get_challenge_status(id).await {
        Ok(status) if matches!(status.as_str(), "created" | "offline") => Ok(SentChallenge::Open),
        Ok(status) if status == "accepted" => Ok(SentChallenge::Started),
        Ok(_) => Ok(SentChallenge::Settled),
        Err(error) if challenge_gone(&error) => Ok(SentChallenge::Settled),
        Err(error) if is_challenge_read_denial(&error) => {
            let playing = client.get_playing().await?;
            Ok(if playing.iter().any(|game| game.game_id == id) { SentChallenge::Started } else { SentChallenge::Open })
        }
        Err(error) => Err(error),
    }
}

/// How long an accept whose answer was lost waits for its game's
/// announcement before asking Lichess for the challenge's status.
const LOST_ACCEPT_WAIT: Duration = Duration::from_secs(5);

/// Whether an accept whose answer was lost started the game: the account
/// stream announces it (a challenge's game has its id), or Lichess shows
/// the challenge accepted.
async fn accept_went_through(client: &LichessClient, list: &std::sync::Mutex<ChallengeList>, id: &str) -> bool {
    let deadline = crate::boot_clock::now() + LOST_ACCEPT_WAIT;
    loop {
        if list.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).announced_games.contains(id) {
            return true;
        }
        if crate::boot_clock::now() >= deadline {
            return matches!(sent_challenge_open(client, id).await, Ok(SentChallenge::Started));
        }
        crate::wake_timer::sleep(Duration::from_millis(200)).await;
    }
}

/// Cancels a sent challenge: one Lichess no longer has is as good as
/// withdrawn, and a refusal (400) means its game is under way past aborting.
async fn withdraw_sent_challenge(client: &LichessClient, id: &str) -> Result<(), ChallengeResponseError> {
    match client.cancel_challenge(id).await {
        Err(error) if challenge_gone(&error) => Ok(()),
        Err(error) if lichess_bad_request(&error) => Err(ChallengeResponseError::GameStarted),
        result => result.map_err(ChallengeResponseError::Request),
    }
}

/// Withdraws a real-time challenge whose connection dropped, once Lichess
/// can be reached: the player has left New game by then, and Lichess would
/// let the friend accept it for three hours, starting a game nobody is at
/// the board for. Its status is read first, since a cancel would abort a
/// game the friend just accepted. Stops once the row is gone some other way
/// (withdrawn on Home, answered, started), or after those three hours.
async fn withdraw_lost_challenge(lost: LostChallenge) {
    let config_dir = lost.config_dir.clone();
    let id = lost.id.clone();
    // Kept on disk only for a revoked token: the account's next sign-in
    // takes the withdrawal up again.
    if !withdraw_lost_challenge_until_done(lost).await {
        crate::lost_challenges::forget(&config_dir, &id);
    }
}

/// True when the token was refused, and the challenge may still be open.
async fn withdraw_lost_challenge_until_done(lost: LostChallenge) -> bool {
    let LostChallenge { client, id, list, replier, write_lock, account: (signed_in, account_id), lost_at, .. } = lost;
    let mut wait = LOST_CHALLENGE_RETRY;
    // Handed over when a sign-out or exit wakes it from a retry's wait.
    let mut woken: Option<WithdrawalOut> = None;
    let still_kept = || list.lock().expect("challenge list lock poisoned").remembered.iter().any(|(sent, _)| sent.id == id);
    let settle = || {
        let mut list = list.lock().expect("challenge list lock poisoned");
        if list.resolve(&id) && !list.retired {
            let challenges = list.snapshot.clone().unwrap_or_default();
            signed_in.send_while(account_id.as_deref(), &replier, &write_lock, &list.pending_message(challenges, true));
        }
    };
    loop {
        if !still_kept() {
            return false;
        }
        let wakes_seen = LOST_CHALLENGE_WAKES.load(Ordering::SeqCst);
        // A sign-out revokes the token once an attempt under way is answered,
        // and an attempt made again at once is under way from this one.
        let out = woken.take().unwrap_or_else(|| withdrawal_out(&client));
        let done = {
            match sent_challenge_open(&client, &id).await {
                Ok(SentChallenge::Open) if still_kept() => match withdraw_sent_challenge(&client, &id).await {
                    Ok(()) => Some(Ok(true)),
                    // Started past aborting: the account stream brings the game.
                    Err(ChallengeResponseError::GameStarted) => Some(Ok(false)),
                    Err(ChallengeResponseError::Request(error)) if is_unauthorized(&error) => Some(Err(())),
                    Err(ChallengeResponseError::Request(error)) => {
                        log::warn!("could not withdraw lost challenge {id}: {error:#}");
                        None
                    }
                    Err(ChallengeResponseError::DetailsCoolingDown(..)) => None,
                },
                Ok(SentChallenge::Open) => return false,
                // Accepted, declined or canceled: nothing left to withdraw.
                Ok(SentChallenge::Started | SentChallenge::Settled) => Some(Ok(true)),
                Err(error) if is_unauthorized(&error) => Some(Err(())),
                Err(error) => {
                    log::warn!("could not read lost challenge {id}: {error:#}");
                    None
                }
            }
        };
        // Some(Ok(settled)) once done, Some(Err) for a refused token.
        match done {
            Some(Ok(true)) => {
                settle();
                return false;
            }
            Some(Ok(false)) => return false,
            Some(Err(())) => return true,
            None => {}
        }
        if crate::boot_clock::now().saturating_duration_since(lost_at) >= OFFLINE_CHALLENGE_LIFETIME {
            return false;
        }
        let (wake, woke) = oneshot::channel();
        {
            let mut sleepers = LOST_CHALLENGE_SLEEPERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            sleepers.retain(|(_, sleeper)| !sleeper.is_closed());
            sleepers.push((client.clone(), wake));
        }
        // Woken during the attempt, before there was a sleeper to wake.
        if LOST_CHALLENGE_WAKES.load(Ordering::SeqCst) != wakes_seen {
            woken = Some(out);
            continue;
        }
        drop(out);
        tokio::select! {
            () = crate::wake_timer::sleep(wait) => {}
            out = woke => woken = out.ok(),
        }
        wait = (wait * 2).min(LOST_CHALLENGE_RETRY_MAX);
    }
}

/// The row for a real-time challenge this tablet sent whose connection
/// dropped, from what the request asked for.
fn lost_challenge_row(kind: &MatchKind, limit_seconds: u32, increment: u32, chess960: bool, id: &str, opponent: &str) -> OutgoingChallenge {
    let MatchKind::Direct { rated, color, fen, .. } = kind else { unreachable!("only a direct challenge is kept") };
    let variant = if fen.is_some() { "fromPosition" } else if chess960 { "chess960" } else { "standard" };
    OutgoingChallenge {
        id: id.to_owned(),
        opponent: Some(opponent.to_owned()),
        opponent_title: None,
        opponent_rating: None,
        opponent_provisional: false,
        open: false,
        your_color: Some(color.clone()).filter(|side| matches!(side.as_str(), "white" | "black" | "random")),
        initial_placement: fen.as_deref().and_then(thumbnail_placement),
        limit_seconds: Some(limit_seconds),
        increment_seconds: Some(increment),
        time_control: crate::protocol::ChallengeTimeControlKind::Clock,
        days_per_turn: None,
        variant: Some(variant.to_owned()),
        rated: Some(*rated),
    }
}

// lila's GameRule values, in its order.
const CHALLENGE_RULES: [&str; 5] = ["noAbort", "noRematch", "noGiveTime", "noClaimWin", "noEarlyDraw"];

// The side accepting gives the account, as lila's challenge view works it
// out: a random choice shows as random (lila draws finalColor once, but its
// view keeps the draw hidden) except from a position, where the side is shown;
// otherwise the account plays the other side to the challenger's.
fn challenge_your_color(color: Option<&str>, final_color: Option<&str>, variant: Option<&str>) -> Option<String> {
    let challenger_side = match color {
        Some("random") if variant != Some("fromPosition") => return Some("random".to_owned()),
        Some("random" | "white" | "black") | None => final_color.filter(|side| matches!(*side, "white" | "black")),
        Some(_) => None,
    }?;
    Some(if challenger_side == "white" { "black" } else { "white" }.to_owned())
}

fn challenge_list_reply(
    result: anyhow::Result<ChallengeListResponse>,
    list: &mut ChallengeList,
    games: &AccountGames,
) -> BackendMessage {
    match result {
        Ok(ChallengeListResponse { incoming: challenges, outgoing }) => {
            let mut outgoing: Vec<_> = outgoing.into_iter().map(outgoing_challenge).collect();
            let mut known_support = HashMap::new();
            let home = games.list.lock().expect("home game list lock poisoned");
            let mut challenges: Vec<_> = challenges
                .into_iter()
                .map(|c| {
                    // Listed, so a stored challenge: joined as a Friend game.
                    let (info, decision) = challenge_info(c);
                    if info.board_supported.is_some() {
                        known_support.insert(info.id.clone(), decision);
                    }
                    info
                })
                .collect();
            list.resolved.retain(|id| challenges.iter().any(|challenge| challenge.id == *id)
                || outgoing.iter().any(|challenge| challenge.id == *id));
            list.expire_rematch_offers(crate::boot_clock::now());
            let listed = |id: &str| challenges.iter().any(|challenge| challenge.id == id);
            let shown_before = std::mem::take(&mut list.listed_offers);
            list.rematch_offers.retain(|(offer, _, _)| listed(&offer.id) || !shown_before.contains(&offer.id));
            list.listed_offers = list.rematch_offers.iter().map(|(offer, _, _)| offer.id.clone())
                .filter(|id| listed(id)).collect();
            for challenge in &challenges {
                games.record_challenge_rules(&challenge.id, ChallengeRules::from_keys(challenge.rules.iter().map(String::as_str)));
            }
            let games = home;
            let pending = |id: &str| !list.resolved.contains(id) &&
                !list.announced_games.contains(id) && !games.has_finished(id);
            challenges.retain(|challenge| pending(&challenge.id));
            outgoing.retain(|challenge| pending(&challenge.id));
            list.remembered.retain(|(sent, _)| pending(&sent.id));
            list.rematch_offers.retain(|(offer, _, _)| pending(&offer.id));
            for (offer, support, _) in &list.rematch_offers {
                if !challenges.iter().any(|challenge| challenge.id == offer.id) {
                    if offer.board_supported.is_some() {
                        known_support.insert(offer.id.clone(), support.clone());
                    }
                    challenges.push(offer.clone());
                }
            }
            known_support.retain(|id, _| pending(id));
            list.support = known_support;
            list.snapshot = Some(challenges.clone());
            list.read_denied = false;
            list.outgoing = outgoing;
            let kept: Vec<_> = list.remembered.iter().map(|(sent, _)| sent.clone())
                .filter(|sent| !list.outgoing.iter().any(|listed| listed.id == sent.id)).collect();
            list.outgoing.extend(kept);
            list.expire_remembered(crate::boot_clock::now());
            list.pending_message(challenges, false)
        }
        Err(error) if is_challenge_read_denial(&error) => {
            list.snapshot = None;
            list.outgoing.clear();
            // Still withdrawn by the tablet, though Home cannot list them.
            list.read_denied = true;
            list.support.clear();
            list.resolved.clear();
            challenge_read_denial()
        }
        Err(e) => {
            log::warn!("couldn't load challenges: {e}");
            BackendMessage::ChallengesLoadFailed {
                message: if lichess_answered(&e) {
                    format!("Couldn't load challenges. {}", user_facing_reason(&e))
                } else {
                    "Couldn't load challenges. Retry when connected.".to_string()
                },
                retryable: None,
                retry_after_ms: None,
            }
        }
    }
}

fn challenge_read_denial() -> BackendMessage {
    BackendMessage::ChallengesLoadFailed {
        message: "To see incoming challenges, sign in with a token with Read challenges (challenge:read) permission.".into(),
        retryable: Some(false),
        retry_after_ms: None,
    }
}

#[cfg(test)]
mod accepted_game_tests {
    use super::{AccountGames, ACCEPTED_GAME_CREATION_WINDOW};
    use std::time::{Duration, Instant};

    #[test]
    fn an_accepted_game_may_still_be_starting_for_a_few_seconds() {
        let games = AccountGames::default();
        let now = Instant::now();
        assert!(!games.may_be_starting("next1234", now), "never accepted");
        games.record_accept("next1234", now);
        assert!(games.may_be_starting("next1234", now + ACCEPTED_GAME_CREATION_WINDOW - Duration::from_millis(1)));
        assert!(!games.may_be_starting("next1234", now + ACCEPTED_GAME_CREATION_WINDOW));
        assert!(!games.may_be_starting("other123", now));
        // Old accepts are forgotten as new ones come.
        games.record_accept("other123", now + ACCEPTED_GAME_CREATION_WINDOW);
        assert_eq!(games.accepted_at.lock().unwrap().len(), 1);
    }
}

#[cfg(test)]
mod challenge_list_tests {
    use super::{challenge_info, challenge_list_reply, AccountGames, BackendMessage, ChallengeList};

    /// A list read's answer with these rows sent to the account.
    fn listing(rows: serde_json::Value) -> Result<super::ChallengeListResponse, serde_json::Error> {
        serde_json::from_value(serde_json::json!({"in": rows, "out": []}))
    }

    // A request left before its lost answer may still be searching when the
    // next starts: a game announced after the next was sent may be the
    // next one's, and is left for it.
    #[test]
    fn a_lost_computer_game_is_looked_for_before_the_next_request_only() {
        use std::time::Duration;
        let mut list = ChallengeList::default();
        let first = crate::boot_clock::now();
        let second = first + Duration::from_secs(2);
        list.note_computer_request(first);
        list.note_computer_request(second);
        list.note_computer_start("before01", 3, first - Duration::from_millis(1));
        list.note_computer_start("next0001", 3, second);
        assert_eq!(list.take_computer_start(3, first), None, "the older game predates it; the newer may be the next's");
        list.note_computer_start("mine0001", 3, first + Duration::from_secs(1));
        list.note_computer_start("level401", 4, first + Duration::from_secs(1));
        assert_eq!(list.take_computer_start(3, first).as_deref(), Some("mine0001"));
        assert_eq!(list.take_computer_start(3, first), None, "taken once");
        // The next request's own search, with none sent after it, takes its game.
        assert_eq!(list.take_computer_start(3, second).as_deref(), Some("next0001"));
    }

    #[test]
    fn a_lost_challenge_is_kept_for_as_long_as_lichess_keeps_it() {
        let mut list = ChallengeList::default();
        let row = |id: &str| crate::protocol::OutgoingChallenge {
            id: id.into(), opponent: Some("Friend".into()), opponent_title: None, opponent_rating: None,
            opponent_provisional: false, open: false, your_color: None, initial_placement: None,
            limit_seconds: Some(300), increment_seconds: Some(0), time_control: crate::protocol::ChallengeTimeControlKind::Clock,
            days_per_turn: None, variant: None, rated: Some(false),
        };
        let now = std::time::Instant::now();
        assert!(list.remember_sent(row("lost0001"), now).is_some());
        assert!(list.remember_sent(row("lost0001"), now).is_none(), "listed once");
        list.resolved.insert("done0001".into());
        list.announced_games.insert("game0001".into());
        assert!(list.remember_sent(row("done0001"), now).is_none());
        assert!(list.remember_sent(row("game0001"), now).is_none());
        list.expire_remembered(now + super::OFFLINE_CHALLENGE_LIFETIME - std::time::Duration::from_secs(1));
        assert_eq!(list.outgoing.len(), 1);
        list.expire_remembered(now + super::OFFLINE_CHALLENGE_LIFETIME);
        assert!(list.outgoing.is_empty() && list.remembered.is_empty());
        // An answer takes it off before then.
        assert!(list.remember_sent(row("lost0002"), now).is_some());
        assert!(list.remove("lost0002"));
        assert!(list.remembered.is_empty());
        // One a read listed while Created is kept as listed, and listed once.
        let mut listed = row("lost0003");
        listed.opponent_rating = Some(1600);
        list.outgoing.push(listed.clone());
        assert!(list.remember_sent(row("lost0003"), now).is_some());
        assert_eq!(list.outgoing, [listed.clone()]);
        assert_eq!(list.remembered.iter().map(|(kept, _)| kept.clone()).collect::<Vec<_>>(), [listed]);
        assert!(list.remember_sent(row("lost0003"), now).is_none(), "kept once");
    }

    #[test]
    fn challenges_the_account_sent_are_listed_until_they_end() {
        let mut list = ChallengeList::default();
        let games = AccountGames::default();
        let read = || serde_json::from_value(serde_json::json!({"in": [], "out": [
            {"id": "sent0001", "challenger": {"id": "me", "name": "Me"},
             "destUser": {"id": "owl", "name": "Owl", "title": " IM ", "rating": 1500, "provisional": true},
             "rated": true, "variant": {"key": "standard", "name": "Standard"}, "speed": "correspondence",
             "timeControl": {"type": "correspondence", "daysPerTurn": 3}, "color": "white", "finalColor": "white"},
            {"id": "open0001", "challenger": {"id": "me", "name": "Me"}, "destUser": null,
             "rated": false, "variant": {"key": "standard", "name": "Standard"},
             "timeControl": {"type": "clock", "limit": 300, "increment": 3}, "color": "random", "finalColor": "black"},
            {"id": "posn0001", "challenger": {"id": "me", "name": "Me"}, "destUser": {"id": "cat", "name": "Cat"},
             "variant": {"key": "fromPosition", "name": "From Position"}, "initialFen": "8/8/8/8/8/8/k7/K7 w - - 0 1",
             "timeControl": {"type": "unlimited"}, "color": "random", "finalColor": "black"},
        ]})).map_err(anyhow::Error::from);
        let sent = |reply: &BackendMessage| match reply {
            BackendMessage::PendingChallenges { outgoing, .. } => outgoing.iter().map(|c| c.id.clone()).collect::<Vec<_>>(),
            other => panic!("{other:?}"),
        };
        let reply = challenge_list_reply(read(), &mut list, &games);
        assert_eq!(sent(&reply), ["sent0001", "open0001", "posn0001"]);
        let BackendMessage::PendingChallenges { challenges, outgoing, cached } = &reply else { unreachable!() };
        assert!(challenges.is_empty() && !cached);
        let row = serde_json::to_value(&outgoing[0]).unwrap();
        assert_eq!(row, serde_json::json!({
            "id": "sent0001", "opponent": "Owl", "opponent_title": "IM", "opponent_rating": 1500, "opponent_provisional": true,
            "your_color": "white", "limit_seconds": null, "increment_seconds": null, "time_control": "correspondence",
            "days_per_turn": 3, "variant": "standard", "rated": true,
        }));
        let open = serde_json::to_value(&outgoing[1]).unwrap();
        assert_eq!((&open["open"], &open["opponent"], &open["your_color"]), (&serde_json::json!(true), &serde_json::Value::Null, &serde_json::json!("random")), "{open}");
        // From a position the drawn side shows, with the position.
        let position = serde_json::to_value(&outgoing[2]).unwrap();
        assert_eq!((&position["your_color"], &position["initial_placement"], &position["time_control"]),
            (&serde_json::json!("black"), &serde_json::json!("8/8/8/8/8/8/k7/K7"), &serde_json::json!("unlimited")), "{position}");

        // A friend's answer takes a row off, and a read already under way
        // cannot bring it back; a start takes one off as accepted.
        list.read_resolutions = Some(Default::default());
        let after_decline = list.observe_resolution("sent0001").expect("the row goes");
        assert_eq!(sent(&list.pending_message(after_decline, true)), ["open0001", "posn0001"]);
        list.finish_read(true);
        assert_eq!(sent(&challenge_list_reply(read(), &mut list, &games)), ["open0001", "posn0001"]);
        assert!(list.observe_start("posn0001").1.is_some());
        assert_eq!(sent(&challenge_list_reply(read(), &mut list, &games)), ["open0001"]);
    }

    #[test]
    fn a_challenger_who_is_not_signed_in_is_named_as_lichess_names_them() {
        let (anonymous, _) = challenge_info(serde_json::from_value(serde_json::json!({
            "id": "anon0001", "challenger": null, "rated": false, "speed": "correspondence",
            "variant": {"key": "standard", "name": "Standard"}, "timeControl": {"type": "unlimited"},
        })).unwrap());
        assert_eq!(anonymous.challenger, "Anonymous");
        let (named, _) = challenge_info(serde_json::from_value(serde_json::json!({
            "id": "named001", "challenger": {"id": "owl", "name": "Owl"},
        })).unwrap());
        assert_eq!(named.challenger, "Owl");
        assert_eq!((named.challenger_title, named.challenger_rating, named.challenger_provisional), (None, None, false));
        assert_eq!((named.your_color, named.rules), (None, Vec::<String>::new()));
    }

    // A first sign-in starts from the account's own Lichess choices; what the
    // tablet has no setting or value for keeps the tablet's default.
    #[test]
    fn account_preferences_become_the_first_settings() {
        use super::{settings_from_account_preferences, AccountPreferences};
        use crate::settings::{AppSettings, AutoQueen, ConfirmMoves};
        let prefs = AccountPreferences {
            theme: Some("green".into()), piece_set: Some("chessnut".into()), auto_queen: Some(1), premove: Some(false),
            captured: Some(false), highlight: Some(false), destination: Some(false), coords: Some(0), submit_move: Some(3),
            takeback: None,
        };
        assert_eq!(settings_from_account_preferences(&prefs), AppSettings {
            board_theme: "green".into(), piece_set: "chessnut".into(), auto_queen: AutoQueen::Never,
            premoves_enabled: false, show_captured_pieces: false, highlight_last_move: false,
            minimal_highlights: true, show_coordinates: false, confirm_moves: ConfirmMoves::CorrespondenceUnlimited,
            ..AppSettings::default()
        });
        // Lichess's own defaults are the tablet's, outside coordinates show,
        // and a theme the tablet lacks keeps its default.
        let lichess_defaults = AccountPreferences {
            theme: Some("wood".into()), piece_set: Some("alpha".into()), auto_queen: Some(2), premove: Some(true),
            captured: Some(true), highlight: Some(true), destination: Some(true), coords: Some(2), submit_move: Some(2),
            takeback: None,
        };
        assert_eq!(settings_from_account_preferences(&lichess_defaults), AppSettings::default());
        assert_eq!(settings_from_account_preferences(&AccountPreferences::default()), AppSettings::default());
        let odd = AccountPreferences { auto_queen: Some(9), submit_move: Some(16), ..AccountPreferences::default() };
        assert_eq!(settings_from_account_preferences(&odd), AppSettings {
            confirm_moves: ConfirmMoves::Always, ..AppSettings::default()
        });
    }

    // What Lichess shows of an invitation: the challenger's title and rating
    // with its provisional mark, the side accepting gives you, and the rules.
    #[test]
    fn an_invitation_names_its_challenger_side_and_rules_as_lichess_does() {
        let info = |extra: serde_json::Value| {
            let mut row = serde_json::json!({
                "id": "invite01", "rated": true, "speed": "blitz",
                "variant": {"key": "standard", "name": "Standard"},
                "timeControl": {"type": "clock", "limit": 300, "increment": 3},
                "challenger": {"id": "owl", "name": "Owl", "title": "IM", "rating": 1500, "provisional": true},
            });
            row.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
            challenge_info(serde_json::from_value(row).unwrap()).0
        };
        let invitation = info(serde_json::json!({"rules": ["noEarlyDraw", "future", "noAbort"],
                                                 "initialFen": "8/8/8/8/8/8/8/K6k w - - 0 1"}));
        assert_eq!(invitation.initial_placement, None, "a standard game's position is not drawn");
        let position = info(serde_json::json!({"variant": {"key": "fromPosition", "name": "From Position"},
                                               "initialFen": "4k3/8/8/8/8/8/8/4K2R w K - 0 1"}));
        assert_eq!(position.initial_placement.as_deref(), Some("4k3/8/8/8/8/8/8/4K2R"));
        let unreadable = info(serde_json::json!({"variant": {"key": "fromPosition", "name": "From Position"},
                                                 "initialFen": "not a position"}));
        assert_eq!(unreadable.initial_placement, None);
        assert_eq!(invitation.challenger_title.as_deref(), Some("IM"));
        assert_eq!((invitation.challenger_rating, invitation.challenger_provisional), (Some(1500), true));
        assert_eq!(invitation.rules, ["noAbort", "noEarlyDraw"], "lila's order; unknown rules dropped");
        let json = serde_json::to_value(&invitation).unwrap();
        assert_eq!((&json["challenger_title"], &json["challenger_rating"], &json["challenger_provisional"]),
                   (&serde_json::json!("IM"), &serde_json::json!(1500), &serde_json::json!(true)));
        // An unusable rating or title drops only itself.
        let odd = info(serde_json::json!({
            "challenger": {"id": "owl", "name": "Owl", "title": " ", "rating": "high", "provisional": 1},
        }));
        assert_eq!((odd.challenger.as_str(), odd.challenger_title.as_deref(), odd.challenger_rating, odd.challenger_provisional),
                   ("Owl", None, None, false));
        assert!(serde_json::to_value(&odd).unwrap().get("challenger_provisional").is_none());

        // lila's view: you play the other side to the challenger's final one;
        // a random choice stays random except from a position.
        for (color, final_color, variant, expected) in [
            (Some("white"), Some("white"), "standard", Some("black")),
            (Some("black"), Some("black"), "standard", Some("white")),
            (Some("random"), Some("black"), "standard", Some("random")),
            (Some("random"), Some("black"), "fromPosition", Some("white")),
            (Some("random"), Some("white"), "fromPosition", Some("black")),
            (None, Some("white"), "standard", Some("black")),
            (Some("white"), None, "standard", None),
            (Some("purple"), Some("white"), "standard", None),
            (Some("white"), Some("purple"), "standard", None),
        ] {
            let mut extra = serde_json::json!({"variant": {"key": variant, "name": variant}});
            if let Some(color) = color { extra["color"] = serde_json::json!(color); }
            if let Some(final_color) = final_color { extra["finalColor"] = serde_json::json!(final_color); }
            assert_eq!(info(extra).your_color.as_deref(), expected, "{color:?} {final_color:?} {variant}");
        }
    }

    // Rematcher keeps the game's source; Game.isBoardCompatible lets a Blitz
    // game onto the Board API only from a friend, the API or the computer.
    #[test]
    fn a_blitz_rematch_of_a_seek_game_is_unavailable_on_the_board() {
        use crate::protocol::ChallengeInfo;
        let games = AccountGames::default();
        {
            let mut home = games.list.lock().unwrap();
            for seek in ["seek1", "seek2", "seek3"] {
                home.note_source(seek, Some("pool"));
            }
            home.note_source("friend1", Some("friend"));
        }
        let challenge = |id: &str, rematch_of: &str, limit: u32, increment: u32| serde_json::json!({
            "id": id, "challenger": {"id": "opp", "name": "Opp"}, "rematchOf": rematch_of,
            "variant": {"key": "standard", "name": "Standard"},
            "timeControl": {"type": "clock", "limit": limit, "increment": increment},
        });
        let support = |challenges: &[ChallengeInfo]| challenges.iter()
            .map(|c| (c.id.clone(), c.board_supported, c.board_unavailable_reason.clone()))
            .collect::<Vec<_>>();
        // A game's own offer, shown by the stream alone, becomes a game under
        // the seek's source: Blitz is kept off the board.
        let mut list = ChallengeList::default();
        let stream = |list: &mut ChallengeList, json: serde_json::Value| {
            let home = games.list.lock().unwrap();
            let (offer, decision) = super::stream_rematch_offer(serde_json::from_value(json).unwrap(), list, &home);
            drop(home);
            list.offer_rematch(offer, decision, crate::boot_clock::now()).unwrap()
        };
        for (id, rematch_of, limit, increment, supported) in [
            ("blitz001", "seek1", 180, 2, false),
            // 5+3 is still Blitz in lila's estimate: 300 + 40 * 3 is 420, under 480.
            ("blitz002", "seek2", 300, 3, false),
            ("rapid001", "seek3", 600, 0, true),
            ("friend01", "friend1", 180, 2, true),
            ("unknown1", "elsewhere", 180, 2, true),
        ] {
            let shown = stream(&mut list, challenge(id, rematch_of, limit, increment));
            let row = shown.iter().find(|c| c.id == id).unwrap();
            assert_eq!(row.board_supported, Some(supported), "{id}: {row:?}");
            if !supported {
                assert_eq!(row.board_unavailable_reason.as_deref(), Some(super::SEEK_REMATCH_TOO_FAST), "{id}");
            }
        }
        assert!(matches!(list.support.get("blitz001"), Some(super::BoardSupport::Unavailable(_))));
        assert!(matches!(list.decline_reason("blitz001"), Some(super::DeclineReason::TooFast)));
        assert!(list.decline_reason("rapid001").is_none());

        // A list read shows stored challenges, joined as Friend games, which
        // play at Blitz: the stream's limit gives way to the listed row, and
        // the stream's copy of a listed offer is not limited again.
        let rows = serde_json::json!([challenge("blitz001", "seek1", 180, 2)]);
        let reply = challenge_list_reply(listing(rows).map_err(anyhow::Error::from), &mut list, &games);
        let BackendMessage::PendingChallenges { challenges, .. } = reply else { panic!("{reply:?}") };
        let listed = support(&challenges);
        assert!(listed.contains(&("blitz001".into(), Some(true), None)), "{listed:?}");
        assert!(matches!(list.support.get("blitz001"), Some(super::BoardSupport::Playable)));
        assert!(list.decline_reason("blitz001").is_none());
        let again = stream(&mut list, challenge("blitz001", "seek1", 180, 2));
        let row = again.iter().find(|c| c.id == "blitz001").unwrap();
        assert_eq!(row.board_supported, Some(true), "{row:?}");
    }

    // Only a stream-only Blitz rematch of a game this sign-in never saw is
    // read before accepting: not one seen finished or paired, not a listed
    // (stored) offer, and not a Rapid one, which plays whatever the source.
    #[test]
    fn only_an_unseen_games_blitz_rematch_is_read_before_accepting() {
        let games = AccountGames::default();
        let mut list = ChallengeList::default();
        let offer = |id: &str, rematch_of: &str, limit: u32| challenge_info(serde_json::from_value(serde_json::json!({
            "id": id, "challenger": {"id": "opp", "name": "Opp"}, "rematchOf": rematch_of,
            "variant": {"key": "standard", "name": "Standard"},
            "timeControl": {"type": "clock", "limit": limit, "increment": 2},
        })).unwrap());
        for (id, rematch_of, limit) in [("unseen01", "old00001", 180), ("finish01", "done0001", 180),
            ("seek0001", "pool0001", 180), ("rapid001", "old00002", 600), ("stored01", "old00003", 180)] {
            let (info, support) = offer(id, rematch_of, limit);
            list.offer_rematch(info, support, crate::boot_clock::now());
        }
        list.listed_offers.insert("stored01".into());
        {
            let mut home = games.list.lock().unwrap();
            home.finish("done0001", None, false);
            home.note_source("pool0001", Some("pool"));
        }
        let home = games.list.lock().unwrap();
        let unseen = |id: &str| super::unseen_rematch_source(&list, &home, id);
        assert_eq!(unseen("unseen01").as_deref(), Some("old00001"));
        for id in ["finish01", "seek0001", "rapid001", "stored01", "missing1"] {
            assert_eq!(unseen(id), None, "{id}");
        }
    }

    #[test]
    fn a_rematch_offer_stays_listed_through_reads_until_answered() {
        let mut list = ChallengeList::default();
        let games = AccountGames::default();
        let offer = || challenge_info(serde_json::from_value(serde_json::json!({
            "id": "next1234", "challenger": {"id": "opp", "name": "Opp"}, "rematchOf": "g1", "rated": false,
            "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
            "timeControl": {"type": "clock", "limit": 600, "increment": 0},
        })).unwrap());
        let read = || listing(serde_json::json!([
            {"id": "invite01", "challenger": {"id": "visitor", "name": "Visitor"}},
        ])).map_err(anyhow::Error::from);
        let ids = |reply: BackendMessage| match reply {
            BackendMessage::PendingChallenges { challenges, .. } => challenges.into_iter().map(|c| c.id).collect::<Vec<_>>(),
            other => panic!("{other:?}"),
        };

        let now = std::time::Instant::now();
        // Before any read, the offer alone is listed.
        let (info, support) = offer();
        assert_eq!(info.rematch_of.as_deref(), Some("g1"));
        let listed = list.offer_rematch(info, support, now).unwrap();
        assert_eq!(listed.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), ["next1234"]);
        assert!(list.support.contains_key("next1234"), "accepting it needs no details lookup");
        // A read cannot see it, yet keeps it, once, after the invitations.
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01", "next1234"]);
        let (info, support) = offer();
        assert_eq!(list.offer_rematch(info, support, now).map(|listed| listed.len()), Some(2));
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01", "next1234"]);
        assert!(list.support.contains_key("next1234"));
        // Withdrawn: gone from this list and the next read's.
        assert_eq!(list.observe_resolution("next1234").map(|listed| listed.len()), Some(1));
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);
        assert!(!list.support.contains_key("next1234"));
        // Offered again, then answered from the tablet.
        let (info, support) = offer();
        assert!(list.offer_rematch(info, support, now).is_some());
        assert!(list.resolve("next1234"));
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);
        // Once its game has started, a late offer is not listed.
        let (info, support) = offer();
        assert!(list.offer_rematch(info, support, now).is_some());
        assert!(list.observe_start("next1234").1.is_some());
        let (info, support) = offer();
        assert_eq!(list.offer_rematch(info, support, now), None);
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);

        let fresh = |id: &str| {
            let (mut info, support) = offer();
            info.id = id.to_owned();
            (info, support)
        };
        // A withdrawn offer's challengeCanceled takes it off for good.
        let (info, support) = fresh("withdraw");
        assert!(list.offer_rematch(info, support, now).is_some());
        assert_eq!(list.observe_resolution("withdraw").map(|listed| listed.len()), Some(1));
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);
        // When that cancel is missed, the next offer for the same game,
        // under a new id, replaces it.
        let (info, support) = fresh("first001");
        assert!(list.offer_rematch(info, support, now).is_some());
        let (info, support) = fresh("second01");
        let listed = list.offer_rematch(info, support, now).unwrap();
        assert_eq!(listed.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), ["invite01", "second01"]);
        assert!(!list.support.contains_key("first001"));
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01", "second01"]);
        // Nor when it expires: an hour on, a read no longer keeps it.
        list.expire_rematch_offers(now + super::REMATCH_OFFER_LIFETIME - std::time::Duration::from_secs(1));
        assert_eq!(list.rematch_offers.len(), 1);
        list.expire_rematch_offers(now + super::REMATCH_OFFER_LIFETIME);
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);

        // With no list to read (no challenge:read), the next offer an hour on
        // leaves out the one Lichess has forgotten; one a read did show stays
        // until a read leaves it out.
        let mut unread = ChallengeList::default();
        let (info, support) = fresh("stale001");
        unread.offer_rematch(info, support, now);
        let (mut info, support) = fresh("later001");
        info.rematch_of = Some("g2".into());
        let listed = unread.offer_rematch(info, support, now + super::REMATCH_OFFER_LIFETIME).unwrap();
        assert_eq!(listed.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), ["later001"]);
        let shown = || listing(serde_json::json!([
            {"id": "shown001", "challenger": {"id": "opp", "name": "Opp"}, "rematchOf": "g3"},
        ])).map_err(anyhow::Error::from);
        let mut read_once = ChallengeList::default();
        let (mut info, support) = fresh("shown001");
        info.rematch_of = Some("g3".into());
        read_once.offer_rematch(info, support, now);
        assert_eq!(ids(challenge_list_reply(shown(), &mut read_once, &games)), ["shown001"]);
        let (info, support) = fresh("later002");
        let listed = read_once.offer_rematch(info, support, now + super::REMATCH_OFFER_LIFETIME).unwrap();
        assert_eq!(listed.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), ["shown001", "later002"]);

        // A stored challenge naming a game (Lichess mobile's rematch) is in
        // the list Lichess reads back; once a read has shown it, a later
        // read without it ends it, as Lichess drops one with no event when a
        // newer challenge from the same player replaces it.
        let (info, support) = fresh("stored01");
        assert!(list.offer_rematch(info, support, now).is_some());
        let read_with_stored = || listing(serde_json::json!([
            {"id": "invite01", "challenger": {"id": "visitor", "name": "Visitor"}},
            {"id": "stored01", "challenger": {"id": "opp", "name": "Opp"}, "rematchOf": "g1"},
        ])).map_err(anyhow::Error::from);
        assert_eq!(ids(challenge_list_reply(read_with_stored(), &mut list, &games)), ["invite01", "stored01"]);
        assert_eq!(ids(challenge_list_reply(read(), &mut list, &games)), ["invite01"]);
        assert!(list.rematch_offers.is_empty() && list.listed_offers.is_empty());
    }

    #[test]
    fn unseen_resolutions_only_survive_during_a_read_that_can_replay_them() {
        let mut list = ChallengeList::default();
        assert_eq!(list.observe_resolution("outgoing"), None);
        assert!(list.resolved.is_empty());
        list.read_resolutions = Some(Default::default());
        assert_eq!(list.observe_resolution("unknown1"), None);
        list.finish_read(false);
        assert!(list.resolved.is_empty());
        list.read_resolutions = Some(Default::default());
        assert_eq!(list.observe_resolution("invite01"), None);
        list.finish_read(true);
        let stale = listing(serde_json::json!([
            {"id": "invite01", "challenger": {"id": "visitor", "name": "Visitor"}},
            {"id": "another1", "challenger": {"id": "other", "name": "Other"}}
        ])).map_err(anyhow::Error::from);
        assert!(matches!(challenge_list_reply(stale, &mut list, &AccountGames::default()),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.len() == 1 && challenges[0].id == "another1"));
        assert_eq!(list.observe_resolution("another1"), Some(Vec::new()));
        assert_eq!(list.observe_resolution("another1"), None);
    }

    #[test]
    fn a_started_game_leaves_the_snapshot_and_stays_out_of_late_replies() {
        let mut list = ChallengeList::default();
        let games = AccountGames::default();
        let response = || listing(serde_json::json!([
            {"id": "invite01", "challenger": {"id": "visitor", "name": "Visitor"},
             "speed": "rapid", "variant": {"key": "standard", "name": "Standard"}},
            {"id": "another1", "challenger": {"id": "other", "name": "Other"},
             "speed": "rapid", "variant": {"key": "standard", "name": "Standard"}}
        ])).map_err(anyhow::Error::from);

        assert!(matches!(challenge_list_reply(response(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.len() == 2));
        assert!(list.support.contains_key("invite01"));
        let (first, updated) = list.observe_start("invite01");
        assert!(first);
        let updated = updated.unwrap();
        assert_eq!(updated.len(), 1);
        assert_eq!(updated[0].id, "another1");
        assert!(!list.support.contains_key("invite01"));
        assert_eq!(list.observe_start("invite01"), (false, None));

        assert!(matches!(challenge_list_reply(response(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges == updated));
        let late = || listing(serde_json::json!([
            {"id": "newgame1", "challenger": {"id": "visitor", "name": "Visitor"}}
        ])).map_err(anyhow::Error::from);
        assert_eq!(list.observe_start("newgame1"), (true, None));
        assert!(matches!(challenge_list_reply(late(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.is_empty()));
        games.list.lock().unwrap().finish("newgame1", None, false);
        list.announced_games.remove("newgame1");
        assert!(matches!(challenge_list_reply(late(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.is_empty()));
    }

    #[test]
    fn an_invitation_lichess_no_longer_has_stays_out_of_an_older_read() {
        let mut list = ChallengeList::default();
        let games = AccountGames::default();
        let response = || listing(serde_json::json!([
            {"id": "expired1", "challenger": {"id": "visitor", "name": "Visitor"}},
            {"id": "another1", "challenger": {"id": "other", "name": "Other"}}
        ])).map_err(anyhow::Error::from);
        assert!(matches!(challenge_list_reply(response(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.len() == 2));
        assert!(list.resolve("expired1"), "a listed invitation is taken off");
        assert!(!list.resolve("expired1"), "and is not listed twice");
        // A read that started before the refusal still lists it.
        assert!(matches!(challenge_list_reply(response(), &mut list, &games),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.len() == 1 && challenges[0].id == "another1"));
        assert!(list.resolved.contains("expired1"));
        // Once Lichess's list leaves it out, nothing more is kept.
        let fresh = listing(serde_json::json!([
            {"id": "another1", "challenger": {"id": "other", "name": "Other"}}
        ])).map_err(anyhow::Error::from);
        assert!(matches!(challenge_list_reply(fresh, &mut list, &games), BackendMessage::PendingChallenges { .. }));
        assert!(list.resolved.is_empty());
    }

    #[test]
    fn challenge_rules_are_kept_for_the_newest_challenges() {
        let games = AccountGames::default();
        let no_abort = crate::game::session::ChallengeRules { no_abort: true, ..Default::default() };
        for index in 0..=super::KEPT_CHALLENGE_RULES {
            games.record_challenge_rules(&format!("c{index}"), no_abort);
        }
        assert_eq!(games.challenge_rules("c0"), Default::default(), "the oldest goes");
        assert_eq!(games.challenge_rules("c1"), no_abort);
        // A row read again without rules forgets them.
        games.record_challenge_rules("c1", Default::default());
        assert_eq!(games.challenge_rules("c1"), Default::default());
        assert_eq!(games.challenge_rules(&format!("c{}", super::KEPT_CHALLENGE_RULES)), no_abort);
    }

    #[test]
    fn a_games_rules_are_read_once_for_the_newest_games() {
        let games = AccountGames::default();
        assert!(games.claim_rules_read("g0"));
        assert!(!games.claim_rules_read("g0"), "a reconnect does not read again");
        for index in 1..=super::KEPT_CHALLENGE_RULES {
            assert!(games.claim_rules_read(&format!("g{index}")));
        }
        assert!(games.claim_rules_read("g0"), "the oldest is forgotten");
        assert!(!games.claim_rules_read(&format!("g{}", super::KEPT_CHALLENGE_RULES)));
    }

    #[test]
    fn a_decline_names_why_the_board_cannot_take_the_invitation() {
        use crate::lichess::client::DeclineReason;
        let mut list = ChallengeList::default();
        assert_eq!(list.decline_reason("anything"), None, "no list, no reason");
        let response = listing(serde_json::json!([
            {"id": "bullet01", "challenger": {"id": "a", "name": "A"}, "speed": "bullet",
             "variant": {"key": "standard", "name": "Standard"}, "timeControl": {"type": "clock", "limit": 60, "increment": 0}},
            {"id": "atomic01", "challenger": {"id": "b", "name": "B"}, "speed": "rapid",
             "variant": {"key": "atomic", "name": "Atomic"}, "timeControl": {"type": "clock", "limit": 600, "increment": 0}},
            {"id": "fastatom", "challenger": {"id": "c", "name": "C"}, "speed": "bullet",
             "variant": {"key": "atomic", "name": "Atomic"}, "timeControl": {"type": "clock", "limit": 60, "increment": 0}},
            {"id": "rapid001", "challenger": {"id": "d", "name": "D"}, "speed": "rapid",
             "variant": {"key": "standard", "name": "Standard"}, "timeControl": {"type": "clock", "limit": 600, "increment": 0}},
            {"id": "unknown1", "challenger": {"id": "e", "name": "E"}},
            {"id": "nokings1", "challenger": {"id": "f", "name": "F"}, "speed": "rapid",
             "variant": {"key": "fromPosition", "name": "From Position"}, "initialFen": "8/8/8/8/8/8/8/8 w - - 0 1",
             "timeControl": {"type": "clock", "limit": 600, "increment": 0}}
        ])).map_err(anyhow::Error::from);
        assert!(matches!(challenge_list_reply(response, &mut list, &AccountGames::default()),
            BackendMessage::PendingChallenges { challenges, .. } if challenges.len() == 6
                && challenges[5].board_unavailable_reason.as_deref() == Some(super::UNPLAYABLE_START)));
        for (id, reason) in [
            ("bullet01", Some(DeclineReason::TooFast)), ("atomic01", Some(DeclineReason::Variant)),
            ("fastatom", Some(DeclineReason::Variant)), ("rapid001", None), ("unknown1", None), ("missing1", None),
            ("nokings1", Some(DeclineReason::Variant)),
        ] {
            assert_eq!(list.decline_reason(id), reason, "{id}");
        }
    }
}

#[cfg(test)]
mod challenge_decline_tests {
    use super::{challenge_connection_lost_message, declined_message, read_challenge_lines, ChallengeDeclines, ChallengeResolution};
    use std::sync::Arc;
    use std::time::Duration;

    #[test]
    fn decline_reasons_are_tidied_kept_briefly_and_taken_once() {
        let declines = ChallengeDeclines::default();
        declines.record("blank001", "  \n ");
        assert_eq!(declines.take("blank001"), None);
        declines.record("spaced01", "  Not\nnow,\tthanks. ");
        assert_eq!(declines.take("spaced01").as_deref(), Some("Not now, thanks."));
        assert_eq!(declines.take("spaced01"), None, "taken once");
        declines.record("long0001", &"é".repeat(500));
        assert_eq!(declines.take("long0001").map(|reason| reason.chars().count()), Some(200));
        for index in 0..10 {
            declines.record(&format!("chal{index:04}"), "Later.");
        }
        assert_eq!(declines.take("chal0001"), None, "only the latest few are kept");
        assert_eq!(declines.take("chal0009").as_deref(), Some("Later."));
        declines.record("again001", "First.");
        declines.record("again001", "Second.");
        assert_eq!(declines.take("again001").as_deref(), Some("Second."));
        assert_eq!(declines.take("again001"), None, "a repeated decline is kept once");
    }

    #[tokio::test(start_paused = true)]
    async fn a_decline_waits_briefly_for_its_reason_from_either_side() {
        let declines = Arc::new(ChallengeDeclines::default());
        declines.record("early001", "Too fast.");
        assert_eq!(declines.wait_for("early001", Duration::from_secs(1)).await.as_deref(), Some("Too fast."));

        let later = tokio::spawn({
            let declines = declines.clone();
            async move {
                tokio::time::sleep(Duration::from_millis(400)).await;
                declines.record("other001", "Not this one.");
                tokio::time::sleep(Duration::from_millis(100)).await;
                declines.record("late0001", "Later, please.");
            }
        });
        let started = tokio::time::Instant::now();
        assert_eq!(declines.wait_for("late0001", Duration::from_secs(1)).await.as_deref(), Some("Later, please."));
        assert_eq!(started.elapsed(), Duration::from_millis(500));
        later.await.unwrap();

        let started = tokio::time::Instant::now();
        assert_eq!(declines.wait_for("never001", Duration::from_secs(1)).await, None);
        assert_eq!(started.elapsed(), Duration::from_secs(1), "the wait is bounded");
        assert_eq!(declined_message("Friend", None), "Friend declined the challenge.");
        assert_eq!(declined_message("Friend", Some("Later, please.".into())), "Declined: \u{201c}Later, please.\u{201d}");
        assert!(challenge_connection_lost_message(true, true).contains("Home lists it"));
        assert!(!challenge_connection_lost_message(true, false).contains("Home"), "no list to point at");
        assert!(challenge_connection_lost_message(false, true).starts_with("Lost the challenge connection."));
        assert_eq!(challenge_connection_lost_message(false, false), challenge_connection_lost_message(false, true));
        // New game shows it as a three-line error: about 100 characters fit
        // in its narrowest column (715 px, the Paper Pro Move in landscape).
        for (correspondence, listed) in [(false, true), (true, true), (true, false)] {
            assert!(challenge_connection_lost_message(correspondence, listed).chars().count() <= 100, "{correspondence} {listed}");
        }
    }

    #[tokio::test(start_paused = true)]
    async fn a_sent_challenge_waits_out_lichess_keep_alive_gaps() {
        use futures_util::StreamExt;
        let timed = |lines: Vec<(u64, &'static str)>| -> super::LineStream {
            Box::pin(futures_util::stream::iter(lines).then(|(after, line)| async move {
                tokio::time::sleep(Duration::from_secs(after)).await;
                line.to_owned()
            }))
        };
        // Lichess's blank keep-alive at 50 s, then the friend's answer.
        let answered = timed(vec![(0, r#"{"id":"c1","status":"created"}"#), (50, ""), (5, r#"{"done":"accepted"}"#)]);
        let mut answered = answered;
        assert!(matches!(read_challenge_lines(&mut answered, crate::boot_clock::now()).await, Some(ChallengeResolution::Accepted)));
        // Longer silence than Lichess ever keeps is a lost connection.
        let start = tokio::time::Instant::now();
        let mut silent: super::LineStream = Box::pin(futures_util::stream::pending());
        assert!(read_challenge_lines(&mut silent, crate::boot_clock::now()).await.is_none());
        assert_eq!(start.elapsed(), Duration::from_secs(75));
    }
}

fn set_challenge_retry_pending(
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    list: &mut ChallengeList,
    pending: bool,
) {
    if list.retry_pending != pending {
        list.retry_pending = pending;
        send_locked(replier, write_lock, &BackendMessage::ChallengeRetryPending { pending });
    }
}

fn send_cached_challenges(
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    list: &ChallengeList,
) {
    // A screen copy misses reloads. A failure alone hides rows on a fresh Home.
    if let Some(challenges) = &list.snapshot {
        send_locked(replier, write_lock, &list.pending_message(challenges.clone(), true));
    }
}

fn send_challenge_list_failure(
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    list: &ChallengeList,
    failure: &BackendMessage,
) {
    send_cached_challenges(replier, write_lock, list);
    send_locked(replier, write_lock, failure);
}

fn challenge_list_wait(remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
    let message = match reason {
        ReadWaitReason::RateLimited => "Lichess is limiting challenge updates. The list will refresh shortly.",
        ReadWaitReason::Unavailable => "Lichess challenge updates are temporarily unavailable. The list will refresh automatically.",
    };
    BackendMessage::ChallengesLoadFailed {
        message: message.into(),
        retryable: None,
        retry_after_ms: Some(retry_wait_ms(remaining)),
    }
}

enum GameExportFailure {
    CoolingDown { remaining: Duration, reason: ReadWaitReason },
    Request(anyhow::Error),
}

impl ReadWaitReason {
    fn explicit_unavailability(self) -> Option<Self> {
        matches!(self, Self::Unavailable).then_some(self)
    }

    fn explicit_rate_limit(self) -> Option<Self> {
        matches!(self, Self::RateLimited).then_some(self)
    }

    fn export_message(self) -> &'static str {
        match self {
            Self::RateLimited => GAME_EXPORT_RATE_LIMIT_MESSAGE,
            Self::Unavailable => GAME_EXPORT_UNAVAILABLE_MESSAGE,
        }
    }

    fn history_message(self) -> &'static str {
        match self {
            Self::RateLimited => HISTORY_RATE_LIMIT_MESSAGE,
            Self::Unavailable => HISTORY_UNAVAILABLE_MESSAGE,
        }
    }

    fn opening_message(self) -> &'static str {
        match self {
            Self::RateLimited => OPENING_RATE_LIMIT_MESSAGE,
            Self::Unavailable => "Lichess opening statistics are temporarily unavailable.",
        }
    }

    fn cloud_message(self) -> &'static str {
        match self {
            Self::RateLimited => CLOUD_RATE_LIMIT_MESSAGE,
            Self::Unavailable => "Lichess cloud evaluations are temporarily unavailable.",
        }
    }

    // ACCOUNT_SIGN_IN_WAIT names a wait that holds only one account.
    fn sign_in_message(self) -> &'static str {
        match self {
            Self::RateLimited => "Lichess limited sign-in requests.",
            Self::Unavailable => "Lichess sign-in is temporarily unavailable.",
        }
    }

    fn home_games_message(self) -> &'static str {
        match self {
            Self::RateLimited => "Lichess is limiting game-list requests. Trying again shortly.",
            Self::Unavailable => "Lichess game-list updates are temporarily unavailable. Retrying automatically.",
        }
    }

    fn home_ratings_message(self) -> &'static str {
        match self {
            Self::RateLimited => "Lichess is limiting rating requests. Trying again shortly.",
            Self::Unavailable => "Lichess ratings are temporarily unavailable. Retrying automatically.",
        }
    }
}

// A shared gate would block unrelated reads, and duplicated wait calculations
// could disagree on the same hint.
#[derive(Clone, Copy)]
struct RetryWait {
    // An absolute Instant can overflow on a large hint. A SystemTime
    // deadline can end the wait early after a clock correction.
    started: tokio::time::Instant,
    // Lichess's windows run on its own clock while the tablet sleeps, and
    // tokio's Instant stands still then: the boot clock counts the sleep.
    started_by_boot_clock: Instant,
    duration: Duration,
    reason: ReadWaitReason,
}

impl RetryWait {
    fn rate_limited(error: &anyhow::Error) -> Self {
        let hint = http_retry_after(error, reqwest::StatusCode::TOO_MANY_REQUESTS).unwrap_or_default();
        Self::new(hint.max(LICHESS_RATE_LIMIT_DELAY), ReadWaitReason::RateLimited)
    }

    fn after_error(error: &anyhow::Error) -> Option<Self> {
        if is_rate_limited(error) {
            return Some(Self::rate_limited(error));
        }
        let duration = http_retry_after(error, reqwest::StatusCode::SERVICE_UNAVAILABLE).filter(|delay| !delay.is_zero())?;
        Some(Self::new(duration, ReadWaitReason::Unavailable))
    }

    fn new(duration: Duration, reason: ReadWaitReason) -> Self {
        Self {
            started: tokio::time::Instant::now(),
            started_by_boot_clock: crate::boot_clock::now(),
            duration,
            reason,
        }
    }

    fn remaining_duration(&self) -> Option<Duration> {
        self.remaining_duration_at(crate::boot_clock::now())
    }

    /// What is left as of `now`, a boot-clock reading.
    fn remaining_duration_at(&self, now: Instant) -> Option<Duration> {
        let awake = self.started.elapsed();
        let by_boot_clock = now.saturating_duration_since(self.started_by_boot_clock);
        // The boot clock counts only a real sleep: its readings can run a
        // hundredth ahead of the monotonic clock's, and a wait read to the
        // millisecond would come out short.
        let elapsed = if by_boot_clock >= awake + SLEEP_NOTICED { by_boot_clock } else { awake };
        let remaining = self.duration.checked_sub(elapsed)?;
        (!remaining.is_zero()).then_some(remaining)
    }

    fn remaining(&self) -> Option<(Duration, ReadWaitReason)> {
        self.remaining_duration().map(|remaining| (remaining, self.reason))
    }
}

#[cfg(test)]
mod stream_delivery_tests {
    use super::{Duration, Instant, StreamDelivery, STREAM_IDLE_TIMEOUT};

    #[test]
    fn a_stream_the_tablet_slept_on_counts_as_one_that_lasted() {
        // A sleep before the first line counts too.
        let mut delivery = StreamDelivery::connected();
        assert_eq!(delivery.received_for(), Duration::ZERO, "nothing delivered");
        let (at, by_boot_clock) = delivery.last_line.unwrap();
        delivery.last_line = Some((at, by_boot_clock.checked_sub(Duration::from_secs(60)).unwrap()));
        assert_eq!(delivery.received_for(), STREAM_IDLE_TIMEOUT);
        let mut delivery = StreamDelivery::default();
        assert_eq!(delivery.received_for(), Duration::ZERO, "no connection");
        let connected_at = Instant::now().checked_sub(Duration::from_secs(14)).unwrap();
        delivery.line(connected_at);
        let awake = delivery.received_for();
        assert!(awake >= Duration::from_secs(14) && awake < STREAM_IDLE_TIMEOUT, "{awake:?}");
        // The tablet slept a minute after that line.
        let (at, by_boot_clock) = delivery.last_line.unwrap();
        delivery.last_line = Some((at, by_boot_clock.checked_sub(Duration::from_secs(60)).unwrap()));
        assert_eq!(delivery.received_for(), STREAM_IDLE_TIMEOUT);
    }
}

#[cfg(all(test, feature = "transport"))]
mod seek_hang_up_tests {
    use super::{Duration, SeekHangUps, SEEK_CLOSE_LAG};

    #[test]
    fn only_the_same_account_s_recent_hang_up_is_still_closing() {
        let hang_ups = SeekHangUps::default();
        assert!(!hang_ups.closing_for(Some("me")), "nothing hung up");
        *hang_ups.0.lock().unwrap() = Some(("me".into(), crate::boot_clock::now()));
        assert!(hang_ups.closing_for(Some("me")));
        assert!(!hang_ups.closing_for(Some("other")), "another account's seek is its own");
        assert!(!hang_ups.closing_for(None));
        let long_ago = crate::boot_clock::now().checked_sub(SEEK_CLOSE_LAG + Duration::from_secs(1)).unwrap();
        *hang_ups.0.lock().unwrap() = Some(("me".into(), long_ago));
        assert!(!hang_ups.closing_for(Some("me")), "lila has seen the hang-up by now");
    }
}

#[cfg(test)]
mod retry_wait_sleep_tests {
    use super::{ReadWaitReason, RetryWait, LICHESS_RATE_LIMIT_DELAY};
    use std::time::Duration;

    // A night asleep: tokio's clock stood still, Lichess's window ran out.
    #[test]
    fn a_wait_the_tablet_slept_through_is_over() {
        let mut wait = RetryWait::new(LICHESS_RATE_LIMIT_DELAY, ReadWaitReason::RateLimited);
        assert!(wait.remaining().is_some_and(|(left, _)| left > Duration::from_secs(59)));
        wait.started_by_boot_clock -= Duration::from_secs(55);
        let (left, _) = wait.remaining().unwrap();
        assert!(left <= Duration::from_secs(5) && left > Duration::from_secs(4), "{left:?}");
        wait.started_by_boot_clock -= Duration::from_secs(60 * 60);
        assert!(wait.remaining().is_none());
    }

    // The wait to the end of a rate limit ends at a wake past it, and one
    // short of it leaves the rest to run awake.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_cooldown_wait_ends_at_a_wake_past_it() {
        let cooldown = super::HeaderRetryCooldown::default();
        cooldown.set(RetryWait::new(LICHESS_RATE_LIMIT_DELAY, ReadWaitReason::RateLimited));
        let sleeps = async {
            tokio::task::yield_now().await;
            crate::boot_clock::simulate_sleep(Duration::from_secs(30));
            tokio::time::sleep(Duration::from_millis(200)).await;
            assert!(cooldown.remaining().is_some_and(|left| left <= Duration::from_secs(30)));
            crate::boot_clock::simulate_sleep(Duration::from_secs(31));
            std::future::pending::<()>().await;
        };
        let waited = tokio::time::timeout(Duration::from_secs(5), async {
            tokio::select! {
                biased;
                waited = cooldown.wait_until_ready() => waited,
                () = sleeps => unreachable!(),
            }
        });
        assert_eq!(waited.await, Ok(true));
        assert!(cooldown.remaining().is_none());
    }
}

#[derive(Clone, Default)]
struct HeaderRetryCooldown(Arc<std::sync::Mutex<Option<RetryWait>>>);

impl HeaderRetryCooldown {
    /// Starts the wait the error asks for; the wait then in force, which is
    /// a longer one already running if there is one.
    fn start_wait(&self, error: &anyhow::Error) -> Option<(Duration, ReadWaitReason)> {
        let wait = RetryWait::after_error(error)?;
        Some(self.set(wait))
    }

    /// A shorter wait never cuts a longer one short: two answers in flight,
    /// a 429 then a 503 with a brief Retry-After, keep the 429's.
    fn set(&self, wait: RetryWait) -> (Duration, ReadWaitReason) {
        let mut slot = self.0.lock().expect("retry wait lock poisoned");
        if let Some(running) = slot.as_ref().and_then(RetryWait::remaining).filter(|(left, _)| *left > wait.duration) {
            return running;
        }
        *slot = Some(wait);
        (wait.duration, wait.reason)
    }

    fn remaining(&self) -> Option<Duration> {
        self.remaining_with_reason().map(|(delay, _)| delay)
    }

    fn remaining_with_reason(&self) -> Option<(Duration, ReadWaitReason)> {
        self.0.lock().expect("retry wait lock poisoned")
            .as_ref().and_then(RetryWait::remaining)
    }

    async fn wait_until_ready(&self) -> bool {
        let mut waited = false;
        loop {
            // The time left and its deadline from one reading, so a sleep
            // after it counts toward the wait wherever it falls.
            let now = crate::boot_clock::now();
            let remaining = self.0.lock().expect("retry wait lock poisoned")
                .as_ref().and_then(|wait| wait.remaining_duration_at(now));
            let Some(remaining) = remaining else { break };
            // Adding the full hint to an Instant can overflow. A short
            // polling interval would repeatedly wake the tablet. The wake
            // timer counts the tablet's sleep, as the wait itself does.
            crate::wake_timer::sleep_until(now + remaining.min(Duration::from_secs(24 * 60 * 60))).await;
            waited = true;
        }
        waited
    }
}

async fn wait_for_challenge_refresh(
    cooldown: &HeaderRetryCooldown, refreshes: &mut mpsc::Receiver<()>, retry_queued: bool,
) -> bool {
    if !retry_queued && refreshes.recv().await.is_none() {
        return false;
    }
    if cooldown.wait_until_ready().await || retry_queued {
        // The fresh snapshot also covers the event queued during the wait.
        let _ = refreshes.try_recv();
    }
    true
}

async fn request_game_export<T>(
    retry_after: &Mutex<Option<RetryWait>>, request: impl Future<Output = anyhow::Result<T>>,
) -> Result<T, GameExportFailure> {
    let mut deadline = retry_after.lock().await;
    if let Some((remaining, reason)) = deadline.as_ref().and_then(RetryWait::remaining) {
        return Err(GameExportFailure::CoolingDown { remaining, reason });
    }
    let error = match request.await {
        Ok(result) => return Ok(result),
        Err(error) => error,
    };
    let Some(cooldown) = RetryWait::after_error(&error) else {
        return Err(GameExportFailure::Request(error));
    };
    let failure = GameExportFailure::CoolingDown { remaining: cooldown.duration, reason: cooldown.reason };
    *deadline = Some(cooldown);
    Err(failure)
}

fn retry_wait_ms(remaining: Duration) -> u64 {
    remaining.as_nanos().div_ceil(1_000_000).clamp(1, (1u128 << 53) - 1) as u64
}

fn pgn_export_failure(game_id: &str, request_id: u32, message: &str, delay: Option<Duration>) -> BackendMessage {
    BackendMessage::PgnExportFailed {
        game_id: game_id.to_owned(), request_id, message: message.into(),
        retry_after_ms: delay.map(retry_wait_ms),
    }
}

// Let the account worker classify HTTP failures. Formatting them here loses
// the authentication status, and verifying the profile again adds another read.
async fn export_pgn(
    client: &LichessClient, config_dir: &Path, game_id: &str, request_id: u32,
    retry_after: &Mutex<Option<RetryWait>>,
) -> Result<BackendMessage, GameExportFailure> {
    let Some(valid_id) = PgnGameId::parse(game_id.to_owned()) else {
        return Ok(pgn_export_failure(game_id, request_id, "This game does not have a valid Lichess ID.", None));
    };
    let pgn = request_game_export(retry_after, client.export_pgn(valid_id)).await?;
    Ok(match pgn.save(config_dir) {
        Ok(path) => BackendMessage::PgnExported {
            game_id: game_id.to_owned(), request_id, path: path.to_string_lossy().into_owned(),
        },
        Err(error) => {
            log::warn!("could not save game PGN: {error}");
            pgn_export_failure(game_id, request_id, "Could not save the PGN file.", None)
        }
    })
}

async fn fetch_opening_explorer(
    client: &LichessClient,
    request: OpeningExplorerRequest,
    chess960: bool,
    cooldown: &HeaderRetryCooldown,
) -> BackendMessage {
    let OpeningExplorerRequest { request_id, review_id, database, fen, root_fen, played_san } = request;
    let failed = |message: &str, delay: Option<Duration>| BackendMessage::OpeningExplorerFailed {
        review_id, request_id, database, fen: fen.clone(), message: message.into(),
        retry_after_ms: delay.map(retry_wait_ms),
    };
    // Masters holds no Chess960 games (lila explorerConfig offers it for
    // Standard only), so a 960 position would find none there.
    if chess960 && database == OpeningDatabase::Masters {
        return failed(MASTERS_HAS_NO_CHESS960, None);
    }
    if let Some((remaining, reason)) = cooldown.remaining_with_reason() {
        return failed(reason.opening_message(), Some(remaining));
    }
    let position = match OpeningExplorerPosition::from_replay(&root_fen, &played_san, &fen, chess960) {
        Ok(position) => position,
        Err(error) => {
            log::warn!("could not reconstruct opening explorer position: {error}");
            return failed("Could not reconstruct this position.", None);
        }
    };
    match client.get_opening_explorer(database, &position.root_fen, &position.play, chess960).await {
        Ok(data) => match position.normalize_moves(data) {
            Ok(data) => BackendMessage::OpeningExplorer { review_id, request_id, database, fen, data },
            Err(error) => {
                log::warn!("could not use opening explorer statistics: {error}");
                failed("Lichess returned inconsistent opening statistics. Try again.", None)
            }
        },
        Err(error) if is_auth_rejection(&error) => {
            failed("Lichess denied access to this opening database.", None)
        }
        Err(error) => {
            if let Some((remaining, reason)) = cooldown.start_wait(&error) {
                return failed(reason.opening_message(), Some(remaining));
            }
            log::warn!("could not load opening explorer statistics: {error}");
            failed("Could not load opening statistics.", None)
        }
    }
}

fn history_wait_reply(request_id: Option<u32>, remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
    history_failure(request_id, reason.history_message().into(), Some(retry_wait_ms(remaining)))
}

fn history_failure(request_id: Option<u32>, message: String, retry_after_ms: Option<u64>) -> BackendMessage {
    match request_id {
        Some(request_id) => BackendMessage::GameHistoryFailed {
            request_id, message, retry_after_ms,
        },
        None => BackendMessage::ErrorMsg { message },
    }
}

/// The account's games a Home read records, and the board that may show
/// one of them.
struct HomeGamesTarget {
    games: Arc<AccountGames>,
    board_session: Arc<Mutex<Option<GameSession>>>,
}

async fn refresh_home_games(
    client: LichessClient,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    cooldown: HeaderRetryCooldown,
    target: HomeGamesTarget,
    credential_rejected: Arc<AtomicBool>,
    request_id: Option<u32>,
) {
    let HomeGamesTarget { games: game_list, board_session } = target;
    let send_wait = |remaining, reason: ReadWaitReason| {
        let list = game_list.list.lock().expect("home game list lock poisoned");
        send_locked(&replier, &write_lock, &BackendMessage::HomeLoadFailed {
            request_id,
            message: reason.home_games_message().into(),
            wifi_connected: None,
            lichess_answered: false,
            retry_after_ms: Some(retry_wait_ms(remaining)),
            cached_games: list.replay(crate::boot_clock::now()),
        });
    };
    if let Some((remaining, reason)) = cooldown.remaining_with_reason() {
        send_wait(remaining, reason);
        return;
    }
    let request_started_at = crate::boot_clock::now();
    match client.get_playing_list().await {
        Ok(PlayingResponse { now_playing: games, nb_my_turn }) => {
            let more_on_lichess = games.len() >= PLAYING_LIST_LIMIT;
            let listed: HashSet<String> = games.iter().map(|game| game.game_id.clone()).collect();
            let listed_my_turn = games.iter().filter(|game| game.is_my_turn).count();
            let received_at = crate::boot_clock::now();
            let wifi_connected = wifi_link_state();
            // What a board open on a listed game has yet to learn: lila keeps
            // only the last 32 announcements of the account stream's connect
            // burst, so the gameStart that would tell it may never come.
            let mut origins = Vec::new();
            {
                let mut list = game_list.list.lock().expect("home game list lock poisoned");
                for game in &games {
                    list.note_source(&game.game_id, game.source.as_deref());
                    let from_seek = matches!(game.source.as_deref(), Some("lobby" | "pool")) &&
                        matches!(game.speed.as_deref(), Some("rapid" | "classical" | "correspondence"));
                    origins.push((game.game_id.clone(), list.paired_event(&game.game_id), from_seek));
                }
            }
            if let Some(session) = board_session.lock().await.as_mut() {
                if let Some((_, paired_event, from_seek)) = origins.iter().find(|(id, ..)| *id == session.game_id) {
                    session.from_seek |= from_seek;
                    if let Some(event) = paired_event.filter(|_| session.paired_event.is_none()) {
                        session.paired_event = Some(event);
                        send_board_update_locked(&replier, &write_lock, session.board_update());
                    }
                }
            }
            let mut list = game_list.list.lock().expect("home game list lock poisoned");
            let games = games.into_iter().map(ongoing_game_summary).collect();
            let ongoing_games = list.record(request_started_at, received_at, games);
            // A game the account stream announced shows beside the list: one
            // on the player's move that the list left out is not unlisted.
            let shown_my_turn = listed_my_turn + ongoing_games.iter()
                .filter(|game| game.is_my_turn && !listed.contains(&game.game_id)).count();
            let unlisted_my_turn = nb_my_turn
                .map(|all| all.saturating_sub(u32::try_from(shown_my_turn).unwrap_or(u32::MAX)))
                .filter(|&unlisted| unlisted > 0);
            send_locked(&replier, &write_lock, &BackendMessage::HomeState {
                request_id, wifi_connected, ongoing_games, more_on_lichess, unlisted_my_turn,
            });
        }
        Err(error) if is_unauthorized(&error) => {
            report_account_rejection(&replier, &credential_rejected);
        }
        Err(error) => {
            if let Some((remaining, reason)) = cooldown.start_wait(&error) {
                send_wait(remaining, reason);
                return;
            }
            log::warn!("couldn't load Home: {error}");
            let wifi_connected = wifi_link_state();
            let list = game_list.list.lock().expect("home game list lock poisoned");
            send_locked(&replier, &write_lock, &BackendMessage::HomeLoadFailed {
                request_id,
                message: home_load_failure_message(&error, wifi_connected),
                wifi_connected,
                lichess_answered: lichess_answered(&error),
                retry_after_ms: None,
                cached_games: list.replay(crate::boot_clock::now()),
            });
        }
    }
}

/// Home's words for a games read that failed without a wait: Lichess's
/// reason when it answered, and connection advice only when it could not
/// be reached.
fn home_load_failure_message(error: &anyhow::Error, wifi_connected: Option<bool>) -> String {
    if lichess_answered(error) {
        return format!("Couldn't load your games. {}", user_facing_reason(error));
    }
    let place = if wifi_connected == Some(false) { "Wi-Fi is disconnected" } else { "Can't reach Lichess" };
    format!("{place}. Check your connection and retry.")
}

// The signed-in account a profile read is for, which a rate limit then holds.
struct ProfileRead {
    profile: Arc<AccountProfile>,
    account_id: Option<String>,
}

async fn refresh_home_ratings(
    client: LichessClient,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    read: ProfileRead,
    cache: Arc<std::sync::Mutex<Vec<RatingSummary>>>,
    credential_rejected: Arc<AtomicBool>,
    request_id: Option<u32>,
) {
    let (ratings, message, retry_after_ms) = match read.profile.read(&client, read.account_id.as_deref()).await {
        Ok(account) => {
            let ratings = ratings_from_perfs(account.perfs);
            *cache.lock().expect("home ratings lock poisoned") = ratings.clone();
            (ratings, None, None)
        }
        Err(AccountProfileError::CoolingDown(wait, _)) => {
            let ms = retry_wait_ms(wait.remaining_duration().unwrap_or_default());
            (cache.lock().expect("home ratings lock poisoned").clone(),
                Some(wait.reason.home_ratings_message().into()), Some(ms))
        }
        Err(AccountProfileError::Read(error)) if is_unauthorized(&error) => {
            report_account_rejection(&replier, &credential_rejected);
            return;
        }
        Err(AccountProfileError::Read(_)) => {
            (cache.lock().expect("home ratings lock poisoned").clone(),
                Some("Couldn't refresh ratings.".into()), None)
        }
    };
    send_locked(&replier, &write_lock, &BackendMessage::HomeRatings { request_id, ratings, message, retry_after_ms });
}

fn game_start_board_support(game: &EventGame) -> Option<bool> {
    let variant = game.variant.as_ref();
    match game.compat.as_ref().and_then(|compat| compat.board) {
        Some(false) => Some(false),
        Some(true) => variant.map(|variant| supports_variant(&variant.key)),
        None => {
            let clock = ongoing_clock_support(game.speed.as_deref(), game.source.as_deref(), game.opponent.as_ref());
            match board_support(variant, clock) {
                BoardSupport::Unknown => None,
                support => Some(support == BoardSupport::Playable),
            }
        }
    }
}

fn ongoing_clock_support(speed: Option<&str>, source: Option<&str>, opponent: Option<&PlayingOpponent>) -> BoardSupport {
    use BoardSupport::{Playable, Unavailable, Unknown};
    match speed {
        Some("rapid" | "classical" | "correspondence") => Playable,
        Some("ultraBullet") => Unavailable("This UltraBullet game is too fast for tablet play.".into()),
        Some("bullet") => Unavailable("This Bullet game is too fast for tablet play.".into()),
        // Lichess allows Blitz for friend, API and built-in AI games. A blanket
        // Blitz ban loses those games, and assuming missing sources are public
        // would hide Resume for older payloads and incomplete position games.
        Some("blitz") if matches!(source, Some("friend" | "api" | "ai"))
            || opponent.is_some_and(|player| player.ai.is_some()) => Playable,
        Some("blitz") if matches!(source, Some("lobby" | "pool" | "arena" | "swiss" | "simul" | "tournament"))
            || source == Some("position") && opponent.is_some_and(|player| {
                player.username.as_ref().is_some_and(|name| !name.is_empty())
            }) => Unavailable("Lichess requires Rapid or slower to play this Blitz game on the tablet.".into()),
        _ => Unknown,
    }
}

// The thumbnail draws only piece placement. Lichess sends that field alone,
// but a full FEN, crazyhouse pockets or promoted markers must not reach a
// board that expects eight ranks of eight squares, so anything else is dropped.
fn thumbnail_placement(fen: &str) -> Option<String> {
    let field = fen.split_whitespace().next()?.split('[').next()?.replace('~', "");
    // Crazyhouse can append its pockets as a ninth slash-separated field.
    let ranks: Vec<&str> = field.split('/').take(8).collect();
    let complete = ranks.len() == 8 && ranks.iter().all(|rank| {
        let mut files = 0;
        for square in rank.chars() {
            files += match square {
                '1'..='8' => square.to_digit(10).unwrap_or(0),
                'p' | 'n' | 'b' | 'r' | 'q' | 'k' | 'P' | 'N' | 'B' | 'R' | 'Q' | 'K' => 1,
                _ => return false,
            };
        }
        files == 8
    });
    complete.then(|| ranks.join("/"))
}

// Lichess's lastMove keys: origin and destination squares, possibly followed by
// a promotion piece. Only the two squares are outlined.
fn thumbnail_last_move(keys: &str) -> Option<String> {
    let squares = keys.get(..4)?;
    let valid = squares.as_bytes().chunks(2).all(|square| {
        (b'a'..=b'h').contains(&square[0]) && (b'1'..=b'8').contains(&square[1])
    });
    valid.then(|| squares.to_owned())
}

fn ongoing_game_summary(game: PlayingGame) -> OngoingGameSummary {
    let opponent = game.opponent.as_ref();
    let clock = ongoing_clock_support(game.speed.as_deref(), game.source.as_deref(), opponent);
    let (board_supported, board_unavailable_reason) = board_support(game.variant.as_ref(), clock).summary_fields();
    let speed = game.speed.filter(|speed| matches!(speed.as_str(),
        "ultraBullet" | "bullet" | "blitz" | "rapid" | "classical" | "correspondence"));
    let correspondence = speed.as_deref() == Some("correspondence");
    // Like the deadline, show only the account's own running time: on the
    // opponent's turn the clock would read as theirs. And only once the
    // account has moved, as lila's lobby shows it (playing.ts: secondsLeft &&
    // hasMoved, else "Your turn"): before that the clock stands at its start
    // while Lichess's first-move timer runs.
    let seconds_left = game.seconds_left
        .filter(|_| game.is_my_turn && speed.is_some() && game.has_moved == Some(true))
        .and_then(|seconds| u32::try_from(seconds).ok());
    let clock_seconds_left = seconds_left.filter(|_| !correspondence);
    // Before that first move the time is kept for ordering only.
    let unstarted_seconds_left = game.seconds_left
        .filter(|_| game.is_my_turn && speed.is_some() && game.has_moved == Some(false))
        .and_then(|seconds| u32::try_from(seconds).ok());
    OngoingGameSummary {
        game_id: game.game_id,
        // The built-in AI omits the username.
        opponent_name: opponent.and_then(|player| {
            player.username.clone().or_else(|| player.ai.map(|level| format!("Stockfish level {level}")))
        }),
        opponent_rating: opponent.and_then(|player| player.rating),
        is_my_turn: game.is_my_turn,
        correspondence_seconds_left: seconds_left.filter(|_| correspondence),
        correspondence_age_ms: None,
        variant: game.variant.map(|variant| variant.key),
        board_supported,
        board_unavailable_reason,
        fen: game.fen.as_deref().and_then(thumbnail_placement),
        color: game.color.filter(|color| matches!(color.as_str(), "white" | "black")),
        last_move: game.last_move.as_deref().and_then(thumbnail_last_move),
        speed,
        // Lichess starts a clock once both sides have moved, so on the
        // account's turn its own first move is the signal, which every shown
        // clock has passed.
        clock_running: clock_seconds_left.is_some(),
        clock_seconds_left,
        unstarted_seconds_left,
        unmoved: game.is_my_turn && game.has_moved == Some(false),
    }
}

fn ongoing_game_from_start(event: &EventGame, board_supported: Option<bool>) -> Option<OngoingGameSummary> {
    if event.status.as_ref().is_some_and(|status| !matches!(status.name.as_str(), "created" | "started")) {
        return None;
    }
    let mut game = ongoing_game_summary(PlayingGame {
        game_id: event.id.clone(),
        is_my_turn: event.is_my_turn?,
        speed: Some(event.speed.clone()?),
        source: event.source.clone(),
        variant: Some(event.variant.clone()?),
        seconds_left: event.seconds_left,
        opponent: event.opponent.clone(),
        fen: event.fen.clone(),
        color: event.color.clone(),
        last_move: event.last_move.clone(),
        has_moved: event.has_moved,
    });
    game.board_supported = board_supported;
    game.board_unavailable_reason = if board_supported == Some(false) {
        game.board_unavailable_reason.or_else(|| Some("Lichess does not allow tablet play for this game.".into()))
    } else {
        None
    };
    Some(game)
}

#[cfg(test)]
mod game_board_support_tests {
    use super::*;
    use serde_json::json;

    // A Lichess that answered is not a connection problem: Home names its
    // reason instead of sending the player to check Wi-Fi.
    #[tokio::test]
    async fn home_names_the_reason_lichess_gave_and_saves_wifi_advice_for_no_answer() {
        use wiremock::matchers::{method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};
        let server = MockServer::start().await;
        Mock::given(method("GET")).and(path("/api/account/playing"))
            .respond_with(ResponseTemplate::new(502)).mount(&server).await;
        let client = LichessClient::with_base_url("tok".into(), server.uri());
        let error = client.get_playing().await.unwrap_err();
        assert_eq!(home_load_failure_message(&error, Some(true)),
            "Couldn't load your games. Lichess is having trouble. Try again shortly.");

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        drop(listener);
        let error = LichessClient::with_base_url("tok".into(), endpoint).get_playing().await.unwrap_err();
        assert_eq!(home_load_failure_message(&error, None), "Can't reach Lichess. Check your connection and retry.");
        assert_eq!(home_load_failure_message(&error, Some(false)), "Wi-Fi is disconnected. Check your connection and retry.");
    }

    #[test]
    fn a_sign_in_check_gives_lichess_reason_or_connection_advice() {
        assert_eq!(sign_in_check_message("Could not verify your sign-in.", Some("Lichess is having trouble. Try again shortly.")),
            "Could not verify your sign-in. Lichess is having trouble. Try again shortly.");
        assert_eq!(sign_in_check_message("Could not verify your sign-in.", None),
            "Could not verify your sign-in. Check your connection and try again.");
    }

    #[test]
    fn home_replay_keeps_the_snapshot_age_and_removes_finished_games() {
        let mut list = HomeGameList::default();
        let received_at = Instant::now();
        assert!(list.replay(received_at).is_none());
        let game = |id| ongoing_game_summary(serde_json::from_value(json!({
            "gameId": id, "isMyTurn": true, "speed": "correspondence", "secondsLeft": 1200,
        })).unwrap());

        assert!(list.finish("finished", None, false).first);
        assert!(!list.finish("finished", None, false).first);
        let active = game("active");
        let finished = game("finished");
        let rows = list.record(received_at, received_at, vec![finished.clone(), active.clone()]);
        assert_eq!(rows, vec![active.clone()]);
        let later = received_at + Duration::from_millis(1234);
        let replay = list.replay(later).unwrap();
        assert_eq!(replay.games, rows);
        assert_eq!(replay.age_ms, 1234);

        assert!(list.finish("active", None, false).first);
        assert!(list.replay(later).unwrap().games.is_empty());
        assert!(list.record(later, later, vec![finished, active]).is_empty());
        assert!(list.record(later, later, vec![]).is_empty());
        assert!(list.has_finished("active") && list.has_finished("finished"));
        assert_eq!(list.replay(later).unwrap().age_ms, 0);
    }

    // GameSource.yaml: "lobby" is an open seek and "pool" a quick pairing.
    // Only those can find another opponent; the rest name their own.
    #[test]
    fn only_seek_and_pool_games_are_remembered_for_a_new_opponent() {
        let mut list = HomeGameList::default();
        for (id, source) in [("lobby", Some("lobby")), ("pool", Some("pool")), ("friend", Some("friend")),
                             ("ai", Some("ai")), ("arena", Some("arena")), ("unknown", None)] {
            list.note_source(id, source);
        }
        assert!(list.paired_by_seek("lobby") && list.paired_by_seek("pool"));
        assert!(!list.paired_by_seek("friend") && !list.paired_by_seek("ai") && !list.paired_by_seek("arena"));
        assert!(!list.paired_by_seek("unknown"));
        // The playing list and the start event both name the game once.
        list.note_source("lobby", Some("lobby"));
        assert_eq!(list.seek_games.iter().filter(|id| *id == "lobby").count(), 1);
        // Bounded like the finish record: the oldest game leaves first.
        for number in 0..127 {
            list.note_source(&format!("seek{number}"), Some("lobby"));
        }
        assert_eq!(list.seek_games.len(), 128);
        assert!(!list.paired_by_seek("lobby") && list.paired_by_seek("pool") && list.paired_by_seek("seek126"));
    }

    #[test]
    fn finish_cache_learns_abort_once_and_scopes_it_to_the_game() {
        let mut list = HomeGameList::default();
        assert!(list.finish("previous", None, false).first);
        let correction = list.finish("previous", None, true);
        assert!(!correction.first && correction.metadata_changed && correction.aborted);
        let legacy = list.finish("previous", None, false);
        assert!(!legacy.first && !legacy.metadata_changed && legacy.aborted);
        let repeated = list.finish("previous", Some(true), true);
        assert!(!repeated.first && !repeated.metadata_changed && repeated.aborted);
        let other = list.finish("another", None, false);
        assert!(other.first && !other.metadata_changed && !other.aborted);
    }

    #[test]
    fn finish_cache_learns_rated_mode_once_and_preserves_a_casual_correction() {
        let mut list = HomeGameList::default();
        assert!(list.finish("game0001", None, false).first);
        let rated = list.finish("game0001", Some(true), false);
        assert!(!rated.first && rated.metadata_changed && !rated.aborted);
        assert_eq!(rated.rated, Some(true));
        for mode in [None, Some(true)] {
            let repeated = list.finish("game0001", mode, false);
            assert!(!repeated.first && !repeated.metadata_changed);
            assert_eq!(repeated.rated, Some(true));
        }
        let casual = list.finish("game0001", Some(false), false);
        assert!(!casual.first && casual.metadata_changed);
        assert_eq!(casual.rated, Some(false));
        for mode in [None, Some(true), Some(false)] {
            let repeated = list.finish("game0001", mode, false);
            assert!(!repeated.first && !repeated.metadata_changed);
            assert_eq!(repeated.rated, Some(false));
        }
        assert_eq!(list.finish("another1", None, false).rated, None);
    }

    #[test]
    fn home_preserves_start_clocks_until_a_newer_list_supersedes_them() {
        let start = |id, turn, compatible| {
            let event = serde_json::from_value(json!({
                "id": id, "isMyTurn": turn, "speed": "correspondence", "secondsLeft": 90, "hasMoved": true,
                "variant": {"key": "standard", "name": "Standard"},
                "opponent": {"username": "Opponent", "rating": 1575},
                "compat": {"board": compatible},
            })).unwrap();
            ongoing_game_from_start(&event, game_start_board_support(&event))
        };
        let mut list = HomeGameList::default();
        let now = Instant::now();
        assert!(start("legacy", None::<bool>, true).is_none());
        let first = start("first", Some(true), true).unwrap();
        let second = start("second", Some(true), false).unwrap();
        assert_eq!(first.opponent_rating, Some(1575));
        assert_eq!(second.board_supported, Some(false));
        assert!(second.board_unavailable_reason.is_some());
        assert!(list.record_preview(now, now, first.clone(), false).is_some());
        assert!(list.record_preview(now, now + Duration::from_millis(1000), second.clone(), false).is_some());
        assert!(list.record_preview(now, now + Duration::from_millis(1100), first.clone(), true).is_none());

        let received_at = now + Duration::from_millis(1350);
        let replay = list.replay(received_at).unwrap();
        // Both moved in, on your turn: less time left first (lila
        // Pov.priority), so the earlier start, aged longer, leads.
        assert_eq!(replay.games[0].game_id, "first");
        assert_eq!(replay.games[0].correspondence_age_ms, Some(1350));
        assert_eq!(replay.games[1].correspondence_age_ms, Some(350));
        assert!(list.finish("first", None, false).first);
        assert!(list.record_preview(received_at, received_at, first.clone(), true).is_none());
        let rows = list.record(now + Duration::from_millis(500), received_at, vec![first]);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].game_id, "second");
        assert_eq!(rows[0].correspondence_age_ms, Some(350));
        let rows = list.record(received_at, received_at, vec![second.clone()]);
        assert_eq!(rows, vec![second.clone()]);
        assert!(list.record_preview(received_at, received_at, second.clone(), true).is_none());
        assert_eq!(list.replay(received_at).unwrap().games, rows);
    }

    #[test]
    fn home_orders_reconnect_replays_by_request_and_ages_clocks_from_receipt() {
        let game = |id, my_turn| ongoing_game_summary(serde_json::from_value(json!({
            "gameId": id, "isMyTurn": my_turn, "speed": "correspondence", "secondsLeft": 100, "hasMoved": true,
        })).unwrap());
        let mut list = HomeGameList::default();
        let now = Instant::now();
        let at = |ms| now + Duration::from_millis(ms);
        let mut listed = game("target", false);
        listed.opponent_name = Some("Opponent".into());
        listed.board_supported = Some(false);
        listed.board_unavailable_reason = Some("Unavailable".into());
        let initial_games = vec![game("other", true), listed.clone()];
        list.record(at(100), at(150), initial_games.clone());
        let ready = game("target", true);
        assert!(list.record_preview(at(90), at(200), ready.clone(), true).is_none());
        let update = list.record_preview(at(300), at(800), ready.clone(), true).unwrap();
        assert_eq!(update.opponent_name, listed.opponent_name);
        assert_eq!(update.board_supported, listed.board_supported);
        assert_eq!(update.board_unavailable_reason, listed.board_unavailable_reason);
        assert!(update.is_my_turn);
        assert_eq!(update.correspondence_seconds_left, Some(100));
        assert!(list.record_preview(at(300), at(900), game("target", false), true).is_none());

        let mut overlapping_games = initial_games.clone();
        overlapping_games[1].opponent_rating = Some(1625);
        let overlap = list.record(at(200), at(1000), overlapping_games);
        assert_eq!(overlap[0], initial_games[0]);
        assert_eq!(overlap[1].game_id, "target");
        assert!(overlap[1].is_my_turn);
        assert_eq!(overlap[1].opponent_rating, Some(1625));
        assert_eq!(overlap[1].opponent_name, listed.opponent_name);
        assert_eq!(overlap[1].board_unavailable_reason, listed.board_unavailable_reason);
        assert_eq!(overlap[1].correspondence_age_ms, Some(200));
        let cached = list.replay(at(2100)).unwrap();
        assert_eq!(cached.age_ms, 1100);
        assert_eq!(cached.games[1].correspondence_age_ms, Some(1300));

        let mut next_event = game("target", false);
        next_event.board_supported = Some(true);
        let update = list.record_preview(at(2150), at(2180), next_event, true).unwrap();
        assert!(!update.is_my_turn);
        assert_eq!(update.opponent_rating, Some(1625));
        assert_eq!(update.correspondence_seconds_left, None);
        assert_eq!(update.correspondence_age_ms, None);
        assert_eq!(update.board_supported, Some(true));
        assert_eq!(update.board_unavailable_reason, None);

        let waiting = list.record(at(2200), at(2300), initial_games.clone());
        assert_eq!(waiting, initial_games);
        assert!(list.record_preview(at(300), at(2400), ready.clone(), true).is_none());
        assert!(list.finish("target", None, false).first);
        assert!(list.record_preview(at(2500), at(2600), ready, true).is_none());
        assert_eq!(list.replay(at(2700)).unwrap().games, vec![game("other", true)]);
    }

    #[test]
    fn game_start_uses_reported_compatibility_and_the_local_variant() {
        let standard = json!({"key": "standard", "name": "Standard"});
        let atomic = json!({"key": "atomic", "name": "Atomic"});
        for (details, expected) in [
            (json!({"compat": {"board": false}, "speed": "rapid", "variant": standard}), Some(false)),
            (json!({"compat": {"board": true}, "speed": "rapid", "variant": atomic}), Some(false)),
            (json!({"compat": {"board": true}, "speed": "rapid", "variant": standard}), Some(true)),
            (json!({"compat": {"board": true}, "speed": "rapid", "variant": {"key": "chess960", "name": "Chess960"}}), Some(true)),
            (json!({"compat": {"bot": false}, "source": "pool", "speed": "blitz"}), Some(false)),
            (json!({"source": "position", "opponent": {"ai": 4}, "speed": "blitz", "variant": standard}), Some(true)),
            (json!({"source": "pool", "speed": "rapid"}), None),
            (json!({}), None),
        ] {
            let mut game = details;
            game["id"] = json!("game1234");
            let event = serde_json::from_value(game.clone()).unwrap();
            assert_eq!(game_start_board_support(&event), expected, "{game}");
        }
    }

    #[test]
    fn reports_board_eligibility_from_speed_source_and_opponent() {
        let standard = json!({"key": "standard", "name": "Standard"});
        let atomic = json!({"key": "atomic", "name": "Atomic"});
        let human = json!({"username": "Opponent", "rating": 1750});
        let ai = json!({"ai": 4});
        for (speed, source, variant, opponent, supported, reason) in [
            ("bullet", Some("friend"), &standard, &human, Some(false), Some("Bullet game")),
            ("ultraBullet", None, &serde_json::Value::Null, &human, Some(false), Some("UltraBullet game")),
            ("blitz", Some("pool"), &standard, &human, Some(false), Some("requires Rapid")),
            ("blitz", Some("arena"), &standard, &human, Some(false), Some("requires Rapid")),
            ("blitz", Some("position"), &standard, &human, Some(false), Some("requires Rapid")),
            ("blitz", Some("position"), &standard, &ai, Some(true), None),
            ("blitz", Some("position"), &standard, &serde_json::Value::Null, None, None),
            ("blitz", Some("friend"), &standard, &human, Some(true), None),
            ("blitz", Some("api"), &standard, &human, Some(true), None),
            ("blitz", Some("ai"), &standard, &ai, Some(true), None),
            ("blitz", None, &standard, &human, None, None),
            ("blitz", Some("futureSource"), &standard, &human, None, None),
            ("rapid", Some("pool"), &standard, &human, Some(true), None),
            ("correspondence", None, &standard, &human, Some(true), None),
            ("futureSpeed", Some("pool"), &standard, &human, None, None),
            ("bullet", Some("pool"), &atomic, &human, Some(false), Some("Atomic")),
        ] {
            let game = serde_json::from_value(json!({
                "gameId": "game1234", "isMyTurn": true, "speed": speed, "source": source,
                "variant": variant, "opponent": opponent, "secondsLeft": 1200, "hasMoved": true,
            })).unwrap();
            let summary = ongoing_game_summary(game);
            assert_eq!(summary.board_supported, supported, "{speed}, {source:?}, {opponent}");
            assert_eq!(summary.board_unavailable_reason.is_some(), reason.is_some());
            if let Some(reason) = reason {
                assert!(summary.board_unavailable_reason.unwrap().contains(reason));
            }
            assert_eq!(summary.correspondence_seconds_left, (speed == "correspondence").then_some(1200));
        }
    }

    #[test]
    fn home_rows_carry_the_thumbnail_position_side_and_last_move() {
        // Shape of a real nowPlaying row (lila's GameJsonView.ownerPreview).
        let summary = ongoing_game_summary(serde_json::from_value(json!({
            "fullId": "abcd1234wxyz", "gameId": "abcd1234", "color": "black",
            "fen": "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R", "hasMoved": true,
            "isMyTurn": false, "lastMove": "g1f3", "opponent": {"id": "bob", "rating": 1500, "username": "Bob"},
            "perf": "correspondence", "rated": true, "secondsLeft": 172800, "source": "friend",
            "speed": "correspondence", "variant": {"key": "standard", "name": "Standard"},
        })).unwrap());
        assert_eq!(summary.fen.as_deref(), Some("r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R"));
        assert_eq!(summary.color.as_deref(), Some("black"));
        assert_eq!(summary.last_move.as_deref(), Some("g1f3"));
        assert_eq!(summary.speed.as_deref(), Some("correspondence"));
        assert_eq!(summary.correspondence_seconds_left, None);
        assert_eq!(summary.clock_seconds_left, None);
        assert!(!summary.clock_running);

        // Sparse and malformed values leave a text-only row rather than a wrong board.
        for (fen, expected) in [
            ("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
                Some("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")),
            ("rnbqkb1r/pppppppp/8/8/8/8/PPPPPPPP/RNBQKB~NR/Nn", Some("rnbqkb1r/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR")),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[Pp] w", Some("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR")),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP", None),
            ("rnbqkbnr/ppppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", None),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBN", None),
            ("rnbqkbnr/pppppppp/9/8/8/8/PPPPPPPP/RNBQKBNR", None),
            ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBXR", None),
            ("", None),
        ] {
            assert_eq!(thumbnail_placement(fen).as_deref(), expected, "{fen}");
        }
        for (keys, expected) in [
            ("e2e4", Some("e2e4")), ("e7e8q", Some("e7e8")), ("e4e4", Some("e4e4")),
            ("", None), ("e2", None), ("i2e4", None), ("e9e4", None), ("é2e4", None),
        ] {
            assert_eq!(thumbnail_last_move(keys).as_deref(), expected, "{keys}");
        }
        let odd = ongoing_game_summary(serde_json::from_value(json!({
            "gameId": "abcd1234", "isMyTurn": true, "color": "random", "speed": "futureSpeed",
            "fen": "not a board", "lastMove": "nope", "secondsLeft": 60,
        })).unwrap());
        assert_eq!((odd.fen, odd.color, odd.last_move, odd.speed), (None, None, None, None));
        assert_eq!((odd.clock_seconds_left, odd.correspondence_seconds_left), (None, None));
    }

    #[test]
    fn home_shows_the_accounts_real_time_clock_only_on_its_turn() {
        let row = |speed: &str, my_turn: bool, has_moved: Option<bool>| ongoing_game_summary(serde_json::from_value(json!({
            "gameId": "clock123", "isMyTurn": my_turn, "speed": speed, "secondsLeft": 151,
            "hasMoved": has_moved, "color": "white",
        })).unwrap());

        let running = row("blitz", true, Some(true));
        assert_eq!(running.clock_seconds_left, Some(151));
        assert!(running.clock_running);
        assert_eq!(running.correspondence_seconds_left, None);
        assert_eq!(running.speed.as_deref(), Some("blitz"));
        // Before the account's first move the clock stands at its start
        // while Lichess counts the first-move timer: lila's lobby says "Your
        // turn" instead of a time, the deadline too.
        for has_moved in [Some(false), None] {
            let waiting = row("rapid", true, has_moved);
            assert_eq!(waiting.clock_seconds_left, None);
            assert!(!waiting.clock_running);
            assert!(waiting.is_my_turn);
            let unanswered = row("correspondence", true, has_moved);
            assert_eq!(unanswered.correspondence_seconds_left, None);
        }
        let theirs = row("classical", false, Some(true));
        assert_eq!(theirs.clock_seconds_left, None);
        assert!(!theirs.clock_running);
        let correspondence = row("correspondence", true, Some(true));
        assert_eq!(correspondence.correspondence_seconds_left, Some(151));
        assert_eq!(correspondence.clock_seconds_left, None);
        assert!(!correspondence.clock_running);
    }

    #[test]
    fn a_started_game_joins_the_list_where_lichess_would_put_it() {
        let game = |id: &str, speed: &str, my_turn: bool, moved: bool| ongoing_game_summary(serde_json::from_value(json!({
            "gameId": id, "isMyTurn": my_turn, "speed": speed, "secondsLeft": 300, "hasMoved": moved,
        })).unwrap());
        let ids = |games: Vec<OngoingGameSummary>| games.into_iter().map(|game| game.game_id).collect::<Vec<_>>();
        let listed = vec![
            game("rtmine01", "rapid", true, true), game("rttheirs", "classical", false, true),
            game("comine01", "correspondence", true, true), game("cotheirs", "correspondence", false, true),
        ];
        for (preview, expected) in [
            // lila Pov.priority: real-time first, then your turn; a game that
            // has just started (the freshest, not yet moved in) leads its group.
            (game("newrtmin", "blitz", true, false), ["newrtmin", "rtmine01", "rttheirs", "comine01", "cotheirs"]),
            (game("newrtthr", "rapid", false, false), ["rtmine01", "newrtthr", "rttheirs", "comine01", "cotheirs"]),
            (game("newcomin", "correspondence", true, false), ["rtmine01", "rttheirs", "newcomin", "comine01", "cotheirs"]),
            (game("newcothr", "correspondence", false, false), ["rtmine01", "rttheirs", "comine01", "newcothr", "cotheirs"]),
        ] {
            let mut list = HomeGameList::default();
            let now = Instant::now();
            list.record(now, now, listed.clone());
            let later = now + Duration::from_millis(10);
            list.record_preview(later, later, preview, false);
            assert_eq!(ids(list.replay(later).unwrap().games), expected);
        }
        // Listed games keep Lichess's order, whatever it is.
        let mut list = HomeGameList::default();
        let now = Instant::now();
        let odd = vec![game("cotheirs", "correspondence", false, true), game("rtmine01", "rapid", true, true)];
        assert_eq!(ids(list.record(now, now, odd)), ["cotheirs", "rtmine01"]);
    }

    #[test]
    fn a_started_game_waits_behind_your_games_under_30_seconds() {
        // Your turn, with the time Lichess sends: running once you have
        // moved, the clock's start before (/api/account/playing, gameStart).
        let game = |id: &str, speed: &str, seconds: Option<u32>, moved: bool| {
            let mut row = json!({"gameId": id, "isMyTurn": true, "speed": speed, "hasMoved": moved});
            if let Some(seconds) = seconds {
                row["secondsLeft"] = json!(seconds);
            }
            ongoing_game_summary(serde_json::from_value(row).unwrap())
        };
        let theirs = ongoing_game_summary(serde_json::from_value(json!({
            "gameId": "rttheirs", "isMyTurn": false, "speed": "blitz", "secondsLeft": 300, "hasMoved": true,
        })).unwrap());
        let ids = |games: Vec<OngoingGameSummary>| games.into_iter().map(|game| game.game_id).collect::<Vec<_>>();
        let listed = vec![
            game("lowclock", "blitz", Some(20), true), game("unmoved1", "blitz", Some(180), false),
            game("highclck", "rapid", Some(200), true), theirs.clone(),
            game("colow001", "correspondence", Some(20), true), game("counmovd", "correspondence", Some(259_200), false),
        ];
        assert_eq!(listed[1].unstarted_seconds_left, Some(180));
        assert_eq!(listed[1].clock_seconds_left, None, "never shown before the first move");
        assert_eq!(listed[0].unstarted_seconds_left, None, "a moved game has its running time");
        let place = |preview: OngoingGameSummary, listed: Vec<OngoingGameSummary>, wait: Duration| {
            let mut list = HomeGameList::default();
            let now = Instant::now();
            list.record(now, now, listed);
            let later = now + wait;
            list.record_preview(later, later, preview, false);
            ids(list.replay(later).unwrap().games)
        };
        let no_wait = Duration::from_millis(0);
        for (preview, expected) in [
            // Under 30 seconds comes before over; then unmoved games, less time first.
            (game("newblitz", "blitz", Some(180), false),
             ["lowclock", "unmoved1", "newblitz", "highclck", "rttheirs", "colow001", "counmovd"]),
            (game("newfast1", "blitz", Some(120), false),
             ["lowclock", "newfast1", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]),
            // A clock that starts under 30 seconds (UltraBullet, or 0+2 at 3 s)
            // goes ahead of a game you have moved in.
            (game("newultra", "ultraBullet", Some(15), false),
             ["newultra", "lowclock", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]),
            (game("newzero2", "bullet", Some(3), false),
             ["newzero2", "lowclock", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]),
            // Two moved games under 30 seconds: less time first.
            (game("moved025", "rapid", Some(25), true),
             ["lowclock", "moved025", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]),
            (game("moved010", "rapid", Some(10), true),
             ["moved010", "lowclock", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]),
            // A moved game over 30 seconds follows the unmoved ones, by time;
            // the listed one first at equal time.
            (game("moved100", "rapid", Some(100), true),
             ["lowclock", "unmoved1", "moved100", "highclck", "rttheirs", "colow001", "counmovd"]),
            (game("moved200", "rapid", Some(200), true),
             ["lowclock", "unmoved1", "highclck", "moved200", "rttheirs", "colow001", "counmovd"]),
            // Correspondence deadlines follow the same rule within their group.
            (game("newcorr1", "correspondence", Some(86_400), false),
             ["lowclock", "unmoved1", "highclck", "rttheirs", "colow001", "newcorr1", "counmovd"]),
        ] {
            assert_eq!(place(preview, listed.clone(), no_wait), expected);
        }
        // An unmoved UltraBullet game starts under 30 seconds.
        let ultra = vec![game("ultraunm", "ultraBullet", Some(15), false)];
        assert_eq!(place(game("newblitz", "blitz", Some(180), false), ultra, no_wait), ["ultraunm", "newblitz"]);
        // No clock (unlimited) counts as endless time; with none on either
        // side the new game goes first.
        let unlimited = vec![game("unlimitd", "correspondence", None, false)];
        assert_eq!(place(game("newcorr1", "correspondence", Some(86_400), false), unlimited.clone(), no_wait),
            ["newcorr1", "unlimitd"]);
        assert_eq!(place(game("newunlim", "correspondence", None, false), unlimited, no_wait), ["newunlim", "unlimitd"]);
        let timed = vec![game("counmovd", "correspondence", Some(259_200), false)];
        assert_eq!(place(game("newunlim", "correspondence", None, false), timed, no_wait), ["counmovd", "newunlim"]);
        // Endless time is over 30 seconds: a deadline under it goes first.
        let close = vec![game("colow001", "correspondence", Some(20), true)];
        assert_eq!(place(game("newunlim", "correspondence", None, false), close, no_wait), ["colow001", "newunlim"]);
        // A game with no clock that you have moved in counts as moved, behind
        // a moved deadline; one you have not moved in goes ahead of it.
        assert!(game("unlimunm", "correspondence", None, false).unmoved);
        assert!(!game("unlimmvd", "correspondence", None, true).unmoved);
        let waiting = ongoing_game_summary(serde_json::from_value(json!({
            "gameId": "waitwhit", "isMyTurn": false, "speed": "blitz", "hasMoved": false,
        })).unwrap());
        assert!(!waiting.unmoved, "only on your turn");
        let moved_deadline = vec![game("cormoved", "correspondence", Some(86_400), true)];
        assert_eq!(place(game("unlimmvd", "correspondence", None, true), moved_deadline.clone(), no_wait),
            ["cormoved", "unlimmvd"]);
        assert_eq!(place(game("unlimunm", "correspondence", None, false), moved_deadline, no_wait),
            ["unlimunm", "cormoved"]);
        assert_eq!(place(game("cormoved", "correspondence", Some(86_400), true),
            vec![game("unlimmvd", "correspondence", None, true)], no_wait), ["cormoved", "unlimmvd"]);
        // An unmoved deadline runs all the same (lila's CorrespondenceClock
        // counts from the game's start): three days read two and a half
        // days ago leave half a day, under a new game's whole day.
        let unmoved_deadline = vec![game("counmovd", "correspondence", Some(259_200), false)];
        assert_eq!(place(game("newcorr1", "correspondence", Some(86_400), false), unmoved_deadline.clone(), no_wait),
            ["newcorr1", "counmovd"]);
        assert_eq!(place(game("newcorr1", "correspondence", Some(86_400), false), unmoved_deadline,
            Duration::from_secs(216_000)), ["counmovd", "newcorr1"]);
        // A started game's unmoved deadline dates from its event; an unmoved
        // real-time clock does not run.
        let mut list = HomeGameList::default();
        let now = Instant::now();
        list.record(now, now, vec![theirs.clone()]);
        list.record_preview(now, now, game("newcorr1", "correspondence", Some(86_400), false), false);
        list.record_preview(now, now, game("newblitz", "blitz", Some(180), false), false);
        let replayed = list.replay(now + Duration::from_secs(5)).unwrap().games;
        let age = |id: &str| replayed.iter().find(|game| game.game_id == id).unwrap().correspondence_age_ms;
        assert_eq!(age("newcorr1"), Some(5000));
        assert_eq!(age("newblitz"), None);
        // Exactly 30 seconds is not under: the unmoved game goes first.
        let edge = vec![game("edge0030", "blitz", Some(30), true), theirs.clone()];
        assert_eq!(place(game("newblitz", "blitz", Some(180), false), edge, no_wait), ["newblitz", "edge0030", "rttheirs"]);
        // A listed clock keeps running: 35 seconds read 10 seconds ago is under 30 now.
        let aging = vec![game("aging035", "blitz", Some(35), true), theirs.clone()];
        assert_eq!(place(game("newblitz", "blitz", Some(180), false), aging.clone(), no_wait), ["newblitz", "aging035", "rttheirs"]);
        assert_eq!(place(game("newblitz", "blitz", Some(180), false), aging.clone(), Duration::from_secs(10)),
            ["aging035", "newblitz", "rttheirs"]);
        // The started game's own time dates from its event, not the list.
        assert_eq!(place(game("moved028", "blitz", Some(28), true), aging, Duration::from_secs(10)), ["aging035", "moved028", "rttheirs"]);
        // Deadlines run too.
        let deadline = vec![game("codead35", "correspondence", Some(35), true)];
        assert_eq!(place(game("newcorr1", "correspondence", Some(86_400), false), deadline.clone(), no_wait), ["newcorr1", "codead35"]);
        assert_eq!(place(game("newcorr1", "correspondence", Some(86_400), false), deadline, Duration::from_secs(10)),
            ["codead35", "newcorr1"]);
        // An unmoved game's clock stands at its start however long ago it was
        // read; a moved one's runs. A minute on, 85 seconds read is under 30
        // and a new game's 40 is not; 45 unmoved stays over, after 20 moved.
        let moved = vec![game("moved085", "blitz", Some(85), true), theirs.clone()];
        assert_eq!(place(game("newfst40", "blitz", Some(40), false), moved, Duration::from_secs(60)),
            ["moved085", "newfst40", "rttheirs"]);
        let unmoved = vec![game("unmove45", "blitz", Some(45), false), theirs];
        assert_eq!(place(game("moved020", "blitz", Some(20), true), unmoved, Duration::from_secs(60)),
            ["moved020", "unmove45", "rttheirs"]);
        // On the opponent's turn the started game is the freshest, whatever the speed.
        let ultra_theirs = ongoing_game_summary(serde_json::from_value(json!({
            "gameId": "ultrathr", "isMyTurn": false, "speed": "ultraBullet", "secondsLeft": 15, "hasMoved": true,
        })).unwrap());
        let mut new_theirs = game("newthrbl", "blitz", Some(180), false);
        new_theirs.is_my_turn = false;
        assert_eq!(place(new_theirs, vec![ultra_theirs], no_wait), ["newthrbl", "ultrathr"]);
    }

    #[test]
    fn home_previews_keep_the_events_position_and_age_running_clocks() {
        let event: EventGame = serde_json::from_value(json!({
            "id": "start123", "isMyTurn": true, "speed": "rapid", "secondsLeft": 600, "hasMoved": true,
            "variant": {"key": "standard", "name": "Standard"}, "status": {"name": "started"},
            "fen": "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR", "lastMove": "e7e5", "color": "white",
            "opponent": {"username": "Opponent", "rating": 1575}, "compat": {"board": true},
        })).unwrap();
        let start = ongoing_game_from_start(&event, game_start_board_support(&event)).unwrap();
        assert_eq!(start.fen.as_deref(), Some("rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR"));
        assert_eq!(start.last_move.as_deref(), Some("e7e5"));
        assert_eq!(start.color.as_deref(), Some("white"));
        assert_eq!(start.clock_seconds_left, Some(600));
        assert!(start.clock_running);

        let mut list = HomeGameList::default();
        let now = Instant::now();
        let mut listed = start.clone();
        listed.is_my_turn = false;
        listed.clock_seconds_left = None;
        listed.clock_running = false;
        listed.fen = Some("8/8/8/8/8/8/8/K6k".into());
        listed.last_move = Some("a2a1".into());
        list.record(now, now, vec![listed]);
        // A sparse replay keeps its own position: copying the listed one would
        // pair an old board with the new turn. Side and speed carry over.
        let mut sparse = start.clone();
        sparse.color = None;
        sparse.speed = None;
        sparse.last_move = None;
        let update = list.record_preview(now + Duration::from_millis(10), now + Duration::from_millis(20), sparse, true)
            .unwrap();
        assert_eq!(update.fen, start.fen);
        assert_eq!(update.last_move, None);
        assert_eq!(update.color.as_deref(), Some("white"));
        assert_eq!(update.speed.as_deref(), Some("rapid"));
        let replay = list.replay(now + Duration::from_millis(1020)).unwrap();
        assert_eq!(replay.games[0].clock_seconds_left, Some(600));
        assert_eq!(replay.games[0].correspondence_age_ms, Some(1000));
    }
}

fn move_cooling_down(
    game_id: &str, request_id: Option<u32>, remaining: Duration, reason: ReadWaitReason, held: bool,
) -> BackendMessage {
    let message = match reason {
        ReadWaitReason::RateLimited => MOVE_RATE_LIMIT_MESSAGE,
        ReadWaitReason::Unavailable => "Lichess move submission is temporarily unavailable. Wait before trying again.",
    };
    BackendMessage::MoveRejected {
        game_id: Some(game_id.to_owned()), request_id, reason: message.into(),
        retry_after_ms: Some(retry_wait_ms(remaining)), wait_reason: reason.explicit_unavailability(),
        outcome_unknown: false, held,
    }
}

fn move_submission_wait(remaining: Duration, reason: ReadWaitReason) -> BackendMessage {
    BackendMessage::MoveSubmissionCooldown {
        retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_unavailability(),
    }
}

async fn submit_move(
    client: LichessClient,
    submission: MoveSubmission,
    session: Arc<Mutex<Option<GameSession>>>,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    cooldown: HeaderRetryCooldown,
    credential_rejected: Arc<AtomicBool>,
) {
    let MoveSubmission { game_id, expected_moves, uci, request, mut canceled, memories, signed_in } = submission;
    let MoveRequest { request_id, from, to, promotion, .. } = request;
    let rejection = if let Some((remaining, reason)) = cooldown.remaining_with_reason() {
        // A settled worker may have received a wait while the new move was being queued.
        Some(move_cooling_down(&game_id, request_id, remaining, reason, true))
    } else {
        let submitted_at = Instant::now();
        // Run to Lichess's answer even once the board has settled or been
        // left: an abort would not unplay a move already sent.
        let response = client.make_move(&game_id, &uci).await;
        if response.as_ref().err().is_some_and(is_unauthorized) {
            report_account_rejection(&replier, &credential_rejected);
            return;
        }
        let elapsed = submitted_at.elapsed();
        let still_signed_in = signed_in.is(memories.as_ref().map(|(account_id, _)| account_id.as_str()));
        let rejection = response.err().map(|error| {
            if let Some((remaining, reason)) = still_signed_in.then(|| cooldown.start_wait(&error)).flatten() {
                // The Board can settle the move or close before this reply takes the session lock.
                let account_id = memories.as_ref().map(|(account_id, _)| account_id.as_str());
                signed_in.send_while(account_id, &replier, &write_lock, &move_submission_wait(remaining, reason));
                move_cooling_down(&game_id, request_id, remaining, reason, false)
            } else {
                BackendMessage::MoveRejected {
                    game_id: Some(game_id.clone()), request_id, reason: user_facing_reason(&error),
                    retry_after_ms: None, wait_reason: None, outcome_unknown: outcome_unknown(&error), held: false,
                }
            }
        });
        if elapsed >= Duration::from_millis(750) {
            log::warn!("make_move {game_id} {uci} took {}ms", elapsed.as_millis());
        } else {
            log::debug!("make_move {game_id} {uci} took {}ms", elapsed.as_millis());
        }
        rejection
    };
    let mut guard = session.lock().await;
    let open = guard.as_mut().filter(|session| session.game_id == game_id);
    // An authoritative board can settle the move between HTTP completion and this lock.
    let own_board = open.is_some() && canceled.try_recv() == Err(oneshot::error::TryRecvError::Empty);
    let Some(session) = open.filter(|_| own_board) else {
        // Settled already, or sent from a board since left: a board of this
        // game that does not show the move yet, opened since or the next,
        // holds the next move, which names no ply, until Lichess shows it.
        let maybe_played = match &rejection {
            None => true,
            Some(reply) => matches!(reply, BackendMessage::MoveRejected { outcome_unknown: true, .. }),
        };
        if maybe_played {
            let outcome = LeftOutcome::MaybePlayed { expected_moves };
            match guard.as_mut().filter(|session| session.game_id == game_id) {
                Some(session) => { learn_left_outcome(session, &outcome); }
                None => if let Some((account_id, memories)) = &memories {
                    memories.note_left(account_id, &game_id, outcome);
                },
            }
        }
        return;
    };
    if let Some(reply) = rejection {
        session.cancel_move();
        if matches!(reply, BackendMessage::MoveRejected { outcome_unknown: true, .. }) {
            session.mark_move_unseen();
        }
        send_locked(&replier, &write_lock, &reply);
        return;
    }
    send_locked(&replier, &write_lock, &BackendMessage::MoveSubmitted {
        game_id, from, to, promotion,
    });
    match session.apply_accepted_move(&expected_moves, &uci) {
        Ok(Some(board)) => send_board_update_locked(&replier, &write_lock, board),
        Ok(None) => session.cancel_move(),
        Err(error) => {
            session.cancel_move();
            log::warn!("couldn't apply accepted move locally: {error}");
        }
    }
}

/// The signed-in account, readable without the backend's lock: a request
/// still on its way when its account signed out or switched publishes and
/// records no wait for the account after it. (Exit awaits such requests
/// under that lock, so they cannot take it.)
#[derive(Clone, Default)]
struct SignedInAccount(Arc<std::sync::Mutex<Option<String>>>);

impl SignedInAccount {
    fn set(&self, account_id: Option<String>) {
        *self.0.lock().expect("signed-in account lock poisoned") = account_id;
    }

    fn is(&self, account_id: Option<&str>) -> bool {
        account_id.is_some() && self.0.lock().expect("signed-in account lock poisoned").as_deref() == account_id
    }

    /// Signs `account_id` in and announces it with `msg` under one hold of
    /// the write lock, so a reply `send_while` lets through for it follows
    /// the announcement.
    fn announce(
        &self, account_id: String, replier: &BackendReplier<LichessBackend>, lock: &Arc<std::sync::Mutex<()>>,
        msg: &BackendMessage,
    ) {
        let json = serde_json::to_string(msg).expect("BackendMessage always serializes");
        let _guard = lock.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        self.set(Some(account_id));
        let _ = replier.send_message(MSG_TYPE_BACKEND_TO_FRONTEND, &json);
    }

    /// Sends `msg` only while `account_id` is signed in, decided under the
    /// write lock: a sign-in announces itself under that lock as it switches
    /// (`announce`), and a sign-out switches before it is announced, so the
    /// screen files the reply under the account it is for.
    fn send_while(
        &self, account_id: Option<&str>, replier: &BackendReplier<LichessBackend>, lock: &Arc<std::sync::Mutex<()>>,
        msg: &BackendMessage,
    ) -> bool {
        debug_assert!(!matches!(msg, BackendMessage::BoardState { .. }), "use send_board_update_locked for BoardState");
        let json = serde_json::to_string(msg).expect("BackendMessage always serializes");
        let _guard = lock.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let signed_in = self.is(account_id);
        if signed_in {
            let _ = replier.send_message(MSG_TYPE_BACKEND_TO_FRONTEND, &json);
        }
        signed_in
    }
}

/// A move or board action left running when its board was left. A move or
/// takeback still unanswered holds the game's next ones (`LeftHold`).
struct LeftRequest {
    game_id: String,
    hold: Option<LeftHold>,
    task: tokio::task::JoinHandle<()>,
}

#[derive(Clone, Copy, PartialEq)]
enum LeftHold {
    Move,
    Takeback,
}

async fn stop_task(slot: &mut Option<tokio::task::JoinHandle<()>>) {
    if let Some(handle) = slot.as_mut() {
        abort_task(handle).await;
        *slot = None;
    }
}

async fn stop_game_request(slot: &mut Option<GameRequest>) {
    if let Some(pending) = slot.as_mut() {
        abort_task(&mut pending.task).await;
        *slot = None;
    }
}

async fn cancel_game_request(slot: &mut Option<GameRequest>, request_id: u32) {
    if slot.as_ref().is_some_and(|pending| pending.request_id == Some(request_id)) {
        stop_game_request(slot).await;
    }
}

async fn abort_task(task: &mut tokio::task::JoinHandle<()>) {
    // Borrow across the join so cancellation retains the handle. Abort alone
    // permits a late update, and taking the handle first can lose it mid-wait.
    task.abort();
    let _ = task.await;
}

fn is_board_frame(line: &str) -> bool {
    serde_json::from_str::<serde_json::Value>(line)
        .is_ok_and(|frame| matches!(frame["type"].as_str(), Some("gameState" | "gameFull")))
}

// The idle timeout counts the tablet's sleep, so a stream Lichess dropped
// while it slept reconnects on waking rather than a timeout later.
async fn next_stream_line(
    lines: &mut LineStream,
    idle_timeout: Duration,
) -> Result<Option<String>, crate::wake_timer::TimedOut> {
    use futures_util::StreamExt;
    crate::wake_timer::timeout(idle_timeout, lines.next()).await
}

/// Waits for a line until `idle_timeout` after `last_line`, a boot-clock
/// time that each line moves on. Before the first line it is when the
/// stream was asked for, so a sleep that came before the read began counts
/// too.
async fn next_stream_line_since(
    lines: &mut LineStream,
    idle_timeout: Duration,
    last_line: &mut Instant,
) -> Result<Option<String>, crate::wake_timer::TimedOut> {
    use futures_util::StreamExt;
    let deadline = *last_line + idle_timeout;
    let read = crate::wake_timer::timeout_at(deadline, lines.next()).await;
    if matches!(read, Ok(Some(_))) {
        let now = crate::boot_clock::now();
        // A line read only once its deadline passed (the tablet slept with it
        // waiting) does not keep a stream that went quiet: the stream opens
        // again, and what it says then is current.
        if now >= deadline {
            return Err(crate::wake_timer::TimedOut);
        }
        *last_line = now;
    }
    read
}

// The address-wide creation waits. An outage holds every route; a rate
// limit holds the routes Lichess counts together: real-time seeks and
// computer games share setupPost, challenges and open links
// challenge.create.ip. A correspondence seek counts in neither (lila
// Setup.boardApiHook), so only a wait on every route holds it, and its own
// rate limit, from no group's, is one.
#[derive(Clone, Default)]
struct MatchWaits {
    all: HeaderRetryCooldown,
    setups: HeaderRetryCooldown,
    links: HeaderRetryCooldown,
}

impl MatchWaits {
    fn routes_of(kind: &MatchKind, days: Option<u32>) -> Option<CreationRoutes> {
        match kind {
            MatchKind::Seek { .. } if days.is_some() => None,
            MatchKind::Seek { .. } | MatchKind::Computer { .. } => Some(CreationRoutes::SeeksAndComputer),
            MatchKind::Direct { .. } | MatchKind::Open { .. } => Some(CreationRoutes::ChallengesAndLinks),
        }
    }

    fn route(&self, routes: Option<CreationRoutes>) -> &HeaderRetryCooldown {
        match routes {
            None => &self.all,
            Some(CreationRoutes::SeeksAndComputer) => &self.setups,
            Some(CreationRoutes::ChallengesAndLinks) => &self.links,
        }
    }

    // The longest wait that holds this request, with the routes it holds
    // when it is a group's rather than every route's.
    fn remaining_for(&self, request: &MatchRequest) -> Option<(Duration, ReadWaitReason, Option<CreationRoutes>)> {
        let routes = Self::routes_of(&request.kind, request.days);
        [(&self.all, None), (self.route(routes), routes)].into_iter()
            .filter_map(|(wait, routes)| wait.remaining_with_reason().map(|(remaining, reason)| (remaining, reason, routes)))
            .max_by_key(|(remaining, ..)| *remaining)
    }

    // Each wait with the routes it holds, None for all of them.
    fn held(&self) -> [(&HeaderRetryCooldown, Option<CreationRoutes>); 3] {
        [
            (&self.all, None),
            (&self.setups, Some(CreationRoutes::SeeksAndComputer)),
            (&self.links, Some(CreationRoutes::ChallengesAndLinks)),
        ]
    }
}

#[derive(Clone)]
struct MatchCooldowns {
    waits: MatchWaits,
    challenges: AccountWait,
    // The account the request is made for.
    account_id: Option<String>,
    seek_hang_ups: SeekHangUps,
}

/// When this app last hung up a real-time seek of an account's. lila keeps
/// one Board API seek per account (boardApiConcurrency) and frees it once it
/// sees the connection close, which can lag the hang-up; a seek posted
/// meanwhile is refused as if another app's seek were open. The hang-up is
/// followed by a cancel, which lila applies to the account's seek whatever
/// it is: the gate, held while one is on its way, keeps the next seek from
/// being posted before it and withdrawn by it.
#[derive(Clone, Default)]
struct SeekHangUps(Arc<std::sync::Mutex<Option<(String, Instant)>>>, Arc<tokio::sync::Mutex<()>>);

impl SeekHangUps {
    fn closing_for(&self, account_id: Option<&str>) -> bool {
        let hung_up = self.0.lock().expect("seek hang-up lock poisoned");
        hung_up.as_ref().is_some_and(|(account, at)| {
            Some(account.as_str()) == account_id && crate::boot_clock::now().saturating_duration_since(*at) < SEEK_CLOSE_LAG
        })
    }

    /// Waits until no cancel of an earlier seek is on its way.
    async fn cancels_sent(&self) {
        drop(self.1.lock().await);
    }
}

/// A seek Lichess holds open for this app: dropping it hangs up and, unless
/// Lichess ended the seek itself, is recorded and cancels the seek, which
/// otherwise a pool could still pair until lila notices the hang-up.
struct OpenSeek {
    lines: crate::lichess::client::SeekLines,
    hang_ups: SeekHangUps,
    account_id: Option<String>,
    ended_by_lichess: bool,
    client: LichessClient,
    // Counted from creation, as a challenge's withdrawal is, so a sign-out
    // or switch that drops the seek revokes the token only after its cancel.
    out: Option<WithdrawalOut>,
}

impl Drop for OpenSeek {
    fn drop(&mut self) {
        let out = self.out.take();
        if self.ended_by_lichess {
            return;
        }
        if let Some(account_id) = self.account_id.take() {
            *self.hang_ups.0.lock().expect("seek hang-up lock poisoned") = Some((account_id, crate::boot_clock::now()));
        }
        let Ok(runtime) = tokio::runtime::Handle::try_current() else { return };
        // Taken now, so a seek posted next waits for this cancel.
        let held = self.hang_ups.1.clone().try_lock_owned();
        let (gate, client) = (self.hang_ups.1.clone(), self.client.clone());
        // A sign-out revokes the token once the cancel is answered.
        let out = out.unwrap_or_else(|| withdrawal_out(&client));
        runtime.spawn(async move {
            let _gate = match held {
                Ok(held) => held,
                Err(_) => gate.lock_owned().await,
            };
            if let Err(error) = client.cancel_seek().await {
                log::warn!("could not cancel the seek: {error:#}");
            }
            drop(out);
        });
    }
}

impl MatchCooldowns {
    // A challenge's rate limit is the challenger's own.
    fn start_wait(
        &self, kind: &MatchKind, days: Option<u32>, error: &anyhow::Error,
    ) -> Option<(Duration, ReadWaitReason, Option<CreationRoutes>)> {
        let wait = RetryWait::after_error(error)?;
        let held_routes = match (wait.reason, kind, self.account_id.clone()) {
            (ReadWaitReason::Unavailable, ..) => {
                self.waits.all.set(wait);
                None
            }
            (ReadWaitReason::RateLimited, MatchKind::Direct { .. }, Some(account_id)) => {
                self.challenges.set(wait, account_id);
                None
            }
            (ReadWaitReason::RateLimited, ..) => {
                let routes = MatchWaits::routes_of(kind, days);
                self.waits.route(routes).set(wait);
                routes
            }
        };
        Some((wait.duration, wait.reason, held_routes))
    }
}

// Waits that each hold one account, for Lichess's per-user limits: another
// account's wait leaves this one's in place for a switch back.
#[derive(Clone, Default)]
struct AccountWait(Arc<std::sync::Mutex<HashMap<String, RetryWait>>>);

impl AccountWait {
    fn set(&self, wait: RetryWait, account_id: String) {
        let mut waits = self.0.lock().expect("account wait lock poisoned");
        waits.retain(|_, held| held.remaining().is_some());
        waits.insert(account_id, wait);
    }

    fn remaining_for(&self, account_id: Option<&str>) -> Option<(Duration, ReadWaitReason)> {
        let waits = self.0.lock().expect("account wait lock poisoned");
        account_id.and_then(|account_id| waits.get(account_id)).and_then(RetryWait::remaining)
    }
}

async fn run_match_request(
    client: LichessClient,
    replier: BackendReplier<LichessBackend>,
    write_lock: Arc<std::sync::Mutex<()>>,
    request: MatchRequest,
    completion: MatchCompletion,
    cooldowns: MatchCooldowns,
    credential_rejected: Arc<AtomicBool>,
) {
    let MatchCompletion { creation_done, correspondence_post, challenge_declines, challenge_list, signed_in, config_dir } = completion;
    let MatchRequest { increment, request_id, .. } = request;
    // Before the creation POST: a computer game announced since may be one
    // it made whose answer was lost.
    let sent_at = crate::boot_clock::now();
    if let (MatchKind::Computer { .. }, Some(list)) = (&request.kind, &challenge_list) {
        list.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).note_computer_request(sent_at);
    }
    let limit_seconds = request.clock_limit_seconds();
    let clock = request.clock();
    let chess960 = request.chess960();
    // The creation call runs in its own task and records any wait there, so
    // a sign-out or switch that aborts this one after Lichess has answered
    // still keeps the wait. What it creates drops with that task if nobody
    // takes it, which closes a seek or challenge stream as the abort would;
    // a computer game Lichess has already started is aborted, and a link
    // withdrawn, as the player who left the request meant.
    let (sender, creation) = oneshot::channel();
    let hand_off = LostHandOff {
        list: challenge_list.clone(), replier: replier.clone(), write_lock: write_lock.clone(),
        signed_in: signed_in.clone(), account_id: cooldowns.account_id.clone(), config_dir: config_dir.clone(),
    };
    {
        let (client, kind, days, cooldowns) = (client.clone(), request.kind.clone(), request.days, cooldowns.clone());
        let hand_off = hand_off.clone();
        let started_games = challenge_list.clone();
        let mut sender = sender;
        tokio::spawn(async move {
            let mut out = Some(withdrawal_out(&client));
            let created = match (&kind, days) {
                (MatchKind::Seek { rated, rating_range, .. }, Some(days)) => client
                    .create_correspondence_seek(days, *rated, *rating_range, chess960).await
                    .map(|seek_id| Created::CorrespondenceSeek(seek_id, days)),
                (MatchKind::Seek { rated, color, rating_range }, None) => {
                    // A request left while it waits for the last seek's cancel
                    // is not posted: nobody would take the seek.
                    tokio::select! {
                        () = cooldowns.seek_hang_ups.cancels_sent() => {}
                        () = sender.closed() => return,
                    }
                    client.create_seek(limit_seconds, increment, *rated, color, *rating_range, chess960).await
                        .map(|lines| Created::Seek(OpenSeek {
                            lines, hang_ups: cooldowns.seek_hang_ups.clone(), account_id: cooldowns.account_id.clone(),
                            ended_by_lichess: false, client: client.clone(), out: out.take(),
                        }))
                }
                (MatchKind::Direct { username, rated, color, fen }, days) => client
                    .create_challenge(username, clock, *rated, color, fen.as_deref(), chess960).await
                    .map(|(game_id, opponent_name, lines)| {
                        let row = lost_challenge_row(&kind, limit_seconds, increment, chess960, &game_id,
                            opponent_name.as_deref().unwrap_or(username));
                        Created::Challenge(game_id.clone(), opponent_name, PendingChallenge {
                            lines, id: game_id, withdraw_with: days.is_none().then(|| Box::new((client.clone(), out.take(), row, hand_off))),
                        })
                    }),
                (MatchKind::Computer { level, color, fen }, _) => client
                    .challenge_ai(*level, clock, color, fen.as_deref(), chess960).await.map(Created::Computer),
                (MatchKind::Open { rated }, _) => client
                    .create_open_challenge(limit_seconds, increment, *rated, chess960).await.map(Created::Open),
            };
            // A computer game whose answer was lost may have started. Looked
            // for here, so a game found for a request left meanwhile is
            // aborted as unclaimed, like one whose answer came.
            let created = match (created, &kind) {
                (Err(error), MatchKind::Computer { level, .. }) if outcome_unknown(&error) =>
                    match lost_computer_game(started_games.as_ref(), *level, sent_at).await {
                        Some(game_id) => Ok(Created::Computer(game_id)),
                        None => Err(error),
                    },
                (created, _) => created,
            };
            let created = created.map_err(|error| {
                let wait = if is_unauthorized(&error) { None } else { cooldowns.start_wait(&kind, days, &error) };
                (error, wait)
            });
            let unclaimed = match sender.send(created) {
                Ok(()) => return,
                Err(unclaimed) => unclaimed,
            };
            let withdrawn = match &unclaimed {
                Ok(Created::Computer(game_id)) => client.abort(game_id).await,
                Ok(Created::Open(challenge)) => client.cancel_challenge(&challenge.id).await,
                _ => return,
            };
            if let Err(error) = withdrawn {
                log::warn!("could not withdraw what a request left meanwhile created: {error:#}");
            }
        });
    }
    let Ok(created) = creation.await else {
        log::warn!("game creation stopped");
        return;
    };
    let result = match created {
        Ok(Created::CorrespondenceSeek(seek_id, days)) => Ok(BackendMessage::CorrespondenceSeekPosted { seek_id, days, request_id }),
        Ok(Created::Seek(mut seek)) => {
            let mut last_line = crate::boot_clock::now();
            send_locked(&replier, &write_lock, &BackendMessage::SeekCreated { request_id });
            seek.ended_by_lichess = loop {
                match next_stream_line_since(&mut seek.lines.lines, STREAM_IDLE_TIMEOUT, &mut last_line).await {
                    Ok(Some(_)) => {}
                    // A broken connection is not Lichess ending the seek:
                    // it is withdrawn, as lila may not see the hang-up yet.
                    Ok(None) => break !seek.lines.broke(),
                    Err(_) => break false,
                }
            };
            Ok(BackendMessage::SeekEnded { request_id })
        }
        Ok(Created::Challenge(game_id, opponent_name, lines)) => {
            let MatchKind::Direct { username, .. } = &request.kind else { unreachable!("only a direct challenge creates one") };
            let created_at = crate::boot_clock::now();
            send_locked(&replier, &write_lock, &BackendMessage::ChallengeCreated {
                game_id: game_id.clone(), request_id,
            });
            let resolution = read_challenge_result(lines, created_at, &client).await;
            let error = match resolution {
                Some(ChallengeResolution::Accepted) => None,
                Some(ChallengeResolution::Declined) => Some(declined_message(opponent_name.as_deref().unwrap_or(username), match &challenge_declines {
                    Some(declines) => declines.wait_for(&game_id, DECLINE_REASON_WAIT).await,
                    None => None,
                })),
                Some(ChallengeResolution::Canceled) => Some(match &challenge_declines {
                    Some(declines) if declines.withdrawn_here(&game_id) => "You withdrew the challenge.",
                    _ => "The challenge was canceled on Lichess.",
                }.into()),
                None => {
                    let listed = !challenge_list.as_ref().is_some_and(|list| {
                        list.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).read_denied
                    });
                    Some(challenge_connection_lost_message(request.days.is_some(), listed).into())
                }
            };
            if resolution.is_none() && request.days.is_none() && challenge_list.is_some() {
                let row = lost_challenge_row(&request.kind, request.clock_limit_seconds(), request.increment, request.chess960(),
                    &game_id, opponent_name.as_deref().unwrap_or(username));
                start_lost_withdrawal(client.clone(), row, hand_off);
            }
            Ok(BackendMessage::ChallengeResolved {
                game_id, request_id, error, connection_lost: resolution.is_none().then_some(true),
            })
        }
        Ok(Created::Computer(game_id)) => Ok(BackendMessage::ComputerGameCreated { game_id, request_id }),
        Ok(Created::Open(challenge)) => Ok(BackendMessage::OpenChallengeCreated {
            game_id: challenge.id,
            qr_codes: Box::new(OpenChallengeQrCodes::from_links(
                &challenge.url, &challenge.url_white, &challenge.url_black,
            )),
            url: challenge.url,
            url_white: challenge.url_white,
            url_black: challenge.url_black,
            request_id,
        }),
        // Looked for already (see the creation task): none started.
        Err((error, None)) if outcome_unknown(&error) && matches!(request.kind, MatchKind::Computer { .. }) =>
            Err((anyhow::Error::new(LostComputerGame), None)),
        // A correspondence seek is one POST that returns its ID: Lichess may
        // have posted it, and a second one could pair a second game.
        Err((error, None)) if outcome_unknown(&error) && matches!(request.kind, MatchKind::Seek { .. })
            && request.days.is_some() => Err((anyhow::Error::new(LostCorrespondenceSeek), None)),
        Err(failure) => Err(failure),
    };
    let reply = match result {
        Ok(reply) => reply,
        Err((error, _)) if is_unauthorized(&error) => {
            report_account_rejection(&replier, &credential_rejected);
            return;
        }
        Err((error, wait)) => match wait {
            Some((remaining, reason, held_routes)) => request.cooling_down(remaining, reason, held_routes),
            // lila's openCreate takes challenge:write alone, while every
            // other way to start a game takes board:play.
            None if matches!(request.kind, MatchKind::Open { .. }) && is_missing_challenge_write(&error) =>
                request.failure(OPEN_LINK_NEEDS_SCOPE.into()),
            None if is_seek_already_open(&error) && cooldowns.seek_hang_ups.closing_for(cooldowns.account_id.as_deref()) =>
                request.failure(SEEK_STILL_CLOSING.into()),
            None => request.failure(user_facing_reason(&error)),
        },
    };
    drop(creation_done);
    // Recording and sending under one lock keeps the outcome after a reload's
    // announcement, or lets the reload repeat an outcome sent before it.
    let mut post = correspondence_post.lock().expect("correspondence post lock poisoned");
    if let Some(post) = post.as_mut().filter(|post| Some(post.request_id) == request_id) {
        post.outcome = Some((reply.clone(), crate::boot_clock::now()));
    }
    send_locked(&replier, &write_lock, &reply);
}

/// How long a computer game whose creation answer was lost is looked for
/// among the account stream's announcements.
const LOST_COMPUTER_GAME_WAIT: Duration = Duration::from_secs(5);

/// A computer game request whose answer was lost: the game may have started.
/// Asking again could start a second one, so the player is pointed to Home.
#[derive(Debug)]
struct LostComputerGame;

impl std::fmt::Display for LostComputerGame {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Lichess didn't answer. If the game started, it is on Home.")
    }
}

impl std::error::Error for LostComputerGame {}

/// A correspondence seek whose answer was lost: it may be posted.
#[derive(Debug)]
struct LostCorrespondenceSeek;

impl std::fmt::Display for LostCorrespondenceSeek {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Lichess didn't answer. The seek may be posted; a game it pairs shows on Home.")
    }
}

impl std::error::Error for LostCorrespondenceSeek {}

/// The game Lichess started for a computer game request whose answer was
/// lost: one at the requested level that the account stream announced first
/// since the request was sent, within LOST_COMPUTER_GAME_WAIT.
async fn lost_computer_game(
    list: Option<&Arc<std::sync::Mutex<ChallengeList>>>,
    level: u8,
    sent_at: Instant,
) -> Option<String> {
    let list = list?;
    let deadline = crate::boot_clock::now() + LOST_COMPUTER_GAME_WAIT;
    loop {
        if let Some(id) = list.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take_computer_start(level, sent_at) {
            return Some(id);
        }
        if crate::boot_clock::now() >= deadline {
            return None;
        }
        crate::wake_timer::sleep(Duration::from_millis(200)).await;
    }
}

// What a creation call made, for run_match_request to follow up.
enum Created {
    CorrespondenceSeek(String, u32),
    Seek(OpenSeek),
    Challenge(String, Option<String>, PendingChallenge),
    Computer(String),
    Open(crate::lichess::models::ChallengeOpenJson),
}

/// A direct challenge Lichess holds open while this app waits on it. lila
/// keeps a real-time one whose wait stopped acceptable for three hours
/// (ChallengeRepo.offline), so one dropped unresolved, by Stop waiting, a
/// reload or a sign-out, is withdrawn; lila's cancel aborts a game the
/// opponent accepted just before, while it can still be aborted. A
/// correspondence challenge is left open, as Lichess holds one for two weeks
/// to be answered in its own time.
struct PendingChallenge {
    lines: LineStream,
    id: String,
    withdraw_with: Option<Box<LeavingWithdrawal>>,
}

// The client, the count of withdrawals under way, and the row to keep should
// the withdrawal fail (see LostHandOff).
type LeavingWithdrawal = (LichessClient, Option<WithdrawalOut>, OutgoingChallenge, LostHandOff);

impl Drop for PendingChallenge {
    fn drop(&mut self) {
        let Some(withdrawal) = self.withdraw_with.take() else { return };
        let (client, out, row, hand_off) = *withdrawal;
        let Ok(runtime) = tokio::runtime::Handle::try_current() else { return };
        let id = std::mem::take(&mut self.id);
        runtime.spawn(async move {
            match client.cancel_challenge(&id).await {
                Ok(()) => {}
                // Gone, or accepted past aborting: nothing left to withdraw.
                Err(error) if challenge_gone(&error) || lichess_bad_request(&error) => {}
                // The token refused (a sign-out elsewhere, say): kept on disk
                // for the account's next sign-in.
                Err(error) if is_unauthorized(&error) => {
                    if let Some(account) = &hand_off.account_id {
                        crate::lost_challenges::keep(&hand_off.config_dir, account, &row, LOST_CHALLENGE_DISK_LIFETIME);
                    }
                }
                // Lichess out of reach: tried again, as a lost challenge is.
                Err(error) => {
                    log::warn!("could not withdraw challenge {id}: {error:#}");
                    start_lost_withdrawal(client, row, hand_off);
                }
            }
            drop(out);
        });
    }
}

/// Reads the challenge's outcome. Any end of the wait other than being
/// dropped, a lost connection included, leaves the challenge to Lichess.
async fn read_challenge_result(mut challenge: PendingChallenge, created_at: Instant, client: &LichessClient) -> Option<ChallengeResolution> {
    let id = challenge.id.clone();
    let resolution = tokio::select! {
        biased;
        resolution = read_challenge_lines(&mut challenge.lines, created_at) => resolution,
        resolution = sent_challenge_settled_quietly(client, &id, created_at) => Some(resolution),
    };
    challenge.withdraw_with = None;
    resolution
}

/// How often a sent challenge's status is read while its stream waits.
const SENT_CHALLENGE_RECHECK: Duration = Duration::from_secs(60);

/// Lichess can cancel or remove a sent challenge without a word on its
/// stream, which goes on pinging: a second challenge to the same player
/// from lichess.org cancels this one in its store (ChallengeRepo
/// insertIfMissing), and expired or closed-account challenges are swept
/// away. So its status is read now and then; a challenge Lichess no longer
/// has counts as canceled. The reads are due by the boot clock from the
/// challenge's creation, read before the player was told of it: a sleep
/// that starts before this runs still counts.
async fn sent_challenge_settled_quietly(client: &LichessClient, id: &str, created_at: Instant) -> ChallengeResolution {
    let mut due = created_at;
    loop {
        due += SENT_CHALLENGE_RECHECK;
        crate::wake_timer::sleep_until(due).await;
        // A sleep past several reads makes one, then waits a whole interval.
        due = due.max(crate::boot_clock::now());
        match client.get_challenge_status(id).await {
            Ok(status) => match status.as_str() {
                "accepted" => return ChallengeResolution::Accepted,
                "declined" => return ChallengeResolution::Declined,
                "canceled" => return ChallengeResolution::Canceled,
                _ => {}
            },
            Err(error) if challenge_gone(&error) => return ChallengeResolution::Canceled,
            // Without challenge:read the status is never shown: the stream
            // alone tells.
            Err(error) if is_challenge_read_denial(&error) => std::future::pending::<()>().await,
            Err(error) => log::debug!("couldn't read sent challenge {id}'s status: {error:#}"),
        }
    }
}

async fn read_challenge_lines(lines: &mut LineStream, created_at: Instant) -> Option<ChallengeResolution> {
    let mut last_line = created_at;
    while let Ok(Some(line)) = next_stream_line_since(lines, CHALLENGE_STREAM_IDLE_TIMEOUT, &mut last_line).await {
        if let Some(result) = parse_ndjson_line::<ChallengeResult>(&line) {
            return Some(result.done);
        }
    }
    None
}

/// Reads a game's rules from the first line of Lichess's game stream (lila
/// ApiMoveStream starts with JsonView.immutable, which names `rules`), for a
/// board no challenge list gave them to: a challenge accepted before a restart
/// or sign-in, one this account sent, or a bulk pairing (ChallengeBulk). The
/// stream is hung up after that line: Lichess allows 8 at once per address.
async fn read_game_rules(
    client: LichessClient,
    game_id: String,
    replier: BackendReplier<LichessBackend>,
    session_handle: Arc<Mutex<Option<GameSession>>>,
    write_lock: Arc<std::sync::Mutex<()>>,
    games: Arc<AccountGames>,
) {
    #[derive(serde::Deserialize)]
    struct ImmutableGame {
        #[serde(default)]
        rules: Vec<String>,
    }
    /// Releases the claim unless the rules were read: a failure, or a read
    /// cut off (the runtime ending), is tried again later.
    struct Unread(Option<(Arc<AccountGames>, String)>);
    impl Drop for Unread {
        fn drop(&mut self) {
            if let Some((games, game_id)) = self.0.take() {
                games.release_rules_read(&game_id);
            }
        }
    }
    let mut unread = Unread(Some((games.clone(), game_id.clone())));
    let failed = |error: &dyn std::fmt::Display| log::debug!("couldn't read game {game_id}'s rules: {error}");
    let mut lines = match client.stream_public_game(&game_id).await {
        Ok(lines) => lines,
        Err(error) => return failed(&error),
    };
    let rules = loop {
        match next_stream_line(&mut lines, GAME_RULES_READ_TIMEOUT).await {
            Ok(Some(line)) if line.trim().is_empty() => continue,
            Ok(Some(line)) => match serde_json::from_str::<ImmutableGame>(&line) {
                Ok(game) => break ChallengeRules::from_keys(game.rules.iter().map(String::as_str)),
                Err(error) => return failed(&error),
            },
            Ok(None) => return failed(&"the stream ended"),
            Err(error) => return failed(&error),
        }
    };
    drop(lines);
    unread.0 = None;
    games.record_challenge_rules(&game_id, rules);
    let mut guard = session_handle.lock().await;
    if let Some(session) = guard.as_mut().filter(|session| session.game_id == game_id && session.rules != rules) {
        session.rules = rules;
        send_board_update_locked(&replier, &write_lock, session.board_update());
    }
}

async fn refresh_player_statuses(
    client: LichessClient,
    game_id: String,
    replier: BackendReplier<LichessBackend>,
    session_handle: Arc<Mutex<Option<GameSession>>>,
    write_lock: Arc<std::sync::Mutex<()>>,
    cooldown: HeaderRetryCooldown,
) {
    let rows = loop {
        let user_ids = {
            let guard = session_handle.lock().await;
            let Some(session) = guard.as_ref().filter(|session| session.game_id == game_id) else {
                return;
            };
            [session.your_player.id.clone(), session.opponent_player.id.clone()]
                .into_iter().flatten().collect::<Vec<_>>()
        };
        if user_ids.is_empty() {
            return;
        }
        if cooldown.wait_until_ready().await {
            continue;
        }
        match client.get_user_statuses(&user_ids).await {
            Ok(rows) => break rows,
            Err(error) => {
                if cooldown.start_wait(&error).is_none() {
                    log::debug!("optional player status lookup failed: {error}");
                    return;
                }
            }
        }
    };
    let players = rows
        .into_iter()
        .map(|row| PlayerStatusSummary {
            id: row.id,
            title: row.title,
            online: row.online,
            playing: row.playing,
            streaming: row.streaming,
            patron: row.patron || row.patron_color.is_some(),
            flair: row.flair,
        })
        .collect::<Vec<_>>()
        .into_boxed_slice();
    let mut guard = session_handle.lock().await;
    let Some(session) = guard.as_mut().filter(|session| session.game_id == game_id) else {
        return;
    };
    session.player_statuses = Some(players.clone());
    send_locked(&replier, &write_lock, &BackendMessage::PlayerStatuses { game_id, players });
}

/// Reads the playing list while the open board's clock may be running with no
/// frame to say so (GameSession::needs_clock_start_probe), and starts the
/// board's clock once the account's `secondsLeft` shows it running.
async fn probe_silent_clock_start(
    client: LichessClient,
    game_id: String,
    replier: BackendReplier<LichessBackend>,
    session_handle: Arc<Mutex<Option<GameSession>>>,
    write_lock: Arc<std::sync::Mutex<()>>,
    cooldown: HeaderRetryCooldown,
    credential_rejected: Arc<AtomicBool>,
) {
    crate::wake_timer::sleep(SILENT_CLOCK_FIRST_PROBE).await;
    loop {
        let due = session_handle.lock().await.as_ref()
            .is_some_and(|session| session.game_id == game_id && session.needs_clock_start_probe());
        if due && cooldown.remaining().is_none() {
            // The reading is at most as old as the request: the earlier time
            // never shows more time than Lichess has left.
            let requested_at = crate::boot_clock::now();
            match client.get_playing().await {
                Ok(games) => {
                    let seconds_left = games.iter().find(|game| game.game_id == game_id)
                        .and_then(|game| game.seconds_left)
                        .and_then(|seconds| u64::try_from(seconds).ok());
                    let mut guard = session_handle.lock().await;
                    if let (Some(seconds_left), Some(session)) =
                        (seconds_left, guard.as_mut().filter(|session| session.game_id == game_id))
                    {
                        if session.observe_running_clock(seconds_left, requested_at) {
                            send_board_update_locked(&replier, &write_lock, session.board_update());
                        }
                    }
                }
                Err(error) if is_unauthorized(&error) => {
                    report_account_rejection(&replier, &credential_rejected);
                    return;
                }
                Err(error) => {
                    cooldown.start_wait(&error);
                    log::info!("couldn't check game {game_id}'s clock: {error}");
                }
            }
        }
        crate::wake_timer::sleep(SILENT_CLOCK_PROBE_INTERVAL).await;
    }
}

fn spawn_game_stream(
    client: LichessClient,
    game_id: String,
    replier: BackendReplier<LichessBackend>,
    session_handle: Arc<Mutex<Option<GameSession>>>,
    account: BoardStreamAccount,
    write_lock: Arc<std::sync::Mutex<()>>,
    cooldowns: BoardReadCooldowns,
) -> GameStream {
    let attached_game_id = game_id.clone();
    let finished_board = Arc::new(OnceLock::new());
    let terminal_snapshot = Arc::clone(&finished_board);
    let player_chat = Arc::new(AtomicBool::new(true));
    let chat_kind = Arc::clone(&player_chat);
    let after_game_chat = AfterGameChat::default();
    let chat_after_end = after_game_chat.clone();
    let task = tokio::spawn(async move {
        // Whether this board saw the game in play: one opened after the end
        // reads no chat after it.
        let mut watched_live = false;
        // The human opponent of the game the stream ended with, as the session
        // closes with it.
        let mut finished_opponent: Option<crate::protocol::PlayerIdentity> = None;
        // The player room's latest lines as the stream showed them, across
        // its reconnects, so the chat read after the end starts after them.
        let mut stream_chat: Vec<BoardChatLine> = Vec::new();
        // Whether the first snapshot was of a game not yet under way.
        let mut chat_from_start: Option<bool> = None;
        // A board opened mid-game reads the chat once as it opens: what was
        // said before it, so the read after the end can tell a line said as
        // the game ended from one said before the board was there. Ends with
        // this task, as the set aborts what it holds when dropped.
        let mut chat_before_board: tokio::task::JoinSet<Option<Vec<BoardChatLine>>> = tokio::task::JoinSet::new();
        let mut reconnect = StreamReconnectDelay::new(Duration::from_secs(5));
        let mut stream_finished = false;
        let mut awaiting_final_position = false;
        let finish = |rated, aborted| report_game_finish(&replier, &write_lock, &account.home_games.list, &game_id, Some(rated), aborted, None);
        // Waiting inline stalls moves. A detached lookup can retry after the Board closes.
        let mut player_status_requests = tokio::task::JoinSet::new();
        // Ends with this task, as the set aborts what it holds when dropped.
        let mut clock_probe = tokio::task::JoinSet::new();
        clock_probe.spawn(probe_silent_clock_start(
            client.clone(), game_id.clone(), replier.clone(), session_handle.clone(), write_lock.clone(),
            cooldowns.playing.clone(), account.credential_rejected.clone(),
        ));
        while !stream_finished {
            if let Some(wait) = cooldowns.stream.remaining_with_reason() {
                announce_game_reconnect(&replier, &write_lock, &session_handle, &account.home_games, &game_id,
                    Some(wait)).await;
                cooldowns.stream.wait_until_ready().await;
                announce_game_reconnect(&replier, &write_lock, &session_handle, &account.home_games, &game_id, None).await;
            }
            let mut delivery = StreamDelivery::default();
            // On the boot clock, as are the deadlines below, and from the
            // request: a sleep counts toward each, a sleep before Lichess
            // answered included, so a stream the tablet slept on is reopened
            // at the wake rather than trusted for another wait.
            let requested_by_boot_clock = crate::boot_clock::now();
            let response = client.stream_game(&game_id).await;
            if let Err(error) = &response {
                if is_unauthorized(error) {
                    report_account_rejection(&replier, &account.credential_rejected);
                    return;
                }
                if cooldowns.stream.start_wait(error).is_some() {
                    continue;
                }
                if challenge_gone(error) && account.home_games.may_be_starting(&game_id, Instant::now()) {
                    tokio::time::sleep(ACCEPTED_GAME_RETRY_DELAY).await;
                    continue;
                }
                if let Some(message) = board_stream_rejection(error) {
                    let cached = session_handle.lock().await.take();
                    let games = account.home_games.list.lock().expect("home game list lock poisoned");
                    let reply = if let Some(finished) = games.finished_game(&game_id) {
                        GameSession::refused_after_finish(
                            game_id, cached.as_ref(), finished.rated, finished.aborted,
                            finished.result.as_ref().map(|(status, winner)| (status.as_str(), *winner)), &account.player_id,
                        )
                    } else {
                        BackendMessage::GameStreamFailed { game_id, message: message.into() }
                    };
                    send_locked(&replier, &write_lock, &reply);
                    return;
                }
            }
            if let Ok(mut lines) = response {
                let connected_at = Instant::now();
                delivery = StreamDelivery::connected();
                let mut readiness = GameStreamReadiness::AwaitingSnapshot(requested_by_boot_clock + STREAM_IDLE_TIMEOUT);
                // Kept from the last line: nothing else on this loop restarts it.
                let mut idle_deadline = requested_by_boot_clock + STREAM_IDLE_TIMEOUT;
                let mut opponent_departure = None;
                let mut departure_expiry: Option<Instant> = None;
                // The connection or its last line with no sleep before it, on
                // both clocks: a board frame after a sleep since is stale.
                let mut awake_since = (Instant::now(), crate::boot_clock::now());
                awaiting_final_position |= account.home_games.has_finished(&game_id);
                // From the answer, not the request: the window is for the
                // last frame to arrive, and slow headers must not spend it.
                let mut final_deadline = awaiting_final_position.then(|| crate::boot_clock::now() + FINAL_POSITION_REFRESH_INTERVAL);
                loop {
                    // Give the existing stream time to deliver its last frame.
                    // Reopening immediately drops that frame, and keepalives
                    // alone can keep a stale position open indefinitely.
                    let now = crate::boot_clock::now();
                    let mut timeout = readiness.read_timeout(now).min(idle_deadline.saturating_duration_since(now));
                    if let Some(deadline) = final_deadline {
                        timeout = timeout.min(deadline.saturating_duration_since(now));
                    }
                    if timeout.is_zero() {
                        break;
                    }
                    let read_deadline = now + timeout;
                    let read = tokio::select! {
                        _ = account.home_games.finish_observed.notified(), if final_deadline.is_none() => {
                            if account.home_games.has_finished(&game_id)
                                || session_handle.lock().await.as_ref().is_some_and(GameSession::awaiting_final_position)
                            {
                                awaiting_final_position = true;
                                final_deadline = Some(crate::boot_clock::now() + FINAL_POSITION_REFRESH_INTERVAL);
                            }
                            continue;
                        }
                        () = crate::wake_timer::sleep_until(departure_expiry.unwrap_or_else(crate::boot_clock::now)),
                            if departure_expiry.is_some() => {
                            departure_expiry = None;
                            opponent_departure = None;
                            let mut guard = session_handle.lock().await;
                            if let Some(s) = guard.as_mut().filter(|s| s.game_id == game_id && s.opponent_departure.is_some()) {
                                s.opponent_departure = None;
                                send_locked(&replier, &write_lock, &BackendMessage::OpponentGone {
                                    game_id: game_id.clone(), gone: false, claim_win_in_seconds: None, draw_claimable: None,
                                });
                            }
                            continue;
                        }
                        read = crate::wake_timer::timeout_at(read_deadline, futures_util::StreamExt::next(&mut lines)) => read,
                    };
                    let Ok(Some(line)) = read else { break };
                    // A board frame after a sleep came before it, or was sent
                    // again after it: stamped now, its clocks would read as
                    // fresh, so a new snapshot sets them. (A keepalive after a
                    // sleep leaves the mark, so the next frame still counts.)
                    // Any line read only once the idle time ran out asleep was
                    // waiting from before it, so no sign the stream lives on.
                    let slept = slept_since(awake_since);
                    if (slept && is_board_frame(&line)) || crate::boot_clock::now() >= idle_deadline {
                        log::info!("game stream {game_id}: the tablet slept; opening it again");
                        break;
                    }
                    if !slept {
                        awake_since = (Instant::now(), crate::boot_clock::now());
                    }
                    delivery.line(connected_at);
                    idle_deadline = crate::boot_clock::now() + STREAM_IDLE_TIMEOUT;
                    // Any line, a keep-alive too, shows a move whose answer
                    // was lost would have come by now.
                    if let Some(s) = session_handle.lock().await.as_mut().filter(|s| s.game_id == game_id && s.move_outcome_unseen()) {
                        s.note_stream_line();
                    }
                    let parsed = parse_ndjson_line::<GameStreamMessage>(&line);
                    // A board frame not read may hold a move: unless a readable
                    // one follows, a fresh snapshot shows it.
                    if parsed.is_none() && is_board_frame(&line) {
                        readiness.schedule_resync(crate::boot_clock::now());
                    }
                    if let Some(msg) = parsed {
                            let mut request_statuses = false;
                            let mut read_rules = false;
                            let mut guard = session_handle.lock().await;
                            let board_msg = match msg {
                                GameStreamMessage::Full(full) if full.id != game_id => {
                                    log::warn!("game stream {game_id} received a snapshot for a different game");
                                    readiness.schedule_resync(crate::boot_clock::now());
                                    None
                                }
                                // A finished game can send only one Full snapshot
                                // before EOF, which would otherwise trigger a retry.
                                GameStreamMessage::Full(mut full) => {
                                    let is_over = full.state.is_terminal();
                                    watched_live |= !is_over;
                                    chat_from_start.get_or_insert(full.state.moves.split_whitespace().count() < 2);
                                    if is_over {
                                        // Reconcile before deriving either Board reply. Filtering
                                        // just the delta or just the UI leaves conflicting mode.
                                        let observed = finish(full.rated, full.state.status == "aborted");
                                        full.rated = observed.rated.unwrap_or(full.rated);
                                        if observed.aborted {
                                            full.state.status = "aborted".into();
                                        }
                                    } else {
                                        let games = account.home_games.list.lock().expect("home game list lock poisoned");
                                        if let Some(finished) = games.finished_game(&game_id) {
                                            awaiting_final_position = true;
                                            full.rated &= finished.rated.unwrap_or(true);
                                        }
                                    }
                                    // New opponent posts the seek again, and a seek
                                    // from this device starts at Rapid (MatchRequest).
                                    let from_seek = matches!(full.speed.as_deref(),
                                            Some("rapid" | "classical" | "correspondence")) &&
                                        account.home_games.list.lock()
                                            .expect("home game list lock poisoned").paired_by_seek(&game_id);
                                    let paired_event = account.home_games.list.lock()
                                        .expect("home game list lock poisoned").paired_event(&game_id);
                                    match GameSession::from_game_full(&full, &account.player_id) {
                                        Ok((mut s, _)) => {
                                            readiness.accept_state(full.state.awaiting_start(), crate::boot_clock::now());
                                            s.from_seek = from_seek;
                                            s.paired_event = paired_event;
                                            s.takeback_preference = account.home_games.takeback_preference();
                                            s.rules = account.home_games.challenge_rules(&s.game_id);
                                            // A finished board keeps a fixed result.
                                            read_rules = !is_over && s.may_carry_challenge_rules()
                                                && account.home_games.claim_rules_read(&s.game_id);
                                            let arena = full.tournament_id.as_deref().map(str::trim).filter(|id| !id.is_empty());
                                            s.berserk_refused = arena.is_some_and(|id| account.home_games.arena_refuses_berserk(id));
                                            if let Some(id) = arena.filter(|_| !is_over) {
                                                account.home_games.read_arena(&game_id, id);
                                            }
                                            s.give_time_refused = account.home_games.give_time_denied.load(Ordering::Relaxed);
                                            chat_kind.store(s.has_player_chat(), Ordering::Relaxed);
                                            let read_wait = &account.home_games.chat_read_wait;
                                            if !is_over && s.has_player_chat() && chat_from_start == Some(false)
                                                && chat_before_board.is_empty() {
                                                chat_before_board.spawn(read_chat_before_board(client.clone(), game_id.clone(), read_wait.clone()));
                                            }
                                            let fresh = !guard.as_ref().is_some_and(|session| session.game_id == s.game_id);
                                            if let Some(previous) = guard.as_mut().filter(|session| {
                                                session.game_id == s.game_id
                                            }) {
                                                s.player_statuses = previous.player_statuses.take();
                                                s.carry_takeback_declines(previous.takeback_declines, previous.ply_count());
                                                s.from_seek |= previous.from_seek;
                                                awaiting_final_position |= previous.awaiting_final_position();
                                                if previous.berserked {
                                                    s.mark_berserked();
                                                }
                                            } else if let Some(memory) = account.game_memory.recall(&account.player_id, &s.game_id) {
                                                s.recall(&memory);
                                            }
                                            s.opponent_departure = opponent_departure;
                                            if !is_over && awaiting_final_position {
                                                final_deadline.get_or_insert_with(|| crate::boot_clock::now() + FINAL_POSITION_REFRESH_INTERVAL);
                                                s.wait_for_final_position();
                                            }
                                            // Under the board lock, so an answer to a request
                                            // from a board left is either here or reaches it.
                                            if fresh {
                                                for outcome in account.game_memory.take_left(&account.player_id, &s.game_id) {
                                                    learn_left_outcome(&mut s, &outcome);
                                                }
                                            }
                                            // The snapshot's own board predates what the stream
                                            // and account know: the source, event, preference,
                                            // a departure, earlier declines or a berserk.
                                            let mut board_msg = s.board_state();
                                            if let Some(previous) = guard.as_mut().filter(|session| {
                                                session.game_id == s.game_id
                                            }) {
                                                s.inherit_pending_requests(previous, &mut board_msg);
                                            }
                                            if is_over {
                                                stream_finished = true;
                                                finished_opponent = Some(s.opponent_player.clone());
                                                *guard = None;
                                                Some(board_msg)
                                            } else {
                                                let _ = player_status_requests.try_join_next();
                                                request_statuses = !s.awaiting_final_position() &&
                                                    s.player_statuses.is_none() && player_status_requests.is_empty() &&
                                                    (s.your_player.id.is_some() || s.opponent_player.id.is_some());
                                                *guard = Some(s);
                                                Some(board_msg)
                                            }
                                        }
                                        Err(e) => {
                                            log::warn!("from_game_full failed for game {}: {e}", full.id);
                                            stream_finished = true;
                                            *guard = None;
                                            Some(if is_over {
                                                GameSession::full_outcome_without_position(&full, &account.player_id)
                                            } else {
                                                BackendMessage::GameStreamFailed {
                                                    game_id: game_id.clone(),
                                                    message: format!("Couldn't load this game: {e}"),
                                                }
                                            })
                                        }
                                    }
                                }
                                GameStreamMessage::State(mut state) => match guard.as_mut() {
                                    Some(s) if matches!(readiness, GameStreamReadiness::Ready(_)) && s.game_id == game_id => {
                                        let is_over = state.is_terminal();
                                        let awaiting_start = state.awaiting_start();
                                        if is_over {
                                            let observed = finish(s.rated, state.status == "aborted");
                                            s.rated = observed.rated.unwrap_or(s.rated);
                                            if observed.aborted {
                                                state.status = "aborted".into();
                                            }
                                        }
                                        let fallback = is_over.then(|| outcome(&state.status, state.winner));
                                        let result = match s.apply_stream_update(state) {
                                            Ok(Some(msg)) => {
                                                readiness.accept_state(awaiting_start, crate::boot_clock::now());
                                                // An opponent's move ends their departure.
                                                if s.opponent_departure.is_none() {
                                                    (opponent_departure, departure_expiry) = (None, None);
                                                }
                                                Some(msg)
                                            }
                                            Ok(None) => None,
                                            Err(error) => {
                                                log::warn!(
                                                    "couldn't apply gameState for {game_id}: {error}"
                                                );
                                                fallback.map(|outcome| s.outcome_without_position(outcome, &account.player_id))
                                            }
                                        };
                                        if is_over {
                                            if matches!(&result, Some(BackendMessage::BoardState { position_history: None, .. })) {
                                                retain_finished_board(&terminal_snapshot, &s.board_state());
                                            }
                                            stream_finished = true;
                                            finished_opponent = Some(s.opponent_player.clone());
                                            *guard = None;
                                        } else if result.is_none() {
                                            readiness.schedule_resync(crate::boot_clock::now());
                                        }
                                        result
                                    }
                                    _ => None,
                                },
                                GameStreamMessage::Gone(gone) => {
                                    opponent_departure = gone.gone.then_some(OpponentDeparture {
                                        claim_win_in_seconds: gone.claim_win_in_seconds, draw_claimable: true,
                                    });
                                    departure_expiry = gone.gone.then(|| crate::boot_clock::now() + DEPARTURE_REFRESH_WINDOW);
                                    guard.as_mut()
                                        .filter(|s| s.game_id == game_id && s.is_stream_connected() && !s.awaiting_final_position())
                                        .map(|s| {
                                            s.note_departure(opponent_departure);
                                            // Claims wait for the opponent's turn; that board carries them.
                                            let claimable = s.claimable_departure();
                                            BackendMessage::OpponentGone {
                                                game_id: game_id.clone(),
                                                gone: claimable.is_some(),
                                                claim_win_in_seconds: claimable.and_then(|gone| gone.claim_win_in_seconds),
                                                draw_claimable: claimable.map(|gone| gone.draw_claimable),
                                            }
                                        })
                                }
                                GameStreamMessage::Chat(line) => {
                                    // Lichess's notices are no help in finding the
                                    // stream's lines in a read, and would push the
                                    // players' own out.
                                    if line.room == ChatRoom::Player && !line.username.eq_ignore_ascii_case(LICHESS_CHAT_USER) {
                                        if stream_chat.len() >= STREAM_CHAT_KEPT {
                                            stream_chat.remove(0);
                                        }
                                        stream_chat.push(BoardChatLine { user: line.username.to_lowercase(), text: line.text.clone() });
                                    }
                                    match chat::own_preset(&line, &account.player_id) {
                                        // Reported once, for a preset whose answer was lost.
                                        Some(preset) => account.chat_presets.confirm(&game_id, preset).then(|| {
                                            BackendMessage::ChatSent { game_id: game_id.clone(), text: preset.text().to_owned() }
                                        }),
                                        None => chat_line_reply(&game_id, &line, guard.as_ref()),
                                    }
                                }
                            };
                            if let Some(mut m) = board_msg {
                                let terminal = matches!(&m, BackendMessage::BoardState { outcome: Some(_), .. });
                                if terminal {
                                    retain_finished_board(&terminal_snapshot, &m);
                                }
                                if let BackendMessage::BoardState { from_game_stream, terminal_snapshot_available, .. } = &mut m {
                                    *from_game_stream = Some(true);
                                    *terminal_snapshot_available = terminal_snapshot.get().is_some();
                                }
                                send_board_update_locked(&replier, &write_lock, m);
                            }
                            drop(guard);
                            if read_rules {
                                // Its own task, so a board closed mid-read
                                // still learns them for its next opening.
                                tokio::spawn(read_game_rules(
                                    client.clone(), game_id.clone(), replier.clone(), session_handle.clone(),
                                    write_lock.clone(), account.home_games.clone(),
                                ));
                            }
                            if request_statuses {
                                player_status_requests.spawn(refresh_player_statuses(
                                    client.clone(),
                                    game_id.clone(),
                                    replier.clone(),
                                    session_handle.clone(),
                                    write_lock.clone(),
                                    cooldowns.player_statuses.clone(),
                                ));
                            }
                        if stream_finished {
                            break;
                        }
                    }
                }
            }
            if stream_finished {
                break;
            }
            let delay = reconnect.after_attempt(delivery.received_for());
            log::warn!("game stream {game_id} ended; retrying in {delay:?}");
            announce_game_reconnect(&replier, &write_lock, &session_handle, &account.home_games, &game_id, None).await;
            crate::wake_timer::sleep(delay).await;
        }
        drop((clock_probe, player_status_requests));
        let opponent = finished_opponent.and_then(|opponent| Some((opponent.id?, opponent.name)));
        if let Some((opponent_id, opponent_name)) = opponent.filter(|_| watched_live && chat_kind.load(Ordering::Relaxed)) {
            // The read as the board opened has long answered by the end; one
            // still out is given up (the set aborts it as it drops) rather
            // than hold the first read after the end.
            let before_board = crate::wake_timer::timeout(CHAT_BEFORE_BOARD_WAIT, chat_before_board.join_next()).await
                .ok().flatten().and_then(Result::ok).flatten();
            drop(chat_before_board);
            let read = AfterGameChatRead {
                client, game_id, opponent_id, opponent_name, player_id: account.player_id.clone(),
                presets: account.chat_presets.clone(), credential_rejected: account.credential_rejected.clone(),
                shown: stream_chat, from_start: chat_from_start.unwrap_or(false), before_board,
                read_wait: account.home_games.chat_read_wait.clone(),
            };
            chat_after_end.start(follow_after_game_chat(read, replier, write_lock));
        }
    });
    GameStream { game_id: attached_game_id, task, finished_board, player_chat, after_game_chat }
}

async fn announce_game_reconnect(
    replier: &BackendReplier<LichessBackend>,
    write_lock: &Arc<std::sync::Mutex<()>>,
    session_handle: &Mutex<Option<GameSession>>,
    account_games: &AccountGames,
    game_id: &str,
    wait: Option<(Duration, ReadWaitReason)>,
) {
    let mut guard = session_handle.lock().await;
    let games = account_games.list.lock().expect("home game list lock poisoned");
    let finish = games.finished_game(game_id).map(|game| GameStreamFinish {
        aborted: game.aborted,
        rated: game.rated,
    });
    if let Some(session) = guard.as_mut().filter(|session| session.game_id == game_id) {
        // The account event and the open that follows a recorded finish
        // already freeze this board and apply Casual; neither is undone.
        session.mark_stream_disconnected();
    }
    send_locked(replier, write_lock, &BackendMessage::GameStreamReconnecting {
        game_id: game_id.to_owned(),
        retry_after_ms: wait.map(|(delay, _)| retry_wait_ms(delay)),
        wait_reason: wait.map(|(_, reason)| reason),
        finish,
    });
}

#[cfg(test)]
mod stream_watchdog_tests {
    use super::{
        encode_board_reply, game_for_request, next_stream_line, retain_finished_board,
        BackendMessage, GameSession, GameStream, GameStreamReadiness, LichessBackend,
        LineStream, StreamReconnectDelay, MAX_APPLOAD_REPLY_BYTES, MOVE_RECONCILIATION_TIMEOUT,
        STREAM_IDLE_TIMEOUT,
    };
    use std::sync::{Arc, OnceLock};
    use std::time::{Duration, Instant};

    #[test]
    fn snapshot_wait_has_a_fixed_deadline_and_ready_keeps_its_own_timeouts() {
        let started = Instant::now();
        let awaiting = GameStreamReadiness::AwaitingSnapshot(started + STREAM_IDLE_TIMEOUT);
        for (elapsed, remaining) in [(0, 30), (7, 23), (14, 16), (28, 2), (30, 0), (32, 0)] {
            assert_eq!(
                awaiting.read_timeout(started + Duration::from_secs(elapsed)),
                Duration::from_secs(remaining),
            );
        }
        assert_eq!(
            GameStreamReadiness::Ready(None).read_timeout(started + Duration::from_secs(45)),
            STREAM_IDLE_TIMEOUT,
        );
        let reconciling = GameStreamReadiness::Ready(Some(started + MOVE_RECONCILIATION_TIMEOUT));
        assert_eq!(reconciling.read_timeout(started + Duration::from_secs(1)), Duration::from_secs(1));
        assert_eq!(reconciling.read_timeout(started + Duration::from_secs(2)), Duration::ZERO);
    }

    #[test]
    fn repeated_reconciliation_requests_keep_the_existing_deadline() {
        let started = Instant::now();
        let one_second_later = started + Duration::from_secs(1);
        let mut awaiting = GameStreamReadiness::AwaitingSnapshot(started + STREAM_IDLE_TIMEOUT);
        awaiting.schedule_resync(one_second_later);
        assert_eq!(awaiting.read_timeout(one_second_later), STREAM_IDLE_TIMEOUT - Duration::from_secs(1));

        let mut ready = GameStreamReadiness::Ready(None);
        ready.schedule_resync(started);
        ready.schedule_resync(one_second_later);
        assert_eq!(ready.read_timeout(started + MOVE_RECONCILIATION_TIMEOUT), Duration::ZERO);
    }

    #[test]
    fn reconnect_backs_off_until_a_stream_delivers_sustained_progress() {
        let mut reconnect = StreamReconnectDelay::new(Duration::from_secs(5));
        for expected in [1, 2, 4, 5, 5] {
            assert_eq!(reconnect.after_attempt(Duration::ZERO), Duration::from_secs(expected));
        }
        assert_eq!(
            reconnect.after_attempt(STREAM_IDLE_TIMEOUT - Duration::from_millis(1)),
            Duration::from_secs(5),
        );
        assert_eq!(reconnect.after_attempt(STREAM_IDLE_TIMEOUT), Duration::from_secs(1));
        assert_eq!(reconnect.after_attempt(Duration::ZERO), Duration::from_secs(2));
        // At the cap after a long outage, the tablet sleeps in the wait; the
        // try at the wake fails before the Wi-Fi is back. The next is soon.
        for _ in 0..4 {
            reconnect.after_attempt(Duration::ZERO);
        }
        let (at, by_boot_clock) = reconnect.last_attempt.unwrap();
        reconnect.last_attempt = Some((at, by_boot_clock.checked_sub(super::SLEEP_NOTICED * 3).unwrap()));
        assert_eq!(reconnect.after_attempt(Duration::ZERO), Duration::from_secs(1));
        assert_eq!(reconnect.after_attempt(Duration::ZERO), Duration::from_secs(2), "no sleep since: backing off again");
    }

    #[test]
    fn a_command_cannot_target_the_replacement_game() {
        let full = serde_json::from_value(serde_json::json!({
            "id": "current", "rated": false, "initialFen": "startpos",
            "variant": {"key": "standard", "name": "Standard"},
            "white": {"id": "player"}, "black": {"id": "opponent"},
            "state": {"moves": "", "wtime": 0, "btime": 0, "winc": 0, "binc": 0, "status": "started"}
        })).unwrap();
        let (active, _) = GameSession::from_game_full(&full, "player").unwrap();

        assert!(game_for_request(Some(&active), Some("previous")).is_err());
        assert!(game_for_request(None, Some("previous")).is_err());
        assert_eq!(game_for_request(Some(&active), Some("current")).unwrap().game_id, "current");
        assert_eq!(game_for_request(Some(&active), None).unwrap().game_id, "current");
    }

    #[tokio::test]
    async fn stopping_a_game_stream_waits_for_the_old_task_to_stop() {
        let owner = Arc::new(());
        let old_stream = tokio::spawn({
            let owner = Arc::clone(&owner);
            async move {
                std::future::pending::<()>().await;
                drop(owner);
            }
        });
        let mut backend = LichessBackend::new("unused-token".into());
        backend.game_stream = Some(GameStream {
            game_id: "old".into(), task: old_stream, finished_board: Arc::new(OnceLock::new()),
            player_chat: Arc::new(std::sync::atomic::AtomicBool::new(true)), after_game_chat: Default::default(),
        });
        backend.stop_game_stream().await;
        assert_eq!(Arc::strong_count(&owner), 1);
        assert!(backend.game_stream.is_none());
    }

    #[test]
    fn terminal_board_retains_only_history_that_fits_the_socket() {
        let full = serde_json::from_value(serde_json::json!({
            "id": "finished", "rated": false, "initialFen": "startpos",
            "variant": {"key": "standard", "name": "Standard"},
            "white": {"id": "player"}, "black": {"id": "opponent"},
            "state": {"moves": "e2e4", "wtime": 0, "btime": 0, "winc": 0, "binc": 0,
                      "status": "resign", "winner": "white"}
        })).unwrap();
        let (_, mut reply) = GameSession::from_game_full(&full, "player").unwrap();
        let cache = OnceLock::new();
        retain_finished_board(&cache, &reply);
        let complete: serde_json::Value = serde_json::from_str(cache.get().unwrap()).unwrap();
        assert_eq!(complete["move_history"], serde_json::json!(["e4"]));
        assert!(complete.get("from_game_stream").is_none());
        assert!(complete.get("terminal_snapshot_available").is_none());

        let BackendMessage::BoardState { position_history: Some(history), .. } = &mut reply else {
            panic!("expected a terminal Board with full history");
        };
        history[1].push_str(&" ".repeat(MAX_APPLOAD_REPLY_BYTES));
        let too_large = OnceLock::new();
        retain_finished_board(&too_large, &reply);
        assert!(too_large.get().is_none());
        let compact: serde_json::Value = serde_json::from_str(&encode_board_reply(reply).unwrap()).unwrap();
        assert_eq!(compact["omitted_history_initial_fen"], complete["position_history"][0]);
        for key in ["fen", "terminal_line_hash", "outcome"] {
            assert_eq!(compact[key], complete[key]);
        }
        for key in ["position_history", "move_history", "capture_history", "initial_in_check"] {
            assert!(compact.get(key).is_none());
        }
    }

    #[test]
    fn the_longest_live_board_still_fits_once_its_history_is_left_out() {
        // What stays once the history is left out is bounded: 6000 plies is
        // far past any real game, Lichess names are at most 30 characters,
        // and no position has more than 218 legal moves. So the board never
        // reaches send_board_update_locked's oversized branch.
        let long_name = "x".repeat(30);
        let moves = ["g1f3 g8f6 f3g1 f6g8"; 1500].join(" ");
        let full = serde_json::from_value(serde_json::json!({
            "id": "longgame", "rated": true, "initialFen": "startpos",
            "variant": {"key": "standard", "name": "Standard"}, "speed": "correspondence",
            "white": {"id": "player", "name": long_name, "rating": 2999, "title": "GM"},
            "black": {"id": "opponent", "name": long_name, "rating": 2999, "title": "GM"},
            "state": {"moves": moves, "wtime": 0, "btime": 0, "winc": 0, "binc": 0, "status": "started"}
        })).unwrap();
        let (_, reply) = GameSession::from_game_full(&full, "player").unwrap();
        assert!(super::encode_bounded_reply(&reply).is_none(), "the whole history does not fit");
        let compact = encode_board_reply(reply).expect("the board still reaches the screen");
        assert!(compact.len() < MAX_APPLOAD_REPLY_BYTES / 4, "{} bytes", compact.len());

        // A position with the most legal moves known adds only a few kilobytes.
        let busy = serde_json::from_value(serde_json::json!({
            "id": "busy", "rated": false, "initialFen": "R6R/3Q4/1Q4Q1/4Q3/2Q4Q/Q4Q2/pp1Q4/kBNN1KB1 w - - 0 1",
            "variant": {"key": "fromPosition", "name": "From Position"},
            "white": {"id": "player", "name": long_name}, "black": {"id": "opponent", "name": long_name},
            "state": {"moves": "", "wtime": 0, "btime": 0, "winc": 0, "binc": 0, "status": "started"}
        })).unwrap();
        let (_, reply) = GameSession::from_game_full(&busy, "player").unwrap();
        let BackendMessage::BoardState { legal_moves, .. } = &reply else { panic!("expected a board") };
        assert_eq!(legal_moves.len(), 218);
        assert!(encode_board_reply(reply).is_some_and(|json| json.len() < MAX_APPLOAD_REPLY_BYTES / 8));
    }

    #[tokio::test]
    async fn idle_stream_times_out_so_the_reconnect_loop_can_run() {
        let mut lines: LineStream = Box::pin(futures_util::stream::pending());
        let result = next_stream_line(&mut lines, Duration::from_millis(10)).await;
        assert!(result.is_err());
    }

    #[tokio::test]
    async fn active_stream_line_resets_progress_before_the_deadline() {
        let mut lines: LineStream =
            Box::pin(futures_util::stream::iter(vec!["keepalive".to_string()]));
        let result = next_stream_line(&mut lines, Duration::from_millis(10)).await;
        assert_eq!(result.unwrap(), Some("keepalive".to_string()));
    }
}

#[async_trait]
impl AppLoadBackend for LichessBackend {
    async fn handle_message(&mut self, replier: &BackendReplier<Self>, message: Message) {
        if message.msg_type == MSG_SYSTEM_TERMINATE {
            // A move, offer or resignation already sent still goes, as from a
            // board left, within the wait a revocation is given.
            let mut sent: Vec<_> = std::mem::take(&mut self.left_requests).into_iter().map(|left| left.task).collect();
            sent.extend([self.move_submission.take(), self.game_action.take()].into_iter().flatten());
            self.stop_sign_in(None).await;
            self.stop_account_activity().await;
            wake_lost_challenges();
            let board = async {
                for task in sent {
                    let _ = task.await;
                }
            };
            let (board, (), withdrawn) = tokio::join!(
                tokio::time::timeout(REVOCATION_EXIT_WAIT, board), wait_for_revocations(),
                tokio::time::timeout(REVOCATION_EXIT_WAIT, withdrawals_answered(None)),
            );
            if withdrawn.is_err() {
                log::warn!("exiting before a challenge or game was withdrawn at Lichess");
            }
            if board.is_err() {
                log::warn!("exiting before a move or board action was answered");
            }
            return;
        }
        if message.msg_type == MSG_SYSTEM_NEW_COORDINATOR {
            // The new frontend starts its request sequence over.
            stop_task(&mut self.sign_in_connectivity).await;
            self.review_scope = None;
            self.retained_review_archive = None;
            stop_task(&mut self.opening_explorer).await;
            stop_game_request(&mut self.pgn_export).await;
            self.stop_sign_in(None).await;
            stop_task(&mut self.home_games).await;
            stop_task(&mut self.home_ratings).await;
            stop_game_request(&mut self.history_load).await;
            stop_game_request(&mut self.review_export).await;
            self.stop_cloud_evaluations().await;
            self.release_match_request(None).await;
            stop_game_request(&mut self.pending_challenge_action).await;
            // The account stays: what the screen before sent still goes.
            self.leave_game_stream().await;
            if !self.qr_sign_in_available {
                self.send(replier, &BackendMessage::SignInOptions { qr_available: false });
                if self.client.is_none() {
                    self.spawn_connectivity_report(replier);
                }
            }
            self.handle_request_settings(replier);
            for (wait, held_routes) in self.match_creation_waits.held() {
                if let Some((remaining, reason)) = wait.remaining_with_reason() {
                    self.send(replier, &BackendMessage::MatchCreationCooldown {
                        retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_unavailability(),
                        challenges_only: false, held_routes,
                    });
                }
            }
            self.send_challenge_wait(replier);
            if let Some((remaining, reason)) = self.challenge_action_cooldown.remaining_with_reason() {
                self.send(replier, &BackendMessage::ChallengeActionCooldown {
                    retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_unavailability(),
                });
            }
            if let Some((remaining, reason)) = self.challenge_details_cooldown.remaining_with_reason() {
                self.send(replier, &BackendMessage::ChallengeDetailsCooldown {
                    retry_after_ms: retry_wait_ms(remaining), wait_reason: reason.explicit_rate_limit(),
                });
            }
            if let Some((remaining, reason)) = self.challenge_list_cooldown.remaining_with_reason() {
                self.send(replier, &challenge_list_wait(remaining, reason));
            }
            if let Some((remaining, reason)) = self.move_submission_cooldown.remaining_with_reason() {
                self.send(replier, &move_submission_wait(remaining, reason));
            }
            // The account's own: a screen signed out cannot tell whose it is.
            let action_wait = self.client.as_ref().and(self.game_action_cooldown.remaining_with_reason());
            if let Some((remaining, reason)) = action_wait {
                self.send(replier, &game_action_wait(remaining, reason));
            }
            let history_wait = self.history_retry_after.lock().await.as_ref().and_then(RetryWait::remaining);
            if let Some((remaining, reason)) = history_wait {
                self.send(replier, &BackendMessage::GameHistoryCooldown {
                    retry_after_ms: retry_wait_ms(remaining), message: reason.history_message().into(),
                });
            }
            // Replayed failures would need lookup IDs. A shared Review deadline would pause both providers.
            if let Some((remaining, reason)) = self.cloud_cooldown.remaining_with_reason() {
                self.send(replier, &BackendMessage::CloudEvaluationCooldown {
                    retry_after_ms: retry_wait_ms(remaining), message: reason.cloud_message().into(),
                });
            }
            if let Some((remaining, reason)) = self.opening_cooldown.remaining_with_reason() {
                self.send(replier, &BackendMessage::OpeningExplorerCooldown {
                    retry_after_ms: retry_wait_ms(remaining), message: reason.opening_message().into(),
                });
            }
            // Both export tasks have stopped, so the mutex cannot be held by a download.
            let export_wait = self.game_export_retry_after.lock().await.as_ref().and_then(RetryWait::remaining_duration);
            if let Some(remaining) = export_wait {
                self.send(replier, &BackendMessage::GameExportCooldown { retry_after_ms: retry_wait_ms(remaining) });
            }
            if self.client.is_none() {
                if let Some((remaining, reason, account_only)) = self.sign_in_wait(SignInWaitFor::Screen) {
                    self.send(replier, &BackendMessage::SignInCooldown {
                        retry_after_ms: retry_wait_ms(remaining), account_only,
                        message: if account_only { ACCOUNT_SIGN_IN_WAIT } else { reason.sign_in_message() }.into(),
                    });
                }
            }
            if self.account_stream.as_ref().is_some_and(|account| account.credential_rejected.load(Ordering::Relaxed)) {
                self.reject_authenticated_account(replier).await;
            } else if self.client.is_none() {
                self.check_saved_sign_in(replier);
            } else if let Some(username) = self.username.clone() {
                // The backend process outlives a frontend reload (see deploy.sh's own
                // note on backend/entry being a long-lived binary): without this, a
                // reload while already logged in re-creates LoginScreen fresh with
                // nothing to move it past the token prompt, since TokenVerified is the
                // only message that navigates it to Home (see main.qml).
                log::info!("NEW_COORDINATOR: already logged in as {username}, resending TokenVerified");
                self.reattach_home(replier, username);
                self.replay_correspondence_post(replier);
            }
            return;
        }
        let FrontendRequest { message: frontend_msg, expected_game_id } = match serde_json::from_str(&message.contents) {
            Ok(message) => message,
            Err(error) => {
                log::warn!("malformed frontend message at {}:{}", error.line(), error.column());
                self.send(replier, &BackendMessage::ErrorMsg { message: "malformed message from frontend".into() });
                return;
            }
        };
        let expected_game_id = expected_game_id.as_deref();
        if matches!(&frontend_msg, FrontendMessage::SaveToken { .. }) {
            log::debug!("frontend message: SaveToken");
        } else {
            log::debug!("frontend message: {frontend_msg:?}");
        }
        match frontend_msg {
            FrontendMessage::StartLogin { request_id } => self.start_qr_sign_in(replier, request_id).await,
            FrontendMessage::CancelLogin { request_id } => self.stop_sign_in(request_id).await,
            FrontendMessage::CompleteSignIn { request_id } => self.complete_sign_in(replier, request_id).await,
            FrontendMessage::RetryAuthentication => {
                if self.client.is_none() {
                    self.check_saved_sign_in(replier);
                }
            }
            FrontendMessage::SaveToken { token, request_id } => self.start_token_sign_in(replier, token, request_id).await,
            FrontendMessage::RequestHome { request_id, games_only, replay_cached } => {
                self.start_home_refresh(replier, request_id, games_only, replay_cached).await;
            }
            FrontendMessage::RequestHomeRatings { request_id, replay_cached } => {
                self.start_home_ratings(replier, Some(request_id), replay_cached).await;
            }
            FrontendMessage::ResumeGame { game_id } => self.handle_resume_game(replier, game_id).await,
            FrontendMessage::RequestBoardSnapshot { game_id } => {
                if !self.send_cached_board(replier, &game_id).await {
                    let finished = self.game_stream.as_ref().filter(|stream| stream.game_id == game_id)
                        .and_then(|stream| stream.finished_board.get());
                    if let Some(json) = finished {
                        send_json_locked(replier, &self.write_lock, json);
                    }
                }
            }
            FrontendMessage::LeaveGame { game_id } => {
                if self.game_stream.as_ref().is_some_and(|stream| stream.game_id == game_id) {
                    self.leave_game_stream().await;
                }
            }
            FrontendMessage::CreateSeek {
                minutes, limit_seconds, increment, days, rated, color, rating_range, variant, request_id,
            } => {
                self.start_match_request(replier, MatchRequest {
                    kind: MatchKind::Seek { rated, color, rating_range }, minutes, limit_seconds, increment, days,
                    variant, request_id,
                }).await;
            }
            FrontendMessage::CreateChallenge {
                username, minutes, limit_seconds, increment, days, rated, color, fen, variant, request_id,
            } => {
                self.start_match_request(replier, MatchRequest {
                    kind: MatchKind::Direct { username, rated, color, fen }, minutes, limit_seconds, increment, days,
                    variant, request_id,
                }).await;
            }
            FrontendMessage::ChallengeAi { level, minutes, limit_seconds, increment, days, color, fen, variant, request_id } => {
                self.start_match_request(replier, MatchRequest {
                    kind: MatchKind::Computer { level, color: color.unwrap_or_else(|| "random".into()), fen },
                    minutes, limit_seconds, increment, days, variant, request_id,
                }).await;
            }
            FrontendMessage::CancelMatch { request_id } => self.release_match_request(request_id).await,
            FrontendMessage::MakeMove { request } => {
                self.handle_make_move(replier, expected_game_id, request).await
            }
            FrontendMessage::Resign { request_id } => {
                let request = GameActionRequest::new(GameAction::Resign, request_id);
                self.start_game_action(replier, request, expected_game_id, None, |client, game_id| async move {
                    client.resign(&game_id).await
                })
                .await;
            }
            FrontendMessage::DrawAction { request: offer } => {
                let request = GameActionRequest::new(GameAction::Draw, offer.request_id);
                self.start_game_action(replier, request, expected_game_id, Some(offer), move |client, game_id| async move {
                    client.draw(&game_id, offer.accept).await
                })
                .await;
            }
            FrontendMessage::TakebackAction { request: offer } => {
                let request = GameActionRequest::new(GameAction::Takeback, offer.request_id);
                self.start_game_action(replier, request, expected_game_id, Some(offer), move |client, game_id| async move {
                    client.takeback(&game_id, offer.accept).await
                })
                .await;
            }
            FrontendMessage::Abort { request_id } => {
                let request = GameActionRequest::new(GameAction::Abort, request_id);
                self.start_game_action(replier, request, expected_game_id, None, |client, game_id| async move {
                    client.abort(&game_id).await
                })
                .await;
            }
            FrontendMessage::Berserk { request_id } => {
                let request = GameActionRequest::new(GameAction::Berserk, request_id);
                self.start_game_action(replier, request, expected_game_id, None, |client, game_id| async move {
                    client.berserk(&game_id).await
                })
                .await;
            }
            FrontendMessage::AddTime { seconds, request_id } => {
                let request = GameActionRequest { action: GameAction::AddTime, request_id, seconds: Some(seconds) };
                self.start_game_action(replier, request, expected_game_id, None, move |client, game_id| async move {
                    client.add_time(&game_id, seconds).await
                })
                .await;
            }
            FrontendMessage::ClaimVictory { request_id } => {
                let request = GameActionRequest::new(GameAction::ClaimVictory, request_id);
                self.start_game_action(replier, request, expected_game_id, None, |client, game_id| async move {
                    client.claim_victory(&game_id).await
                })
                .await;
            }
            #[cfg(feature = "test-endpoint")]
            FrontendMessage::SimulateSleep { milliseconds } => crate::boot_clock::simulate_sleep(Duration::from_millis(milliseconds)),
            FrontendMessage::ClaimDraw { request_id } => {
                let request = GameActionRequest::new(GameAction::ClaimDraw, request_id);
                self.start_game_action(replier, request, expected_game_id, None, |client, game_id| async move {
                    client.claim_draw(&game_id).await
                })
                .await;
            }
            FrontendMessage::SendChat { game_id, text } => self.start_chat(replier, game_id, text),
            FrontendMessage::RequestChallenges { replay_cached } => self.queue_challenge_refresh(replier, replay_cached),
            FrontendMessage::AcceptChallenge { id, request_id } => {
                self.start_challenge_action(replier, ChallengeRequest {
                    challenge_id: id, request_id, action: ChallengeAction::Accept,
                }).await;
            }
            FrontendMessage::DeclineChallenge { id, request_id } => {
                self.start_challenge_action(replier, ChallengeRequest {
                    challenge_id: id, request_id, action: ChallengeAction::Decline,
                }).await;
            }
            FrontendMessage::CancelChallenge { id, request_id } => {
                self.start_challenge_action(replier, ChallengeRequest {
                    challenge_id: id, request_id, action: ChallengeAction::Withdraw,
                }).await;
            }
            FrontendMessage::RequestSettings => self.handle_request_settings(replier),
            FrontendMessage::SaveSettings {
                request_id,
                dark_mode,
                auto_queen,
                auto_queen_promotion,
                confirm_moves,
                move_confirmation,
                minimal_highlights,
                premoves_enabled,
                live_clock_enabled,
                board_theme,
                piece_set,
                show_coordinates,
                show_captured_pieces,
                highlight_last_move,
                confirm_resign,
            } => {
                self.handle_save_settings(
                    replier,
                    request_id,
                    crate::settings::AppSettings {
                        dark_mode: dark_mode.unwrap_or_else(|| crate::settings::load(&self.settings_path).dark_mode),
                        auto_queen: crate::settings::AutoQueen::resolve(auto_queen.as_deref(), auto_queen_promotion)
                            .unwrap_or_else(|| crate::settings::load(&self.settings_path).auto_queen),
                        // A bad or missing choice keeps the saved one rather
                        // than switching confirmation on or off unasked.
                        confirm_moves: crate::settings::ConfirmMoves::resolve(confirm_moves.as_deref(), move_confirmation)
                            .unwrap_or_else(|| crate::settings::load(&self.settings_path).confirm_moves),
                        minimal_highlights,
                        premoves_enabled,
                        live_clock_enabled,
                        board_theme,
                        piece_set,
                        show_coordinates,
                        show_captured_pieces,
                        highlight_last_move,
                        confirm_resign,
                    },
                )
            }
            FrontendMessage::LogOut => self.handle_log_out(replier).await,
            FrontendMessage::RequestAppInfo => {
                self.send(replier, &BackendMessage::AppInfo { version: APP_VERSION.into() });
            }
            FrontendMessage::RequestGameHistory { request_id, rated, speed, color, cursor } => {
                self.start_game_history(replier, request_id, GameHistoryFilters { rated, speed, color }, cursor).await
            }
            FrontendMessage::CancelGameHistory { request_id } => {
                cancel_game_request(&mut self.history_load, request_id).await;
            }
            FrontendMessage::RequestPgnExport { game_id, request_id } => {
                self.start_pgn_export(replier, game_id, request_id).await;
            }
            FrontendMessage::CancelPgnExport { request_id } => {
                cancel_game_request(&mut self.pgn_export, request_id).await;
            }
            FrontendMessage::CreateOpenChallenge { minutes, limit_seconds, increment, rated, variant, request_id } => {
                self.start_match_request(replier, MatchRequest {
                    kind: MatchKind::Open { rated }, minutes, limit_seconds, increment, days: None, variant, request_id,
                }).await;
            }
            FrontendMessage::RequestGameMoves {
                game_id, request_id, requires_initial_fen, expected_initial_fen, expected_line_hash,
                retry_from_request_id, local_archive_only,
            } => {
                self.start_game_review_export(
                    replier, game_id, request_id, ReviewReplayProof {
                        requires_initial_fen, expected_initial_fen, expected_line_hash,
                    }, retry_from_request_id, local_archive_only,
                ).await
            }
            FrontendMessage::CancelGameReview { request_id, retain_archive } => {
                self.cancel_game_review(request_id, retain_archive).await;
            }
            FrontendMessage::RequestReviewVariations { review_id } => {
                self.handle_load_variations(replier, review_id);
            }
            FrontendMessage::SaveReviewVariations { review_id, request_id, variations } => {
                self.handle_save_variations(replier, review_id, request_id, variations);
            }
            FrontendMessage::RequestCloudEvaluation { fen, request_id, review_id } => {
                self.queue_cloud_evaluation(replier, fen, request_id, review_id).await
            }
            FrontendMessage::CancelCloudEvaluations { review_id } => {
                if self.cloud_evaluations.as_ref().is_some_and(|queue| queue.review_id == Some(review_id)) {
                    self.stop_cloud_evaluations().await;
                }
            }
            FrontendMessage::RequestOpeningExplorer { request } => {
                self.start_opening_explorer(replier, request).await;
            }
            FrontendMessage::CancelOpeningExplorer { review_id } => {
                if self.review_scope.as_ref().is_some_and(|scope| scope.review_id == review_id) {
                    stop_task(&mut self.opening_explorer).await;
                }
            }
            FrontendMessage::RequestAnalysisPosition { fen, request_id } => {
                self.handle_request_analysis_position(replier, fen, request_id)
            }
            FrontendMessage::MakeAnalysisMove { fen, from, to, promotion, request_id } => {
                self.handle_make_analysis_move(replier, fen, from, to, promotion, request_id)
            }
        }
    }
}

fn ratings_from_perfs(perfs: Option<Perfs>) -> Vec<RatingSummary> {
    let Some(perfs) = perfs else { return Vec::new() };
    [
        ("ultraBullet", perfs.ultra_bullet),
        ("bullet", perfs.bullet),
        ("blitz", perfs.blitz),
        ("rapid", perfs.rapid),
        ("classical", perfs.classical),
        ("correspondence", perfs.correspondence),
        ("chess960", perfs.chess960),
    ]
    .into_iter()
    .filter_map(|(speed, perf)| {
        let perf = perf?;
        (perf.games > 0).then_some(RatingSummary {
            speed: speed.to_string(),
            rating: perf.rating,
            provisional: perf.provisional,
        })
    })
    .collect()
}

fn history_game_to_summary(game: HistoryGame, my_id: &str) -> Option<HistoryGameSummary> {
    let color = match game.players.perspective(my_id) {
        ParticipantPerspective::Known(color) => Some(color),
        ParticipantPerspective::Unverified => None,
        ParticipantPerspective::Foreign => return None,
    };
    let your_color = color.map(|color| color.fold_wb("white", "black"));
    let you = color.map(|color| game.players.player(color));
    let opponent = color.map(|color| game.players.player(color.other()));
    let opponent_name = opponent.and_then(|player| player.archive_name());
    let (result, termination) = game.history_outcome(color);
    let rating_diff = you.and_then(|player| player.rating_diff)
        .filter(|_| game.rated != Some(false) && !game.status.is_aborted());
    let your_analysis = you.and_then(|player| player.analysis.as_ref()).map(Into::into);
    let review_supported = game.variant.as_deref().map(crate::game::rules::supports_variant);
    // A game has one kind of time control. Should an export carry both, the
    // real-time clock is the one Lichess plays and names.
    let days_per_turn = game.days_per_turn.filter(|_| game.clock.is_none());
    Some(HistoryGameSummary {
        game_id: game.id?,
        opponent_name,
        opponent_rating: opponent.and_then(|player| player.rating),
        opponent_provisional: opponent.is_some_and(|player| player.rating.is_some() && player.provisional == Some(true)),
        your_color,
        result,
        termination,
        rating_diff,
        your_analysis,
        rated: game.rated,
        variant: game.variant,
        review_supported,
        speed: game.speed,
        opening_name: game.opening.map(|o| o.name),
        created_at_ms: game.created_at,
        clock_initial_seconds: game.clock.map(|clock| clock.initial),
        clock_increment_seconds: game.clock.map(|clock| clock.increment),
        days_per_turn,
    })
}

#[cfg(test)]
mod retry_wait_tests {
    use super::*;
    use wiremock::matchers::{header, method, path};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    // Two answers in flight: a 429's wait, then a 503 naming 5 seconds. The
    // shorter does not cut the longer short, and says so; a longer one
    // replaces it.
    #[test]
    fn a_shorter_wait_does_not_cut_a_longer_one_short() {
        use ReadWaitReason::{RateLimited, Unavailable};
        let cooldown = HeaderRetryCooldown::default();
        assert_eq!(cooldown.set(RetryWait::new(Duration::from_secs(60), RateLimited)), (Duration::from_secs(60), RateLimited));
        let (kept, reason) = cooldown.set(RetryWait::new(Duration::from_secs(5), Unavailable));
        assert!(kept > Duration::from_secs(55) && reason == RateLimited, "{kept:?} {reason:?}");
        assert_eq!(cooldown.remaining_with_reason().map(|(_, reason)| reason), Some(RateLimited));
        assert_eq!(cooldown.set(RetryWait::new(Duration::from_secs(600), Unavailable)), (Duration::from_secs(600), Unavailable));
    }

    #[tokio::test]
    async fn shared_export_cooldown_keeps_the_longer_wait_and_expires_at_the_deadline() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());

        use ReadWaitReason::{RateLimited, Unavailable};
        for (status, pgn_first, header_value, expected) in [
            (429, true, Some("120"), Some((120, RateLimited))),
            (429, false, Some("120"), Some((120, RateLimited))),
            (429, false, Some("20"), Some((60, RateLimited))),
            (429, true, Some("invalid"), Some((60, RateLimited))),
            (429, false, None, Some((60, RateLimited))),
            (503, true, Some("120"), Some((120, Unavailable))),
            (503, false, Some("20"), Some((20, Unavailable))),
            (503, false, None, None),
            (503, true, Some("invalid"), None),
            (503, false, Some("0"), None),
        ] {
            let game = PgnGameId::parse("testgame".into()).unwrap();
            let accept = if pgn_first { "application/x-chess-pgn" } else { "application/json" };
            let template = ResponseTemplate::new(status);
            let response = match header_value {
                Some(value) => template.insert_header("Retry-After", value),
                None => template,
            };
            let mock = Mock::given(method("GET")).and(path("/game/export/testgame")).and(header("Accept", accept))
                .respond_with(response).expect(1).mount_as_scoped(&server).await;
            let error = if pgn_first {
                client.export_pgn(game).await.err().unwrap()
            } else {
                client.export_game(game.as_str()).await.unwrap_err()
            };
            drop(mock);
            let cooldown = Mutex::new(None);
            let Some((expected, expected_reason)) = expected else {
                assert!(matches!(request_game_export(&cooldown, std::future::ready(Err::<(), _>(error))).await,
                    Err(GameExportFailure::Request(_))));
                assert!(request_game_export(&cooldown, std::future::ready(Ok(()))).await.is_ok());
                continue;
            };
            tokio::time::pause();
            let result = request_game_export(&cooldown, std::future::ready(Err::<(), _>(error))).await;
            assert!(matches!(result, Err(GameExportFailure::CoolingDown { remaining, reason })
                if remaining.as_secs() == expected && reason == expected_reason));
            tokio::time::advance(Duration::from_millis(expected * 1000 - 1)).await;
            let still_blocked: Result<(), GameExportFailure> = request_game_export(&cooldown, async {
                panic!("cooldown polled the follow-up request");
            }).await;
            assert!(matches!(still_blocked, Err(GameExportFailure::CoolingDown { remaining, reason })
                if remaining == Duration::from_millis(1) && reason == expected_reason));
            tokio::time::advance(Duration::from_millis(1)).await;
            assert!(request_game_export(&cooldown, std::future::ready(Ok(()))).await.is_ok());
            tokio::time::resume();
        }
    }

    #[test]
    fn retry_wait_rounds_up_and_fits_a_javascript_number() {
        assert_eq!(retry_wait_ms(Duration::ZERO), 1);
        assert_eq!(retry_wait_ms(Duration::from_micros(1001)), 2);
        assert_eq!(retry_wait_ms(Duration::from_secs(5_000_000)), 5_000_000_000);
        assert_eq!(retry_wait_ms(Duration::from_secs(u64::MAX)), (1u64 << 53) - 1);
        assert!(matches!(history_wait_reply(Some(42), Duration::from_secs(5_000_000), ReadWaitReason::RateLimited),
            BackendMessage::GameHistoryFailed { request_id: 42, retry_after_ms: Some(5_000_000_000), .. }));
    }

    #[tokio::test]
    async fn challenge_list_coalesces_queued_refreshes_at_the_retry_deadline() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        use ReadWaitReason::{RateLimited, Unavailable};
        for (status, hint, expected, reason) in [
            (429, "120", 120, RateLimited),
            (503, "4", 4, Unavailable),
            // A wait past an hour is taken as an hour.
            (503, "18446744073709551615", 3600, Unavailable),
        ] {
            let mock = Mock::given(method("GET")).and(path("/api/challenge"))
                .respond_with(ResponseTemplate::new(status).insert_header("Retry-After", hint))
                .expect(1).mount_as_scoped(&server).await;
            let error = client.get_challenges().await.unwrap_err();
            drop(mock);

            tokio::time::pause();
            let cooldown = HeaderRetryCooldown::default();
            assert_eq!(cooldown.start_wait(&error), Some((Duration::from_secs(expected), reason)));
            let (send, mut receive) = mpsc::channel(1);
            {
                let scheduled = wait_for_challenge_refresh(&cooldown, &mut receive, true);
                tokio::pin!(scheduled);
                assert!(futures_util::poll!(&mut scheduled).is_pending());
                send.try_send(()).unwrap();
                assert!(send.try_send(()).is_err());
                tokio::time::advance(Duration::from_millis(expected * 1000 - 1)).await;
                assert!(futures_util::poll!(&mut scheduled).is_pending());
                assert_eq!(cooldown.remaining(), Some(Duration::from_millis(1)));
                tokio::time::advance(Duration::from_millis(1)).await;
                assert!(cooldown.remaining().is_none());
                // Tokio rounds a sleep up to its next millisecond tick.
                assert!(tokio::time::timeout(Duration::from_millis(2), &mut scheduled).await.unwrap());
            }
            assert!(matches!(receive.try_recv(), Err(mpsc::error::TryRecvError::Empty)));
            send.try_send(()).unwrap();
            assert!(wait_for_challenge_refresh(&cooldown, &mut receive, false).await);
            tokio::time::resume();
        }
    }
}

#[cfg(test)]
mod cloud_evaluation_tests {
    use super::{CloudEvaluationRequest, HeaderRetryCooldown, LichessBackend, LichessClient, CLOUD_RATE_LIMIT_MESSAGE};
    use serde_json::json;
    use std::time::Duration;
    use wiremock::matchers::{method, path, query_param};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    #[tokio::test]
    async fn cloud_evaluation_publishes_only_playable_scored_lines() {
        let server = MockServer::start().await;
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let cooldown = HeaderRetryCooldown::default();
        let cases = [
            (json!({"moves": "e2e4"}), "CloudEvaluationFailed"),
            (json!({"cp": 22, "mate": -2, "moves": "e2e4"}), "CloudEvaluationFailed"),
            (json!({"cp": 22, "moves": "  "}), "CloudEvaluationFailed"),
            (json!({"mate": 0, "moves": "e2e4"}), "CloudEvaluationFailed"),
            (json!({"cp": 22, "moves": "e2e5"}), "CloudEvaluationFailed"),
            (json!({"cp": 0, "moves": "e2e4"}), "CloudEvaluation"),
            (json!({"mate": 2, "moves": "e2e4"}), "CloudEvaluation"),
            (json!({"mate": -2, "moves": "e2e4"}), "CloudEvaluation"),
        ];
        for (pv, expected) in cases {
            let _mock = Mock::given(method("GET"))
                .and(path("/api/cloud-eval"))
                .and(query_param("fen", start))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                    "fen": start, "depth": 23, "knodes": 34, "pvs": [pv],
                })))
                .expect(1)
                .mount_as_scoped(&server)
                .await;
            let request = CloudEvaluationRequest { requested_fen: start.into(), request_id: Some(27) };
            let reply = serde_json::to_value(LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await).unwrap();
            assert_eq!(reply["type"], expected, "{pv}");
            assert_eq!(reply["request_id"], 27);
            assert_eq!(reply["requested_fen"], start);
            assert!(reply.get("retry_after_ms").is_none());
            if expected == "CloudEvaluation" {
                assert_eq!(reply["evaluation"]["eval_cp"], pv["cp"]);
                assert_eq!(reply["evaluation"]["mate_in"], pv["mate"]);
                assert_eq!(reply["evaluation"]["best_line"], json!(["e4"]));
                // The board arrow's squares for the line's first move.
                assert_eq!(reply["evaluation"]["best_move"], "e2e4");
            } else {
                assert!(reply.get("evaluation").is_none());
                if pv["moves"] == "e2e5" {
                    assert_eq!(reply["message"], "Invalid cloud best line. Try again.");
                }
            }
        }
    }

    // Lichess's own answers, castling as king takes rook (e1h1).
    #[tokio::test]
    async fn real_cloud_answers_publish_their_lines() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let cooldown = HeaderRetryCooldown::default();
        let cases = [
            ("r1bqk2r/ppp2ppp/2np1n2/2b1p3/2B1P3/2PP1N2/PP3PPP/RNBQK2R w KQkq - 0 6",
                json!({"moves": "e1h1 e8h8 f1e1 a7a5 c1g5 h7h6 g5h4 c5a7 b1a3 g7g5", "cp": 18})),
            ("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
                json!({"moves": "e7e5 g1f3 b8c6 f1b5 g8f6 e1h1 f6e4 f1e1 e4d6 f3e5", "cp": 18})),
            ("8/8/8/8/8/5k2/8/4K2q w - - 0 1",
                json!({"moves": "e1d2 h1h4 d2c3 f3e2 c3b2 h4b4 b2c2 e2e3 c2c1 e3d3", "mate": -6})),
        ];
        let mut replies = Vec::new();
        for (fen, pv) in cases {
            let _mock = Mock::given(method("GET"))
                .and(path("/api/cloud-eval"))
                .and(query_param("fen", fen))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                    "fen": fen, "knodes": 2216040, "depth": 50, "pvs": [pv],
                })))
                .expect(1)
                .mount_as_scoped(&server)
                .await;
            let request = CloudEvaluationRequest { requested_fen: fen.into(), request_id: Some(1) };
            replies.push(serde_json::to_value(LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await).unwrap());
        }
        for reply in &replies {
            assert_eq!(reply["type"], "CloudEvaluation", "{reply}");
        }
        let castle = &replies[0]["evaluation"];
        assert_eq!(castle["best_move"], "e1g1", "the arrow goes to the king's square: {castle}");
        assert_eq!(castle["best_line"], json!(["O-O", "O-O", "Re1", "a5", "Bg5", "h6", "Bh4", "Ba7", "Na3", "g5"]), "{castle}");
        let ruy = &replies[1]["evaluation"];
        assert_eq!(ruy["best_line"], json!(["e5", "Nf3", "Nc6", "Bb5", "Nf6", "O-O", "Nxe4", "Re1", "Nd6", "Nxe5"]), "{ruy}");
        let mate = &replies[2]["evaluation"];
        assert_eq!((&mate["mate_in"], &mate["best_move"]), (&json!(-6), &json!("e1d2")), "{mate}");
        assert_eq!(mate["best_line"].as_array().map(Vec::len), Some(10), "{mate}");
    }

    #[tokio::test]
    async fn cloud_lookup_errors_return_a_short_retry_notice() {
        let server = MockServer::start().await;
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let cooldown = HeaderRetryCooldown::default();
        for response in [
            ResponseTemplate::new(503).set_body_json(json!({"error": "Upstream lookup failed"})),
            ResponseTemplate::new(200).set_body_string("invalid JSON"),
        ] {
            let _mock = Mock::given(method("GET"))
                .and(path("/api/cloud-eval"))
                .and(query_param("fen", fen))
                .respond_with(response)
                .expect(1)
                .mount_as_scoped(&server)
                .await;
            let request = CloudEvaluationRequest { requested_fen: fen.into(), request_id: Some(29) };
            let reply = LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await;
            assert_eq!(serde_json::to_value(reply).unwrap(), json!({
                "type": "CloudEvaluationFailed", "request_id": 29, "requested_fen": fen,
                "message": "Could not load cloud evaluation. Try again.",
            }));
            assert!(cooldown.remaining().is_none());
        }
    }

    #[tokio::test]
    async fn cloud_evaluation_of_checkmate_or_stalemate_has_no_playable_line() {
        let server = MockServer::start().await;
        // Every case is answered on the tablet: nothing reaches Lichess.
        let _never = Mock::given(method("GET")).and(path("/api/cloud-eval"))
            .respond_with(ResponseTemplate::new(500))
            .expect(0)
            .mount_as_scoped(&server)
            .await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let cooldown = HeaderRetryCooldown::default();
        for fen in ["7k/6Q1/5K2/8/8/8/8/8 b - - 0 1", "8/8/8/8/8/5k2/6q1/7K w - - 0 1", "7k/5K2/6Q1/8/8/8/8/8 b - - 0 1"] {
            let request = CloudEvaluationRequest { requested_fen: fen.into(), request_id: Some(28) };
            let reply = serde_json::to_value(LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await).unwrap();
            assert_eq!(reply, json!({"type": "CloudEvaluationUnavailable", "request_id": 28, "requested_fen": fen}));
        }
        // A position the board cannot read is refused, not guessed at.
        let request = CloudEvaluationRequest { requested_fen: "not a position".into(), request_id: Some(28) };
        let reply = serde_json::to_value(LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await).unwrap();
        assert_eq!(reply, json!({
            "type": "CloudEvaluationFailed", "request_id": 28, "requested_fen": "not a position",
            "message": "Could not read this position.",
        }));
        drop(_never);

        // An answer with no line at all has nothing to show either.
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        let _mock = Mock::given(method("GET"))
            .and(path("/api/cloud-eval"))
            .and(query_param("fen", start))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"fen": start, "depth": 23, "knodes": 34, "pvs": []})))
            .expect(1)
            .mount_as_scoped(&server)
            .await;
        let request = CloudEvaluationRequest { requested_fen: start.into(), request_id: Some(28) };
        let reply = serde_json::to_value(LichessBackend::fetch_cloud_evaluation(&client, request, &cooldown).await).unwrap();
        assert_eq!(reply, json!({"type": "CloudEvaluationUnavailable", "request_id": 28, "requested_fen": start}));
    }

    #[tokio::test]
    async fn cloud_cooldown_reports_the_remaining_wait_and_resumes_after_expiry() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        let after_e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1";
        for (status, hint, wait_ms, message) in [
            (429, "120", 120_000, CLOUD_RATE_LIMIT_MESSAGE),
            (503, "4", 4_000, "Lichess cloud evaluations are temporarily unavailable."),
        ] {
            let server = MockServer::start().await;
            for (fen, response) in [
                (start, ResponseTemplate::new(status).insert_header("Retry-After", hint)),
                (after_e4, ResponseTemplate::new(404)),
            ] {
                Mock::given(method("GET"))
                    .and(path("/api/cloud-eval"))
                    .and(query_param("fen", fen))
                    .respond_with(response)
                    .expect(1)
                    .mount(&server)
                    .await;
            }
            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            let cooldown = HeaderRetryCooldown::default();
            let fetch = |id, fen: &str| {
                LichessBackend::fetch_cloud_evaluation(
                    &client,
                    CloudEvaluationRequest { requested_fen: fen.to_owned(), request_id: Some(id) },
                    &cooldown,
                )
            };

            let limited = serde_json::to_value(fetch(1, start).await).unwrap();
            assert_eq!(limited["type"], "CloudEvaluationFailed");
            assert_eq!(limited["retry_after_ms"], wait_ms);
            assert_eq!(limited["message"], message);

            tokio::time::pause();
            let remaining = cooldown.remaining().unwrap();
            tokio::time::advance(remaining - Duration::from_millis(1)).await;
            let blocked = serde_json::to_value(fetch(2, after_e4).await).unwrap();
            assert_eq!(blocked["type"], "CloudEvaluationFailed");
            assert_eq!(blocked["request_id"], 2);
            assert_eq!(blocked["requested_fen"], after_e4);
            assert_eq!(blocked["retry_after_ms"], 1);
            assert_eq!(blocked["message"], message);

            tokio::time::advance(Duration::from_millis(1)).await;
            tokio::time::resume();
            let resumed = serde_json::to_value(fetch(3, after_e4).await).unwrap();
            assert_eq!(resumed["type"], "CloudEvaluationUnavailable");
            assert_eq!(resumed["request_id"], 3);
            assert!(resumed.get("retry_after_ms").is_none());
            server.verify().await;
        }
    }
}

#[cfg(test)]
mod connectivity_tests {
    use super::{connectivity_message, wifi_link_state_at};

    #[test]
    fn sign_in_says_whether_the_link_or_lichess_is_down() {
        assert_eq!(connectivity_message(true, Some(true)), None);
        assert_eq!(connectivity_message(true, None), None);
        assert_eq!(connectivity_message(false, Some(false)).as_deref(), Some("Wi-Fi is disconnected"));
        assert_eq!(connectivity_message(false, Some(true)).as_deref(), Some("Can't reach Lichess"));
        assert_eq!(connectivity_message(false, None).as_deref(), Some("Can't reach Lichess"));
    }

    #[test]
    fn wifi_link_state_distinguishes_connected_and_disconnected_interfaces() {
        let root = std::env::temp_dir().join(format!(
            "remarkable-lichess-network-test-{}",
            std::process::id()
        ));
        let interface = root.join("wlan0");
        std::fs::create_dir_all(interface.join("wireless")).unwrap();
        std::fs::write(interface.join("operstate"), "down\n").unwrap();
        std::fs::write(interface.join("carrier"), "0\n").unwrap();
        assert_eq!(wifi_link_state_at(&root), Some(false));

        std::fs::write(interface.join("operstate"), "up\n").unwrap();
        std::fs::write(interface.join("carrier"), "1\n").unwrap();
        assert_eq!(wifi_link_state_at(&root), Some(true));
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn wifi_link_state_is_unknown_without_a_wireless_interface() {
        let root = std::env::temp_dir().join(format!(
            "remarkable-lichess-network-empty-test-{}",
            std::process::id()
        ));
        std::fs::create_dir_all(root.join("eth0")).unwrap();
        assert_eq!(wifi_link_state_at(&root), None);
        std::fs::remove_dir_all(root).unwrap();
    }
}

#[cfg(test)]
mod pending_seek_tests {
    use super::{cancel_game_request, GameRequest};
    use std::sync::Arc;
    use tokio::sync::oneshot;

    #[tokio::test]
    async fn cancellation_releases_only_the_matching_seek() {
        let owner = Arc::new(());
        let task_owner = owner.clone();
        let (started, ready) = oneshot::channel();
        let mut pending = Some(GameRequest {
            request_id: Some(7),
            completion: None,
            task: tokio::spawn(async move {
                let _keep_alive = task_owner;
                started.send(()).unwrap();
                futures_util::future::pending::<()>().await;
            }),
        });
        ready.await.unwrap();
        cancel_game_request(&mut pending, 6).await;
        assert!(pending.is_some());
        assert_eq!(Arc::strong_count(&owner), 2);
        cancel_game_request(&mut pending, 7).await;
        assert!(pending.is_none());
        assert_eq!(Arc::strong_count(&owner), 1);
    }
}

#[cfg(test)]
mod review_packet_tests {
    use super::{encode_review_reply, replay_export, review_move_analysis, BackendMessage, GameExport, MAX_APPLOAD_REPLY_BYTES};
    use serde_json::json;
    use crate::protocol::{GameAnalysisSummary, MoveAnalysis, ReviewGameDetails, ReviewOpponent, ReviewOutcome};

    // An export may leave out the start of a game that has its own, Chess960
    // or From Position: the start the finished board named, proven by its
    // line hash, stands in, whether or not the front end asked for one.
    #[test]
    fn an_export_without_its_own_start_replays_from_the_proven_one() {
        let start = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        let proven = replay_export(Some("chess960"), Some(start), &["e4", "e5", "Ne3"]).unwrap();
        let line_hash = crate::game::replay::review_line_hash(&proven.fens[0], &proven.moves);
        for variant in ["chess960", "fromPosition"] {
            let proof = super::ReviewReplayProof {
                requires_initial_fen: false, expected_initial_fen: Some(proven.fens[0].clone()),
                expected_line_hash: Some(line_hash.clone()),
            };
            let export: GameExport = serde_json::from_value(json!({
                "id": "own00001", "variant": variant, "moves": "e4 e5 Ne3",
            })).unwrap();
            let Ok(verified) = proof.verify(&export) else { panic!("{variant}: the proven start replays") };
            assert_eq!((verified.replay.fens, verified.initial_fen_inferred), (proven.fens.clone(), false), "{variant}");
        }
    }

    #[test]
    fn review_packet_checks_the_encoded_byte_boundary() {
        let mut reply = BackendMessage::GameMoves {
            game_id: "scope001".into(), request_id: Some(1), moves: vec![], fens: vec![String::new()],
            initial_in_check: false, clock_ms: vec![], analysis: vec![], your_color: None,
            line_hash: "b".repeat(64),
            initial_fen_inferred: Some(true),
            archive_retained: false,
            archive_opponent: None,
            archive_analysis: None,
            opponent_analysis: None,
            archive_details: None,
            archive_rated: Some(false), rating_diff: None, archive_outcome: None,
            archive_in_progress: false,
            variation_storage: Some(true),
        };
        let overhead = serde_json::to_string(&reply).unwrap().len();
        let BackendMessage::GameMoves { fens, .. } = &mut reply else { unreachable!() };
        fens[0] = "a".repeat(MAX_APPLOAD_REPLY_BYTES - overhead);
        let encoded = encode_review_reply(&mut reply).unwrap();
        assert_eq!(encoded.len(), MAX_APPLOAD_REPLY_BYTES);
        let mut with_hint = reply.clone();
        let BackendMessage::GameMoves { archive_retained, .. } = &mut with_hint else { unreachable!() };
        *archive_retained = true;
        assert_eq!(encode_review_reply(&mut with_hint).as_deref(), Some(encoded.as_str()));
        assert!(encoded.contains(r#""archive_rated":false"#));
        assert!(encoded.contains(r#""initial_fen_inferred":true"#));
        let BackendMessage::GameMoves { archive_outcome, your_color, .. } = &mut reply else { unreachable!() };
        *your_color = Some("black");
        *archive_outcome = Some(ReviewOutcome {
            result: Some("loss"), termination: "Resignation".into(),
            termination_unspecified: false, draw_compatible: None, unidentified_sides: None,
        });
        let mut outcome_only = reply.clone();
        let BackendMessage::GameMoves { your_color, .. } = &mut outcome_only else { unreachable!() };
        *your_color = None;
        let extra = serde_json::to_string(&outcome_only).unwrap().len() - MAX_APPLOAD_REPLY_BYTES;
        let mut with_room_for_outcome = reply.clone();
        let BackendMessage::GameMoves { fens, .. } = &mut with_room_for_outcome else { unreachable!() };
        fens[0].truncate(MAX_APPLOAD_REPLY_BYTES - overhead - extra);
        let prioritized = encode_review_reply(&mut with_room_for_outcome).unwrap();
        assert_eq!(prioritized.len(), MAX_APPLOAD_REPLY_BYTES);
        assert!(prioritized.contains("archive_outcome"));
        assert!(!prioritized.contains("your_color"));
        let exact = encode_review_reply(&mut reply).unwrap();
        assert_eq!(exact.len(), MAX_APPLOAD_REPLY_BYTES);
        assert!(!exact.contains("archive_outcome"));
        assert!(!exact.contains("your_color"));
        assert!(exact.contains(r#""initial_fen_inferred":true"#));
        assert!(exact.contains(r#""line_hash":"#));
        let BackendMessage::GameMoves { fens, .. } = &mut reply else { unreachable!() };
        fens[0].push('é');
        assert!(encode_review_reply(&mut reply).is_none());
    }

    #[test]
    fn review_analysis_keeps_a_best_move_only_where_it_is_legal() {
        let export: GameExport = serde_json::from_value(json!({
            "id": "abcd1234", "moves": "e4 e5 Qh5 Nc6",
            "analysis": [
                {"eval": 20, "best": "d2d4"},
                {"eval": 30, "best": "e2e4"},
                {"eval": -80, "best": "e1g1", "judgment": {"name": "Inaccuracy", "comment": "Inaccuracy. Nf3 was best."}},
                {"eval": 0, "best": "g8f6", "judgment": {"name": "Blunder", "comment": "Blunder. g6 was best."}},
                {"eval": 0, "best": "a2a4"}
            ]
        })).unwrap();
        let replay = replay_export(None, None, &["e4", "e5", "Qh5", "Nc6"]).unwrap();
        let analysis = review_move_analysis(&export.analysis, &replay.fens, replay.moves.len());
        // Ply 1 moves from the square 1. e4 emptied and ply 2 castles through
        // its own pieces: neither is drawn. The fifth entry has no ply.
        let best: Vec<_> = analysis.iter().map(|entry| entry.best.as_deref()).collect();
        assert_eq!(best, [Some("d2d4"), None, None, Some("g8f6")]);
        assert_eq!(analysis[2].judgment.as_deref(), Some("Inaccuracy"));
        assert_eq!(analysis[3].judgment_comment.as_deref(), Some("Blunder. g6 was best."));
        let json = serde_json::to_string(&analysis).unwrap();
        assert_eq!(json.matches(r#""best":"#).count(), 2);
    }

    #[test]
    fn review_analysis_replays_lichess_lines_for_judged_moves() {
        let export: GameExport = serde_json::from_value(json!({
            "id": "abcd1234", "moves": "e4 e5 Qh5 Nc6",
            "analysis": [
                {"eval": 20, "best": "d2d4", "variation": "d4 d5"},
                {"eval": 30, "best": "c7c5", "variation": "c5 Nf3", "judgment": {"name": "Inaccuracy"}},
                {"eval": -80, "best": "g1f3", "variation": "Nf3 Nc6 Bb5 Kd7 Ke2", "judgment": {"name": "Mistake"}},
                {"eval": 300, "best": "g7g6", "variation": "Nf6 Qxf7#", "judgment": {"name": "Blunder"}}
            ]
        })).unwrap();
        let replay = replay_export(None, None, &["e4", "e5", "Qh5", "Nc6"]).unwrap();
        let analysis = review_move_analysis(&export.analysis, &replay.fens, replay.moves.len());
        let lines: Vec<_> = analysis.iter().map(|entry| entry.best_line.clone()).collect();
        assert_eq!(lines, [
            // An unjudged move has no line shown, as Lichess shows none.
            None,
            Some(vec!["c5".into(), "Nf3".into()]),
            // Cut where the line stops being legal (the king is not free).
            Some(vec!["Nf3".into(), "Nc6".into(), "Bb5".into()]),
            // A line that does not start with the best move is not Lichess's.
            None,
        ]);
        // A best move not legal there leaves nothing to check the line against.
        let export: GameExport = serde_json::from_value(json!({
            "id": "abcd1234", "moves": "e4",
            "analysis": [{"eval": 20, "best": "e7e5", "variation": "e4 e5", "judgment": {"name": "Inaccuracy"}}]
        })).unwrap();
        let replay = replay_export(None, None, &["e4"]).unwrap();
        let analysis = review_move_analysis(&export.analysis, &replay.fens, replay.moves.len());
        assert_eq!((&analysis[0].best, &analysis[0].best_line), (&None, &None));
    }

    #[test]
    fn review_packet_drops_suggested_lines_then_the_opponents_summary() {
        let line = MoveAnalysis {
            eval_cp: Some(30), mate_in: None, judgment: Some("Inaccuracy".into()),
            judgment_comment: Some("Inaccuracy. d4 was best.".into()), best: Some("d2d4".into()),
            best_line: Some(vec!["d4".into(), "d5".into()]),
        };
        let summary = GameAnalysisSummary {
            inaccuracies: Some(1), mistakes: Some(2), blunders: Some(3), acpl: Some(40), accuracy: Some(80),
        };
        let full = BackendMessage::GameMoves {
            game_id: "scope003".into(), request_id: Some(3), moves: vec!["e4".into()],
            fens: vec![String::new(), "next position".into()], initial_in_check: false, line_hash: "d".repeat(64),
            initial_fen_inferred: None, archive_retained: false, clock_ms: vec![Some(12_345)],
            analysis: vec![line],
            rating_diff: None, your_color: Some("white"),
            archive_opponent: Some(ReviewOpponent { name: Some("Owl".into()), rating: Some(1500), name_is_fallback: false, provisional: false }),
            archive_analysis: Some(summary.clone()), opponent_analysis: Some(summary),
            archive_details: None, archive_rated: Some(true), archive_in_progress: false, archive_outcome: None,
            variation_storage: Some(true),
        };
        let shrink = |reduce: &dyn Fn(&mut BackendMessage)| {
            let mut expected = full.clone();
            reduce(&mut expected);
            let padding = MAX_APPLOAD_REPLY_BYTES - serde_json::to_string(&expected).unwrap().len();
            let mut reply = full.clone();
            for packet in [&mut reply, &mut expected] {
                let BackendMessage::GameMoves { fens, .. } = packet else { unreachable!() };
                fens[0] = "a".repeat(padding);
            }
            assert_eq!(encode_review_reply(&mut reply).unwrap().len(), MAX_APPLOAD_REPLY_BYTES);
            assert_eq!(reply, expected);
        };
        let drop_lines = |reply: &mut BackendMessage| {
            let BackendMessage::GameMoves { analysis, .. } = reply else { unreachable!() };
            analysis[0].best_line = None;
        };
        shrink(&drop_lines);
        shrink(&|reply: &mut BackendMessage| {
            drop_lines(reply);
            let BackendMessage::GameMoves { opponent_analysis, .. } = reply else { unreachable!() };
            *opponent_analysis = None;
        });
    }

    #[test]
    fn review_packet_drops_best_moves_before_captions() {
        let judged = MoveAnalysis {
            eval_cp: Some(30), mate_in: None, judgment: Some("Inaccuracy".into()),
            judgment_comment: Some("Inaccuracy. d4 was best.".into()), best: Some("d2d4".into()), best_line: None,
        };
        let mut reply = BackendMessage::GameMoves {
            game_id: "scope002".into(),
            request_id: Some(2),
            moves: vec!["e4".into()],
            fens: vec![String::new(), "next position".into()],
            initial_in_check: false,
            line_hash: "c".repeat(64),
            initial_fen_inferred: None,
            archive_retained: false,
            clock_ms: vec![Some(12_345)],
            analysis: vec![judged.clone(), MoveAnalysis { best: None, ..judged }],
            rating_diff: None,
            your_color: Some("white"),
            archive_opponent: None,
            archive_analysis: None,
            opponent_analysis: None,
            archive_details: None,
            archive_rated: Some(true),
            archive_in_progress: false,
            archive_outcome: None,
            variation_storage: Some(true),
        };
        let mut expected = reply.clone();
        let BackendMessage::GameMoves { analysis, .. } = &mut expected else { unreachable!() };
        analysis[0].best = None;
        // Exactly full without the arrow: it goes, and the caption, the
        // judgments and the clocks stay.
        let padding = MAX_APPLOAD_REPLY_BYTES - serde_json::to_string(&expected).unwrap().len();
        for packet in [&mut reply, &mut expected] {
            let BackendMessage::GameMoves { fens, .. } = packet else { unreachable!() };
            fens[0] = "a".repeat(padding);
        }
        let json = encode_review_reply(&mut reply).unwrap();
        assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
        assert_eq!(reply, expected);
        assert!(json.contains("Inaccuracy. d4 was best."));
        assert!(!json.contains(r#""best":"#));
    }

    #[test]
    fn review_packet_keeps_the_outcome_at_each_optional_data_reduction() {
        let full = BackendMessage::GameMoves {
            game_id: "scope001".into(),
            request_id: Some(1),
            moves: vec!["d4".into()],
            fens: vec![String::new(), "next position".into()],
            initial_in_check: false,
            line_hash: "b".repeat(64),
            initial_fen_inferred: None,
            archive_retained: false,
            clock_ms: vec![Some(12_345)],
            analysis: vec![MoveAnalysis {
                eval_cp: Some(30), mate_in: None, judgment: Some("Inaccuracy".into()),
                judgment_comment: Some("Développer le cavalier.".into()), best: None, best_line: None,
            }],
            rating_diff: Some(-6),
            your_color: Some("black"),
            archive_opponent: None,
            archive_analysis: None,
            opponent_analysis: None,
            archive_details: None,
            archive_rated: Some(true),
            archive_in_progress: false,
            archive_outcome: Some(ReviewOutcome {
                result: Some("loss"), termination: "Resignation".into(),
                termination_unspecified: false, draw_compatible: None, unidentified_sides: None,
            }),
            variation_storage: Some(true),
        };
        let mut expected = full.clone();
        let padding = MAX_APPLOAD_REPLY_BYTES - serde_json::to_string(&expected).unwrap().len();
        let BackendMessage::GameMoves { fens, .. } = &mut expected else { unreachable!() };
        fens[0] = "a".repeat(padding);
        let mut with_opponent = expected.clone();
        let BackendMessage::GameMoves { archive_opponent, .. } = &mut with_opponent else { unreachable!() };
        *archive_opponent = Some(ReviewOpponent {
            name: Some("Archive Owl".into()), rating: Some(1611), name_is_fallback: false, provisional: false,
        });
        let json = encode_review_reply(&mut with_opponent).unwrap();
        assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
        assert_eq!(with_opponent, expected);

        let summary = GameAnalysisSummary {
            inaccuracies: Some(5), mistakes: Some(0), blunders: Some(1), acpl: Some(35), accuracy: Some(89),
        };
        let mut with_summary = expected.clone();
        let BackendMessage::GameMoves { archive_analysis, .. } = &mut with_summary else { unreachable!() };
        *archive_analysis = Some(summary.clone());
        let json = encode_review_reply(&mut with_summary).unwrap();
        assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
        assert_eq!(with_summary, expected);

        let mut with_room_for_summary = full.clone();
        let BackendMessage::GameMoves { archive_analysis, .. } = &mut with_room_for_summary else { unreachable!() };
        *archive_analysis = Some(summary);
        let padding = MAX_APPLOAD_REPLY_BYTES - serde_json::to_string(&with_room_for_summary).unwrap().len();
        let BackendMessage::GameMoves { fens, .. } = &mut with_room_for_summary else { unreachable!() };
        fens[0] = "a".repeat(padding);
        let mut with_both = with_room_for_summary.clone();
        let BackendMessage::GameMoves { archive_opponent, .. } = &mut with_both else { unreachable!() };
        *archive_opponent = Some(ReviewOpponent {
            name: Some("Archive Owl".into()), rating: Some(1611), name_is_fallback: false, provisional: false,
        });
        let json = encode_review_reply(&mut with_both).unwrap();
        assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
        assert_eq!(with_both, with_room_for_summary);
        let mut with_details = with_room_for_summary.clone();
        let BackendMessage::GameMoves { archive_details, .. } = &mut with_details else { unreachable!() };
        *archive_details = Some(ReviewGameDetails {
            variant: None, speed: Some("blitz".into()),
            opening_name: Some("Réti Opening".into()), created_at_ms: Some(0),
        });
        let json = encode_review_reply(&mut with_details).unwrap();
        assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
        assert_eq!(with_details, with_room_for_summary);

        for (keep_analysis, keep_clocks) in [(true, true), (false, true), (false, false)] {
            let mut expected = full.clone();
            let BackendMessage::GameMoves { analysis, clock_ms, .. } = &mut expected else { unreachable!() };
            if keep_analysis {
                analysis[0].judgment_comment = None;
            } else {
                analysis.clear();
            }
            if !keep_clocks {
                clock_ms.clear();
            }
            let padding = MAX_APPLOAD_REPLY_BYTES - serde_json::to_string(&expected).unwrap().len();
            let with_padding = |mut message| {
                let BackendMessage::GameMoves { fens, .. } = &mut message else { unreachable!() };
                fens[0] = "a".repeat(padding);
                message
            };
            let mut reply = with_padding(full.clone());
            let json = encode_review_reply(&mut reply).unwrap();
            assert_eq!(json.len(), MAX_APPLOAD_REPLY_BYTES);
            assert_eq!(reply, with_padding(expected));
        }
    }
}

#[cfg(test)]
mod history_summary_tests {
    use super::history_game_to_summary;
    use crate::lichess::models::{
        ArchiveClock, ArchiveStatus, GameWinner, GameOpening, GamePlayerUser, GamePlayers, HistoryGame, LightUser,
        PlayerAnalysisSummary,
    };
    use shakmaty::Color;

    fn human(id: &str, name: &str, rating: u32) -> GamePlayerUser {
        human_with_rating_diff(id, name, rating, None)
    }

    fn human_with_rating_diff(id: &str, name: &str, rating: u32, rating_diff: Option<i32>) -> GamePlayerUser {
        GamePlayerUser {
            user: Some(LightUser { id: Some(id.to_string()), name: Some(name.to_string()) }),
            stored_name: None,
            rating: Some(rating),
            ai_level: None,
            rating_diff,
            provisional: None,
            analysis: None,
        }
    }

    fn ai(level: u8, rating: u32) -> GamePlayerUser {
        GamePlayerUser {
            user: None, stored_name: None, rating: Some(rating), ai_level: Some(level), rating_diff: None, provisional: None,
            analysis: None,
        }
    }

    fn human_with_analysis(id: &str, name: &str, rating: u32, summary: PlayerAnalysisSummary) -> GamePlayerUser {
        GamePlayerUser {
            user: Some(LightUser { id: Some(id.to_string()), name: Some(name.to_string()) }),
            stored_name: None,
            rating: Some(rating),
            ai_level: None,
            rating_diff: None,
            provisional: None,
            analysis: Some(summary),
        }
    }

    fn game(white: GamePlayerUser, black: GamePlayerUser) -> HistoryGame {
        game_with_status(white, black, "mate")
    }

    fn game_with_status(white: GamePlayerUser, black: GamePlayerUser, status: &str) -> HistoryGame {
        HistoryGame {
            id: Some("abcd1234".to_string()),
            rated: Some(false),
            variant: Some("standard".to_string()),
            speed: Some("blitz".to_string()),
            status: ArchiveStatus::Name(status.to_string()),
            created_at: Some(1),
            last_move_at: None,
            players: GamePlayers { white, black },
            winner: GameWinner::Color(Color::White),
            opening: Some(GameOpening { name: "Italian Game".to_string() }),
            clock: None,
            days_per_turn: None,
            last_fen: None,
            moves: None,
            initial_fen: None,
        }
    }

    #[test]
    fn history_rows_carry_the_games_own_time_control() {
        let players = || (human("myuser", "MyUser", 1500), human("bob", "Bob", 1480));
        let (white, black) = players();
        let mut blitz = game(white, black);
        blitz.clock = Some(ArchiveClock { initial: 180, increment: 2 });
        let summary = history_game_to_summary(blitz, "myuser").unwrap();
        assert_eq!((summary.clock_initial_seconds, summary.clock_increment_seconds, summary.days_per_turn),
                   (Some(180), Some(2), None));

        let (white, black) = players();
        let mut correspondence = game(white, black);
        correspondence.speed = Some("correspondence".into());
        correspondence.days_per_turn = Some(3);
        let summary = history_game_to_summary(correspondence, "myuser").unwrap();
        assert_eq!((summary.clock_initial_seconds, summary.clock_increment_seconds, summary.days_per_turn),
                   (None, None, Some(3)));

        // An inconsistent export names the clock it was played on.
        let (white, black) = players();
        let mut both = game(white, black);
        both.clock = Some(ArchiveClock { initial: 30, increment: 0 });
        both.days_per_turn = Some(3);
        let summary = history_game_to_summary(both, "myuser").unwrap();
        assert_eq!((summary.clock_initial_seconds, summary.clock_increment_seconds, summary.days_per_turn),
                   (Some(30), Some(0), None));

        let (white, black) = players();
        let summary = history_game_to_summary(game(white, black), "myuser").unwrap();
        assert_eq!((summary.clock_initial_seconds, summary.clock_increment_seconds, summary.days_per_turn),
                   (None, None, None));
    }

    #[test]
    fn a_human_opponent_uses_their_lichess_username() {
        let summary = history_game_to_summary(game(human("myuser", "MyUser", 1500), human("bob", "Bob", 1480)), "myuser").unwrap();
        assert_eq!(summary.opponent_name, Some("Bob".to_string()));
        assert_eq!(summary.opponent_rating, Some(1480));
        assert!(!summary.opponent_provisional);
    }

    // Lichess marks a provisional rating "1555?"; only the opponent's counts,
    // and only beside a rating.
    #[test]
    fn a_provisional_opponent_rating_is_marked() {
        let provisional = |mut player: GamePlayerUser, flag| {
            player.provisional = flag;
            player
        };
        let marked = |white, black| history_game_to_summary(game(white, black), "myuser").unwrap().opponent_provisional;
        assert!(marked(human("myuser", "MyUser", 1500), provisional(human("bob", "Bob", 1480), Some(true))));
        assert!(!marked(human("myuser", "MyUser", 1500), provisional(human("bob", "Bob", 1480), Some(false))));
        assert!(!marked(provisional(human("myuser", "MyUser", 1500), Some(true)), human("bob", "Bob", 1480)));
        let mut unrated = provisional(human("bob", "Bob", 1480), Some(true));
        unrated.rating = None;
        assert!(!marked(human("myuser", "MyUser", 1500), unrated));
        let parsed: GamePlayerUser = serde_json::from_value(serde_json::json!({
            "user": {"id": "bob", "name": "Bob"}, "rating": 1480, "provisional": true,
        })).unwrap();
        assert_eq!(parsed.provisional, Some(true));
        let lenient: GamePlayerUser = serde_json::from_value(serde_json::json!({
            "user": {"id": "bob", "name": "Bob"}, "rating": 1480, "provisional": "yes",
        })).unwrap();
        assert_eq!((lenient.provisional, lenient.rating), (None, Some(1480)), "a malformed flag is dropped alone");
    }

    #[test]
    fn archive_uses_available_opponent_names_without_changing_perspective() {
        for (opponent, expected) in [
            (r#"{"name":"  Guest Opponent  "}"#, Some("Guest Opponent")),
            (r#"{"name":"Stored Opponent","user":{"id":"opp","name":"   "}}"#, Some("Stored Opponent")),
            (r#"{"name":false,"user":{"id":"opp","name":[]}}"#, Some("opp")),
            (r#"{"name":"Alias","user":{"id":"opp","name":"Account"}}"#, Some("Account")),
            (r#"{"name":"Alias","aiLevel":3}"#, Some("Stockfish level 3")),
            (r#"{"name":null,"user":{"id":" "}}"#, None),
        ] {
            let opponent: GamePlayerUser = serde_json::from_str(opponent).unwrap();
            let archived = game(opponent, human("myuser", "MyUser", 1500));
            let summary = history_game_to_summary(archived, "myuser").unwrap();
            assert_eq!(summary.opponent_name.as_deref(), expected);
            assert_eq!(summary.your_color, Some("black"));
            assert_eq!(summary.result, "loss");
        }
    }

    #[test]
    fn archive_keeps_variant_and_speed_and_reports_known_replay_support() {
        for (variant, supported) in [
            (Some("standard"), Some(true)),
            (Some("fromPosition"), Some(true)),
            (Some("chess960"), Some(true)),
            (Some("crazyhouse"), Some(false)),
            (Some("futureVariant"), Some(false)),
            (None, None),
        ] {
            let mut archived = game(human("myuser", "MyUser", 1500), human("bob", "Bob", 1480));
            archived.variant = variant.map(str::to_owned);
            let summary = history_game_to_summary(archived, "myuser").unwrap();
            assert_eq!(summary.variant.as_deref(), variant);
            assert_eq!(summary.speed.as_deref(), Some("blitz"));
            assert_eq!(summary.review_supported, supported);
        }
    }

    #[test]
    fn an_ai_opponent_with_no_lichess_account_falls_back_to_a_level_based_name() {
        let summary = history_game_to_summary(game(human("myuser", "MyUser", 1500), ai(5, 1400)), "myuser").unwrap();
        assert_eq!(summary.opponent_name, Some("Stockfish level 5".to_string()));
        assert_eq!(summary.opponent_rating, Some(1400));
    }

    #[test]
    fn rating_diff_is_read_from_your_own_side_not_the_opponents() {
        for (rated, expected) in [(Some(true), Some(0)), (Some(false), None), (None, Some(0))] {
            let mut archived = game(human_with_rating_diff("myuser", "MyUser", 1508, Some(0)),
                human_with_rating_diff("bob", "Bob", 1472, Some(-8)));
            archived.rated = rated;
            let summary = history_game_to_summary(archived, "myuser").unwrap();
            assert_eq!(summary.rated, rated);
            assert_eq!(summary.rating_diff, expected);
        }
    }

    #[test]
    fn termination_distinguishes_how_a_win_happened_from_the_bare_win_loss_draw_result() {
        let by_resignation = history_game_to_summary(
            game_with_status(human("myuser", "MyUser", 1500), human("bob", "Bob", 1480), "resign"),
            "myuser",
        ).unwrap();
        assert_eq!(by_resignation.result, "win");
        assert_eq!(by_resignation.termination, "Black resigned");

        let by_timeout = history_game_to_summary(
            game_with_status(human("myuser", "MyUser", 1500), human("bob", "Bob", 1480), "outoftime"),
            "myuser",
        ).unwrap();
        assert_eq!(by_timeout.termination, "Black ran out of time");
    }

    #[test]
    fn history_reduces_the_shared_outcome_to_the_accounts_side() {
        use GameWinner::{Color as Won, Missing};
        for (status, winner, result, reason) in [
            ("outoftime", Missing, "draw", "Time expired"),
            ("timeout", Missing, "draw", "Disconnection"),
            ("insufficientMaterialClaim", Missing, "draw", "Draw claimed: insufficient material"),
            ("outoftime", Won(Color::White), "win", "Black ran out of time"),
            ("timeout", Won(Color::Black), "loss", "White left the game"),
            ("noStart", Won(Color::Black), "loss", "White didn't move"),
            ("aborted", Missing, "aborted", "Aborted"),
            ("draw", Won(Color::Black), "unknown", ""),
            ("stalemate", Won(Color::White), "unknown", ""),
            ("aborted", Won(Color::Black), "unknown", ""),
            ("started", Won(Color::White), "unknown", ""),
        ] {
            let mut archived = game_with_status(human("myuser", "MyUser", 1500),
                                                human("bob", "Bob", 1480), status);
            archived.winner = winner;
            let summary = history_game_to_summary(archived, "myuser").unwrap();
            assert_eq!(summary.result, result, "{status} {winner:?}");
            assert_eq!(summary.termination, reason, "{status} {winner:?}");
        }
    }

    #[test]
    fn your_analysis_is_read_from_your_own_side_and_none_when_this_game_was_never_analyzed() {
        let summary_stats = PlayerAnalysisSummary {
            inaccuracy: Some(5), mistake: None, blunder: Some(1), acpl: Some(26), accuracy: Some(90),
        };
        let analyzed = history_game_to_summary(
            game(human_with_analysis("myuser", "MyUser", 1500, summary_stats), human("bob", "Bob", 1480)),
            "myuser",
        ).unwrap();
        let your_analysis = analyzed.your_analysis.unwrap();
        assert_eq!(your_analysis.inaccuracies, Some(5));
        assert_eq!(your_analysis.blunders, Some(1));
        assert_eq!(your_analysis.mistakes, None);
        assert_eq!(your_analysis.acpl, Some(26));
        assert_eq!(your_analysis.accuracy, Some(90));

        let unanalyzed =
            history_game_to_summary(game(human("myuser", "MyUser", 1500), human("bob", "Bob", 1480)), "myuser").unwrap();
        assert_eq!(unanalyzed.your_analysis, None);
    }

    #[test]
    fn a_confirmed_foreign_game_has_no_history_card() {
        let archived = game(human("alice", "Alice", 1500), human("bob", "Bob", 1480));
        assert!(history_game_to_summary(archived, "myuser").is_none());
    }

    #[test]
    fn history_side_filters_drop_only_explicitly_incompatible_participants() {
        let us = human("myuser", "MyUser", 1500);
        let other = human("other", "Other", 1480);
        let missing = human("", "Missing id", 1480);
        for (white, black, allow_white, allow_black) in [
            (us.clone(), other.clone(), true, false),
            (missing.clone(), us.clone(), false, true),
            (other.clone(), missing.clone(), false, true),
            (missing.clone(), other.clone(), true, false),
            (other.clone(), other, false, false),
            (missing.clone(), ai(3, 1450), true, false),
            (missing.clone(), missing, true, true),
            (us.clone(), us, true, true),
        ] {
            let players = GamePlayers { white, black };
            assert_eq!(players.allows_history_side("myuser", Color::White), allow_white, "{players:?}");
            assert_eq!(players.allows_history_side("myuser", Color::Black), allow_black, "{players:?}");
        }
    }

    #[test]
    fn an_unverified_side_keeps_the_neutral_result_without_player_specific_fields() {
        let other = human_with_rating_diff("bob", "Bob", 1480, Some(8));
        let mut name_only = human("", "MyUser", 1500);
        name_only.user.as_mut().unwrap().id = None;
        for archived in [game(name_only, other),
            game(human("myuser", "MyUser", 1500), human("myuser", "MyUser", 1500))] {
            let summary = history_game_to_summary(archived, "myuser").unwrap();
            assert_eq!(summary.result, "white");
            assert_eq!(summary.termination, "Checkmate");
            assert_eq!(summary.your_color, None);
            assert!(summary.rating_diff.is_none() && summary.your_analysis.is_none());
            assert!(summary.opponent_name.is_none() && summary.opponent_rating.is_none());
        }
    }

    #[test]
    fn a_verified_black_side_keeps_its_rating_and_never_loses_to_an_invalid_winner() {
        let mut archived = game(ai(5, 1400), human_with_rating_diff("myuser", "MyUser", 1500, Some(-7)));
        archived.rated = Some(true);
        let summary = history_game_to_summary(archived.clone(), "myuser").unwrap();
        assert_eq!(summary.your_color, Some("black"));
        assert_eq!(summary.result, "loss");
        assert_eq!(summary.rating_diff, Some(-7));
        assert_eq!(summary.opponent_name.as_deref(), Some("Stockfish level 5"));
        archived.winner = GameWinner::Invalid;
        let summary = history_game_to_summary(archived.clone(), "myuser").unwrap();
        assert_eq!(summary.result, "unknown");
        assert_eq!(summary.termination, "Checkmate");
        archived.status = ArchiveStatus::Name("aborted".into());
        let summary = history_game_to_summary(archived, "myuser").unwrap();
        assert_eq!(summary.rating_diff, None);
    }

    #[test]
    fn history_legacy_row_can_keep_a_known_winner_without_a_status() {
        let mut archived = game(
            human("bob", "Bob", 1480), human("myuser", "MyUser", 1500),
        );
        archived.status = ArchiveStatus::Missing;
        let summary = history_game_to_summary(archived, "myuser").unwrap();
        assert_eq!(summary.result, "loss");
        assert_eq!(summary.termination, "Unknown");
    }
}

#[cfg(test)]
mod review_variation_reply_tests {
    use super::*;
    use crate::game::replay::{fen_string, play_san};
    use crate::variations::{VariationNode, VariationPosition};

    const START: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

    fn backend_with_review(dir: &Path, loaded: bool) -> LichessBackend {
        let mut backend = LichessBackend::new(dir.join("token"));
        backend.my_id = Some("alice".into());
        let archive_line = Arc::new(OnceLock::new());
        assert!(archive_line.set(ReviewedLine { fens: vec![START.to_string()], chess960: false }).is_ok());
        backend.review_scope = Some(ReviewScope {
            review_id: 7, game_id: "example".into(), archive_line,
            retained_archive: Arc::new(OnceLock::new()), loaded_variations: loaded,
        });
        backend
    }

    fn knight_shuffle(plies: usize) -> ReviewVariations {
        let mut board = starting_position(START).unwrap();
        let nodes = ["Nf3", "Nf6", "Ng1", "Ng8"].into_iter().cycle().take(plies).enumerate()
            .map(|(index, san)| VariationNode {
                parent: index.checked_sub(1).map(|parent| parent as u32),
                san: play_san(&mut board, san).unwrap(),
                fen: fen_string(&board),
            })
            .collect();
        ReviewVariations { positions: vec![VariationPosition { ply: 0, fen: START.into(), nodes }] }
    }

    #[test]
    fn only_a_full_ledger_marks_the_save_failure_as_full() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-reply-{}", std::process::id()));
        let unloaded = backend_with_review(&dir, false).save_variations_reply(7, 1, knight_shuffle(4)).unwrap();
        assert!(matches!(unloaded, BackendMessage::ReviewVariationsSaveFailed { full: false, .. }));
        assert!(!serde_json::to_string(&unloaded).unwrap().contains("\"full\""));

        let backend = backend_with_review(&dir, true);
        assert!(matches!(backend.save_variations_reply(7, 2, knight_shuffle(4)).unwrap(),
            BackendMessage::ReviewVariationsSaved { request_id: 2, .. }));
        let full = backend.save_variations_reply(7, 3, knight_shuffle(1600)).unwrap();
        assert!(matches!(full, BackendMessage::ReviewVariationsSaveFailed { request_id: 3, full: true, .. }));
        assert!(serde_json::to_string(&full).unwrap().contains("\"full\":true"));
        assert!(backend.save_variations_reply(8, 4, knight_shuffle(4)).is_none());
        let _ = std::fs::remove_dir_all(dir);
    }

    // The AppLoad socket can hold less than the largest saved lines: lines
    // past it are neither saved nor sent, and saves stay refused after a
    // load that could not be sent.
    #[test]
    fn saved_variations_stay_within_the_reply_limit() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-limit-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut backend = backend_with_review(&dir, true);
        assert!(matches!(backend.save_variations_reply(7, 1, knight_shuffle(60)).unwrap(),
            BackendMessage::ReviewVariationsSaved { .. }));
        let sent = serde_json::to_string(&backend.load_variations_reply(7).unwrap()).unwrap();
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(Some(sent.len() - 1)));
        let failed = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&failed, BackendMessage::ReviewVariationsLoadFailed { message, .. }
            if message == "Saved variations are too large to open on this tablet."), "{failed:?}");
        assert!(matches!(backend.save_variations_reply(7, 2, knight_shuffle(2)).unwrap(),
            BackendMessage::ReviewVariationsSaveFailed { full: false, .. }), "refused until a load is sent");
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(Some(sent.len())));
        assert!(matches!(backend.load_variations_reply(7).unwrap(), BackendMessage::ReviewVariations { .. }));
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(Some(sent.len() - 1)));
        assert!(matches!(backend.save_variations_reply(7, 3, knight_shuffle(60)).unwrap(),
            BackendMessage::ReviewVariationsSaveFailed { request_id: 3, full: true, .. }));
        assert!(matches!(backend.save_variations_reply(7, 4, knight_shuffle(2)).unwrap(),
            BackendMessage::ReviewVariationsSaved { request_id: 4, .. }));
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(None));
        let _ = std::fs::remove_dir_all(dir);
    }

    // Lines are measured as they would be written: a check sent without
    // its sign is written with it.
    #[test]
    fn lines_are_measured_as_they_would_be_written() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-written-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let backend = backend_with_review(&dir, true);
        let mut lines = knight_shuffle(60);
        let mut board = starting_position(START).unwrap();
        let first = lines.positions[0].nodes.len() as u32;
        for (index, san) in ["e4", "f6", "Qh5"].into_iter().enumerate() {
            let parent = index.checked_sub(1).map(|_| first + index as u32 - 1);
            let san = play_san(&mut board, san).unwrap();
            lines.positions[0].nodes.push(VariationNode { parent, san, fen: fen_string(&board) });
        }
        assert_eq!(lines.positions[0].nodes.last().unwrap().san, "Qh5+");
        assert!(matches!(backend.save_variations_reply(7, 1, lines.clone()).unwrap(),
            BackendMessage::ReviewVariationsSaved { .. }));
        // The largest reply these lines can take, flags and all.
        let written = serde_json::to_string(&BackendMessage::ReviewVariations {
            review_id: 7, variations: lines.clone(), set_aside: true, kept_aside: true,
        }).unwrap();
        let mut short = lines;
        short.positions[0].nodes.last_mut().unwrap().san = "Qh5".into();
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(Some(written.len() - 1)));
        let reply = backend.save_variations_reply(7, 2, short).unwrap();
        super::TEST_REPLY_LIMIT.with(|limit| limit.set(None));
        assert!(matches!(reply, BackendMessage::ReviewVariationsSaveFailed { request_id: 2, full: true, .. }), "{reply:?}");
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn a_replay_whose_lines_went_aside_is_told_on_load_until_it_saves() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-kept-aside-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut backend = backend_with_review(&dir, true);
        assert!(matches!(backend.save_variations_reply(7, 1, knight_shuffle(2)).unwrap(),
            BackendMessage::ReviewVariationsSaved { set_aside: false, .. }));
        let ledger = std::fs::read_dir(dir.join("review-variations-v1")).unwrap()
            .map(|entry| entry.unwrap().path()).find(|path| path.extension().is_some_and(|ext| ext == "json")).unwrap();
        let lines = knight_shuffle(2);
        // As another replay's crowded save leaves it: these lines' root keyed
        // in the record beside the ledger.
        let record = ledger.with_extension("kept-aside");
        std::fs::write(&record, serde_json::json!([{"ply": 0, "fen": START}]).to_string()).unwrap();
        let reply = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&reply, BackendMessage::ReviewVariations { set_aside: false, kept_aside: true, variations, .. }
            if *variations == lines), "{reply:?}");
        let sent = serde_json::to_string(&reply).unwrap();
        assert!(sent.contains("\"kept_aside\":true") && !sent.contains("set_aside"), "{sent}");
        assert!(matches!(backend.save_variations_reply(7, 2, knight_shuffle(4)).unwrap(),
            BackendMessage::ReviewVariationsSaved { request_id: 2, set_aside: false, .. }));
        let reply = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&reply, BackendMessage::ReviewVariations { kept_aside: false, .. }), "{reply:?}");
        assert!(!serde_json::to_string(&reply).unwrap().contains("kept_aside"));
        assert!(!record.exists(), "the answered record is removed");
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn an_unreadable_ledger_is_set_aside_and_one_unopenable_is_reported() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-unreadable-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut backend = backend_with_review(&dir, true);
        assert!(matches!(backend.save_variations_reply(7, 1, knight_shuffle(2)).unwrap(),
            BackendMessage::ReviewVariationsSaved { .. }));
        let folder = dir.join("review-variations-v1");
        let ledger = std::fs::read_dir(&folder).unwrap()
            .map(|entry| entry.unwrap().path()).find(|path| path.extension().is_some_and(|ext| ext == "json")).unwrap();
        std::fs::write(&ledger, b"{\"positions\": [").unwrap();

        // The review starts afresh and says so; the damaged file is kept.
        let reply = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&reply, BackendMessage::ReviewVariations { review_id: 7, variations, set_aside: true, kept_aside: false }
            if variations.positions.is_empty()), "{reply:?}");
        let sent = serde_json::to_string(&reply).unwrap();
        assert!(sent.contains("\"set_aside\":true") && !sent.contains("kept_aside"), "{sent}");
        let saved = backend.save_variations_reply(7, 2, knight_shuffle(4)).unwrap();
        assert!(matches!(saved, BackendMessage::ReviewVariationsSaved { request_id: 2, set_aside: false, .. }));
        assert!(!serde_json::to_string(&saved).unwrap().contains("set_aside"));
        let kept: Vec<Vec<u8>> = std::fs::read_dir(&folder).unwrap().map(|entry| entry.unwrap().path())
            .filter(|path| path.to_string_lossy().ends_with(".set-aside"))
            .map(|path| std::fs::read(path).unwrap()).collect();
        assert_eq!(kept, [b"{\"positions\": [".to_vec()], "the damaged file is kept for a later look");

        // One the file system cannot open is reported, and saves wait for a load.
        std::fs::remove_file(&ledger).unwrap();
        std::fs::create_dir(&ledger).unwrap();
        let reply = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&reply, BackendMessage::ReviewVariationsLoadFailed { review_id: 7, message }
            if message == "Could not load saved variations."), "{reply:?}");
        let refused = backend.save_variations_reply(7, 3, knight_shuffle(4)).unwrap();
        assert!(matches!(&refused, BackendMessage::ReviewVariationsSaveFailed { request_id: 3, message, full: false, .. }
            if message == "Reload the review before saving variations."), "{refused:?}");
        assert!(ledger.is_dir());
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn variations_load_only_for_the_open_review_once_its_replay_is_shown() {
        let dir = std::env::temp_dir().join(format!("rm-lichess-review-unshown-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut backend = backend_with_review(&dir, false);
        assert!(backend.load_variations_reply(8).is_none(), "another review's request is not answered");
        if let Some(scope) = backend.review_scope.as_mut() {
            scope.archive_line = Arc::new(OnceLock::new());
        }
        let reply = backend.load_variations_reply(7).unwrap();
        assert!(matches!(&reply, BackendMessage::ReviewVariationsLoadFailed { review_id: 7, message }
            if message == "Open this game in Review before loading saved variations."), "{reply:?}");
        backend.my_id = None;
        assert!(backend.load_variations_reply(7).is_none(), "nothing loads once signed out");
        let _ = std::fs::remove_dir_all(dir);
    }
}

#[cfg(test)]
mod correspondence_post_replay_tests {
    use super::*;

    fn post(account_id: &str, outcome: Option<(BackendMessage, Instant)>) -> CorrespondencePost {
        CorrespondencePost { account_id: account_id.into(), request_id: 104, days: 5, outcome }
    }

    fn posted() -> BackendMessage {
        BackendMessage::CorrespondenceSeekPosted { seek_id: "cs2".into(), days: 5, request_id: Some(104) }
    }

    #[tokio::test]
    async fn a_reload_announces_only_a_live_or_recent_post_of_this_account() {
        let mut backend = LichessBackend::new("unused-token".into());
        backend.my_id = Some("alice".into());
        let announcement = BackendMessage::CorrespondenceSeekPosting { request_id: 104, days: 5 };
        assert!(backend.correspondence_post_replay(None).is_empty());

        // In flight: announced alone; its outcome follows from the task.
        backend.pending_match = Some(GameRequest {
            request_id: Some(104), task: tokio::spawn(std::future::pending()), completion: None,
        });
        assert_eq!(backend.correspondence_post_replay(Some(&post("alice", None))), std::slice::from_ref(&announcement));
        assert!(backend.correspondence_post_replay(Some(&post("bob", None))).is_empty(), "another account's post");

        // Stopped without an outcome, as by a sign-out: nothing is still out.
        let stopped = tokio::spawn(async {});
        while !stopped.is_finished() {
            tokio::task::yield_now().await;
        }
        backend.pending_match.replace(GameRequest { request_id: Some(104), task: stopped, completion: None })
            .unwrap().task.abort();
        assert!(backend.correspondence_post_replay(Some(&post("alice", None))).is_empty());

        // Finished: a recent outcome is repeated after the announcement; an old one is not.
        let recent = post("alice", Some((posted(), crate::boot_clock::now())));
        assert_eq!(backend.correspondence_post_replay(Some(&recent)), [announcement, posted()]);
        let old = crate::boot_clock::now().checked_sub(POSTED_SEEK_REPLAY_WINDOW + Duration::from_secs(1)).unwrap();
        assert!(backend.correspondence_post_replay(Some(&post("alice", Some((posted(), old))))).is_empty());
    }

    #[test]
    fn a_replayed_refusal_tells_the_wait_left_now() {
        let seek = MatchRequest {
            kind: MatchKind::Seek { rated: false, color: "random".into(), rating_range: None },
            minutes: 0, limit_seconds: None, increment: 0, days: Some(5), variant: None, request_id: Some(104),
        };
        let refused = |message: &str, retry_after_ms, wait_reason, held_routes| BackendMessage::SeekFailed {
            request_id: 104, message: message.into(), retry_after_ms, wait_reason, held_routes,
        };
        let setups = Some(CreationRoutes::SeeksAndComputer);
        let limited = seek.cooling_down(Duration::from_secs(60), ReadWaitReason::RateLimited, setups);
        assert_eq!(limited, refused("Lichess is limiting game creation. Try again in 60s.", Some(60_000), None, setups));
        let aged = |outcome: &BackendMessage, elapsed| aged_outcome(outcome, Duration::from_millis(elapsed));
        assert_eq!(aged(&limited, 20_500),
            refused("Lichess is limiting game creation. Try again in 40s.", Some(39_500), None, setups));
        for elapsed in [60_000, 90_000] {
            assert_eq!(aged(&limited, elapsed), refused("Lichess was limiting game creation.", None, None, None),
                "a wait that has run out is dropped, and the message no longer counts down");
        }
        let unavailable = seek.cooling_down(Duration::from_secs(30), ReadWaitReason::Unavailable, None);
        let reason = Some(ReadWaitReason::Unavailable);
        assert_eq!(aged(&unavailable, 10_000),
            refused("Lichess game creation is temporarily unavailable. Try again in 20s.", Some(20_000), reason, None));
        assert_eq!(aged(&unavailable, 30_000),
            refused("Lichess game creation was temporarily unavailable.", None, reason, None));
        // A refusal with no wait, and a posted seek, are repeated as they were.
        let plain = refused("Lichess refused this seek.", None, None, None);
        assert_eq!(aged(&plain, 5_000), plain);
        assert_eq!(aged_outcome(&posted(), Duration::from_secs(5)), posted());

        let mut backend = LichessBackend::new("unused-token".into());
        backend.my_id = Some("alice".into());
        let sent = crate::boot_clock::now().checked_sub(Duration::from_secs(20)).unwrap();
        let replay = backend.correspondence_post_replay(Some(&post("alice", Some((limited, sent)))));
        let BackendMessage::SeekFailed { retry_after_ms: Some(left), .. } = replay[1] else { panic!("{replay:?}") };
        assert!(left <= 40_000, "{left}");
    }
}

#[cfg(test)]
mod sign_out_tests {
    use super::{revoke_signed_out_token, LichessBackend, LichessClient};
    use std::path::{Path, PathBuf};
    use wiremock::matchers::{header, method, path};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    fn config_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("rm-lichess-sign-out-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn signed_in(dir: &Path, base_url: String) -> LichessBackend {
        std::fs::write(dir.join("token"), "synthetic-saved-token").unwrap();
        let mut backend = LichessBackend::new(dir.join("token"));
        backend.client = Some(LichessClient::with_base_url("test-token".into(), base_url));
        backend.my_id = Some("alice".into());
        backend.username = Some("Alice".into());
        backend
    }

    async fn revocation_endpoint(status: u16) -> MockServer {
        let server = MockServer::start().await;
        Mock::given(method("DELETE"))
            .and(path("/api/token"))
            .and(header("Authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(status))
            .mount(&server)
            .await;
        server
    }

    #[tokio::test]
    async fn signing_out_clears_the_tablet_then_revokes_the_signed_in_token() {
        let dir = config_dir("revoked");
        let server = revocation_endpoint(204).await;
        let mut backend = signed_in(&dir, server.uri());

        let revocation = backend.remove_sign_in().await.unwrap();
        assert!(!dir.join("token").exists());
        assert!(backend.client.is_none() && backend.my_id.is_none() && backend.username.is_none());
        // Nothing reaches Lichess until the sign-in is gone from the tablet.
        assert!(server.received_requests().await.unwrap().is_empty());

        assert!(revoke_signed_out_token(revocation).await);
        assert_eq!(server.received_requests().await.unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn an_unconfirmed_revocation_still_signs_out() {
        for status in [429, 500, 503] {
            let dir = config_dir(&format!("failed-{status}"));
            let server = revocation_endpoint(status).await;
            let mut backend = signed_in(&dir, server.uri());

            let revocation = backend.remove_sign_in().await.unwrap();
            assert!(!dir.join("token").exists());
            assert!(backend.client.is_none());
            assert!(!revoke_signed_out_token(revocation).await,
                "HTTP {status}");
            let _ = std::fs::remove_dir_all(dir);
        }
    }

    #[tokio::test]
    async fn an_unreachable_lichess_still_signs_out() {
        let dir = config_dir("offline");
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let dead = format!("http://{}", taken.local_addr().unwrap());
        drop(taken);
        let mut backend = signed_in(&dir, dead);

        let revocation = backend.remove_sign_in().await.unwrap();
        assert!(!dir.join("token").exists());
        assert!(backend.client.is_none());
        assert!(!revoke_signed_out_token(revocation).await);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn a_failed_removal_keeps_the_account_and_revokes_nothing() {
        let dir = config_dir("blocked");
        let server = revocation_endpoint(204).await;
        // A directory in the token's place cannot be removed as a file.
        std::fs::create_dir_all(dir.join("token")).unwrap();
        let mut backend = LichessBackend::new(dir.join("token"));
        backend.client = Some(LichessClient::with_base_url("test-token".into(), server.uri()));
        backend.username = Some("Alice".into());

        // The client has no Debug output, which would print its token.
        let error = backend.remove_sign_in().await.err().expect("the token could not be removed");
        assert_eq!(error, "Could not remove the saved sign-in from this tablet.");
        for kind in [std::io::ErrorKind::PermissionDenied, std::io::ErrorKind::ReadOnlyFilesystem] {
            assert_eq!(super::sign_in_removal_failure(kind), "The tablet would not let the app remove its saved sign-in.");
        }
        assert!(backend.client.is_some());
        assert_eq!(backend.username.as_deref(), Some("Alice"));
        assert!(server.received_requests().await.unwrap().is_empty());
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn a_minted_token_saved_under_another_sign_in_is_orphaned() {
        let dir = config_dir("orphan");
        let path = dir.join("token");
        let client = |token: &str| LichessClient::with_base_url(token.into(), "http://127.0.0.1:9".into());
        std::fs::write(&path, "minted-token\n").unwrap();
        crate::credentials::mark(&path, &["minted-token"]).unwrap();
        assert_eq!(super::orphaned_minted_token(&path, Some(&client("pasted-token"))).as_deref(), Some("minted-token"));
        // The one signed in is revoked as such, and nothing is without a sign-in.
        assert_eq!(super::orphaned_minted_token(&path, Some(&client(" minted-token "))), None);
        assert_eq!(super::orphaned_minted_token(&path, None), None);
        // A pasted token saved is no one's to revoke.
        crate::credentials::mark(&path, &[]).unwrap();
        assert_eq!(super::orphaned_minted_token(&path, Some(&client("pasted-token"))), None);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn a_saved_token_is_revoked_even_before_its_account_loads() {
        let dir = config_dir("saved");
        std::fs::write(dir.join("token"), "  synthetic-saved-token\n").unwrap();
        let mut backend = LichessBackend::new(dir.join("token"));
        assert!(backend.remove_sign_in().await.unwrap().is_some());
        assert!(!dir.join("token").exists());

        // Nothing saved and nobody signed in: there is nothing to revoke.
        assert!(backend.remove_sign_in().await.unwrap().is_none());
        std::fs::write(dir.join("token"), " \n").unwrap();
        assert!(backend.remove_sign_in().await.unwrap().is_none());
        assert!(revoke_signed_out_token(None).await);
        let _ = std::fs::remove_dir_all(dir);
    }
}

#[cfg(test)]
mod chat_tests {
    use super::{
        admit_chat, chat_line_reply, settle_chat, BackendMessage, ChatRefusal, GameSession, HeaderRetryCooldown,
        LichessClient, ReadWaitReason, CHAT_RATE_LIMIT_MESSAGE,
    };
    use crate::chat::{ChatPreset, PresetClaim, SentPresets};
    use crate::lichess::models::{ChatLine, GameStreamMessage};
    use crate::lichess::stream::parse_ndjson_line;
    use wiremock::matchers::{method, path};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    fn session(game_id: &str, black: serde_json::Value) -> GameSession {
        let full = serde_json::from_value(serde_json::json!({
            "id": game_id, "rated": true, "initialFen": "startpos",
            "variant": {"key": "standard", "name": "Standard"},
            "white": {"id": "beezy93", "name": "beezy93"}, "black": black,
            "state": {"moves": "", "wtime": 600000, "btime": 600000, "winc": 0, "binc": 0, "status": "started"}
        })).unwrap();
        GameSession::from_game_full(&full, "beezy93").unwrap().0
    }

    // Reads overlap where the last one ends; Lichess keeps the latest lines
    // only, and a line said again is new.
    #[test]
    fn a_chat_read_yields_the_lines_the_last_lacked() {
        let line = |text: &str| super::BoardChatLine { text: text.into(), user: "opp".into() };
        let new = |seen: &[&str], lines: &[&str]| {
            let (seen, lines): (Vec<_>, Vec<_>) = (seen.iter().map(|t| line(t)).collect(), lines.iter().map(|t| line(t)).collect());
            super::new_chat_lines(&seen, &lines).iter().map(|line| line.text.clone()).collect::<Vec<_>>()
        };
        assert_eq!(new(&[], &["a"]), ["a"]);
        assert_eq!(new(&["a", "b"], &["a", "b"]), Vec::<String>::new());
        assert_eq!(new(&["a", "b"], &["a", "b", "c"]), ["c"]);
        assert_eq!(new(&["a", "b", "c"], &["b", "c", "d"]), ["d"], "the oldest line fell off");
        assert_eq!(new(&["gg"], &["gg", "gg"]), ["gg"], "said again");
        assert_eq!(new(&["a", "b"], &["x"]), ["x"], "nothing shared");
    }

    // Where the stream's own lines end in the first read after the end.
    #[test]
    fn the_first_read_starts_after_the_streams_own_lines() {
        let line = |text: &str| super::BoardChatLine { text: text.into(), user: "opp".into() };
        let lines = |texts: &[&str]| texts.iter().map(|t| line(t)).collect::<Vec<_>>();
        let after = |shown: &[&str], read: &[&str]| super::after_stream_lines(&lines(shown), &lines(read));
        assert_eq!(after(&["hi", "gl"], &["hi", "gl", "gg"]), Some(2));
        assert_eq!(after(&["gl"], &["gl", "x", "gl", "gg"]), Some(3), "at its latest place");
        assert_eq!(after(&["old", "gl"], &["gl", "gg"]), Some(1), "older lines dropped from the read");
        assert_eq!(after(&["gl"], &["x"]), None);
        assert_eq!(after(&[], &["x"]), None);
        // A notice the stream showed and Lichess never kept, and one it kept.
        let by = |user: &str, text: &str| super::BoardChatLine { text: text.into(), user: user.into() };
        let shown = [by("opp", "hi"), by("lichess", "Black + 15 seconds")];
        let read = [by("opp", "hi"), by("lichess", "White offers draw"), by("opp", "gg")];
        assert_eq!(super::after_stream_lines(&shown, &read), Some(1), "a notice the read lacks");
        assert_eq!(super::after_stream_lines(&shown[1..], &read), None, "only notices shown");
    }

    fn stream_line(json: &str) -> ChatLine {
        match parse_ndjson_line::<GameStreamMessage>(json) {
            Some(GameStreamMessage::Chat(line)) => line,
            other => panic!("expected a chat line, got {other:?}"),
        }
    }

    fn failed(game_id: &str, text: &str, message: &str) -> Option<BackendMessage> {
        Some(BackendMessage::ChatFailed {
            game_id: game_id.into(), text: text.into(), message: message.into(), retry_after_ms: None, wait_reason: None,
        })
    }

    /// The reply a refused SendChat gets at once.
    fn refused(
        game_id: &str, text: &str, connected: bool, attached: Option<&str>, presets: &SentPresets,
    ) -> Option<BackendMessage> {
        admit_chat(game_id, text, connected, attached.map(|id| (id, true)), None, presets).expect_err("refused").reply(game_id, text)
    }

    #[test]
    fn the_stream_forwards_only_the_opponents_player_room_lines() {
        let game = session("g1", serde_json::json!({"id": "magnusfan", "name": "MagnusFan"}));
        let line = stream_line(r#"{"type":"chatLine","room":"player","username":"MagnusFan","text":"Good luck!"}"#);
        assert_eq!(chat_line_reply("g1", &line, Some(&game)), Some(BackendMessage::ChatLine {
            game_id: "g1".into(), username: "MagnusFan".into(), text: "Good luck!".into(),
        }));
        // The same line for another game's board, or before any snapshot, is dropped.
        assert_eq!(chat_line_reply("g2", &line, Some(&game)), None);
        assert_eq!(chat_line_reply("g1", &line, None), None);
        for json in [
            r#"{"type":"chatLine","room":"spectator","username":"MagnusFan","text":"hi all"}"#,
            r#"{"type":"chatLine","room":"player","username":"beezy93","text":"Hello"}"#,
            r#"{"type":"chatLine","room":"player","username":"lichess","text":"Black offers draw"}"#,
        ] {
            assert_eq!(chat_line_reply("g1", &stream_line(json), Some(&game)), None, "{json}");
        }
        // Stockfish has no account, so nothing in an AI game is shown.
        let ai = session("g1", serde_json::json!({"aiLevel": 3}));
        assert_eq!(chat_line_reply("g1", &line, Some(&ai)), None);
    }

    #[test]
    fn only_a_preset_for_the_open_board_is_posted_once() {
        let presets = SentPresets::default();
        // Any other text is refused before anything is recorded or sent.
        for text in ["gg", "Good luck!!", "Hello\nworld", ""] {
            assert_eq!(refused("g1", text, true, Some("g1"), &presets),
                failed("g1", text, "Only the preset messages can be sent."));
        }
        assert_eq!(refused("g1", "Hello", false, Some("g1"), &presets),
            failed("g1", "Hello", "Not connected to Lichess"));
        for attached in [None, Some("g2")] {
            assert_eq!(refused("g1", "Hello", true, attached, &presets),
                failed("g1", "Hello", "This game is no longer open."));
        }
        // An event or computer game: Lichess would take the line and show it to no one.
        assert_eq!(admit_chat("g1", "Hello", true, Some(("g1", false)), None, &presets).expect_err("refused").reply("g1", "Hello"),
            failed("g1", "Hello", "Lichess has no player chat in this game."));
        let hello = ChatPreset::parse("Hello").unwrap();
        assert_eq!(presets.claim("g1", hello), PresetClaim::Post, "refusals record nothing");
        presets.settle("g1", hello, false);

        let gg = ChatPreset::parse("Good game").unwrap();
        assert_eq!(admit_chat("g1", "Good game", true, Some(("g1", true)), None, &presets), Ok(gg));
        // A second tap while the first is on its way posts nothing and answers nothing.
        assert_eq!(refused("g1", "Good game", true, Some("g1"), &presets), None);
        presets.settle("g1", gg, true);
        assert_eq!(refused("g1", "Good game", true, Some("g1"), &presets),
            Some(BackendMessage::ChatSent { game_id: "g1".into(), text: "Good game".into() }));
    }

    #[tokio::test]
    async fn a_settled_post_reports_sent_or_frees_the_preset_for_a_retry() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/g1/chat"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .expect(1).mount(&server).await;
        Mock::given(method("POST")).and(path("/api/board/game/g2/chat"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({"error": "Not your game"})))
            .expect(2).mount(&server).await;
        Mock::given(method("POST")).and(path("/api/board/game/g3/chat"))
            .respond_with(ResponseTemplate::new(401))
            .expect(1).mount(&server).await;
        Mock::given(method("POST")).and(path("/api/board/game/g4/chat"))
            .respond_with(ResponseTemplate::new(429).insert_header("Retry-After", "60"))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let presets = SentPresets::default();
        let wp = ChatPreset::parse("Well played").unwrap();

        assert_eq!(admit_chat("g1", "Well played", true, Some(("g1", true)), None, &presets), Ok(wp));
        assert_eq!(settle_chat(&client, "g1".into(), wp, &presets, &HeaderRetryCooldown::default(), None).await,
            Some(BackendMessage::ChatSent { game_id: "g1".into(), text: "Well played".into() }));
        assert_eq!(presets.claim("g1", wp), PresetClaim::Sent);
        let body = String::from_utf8(server.received_requests().await.unwrap()[0].body.clone()).unwrap();
        assert_eq!(body, "room=player&text=Well+played");

        assert_eq!(admit_chat("g2", "Well played", true, Some(("g2", true)), None, &presets), Ok(wp));
        match settle_chat(&client, "g2".into(), wp, &presets, &HeaderRetryCooldown::default(), None).await {
            Some(BackendMessage::ChatFailed { game_id, text, message, retry_after_ms: None, wait_reason: None }) => {
                assert_eq!((game_id.as_str(), text.as_str()), ("g2", "Well played"));
                assert_eq!(message, "Not your game");
            }
            other => panic!("expected ChatFailed, got {other:?}"),
        }
        assert_eq!(presets.claim("g2", wp), PresetClaim::Post, "a failed preset can be tried again");
        // Unless the game stream showed it posted while the answer was lost.
        assert!(!presets.confirm("g2", wp));
        assert_eq!(settle_chat(&client, "g2".into(), wp, &presets, &HeaderRetryCooldown::default(), None).await,
            Some(BackendMessage::ChatSent { game_id: "g2".into(), text: "Well played".into() }));
        assert_eq!(presets.claim("g2", wp), PresetClaim::Sent);

        // A refused credential signs the account out instead of answering.
        assert_eq!(admit_chat("g3", "Well played", true, Some(("g3", true)), None, &presets), Ok(wp));
        assert_eq!(settle_chat(&client, "g3".into(), wp, &presets, &HeaderRetryCooldown::default(), None).await, None);

        // A limit reads as words on the board, not as a URL and a status
        // line, and starts a wait that holds every preset until it runs.
        let cooldown = HeaderRetryCooldown::default();
        assert_eq!(admit_chat("g4", "Well played", true, Some(("g4", true)), None, &presets), Ok(wp));
        match settle_chat(&client, "g4".into(), wp, &presets, &cooldown, None).await {
            Some(BackendMessage::ChatFailed { game_id, text, message, retry_after_ms: Some(wait), wait_reason: None }) => {
                assert_eq!((game_id.as_str(), text.as_str(), message.as_str()), ("g4", "Well played", CHAT_RATE_LIMIT_MESSAGE));
                assert!((59_000..=60_000).contains(&wait), "{wait}");
            }
            other => panic!("expected a held ChatFailed, got {other:?}"),
        }
        let wait = cooldown.remaining_with_reason();
        assert!(matches!(wait, Some((_, ReadWaitReason::RateLimited))), "{wait:?}");
        let gg = ChatPreset::parse("Good game").unwrap();
        for preset in ["Well played", "Good game"] {
            match admit_chat("g4", preset, true, Some(("g4", true)), wait, &presets) {
                Err(refusal @ ChatRefusal::CoolingDown(..)) => match refusal.reply("g4", preset) {
                    Some(BackendMessage::ChatFailed { message, retry_after_ms: Some(_), .. }) =>
                        assert_eq!(message, CHAT_RATE_LIMIT_MESSAGE),
                    other => panic!("expected a held ChatFailed, got {other:?}"),
                },
                other => panic!("expected a wait, got {other:?}"),
            }
        }
        // Nothing is claimed by a refusal: once the wait runs, both post.
        assert_eq!(admit_chat("g4", "Good game", true, Some(("g4", true)), None, &presets), Ok(gg));
        // A preset already sent still reads as sent during a wait.
        assert_eq!(admit_chat("g1", "Well played", true, Some(("g1", true)), wait, &presets), Err(ChatRefusal::Sent));
        assert_eq!(server.received_requests().await.unwrap().len(), 5);
    }

    // A limit answered for a line the stream already showed still holds the
    // next preset: the line went, the limit stands.
    #[tokio::test]
    async fn a_limit_answered_for_a_shown_line_still_starts_the_wait() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/g1/chat"))
            .respond_with(ResponseTemplate::new(429)).expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let (presets, cooldown) = (SentPresets::default(), HeaderRetryCooldown::default());
        let wp = admit_chat("g1", "Well played", true, Some(("g1", true)), None, &presets).unwrap();
        assert!(!presets.confirm("g1", wp));
        assert_eq!(settle_chat(&client, "g1".into(), wp, &presets, &cooldown, None).await,
            Some(BackendMessage::ChatSent { game_id: "g1".into(), text: "Well played".into() }));
        assert!(matches!(cooldown.remaining_with_reason(), Some((_, ReadWaitReason::RateLimited))));
    }

    // A wait Lichess asked of an account signed out meanwhile is its own:
    // kept for its next sign-in, on the handle only it uses.
    #[tokio::test]
    async fn a_limit_answered_after_a_sign_out_is_kept_for_its_account() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/g1/chat"))
            .respond_with(ResponseTemplate::new(429)).expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let (presets, cooldown) = (SentPresets::default(), HeaderRetryCooldown::default());
        let wp = admit_chat("g1", "Well played", true, Some(("g1", true)), None, &presets).unwrap();
        match settle_chat(&client, "g1".into(), wp, &presets, &cooldown, None).await {
            Some(BackendMessage::ChatFailed { retry_after_ms: Some(_), .. }) => {}
            other => panic!("expected a ChatFailed with the wait, got {other:?}"),
        }
        assert!(cooldown.remaining().is_some());
    }
}

#[cfg(test)]
mod real_review_backtest {
    use super::review_move_analysis;
    use crate::lichess::models::GameExport;

    /// Real analysed games through Review. Point `REAL_GAMES` at an NDJSON
    /// export with `evals=true` (`/api/tournament/{id}/games?moves=true&
    /// evals=true`, say): each analysed standard or From Position game must
    /// replay, every judgment Lichess made must reach its move, each player's
    /// badges must add up to Lichess's own counts, and every best move and
    /// suggested line Lichess sent must survive the legality checks.
    #[test]
    #[ignore]
    fn real_analysed_games_review_as_lichess_judged_them() {
        let Ok(path) = std::env::var("REAL_GAMES") else { return };
        let (mut reviewed, mut judged, mut lines) = (0, 0, 0);
        for line in std::fs::read_to_string(&path).unwrap().lines().filter(|line| !line.trim().is_empty()) {
            let raw: serde_json::Value = serde_json::from_str(line).unwrap();
            if !raw["variant"].as_str().is_some_and(crate::game::rules::supports_variant) || raw["analysis"].is_null() {
                continue;
            }
            let id = raw["id"].as_str().unwrap().to_owned();
            let export: GameExport = serde_json::from_value(raw.clone()).unwrap_or_else(|error| panic!("{id}: {error}"));
            let sans: Vec<&str> = raw["moves"].as_str().unwrap_or("").split_whitespace().collect();
            let replay = crate::game::replay::replay_export(raw["variant"].as_str(), raw["initialFen"].as_str(), &sans)
                .unwrap_or_else(|error| panic!("{id}: {error:#}"));
            let analysis = review_move_analysis(&export.analysis, &replay.fens, replay.moves.len());
            let first_white = replay.fens[0].split(' ').nth(1) == Some("w");
            for color in ["white", "black"] {
                let Some(summary) = raw["players"][color]["analysis"].as_object() else { continue };
                let mover = |ply: usize| (ply.is_multiple_of(2) == first_white) == (color == "white");
                for (key, name) in [("inaccuracy", "Inaccuracy"), ("mistake", "Mistake"), ("blunder", "Blunder")] {
                    let badges = analysis.iter().enumerate()
                        .filter(|(ply, entry)| mover(*ply) && entry.judgment.as_deref() == Some(name)).count();
                    assert_eq!(Some(badges as u64), summary[key].as_u64(), "{id} {color} {key}");
                }
            }
            for (ply, (entry, sent)) in analysis.iter().zip(raw["analysis"].as_array().unwrap()).enumerate() {
                assert_eq!(entry.judgment.as_deref(), sent["judgment"]["name"].as_str(), "{id} ply {ply}");
                if sent["best"].is_string() {
                    assert!(entry.best.is_some(), "{id} ply {ply}: best {} dropped", sent["best"]);
                }
                if sent["variation"].is_string() && entry.judgment.is_some() {
                    let line = entry.best_line.as_ref()
                        .unwrap_or_else(|| panic!("{id} ply {ply}: line {} dropped", sent["variation"]));
                    let sent_plies = sent["variation"].as_str().unwrap().split_whitespace().count();
                    assert_eq!(line.len(), sent_plies.min(20), "{id} ply {ply}: the whole line replays");
                    lines += 1;
                }
                judged += usize::from(entry.judgment.is_some());
            }
            reviewed += 1;
        }
        eprintln!("{reviewed} analysed games reviewed, {judged} judgments, {lines} suggested lines");
    }
}
