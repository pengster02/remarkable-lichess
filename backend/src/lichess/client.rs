use crate::lichess::models::{
    Account, AccountPreferences, AccountPreferencesReply, BoardChatLine, ChallengeDetails, ChallengeListResponse, ChallengeOpenJson, ChallengeTerms, CloudEvaluation, CreatedGame, GameExport,
    GameHistoryFilters, HistoryGame, OpeningExplorerSourceMove, PlayingGame,
    PlayingResponse, UserStatus,
};
#[cfg(any(feature = "transport", test))]
use crate::lichess::models::TokenGrant;
use crate::chat::ChatPreset;
use crate::lichess::stream::parse_ndjson_line;
use crate::pgn_export::{PgnExport, PgnGameId};
use crate::protocol::{HistoryCursor, OpeningDatabase, OpeningExplorerData, RatingRange};
use anyhow::{anyhow, Context, Result};
use futures_util::StreamExt;
use std::collections::HashSet;
use std::num::NonZeroU32;
use std::time::{Duration, SystemTime};

/// A response body read, ended once the request's wait has passed by the
/// wake timer: reqwest's own timeout stands still while the tablet sleeps,
/// so a socket a sleep left dead would hold the read for its leftover time.
async fn body_within<T, E: Into<anyhow::Error>>(
    wait: Duration, read: impl std::future::Future<Output = std::result::Result<T, E>>,
) -> Result<T> {
    match crate::wake_timer::timeout(wait, read).await {
        Ok(result) => result.map_err(Into::into),
        Err(_) => Err(BodyTimeout.into()),
    }
}

/// A failure's body read within `wait` by the wake timer, as `body_within`
/// reads a success's; past it the failure stands on its status alone.
async fn error_within(wait: Duration, context: &str, response: reqwest::Response) -> anyhow::Error {
    let status = response.status();
    crate::wake_timer::timeout(wait, error_from_response(context, response)).await
        .unwrap_or_else(|_| http_response_error(context, status, None))
}

/// Lichess's reason for a refusal, read within `wait` by the wake timer.
async fn error_reason_within(wait: Duration, response: &mut reqwest::Response) -> Option<String> {
    crate::wake_timer::timeout(wait, read_error_reason(response)).await.ok().flatten()
}

/// The headers came, the body did not within the wait: the player reads it
/// as Lichess not answering in time, as with the headers.
#[derive(Debug)]
pub(crate) struct BodyTimeout;

impl std::fmt::Display for BodyTimeout {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("timed out reading Lichess's response")
    }
}

impl std::error::Error for BodyTimeout {}

#[cfg(feature = "transport")]
/// A digest of a token, the same for every spelling `uses_token` treats as
/// the same token.
pub(crate) fn token_digest(token: &str) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    token.trim().hash(&mut hasher);
    hasher.finish()
}

#[derive(Clone)]
pub struct LichessClient {
    // The pooled clients, rebuilt after the tablet slept (see `Pools`).
    pools: std::sync::Arc<std::sync::Mutex<Pools>>,
    // Long-lived streams get a fresh connection each and never share a pool.
    // hyper can hand a connection back to its pool once a response's headers
    // are in, before the body ends. A one-shot request that took a streaming
    // connection from the pool would then wait behind a stream that never
    // ends, until its timeout (seen under load in the router scenarios). A
    // stream gains nothing from a pool: it holds its connection to the end.
    stream_http: reqwest::Client,
    base_url: String,
    // The opening explorer has its own host.
    explorer_url: String,
    token: String,
    request_timeout: std::time::Duration,
}

/// The one-shot clients and their connection pools. hyper ages a pooled
/// connection on the monotonic clock, which stops while the tablet sleeps:
/// after a sleep it would hand the next move a connection Lichess closed
/// meanwhile, which then fails after the move went out, or hangs until the
/// request's deadline. A sleep since the last request (the boot clock ahead
/// of the monotonic one) drops both pools.
struct Pools {
    http: reqwest::Client,
    no_redirect_http: reqwest::Client,
    // (monotonic, boot clock) readings at the last request.
    checked: (std::time::Instant, std::time::Instant),
    generation: u64,
}

// A sleep shorter than this keeps the pools: the two clocks drift apart by
// about a hundredth of a second at most while awake.
const POOL_SLEEP_NOTICED: std::time::Duration = std::time::Duration::from_secs(2);

impl Pools {
    fn new() -> Self {
        Self {
            http: reqwest::Client::builder()
                .connect_timeout(std::time::Duration::from_secs(15))
                .user_agent(LICHESS_USER_AGENT)
                .build()
                .expect("reqwest client with a timeout always builds"),
            // Token metadata carries the credential in the body. Header stripping
            // cannot protect that body, and explorer reads need authentication.
            no_redirect_http: reqwest::Client::builder()
                .connect_timeout(std::time::Duration::from_secs(15))
                .redirect(reqwest::redirect::Policy::none())
                .user_agent(LICHESS_USER_AGENT)
                .build()
                .expect("nonredirecting HTTP client always builds"),
            checked: (std::time::Instant::now(), crate::boot_clock::now()),
            generation: 0,
        }
    }

    /// The clients for a request now, with fresh pools after a sleep.
    fn current(&mut self) -> (reqwest::Client, reqwest::Client) {
        let now = (std::time::Instant::now(), crate::boot_clock::now());
        let awake = now.0.saturating_duration_since(self.checked.0);
        let by_boot_clock = now.1.saturating_duration_since(self.checked.1);
        if by_boot_clock >= awake + POOL_SLEEP_NOTICED {
            log::info!("the tablet slept; dropping pooled Lichess connections");
            let generation = self.generation + 1;
            *self = Self::new();
            self.generation = generation;
        }
        self.checked = now;
        (self.http.clone(), self.no_redirect_http.clone())
    }
}

const ONE_SHOT_REQUEST_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(20);
// Signing out waits for this answer before leaving Settings. The saved sign-in
// is already gone by then, so a slow network only delays the revocation note.
pub const TOKEN_REVOKE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(10);
const HISTORY_PAGE_SIZE: usize = 20;
/// The most games lila's playing list holds (Account.doNowPlaying), while
/// an account may play up to 200 (maxPlaying).
pub const PLAYING_LIST_LIMIT: usize = 50;
const HTTP_ERROR_BODY_LIMIT: usize = 4 * 1024;
const HTTP_ERROR_REASON_LIMIT: usize = 240;
#[cfg(any(feature = "transport", test))]
pub(crate) const TOO_MANY_DOWNLOADS_MESSAGE: &str =
    "Lichess runs two game downloads at a time for an account, and two are running. Try again in a few seconds.";
/// Long enough for an aborted load to end at Lichess too.
#[cfg(feature = "transport")]
pub(crate) const TOO_MANY_DOWNLOADS_RETRY: std::time::Duration = std::time::Duration::from_secs(5);

/// Days per move that Lichess accepts for correspondence: the `days` enum of
/// api-board-seek.yaml, api-challenge-username.yaml and api-challenge-ai.yaml.
pub const CORRESPONDENCE_DAYS: [u32; 7] = [1, 2, 3, 5, 7, 10, 14];

/// A seek's `time`, which is in minutes: lila takes ¼, ½, ¾ and 1½ as well
/// as whole ones (HookConfig.validateTime). Rust writes 1.5 and 0.25 as such
/// and a whole number without a point, as lila's form reads them.
fn seek_minutes(limit_seconds: u32) -> String {
    (f64::from(limit_seconds) / 60.0).to_string()
}

/// A challenge's time control: a real-time clock, or days per move.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GameClock {
    // The starting time in seconds: whole minutes, or lila's 15, 30, 45
    // or 90 s (ApiConfig.clockLimitSeconds).
    RealTime { limit_seconds: u32, increment: u32 },
    Correspondence { days: u32 },
}

impl GameClock {
    // The challenge specs say "Clock settings must be omitted" with `days`.
    // Sending both leaves the game's speed to the server's precedence.
    fn challenge_form(self) -> Result<Vec<(&'static str, String)>> {
        Ok(match self {
            Self::RealTime { limit_seconds, increment } => vec![
                ("clock.limit", limit_seconds.to_string()),
                ("clock.increment", increment.to_string()),
            ],
            Self::Correspondence { days } => vec![("days", checked_correspondence_days(days)?.to_string())],
        })
    }
}

// A From Position start for either challenge (FromPositionFEN.yaml). Only
// `fen` is sent: Lichess turns a standard game with a non-initial position
// into From Position itself (lila ApiConfig.autoVariant), so a second field
// could only disagree with it.
fn start_position_form(fen: Option<&str>) -> Option<(&'static str, String)> {
    fen.map(|fen| ("fen", fen.to_owned()))
}

/// Every creation form takes `variant`; Standard, its default, is left out.
fn variant_form(chess960: bool) -> Option<(&'static str, String)> {
    chess960.then(|| ("variant", "chess960".to_owned()))
}

fn checked_correspondence_days(days: u32) -> Result<u32> {
    anyhow::ensure!(CORRESPONDENCE_DAYS.contains(&days), "Choose 1, 2, 3, 5, 7, 10 or 14 days per move.");
    Ok(days)
}

/// The ratings Lichess can hold: lila's Glicko floor and ceiling
/// (`Glicko.minRating` 400, `Glicko.maxRating` 4000). A seek's opponent range
/// stays inside them; beyond them it would only describe nobody. lila pairs
/// a range by `RatingRange.contains`, which takes a low end of 400 as no lower
/// limit and a high end of 2900 or more as no upper one (the board says so).
pub const SEEK_RATING_RANGE_BOUNDS: (u32, u32) = (400, 4000);

/// Why a seek's opponent range cannot be sent, if it cannot. lila's form
/// rejects a range whose low end is not below its high end
/// (`RatingRange.parse`, `Mappings.ratingRange`).
pub fn seek_rating_range_error(range: RatingRange) -> Option<&'static str> {
    let (floor, ceiling) = SEEK_RATING_RANGE_BOUNDS;
    if range.min < floor || range.max > ceiling {
        Some("Opponent ratings must be between 400 and 4000.")
    } else if range.min >= range.max {
        Some("Choose a lower opponent rating before a higher one.")
    } else {
        None
    }
}

// api-board-seek.yaml's `ratingRange`: "low-high", e.g. "1500-1800".
fn seek_rating_range_field(range: Option<RatingRange>) -> Result<Option<(&'static str, String)>> {
    let Some(range) = range else { return Ok(None) };
    if let Some(error) = seek_rating_range_error(range) {
        anyhow::bail!(error);
    }
    Ok(Some(("ratingRange", format!("{}-{}", range.min, range.max))))
}

// api-board-seek.yaml's correspondence reply: the seek's ID, sent at once.
#[derive(serde::Deserialize)]
struct PostedSeek {
    id: String,
}

#[derive(Debug)]
struct HttpResponseError {
    status: reqwest::StatusCode,
    context: String,
    reason: Option<String>,
    retry_after: Option<Duration>,
}

impl std::fmt::Display for HttpResponseError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(formatter, "{} failed with status {}", self.context, self.status)?;
        if let Some(reason) = &self.reason {
            write!(formatter, ": {reason}")?;
        }
        if let Some(delay) = self.retry_after {
            write!(formatter, " (retry after {}s)", delay.as_secs())?;
        }
        Ok(())
    }
}

impl std::error::Error for HttpResponseError {}

/// lila runs one Board API seek per account at a time
/// (Limiters.boardApiConcurrency, around the hook in Setup.boardApiHook) and
/// refuses another with 429 "Please only run 1 request(s) at a time"
/// (ConcurrencyLimit.limitedDefault). That is no rate limit: the 5-a-minute
/// setupPost limit answers 429 too, but computer games share only that one,
/// and this seek can be made again once the other ends.
#[derive(Debug)]
struct SeekAlreadyOpen;

impl std::fmt::Display for SeekAlreadyOpen {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("create_seek failed with status 429: another seek from this account is open")
    }
}

impl std::error::Error for SeekAlreadyOpen {}

#[cfg(feature = "transport")]
pub(crate) fn is_seek_already_open(error: &anyhow::Error) -> bool {
    error.downcast_ref::<SeekAlreadyOpen>().is_some()
}

/// lila runs two game downloads per account at a time, across every app
/// (GlobalConcurrencyLimitUser, around the export in Game.apiExportByUser),
/// and refuses another with 429 "Please only run 2 request(s) at a time".
/// /api/games/user has no rate limit of its own, so that is no wait to keep:
/// the next read can go once either download ends, as an aborted load does.
#[derive(Debug)]
struct TooManyDownloads;

impl std::fmt::Display for TooManyDownloads {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("get_game_history failed with status 429: this account runs as many game downloads as Lichess allows")
    }
}

impl std::error::Error for TooManyDownloads {}

#[cfg(feature = "transport")]
pub(crate) fn is_too_many_downloads(error: &anyhow::Error) -> bool {
    error.downcast_ref::<TooManyDownloads>().is_some()
}

/// lila's game, challenge and tournament ids are letters and digits (a
/// game's full id adds the player's four). An id goes into a path as it is,
/// and URL parsing resolves dot segments and starts a query at `?`: one with
/// anything else would reach another route. It is refused unsent, as Lichess
/// answers an id it has nothing for.
fn lichess_id<'a>(context: &str, id: &'a str) -> Result<&'a str> {
    if (1..=32).contains(&id.len()) && id.bytes().all(|byte| byte.is_ascii_alphanumeric()) {
        return Ok(id);
    }
    Err(HttpResponseError {
        status: reqwest::StatusCode::NOT_FOUND,
        context: format!("{context} (not a Lichess id, not sent)"),
        reason: None,
        retry_after: None,
    }.into())
}

// Typed so the screen can name the cause; the log keeps the request context.
#[derive(Debug)]
struct HeadersTimeout {
    context: String,
}

impl std::fmt::Display for HeadersTimeout {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(formatter, "{} timed out waiting for Lichess", self.context)
    }
}

impl std::error::Error for HeadersTimeout {}

/// What a player reads when a request fails. The logged error names the
/// endpoint, status and URL; on the device those read as noise, and a
/// transport error's URL fills the notice.
#[cfg(any(feature = "transport", test))]
pub(crate) fn user_facing_reason(error: &anyhow::Error) -> String {
    if let Some(http) = error.downcast_ref::<HttpResponseError>() {
        // Lichess's own reason ("Not your turn, or game already over") is the
        // most specific, except from a server fault, whose body is generic.
        if let Some(reason) = http.reason.as_ref().filter(|_| !http.status.is_server_error()) {
            return reason.clone();
        }
        return match http.status.as_u16() {
            403 => "Lichess denied this request.".into(),
            // The gateway stopped waiting for lila: the same as no answer.
            504 => "Lichess didn't answer in time. Try again.".into(),
            404 => "Lichess couldn't find it.".into(),
            429 => "Lichess is limiting requests. Wait before trying again.".into(),
            500..=599 => "Lichess is having trouble. Try again shortly.".into(),
            code => format!("Lichess refused this request (HTTP {code})."),
        };
    }
    if error.chain().any(|cause| cause.is::<HeadersTimeout>() || cause.is::<BodyTimeout>()) {
        return "Lichess didn't answer in time. Try again.".into();
    }
    if error.downcast_ref::<SeekAlreadyOpen>().is_some() {
        return "This account already has a seek open, perhaps in another app. Try again once it ends.".into();
    }
    if error.downcast_ref::<TooManyDownloads>().is_some() {
        return TOO_MANY_DOWNLOADS_MESSAGE.into();
    }
    // reqwest files a body that did not parse under the same kind as a
    // dropped body; only the parse error says Lichess sent the whole reply.
    if error.chain().any(|cause| cause.is::<serde_json::Error>()) {
        return "Lichess sent a reply this app couldn't read. Try again shortly.".into();
    }
    if let Some(transport) = error.chain().find_map(|cause| cause.downcast_ref::<reqwest::Error>()) {
        return if transport.is_timeout() {
            "Lichess didn't answer in time. Try again.".into()
        } else if transport.is_connect() {
            "Couldn't reach Lichess. Check the connection.".into()
        } else {
            "The connection to Lichess failed. Try again.".into()
        };
    }
    error.to_string()
}

/// Whether Lichess itself answered: an error status, or a whole reply that
/// did not parse. The network and Lichess were reachable then, so advice to
/// check the connection, or an offline state, would mislead.
#[cfg(any(feature = "transport", test))]
pub(crate) fn lichess_answered(error: &anyhow::Error) -> bool {
    error.chain().any(|cause| {
        cause.is::<HttpResponseError>() || cause.is::<SeekAlreadyOpen>() || cause.is::<TooManyDownloads>()
            || cause.is::<serde_json::Error>()
    })
}

/// Whether a request may have reached Lichess though no answer came back: a
/// timeout, a connection lost once the request was on its way, a success
/// reply cut off mid-body (its status came, its content did not), or a
/// gateway timeout (504: the proxy in front of lila stopped waiting, while
/// lila may still have done it). A connect error says it never left; any
/// other error status or a whole reply says Lichess answered.
#[cfg(any(feature = "transport", test))]
pub(crate) fn outcome_unknown(error: &anyhow::Error) -> bool {
    if gateway_timed_out(error) {
        return true;
    }
    if lichess_answered(error) {
        return false;
    }
    error.chain().any(|cause| cause.is::<HeadersTimeout>() || cause.is::<BodyTimeout>())
        || error.chain().find_map(|cause| cause.downcast_ref::<reqwest::Error>())
            .is_some_and(|transport| !transport.is_connect() && (
                transport.is_timeout() || transport.is_request() || transport.is_body() || transport.is_decode()
            ))
}

#[cfg(any(feature = "transport", test))]
fn gateway_timed_out(error: &anyhow::Error) -> bool {
    error.chain().filter_map(|cause| cause.downcast_ref::<HttpResponseError>())
        .any(|error| error.status == reqwest::StatusCode::GATEWAY_TIMEOUT)
}

#[cfg(any(feature = "transport", test))]
pub(crate) fn is_auth_rejection(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|error| {
        matches!(error.status, reqwest::StatusCode::UNAUTHORIZED | reqwest::StatusCode::FORBIDDEN)
    })
}

#[cfg(any(feature = "transport", test))]
pub(crate) fn is_unauthorized(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>()
        .is_some_and(|error| error.status == reqwest::StatusCode::UNAUTHORIZED)
}

#[cfg(any(feature = "transport", test))]
pub(crate) fn is_challenge_read_denial(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|error| {
        error.status == reqwest::StatusCode::FORBIDDEN &&
            error.reason.as_deref() == Some("Missing scope: challenge:read")
    })
}

/// lila takes add-time with challenge:write, not board:play (Round.apiAddTime).
#[cfg(feature = "transport")]
pub(crate) fn is_missing_challenge_write(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|error| {
        error.status == reqwest::StatusCode::FORBIDDEN &&
            error.reason.as_deref() == Some("Missing scope: challenge:write")
    })
}

/// lila's answer to a claim once the opponent is back: the forced finish did
/// not happen (BotPlayer.claimVictory, claimDraw). Earlier refusals say "This
/// is not the time to claim ..." instead.
#[cfg(feature = "transport")]
pub(crate) fn is_departure_claim_refusal(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|error| {
        error.status == reqwest::StatusCode::BAD_REQUEST && matches!(error.reason.as_deref(),
            Some("You cannot claim victory in this game" | "You cannot claim draw in this game"))
    })
}

#[cfg(any(feature = "transport", test))]
pub(crate) fn board_stream_rejection(error: &anyhow::Error) -> Option<&str> {
    let error = error.downcast_ref::<HttpResponseError>()?;
    let fallback = match error.status {
        reqwest::StatusCode::BAD_REQUEST => "Lichess doesn't allow this game to be played on the tablet.",
        reqwest::StatusCode::FORBIDDEN => "Lichess denied access to this game.",
        reqwest::StatusCode::NOT_FOUND => "Lichess couldn't find this game.",
        _ => return None,
    };
    Some(error.reason.as_deref().unwrap_or(fallback))
}

/// Lichess answers an accept or decline for a challenge that was withdrawn,
/// answered or never ours with a bare "Not found", which says nothing about
/// the invitation the player tapped.
#[cfg(any(feature = "transport", test))]
pub(crate) fn challenge_response_reason(error: &anyhow::Error) -> String {
    if challenge_gone(error) {
        "This challenge is no longer available.".into()
    } else {
        user_facing_reason(error)
    }
}

/// Lichess no longer has the challenge: withdrawn or expired, perhaps
/// without a challengeCanceled event.
#[cfg(any(feature = "transport", test))]
pub(crate) fn challenge_gone(error: &anyhow::Error) -> bool {
    lichess_not_found(error)
}

/// Lichess answered 400. A withdrawal gets one for a challenge whose game is
/// under way and can no longer be aborted (lila Challenge.apiCancel).
#[cfg(feature = "transport")]
pub(crate) fn lichess_bad_request(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|http| http.status == reqwest::StatusCode::BAD_REQUEST)
}

/// Lichess answered 404: gone for good (a deleted game, say), not worth a retry.
#[cfg(any(feature = "transport", test))]
pub(crate) fn lichess_not_found(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>().is_some_and(|http| http.status == reqwest::StatusCode::NOT_FOUND)
}

/// The decline reasons the tablet sends: the two things that make an
/// invitation unplayable on the board.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeclineReason {
    TooFast,
    Variant,
}

impl DeclineReason {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::TooFast => "tooFast",
            Self::Variant => "variant",
        }
    }
}

#[cfg(feature = "transport")]
pub(crate) fn is_rate_limited(error: &anyhow::Error) -> bool {
    error.downcast_ref::<HttpResponseError>()
        .is_some_and(|error| error.status == reqwest::StatusCode::TOO_MANY_REQUESTS)
}

#[cfg(any(feature = "transport", test))]
pub(crate) fn http_retry_after(error: &anyhow::Error, status: reqwest::StatusCode) -> Option<Duration> {
    error.downcast_ref::<HttpResponseError>()
        .filter(|error| error.status == status)
        .and_then(|error| error.retry_after)
}

/// Shared with the OAuth sign-in flow (see lichess::oauth), which talks to the
/// same host before any client exists to hold it.
pub const LICHESS_BASE_URL: &str = "https://lichess.org";

#[cfg(all(feature = "test-endpoint", feature = "production"))]
compile_error!("test-endpoint lets the environment redirect the Lichess token; never build it into production");

/// The local mock server the router harness names, in a build with the
/// test-only `test-endpoint` feature; never in any other build.
#[cfg(feature = "transport")]
fn test_base_url() -> Option<String> {
    #[cfg(feature = "test-endpoint")]
    return std::env::var_os("REMARKABLE_LICHESS_TEST_BASE_URL").and_then(|url| url.into_string().ok());
    #[cfg(not(feature = "test-endpoint"))]
    None
}

/// The host the AppLoad router talks to: always Lichess, except for the
/// router harness's mock (see `test_base_url`).
#[cfg(feature = "transport")]
pub(crate) fn router_base_url() -> String {
    test_base_url().unwrap_or_else(|| LICHESS_BASE_URL.to_owned())
}
pub(super) const LICHESS_USER_AGENT: &str = "remarkable-lichess";
const OPENING_EXPLORER_URL: &str = "https://explorer.lichess.org";

/// Unauthenticated "is Lichess there at all" check, for the sign-in screen --
/// every other connectivity report comes from a real API call that needs a
/// token (see backend_app's handle_request_home), which is exactly what a
/// not-yet-signed-in user doesn't have.
///
/// Any HTTP reply counts, including an error status: this is testing the
/// network path, not the API. Only a transport failure (DNS, refused, timeout)
/// means unreachable.
pub async fn is_reachable(base_url: &str) -> bool {
    let Ok(http) = reqwest::Client::builder()
        .connect_timeout(std::time::Duration::from_secs(8))
        .timeout(std::time::Duration::from_secs(10))
        .user_agent(LICHESS_USER_AGENT)
        .build()
    else {
        return false;
    };
    // The client's own timeout stops while the tablet sleeps.
    match crate::wake_timer::timeout(std::time::Duration::from_secs(10), http.head(base_url).send()).await {
        Ok(Ok(_)) => true,
        Ok(Err(e)) => {
            log::warn!("lichess reachability check failed: {e}");
            false
        }
        Err(_) => {
            log::warn!("lichess reachability check timed out");
            false
        }
    }
}

async fn error_from_response(context: &str, mut resp: reqwest::Response) -> anyhow::Error {
    let status = resp.status();
    // Record the rate limit even if the body stalls and the caller cancels.
    if status == reqwest::StatusCode::TOO_MANY_REQUESTS {
        return rate_limit_error(context, &resp);
    }
    if resp.headers().get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.split(';').next())
        .is_some_and(|media_type| media_type.trim().eq_ignore_ascii_case("text/html"))
    {
        return http_response_error(context, status, None);
    }
    http_response_error(context, status, read_error_reason(&mut resp).await)
}

/// Lichess's reason in an error body. Reading the whole body before trimming
/// lets an outage grow the buffer; dropping every body loses actionable
/// reasons such as missing scopes.
async fn read_error_reason(resp: &mut reqwest::Response) -> Option<String> {
    let mut body = Vec::new();
    loop {
        match resp.chunk().await {
            Ok(Some(chunk)) => {
                let remaining = HTTP_ERROR_BODY_LIMIT - body.len();
                if chunk.len() > remaining {
                    body.extend_from_slice(&chunk[..remaining]);
                    return http_error_reason(&body, true);
                }
                body.extend_from_slice(&chunk);
            }
            Ok(None) => return http_error_reason(&body, false),
            Err(_) => return None,
        }
    }
}

/// The longest wait a Retry-After is taken for. A maintenance page or a
/// proxy can name years, which would hold a stream closed until a restart;
/// past an hour the app asks again.
const MAX_RETRY_AFTER: Duration = Duration::from_secs(3600);

fn response_retry_after(headers: &reqwest::header::HeaderMap, received_at: SystemTime) -> Option<Duration> {
    use reqwest::header::{DATE, RETRY_AFTER};
    let value = headers.get(RETRY_AFTER)?.to_str().ok()?.trim();
    if !value.is_empty() && value.bytes().all(|byte| byte.is_ascii_digit()) {
        return Some(Duration::from_secs(value.parse().unwrap_or(u64::MAX)).min(MAX_RETRY_AFTER));
    }
    let deadline = httpdate::parse_http_date(value).ok()?;
    let server_date = headers.get(DATE).and_then(|date| date.to_str().ok())
        .and_then(|date| httpdate::parse_http_date(date).ok());
    deadline.duration_since(server_date.unwrap_or(received_at)).ok().map(|delay| delay.min(MAX_RETRY_AFTER))
}

pub(super) fn service_wait_error(context: &str, response: &reqwest::Response) -> Option<anyhow::Error> {
    let status = response.status();
    if status != reqwest::StatusCode::SERVICE_UNAVAILABLE {
        return None;
    }
    let delay = response_retry_after(response.headers(), SystemTime::now()).filter(|delay| !delay.is_zero())?;
    Some(report_http_error(HttpResponseError {
        status, context: context.into(), reason: None, retry_after: Some(delay),
    }))
}

fn http_error_reason(body: &[u8], truncated: bool) -> Option<String> {
    let text = String::from_utf8_lossy(body);
    let text = text.trim_start_matches('\u{feff}').trim();
    if text.starts_with(['{', '[']) {
        if truncated {
            return None;
        }
        let json: serde_json::Value = serde_json::from_str(text).ok()?;
        return match json.get("error")? {
            serde_json::Value::String(reason) => short_error_reason(reason, false),
            // A refused form (lila CtrlErrors.jsonFormError): translated
            // messages by field, the whole form's under "global".
            serde_json::Value::Object(fields) => {
                let message = |messages: &serde_json::Value| messages.as_array()?.first()?.as_str().map(str::to_owned);
                let reason = fields.get("global").and_then(message).or_else(|| {
                    fields.iter().find_map(|(field, messages)| Some(format!("{field}: {}", message(messages)?)))
                })?;
                short_error_reason(&reason, false)
            }
            _ => None,
        };
    }
    if ["<!doctype", "<html"].iter().any(|prefix| {
        text.get(..prefix.len()).is_some_and(|start| start.eq_ignore_ascii_case(prefix))
    }) {
        return None;
    }
    let compact = text.split_whitespace().collect::<Vec<_>>().join(" ");
    short_error_reason(&compact, truncated)
}

fn short_error_reason(reason: &str, truncated: bool) -> Option<String> {
    // Lichess's bare "Not found" says less than the status: each caller then
    // names what could not be found.
    let bare = reason.trim().trim_end_matches('.');
    if bare.is_empty() || bare.eq_ignore_ascii_case("not found") {
        return None;
    }
    let mut chars = reason.chars().map(|ch| match ch {
        '\u{2028}' | '\u{2029}' => '\u{fffd}',
        ch if ch.is_control() => '\u{fffd}',
        ch => ch,
    });
    let mut shortened: String = chars.by_ref().take(HTTP_ERROR_REASON_LIMIT).collect();
    if truncated || chars.next().is_some() {
        shortened.push_str("...");
    }
    Some(shortened)
}

pub(super) fn http_response_error(
    context: &str,
    status: reqwest::StatusCode,
    reason: Option<String>,
) -> anyhow::Error {
    report_http_error(HttpResponseError { status, context: context.to_owned(), reason, retry_after: None })
}

pub(super) fn rate_limit_error(context: &str, response: &reqwest::Response) -> anyhow::Error {
    debug_assert_eq!(response.status(), reqwest::StatusCode::TOO_MANY_REQUESTS);
    report_http_error(HttpResponseError {
        status: response.status(), context: context.to_owned(), reason: None,
        retry_after: response_retry_after(response.headers(), SystemTime::now()),
    })
}

fn report_http_error(error: HttpResponseError) -> anyhow::Error {
    log::warn!("{error}");
    error.into()
}

impl LichessClient {
    pub fn new(token: String) -> Self {
        Self::with_base_url(token, LICHESS_BASE_URL.to_string())
    }

    /// Whether this client signs its requests with `token`.
    #[cfg(feature = "transport")]
    pub(crate) fn uses_token(&self, token: &str) -> bool {
        self.token.trim() == token.trim()
    }

    #[cfg(feature = "transport")]
    /// Tells this client's token from another without keeping a copy.
    pub(crate) fn token_digest(&self) -> u64 {
        token_digest(&self.token)
    }

    #[cfg(feature = "transport")]
    pub(crate) fn for_router(token: String) -> Self {
        let mut client = Self::with_base_url(token, router_base_url());
        // The harness's mock answers the explorer too, under its own prefix.
        if let Some(url) = test_base_url() {
            client.explorer_url = format!("{url}/explorer");
        }
        client
    }

    pub fn with_base_url(token: String, base_url: String) -> Self {
        // connect_timeout only bounds the TCP/TLS handshake, not the whole
        // request -- confirmed live that a dropped/blackholed route otherwise
        // hangs forever with no error. A blanket `.timeout()` would be wrong
        // here: create_seek/create_challenge/stream_lines deliberately hold
        // their connection open for minutes (or a whole game), so timing out
        // the full request would kill those by design, not just dead connects.
        Self {
            pools: std::sync::Arc::new(std::sync::Mutex::new(Pools::new())),
            // A redirect could drop the bearer and make a valid account look unauthorized.
            stream_http: reqwest::Client::builder()
                .connect_timeout(std::time::Duration::from_secs(15))
                .redirect(reqwest::redirect::Policy::none())
                .pool_max_idle_per_host(0)
                .user_agent(LICHESS_USER_AGENT)
                .build()
                .expect("stream HTTP client always builds"),
            base_url,
            explorer_url: OPENING_EXPLORER_URL.to_owned(),
            token,
            request_timeout: ONE_SHOT_REQUEST_TIMEOUT,
        }
    }

    fn http(&self) -> reqwest::Client {
        self.pools.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).current().0
    }

    fn no_redirect_http(&self) -> reqwest::Client {
        self.pools.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).current().1
    }

    fn bearer(&self, builder: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        builder.bearer_auth(&self.token)
    }

    /// Every one-shot (non-streaming) request funnels through here so a hang or
    /// transport failure (timeout, DNS, connection refused/reset) is logged with
    /// the same `context` label used for HTTP-status errors (see
    /// `error_from_response`), instead of only showing up as a bare `anyhow`
    /// message with no indication of which endpoint failed.
    async fn send_logged(&self, context: &str, builder: reqwest::RequestBuilder) -> Result<reqwest::Response> {
        // reqwest's timeout stands still while the tablet sleeps; the wake
        // timer ends a request a sleep left hanging as soon as it wakes.
        let send = self.send_with_logging(context, builder.timeout(self.request_timeout));
        crate::wake_timer::timeout(self.request_timeout, send).await.unwrap_or_else(|_| {
            log::warn!("{context}: timed out waiting for Lichess response headers");
            Err(HeadersTimeout { context: context.to_owned() }.into())
        })
    }

    async fn send_with_service_wait(&self, context: &str, request: reqwest::RequestBuilder) -> Result<reqwest::Response> {
        let response = self.send_logged(context, self.bearer(request)).await?;
        // Honor waits at the headers. Waiting for the body can lose the
        // wait on cancellation, while skipping every 503 body loses diagnostics.
        if let Some(error) = service_wait_error(context, &response) {
            return Err(error);
        }
        Self::check_direct_response(context, response, self.request_timeout).await
    }

    async fn check_direct_response(context: &str, response: reqwest::Response, wait: Duration) -> Result<reqwest::Response> {
        let status = response.status();
        // A 401 body can delay sign-out. Other failures may need its diagnostics.
        if status == reqwest::StatusCode::UNAUTHORIZED {
            return Err(http_response_error(context, status, None));
        }
        if !status.is_success() {
            return Err(error_within(wait, context, response).await);
        }
        Ok(response)
    }

    async fn send_direct_authenticated_stream(
        &self,
        context: &str,
        builder: reqwest::RequestBuilder,
    ) -> Result<reqwest::Response> {
        self.send_stream(context, builder, false).await
    }

    /// `one_seek_at_a_time`: a 429's body is read to tell lila's one-seek
    /// limit from a rate limit. The wait is recorded by the creation task,
    /// which a cancel does not stop, so reading first loses no wait.
    async fn send_stream(
        &self,
        context: &str,
        builder: reqwest::RequestBuilder,
        one_seek_at_a_time: bool,
    ) -> Result<reqwest::Response> {
        // Bound stream setup only. A connect timeout leaves headers unbounded,
        // while a request-wide timeout also cuts off a healthy streaming body.
        // On the boot clock: a sleep counts toward reading a refusal's body.
        let deadline = crate::boot_clock::now() + self.request_timeout;
        let left = || deadline.saturating_duration_since(crate::boot_clock::now());
        let send = self.send_with_logging(context, self.bearer(builder));
        let response = match crate::wake_timer::timeout(self.request_timeout, send).await {
            Ok(result) => result?,
            Err(_) => {
                log::warn!("{context}: timed out waiting for Lichess response headers");
                return Err(HeadersTimeout { context: context.to_owned() }.into());
            }
        };
        let status = response.status();
        if status.is_success() {
            return Ok(response);
        }
        if status == reqwest::StatusCode::UNAUTHORIZED {
            return Err(http_response_error(context, status, None));
        }
        if one_seek_at_a_time && status == reqwest::StatusCode::TOO_MANY_REQUESTS {
            let rate_limited = rate_limit_error(context, &response);
            let mut response = response;
            let reason = crate::wake_timer::timeout(left(), read_error_reason(&mut response)).await.ok().flatten();
            if reason.is_some_and(|reason| reason.starts_with("Please only run ")) {
                log::warn!("{context}: Lichess refused a second seek from this account");
                return Err(SeekAlreadyOpen.into());
            }
            return Err(rate_limited);
        }

        if let Some(error) = service_wait_error(context, &response) {
            return Err(error);
        }
        let error = crate::wake_timer::timeout(left(), error_from_response(context, response))
            .await
            .unwrap_or_else(|_| http_response_error(context, status, None));
        Err(error)
    }

    async fn send_with_logging(
        &self,
        context: &str,
        builder: reqwest::RequestBuilder,
    ) -> Result<reqwest::Response> {
        log::debug!("{context}: sending request");
        match builder.send().await {
            Ok(resp) => {
                log::debug!("{context}: got response {}", resp.status());
                Ok(resp)
            }
            Err(e) => {
                log::warn!("{context}: request failed: {e}");
                Err(e.into())
            }
        }
    }

    pub async fn get_account(&self) -> Result<Account> {
        let resp = self
            .send_with_service_wait("get_account", self.no_redirect_http().get(format!("{}/api/account", self.base_url)))
            .await?;
        body_within(self.request_timeout, resp.json::<Account>()).await
    }

    /// The account's site preferences (scope preference:read). None when
    /// Lichess sent no preferences object.
    pub async fn get_account_preferences(&self) -> Result<Option<AccountPreferences>> {
        let resp = self
            .send_with_service_wait(
                "get_account_preferences",
                self.no_redirect_http().get(format!("{}/api/account/preferences", self.base_url)),
            )
            .await?;
        Ok(body_within(self.request_timeout, resp.json::<AccountPreferencesReply>()).await?.prefs)
    }

    #[cfg(any(feature = "transport", test))]
    pub(crate) async fn get_token_grant(&self) -> Result<Option<TokenGrant>> {
        let resp = self.send_logged(
            "get_token_grant",
            self.no_redirect_http().post(format!("{}/api/token/test", self.base_url))
                .header(reqwest::header::CONTENT_TYPE, "text/plain")
                .body(self.token.clone()),
        ).await?;
        if resp.status() == reqwest::StatusCode::TOO_MANY_REQUESTS {
            return Err(rate_limit_error("get_token_grant", &resp));
        }
        if let Some(error) = service_wait_error("get_token_grant", &resp) {
            return Err(error);
        }
        if !resp.status().is_success() {
            // The endpoint can echo the token in its response.
            return Err(http_response_error("get_token_grant", resp.status(), None));
        }
        let mut grants = body_within(self.request_timeout, resp.json::<std::collections::HashMap<String, Option<TokenGrant>>>()).await
            // A parse error can quote the reply, which names the token; a
            // read cut off keeps its kind, as Lichess may yet have answered.
            .map_err(|error| if error.is::<BodyTimeout>() { error } else { anyhow!("Lichess returned invalid token metadata") })?;
        grants.remove(&self.token).ok_or_else(|| anyhow!("Lichess returned no metadata for this token"))
    }

    /// DELETE /api/token revokes the bearer token of the request itself, so a
    /// signed-out tablet leaves no working credential at Lichess. A 401 "No
    /// such token" means Lichess no longer has it, which is the same outcome.
    /// Any other 401 keeps it: lila authenticates before deleting, and a
    /// disabled account ("No such user") or one that must confirm its email
    /// is refused with the token kept (OAuthServer.auth), to work again if
    /// the account is reopened. Redirects are refused: the credential must
    /// not travel to another host.
    pub async fn revoke_token(&self) -> Result<()> {
        let request = self.bearer(self.no_redirect_http().delete(format!("{}/api/token", self.base_url)))
            .timeout(self.request_timeout.min(TOKEN_REVOKE_TIMEOUT));
        // reqwest's timeout stands still while the tablet sleeps.
        let send = self.send_with_logging("revoke_token", request);
        let mut response = crate::wake_timer::timeout(self.request_timeout.min(TOKEN_REVOKE_TIMEOUT), send).await
            .map_err(|_| HeadersTimeout { context: "revoke_token".to_owned() })??;
        let status = response.status();
        if status.is_success() {
            return Ok(());
        }
        if status == reqwest::StatusCode::UNAUTHORIZED {
            let reason = error_reason_within(self.request_timeout.min(TOKEN_REVOKE_TIMEOUT), &mut response).await;
            if reason.as_deref() == Some("No such token") {
                return Ok(());
            }
            return Err(http_response_error("revoke_token", status, reason));
        }
        Err(http_response_error("revoke_token", status, None))
    }

    pub async fn get_playing(&self) -> Result<Vec<PlayingGame>> {
        Ok(self.get_playing_list().await?.now_playing)
    }

    /// The games in progress with Lichess's count of those on this account's
    /// move. One maximal read keeps Lichess's urgent order: the default
    /// truncates at nine, and lila lists no more than PLAYING_LIST_LIMIT,
    /// with no cursor for the rest.
    pub async fn get_playing_list(&self) -> Result<PlayingResponse> {
        let resp = self
            .send_with_service_wait("get_playing", self.no_redirect_http()
                .get(format!("{}/api/account/playing", self.base_url))
                .query(&[("nb", PLAYING_LIST_LIMIT)]))
            .await?;
        body_within(self.request_timeout, resp.json::<PlayingResponse>()).await
    }

    pub async fn get_user_statuses(&self, user_ids: &[String]) -> Result<Vec<UserStatus>> {
        if user_ids.is_empty() {
            return Ok(Vec::new());
        }
        let resp = self
            .send_logged(
                "get_user_statuses",
                self.http()
                    .get(format!("{}/api/users/status", self.base_url))
                    .query(&[("ids", user_ids.join(","))]),
            )
            .await?;
        if !resp.status().is_success() {
            if let Some(error) = service_wait_error("get_user_statuses", &resp) {
                return Err(error);
            }
            return Err(error_within(self.request_timeout, "get_user_statuses", resp).await);
        }
        body_within(self.request_timeout, resp.json::<Vec<UserStatus>>()).await
    }

    /// GET /api/games/user/{username} defaults to returning PGN text -- confirmed
    /// via real-world reports of this exact footgun (lichess.org/forum/lichess-feedback
    /// "Lichess API returns x-chess-pgn, even if get request asks for json"). The
    /// documented fix is an explicit `Accept: application/x-ndjson` header, one JSON
    /// object per line, not a query param. Buffered as a single `.text()` rather than
    /// streamed line-by-line like `stream_lines` -- this is a bounded, one-shot page
    /// of `max` games, not an open-ended live connection.
    ///
    /// Rated, color and the exclusive creation-time cutoff are sent to Lichess.
    async fn get_game_history(
        &self,
        username: &str,
        max: u32,
        filters: &GameHistoryFilters,
        until_ms: Option<i64>,
    ) -> Result<Vec<HistoryGame>> {
        // Get the card summaries in one read. Per-move evaluations add unused
        // data here, and exports for individual games require more requests.
        let mut query = vec![
            ("max".to_string(), max.to_string()),
            ("opening".to_string(), "true".to_string()),
            ("accuracy".to_string(), "true".to_string()),
            // The moves show a drawn game's repetition: about 8 KB a page.
            ("moves".to_string(), "true".to_string()),
            // The final position names who flagged or left in a drawn ending.
            ("lastFen".to_string(), "true".to_string()),
        ];
        if let Some(rated) = filters.rated {
            query.push(("rated".to_string(), rated.to_string()));
        }
        if let Some(color) = &filters.color {
            query.push(("color".to_string(), color.clone()));
        }
        if let Some(until_ms) = until_ms {
            query.push(("until".to_string(), until_ms.to_string()));
        }
        let request = self.no_redirect_http()
            .get(format!("{}/api/games/user/{}", self.base_url, username))
            .header("Accept", "application/x-ndjson")
            .query(&query);
        let response = self.send_logged("get_game_history", self.bearer(request)).await?;
        if response.status() == reqwest::StatusCode::TOO_MANY_REQUESTS {
            let rate_limited = rate_limit_error("get_game_history", &response);
            let mut response = response;
            if error_reason_within(self.request_timeout, &mut response).await.is_some_and(|reason| reason.starts_with("Please only run ")) {
                return Err(TooManyDownloads.into());
            }
            return Err(rate_limited);
        }
        if let Some(error) = service_wait_error("get_game_history", &response) {
            return Err(error);
        }
        let resp = Self::check_direct_response("get_game_history", response, self.request_timeout).await?;
        let body = body_within(self.request_timeout, resp.text()).await?;
        // Dropping a broken row can hide the lookahead, while treating the
        // response as empty can misreport an entire archive as exhausted.
        body.lines()
            .map(str::trim)
            .filter(|line| !line.is_empty())
            .map(|line| {
                // Serde can decode a JSON array as a struct's positional fields.
                if line.starts_with('{') { parse_ndjson_line::<HistoryGame>(line) } else { None }
            })
            .collect::<Option<Vec<_>>>()
            .ok_or_else(|| anyhow!(
                "get_game_history: response body didn't parse as NDJSON (got {} bytes) -- \
                 Lichess may have ignored the Accept: application/x-ndjson header",
                body.len()
            ))
    }

    pub async fn get_game_history_page(
        &self,
        username: &str,
        filters: &GameHistoryFilters,
        cursor: Option<HistoryCursor>,
    ) -> Result<(Vec<HistoryGame>, Option<HistoryCursor>)> {
        // Fetch one extra game to prove there is another page. Always showing
        // a load button causes empty requests, and fetching the archive is unbounded.
        let previous = cursor.as_ref();
        let overlap = previous.map_or(0, |page| page.seen_at_cutoff.len());
        let extra_rows = previous.and_then(|page| page.extra_rows_at_cutoff).map_or(0, NonZeroU32::get);
        let max = u32::try_from(HISTORY_PAGE_SIZE + 1 + overlap)?
            .checked_add(extra_rows).context("history page size exceeds the request limit")?;
        let until_ms = previous.map(|page| page.until_ms);
        let games = self.get_game_history(username, max, filters, until_ms).await?;
        // Rated or color sends the read to lila's search index (GameApiV2
        // guessIfConfigRequiresElasticSearch). It orders games by their last
        // move, in whole seconds, and takes `until` up to and including its
        // second; lila then keeps those created before `until`. Paging by
        // creation time there skips games and fails on a correspondence game
        // that ended after newer ones. A key of the last move's second, and a
        // cutoff at that second's last millisecond, follows the index instead.
        let indexed = filters.rated.is_some() || filters.color.is_some();
        let key = |game: &HistoryGame| if indexed {
            game.last_move_at.map(|at| at.div_euclid(1000) * 1000)
        } else {
            game.created_at
        };
        // A bad page cannot establish a new boundary. Sorting cannot recover
        // omitted games, and dropping rows can consume the lookahead.
        let mut last_date = None;
        for date in games.iter().filter_map(key) {
            anyhow::ensure!(until_ms.is_none_or(|until| date < until),
                "Lichess returned a game outside the requested history window");
            anyhow::ensure!(last_date.is_none_or(|last| date <= last),
                "Lichess returned history outside reverse chronological order");
            last_date = Some(date);
        }
        let unseen = |game: &HistoryGame| match (previous, &game.id) {
            (Some(page), Some(id)) => !page.seen_at_cutoff.contains(id),
            _ => true,
        };
        let remaining = games.iter().enumerate().filter(|(_, game)| unseen(game));
        // A filled reply can run out of lookahead after overlap removal.
        // Ending here hides games, and reusing the old cursor repeats the read.
        // lila cuts an index read to `max` before keeping the games created
        // before `until` (GameApiV2.exportByUser): one created at that very
        // millisecond, a game never started at its last move's `.999`, leaves
        // the reply a row short of a full one. That row cannot be reached by
        // `until`, but treating the short reply as the archive's end would
        // hide every older game; at worst the next read comes back empty.
        let full = games.len() + usize::from(indexed) >= max as usize;
        let boundary = remaining.clone().nth(HISTORY_PAGE_SIZE).map(|(_, game)| game)
            .or_else(|| games.last().filter(|_| full));
        let next_cursor = if let Some(boundary) = boundary {
            let cutoff = key(boundary)
                .ok_or_else(|| anyhow!("Lichess did not provide a date for the next history page"))?;
            let until_ms = cutoff.checked_add(if indexed { 999 } else { 1 })
                .ok_or_else(|| anyhow!("Lichess provided an invalid history date"))?;
            let same_cutoff = previous.filter(|page| page.until_ms == until_ms);
            let mut seen_at_cutoff = same_cutoff.map(|page| page.seen_at_cutoff.clone()).unwrap_or_default();
            // Track undated rows that could tie. Ignoring them can repeat a
            // page, and tracking every undated row can inflate the next read.
            let cutoff_start = games.iter().rposition(|game| key(game).is_some_and(|date| date > cutoff))
                .map_or(0, |index| index + 1);
            let could_tie = |game: &HistoryGame| key(game).is_none_or(|date| date == cutoff);
            for (_, game) in remaining.take(HISTORY_PAGE_SIZE)
                .filter(|(index, game)| *index >= cutoff_start && could_tie(game))
            {
                // Dropping the row changes the raw cutoff; keying overlap by an invalid ID can skip a different game.
                let id = game.id.as_ref().context("Lichess did not provide a valid game ID at the history cutoff")?;
                seen_at_cutoff.insert(id.clone());
            }
            let mut observed = HashSet::new();
            let repeats = games[cutoff_start..].iter().take_while(|game| could_tie(game))
                .filter_map(|game| game.id.as_deref())
                .filter(|id| seen_at_cutoff.contains(*id) && !observed.insert(*id))
                .count();
            let extra_rows_at_cutoff = NonZeroU32::new(u32::try_from(repeats)?)
                .max(same_cutoff.and_then(|page| page.extra_rows_at_cutoff));
            Some(HistoryCursor { until_ms, seen_at_cutoff, extra_rows_at_cutoff })
        } else {
            None
        };
        // Page the archive before matching speed. perfType misses variant
        // games, and scanning ahead for matches can require unbounded requests.
        let games = games.into_iter().filter(unseen).take(HISTORY_PAGE_SIZE)
            .filter(|game| filters.speed.as_ref().is_none_or(|speed| game.speed.as_ref() == Some(speed)))
            .collect();
        Ok((games, next_cursor))
    }

    /// GET /game/export/{id} defaults to PGN text -- same footgun
    /// `get_game_history` already works around for a different endpoint
    /// (confirmed against lichess-org/api's game-export-gameId.yaml
    /// `AcceptPgnOrJson` header parameter), so this sets an explicit
    /// `Accept: application/json` rather than relying on a query param.
    /// Lichess offers extended export flags to authenticated requests.
    pub async fn export_game(&self, game_id: &str) -> Result<GameExport> {
        anyhow::ensure!(PgnGameId::is_valid(game_id), "This game does not have a valid Lichess ID.");
        let resp = self.send_with_service_wait("export_game", self.no_redirect_http()
            .get(format!("{}/game/export/{}", self.base_url, game_id))
            // lila defaults these to on only for a signed-in request
            // (PgnDump.requestPgnFlags with extended = ctx.isAuth): asked
            // for outright, review keeps them however the request reads.
            .query(&[("clocks", "true"), ("evals", "true"), ("opening", "true"), ("accuracy", "true")])
            .header(reqwest::header::ACCEPT, "application/json"))
            .await?;
        const UNREADABLE: &str = "Lichess returned an unreadable game. Try again.";
        let body = body_within(self.request_timeout, resp.bytes()).await.context(UNREADABLE)?;
        // Direct struct decoding accepts positional arrays; an untyped map can collapse duplicate IDs.
        anyhow::ensure!(body.iter().find(|byte| !byte.is_ascii_whitespace()) == Some(&b'{'), "{UNREADABLE}");
        let export: GameExport = serde_json::from_slice(&body).context(UNREADABLE)?;
        anyhow::ensure!(export.id == game_id, "Lichess returned a different game. Try again.");
        Ok(export)
    }

    pub async fn export_pgn(&self, game_id: PgnGameId) -> Result<PgnExport> {
        // Raw PGN preserves Lichess annotations byte for byte. Rebuilding it
        // loses metadata, and pgnInJson adds bytes to every review load.
        const MEDIA_TYPE: &str = "application/x-chess-pgn";
        let response = self.send_with_service_wait("export PGN", self.no_redirect_http()
            .get(format!("{}/game/export/{}", self.base_url, game_id.as_str()))
            .header(reqwest::header::ACCEPT, MEDIA_TYPE)
            .query(&[("clocks", "true"), ("evals", "true"), ("opening", "true"), ("literate", "true")]))
            .await?;
        let media_type = response.headers().get(reqwest::header::CONTENT_TYPE)
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.split(';').next());
        anyhow::ensure!(media_type.is_some_and(|value| value.trim().eq_ignore_ascii_case(MEDIA_TYPE)),
            "Lichess did not return PGN");
        PgnExport::from_response(game_id, body_within(self.request_timeout, response.bytes()).await?.to_vec())
    }

    pub async fn get_cloud_evaluation(&self, fen: &str) -> Result<Option<CloudEvaluation>> {
        // lila charges a signed-in lookup 1 of its daily per-IP budget and an
        // anonymous one 2 (controllers/Api.cloudEval). The lookup needs no
        // account, so a refused token falls back to asking anonymously.
        let request = |signed_in: bool| {
            let request = self.no_redirect_http()
                .get(format!("{}/api/cloud-eval", self.base_url))
                .query(&[("fen", fen), ("multiPv", "1")]);
            if signed_in { self.bearer(request) } else { request }
        };
        let mut resp = self.send_logged("get_cloud_evaluation", request(true)).await?;
        if resp.status() == reqwest::StatusCode::UNAUTHORIZED {
            resp = self.send_logged("get_cloud_evaluation", request(false)).await?;
        }
        if resp.status() == reqwest::StatusCode::NOT_FOUND {
            return Ok(None);
        }
        if !resp.status().is_success() {
            if let Some(error) = service_wait_error("get_cloud_evaluation", &resp) {
                return Err(error);
            }
            return Err(error_within(self.request_timeout, "get_cloud_evaluation", resp).await);
        }
        let evaluation = body_within(self.request_timeout, resp.json::<CloudEvaluation>()).await
            .context("Lichess returned an unreadable cloud evaluation. Try again.")?;
        // Lichess echoes the full FEN after replacing underscores and trimming.
        // A legal PV can fit another board, and comparing only pieces loses turn and rights.
        anyhow::ensure!(evaluation.fen == fen.replace('_', " ").trim(),
            "Lichess returned a cloud evaluation for a different position. Try again.");
        Ok(Some(evaluation))
    }

    pub async fn get_opening_explorer(
        &self, database: OpeningDatabase, root_fen: &str, play: &[String], chess960: bool,
    ) -> Result<OpeningExplorerData<OpeningExplorerSourceMove>> {
        self.get_opening_explorer_at(&self.explorer_url, database, root_fen, play, chess960).await
    }

    async fn get_opening_explorer_at(
        &self, base_url: &str, database: OpeningDatabase, root_fen: &str, play: &[String], chess960: bool,
    ) -> Result<OpeningExplorerData<OpeningExplorerSourceMove>> {
        let route = match database {
            OpeningDatabase::Masters => "masters",
            OpeningDatabase::Lichess => "lichess",
        };
        // Lichess's API spec lists OAuth2 on both databases since March 2026
        // ("The opening explorer now requires authentication"). The rated one
        // refuses anonymous reads; masters still answered them in December.
        let mut request = self.bearer(self.no_redirect_http().get(format!("{base_url}/{route}")))
            .query(&[("fen", root_fen), ("moves", "12"), ("topGames", "0")]);
        if !play.is_empty() {
            request = request.query(&[("play", play.join(","))]);
        }
        if database == OpeningDatabase::Lichess {
            request = request.query(&[("recentGames", "0")]);
            // As lila's explorerXhr sends it. The explorer indexes Chess960
            // with Standard under one exact-position key (its LilaVariant
            // maps both to chess), so a 960 position finds its own games.
            if chess960 {
                request = request.query(&[("variant", "chess960")]);
            }
        }
        let response = self.send_logged("opening explorer", request).await?;
        if !response.status().is_success() {
            if let Some(error) = service_wait_error("opening explorer", &response) {
                return Err(error);
            }
            return Err(error_within(self.request_timeout, "opening explorer", response).await);
        }
        body_within(self.request_timeout, response.json()).await
    }

    async fn post_with_service_wait(&self, context: &str, path: &str) -> Result<()> {
        self.send_with_service_wait(context, self.no_redirect_http().post(format!("{}{path}", self.base_url)))
            .await.map(drop)
    }

    pub async fn make_move(&self, game_id: &str, uci: &str) -> Result<()> {
        let game_id = lichess_id("make_move", game_id)?;
        self.post_with_service_wait("make_move", &format!("/api/board/game/{game_id}/move/{uci}")).await
    }

    pub async fn resign(&self, game_id: &str) -> Result<()> {
        let game_id = lichess_id("resign", game_id)?;
        self.post_with_service_wait("resign", &format!("/api/board/game/{game_id}/resign")).await
    }

    /// Same endpoint handles both offering a draw (when none is pending) and
    /// responding to the opponent's (accept=true to take it, false to decline) --
    /// confirmed against lichess-org/api's `api-board-game-gameId-draw-accept.yaml`.
    pub async fn draw(&self, game_id: &str, accept: bool) -> Result<()> {
        let game_id = lichess_id("draw", game_id)?;
        self.post_with_service_wait("draw", &format!("/api/board/game/{game_id}/draw/{accept}")).await
    }

    /// Offer/accept/decline takeback -- same offer-or-respond split as `draw`.
    pub async fn takeback(&self, game_id: &str, accept: bool) -> Result<()> {
        let game_id = lichess_id("takeback", game_id)?;
        self.post_with_service_wait("takeback", &format!("/api/board/game/{game_id}/takeback/{accept}")).await
    }

    /// Only legal before either side has made a move; Lichess itself rejects a
    /// late abort rather than us trying to replicate that rule client-side.
    pub async fn abort(&self, game_id: &str) -> Result<()> {
        let game_id = lichess_id("abort", game_id)?;
        self.post_with_service_wait("abort", &format!("/api/board/game/{game_id}/abort")).await
    }

    /// Withdraws a challenge this account made, an open link included
    /// (lila's apiCancel takes board:play).
    pub async fn cancel_challenge(&self, challenge_id: &str) -> Result<()> {
        let challenge_id = lichess_id("cancel_challenge", challenge_id)?;
        self.post_with_service_wait("cancel_challenge", &format!("/api/challenge/{challenge_id}/cancel")).await
    }

    pub async fn berserk(&self, game_id: &str) -> Result<()> {
        let game_id = lichess_id("berserk", game_id)?;
        self.post_with_service_wait("berserk", &format!("/api/board/game/{game_id}/berserk")).await
    }

    pub async fn add_time(&self, game_id: &str, seconds: u32) -> Result<()> {
        let game_id = lichess_id("add_time", game_id)?;
        self.post_with_service_wait("add_time", &format!("/api/round/{game_id}/add-time/{seconds}")).await
    }

    /// Only legal after Lichess's own `opponentGone` stream event has fired and
    /// its `claimWinInSeconds` has elapsed -- same "let the server be the
    /// authority" approach as `abort`, rather than running a local countdown.
    pub async fn claim_victory(&self, game_id: &str) -> Result<()> {
        let game_id = lichess_id("claim_victory", game_id)?;
        self.post_with_service_wait("claim_victory", &format!("/api/board/game/{game_id}/claim-victory")).await
    }

    /// Only legal after Lichess reports that the opponent has left.
    pub async fn claim_draw(&self, game_id: &str) -> Result<()> {
        let game_id = lichess_id("claim_draw", game_id)?;
        self.post_with_service_wait("claim_draw", &format!("/api/board/game/{game_id}/claim-draw")).await
    }

    /// Writes one preset to the game's player chat, the two players' private
    /// room. Confirmed against lichess-org/api's api-board-game-gameId-chat.yaml
    /// (294bdb4, L8-34): a `board:play` form POST with `room` and `text`.
    /// Lichess accepts it after the game has ended too. Taking a `ChatPreset`
    /// keeps any other text, and the spectator room, out of reach.
    pub async fn write_player_chat(&self, game_id: &str, preset: ChatPreset) -> Result<()> {
        let game_id = lichess_id("chat", game_id)?;
        self.send_with_service_wait("chat", self.no_redirect_http().post(format!("{}/api/board/game/{game_id}/chat", self.base_url))
            .form(&[("room", "player"), ("text", preset.text())]))
            .await.map(drop)
    }

    /// GET /api/board/game/{id}/chat: the player room's visible lines, oldest
    /// first, each with its author's user ID (lila PlayApi.getChat,
    /// ChatJsonView.boardApi). Read after the end, when the game stream has
    /// closed (lila GameStateStream stops at FinishGame) but chat goes on.
    pub async fn game_chat(&self, game_id: &str) -> Result<Vec<BoardChatLine>> {
        let game_id = lichess_id("game_chat", game_id)?;
        let resp = self.send_with_service_wait("game_chat",
            self.no_redirect_http().get(format!("{}/api/board/game/{game_id}/chat", self.base_url))).await?;
        body_within(self.request_timeout, resp.json::<Vec<BoardChatLine>>()).await
    }

    /// GET /api/challenge: the challenges sent to the account and those it sent.
    pub async fn get_challenges(&self) -> Result<ChallengeListResponse> {
        let resp = self
            .send_with_service_wait("get_challenges", self.no_redirect_http().get(format!("{}/api/challenge", self.base_url)))
            .await?;
        body_within(self.request_timeout, resp.json::<ChallengeListResponse>()).await
    }

    pub async fn get_challenge_terms(&self, id: &str) -> Result<ChallengeTerms> {
        let id = lichess_id("get_challenge_terms", id)?;
        let mut url = reqwest::Url::parse(&self.base_url)?;
        url.path_segments_mut().map_err(|_| anyhow!("Invalid Lichess URL"))?
            .pop_if_empty().extend(["api", "challenge", id, "show"]);
        let resp = self.send_with_service_wait("get_challenge_terms", self.no_redirect_http().get(url)).await?;
        let detail = body_within(self.request_timeout, resp.json::<ChallengeDetails>()).await?;
        anyhow::ensure!(detail.id == id, "Lichess returned details for another challenge");
        Ok(detail.terms)
    }

    /// A challenge's status as Lichess holds it: "created", "offline",
    /// "canceled", "declined" or "accepted" (lila Challenge.Status).
    pub async fn get_challenge_status(&self, id: &str) -> Result<String> {
        #[derive(serde::Deserialize)]
        struct Shown {
            id: String,
            status: String,
        }
        let id = lichess_id("get_challenge_status", id)?;
        let mut url = reqwest::Url::parse(&self.base_url)?;
        url.path_segments_mut().map_err(|_| anyhow!("Invalid Lichess URL"))?
            .pop_if_empty().extend(["api", "challenge", id, "show"]);
        let resp = self.send_with_service_wait("get_challenge_status", self.no_redirect_http().get(url)).await?;
        let shown = body_within(self.request_timeout, resp.json::<Shown>()).await?;
        anyhow::ensure!(shown.id == id, "Lichess returned another challenge");
        Ok(shown.status)
    }

    /// Whether an arena allows berserk. lila's tournament view writes
    /// `berserkable` only when true (Tournament.berserkable: no noBerserk and
    /// a clock that allows it).
    pub async fn get_arena_berserkable(&self, id: &str) -> Result<bool> {
        #[derive(serde::Deserialize)]
        struct Arena {
            id: String,
            #[serde(default)]
            berserkable: bool,
        }
        let id = lichess_id("get_arena_berserkable", id)?;
        let mut url = reqwest::Url::parse(&self.base_url)?;
        url.path_segments_mut().map_err(|_| anyhow!("Invalid Lichess URL"))?
            .pop_if_empty().extend(["api", "tournament", id]);
        let resp = self.send_with_service_wait("get_arena_berserkable", self.no_redirect_http().get(url)).await?;
        let arena = body_within(self.request_timeout, resp.json::<Arena>()).await?;
        anyhow::ensure!(arena.id == id, "Lichess returned another tournament");
        Ok(arena.berserkable)
    }

    pub async fn accept_challenge(&self, id: &str) -> Result<()> {
        let id = lichess_id("accept_challenge", id)?;
        self.post_with_service_wait("accept_challenge", &format!("/api/challenge/{id}/accept")).await
    }

    /// `reason` tells the challenger why, in their language (lichess-org/api
    /// api-challenge-challengeId-decline.yaml); without one Lichess says "generic".
    pub async fn decline_challenge(&self, id: &str, reason: Option<DeclineReason>) -> Result<()> {
        let id = lichess_id("decline_challenge", id)?;
        let request = self.no_redirect_http().post(format!("{}/api/challenge/{id}/decline", self.base_url));
        let request = match reason {
            Some(reason) => request.form(&[("reason", reason.as_str())]),
            None => request,
        };
        self.send_with_service_wait("decline_challenge", request).await.map(drop)
    }

    /// `/api/board/seek` is a long-poll endpoint, confirmed live against production:
    /// a fire-and-forget POST that doesn't keep reading the response never matched
    /// with an opponent in testing, while holding the same request open for ~20s
    /// matched immediately with a real player. The seek only stays active while this
    /// connection is held -- callers must keep draining the returned stream (its
    /// *content* isn't otherwise needed; the actual `gameStart` is delivered
    /// separately via the account event stream) until Lichess closes it on its own
    /// (matched, cancelled, or timed out), not drop it right after this returns.
    /// `rating_range` limits the opponents to that rating band; `None` (any
    /// opponent) leaves `ratingRange` out, as the spec advises ("Better left
    /// empty").
    pub async fn create_seek(
        &self,
        limit_seconds: u32,
        increment: u32,
        rated: bool,
        color: &str,
        rating_range: Option<RatingRange>,
        chess960: bool,
    ) -> Result<SeekLines> {
        let mut form = vec![
            ("rated", rated.to_string()),
            ("time", seek_minutes(limit_seconds)),
            ("increment", increment.to_string()),
        ];
        // Confirmed against api-board-seek.yaml: "Better left empty to automatically
        // get 50% white" -- an explicit "random" isn't documented as equivalent, so
        // omit the field rather than send a value the spec doesn't actually mention.
        if color != "random" {
            form.push(("color", color.to_string()));
        }
        form.extend(seek_rating_range_field(rating_range)?);
        form.extend(variant_form(chess960));
        let resp = self
            .send_stream("create_seek", self.stream_http.post(format!("{}/api/board/seek", self.base_url))
                .form(&form), true)
            .await?;
        let broken = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        let noted = broken.clone();
        let chunks = resp.bytes_stream().inspect(move |chunk| if chunk.is_err() {
            noted.store(true, std::sync::atomic::Ordering::Relaxed);
        });
        Ok(SeekLines { lines: lines_from_chunks(chunks), broken })
    }

    /// Withdraws the account's real-time seek at once (lila's
    /// boardApiHookCancel, by the account's own sri). A hang-up alone shows
    /// only at lila's next keep-alive write, up to 10 s later, while a pool
    /// can still pair the seek.
    pub async fn cancel_seek(&self) -> Result<()> {
        self.send_with_service_wait("cancel_seek", self.no_redirect_http().delete(format!("{}/api/board/seek", self.base_url)))
            .await.map(drop)
    }

    /// Confirmed against api-board-seek.yaml: with `days` instead of
    /// `time`/`increment` the seek is not streamed. Lichess answers at once
    /// with the seek's `id`, and the seek stays open until someone joins; the
    /// spec documents no way to cancel it. `color` belongs to the real-time
    /// branch of the schema only, so Lichess picks the sides. `ratingRange`
    /// sits in the part shared by both branches, so it applies here too.
    pub async fn create_correspondence_seek(
        &self, days: u32, rated: bool, rating_range: Option<RatingRange>, chess960: bool,
    ) -> Result<String> {
        let days = checked_correspondence_days(days)?;
        let mut form = vec![("rated", rated.to_string()), ("days", days.to_string())];
        form.extend(seek_rating_range_field(rating_range)?);
        form.extend(variant_form(chess960));
        let resp = self
            .send_with_service_wait("create_correspondence_seek",
                self.no_redirect_http().post(format!("{}/api/board/seek", self.base_url))
                    .form(&form))
            .await?;
        Ok(body_within(self.request_timeout, resp.json::<PostedSeek>()).await?.id)
    }

    /// Unlike `create_seek`, `/api/challenge/{username}` does NOT long-poll by
    /// default -- confirmed against lichess-org/api's api-challenge-username.yaml:
    /// without `keepAliveStream=true` it returns one plain JSON object immediately
    /// and the challenge expires after 20s regardless of what the client does
    /// afterward. `keepAliveStream=true` switches the response to the same
    /// held-open ndjson stream shape `create_seek` already relies on. Only
    /// real-time challenges expire after 20s; a correspondence challenge
    /// (`days`) stays open after the stream closes, so the friend can still
    /// accept it later.
    pub async fn create_challenge(
        &self,
        username: &str,
        clock: GameClock,
        rated: bool,
        color: &str,
        fen: Option<&str>,
        chess960: bool,
    ) -> Result<(String, Option<String>, std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>)> {
        let username = username.trim();
        // Lichess uses its historical syntax for existing names. Signup
        // rules reject some legacy names, and URL encoding allows invalid ones.
        anyhow::ensure!(
            (2..=30).contains(&username.len()) &&
                username.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-')),
            "Enter a Lichess username with 2–30 letters, digits, underscores, or hyphens."
        );
        // The literal routes are case-sensitive and user lookup is not.
        // Blocking both names loses valid targets, while URL escapes may be normalized.
        let username = match username {
            "ai" => "AI",
            "open" => "Open",
            _ => username,
        };
        let mut form = vec![("rated", rated.to_string())];
        form.extend(clock.challenge_form()?);
        form.extend([("keepAliveStream", "true".to_string()), ("color", color.to_string())]);
        form.extend(start_position_form(fen));
        form.extend(variant_form(chess960));
        let resp = self
            .send_direct_authenticated_stream("create_challenge", self.stream_http.post(format!("{}/api/challenge/{}", self.base_url, username))
                .form(&form))
            .await?;
        let mut lines = response_to_lines(resp);
        let first_line = crate::wake_timer::timeout(self.request_timeout, async {
            while let Some(line) = lines.next().await {
                if !line.trim().is_empty() {
                    return Ok(line);
                }
            }
            Err(anyhow!("Lichess closed the challenge before returning its ID"))
        })
        .await
        .map_err(|_| anyhow!("Timed out waiting for the Lichess challenge ID"))??;
        let challenge: CreatedGame = serde_json::from_str(&first_line)?;
        // Lichess's casing of the same name, never another player's.
        let opponent_name = challenge.dest_user.map(|dest| dest.name)
            .filter(|name| name.eq_ignore_ascii_case(username));
        Ok((challenge.id, opponent_name, lines))
    }

    /// Confirmed against lichess-org/api's api-challenge-ai.yaml: unlike seeks/user
    /// challenges, this starts a real game immediately (no accept/decline step, no
    /// long-poll to hold open) and isn't subject to the seek-only Rapid-speed floor
    /// (confirmed against lichess-org/lila's own SetupForm.scala/misc.scala -- that
    /// restriction only applies to `isBoardCompatible` seeks, not challenge/ai).
    /// It takes `days` with the clock omitted for a correspondence game.
    pub async fn challenge_ai(
        &self, level: u8, clock: GameClock, color: &str, fen: Option<&str>, chess960: bool,
    ) -> Result<String> {
        let mut form = vec![("level", level.to_string())];
        form.extend(clock.challenge_form()?);
        form.push(("color", color.to_owned()));
        form.extend(start_position_form(fen));
        form.extend(variant_form(chess960));
        let resp = self
            .send_with_service_wait("challenge_ai", self.no_redirect_http().post(format!("{}/api/challenge/ai", self.base_url))
                .form(&form))
            .await?;
        Ok(body_within(self.request_timeout, resp.json::<CreatedGame>()).await?.id)
    }

    /// Confirmed against lichess-org/api's ChallengeOpenJson.yaml: unlike
    /// `create_seek`/`create_challenge`, this returns one plain JSON object
    /// immediately. The links stay valid for 24 hours and two players must
    /// join. If the authenticated player joins, `gameStart` arrives on the
    /// account event stream.
    pub async fn create_open_challenge(
        &self,
        limit_seconds: u32,
        increment: u32,
        rated: bool,
        chess960: bool,
    ) -> Result<ChallengeOpenJson> {
        let mut form = vec![
            ("rated", rated.to_string()),
            ("clock.limit", limit_seconds.to_string()),
            ("clock.increment", increment.to_string()),
        ];
        form.extend(variant_form(chess960));
        let resp = self
            .send_with_service_wait("create_open_challenge", self.no_redirect_http().post(format!("{}/api/challenge/open", self.base_url))
                .form(&form))
            .await?;
        body_within(self.request_timeout, resp.json::<ChallengeOpenJson>()).await
    }

    /// The Board API's stream of one of the player's games.
    pub async fn stream_game(
        &self,
        game_id: &str,
    ) -> Result<std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>> {
        self.stream_lines(&format!("/api/board/game/stream/{}", lichess_id("game_stream", game_id)?)).await
    }

    /// Any game's public stream, which carries its rules.
    pub async fn stream_public_game(
        &self,
        game_id: &str,
    ) -> Result<std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>> {
        self.stream_lines(&format!("/api/stream/game/{}", lichess_id("public_game_stream", game_id)?)).await
    }

    pub async fn stream_lines(
        &self,
        url_path: &str,
    ) -> Result<std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>> {
        // A redirected request could drop its bearer and make a valid account look unauthorized.
        let resp = self
            .send_direct_authenticated_stream(
                &format!("stream {url_path}"),
                self.stream_http.get(format!("{}{}", self.base_url, url_path)),
            )
            .await?;
        Ok(response_to_lines(resp))
    }
}

/// Shared by every streaming/long-poll endpoint (`stream_lines`, `create_seek`,
/// `create_challenge`): turns a successful response's body into a stream of lines.
fn response_to_lines(
    resp: reqwest::Response,
) -> std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>> {
    lines_from_chunks(resp.bytes_stream())
}

/// A real-time seek's stream. Its lines end alike when Lichess closes it
/// (paired, or the seek gone) and when the connection breaks, which lila
/// may not notice for 10 s while a pool can still pair the seek.
pub struct SeekLines {
    pub lines: std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>,
    broken: std::sync::Arc<std::sync::atomic::AtomicBool>,
}

impl SeekLines {
    /// Whether the lines ended on a failed read rather than Lichess's close.
    pub fn broke(&self) -> bool {
        self.broken.load(std::sync::atomic::Ordering::Relaxed)
    }
}

/// The longest stream line kept. Lichess's longest, a long game's
/// gameFull, is a few KiB; a body with no newlines (a captive portal's
/// page, a broken proxy) would otherwise be held whole.
const MAX_STREAM_LINE_BYTES: usize = 1024 * 1024;

// HTTP chunks can split a UTF-8 character. Decoding each chunk corrupts it,
// while buffering the entire response never delivers a live board update.
fn lines_from_chunks<C, E>(
    chunks: impl futures_util::Stream<Item = Result<C, E>> + Send + 'static,
) -> std::pin::Pin<Box<dyn futures_util::Stream<Item = String> + Send>>
where
    C: AsRef<[u8]> + Send,
    E: std::fmt::Display + Send,
{
    struct State<S> {
        chunks: std::pin::Pin<Box<S>>,
        carry: Vec<u8>,
        // Dropping a line past MAX_STREAM_LINE_BYTES up to its newline.
        skipping: bool,
        pending: std::collections::VecDeque<String>,
        chunks_exhausted: bool,
    }

    let state = State {
        chunks: Box::pin(chunks),
        carry: Vec::new(),
        skipping: false,
        pending: std::collections::VecDeque::new(),
        chunks_exhausted: false,
    };

    Box::pin(futures_util::stream::unfold(state, |mut state| async move {
        loop {
            if let Some(line) = state.pending.pop_front() {
                return Some((line, state));
            }
            if state.chunks_exhausted {
                return None;
            }
            match state.chunks.next().await {
                Some(Ok(chunk)) => {
                    for segment in chunk.as_ref().split_inclusive(|byte| *byte == b'\n') {
                        let (body, ends) = match segment.strip_suffix(b"\n") {
                            Some(body) => (body, true),
                            None => (segment, false),
                        };
                        if !state.skipping {
                            state.carry.extend_from_slice(body);
                        }
                        if state.carry.len() > MAX_STREAM_LINE_BYTES {
                            log::warn!("dropped a stream line over {MAX_STREAM_LINE_BYTES} bytes");
                            state.carry = Vec::new();
                            state.skipping = true;
                        }
                        if ends {
                            if !std::mem::take(&mut state.skipping) {
                                state.pending.push_back(String::from_utf8_lossy(&state.carry).into_owned());
                            }
                            state.carry.clear();
                        }
                    }
                }
                Some(Err(error)) => {
                    log::warn!("stream chunk read error: {error}");
                    return None;
                }
                None => {
                    // Only a clean close can complete a record without a newline.
                    if state.carry.is_empty() {
                        return None;
                    }
                    state.chunks_exhausted = true;
                    let line = String::from_utf8_lossy(&state.carry).into_owned();
                    return Some((line, state));
                }
            }
        }
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    use tokio::net::{TcpListener, TcpStream};
    use tokio::sync::oneshot;
    use wiremock::matchers::{body_string, body_string_contains, header, method, path};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    async fn accept_http_request(server: TcpListener) -> BufReader<TcpStream> {
        let (socket, _) = server.accept().await.unwrap();
        let mut socket = BufReader::new(socket);
        loop {
            let mut header = String::new();
            assert_ne!(socket.read_line(&mut header).await.unwrap(), 0);
            if header == "\r\n" {
                return socket;
            }
        }
    }

    #[test]
    fn retry_after_accepts_delay_and_http_dates_without_relying_on_local_clock_accuracy() {
        let mut headers = reqwest::header::HeaderMap::new();
        let received_at = httpdate::parse_http_date("Sun, 06 Nov 1994 08:49:37 GMT").unwrap();
        assert_eq!(response_retry_after(&headers, received_at), None);
        for (value, expected) in [
            ("120", Some(120)),
            ("0", Some(0)),
            ("+120", None),
            ("120.5", None),
            ("3600", Some(3600)),
            ("99999999", Some(3600)),
            ("18446744073709551616", Some(3600)),
            ("Fri, 06 Nov 2099 08:51:37 GMT", Some(3600)),
            ("Sun, 06 Nov 1994 08:51:37 GMT", Some(120)),
            ("Sunday, 06-Nov-94 08:51:37 GMT", Some(120)),
            ("Sun Nov  6 08:51:37 1994", Some(120)),
            ("Sun, 06 Nov 1994 08:49:30 GMT", None),
        ] {
            headers.insert(reqwest::header::RETRY_AFTER, reqwest::header::HeaderValue::from_static(value));
            assert_eq!(response_retry_after(&headers, received_at), expected.map(Duration::from_secs), "{value}");
        }
        headers.insert(reqwest::header::RETRY_AFTER, reqwest::header::HeaderValue::from_static("Sun, 06 Nov 1994 08:51:37 GMT"));
        headers.insert(reqwest::header::DATE, reqwest::header::HeaderValue::from_static("Sun, 06 Nov 1994 08:49:37 GMT"));
        assert_eq!(response_retry_after(&headers, received_at + Duration::from_secs(500)), Some(Duration::from_secs(120)));
        headers.insert(reqwest::header::DATE, reqwest::header::HeaderValue::from_static("invalid"));
        assert_eq!(response_retry_after(&headers, received_at), Some(Duration::from_secs(120)));
    }

    #[tokio::test]
    async fn retry_after_does_not_wait_for_the_rate_limit_body() {
        let error = stalled_stream_error(
            b"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 120\r\nContent-Length: 80\r\n\r\n",
            Duration::from_secs(20),
        ).await;
        assert_eq!(http_retry_after(&error, reqwest::StatusCode::TOO_MANY_REQUESTS), Some(Duration::from_secs(120)));
    }

    #[tokio::test]
    async fn maintenance_hints_do_not_wait_for_the_service_unavailable_body() {
        for route in ["/api/games/user/test", "/game/export/testgame", "/api/stream/event",
            "/api/board/game/stream/testgame", "/api/users/status", "/api/challenge", "/api/account/playing",
            "/api/account", "/api/cloud-eval", "/masters", "/lichess",
            "/api/board/seek", "/api/challenge/opponent", "/api/challenge/ai", "/api/challenge/open",
            "/api/challenge/invite01/accept", "/api/challenge/invite01/decline",
            "/api/round/testgame/add-time/15", "/api/board/game/testgame/resign", "/api/board/game/testgame/move/e2e4"] {
            let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let client = LichessClient::with_base_url("test-token".into(), format!("http://{}", server.local_addr().unwrap()));
            let (release, hold) = oneshot::channel();
            let writer = tokio::spawn(async move {
                let mut socket = accept_http_request(server).await;
                socket.write_all(b"HTTP/1.1 503 Service Unavailable\r\nRetry-After: 120\r\nContent-Length: 80\r\n\r\n").await.unwrap();
                hold.await.unwrap();
            });
            let error = tokio::time::timeout(Duration::from_secs(3), async {
                match route {
                    "/api/games/user/test" => client.get_game_history_page("test", &GameHistoryFilters::default(), None).await.unwrap_err(),
                    "/game/export/testgame" => client.export_game("testgame").await.unwrap_err(),
                    "/api/users/status" => client.get_user_statuses(&["test".into()]).await.unwrap_err(),
                    "/api/challenge" => client.get_challenges().await.unwrap_err(),
                    "/api/account/playing" => client.get_playing().await.unwrap_err(),
                    "/api/account" => client.get_account().await.unwrap_err(),
                    "/api/cloud-eval" => client.get_cloud_evaluation("test").await.unwrap_err(),
                    "/masters" => client.get_opening_explorer_at(&client.base_url, OpeningDatabase::Masters, "test", &[], false).await.unwrap_err(),
                    "/lichess" => client.get_opening_explorer_at(&client.base_url, OpeningDatabase::Lichess, "test", &[], false).await.unwrap_err(),
                    "/api/board/seek" => client.create_seek(600, 0, false, "random", None, false).await.err().unwrap(),
                    "/api/challenge/opponent" => client.create_challenge("opponent", GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "random", None, false).await.err().unwrap(),
                    "/api/challenge/ai" => client.challenge_ai(3, GameClock::RealTime { limit_seconds: 600, increment: 0 }, "random", None, false).await.unwrap_err(),
                    "/api/challenge/open" => client.create_open_challenge(600, 0, false, false).await.unwrap_err(),
                    "/api/challenge/invite01/accept" => client.accept_challenge("invite01").await.unwrap_err(),
                    "/api/challenge/invite01/decline" => client.decline_challenge("invite01", None).await.unwrap_err(),
                    "/api/round/testgame/add-time/15" => client.add_time("testgame", 15).await.unwrap_err(),
                    "/api/board/game/testgame/resign" => client.resign("testgame").await.unwrap_err(),
                    "/api/board/game/testgame/move/e2e4" => client.make_move("testgame", "e2e4").await.unwrap_err(),
                    _ => client.stream_lines(route).await.err().unwrap(),
                }
            }).await.expect("request waited for the error body");
            assert_eq!(http_retry_after(&error, reqwest::StatusCode::SERVICE_UNAVAILABLE), Some(Duration::from_secs(120)));
            release.send(()).unwrap();
            writer.await.unwrap();
        }
    }

    #[tokio::test]
    async fn service_unavailable_keeps_diagnostics_when_no_wait_applies() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (route, hint) in [
            ("/game/export/testgame", "0"),
            ("/game/export/testgame", "invalid"),
            ("/api/games/user/test", "0"),
            ("/api/games/user/test", "invalid"),
            ("/api/stream/event", "0"),
            ("/api/board/game/stream/testgame", "invalid"),
            ("/api/users/status", "0"),
            ("/api/challenge", "invalid"),
            ("/api/account/playing", "invalid"),
            ("/api/account", "0"),
            ("/api/board/seek", "invalid"),
        ] {
            let verb = if route == "/api/board/seek" { "POST" } else { "GET" };
            let mock = Mock::given(method(verb)).and(path(route))
                .respond_with(ResponseTemplate::new(503).insert_header("Retry-After", hint)
                    .set_body_json(serde_json::json!({"error": "Temporarily offline"})))
                .expect(1).mount_as_scoped(&server).await;
            let error = match route {
                "/api/account" => client.get_account().await.unwrap_err(),
                "/api/games/user/test" => client.get_game_history_page("test", &GameHistoryFilters::default(), None).await.unwrap_err(),
                "/api/stream/event" | "/api/board/game/stream/testgame" => client.stream_lines(route).await.err().unwrap(),
                "/api/users/status" => client.get_user_statuses(&["test".into()]).await.unwrap_err(),
                "/api/challenge" => client.get_challenges().await.unwrap_err(),
                "/api/account/playing" => client.get_playing().await.unwrap_err(),
                "/api/board/seek" => client.create_seek(600, 0, false, "random", None, false).await.err().unwrap(),
                _ => client.export_game("testgame").await.unwrap_err(),
            };
            assert!(error.to_string().contains("Temporarily offline"));
            assert!(http_retry_after(&error, reqwest::StatusCode::SERVICE_UNAVAILABLE).is_none());
            drop(mock);
        }
    }

    #[test]
    fn http_error_reasons_fit_on_one_line_without_losing_short_messages() {
        assert_eq!(http_error_reason(br#"{"error":"Missing scope: challenge:read"}"#, false).as_deref(),
                   Some("Missing scope: challenge:read"));
        assert_eq!(http_error_reason(b"\n Service \t unavailable \r\n", false).as_deref(),
                   Some("Service unavailable"));
        assert_eq!(http_error_reason(br#"{"error":"Try\nagain\u0000later\u2028please"}"#, false).as_deref(),
                   Some("Try\u{fffd}again\u{fffd}later\u{fffd}please"));
        // A refused form names its reason by field (lila CtrlErrors).
        assert_eq!(http_error_reason(br#"{"error":{"global":["Invalid clock"]},"global":["Invalid clock"]}"#, false).as_deref(),
                   Some("Invalid clock"));
        assert_eq!(http_error_reason(br#"{"error":{"fen":["Invalid FEN"],"global":["Can't be rated"]}}"#, false).as_deref(),
                   Some("Can't be rated"));
        assert_eq!(http_error_reason(br#"{"error":{"clock.limit":["Must be at most 10800"]}}"#, false).as_deref(),
                   Some("clock.limit: Must be at most 10800"));
        for body in [
            &b"<!doctype HTML>Gateway error"[..],
            &b"<HtMl>Gateway error"[..],
            &b""[..],
            &br#"{"error":{}}"#[..],
            &br#"{"error":{"global":[]}}"#[..],
            &br#"{"error":7}"#[..],
            &br#"{"error":"truncated"#[..],
        ] {
            assert_eq!(http_error_reason(body, false), None);
        }

        let preview = format!("{}...", "♞".repeat(240));
        let long = "♞".repeat(300);
        let json = serde_json::json!({ "error": long }).to_string();
        assert_eq!(http_error_reason(json.as_bytes(), false).as_deref(), Some(preview.as_str()));
        assert_eq!(http_error_reason(json.as_bytes(), true), None);
        assert_eq!(http_error_reason(long.as_bytes(), true).as_deref(), Some(preview.as_str()));
    }

    #[tokio::test]
    async fn oversized_http_error_finishes_before_the_chunked_body_ends() {
        let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", server.local_addr().unwrap());
        let (release, finalize) = oneshot::channel::<()>();
        let writer = tokio::spawn(async move {
            let mut socket = accept_http_request(server).await;
            socket.write_all(b"HTTP/1.1 503 Service Unavailable\r\nTransfer-Encoding: chunked\r\n\r\n").await.unwrap();
            for _ in 0..3 {
                socket.write_all(b"800\r\n").await.unwrap();
                socket.write_all(&[b'x'; 2048]).await.unwrap();
                socket.write_all(b"\r\n").await.unwrap();
            }
            let _ = finalize.await;
        });
        let client = LichessClient::with_base_url("test-token".into(), endpoint);
        let result = tokio::time::timeout(Duration::from_secs(3), client.export_game("testgame")).await;
        drop(release);
        writer.await.unwrap();

        let error = result.expect("error should return before EOF").unwrap_err();
        let status = error.downcast_ref::<HttpResponseError>().unwrap();
        assert_eq!(status.status, reqwest::StatusCode::SERVICE_UNAVAILABLE);
        assert_eq!(status.reason.as_deref(), Some(format!("{}...", "x".repeat(240)).as_str()));
    }

    async fn read_http_stream(response: &'static [u8]) -> Vec<String> {
        let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", server.local_addr().unwrap());
        let task = tokio::spawn(async move {
            let mut socket = accept_http_request(server).await;
            socket.write_all(response).await.unwrap();
            socket.shutdown().await.unwrap();
        });
        let client = LichessClient::with_base_url("test-token".into(), endpoint);
        let lines = client.stream_lines("/test").await.unwrap();
        let result = lines.collect().await;
        task.await.unwrap();
        result
    }

    async fn stalled_stream_error(response: &'static [u8], request_timeout: Duration) -> anyhow::Error {
        let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", server.local_addr().unwrap());
        let (sent, observed) = oneshot::channel();
        let (release, hold) = oneshot::channel();
        let task = tokio::spawn(async move {
            let mut socket = accept_http_request(server).await;
            socket.write_all(response).await.unwrap();
            sent.send(()).unwrap();
            let _ = hold.await;
        });
        let mut client = LichessClient::with_base_url("test-token".into(), endpoint);
        client.request_timeout = request_timeout;
        let result = tokio::time::timeout(Duration::from_secs(2), client.stream_lines("/test")).await;
        release.send(()).unwrap();
        task.await.unwrap();
        observed.await.expect("HTTP peer must have accepted the request");
        result.expect("stream setup should finish before the observation deadline").err().unwrap()
    }

    // reqwest's own timeout stands still while the tablet sleeps: a body
    // read is bounded by the wake timer too.
    #[tokio::test]
    async fn a_body_read_ends_at_its_wait() {
        let read = std::future::pending::<std::result::Result<(), reqwest::Error>>();
        let error = body_within(Duration::from_millis(50), read).await.unwrap_err();
        assert_eq!(error.to_string(), "timed out reading Lichess's response");
        assert_eq!(body_within(Duration::from_millis(50), async { Ok::<_, anyhow::Error>(7) }).await.unwrap(), 7);
        // The player reads it as Lichess not answering, as with the headers,
        // and a request it cut off may still have done its work.
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.");
        assert!(!lichess_answered(&error) && outcome_unknown(&error));
        let wrapped = error.context("couldn't load the list");
        assert_eq!(user_facing_reason(&wrapped), "Lichess didn't answer in time. Try again.");
    }

    #[tokio::test]
    async fn stalled_stream_headers_return_a_timeout() {
        let error = stalled_stream_error(b"", Duration::from_millis(200)).await;
        assert!(error.to_string().contains("timed out waiting for Lichess"), "{error}");
    }

    #[tokio::test]
    async fn stalled_stream_headers_explain_the_timeout_to_the_player() {
        let error = stalled_stream_error(b"", Duration::from_millis(200)).await;
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.");
    }

    #[tokio::test]
    async fn failed_moves_read_as_short_reasons_without_endpoints_or_urls() {
        let server = MockServer::start().await;
        let cases = [
            (ResponseTemplate::new(400).set_body_string(r#"{"error":"Not your turn, or game already over"}"#),
             "Not your turn, or game already over"),
            (ResponseTemplate::new(400).set_body_string(""), "Lichess refused this request (HTTP 400)."),
            (ResponseTemplate::new(403).set_body_string(""), "Lichess denied this request."),
            (ResponseTemplate::new(404).set_body_string(""), "Lichess couldn't find it."),
            (ResponseTemplate::new(502).insert_header("content-type", "text/html").set_body_string("<html>"),
             "Lichess is having trouble. Try again shortly."),
            (ResponseTemplate::new(500).set_body_string(r#"{"error":"Internal server error"}"#),
             "Lichess is having trouble. Try again shortly."),
            (ResponseTemplate::new(504).insert_header("content-type", "text/html").set_body_string("<html>"),
             "Lichess didn't answer in time. Try again."),
            (ResponseTemplate::new(429), "Lichess is limiting requests. Wait before trying again."),
        ];
        for (index, (response, expected)) in cases.into_iter().enumerate() {
            let game = format!("game{index:04}");
            Mock::given(method("POST")).and(path(format!("/api/board/game/{game}/move/e2e4")))
                .respond_with(response).mount(&server).await;
            let client = LichessClient::with_base_url("tok".into(), server.uri());
            let error = client.make_move(&game, "e2e4").await.unwrap_err();
            assert_eq!(user_facing_reason(&error), expected, "{error}");
        }
    }

    // An id goes into the path as it is, and URL parsing resolves dot
    // segments and starts a query at `?`: one that is not a lila id would
    // reach another route.
    #[tokio::test]
    async fn ids_that_would_reach_another_route_are_refused_unsent() {
        let server = MockServer::start().await;
        Mock::given(wiremock::matchers::any()).respond_with(ResponseTemplate::new(200).set_body_string("{}"))
            .mount(&server).await;
        let client = LichessClient::with_base_url("tok".into(), server.uri());
        let preset = ChatPreset::parse("Hello").unwrap();
        let long = "a".repeat(33);
        for id in ["x/../../board/seek?", "../../account", "a?b", "a#b", "a%2Fb", "", "g1.", "é", long.as_str()] {
            let failures = [
                client.make_move(id, "e2e4").await.err(), client.resign(id).await.err(),
                client.draw(id, true).await.err(), client.takeback(id, false).await.err(),
                client.abort(id).await.err(), client.berserk(id).await.err(),
                client.add_time(id, 15).await.err(), client.claim_victory(id).await.err(),
                client.claim_draw(id).await.err(), client.write_player_chat(id, preset).await.err(),
                client.accept_challenge(id).await.err(), client.decline_challenge(id, None).await.err(),
                client.stream_game(id).await.err(), client.stream_public_game(id).await.err(),
                client.get_challenge_terms(id).await.err(),
                client.get_arena_berserkable(id).await.err(),
            ];
            for failure in failures {
                let failure = failure.unwrap_or_else(|| panic!("{id:?} is refused"));
                assert_eq!(user_facing_reason(&failure), "Lichess couldn't find it.", "{failure:#}");
            }
        }
        assert!(server.received_requests().await.unwrap().is_empty(), "nothing reaches Lichess");
        // The ids lila makes, and the test ids beside them, still go out.
        for id in ["abcd1234", "abcd1234WXYZ", "g1"] {
            client.resign(id).await.unwrap();
            client.accept_challenge(id).await.unwrap();
        }
        assert_eq!(server.received_requests().await.unwrap().len(), 6);
    }

    // Home and sign-in keep connection advice, and the offline state, for a
    // Lichess that could not be reached; an error status or a reply that did
    // not parse came from a Lichess that answered.
    #[tokio::test]
    async fn a_reply_lichess_sent_is_told_apart_from_an_unreachable_one() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("tok".into(), server.uri());
        Mock::given(method("GET")).and(path("/api/account/playing"))
            .respond_with(ResponseTemplate::new(500)).up_to_n_times(1).mount(&server).await;
        let error = client.get_playing().await.unwrap_err();
        assert!(lichess_answered(&error), "{error:#}");
        assert_eq!(user_facing_reason(&error), "Lichess is having trouble. Try again shortly.");

        Mock::given(method("GET")).and(path("/api/account/playing"))
            .respond_with(ResponseTemplate::new(200).set_body_string("{\"nowPlaying\": [{\"gameId\": 7}]}"))
            .mount(&server).await;
        let error = client.get_playing().await.unwrap_err();
        assert!(lichess_answered(&error), "{error:#}");
        assert_eq!(user_facing_reason(&error), "Lichess sent a reply this app couldn't read. Try again shortly.");

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        drop(listener);
        let error = LichessClient::with_base_url("tok".into(), endpoint).get_playing().await.unwrap_err();
        assert!(!lichess_answered(&error), "{error:#}");
    }

    #[tokio::test]
    async fn an_unreachable_server_reads_as_a_connection_problem() {
        // Bind then drop a listener so the port refuses connections.
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        drop(listener);
        let client = LichessClient::with_base_url("tok".into(), endpoint);
        let error = client.make_move("abcd1234", "e2e4").await.unwrap_err();
        assert!(format!("{error:#}").contains("127.0.0.1"), "the logged error keeps the URL: {error:#}");
        assert_eq!(user_facing_reason(&error), "Couldn't reach Lichess. Check the connection.");
    }

    #[tokio::test]
    async fn slow_and_cut_off_replies_read_plainly() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/abcd1234/move/e2e4"))
            .respond_with(ResponseTemplate::new(200).set_delay(Duration::from_millis(500)))
            .mount(&server).await;
        let mut client = LichessClient::with_base_url("tok".into(), server.uri());
        client.request_timeout = Duration::from_millis(20);
        let error = client.make_move("abcd1234", "e2e4").await.unwrap_err();
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.");

        // Each reply promises more body than it sends, then hangs up.
        for (head, expected) in [
            ("HTTP/1.1 200 OK\r\nContent-Type: application/json", "The connection to Lichess failed. Try again."),
            ("HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json", "Lichess is having trouble. Try again shortly."),
        ] {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let endpoint = format!("http://{}", listener.local_addr().unwrap());
            let lichess = tokio::spawn(async move {
                let mut socket = accept_http_request(listener).await;
                socket.write_all(format!("{head}\r\nContent-Length: 80\r\n\r\n{{\"nowPl").as_bytes()).await.unwrap();
            });
            let error = LichessClient::with_base_url("tok".into(), endpoint).get_playing().await.unwrap_err();
            lichess.await.unwrap();
            assert_eq!(user_facing_reason(&error), expected, "{error:#}");
        }
    }

    #[tokio::test]
    async fn an_html_error_page_is_never_shown_as_a_reason() {
        // A page that opens with neither <html> nor a doctype is known by its type.
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/abcd1234/move/e2e4"))
            .respond_with(ResponseTemplate::new(400)
                .set_body_raw("<head><title>400</title></head> Bad request", "Text/HTML; charset=utf-8"))
            .mount(&server).await;
        let client = LichessClient::with_base_url("tok".into(), server.uri());
        let error = client.make_move("abcd1234", "e2e4").await.unwrap_err();
        assert_eq!(user_facing_reason(&error), "Lichess refused this request (HTTP 400).", "{error:#}");
    }

    #[tokio::test]
    async fn a_challenge_stream_that_ends_without_an_id_is_an_error() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/challenge/opponent"))
            .respond_with(ResponseTemplate::new(200).set_body_string("\n\n"))
            .mount(&server).await;
        let client = LichessClient::with_base_url("tok".into(), server.uri());
        let error = client.create_challenge("opponent", GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "random", None, false)
            .await.err().unwrap();
        assert_eq!(error.to_string(), "Lichess closed the challenge before returning its ID");
    }

    #[tokio::test]
    async fn a_withdrawn_challenge_is_named_as_such() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/challenge/gone/accept"))
            .respond_with(ResponseTemplate::new(404).set_body_json(serde_json::json!({"error": "Not found"})))
            .mount(&server).await;
        Mock::given(method("POST")).and(path("/api/challenge/full/accept"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({"error": "You are already playing"})))
            .mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let gone = client.accept_challenge("gone").await.unwrap_err();
        assert_eq!(challenge_response_reason(&gone), "This challenge is no longer available.");
        let refused = client.accept_challenge("full").await.unwrap_err();
        assert_eq!(challenge_response_reason(&refused), "You are already playing", "Lichess's own reason otherwise");
    }

    #[tokio::test]
    async fn stalled_stream_error_body_keeps_the_http_status() {
        let error = stalled_stream_error(
            b"HTTP/1.1 403 Forbidden\r\nContent-Length: 80\r\n\r\n{\"error\":\"partial",
            Duration::from_millis(200),
        ).await;
        assert!(is_auth_rejection(&error));
        assert_eq!(board_stream_rejection(&error), Some("Lichess denied access to this game."));
    }

    #[test]
    fn a_bare_not_found_gives_way_to_what_was_not_found() {
        for body in ["Not found", " not found. ", "NOT FOUND"] {
            let error = http_response_error("game_stream", reqwest::StatusCode::NOT_FOUND, short_error_reason(body, false));
            assert_eq!(board_stream_rejection(&error), Some("Lichess couldn't find this game."), "{body:?}");
            assert_eq!(user_facing_reason(&error), "Lichess couldn't find it.", "{body:?}");
        }
        let specific = http_response_error("game_stream", reqwest::StatusCode::NOT_FOUND, short_error_reason("No such game", false));
        assert_eq!(board_stream_rejection(&specific), Some("No such game"), "a specific reason is kept");
    }

    #[tokio::test]
    async fn stream_unauthorized_does_not_wait_for_the_error_body() {
        let error = stalled_stream_error(
            b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 80\r\n\r\n",
            Duration::from_secs(20),
        ).await;
        assert!(is_unauthorized(&error));
    }

    #[tokio::test]
    async fn successful_response_body_survives_its_setup_deadline() {
        let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", server.local_addr().unwrap());
        let (release, hold) = oneshot::channel();
        let server = tokio::spawn(async move {
            let mut socket = accept_http_request(server).await;
            socket.write_all(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n6\r\nfirst\n\r\n").await.unwrap();
            hold.await.unwrap();
            socket.write_all(b"7\r\nsecond\n\r\n0\r\n\r\n").await.unwrap();
        });

        let mut client = LichessClient::with_base_url("test-token".into(), endpoint);
        client.request_timeout = Duration::from_millis(200);
        let mut lines = client.stream_lines("/test").await.unwrap();
        assert_eq!(lines.next().await.as_deref(), Some("first"));
        assert!(tokio::time::timeout(client.request_timeout * 2, lines.next()).await.is_err());
        release.send(()).unwrap();
        assert_eq!(lines.next().await.as_deref(), Some("second"));
        assert!(lines.next().await.is_none());
        server.await.unwrap();
    }

    #[tokio::test]
    async fn streamed_json_preserves_utf8_split_between_http_chunks() {
        let lines = read_http_stream(
            b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\na\r\n{\"name\":\"\xc3\r\n4\r\n\xa9\"}\n\r\n0\r\n\r\n",
        ).await;
        assert_eq!(lines, [r#"{"name":"é"}"#]);
    }

    #[tokio::test]
    async fn interrupted_http_stream_keeps_complete_lines_and_discards_the_tail() {
        let lines = read_http_stream(
            b"HTTP/1.1 200 OK\r\nContent-Length: 64\r\n\r\ncomplete\n{\"done\":\"accepted\"}",
        ).await;
        assert_eq!(lines, ["complete"]);
    }

    #[tokio::test]
    async fn board_stream_distinguishes_game_rejection_from_other_http_failures() {
        let server = MockServer::start().await;
        for status in [400, 401, 403, 404, 429, 503] {
            Mock::given(method("GET"))
                .and(path(format!("/api/board/game/stream/{status}")))
                .respond_with(ResponseTemplate::new(status))
                .mount(&server)
                .await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (status, rejected) in [
            (400, true), (401, false), (403, true), (404, true), (429, false), (503, false),
        ] {
            let failure = client.stream_lines(&format!("/api/board/game/stream/{status}")).await.err().unwrap();
            assert_eq!(board_stream_rejection(&failure).is_some(), rejected, "HTTP {status}");
            assert_eq!(is_unauthorized(&failure), status == 401, "HTTP {status}");
        }
    }

    #[tokio::test]
    async fn lines_from_chunks_reassembles_a_json_line_split_across_two_chunks() {
        // The exact E1 regression scenario: an HTTP chunk boundary lands
        // mid-line. A plain per-chunk `.lines()` call would previously yield
        // two unparseable fragments here instead of one complete line.
        let chunks = vec![
            Ok::<_, reqwest::Error>(br#"{"type":"gameState","statu"#.as_slice()),
            Ok(b"s\":\"started\"}\n".as_slice()),
        ];
        let mut lines = lines_from_chunks(futures_util::stream::iter(chunks));
        let mut collected = Vec::new();
        while let Some(line) = lines.next().await {
            collected.push(line);
        }
        assert_eq!(collected, vec![r#"{"type":"gameState","status":"started"}"#.to_string()]);
    }

    #[tokio::test]
    async fn lines_from_chunks_splits_multiple_complete_lines_from_one_chunk() {
        let chunks = [Ok::<_, reqwest::Error>(b"line-one\nline-two\nline-three\n")];
        let mut lines = lines_from_chunks(futures_util::stream::iter(chunks));
        let mut collected = Vec::new();
        while let Some(line) = lines.next().await {
            collected.push(line);
        }
        assert_eq!(collected, vec!["line-one".to_string(), "line-two".to_string(), "line-three".to_string()]);
    }

    #[tokio::test]
    async fn lines_from_chunks_flushes_a_trailing_line_with_no_final_newline() {
        // The connection closing right after the last line, before a
        // trailing '\n' arrives, must still surface that line rather than
        // silently dropping it.
        let chunks = [Ok::<_, reqwest::Error>(b"complete\nincomplete-tail")];
        let mut lines = lines_from_chunks(futures_util::stream::iter(chunks));
        let mut collected = Vec::new();
        while let Some(line) = lines.next().await {
            collected.push(line);
        }
        assert_eq!(collected, vec!["complete".to_string(), "incomplete-tail".to_string()]);
    }

    // A body with no newlines is not held whole: a line past the cap is
    // dropped up to its newline, across chunks, and the next line kept.
    #[tokio::test]
    async fn lines_from_chunks_drops_a_line_past_the_cap() {
        let half = vec![b'x'; MAX_STREAM_LINE_BYTES / 2 + 1];
        let longest = vec![b'y'; MAX_STREAM_LINE_BYTES];
        let chunks = [
            Ok::<_, reqwest::Error>(half.clone()), Ok(half.clone()), Ok(half), Ok(b"x\nnext\n".to_vec()),
            Ok(longest.clone()), Ok(b"\n".to_vec()), Ok(vec![b'z'; MAX_STREAM_LINE_BYTES + 1]),
        ];
        let mut lines = lines_from_chunks(futures_util::stream::iter(chunks));
        let mut collected = Vec::new();
        while let Some(line) = lines.next().await {
            collected.push(line);
        }
        assert_eq!(collected.len(), 2, "the over-long tail is dropped too");
        assert_eq!(collected[0], "next");
        assert_eq!(collected[1].len(), MAX_STREAM_LINE_BYTES, "a line at the cap is kept");
    }

    // A sleep (the boot clock ahead of the monotonic one) drops the pools;
    // time awake keeps them.
    #[test]
    fn a_sleep_drops_the_pooled_connections() {
        let mut pools = super::Pools::new();
        pools.current();
        assert_eq!(pools.generation, 0, "awake");
        let (awake, boot) = pools.checked;
        pools.checked = (awake, boot.checked_sub(std::time::Duration::from_secs(600)).unwrap());
        pools.current();
        assert_eq!(pools.generation, 1, "after ten minutes asleep");
        pools.current();
        assert_eq!(pools.generation, 1, "once per sleep");
    }

    #[tokio::test]
    async fn is_reachable_accepts_any_reply_including_an_error_status() {
        let server = MockServer::start().await;
        // 404 on HEAD / is still proof the host answered.
        assert!(is_reachable(&server.uri()).await);
    }

    #[tokio::test]
    async fn is_reachable_reports_false_when_nothing_is_listening() {
        // Bind a port, learn its number, then drop it so the connect refuses.
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let dead = format!("http://{}", taken.local_addr().unwrap());
        drop(taken);
        assert!(!is_reachable(&dead).await);
    }

    #[tokio::test]
    async fn get_account_sends_bearer_token_and_parses_response() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/account"))
            .and(header("Authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "id": "abc123",
                "username": "testuser"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let account = client.get_account().await.unwrap();
        assert_eq!(account.username, "testuser");
    }

    // lila Pref.Takeback: 1 never, 2 casual games only, 3 always. The
    // backend uses only those; an unusable value is None.
    #[tokio::test]
    async fn the_takeback_preference_is_read_from_the_account_preferences() {
        for (body, expected) in [
            (serde_json::json!({"prefs": {"takeback": 3, "moretime": 2}, "language": "en-GB"}), Some(3)),
            (serde_json::json!({"prefs": {"takeback": 1}}), Some(1)),
            (serde_json::json!({"prefs": {"takeback": 7}}), Some(7)),
            (serde_json::json!({"prefs": {"takeback": "always"}}), None),
            (serde_json::json!({"prefs": {}}), None),
        ] {
            let server = MockServer::start().await;
            Mock::given(method("GET"))
                .and(path("/api/account/preferences"))
                .and(header("Authorization", "Bearer test-token"))
                .respond_with(ResponseTemplate::new(200).set_body_json(body.clone()))
                .mount(&server)
                .await;
            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            assert_eq!(client.get_account_preferences().await.unwrap().unwrap().takeback, expected, "{body}");
        }
    }

    #[tokio::test]
    async fn account_preferences_read_each_value_on_its_own() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/account/preferences"))
            .and(header("Authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "prefs": {
                    "dark": true, "theme": "blue", "pieceSet": "merida", "autoQueen": 3, "premove": false,
                    "captured": false, "highlight": true, "destination": false, "coords": 0, "submitMove": 18,
                    // An odd value is dropped without losing the rest.
                    "confirmResign": "yes",
                },
                "language": "en-GB",
            })))
            .mount(&server)
            .await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let prefs = client.get_account_preferences().await.unwrap().unwrap();
        assert_eq!(prefs, AccountPreferences {
            theme: Some("blue".into()), piece_set: Some("merida".into()), auto_queen: Some(3), premove: Some(false),
            captured: Some(false), highlight: Some(true), destination: Some(false), coords: Some(0), submit_move: Some(18),
            takeback: None,
        });

        server.reset().await;
        Mock::given(method("GET"))
            .and(path("/api/account/preferences"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "prefs": {"autoQueen": "always", "premove": 1, "coords": 300, "submitMove": -1, "theme": 7},
            })))
            .mount(&server)
            .await;
        assert_eq!(client.get_account_preferences().await.unwrap(), Some(AccountPreferences::default()));

        server.reset().await;
        Mock::given(method("GET"))
            .and(path("/api/account/preferences"))
            .respond_with(ResponseTemplate::new(403).set_body_json(serde_json::json!({"error": "Missing scope"})))
            .mount(&server)
            .await;
        assert!(client.get_account_preferences().await.is_err(), "a refusal is an error, not defaults");
    }

    #[tokio::test]
    async fn token_metadata_reads_only_the_submitted_token() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token/test"))
            .and(header("Content-Type", "text/plain"))
            .and(header("User-Agent", "remarkable-lichess"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "test-token": { "userId": "player", "scopes": "challenge:read, board:play" },
                "other-token": null
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let grant = client.get_token_grant().await.unwrap().unwrap();
        assert_eq!(grant.user_id, "player");
        assert_eq!(grant.scopes, "challenge:read, board:play");
        let requests = server.received_requests().await.unwrap();
        assert_eq!(requests[0].body, b"test-token");
        assert!(!requests[0].headers.contains_key("authorization"));
    }

    #[tokio::test]
    async fn token_metadata_preserves_neither_redirects_nor_echoed_errors() {
        let server = MockServer::start().await;
        let redirected = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token/test"))
            .respond_with(ResponseTemplate::new(307)
                .insert_header("Location", redirected.uri().as_str())
                .set_body_string("test-token"))
            .mount(&server)
            .await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let error = client.get_token_grant().await.err().expect("refuse the redirect");
        assert!(error.to_string().contains("307"));
        assert!(!error.to_string().contains("test-token"));
        assert!(redirected.received_requests().await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn token_metadata_preserves_the_retry_hint_without_the_echoed_token() {
        for status in [reqwest::StatusCode::TOO_MANY_REQUESTS, reqwest::StatusCode::SERVICE_UNAVAILABLE] {
            let server = MockServer::start().await;
            Mock::given(method("POST"))
                .and(path("/api/token/test"))
                .respond_with(ResponseTemplate::new(status.as_u16()).insert_header("Retry-After", "120")
                    .set_body_string("synthetic-test-token"))
                .expect(1).mount(&server).await;
            let client = LichessClient::with_base_url("synthetic-test-token".into(), server.uri());
            let error = client.get_token_grant().await.err().unwrap();
            assert_eq!(http_retry_after(&error, status), Some(Duration::from_secs(120)));
            assert!(!format!("{error:#}").contains("synthetic-test-token"));
        }
    }

    #[tokio::test]
    async fn revoking_deletes_the_bearer_token_of_the_request() {
        let server = MockServer::start().await;
        Mock::given(method("DELETE"))
            .and(path("/api/token"))
            .and(header("Authorization", "Bearer test-token"))
            .and(header("User-Agent", "remarkable-lichess"))
            .respond_with(ResponseTemplate::new(204))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.revoke_token().await.unwrap();
        let requests = server.received_requests().await.unwrap();
        assert_eq!(requests.len(), 1);
        assert!(requests[0].body.is_empty());
    }

    #[tokio::test]
    async fn revoking_accepts_a_token_lichess_already_refuses() {
        let server = MockServer::start().await;
        Mock::given(method("DELETE"))
            .and(path("/api/token"))
            .respond_with(ResponseTemplate::new(401).set_body_json(serde_json::json!({"error": "No such token"})))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.revoke_token().await.unwrap();
    }

    #[tokio::test]
    async fn revoking_a_token_lichess_keeps_for_a_disabled_account_fails() {
        // lila authenticates the revocation first: a closed account's or an
        // unconfirmed email's 401 leaves the token stored (OAuthServer.auth).
        for reason in ["No such user", "Please check your email for a confirmation link"] {
            let server = MockServer::start().await;
            Mock::given(method("DELETE"))
                .and(path("/api/token"))
                .respond_with(ResponseTemplate::new(401).set_body_json(serde_json::json!({"error": reason})))
                .mount(&server)
                .await;
            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            let error = client.revoke_token().await.unwrap_err();
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status, reqwest::StatusCode::UNAUTHORIZED);
            assert!(format!("{error:#}").contains(reason), "{error:#}");
        }
    }

    #[tokio::test]
    async fn revoking_reports_failures_without_following_redirects() {
        for status in [307, 429, 500, 503] {
            let server = MockServer::start().await;
            let other = MockServer::start().await;
            Mock::given(method("DELETE")).respond_with(ResponseTemplate::new(204)).mount(&other).await;
            Mock::given(method("DELETE"))
                .and(path("/api/token"))
                .respond_with(ResponseTemplate::new(status).insert_header("Location", other.uri().as_str()))
                .expect(1)
                .mount(&server)
                .await;

            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            let error = client.revoke_token().await.unwrap_err();
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status.as_u16(), status);
            assert!(!format!("{error:#}").contains("test-token"));
            assert!(other.received_requests().await.unwrap().is_empty(), "HTTP {status} was followed");
        }
    }

    #[tokio::test]
    async fn revoking_fails_when_lichess_cannot_be_reached() {
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let dead = format!("http://{}", taken.local_addr().unwrap());
        drop(taken);
        let client = LichessClient::with_base_url("test-token".into(), dead);
        assert!(client.revoke_token().await.is_err());
    }

    // A takeback lost on its way back may already be rewinding the board:
    // only a failure that proves where the request got to is a plain one.
    #[tokio::test]
    async fn a_request_lost_after_it_was_sent_has_an_unknown_outcome() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/game/g1/takeback/true"))
            .respond_with(ResponseTemplate::new(200).set_delay(Duration::from_millis(500)))
            .mount(&server).await;
        Mock::given(method("POST")).and(path("/api/board/game/g2/takeback/true"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({"error": "No takeback to accept"})))
            .mount(&server).await;
        let mut client = LichessClient::with_base_url("tok".into(), server.uri());
        client.request_timeout = Duration::from_millis(20);
        assert!(outcome_unknown(&client.takeback("g1", true).await.unwrap_err()), "no answer in time");
        // The answers below must not race the short wait on a slow machine
        // (an emulated aarch64 run).
        client.request_timeout = Duration::from_secs(5);
        assert!(!outcome_unknown(&client.takeback("g2", true).await.unwrap_err()), "Lichess answered");

        // The gateway gave up waiting for lila, which may have taken it; a
        // bad gateway means lila was not there to take it.
        for (game, status, unknown) in [("g3", 504, true), ("g4", 502, false)] {
            Mock::given(method("POST")).and(path(format!("/api/board/game/{game}/takeback/true")))
                .respond_with(ResponseTemplate::new(status).insert_header("content-type", "text/html")
                    .set_body_string("<html>"))
                .mount(&server).await;
            let error = client.takeback(game, true).await.unwrap_err();
            assert_eq!(outcome_unknown(&error), unknown, "{status}: {error:#}");
            assert!(lichess_answered(&error), "the network reached Lichess: {error:#}");
        }

        // The connection closes once the request has arrived.
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        let closer = tokio::spawn(async move { drop(accept_http_request(listener).await) });
        let error = LichessClient::with_base_url("tok".into(), endpoint).takeback("g1", true).await.unwrap_err();
        closer.await.unwrap();
        assert!(outcome_unknown(&error), "{error:#}");

        // Nothing listens: the request never left.
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        drop(listener);
        let error = LichessClient::with_base_url("tok".into(), endpoint).takeback("g1", true).await.unwrap_err();
        assert!(!outcome_unknown(&error), "{error:#}");
    }

    // Lichess answered 201 and the connection dropped mid-body: the game
    // was made, though its id never came. Not a reply that failed to parse.
    #[tokio::test]
    async fn a_reply_cut_off_mid_body_leaves_the_outcome_unknown() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        let server = tokio::spawn(async move {
            let mut socket = accept_http_request(listener).await;
            socket.get_mut().write_all(b"HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nContent-Length: 200\r\n\r\n{\"id\":\"ab").await.unwrap();
            socket.get_mut().flush().await.unwrap();
        });
        let clock = GameClock::RealTime { limit_seconds: 600, increment: 0 };
        let error = LichessClient::with_base_url("tok".into(), endpoint)
            .challenge_ai(3, clock, "random", None, false).await.unwrap_err();
        server.await.unwrap();
        assert!(!lichess_answered(&error), "{error:#}");
        assert!(outcome_unknown(&error), "{error:#}");
    }

    #[tokio::test]
    async fn revoking_gives_up_when_lichess_never_answers() {
        let server = MockServer::start().await;
        Mock::given(method("DELETE"))
            .and(path("/api/token"))
            .respond_with(ResponseTemplate::new(204).set_delay(Duration::from_millis(500)))
            .mount(&server)
            .await;

        let mut client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.request_timeout = Duration::from_millis(20);
        let error = tokio::time::timeout(Duration::from_secs(2), client.revoke_token()).await
            .expect("the revocation has its own deadline")
            .unwrap_err();
        // reqwest's timeout or the wake timer's, whichever ends first.
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.", "{error:#}");
        assert!(outcome_unknown(&error), "{error:#}");
    }

    #[tokio::test]
    async fn the_account_check_distinguishes_rejection_from_temporary_failure() {
        for (status, rejected) in [(401, true), (403, true), (429, false), (503, false)] {
            let server = MockServer::start().await;
            Mock::given(method("GET"))
                .and(path("/api/account"))
                .respond_with(ResponseTemplate::new(status))
                .mount(&server)
                .await;
            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            let error = client.get_account().await.unwrap_err();
            assert_eq!(is_auth_rejection(&error), rejected, "HTTP {status}");
        }
    }

    #[tokio::test]
    async fn account_reads_act_on_unauthorized_headers_while_the_body_is_open() {
        for games in [false, true] {
            let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let endpoint = format!("http://{}", server.local_addr().unwrap());
            let (release, hold) = oneshot::channel();
            let task = tokio::spawn(async move {
                let mut socket = accept_http_request(server).await;
                socket.write_all(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 80\r\n\r\n").await.unwrap();
                let _ = hold.await;
            });
            let client = LichessClient::with_base_url("test-token".into(), endpoint);
            let observed = tokio::time::timeout(Duration::from_secs(2), async {
                if games {
                    client.get_playing().await.unwrap_err()
                } else {
                    client.get_account().await.unwrap_err()
                }
            }).await;
            release.send(()).unwrap();
            task.await.unwrap();
            assert!(is_unauthorized(&observed.expect("401 headers should finish the request")));
        }
    }

    #[tokio::test]
    async fn account_reads_refuse_redirects_before_classifying_rejection() {
        let server = MockServer::start().await;
        let other = MockServer::start().await;
        Mock::given(method("GET")).respond_with(ResponseTemplate::new(401)).mount(&other).await;
        Mock::given(method("GET"))
            .respond_with(ResponseTemplate::new(307).insert_header("Location", other.uri().as_str()))
            .mount(&server)
            .await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let errors = [
            client.get_account().await.err(),
            client.get_playing().await.err(),
            client.stream_lines("/api/stream/event").await.err(),
            client.stream_lines("/api/board/game/stream/game1234").await.err(),
        ];
        for error in errors {
            let error = error.expect("account read must refuse the redirect");
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status,
                reqwest::StatusCode::TEMPORARY_REDIRECT);
        }
        assert!(other.received_requests().await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn get_playing_parses_now_playing_list() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/account/playing"))
            .and(query_param("nb", "50"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "nowPlaying": [
                    {"gameId": "g1", "isMyTurn": true, "speed": "correspondence", "secondsLeft": 90061},
                    {"gameId": "g2", "isMyTurn": true}
                ]
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let games = client.get_playing().await.unwrap();
        assert_eq!(games.len(), 2);
        assert_eq!(games[0].game_id, "g1");
        assert_eq!(games[0].speed.as_deref(), Some("correspondence"));
        assert_eq!(games[0].seconds_left, Some(90061));
        assert!(games[1].seconds_left.is_none());
    }

    #[tokio::test]
    async fn get_user_statuses_is_a_single_bounded_metadata_request() {
        use wiremock::matchers::query_param;
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/users/status"))
            .and(query_param("ids", "alice,bob"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!([
                {"id": "alice", "name": "Alice", "online": true},
                {"id": "bob", "name": "Bob", "playing": true, "patronColor": 2}
            ])))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let rows = client
            .get_user_statuses(&["alice".into(), "bob".into()])
            .await
            .unwrap();
        assert_eq!(rows.len(), 2);
        assert!(rows[0].online);
        assert_eq!(rows[1].patron_color, Some(2));
    }

    #[tokio::test]
    async fn get_game_history_requests_opening_and_accuracy_without_moves() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let mut analyzed = serde_json::json!({
            "id": "abcd1234", "rated": true, "variant": "standard", "speed": "rapid",
            "perf": "rapid", "createdAt": 1, "lastMoveAt": 2, "status": "mate",
            "players": {
                "white": {"user": {"id": "myuser", "name": "MyUser"}, "rating": 1600},
                "black": {"user": {"id": "bob", "name": "Bob"}, "rating": 1580}
            },
            "winner": "white"
        });
        let mut unanalyzed = analyzed.clone();
        unanalyzed["id"] = serde_json::json!("abcd1235");
        analyzed["opening"] = serde_json::json!({"eco": "C60", "name": "Ruy Lopez", "ply": 5});
        analyzed["players"]["white"]["analysis"] = serde_json::json!({
            "accuracy": 0, "inaccuracy": 1, "mistake": 2, "blunder": 0
        });
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .and(query_param("max", "20"))
            .and(query_param("opening", "true"))
            .and(query_param("accuracy", "true"))
            .and(query_param("moves", "true"))
            .and(query_param("lastFen", "true"))
            .and(header("Accept", "application/x-ndjson"))
            .respond_with(ResponseTemplate::new(200).set_body_string(format!("{analyzed}\n{unanalyzed}\n")))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let games = client.get_game_history("myuser", 20, &GameHistoryFilters::default(), None).await.unwrap();
        assert_eq!(games.len(), 2);
        assert_eq!(games[0].id.as_deref(), Some("abcd1234"));
        assert_eq!(games[0].opening.as_ref().unwrap().name, "Ruy Lopez");
        let stats = games[0].players.white.analysis.as_ref().unwrap();
        assert_eq!(stats.accuracy, Some(0));
        assert_eq!(stats.acpl, None);
        assert_eq!(games[1].id.as_deref(), Some("abcd1235"));
        assert!(games[1].opening.is_none() && games[1].players.white.analysis.is_none());
    }

    #[tokio::test]
    async fn history_filters_by_speed_across_performance_categories() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .and(query_param("rated", "true"))
            .and(query_param("color", "white"))
            .respond_with(ResponseTemplate::new(200).set_body_string(concat!(
                r#"{"id":"atomic01","variant":"atomic","perf":"atomic","speed":"bullet","players":{"white":{},"black":{}}}"#, "\n",
                r#"{"id":"bullet01","variant":"standard","perf":"bullet","speed":"bullet","players":{"white":{},"black":{}}}"#, "\n",
                r#"{"id":"atomic02","variant":"atomic","perf":"atomic","speed":"blitz","players":{"white":{},"black":{}}}"#, "\n",
                r#"{"id":"ultra001","variant":"standard","perf":"ultraBullet","speed":"ultraBullet","players":{"white":{},"black":{}}}"#, "\n",
                r#"{"id":"unknown1","variant":"standard","perf":"bullet","players":{"white":{},"black":{}}}"#,
            )))
            .expect(2)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let mut filters = GameHistoryFilters {
            rated: Some(true),
            speed: Some("bullet".to_string()),
            color: Some("white".to_string()),
        };
        let (games, older) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert_eq!(games.iter().map(|game| game.id.as_deref()).collect::<Vec<_>>(), [Some("atomic01"), Some("bullet01")]);
        assert!(older.is_none());

        filters.speed = Some("ultraBullet".into());
        let (games, older) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert_eq!(games.len(), 1);
        assert_eq!(games[0].id.as_deref(), Some("ultra001"));
        assert!(older.is_none());
        assert!(server.received_requests().await.unwrap().iter()
            .all(|request| request.url.query_pairs().all(|(key, _)| key != "perfType")));
    }

    #[tokio::test]
    async fn get_game_history_returns_empty_vec_for_a_player_with_no_games() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/games/user/newplayer"))
            .respond_with(ResponseTemplate::new(200).set_body_string(""))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let games = client.get_game_history("newplayer", 20, &GameHistoryFilters::default(), None).await.unwrap();
        assert!(games.is_empty());
    }

    #[tokio::test]
    async fn get_game_history_errors_distinctly_when_response_looks_like_pgn_not_ndjson() {
        // Regression guard for the exact bug this Accept header exists to avoid --
        // if Lichess (or a misbehaving proxy) ignores it and sends PGN text back,
        // every line fails to parse and this must not be silently reported as
        // "this player has never played a game".
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .respond_with(ResponseTemplate::new(200).set_body_string("[Event \"?\"]\n[Site \"?\"]\n"))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.get_game_history("myuser", 20, &GameHistoryFilters::default(), None).await.unwrap_err();
        assert!(err.to_string().contains("didn't parse as NDJSON"));
    }

    #[tokio::test]
    async fn get_game_history_surfaces_lichess_error_body() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .respond_with(ResponseTemplate::new(404).set_body_json(serde_json::json!({
                "error": "No such user"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.get_game_history("myuser", 20, &GameHistoryFilters::default(), None).await.unwrap_err();
        assert!(err.to_string().contains("No such user"));
    }

    #[tokio::test]
    async fn history_pages_keep_tied_games_even_when_the_server_reorders_them() {
        use std::collections::BTreeSet;
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        // A filtered read is the search index's: last moves in whole seconds,
        // so milliseconds and creation times say nothing about the order.
        let cutoff = 1_765_526_400_000_i64;
        let until = (cutoff + 999).to_string();
        let body = |ids: Vec<usize>| {
            ids.into_iter().map(|number| serde_json::json!({
                "id": format!("arch{number:04}"),
                "createdAt": cutoff - 90_000 + (number as i64 * 37 % 11) * 1000,
                "lastMoveAt": if number < 43 { cutoff + (number as i64 * 53 % 997) } else { cutoff - 1 },
                "players": { "white": {}, "black": {} },
            }).to_string()).collect::<Vec<_>>().join("\n")
        };
        for (max, ids) in [
            (21, (0..21).collect()),
            (41, (0..41).rev().collect()),
            (61, (0..43).rev().chain(43..45).collect()),
        ] {
            let mut mock = Mock::given(method("GET"))
                .and(path("/api/games/user/myuser"))
                .and(query_param("max", max.to_string()))
                .and(query_param("rated", "true"))
                .and(query_param("color", "black"));
            if max > 21 {
                mock = mock.and(query_param("until", until.clone()));
            }
            mock.respond_with(ResponseTemplate::new(200).set_body_string(body(ids)))
                .expect(1)
                .mount(&server)
                .await;
        }

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters {
            rated: Some(true), speed: None, color: Some("black".into()),
        };
        let mut cursor = None;
        let mut received = BTreeSet::new();
        for expected in [20, 20, 5] {
            let (games, older) = client.get_game_history_page("myuser", &filters, cursor).await.unwrap();
            assert_eq!(games.len(), expected);
            for game in games {
                assert!(received.insert(game.id.unwrap()));
            }
            if let Some(page) = &older {
                assert_eq!(page.until_ms, cutoff + 999);
                assert_eq!(page.seen_at_cutoff, received);
            }
            cursor = older;
        }
        assert!(cursor.is_none());
        assert_eq!(received, (0..45).map(|i| format!("arch{i:04}")).collect());
    }

    // A correspondence game created long ago but ended last shows first in a
    // filtered read; the next page is cut at its last move's second.
    #[tokio::test]
    async fn filtered_history_follows_last_moves_not_creation() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let second = 1_765_526_400_000_i64;
        let rows = (0..21).map(|number: i64| serde_json::json!({
            "id": format!("game{number:04}"),
            // The first game is the oldest by far, then they get newer.
            "createdAt": if number == 0 { second - 30 * 86_400_000 } else { second - 86_400_000 + number * 60_000 },
            "lastMoveAt": second - number * 3_600_000 + 250,
            "players": { "white": {}, "black": {} },
        }).to_string()).collect::<Vec<_>>().join("\n");
        Mock::given(method("GET")).and(path("/api/games/user/myuser"))
            .and(query_param("color", "white"))
            .respond_with(ResponseTemplate::new(200).set_body_string(rows))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters { rated: None, speed: None, color: Some("white".into()) };
        let (games, cursor) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert_eq!(games.len(), 20);
        assert_eq!(games[0].id.as_deref(), Some("game0000"));
        let cursor = cursor.unwrap();
        assert_eq!(cursor.until_ms, second - 20 * 3_600_000 + 999);
        assert_eq!(cursor.seen_at_cutoff.len(), 0);
    }

    // lila cuts an index read to `max`, then keeps games created before
    // `until`: the page's boundary, a game never started created at its last
    // move's `.999`, drops out of the next reply. Paging goes on past it.
    #[tokio::test]
    async fn a_filtered_reply_a_row_short_does_not_end_history() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let base = 1_765_526_400_000_i64;
        let last_move = |number: i64| if number == 20 { base - number * 60_000 + 999 } else { base - number * 60_000 + 250 };
        let created = |number: i64| if number == 20 { last_move(20) } else { last_move(number) - 1_000 };
        let rows = |numbers: std::ops::Range<i64>| numbers.map(|number| serde_json::json!({
            "id": format!("game{number:04}"), "createdAt": created(number), "lastMoveAt": last_move(number),
            "players": { "white": {}, "black": {} },
        }).to_string()).collect::<Vec<_>>().join("\n");
        let second = |number: i64| last_move(number).div_euclid(1000) * 1000;
        // The first read last: its mock, without `until`, matches every read.
        for (max, until, numbers) in [
            // The index lists games 20 to 40; game 20 is not created before `until`.
            (21, Some(second(20) + 999), 21..41),
            (22, Some(second(40) + 999), 40..60),
            (21, None, 0..21),
        ] {
            let mut mock = Mock::given(method("GET")).and(path("/api/games/user/myuser"))
                .and(query_param("rated", "true")).and(query_param("max", max.to_string()));
            if let Some(until) = until {
                mock = mock.and(query_param("until", until.to_string()));
            }
            mock.respond_with(ResponseTemplate::new(200).set_body_string(rows(numbers)))
                .expect(1).mount(&server).await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters { rated: Some(true), speed: None, color: None };
        let mut cursor = None;
        let mut received = Vec::new();
        for expected in [20, 20, 19] {
            let (games, older) = client.get_game_history_page("myuser", &filters, cursor).await.unwrap();
            assert_eq!(games.len(), expected);
            received.extend(games.into_iter().map(|game| game.id.unwrap()));
            cursor = older;
        }
        assert!(cursor.is_none());
        let expected: Vec<_> = (0..60).filter(|&number| number != 20).map(|number| format!("game{number:04}")).collect();
        assert_eq!(received, expected, "every game but the one `until` cannot reach");

        // Unfiltered, lila filters by creation before the cut: a reply a row
        // short is the archive's end.
        let rows = (0..20).map(|number: i64| serde_json::json!({
            "id": format!("last{number:04}"), "createdAt": base - number * 60_000,
            "players": { "white": {}, "black": {} },
        }).to_string()).collect::<Vec<_>>().join("\n");
        Mock::given(method("GET")).and(path("/api/games/user/plain"))
            .respond_with(ResponseTemplate::new(200).set_body_string(rows)).expect(1).mount(&server).await;
        let (games, older) = client.get_game_history_page("plain", &GameHistoryFilters::default(), None).await.unwrap();
        assert_eq!((games.len(), older), (20, None));
    }

    #[tokio::test]
    async fn history_recovers_when_known_repeats_consume_the_lookahead() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let cutoff = 1_765_526_400_000_i64;
        for (max, numbers) in [
            (21, (0..21).collect::<Vec<_>>()),
            (41, std::iter::once(0).chain(0..40).collect()),
            (62, std::iter::once(0).chain(0..44).collect()),
        ] {
            let body = numbers.into_iter().map(|number| serde_json::json!({
                "id": format!("arch{number:04}"), "createdAt": cutoff,
                "players": { "white": {}, "black": {} },
            }).to_string()).collect::<Vec<_>>().join("\n");
            let mut mock = Mock::given(method("GET")).and(path("/api/games/user/myuser"))
                .and(query_param("max", max.to_string()));
            if max != 21 {
                mock = mock.and(query_param("until", (cutoff + 1).to_string()));
            }
            mock.respond_with(ResponseTemplate::new(200).set_body_string(body))
                .expect(1).mount(&server).await;
        }

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters::default();
        let (first, cursor) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert_eq!(first.len(), 20);
        assert!(cursor.as_ref().unwrap().extra_rows_at_cutoff.is_none());
        let (older, cursor) = client.get_game_history_page("myuser", &filters, cursor).await.unwrap();
        let cursor = cursor.expect("a full reply lost its lookahead to the extra repeated row");
        assert_eq!(cursor.until_ms, cutoff + 1);
        assert_eq!(cursor.extra_rows_at_cutoff, NonZeroU32::new(1));
        assert_eq!(cursor.seen_at_cutoff, (0..40).map(|i| format!("arch{i:04}")).collect());
        let (last, cursor) = client.get_game_history_page("myuser", &filters, Some(cursor)).await.unwrap();
        assert!(cursor.is_none());
        let games: Vec<String> = first.into_iter().chain(older).chain(last).map(|game| game.id.unwrap()).collect();
        assert_eq!(games, (0..44).map(|i| format!("arch{i:04}")).collect::<Vec<_>>());
    }

    #[tokio::test]
    async fn history_advances_when_a_full_reply_only_contains_seen_rows() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let cutoff = 1_765_526_400_000_i64;
        let row = |id| serde_json::json!({
            "id": id, "createdAt": cutoff, "players": { "white": {}, "black": {} },
        }).to_string() + "\n";
        let duplicates = row("arch0000").repeat(22);
        for (max, body) in [(22, duplicates.clone()), (43, duplicates + &row("arch0001"))] {
            Mock::given(method("GET")).and(path("/api/games/user/myuser"))
                .and(query_param("until", (cutoff + 1).to_string()))
                .and(query_param("max", max.to_string()))
                .respond_with(ResponseTemplate::new(200).set_body_string(body))
                .expect(1).mount(&server).await;
        }
        let old: HistoryCursor = serde_json::from_value(serde_json::json!({
            "until_ms": cutoff + 1, "seen_at_cutoff": ["arch0000"],
        })).unwrap();
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters::default();
        let (games, cursor) = client.get_game_history_page("myuser", &filters, Some(old.clone())).await.unwrap();
        assert!(games.is_empty());
        let cursor = cursor.expect("the full reply might have more rows");
        assert_eq!(cursor.until_ms, old.until_ms);
        assert_eq!(cursor.seen_at_cutoff, old.seen_at_cutoff);
        assert_eq!(cursor.extra_rows_at_cutoff, NonZeroU32::new(21));
        let (games, cursor) = client.get_game_history_page("myuser", &filters, Some(cursor)).await.unwrap();
        assert_eq!(games.iter().map(|game| game.id.as_deref()).collect::<Vec<_>>(), [Some("arch0001")]);
        assert!(cursor.is_none());
    }

    #[tokio::test]
    async fn history_speed_filter_keeps_cursor_for_empty_page_at_tied_cutoff() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let cutoff = 1_765_526_400_000_i64;
        let body = |ids: Vec<usize>| {
            ids.into_iter().map(|number| serde_json::json!({
                "id": format!("arch{number:04}"),
                "createdAt": cutoff,
                "speed": if number == 20 { "bullet" } else { "blitz" },
                "variant": "atomic",
                "players": { "white": {}, "black": {} },
            }).to_string()).collect::<Vec<_>>().join("\n")
        };
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .and(query_param("max", "21"))
            .respond_with(ResponseTemplate::new(200).set_body_string(body((0..21).collect())))
            .expect(1).mount(&server).await;
        Mock::given(method("GET"))
            .and(path("/api/games/user/myuser"))
            .and(query_param("max", "41"))
            .and(query_param("until", (cutoff + 1).to_string()))
            .respond_with(ResponseTemplate::new(200).set_body_string(body((0..21).rev().collect())))
            .expect(1).mount(&server).await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters { speed: Some("bullet".into()), ..Default::default() };
        let (games, older) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert!(games.is_empty());
        let cursor = older.expect("lookahead remains even when the first page has no matching games");
        assert_eq!(cursor.seen_at_cutoff, (0..20).map(|i| format!("arch{i:04}")).collect());
        let (games, older) = client.get_game_history_page("myuser", &filters, Some(cursor)).await.unwrap();
        assert_eq!(games.len(), 1);
        assert_eq!(games[0].id.as_deref(), Some("arch0020"));
        assert!(older.is_none());
    }

    #[tokio::test]
    async fn history_checks_raw_dates_before_paging_and_speed_filtering() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let cutoff = 1_765_526_400_000_i64;
        let cases = [
            ("misordered", vec![Some(cutoff - 1), Some(cutoff - 3), None, Some(cutoff - 2)],
                Some("outside reverse chronological order")),
            ("equal-cutoff", vec![Some(cutoff - 1), Some(cutoff)],
                Some("outside the requested history window")),
            ("seen-newer", vec![Some(cutoff + 1), Some(cutoff - 2)],
                Some("outside the requested history window")),
            ("usable", vec![Some(cutoff - 1), Some(cutoff - 1), None, Some(cutoff - 2)], None),
        ];
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let cursor: HistoryCursor = serde_json::from_value(serde_json::json!({
            "until_ms": cutoff, "seen_at_cutoff": ["arch0000"],
        })).unwrap();
        let filters = GameHistoryFilters { speed: Some("rapid".into()), ..Default::default() };
        for (user, dates, expected_error) in cases {
            let rows = dates.into_iter().enumerate().map(|(index, date)| {
                serde_json::json!({
                    "id": format!("arch{index:04}"),
                    "createdAt": date,
                    "speed": if index == 1 { "blitz" } else { "rapid" },
                    "players": { "white": {}, "black": {} },
                }).to_string()
            }).collect::<Vec<_>>().join("\n");
            Mock::given(method("GET")).and(path(format!("/api/games/user/{user}")))
                .and(query_param("until", cutoff.to_string()))
                .and(query_param("max", "22"))
                .respond_with(ResponseTemplate::new(200).set_body_string(rows))
                .expect(1).mount(&server).await;
            let result = client.get_game_history_page(user, &filters, Some(cursor.clone())).await;
            if let Some(error) = expected_error {
                assert!(result.unwrap_err().to_string().contains(error));
            } else {
                let (games, next) = result.unwrap();
                assert!(next.is_none());
                assert_eq!(games.iter().map(|game| game.id.as_deref()).collect::<Vec<_>>(), [Some("arch0002"), Some("arch0003")]);
            }
        }
    }

    #[tokio::test]
    async fn history_carries_only_undated_rows_that_can_share_the_cutoff() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let cutoff = 1_765_526_400_000_i64;
        for (max, numbers) in [(21, 0..21), (26, 15..25)] {
            let rows = numbers.map(|index| {
                let date = match index {
                    0 | 15 | 23 => serde_json::json!("unknown"),
                    16..=19 => serde_json::Value::Null,
                    1..=14 => serde_json::json!(cutoff + 1),
                    _ => serde_json::json!(cutoff),
                };
                serde_json::json!({
                    "id": format!("arch{index:04}"), "createdAt": date,
                    "players": { "white": {}, "black": {} },
                }).to_string()
            }).collect::<Vec<_>>().join("\n");
            let mut mock = Mock::given(method("GET")).and(path("/api/games/user/myuser"))
                .and(query_param("max", max.to_string()));
            if max != 21 {
                mock = mock.and(query_param("until", (cutoff + 1).to_string()));
            }
            mock.respond_with(ResponseTemplate::new(200).set_body_string(rows))
                .expect(1).mount(&server).await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let filters = GameHistoryFilters::default();
        let (first, next) = client.get_game_history_page("myuser", &filters, None).await.unwrap();
        assert_eq!(first.len(), 20);
        assert!(first[0].created_at.is_none());
        let next = next.expect("dated lookahead");
        assert_eq!(next.until_ms, cutoff + 1);
        assert_eq!(next.seen_at_cutoff, (15..20).map(|i| format!("arch{i:04}")).collect());
        let (older, next) = client.get_game_history_page("myuser", &filters, Some(next)).await.unwrap();
        assert!(next.is_none());
        assert_eq!(older.iter().map(|game| game.id.as_deref()).collect::<Vec<_>>(),
            [Some("arch0020"), Some("arch0021"), Some("arch0022"), Some("arch0023"), Some("arch0024")]);
        assert!(older[3].created_at.is_none());
    }

    #[tokio::test]
    async fn damaged_history_lookahead_is_an_error_instead_of_the_end_of_the_archive() {
        let server = MockServer::start().await;
        let first_twenty = (0..20).map(|number| serde_json::json!({
            "id": format!("arch{number:04}"), "createdAt": 1_765_526_400_000_i64 - number,
            "players": { "white": {}, "black": {} },
        }).to_string()).collect::<Vec<_>>().join("\n");
        for (endpoint, lookahead) in [
            ("truncated", r#"{"id":"bad"#),
            ("array", r#"["arch0020"]"#),
            ("undated", r#"{"id":"arch0020","players":{"white":{},"black":{}}}"#),
            ("malformed", r#"{"id":"arch0020","createdAt":"unknown"}"#),
            ("out-of-range", r#"{"id":"arch0020","createdAt":9007199254740992}"#),
        ] {
            Mock::given(method("GET"))
                .and(path(format!("/api/games/user/{endpoint}")))
                .respond_with(ResponseTemplate::new(200)
                    .set_body_string(format!("{first_twenty}\n{lookahead}\n")))
                .mount(&server)
                .await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (endpoint, expected) in [
            ("truncated", "didn't parse as NDJSON"),
            ("array", "didn't parse as NDJSON"),
            ("undated", "did not provide a date"),
            ("malformed", "did not provide a date"),
            ("out-of-range", "did not provide a date"),
        ] {
            let error = client.get_game_history_page(endpoint, &GameHistoryFilters::default(), None)
                .await.unwrap_err();
            assert!(error.to_string().contains(expected), "{error}");
        }
    }

    #[tokio::test]
    async fn history_and_exports_do_not_follow_redirects() {
        let server = MockServer::start().await;
        for (route, media_type) in [
            ("/api/games/user/player", "application/x-ndjson"),
            ("/game/export/abcd1234", "application/json"),
            ("/game/export/abcd1234", "application/x-chess-pgn"),
        ] {
            Mock::given(method("GET")).and(path(route))
                .and(header("Accept", media_type))
                .and(header("Authorization", "Bearer test-token"))
                .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
                .expect(1).mount(&server).await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let game = PgnGameId::parse("abcd1234".into()).unwrap();
        for error in [
            client.get_game_history_page("player", &GameHistoryFilters::default(), None).await.unwrap_err(),
            client.export_game("abcd1234").await.unwrap_err(),
            client.export_pgn(game).await.err().expect("a redirected PGN export must fail"),
        ] {
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status,
                reqwest::StatusCode::TEMPORARY_REDIRECT);
        }
        assert_eq!(server.received_requests().await.unwrap().len(), 3);
    }

    #[tokio::test]
    async fn exact_review_refuses_unusable_game_ids_before_http() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for id in ["", "short", "aB03cdEFmore", "invalid "] {
            let error = client.export_game(id).await.unwrap_err();
            assert_eq!(error.to_string(), "This game does not have a valid Lichess ID.");
        }
        assert!(server.received_requests().await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn export_game_sends_accept_json_header_and_parses_custom_position() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/game/export/abcd1234"))
            .and(header("Accept", "application/json"))
            .and(query_param("clocks", "true"))
            .and(query_param("evals", "true"))
            .and(query_param("opening", "true"))
            .and(query_param("accuracy", "true"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "id": "abcd1234",
                "rated": false,
                "status": "resign",
                "variant": "fromPosition",
                "initialFen": "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17",
                "moves": "e5 a4"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let export = client.export_game("abcd1234").await.unwrap();
        assert_eq!(export.id, "abcd1234");
        assert_eq!(export.moves.as_deref(), Some("e5 a4"));
        use crate::lichess::models::ExportText;
        assert_eq!(export.variant, ExportText::Value("fromPosition".into()));
        assert_eq!(export.initial_fen, ExportText::Value("4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17".into()));
    }

    #[tokio::test]
    async fn exact_review_requires_a_named_object_with_one_id() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for body in [
            r#"["abcd1234","standard",null,"resign","white",null,"e4 e5",[],[]]"#,
            r#"[{"id":"abcd1234","moves":"e4 e5"}]"#,
            r#"null"#,
            r#""abcd1234""#,
            r#"{"id":"abcd1234","id":"abcd1234","moves":"e4 e5"}"#,
            r#"{"id":"other001","id":"abcd1234","moves":"e4 e5"}"#,
            r#"{"id":"abcd1234","moves":"e4 e5"} []"#,
        ] {
            let _mock = Mock::given(method("GET"))
                .and(path("/game/export/abcd1234"))
                .and(header("Accept", "application/json"))
                .respond_with(ResponseTemplate::new(200).set_body_string(body))
                .mount_as_scoped(&server)
                .await;
            assert_eq!(client.export_game("abcd1234").await.unwrap_err().to_string(),
                "Lichess returned an unreadable game. Try again.");
        }

        let _mock = Mock::given(method("GET"))
            .and(path("/game/export/abcd1234"))
            .respond_with(ResponseTemplate::new(200).set_body_string(" \r\n\t{\"moves\":\"e4 e5\",\"id\":\"abcd1234\"}"))
            .mount_as_scoped(&server)
            .await;
        let export = client.export_game("abcd1234").await.unwrap();
        assert_eq!(export.id, "abcd1234");
        assert_eq!(export.moves.as_deref(), Some("e4 e5"));
    }

    #[tokio::test]
    async fn export_game_requires_an_exact_id_even_when_moves_are_unusable() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (body, message) in [
            (serde_json::json!({"id": "Abcd1234", "moves": "d4 d5"}),
                "Lichess returned a different game. Try again."),
            (serde_json::json!({"id": "Abcd1234", "moves": "d4 d5", "variant": {"key": "standard"}}),
                "Lichess returned a different game. Try again."),
            (serde_json::json!({"id": "Abcd1234", "moves": "d4 d5", "initialFen": {"fen": "startpos"}}),
                "Lichess returned a different game. Try again."),
            (serde_json::json!({"id": "Abcd1234", "moves": ["d4", "d5"]}),
                "Lichess returned a different game. Try again."),
            (serde_json::json!({"moves": "d4 d5"}),
                "Lichess returned an unreadable game. Try again."),
            (serde_json::json!({"moves": ["d4", "d5"]}),
                "Lichess returned an unreadable game. Try again."),
        ] {
            let _mock = Mock::given(method("GET"))
                .and(path("/game/export/abcd1234"))
                .respond_with(ResponseTemplate::new(200).set_body_json(body))
                .mount_as_scoped(&server)
                .await;
            assert_eq!(client.export_game("abcd1234").await.unwrap_err().to_string(), message);
        }
        for (body, moves) in [
            (serde_json::json!({"id": "abcd1234"}), None),
            (serde_json::json!({"id": "abcd1234", "moves": ""}), Some("")),
        ] {
            let _mock = Mock::given(method("GET"))
                .and(path("/game/export/abcd1234"))
                .respond_with(ResponseTemplate::new(200).set_body_json(body))
                .mount_as_scoped(&server)
                .await;
            assert_eq!(client.export_game("abcd1234").await.unwrap().moves.as_deref(), moves);
        }
    }

    #[tokio::test]
    async fn export_game_surfaces_lichess_error_body() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/game/export/missing0"))
            .respond_with(ResponseTemplate::new(404).set_body_json(serde_json::json!({
                "error": "No such game"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.export_game("missing0").await.unwrap_err();
        assert!(err.to_string().contains("No such game"));
    }

    #[tokio::test]
    async fn export_game_does_not_surface_html_error_pages() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/game/export/missing0"))
            .respond_with(ResponseTemplate::new(404).set_body_string(
                "<!DOCTYPE html><html><body>A very large error page</body></html>",
            ))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.export_game("missing0").await.unwrap_err().to_string();
        assert_eq!(err, "export_game failed with status 404 Not Found");
    }

    #[tokio::test]
    async fn cloud_evaluation_sends_fen_and_parses_best_line() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        Mock::given(method("GET"))
            .and(path("/api/cloud-eval"))
            .and(query_param("fen", fen))
            .and(query_param("multiPv", "1"))
            .and(wiremock::matchers::header("authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "depth": 31,
                "fen": fen,
                "knodes": 123456,
                "pvs": [{"cp": 24, "moves": "e2e4 e7e5 g1f3"}]
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let evaluation = client.get_cloud_evaluation(fen).await.unwrap().unwrap();
        assert_eq!(evaluation.depth, 31);
        assert_eq!(evaluation.pvs[0].cp, Some(24));
        assert_eq!(evaluation.pvs[0].moves, "e2e4 e7e5 g1f3");
    }

    #[tokio::test]
    async fn cloud_evaluation_asks_anonymously_when_the_token_is_refused() {
        let server = MockServer::start().await;
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        Mock::given(method("GET")).and(path("/api/cloud-eval"))
            .and(wiremock::matchers::header("authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(401).set_body_json(serde_json::json!({"error": "No such token"})))
            .expect(1).mount(&server).await;
        Mock::given(method("GET")).and(path("/api/cloud-eval"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "depth": 30, "fen": fen, "knodes": 1, "pvs": [{"cp": 20, "moves": "e2e4"}],
            })))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        assert_eq!(client.get_cloud_evaluation(fen).await.unwrap().unwrap().depth, 30);
        let requests = server.received_requests().await.unwrap();
        assert!(!requests[1].headers.contains_key("authorization"), "the retry carries no token");
    }

    #[tokio::test]
    async fn cloud_evaluation_checks_the_echoed_full_fen() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let fen = "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3";
        let legacy = format!(" {} ", fen.replace(' ', "_"));
        let cases = [
            (legacy, Some(fen.to_owned()), true),
            (fen.into(), Some(fen.replace("3pP3", "3p1P2")), false),
            (fen.into(), Some(fen.replace(" w ", " b ")), false),
            (fen.into(), Some(fen.replace("KQkq", "Kkq")), false),
            (fen.into(), Some(fen.replace("d6", "-")), false),
            (fen.into(), Some(fen.replace("0 3", "1 3")), false),
            (fen.into(), Some(fen.replace(" 0 3", "")), false),
            (fen.into(), None, false),
        ];
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (requested, returned, matches) in cases {
            let mut body = serde_json::json!({"depth": 31, "knodes": 123456,
                "pvs": [{"cp": 24, "moves": "g1f3"}]});
            let expected_error = if returned.is_some() { "different position" } else { "unreadable" };
            if let Some(returned) = returned {
                body["fen"] = returned.into();
            }
            let _mock = Mock::given(method("GET"))
                .and(path("/api/cloud-eval"))
                .and(query_param("fen", requested.as_str()))
                .respond_with(ResponseTemplate::new(200).set_body_json(body))
                .expect(1)
                .mount_as_scoped(&server)
                .await;
            let reply = client.get_cloud_evaluation(&requested).await;
            if matches {
                assert_eq!(reply.unwrap().unwrap().fen, fen);
            } else {
                let error = reply.unwrap_err().to_string();
                assert!(error.contains(expected_error), "{error}");
            }
        }
    }

    #[tokio::test]
    async fn cloud_evaluation_returns_none_when_position_is_not_cached() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/cloud-eval"))
            .respond_with(ResponseTemplate::new(404).set_body_json(serde_json::json!({
                "error": "No cloud evaluation available for that position"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        assert_eq!(client.get_cloud_evaluation("8/8/8/8/8/8/8/K6k w - - 0 1").await.unwrap(), None);
    }

    #[tokio::test]
    async fn opening_explorer_authenticates_both_databases_and_refuses_redirects() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        Mock::given(method("GET")).and(path("/masters"))
            .and(header("Authorization", "Bearer test-token")).and(query_param("fen", fen)).and(query_param("play", "e2e4,e7e5"))
            .and(query_param("moves", "12")).and(query_param("topGames", "0"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "white": 5, "draws": 3, "black": 4,
                "opening": {"eco": "C20", "name": "King's Pawn Game"},
                "moves": [{"uci": "g1f3", "white": 3, "draws": 2, "black": 2}],
            }))).expect(1).mount(&server).await;
        Mock::given(method("GET")).and(path("/lichess"))
            .and(header("Authorization", "Bearer test-token")).and(query_param("recentGames", "0"))
            .respond_with(ResponseTemplate::new(302).insert_header("Location", "/unexpected"))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let data = client.get_opening_explorer_at(&server.uri(), OpeningDatabase::Masters, fen,
                                                &["e2e4".into(), "e7e5".into()], false).await.unwrap();
        assert_eq!(data.opening.unwrap().eco.as_deref(), Some("C20"));
        let row = &data.moves[0];
        assert_eq!(row.uci, "g1f3");
        assert_eq!((row.white, row.draws, row.black), (3, 2, 2));
        assert!(client.get_opening_explorer_at(&server.uri(), OpeningDatabase::Lichess, fen, &[], false).await.is_err());
        let requests = server.received_requests().await.unwrap();
        assert_eq!(requests.len(), 2);
        assert_eq!(requests[1].url.path(), "/lichess");
        assert!(requests.iter().all(|request| request.url.query_pairs().all(|(key, _)| key != "variant")));
    }

    // Lichess keeps Chess960 games apart from Standard (lila explorerXhr).
    #[tokio::test]
    async fn opening_explorer_reads_chess960_games_as_their_own() {
        use wiremock::matchers::query_param;

        let server = MockServer::start().await;
        let fen = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        Mock::given(method("GET")).and(path("/lichess")).and(query_param("variant", "chess960"))
            .and(query_param("fen", fen)).and(query_param("play", "e2e4"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "white": 1, "draws": 0, "black": 0, "moves": [{"uci": "e7e5", "white": 1, "draws": 0, "black": 0}],
            }))).expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let data = client.get_opening_explorer_at(&server.uri(), OpeningDatabase::Lichess, fen, &["e2e4".into()], true)
            .await.unwrap();
        assert_eq!(data.moves[0].uci, "e7e5");
    }

    #[tokio::test]
    async fn make_move_posts_uci_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/move/e2e4"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.make_move("g1", "e2e4").await.unwrap();
    }

    #[tokio::test]
    async fn make_move_times_out_when_server_never_answers_promptly() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/move/d7d5"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_delay(std::time::Duration::from_millis(200)),
            )
            .mount(&server)
            .await;

        let mut client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.request_timeout = std::time::Duration::from_millis(20);
        let error = client.make_move("g1", "d7d5").await.unwrap_err();
        // reqwest's timeout or the wake timer beside it, whichever ends first:
        // either way a move that may have landed, read as a timeout.
        assert!(outcome_unknown(&error), "{error:#}");
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.", "{error:#}");
    }

    // A runtime kept busy never moves paused tokio time, as tokio's clock
    // stands still while the tablet sleeps: a request left hanging must still
    // end, by the boot-time timer, so a move sent before a sleep does not hold
    // the board long after waking.
    #[cfg(feature = "transport")]
    #[tokio::test(start_paused = true)]
    async fn a_request_hanging_across_a_sleep_ends_on_waking() {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        // Takes the request and never answers.
        std::thread::spawn(move || {
            let held: Vec<_> = listener.incoming().take(2).collect();
            std::thread::sleep(std::time::Duration::from_secs(10));
            drop(held);
        });
        let mut client = LichessClient::with_base_url("test-token".into(), format!("http://{address}"));
        client.request_timeout = std::time::Duration::from_millis(50);
        async fn on_busy_runtime<T>(request: impl std::future::Future<Output = Result<T>>) -> anyhow::Error {
            let started = std::time::Instant::now();
            tokio::pin!(request);
            loop {
                tokio::select! {
                    biased;
                    result = &mut request => break result.err().expect("nothing answered"),
                    () = tokio::task::yield_now() => {}
                }
                assert!(started.elapsed() < std::time::Duration::from_secs(5), "the request never ended");
            }
        }
        let error = on_busy_runtime(client.make_move("g1", "e2e4")).await;
        assert!(outcome_unknown(&error), "{error:#}");
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.", "{error:#}");
        // A stream's setup waits for the headers the same way.
        let error = on_busy_runtime(client.stream_lines("/api/stream/event")).await;
        assert_eq!(user_facing_reason(&error), "Lichess didn't answer in time. Try again.", "{error:#}");
    }

    #[tokio::test]
    async fn board_post_unauthorized_does_not_wait_for_the_error_body() {
        let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", server.local_addr().unwrap());
        let (release, hold) = oneshot::channel();
        let task = tokio::spawn(async move {
            let mut socket = accept_http_request(server).await;
            socket.write_all(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 80\r\n\r\n").await.unwrap();
            hold.await.unwrap();
        });

        let client = LichessClient::with_base_url("test-token".into(), endpoint);
        let result = tokio::time::timeout(Duration::from_secs(2), client.make_move("g1", "e2e4")).await;
        release.send(()).unwrap();
        task.await.unwrap();
        assert!(is_unauthorized(&result.expect("401 headers should complete the request").unwrap_err()));
    }

    #[tokio::test]
    async fn board_posts_do_not_follow_redirects() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/move/e2e4"))
            .and(header("Authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
            .expect(1).mount(&server).await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/draw/true"))
            .and(header("Authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
            .expect(1).mount(&server).await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for error in [
            client.make_move("g1", "e2e4").await.unwrap_err(),
            client.draw("g1", true).await.unwrap_err(),
        ] {
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status,
                reqwest::StatusCode::TEMPORARY_REDIRECT);
        }
        assert_eq!(server.received_requests().await.unwrap().len(), 2);
    }

    #[tokio::test]
    async fn draw_posts_accept_true_to_offer_or_accept_a_draw() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/draw/true"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.draw("g1", true).await.unwrap();
    }

    #[tokio::test]
    async fn draw_posts_accept_false_to_decline() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/draw/false"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.draw("g1", false).await.unwrap();
    }

    #[tokio::test]
    async fn takeback_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/takeback/true"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.takeback("g1", true).await.unwrap();
    }

    #[tokio::test]
    async fn abort_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/abort"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.abort("g1").await.unwrap();
    }

    #[tokio::test]
    async fn berserk_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/berserk"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.berserk("g1").await.unwrap();
    }

    #[tokio::test]
    async fn add_time_posts_to_round_endpoint() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/round/g1/add-time/15"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.add_time("g1", 15).await.unwrap();
    }

    #[tokio::test]
    async fn claim_victory_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/claim-victory"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.claim_victory("g1").await.unwrap();
    }

    #[tokio::test]
    async fn chat_posts_the_preset_to_the_player_room_as_a_form() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/chat"))
            .and(header("Authorization", "Bearer test-token"))
            .and(header("Content-Type", "application/x-www-form-urlencoded"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .expect(3)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for text in ["Good luck", "Have fun!", "Thank you"] {
            client.write_player_chat("g1", ChatPreset::parse(text).unwrap()).await.unwrap();
        }
        let bodies = server.received_requests().await.unwrap().into_iter()
            .map(|request| String::from_utf8(request.body).unwrap())
            .collect::<Vec<_>>();
        assert_eq!(bodies, [
            "room=player&text=Good+luck",
            "room=player&text=Have+fun%21",
            "room=player&text=Thank+you",
        ]);
    }

    #[tokio::test]
    async fn chat_surfaces_lichess_error_body_and_does_not_follow_redirects() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/chat"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({"error": "Not your game"})))
            .expect(1).mount(&server).await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g2/chat"))
            .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
            .expect(1).mount(&server).await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let hello = ChatPreset::parse("Hello").unwrap();
        let error = client.write_player_chat("g1", hello).await.unwrap_err();
        assert!(error.to_string().contains("Not your game"), "{error}");
        let error = client.write_player_chat("g2", hello).await.unwrap_err();
        assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status, reqwest::StatusCode::TEMPORARY_REDIRECT);
        assert_eq!(server.received_requests().await.unwrap().len(), 2);
    }

    #[tokio::test]
    async fn takeback_surfaces_lichess_error_body() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/takeback/true"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({
                "error": "Takeback not possible"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.takeback("g1", true).await.unwrap_err();
        assert!(err.to_string().contains("Takeback not possible"));
    }

    #[tokio::test]
    async fn cancel_seek_deletes_the_accounts_seek() {
        let server = MockServer::start().await;
        Mock::given(method("DELETE"))
            .and(path("/api/board/seek"))
            .and(header("authorization", "Bearer test-token"))
            .respond_with(ResponseTemplate::new(204))
            .expect(1)
            .mount(&server)
            .await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.cancel_seek().await.unwrap();
    }

    #[tokio::test]
    async fn create_seek_posts_form_encoded_time_control() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(200))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        // Deliberately not draining the returned stream here -- the point of this
        // test is just the request shape. Draining/holding-open behavior is covered
        // by `create_seek_keeps_the_stream_open_until_the_server_closes_it` below.
        let _stream = client.create_seek(600, 0, false, "random", None, false).await.unwrap();
    }

    #[tokio::test]
    async fn a_second_seek_refused_by_lichess_is_no_rate_limit() {
        // lila's boardApiConcurrency (one seek per account) and its setupPost
        // limit both answer 429; only the body tells them apart.
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .and(body_string_contains("time=10"))
            .respond_with(ResponseTemplate::new(429)
                .set_body_json(serde_json::json!({"error": "Please only run 1 request(s) at a time"})))
            .mount(&server)
            .await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .and(body_string_contains("time=15"))
            .respond_with(ResponseTemplate::new(429).insert_header("retry-after", "90")
                .set_body_json(serde_json::json!({"error": "Too many requests. Try again later."})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let open = client.create_seek(600, 0, false, "random", None, false).await.err().unwrap();
        assert!(open.downcast_ref::<HttpResponseError>().is_none(), "{open}");
        assert_eq!(http_retry_after(&open, reqwest::StatusCode::TOO_MANY_REQUESTS), None);
        assert!(lichess_answered(&open));
        assert_eq!(user_facing_reason(&open),
                   "This account already has a seek open, perhaps in another app. Try again once it ends.");

        let limited = client.create_seek(900, 0, false, "random", None, false).await.err().unwrap();
        assert_eq!(limited.downcast_ref::<HttpResponseError>().map(|error| error.status),
                   Some(reqwest::StatusCode::TOO_MANY_REQUESTS));
        assert_eq!(http_retry_after(&limited, reqwest::StatusCode::TOO_MANY_REQUESTS), Some(Duration::from_secs(90)));

        // Only the seek reads the body: a challenge's 429 stays a rate limit.
        Mock::given(method("POST"))
            .and(path("/api/challenge/friend"))
            .respond_with(ResponseTemplate::new(429)
                .set_body_json(serde_json::json!({"error": "Please only run 1 request(s) at a time"})))
            .mount(&server)
            .await;
        let challenge = client.create_challenge("friend", GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "random", None, false)
            .await.err().unwrap();
        assert_eq!(challenge.downcast_ref::<HttpResponseError>().map(|error| error.status),
                   Some(reqwest::StatusCode::TOO_MANY_REQUESTS));
    }

    #[tokio::test]
    async fn create_seek_posts_rated_and_color_when_not_random() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .and(body_string_contains("rated=true"))
            .and(body_string_contains("color=white"))
            .respond_with(ResponseTemplate::new(200))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let _stream = client.create_seek(600, 0, true, "white", None, false).await.unwrap();
    }

    #[tokio::test]
    async fn create_seek_omits_color_when_random() {
        // Confirmed against api-board-seek.yaml: color is "Better left empty to
        // automatically get 50% white" -- an explicit "random" isn't documented as
        // equivalent, so this should omit the field entirely rather than send it.
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(200))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let _stream = client.create_seek(600, 0, false, "random", None, false).await.unwrap();

        let requests = server.received_requests().await.unwrap();
        let body = String::from_utf8(requests[0].body.clone()).unwrap();
        assert!(!body.contains("color="), "expected no color field, got body: {body}");
    }

    #[tokio::test]
    async fn match_creation_does_not_follow_redirects() {
        let server = MockServer::start().await;
        for route in ["/api/board/seek", "/api/challenge/opponent", "/api/challenge/ai", "/api/challenge/open"] {
            Mock::given(method("POST")).and(path(route))
                .and(header("Authorization", "Bearer test-token"))
                .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
                .expect(1).mount(&server).await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for error in [
            client.create_seek(600, 0, false, "random", None, false).await.err(),
            client.create_challenge("opponent", GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "random", None, false).await.err(),
            client.challenge_ai(3, GameClock::RealTime { limit_seconds: 600, increment: 0 }, "random", None, false).await.err(),
            client.create_open_challenge(600, 0, false, false).await.err(),
        ] {
            let error = error.expect("a redirected request must fail");
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status,
                reqwest::StatusCode::TEMPORARY_REDIRECT);
        }
        assert_eq!(server.received_requests().await.unwrap().len(), 4);
    }

    #[tokio::test]
    async fn create_challenge_posts_to_username_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/opponent"))
            .respond_with(ResponseTemplate::new(200).set_body_string("\n{\"id\":\"direct01\"}\n{\"done\":\"accepted\"}\n"))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let (id, name, mut lines) = client.create_challenge("opponent", GameClock::RealTime { limit_seconds: 600, increment: 5 }, false, "random", None, false).await.unwrap();
        assert_eq!((id.as_str(), name), ("direct01", None));
        assert_eq!(lines.next().await.as_deref(), Some(r#"{"done":"accepted"}"#));
    }

    #[tokio::test]
    async fn a_sent_challenge_names_the_opponent_as_lichess_writes_it() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (dest, expected) in [
            (r#"{"id":"friend","name":"FrIeNd"}"#, Some("FrIeNd")),
            (r#"{"id":"someone","name":"Someone"}"#, None),
            ("null", None),
            ("42", None),
        ] {
            server.reset().await;
            Mock::given(method("POST"))
                .and(path("/api/challenge/friend"))
                .respond_with(ResponseTemplate::new(200).set_body_string(format!("{{\"id\":\"direct01\",\"destUser\":{dest}}}\n")))
                .mount(&server)
                .await;
            let (id, name, _) = client.create_challenge("friend", GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "white", None, false).await.unwrap();
            assert_eq!((id.as_str(), name.as_deref()), ("direct01", expected), "{dest}");
        }
    }

    #[tokio::test]
    async fn direct_challenge_checks_usernames_before_sending() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for username in ["", "a", "two words", "José", "chess.example", &"a".repeat(31)] {
            let result = client.create_challenge(username, GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "white", None, false).await;
            assert!(result.err().is_some_and(|error| error.to_string().contains("username")), "{username:?}");
        }
        assert!(server.received_requests().await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn direct_challenge_names_use_the_player_route() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let longest_name = "abcdefghijklmnopqrstuvwxy12345";
        for (username, expected) in [
            ("ai", "AI"),
            ("open", "Open"),
            ("oPeN", "oPeN"),
            (" 1_Friend- ", "1_Friend-"),
            (longest_name, longest_name),
        ] {
            Mock::given(method("POST"))
                .and(path(format!("/api/challenge/{expected}")))
                .respond_with(ResponseTemplate::new(200).set_body_string("{\"id\":\"direct01\"}\n"))
                .expect(1)
                .mount(&server)
                .await;
            let (id, _, _) = client.create_challenge(username, GameClock::RealTime { limit_seconds: 600, increment: 0 }, false, "white", None, false).await.unwrap();
            assert_eq!(id, "direct01");
        }
    }

    #[tokio::test]
    async fn challenge_ai_posts_level_clock_and_color() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/ai"))
            .and(body_string_contains("level=3"))
            .and(body_string_contains("clock.limit=300"))
            .and(body_string_contains("clock.increment=2"))
            .and(body_string_contains("color=black"))
            .respond_with(ResponseTemplate::new(201).set_body_json(serde_json::json!({"id": "computer"})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        assert_eq!(client.challenge_ai(3, GameClock::RealTime { limit_seconds: 300, increment: 2 }, "black", None, false).await.unwrap(), "computer");
    }

    // A Rematch of a From Position game: FromPositionFEN.yaml's `fen`, and no
    // variant field, which Lichess derives from the position (lila autoVariant).
    #[tokio::test]
    async fn challenges_from_a_position_send_only_its_fen() {
        const ODDS: &str = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1";
        const ODDS_FORM: &str = "fen=rnbqkbnr%2Fpppppppp%2F8%2F8%2F8%2F8%2FPPPPPPPP%2FRNBQKBQR+w+KQkq+-+0+1";
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let friend = Mock::given(method("POST")).and(path("/api/challenge/Friend"))
            .respond_with(ResponseTemplate::new(200).set_body_string("{\"id\":\"direct01\"}\n"))
            .expect(1).mount_as_scoped(&server).await;
        let _stream = client.create_challenge("Friend", GameClock::RealTime { limit_seconds: 600, increment: 5 }, false, "black", Some(ODDS), false)
            .await.unwrap();
        assert_eq!(only_request_body(&server).await,
            format!("rated=false&clock.limit=600&clock.increment=5&keepAliveStream=true&color=black&{ODDS_FORM}"));
        drop(friend);
        server.reset().await;

        Mock::given(method("POST")).and(path("/api/challenge/ai"))
            .respond_with(ResponseTemplate::new(201).set_body_json(serde_json::json!({"id": "computer"})))
            .expect(1).mount(&server).await;
        client.challenge_ai(4, GameClock::Correspondence { days: 3 }, "white", Some(ODDS), false).await.unwrap();
        assert_eq!(only_request_body(&server).await, format!("level=4&days=3&color=white&{ODDS_FORM}"));
    }

    // Every creation form takes `variant` (lila SetupForm); a Chess960 one
    // names it, beside any start of its own.
    #[tokio::test]
    async fn chess960_games_are_created_as_chess960() {
        const START_FORM: &str = "fen=bbqnnrkr%2Fpppppppp%2F8%2F8%2F8%2F8%2FPPPPPPPP%2FBBQNNRKR+w+KQkq+-+0+1";
        let start = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w KQkq - 0 1";
        let clock = GameClock::RealTime { limit_seconds: 600, increment: 5 };
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let scoped = |route: &'static str, body: serde_json::Value, stream: bool| {
            let template = if stream {
                ResponseTemplate::new(200).set_body_string(format!("{body}\n"))
            } else {
                ResponseTemplate::new(200).set_body_json(body)
            };
            Mock::given(method("POST")).and(path(route)).respond_with(template).expect(1)
        };
        let mock = scoped("/api/challenge/Friend", serde_json::json!({"id": "direct01"}), true).mount_as_scoped(&server).await;
        let _stream = client.create_challenge("Friend", clock, true, "black", Some(start), true).await.unwrap();
        assert_eq!(only_request_body(&server).await,
            format!("rated=true&clock.limit=600&clock.increment=5&keepAliveStream=true&color=black&{START_FORM}&variant=chess960"));
        drop(mock);
        server.reset().await;
        let mock = scoped("/api/challenge/ai", serde_json::json!({"id": "computer"}), false).mount_as_scoped(&server).await;
        client.challenge_ai(4, clock, "white", None, true).await.unwrap();
        assert_eq!(only_request_body(&server).await, "level=4&clock.limit=600&clock.increment=5&color=white&variant=chess960");
        drop(mock);
        server.reset().await;
        let mock = scoped("/api/board/seek", serde_json::json!({"id": "seek0001"}), false).mount_as_scoped(&server).await;
        client.create_correspondence_seek(3, true, None, true).await.unwrap();
        assert_eq!(only_request_body(&server).await, "rated=true&days=3&variant=chess960");
        drop(mock);
        server.reset().await;
        let mock = scoped("/api/board/seek", serde_json::json!({}), true).mount_as_scoped(&server).await;
        let _stream = client.create_seek(600, 5, false, "random", None, true).await.unwrap();
        assert_eq!(only_request_body(&server).await, "rated=false&time=10&increment=5&variant=chess960");
        drop(mock);
        server.reset().await;
        Mock::given(method("POST")).and(path("/api/challenge/open"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "id": "open0001", "url": "https://lichess.org/open0001",
                "urlWhite": "https://lichess.org/open0001?color=white", "urlBlack": "https://lichess.org/open0001?color=black",
            }))).expect(1).mount(&server).await;
        let _ = client.create_open_challenge(600, 5, true, true).await;
        assert_eq!(only_request_body(&server).await, "rated=true&clock.limit=600&clock.increment=5&variant=chess960");
    }

    #[tokio::test]
    async fn create_challenge_sets_keep_alive_stream() {
        // Regression test: without keepAliveStream=true, /api/challenge/{username}
        // returns a single JSON object (not a stream) and the challenge expires
        // after 20s regardless of what the client does afterward -- confirmed
        // against lichess-org/api's api-challenge-username.yaml.
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/opponent"))
            .and(body_string_contains("keepAliveStream=true"))
            .respond_with(ResponseTemplate::new(200).set_body_string("{\"id\":\"direct01\"}\n"))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let _stream = client.create_challenge("opponent", GameClock::RealTime { limit_seconds: 600, increment: 5 }, false, "random", None, false).await.unwrap();
    }

    #[tokio::test]
    async fn create_seek_keeps_the_stream_open_until_the_server_closes_it() {
        // Regression test for the fire-and-forget bug found via live testing against
        // production Lichess: a seek POST that returns without draining its response
        // stream let the connection (and therefore the seek) close immediately.
        // wiremock's chunked body simulates a server that keeps sending data for a
        // bit -- this asserts the stream actually yields everything the server sends
        // rather than being dropped after the initial response.
        use futures_util::StreamExt;
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(200).set_body_string("\n\n\n"))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let mut seek = client.create_seek(600, 0, false, "random", None, false).await.unwrap();
        let mut count = 0;
        while seek.lines.next().await.is_some() {
            count += 1;
        }
        assert_eq!(count, 3, "expected all keep-alive lines to be drainable from the stream");
        assert!(!seek.broke(), "Lichess closed it");
    }

    // A seek whose connection drops mid-stream ends its lines as Lichess's
    // close does; it says so, so the seek is withdrawn rather than left to
    // a pool that has not seen the hang-up.
    #[tokio::test]
    async fn a_seek_whose_connection_breaks_says_so() {
        use futures_util::StreamExt;
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        let server = tokio::spawn(async move {
            let mut socket = accept_http_request(listener).await;
            socket.get_mut().write_all(b"HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nTransfer-Encoding: chunked\r\n\r\n1\r\n\n\r\n").await.unwrap();
            socket.get_mut().flush().await.unwrap();
        });
        let mut seek = LichessClient::with_base_url("tok".into(), endpoint)
            .create_seek(600, 0, false, "random", None, false).await.unwrap();
        server.await.unwrap();
        while seek.lines.next().await.is_some() {}
        assert!(seek.broke(), "the chunked body ended without its last chunk");
    }

    #[tokio::test]
    async fn create_open_challenge_posts_clock_and_rated_form_fields() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/open"))
            .and(body_string_contains("clock.limit=600"))
            .and(body_string_contains("clock.increment=5"))
            .and(body_string_contains("rated=false"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "id": "ovdODEHx",
                "url": "https://lichess.org/ovdODEHx",
                "urlWhite": "https://lichess.org/ovdODEHx?color=white",
                "urlBlack": "https://lichess.org/ovdODEHx?color=black"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let challenge = client.create_open_challenge(600, 5, false, false).await.unwrap();
        assert_eq!(challenge.id, "ovdODEHx");
        assert_eq!(challenge.url_white, "https://lichess.org/ovdODEHx?color=white");
    }

    #[tokio::test]
    async fn create_open_challenge_bails_on_error_status() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/open"))
            .respond_with(ResponseTemplate::new(400))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let result = client.create_open_challenge(600, 0, false, false).await;
        assert!(result.is_err());
    }

    #[tokio::test]
    async fn create_seek_bails_on_error_status() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(400))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let result = client.create_seek(600, 0, false, "random", None, false).await;
        assert!(result.is_err());
    }

    async fn only_request_body(server: &MockServer) -> String {
        let requests = server.received_requests().await.unwrap();
        assert_eq!(requests.len(), 1);
        String::from_utf8(requests[0].body.clone()).unwrap()
    }

    #[test]
    fn challenge_clocks_send_either_a_clock_or_days() {
        for (seconds, time) in [(15, "0.25"), (30, "0.5"), (45, "0.75"), (90, "1.5"), (600, "10"), (10_800, "180")] {
            assert_eq!(seek_minutes(seconds), time);
        }
        assert_eq!(GameClock::RealTime { limit_seconds: 90, increment: 3 }.challenge_form().unwrap()[0],
                   ("clock.limit", "90".to_owned()));
        assert_eq!(GameClock::RealTime { limit_seconds: 300, increment: 2 }.challenge_form().unwrap(), vec![
            ("clock.limit", "300".to_string()), ("clock.increment", "2".to_string()),
        ]);
        for days in CORRESPONDENCE_DAYS {
            assert_eq!(GameClock::Correspondence { days }.challenge_form().unwrap(), vec![("days", days.to_string())]);
        }
        for days in [0, 4, 6, 8, 15, 30] {
            let error = GameClock::Correspondence { days }.challenge_form().unwrap_err();
            assert!(error.to_string().contains("days per move"), "{days}");
        }
    }

    // api-board-seek.yaml: `days` replaces `time`/`increment`, and color is
    // only in the real-time branch. The reply is one JSON object.
    #[tokio::test]
    async fn correspondence_seek_posts_days_and_returns_the_seek_id() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/seek"))
            .and(header("Authorization", "Bearer test-token"))
            .and(body_string_contains("days=3"))
            .and(body_string_contains("rated=true"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"id": "seek0001"})))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        assert_eq!(client.create_correspondence_seek(3, true, None, false).await.unwrap(), "seek0001");
        let body = only_request_body(&server).await;
        for field in ["time=", "increment=", "color="] {
            assert!(!body.contains(field), "unexpected {field} in {body}");
        }
    }

    #[tokio::test]
    async fn correspondence_seek_reports_lichess_errors_and_waits() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let rejected = Mock::given(method("POST")).and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({"error": "Too many seeks"})))
            .expect(1).mount_as_scoped(&server).await;
        let error = client.create_correspondence_seek(7, false, None, false).await.unwrap_err();
        assert!(error.to_string().contains("Too many seeks"), "{error}");
        drop(rejected);

        let _offline = Mock::given(method("POST")).and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(503).insert_header("Retry-After", "120"))
            .expect(1).mount_as_scoped(&server).await;
        let error = client.create_correspondence_seek(7, false, None, false).await.unwrap_err();
        assert_eq!(http_retry_after(&error, reqwest::StatusCode::SERVICE_UNAVAILABLE), Some(Duration::from_secs(120)));
    }

    #[tokio::test]
    async fn correspondence_seek_does_not_follow_redirects() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let error = client.create_correspondence_seek(3, false, None, false).await.unwrap_err();
        assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status, reqwest::StatusCode::TEMPORARY_REDIRECT);
    }

    // api-challenge-username.yaml: "Clock settings must be omitted" with
    // `days`. The held-open stream still reports the friend's answer.
    #[tokio::test]
    async fn correspondence_challenge_sends_days_without_a_clock() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/opponent"))
            .and(body_string_contains("days=7"))
            .and(body_string_contains("rated=true"))
            .and(body_string_contains("color=white"))
            .and(body_string_contains("keepAliveStream=true"))
            .respond_with(ResponseTemplate::new(200).set_body_string("{\"id\":\"direct01\"}\n{\"done\":\"accepted\"}\n"))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let (id, _, mut lines) = client.create_challenge("opponent", GameClock::Correspondence { days: 7 }, true, "white", None, false)
            .await.unwrap();
        assert_eq!(id, "direct01");
        assert_eq!(lines.next().await.as_deref(), Some(r#"{"done":"accepted"}"#));
        assert!(!only_request_body(&server).await.contains("clock."));
    }

    // api-challenge-ai.yaml takes `days` the same way.
    #[tokio::test]
    async fn correspondence_computer_game_sends_days_without_a_clock() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/ai"))
            .and(body_string_contains("level=2"))
            .and(body_string_contains("days=14"))
            .and(body_string_contains("color=black"))
            .respond_with(ResponseTemplate::new(201).set_body_json(serde_json::json!({"id": "computer"})))
            .expect(1)
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        assert_eq!(client.challenge_ai(2, GameClock::Correspondence { days: 14 }, "black", None, false).await.unwrap(), "computer");
        assert!(!only_request_body(&server).await.contains("clock."));
    }

    #[tokio::test]
    async fn correspondence_days_outside_the_lichess_set_never_leave_the_device() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for days in [0, 4, 15] {
            let clock = GameClock::Correspondence { days };
            for error in [
                client.create_correspondence_seek(days, false, None, false).await.unwrap_err(),
                client.create_challenge("opponent", clock, false, "random", None, false).await.err().unwrap(),
                client.challenge_ai(3, clock, "random", None, false).await.unwrap_err(),
            ] {
                assert!(error.to_string().contains("days per move"), "{days}: {error}");
            }
        }
        assert!(server.received_requests().await.unwrap().is_empty());
    }

    // api-board-seek.yaml: `ratingRange` is "low-high" ("1500-1800"), in the
    // part of the schema both kinds of seek share. The whole form is pinned,
    // field order included.
    #[tokio::test]
    async fn real_time_seek_sends_the_rating_range_as_low_dash_high() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(200)).expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let range = RatingRange { min: 1320, max: 1720 };
        let _stream = client.create_seek(600, 5, true, "white", Some(range), false).await.unwrap();
        assert_eq!(only_request_body(&server).await,
            "rated=true&time=10&increment=5&color=white&ratingRange=1320-1720");
    }

    #[tokio::test]
    async fn correspondence_seek_sends_the_rating_range_as_low_dash_high() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/seek"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"id": "seek0002"})))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let range = RatingRange { min: 1300, max: 2100 };
        assert_eq!(client.create_correspondence_seek(5, false, Some(range), false).await.unwrap(), "seek0002");
        assert_eq!(only_request_body(&server).await, "rated=false&days=5&ratingRange=1300-2100");
    }

    // "Any" opponent: the field is left out, as the spec advises, for both kinds.
    #[tokio::test]
    async fn seeks_for_any_opponent_send_no_rating_range() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/board/seek")).and(body_string_contains("time="))
            .respond_with(ResponseTemplate::new(200)).expect(1).mount(&server).await;
        Mock::given(method("POST")).and(path("/api/board/seek")).and(body_string_contains("days="))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"id": "seek0003"})))
            .expect(1).mount(&server).await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let _stream = client.create_seek(600, 0, false, "random", None, false).await.unwrap();
        client.create_correspondence_seek(3, true, None, false).await.unwrap();
        let bodies: Vec<String> = server.received_requests().await.unwrap().iter()
            .map(|request| String::from_utf8(request.body.clone()).unwrap()).collect();
        assert_eq!(bodies, ["rated=false&time=10&increment=0", "rated=true&days=3"]);
    }

    // lila takes a range only with its low end below its high end; ratings
    // run from 400 to 4000. Anything else stays on the device.
    #[tokio::test]
    async fn rating_ranges_lichess_would_refuse_never_leave_the_device() {
        let server = MockServer::start().await;
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for (min, max, message) in [
            (1700, 1300, "lower opponent rating"),
            (1500, 1500, "lower opponent rating"),
            (300, 700, "between 400 and 4000"),
            (0, 1000, "between 400 and 4000"),
            (3800, 4200, "between 400 and 4000"),
        ] {
            let range = Some(RatingRange { min, max });
            for error in [
                client.create_seek(600, 0, false, "random", range, false).await.err().unwrap(),
                client.create_correspondence_seek(3, false, range, false).await.unwrap_err(),
            ] {
                assert!(error.to_string().contains(message), "{min}-{max}: {error}");
            }
        }
        assert!(server.received_requests().await.unwrap().is_empty());
        // The ends themselves are ratings Lichess can hold.
        assert_eq!(seek_rating_range_error(RatingRange { min: 400, max: 4000 }), None);
        assert_eq!(seek_rating_range_error(RatingRange { min: 400, max: 401 }), None);
    }

    #[tokio::test]
    async fn get_account_surfaces_lichess_error_body_not_just_status_code() {
        // Real Lichess behavior, confirmed against production: a scope-missing
        // request comes back with an actionable JSON body, e.g.
        // {"error":"Missing scope: board:play"} -- previously discarded entirely,
        // surfacing only the bare status code to whoever called this.
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/account"))
            .respond_with(ResponseTemplate::new(403).set_body_json(serde_json::json!({
                "error": "Missing scope: board:play"
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let err = client.get_account().await.unwrap_err();
        assert!(
            err.to_string().contains("Missing scope: board:play"),
            "expected the Lichess error body's reason in the error message, got: {}",
            err
        );
    }

    #[tokio::test]
    async fn stream_lines_yields_ndjson_lines_and_skips_blank_keepalives() {
        use futures_util::StreamExt;
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/stream/event"))
            .respond_with(ResponseTemplate::new(200).set_body_string(
                "{\"type\":\"gameStart\",\"game\":{\"id\":\"g1\"}}\n\n{\"type\":\"gameFinish\",\"game\":{\"id\":\"g1\"}}\n",
            ))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let mut lines = client.stream_lines("/api/stream/event").await.unwrap();
        let mut collected = Vec::new();
        while let Some(line) = lines.next().await {
            collected.push(line);
        }
        assert_eq!(
            collected,
            vec![
                r#"{"type":"gameStart","game":{"id":"g1"}}"#.to_string(),
                "".to_string(),
                r#"{"type":"gameFinish","game":{"id":"g1"}}"#.to_string(),
            ]
        );
    }

    #[tokio::test]
    async fn claim_draw_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/board/game/g1/claim-draw"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"ok": true})))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.claim_draw("g1").await.unwrap();
    }

    #[tokio::test]
    async fn invitation_requests_do_not_follow_redirects() {
        let server = MockServer::start().await;
        for (verb, route) in [
            ("GET", "/api/challenge"),
            ("GET", "/api/challenge/invite01/show"),
            ("POST", "/api/challenge/invite01/accept"),
            ("POST", "/api/challenge/invite01/decline"),
        ] {
            Mock::given(method(verb)).and(path(route))
                .and(header("Authorization", "Bearer test-token"))
                .respond_with(ResponseTemplate::new(307).insert_header("Location", "/unexpected"))
                .expect(1).mount(&server).await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        for error in [
            client.get_challenges().await.unwrap_err(),
            client.get_challenge_terms("invite01").await.unwrap_err(),
            client.accept_challenge("invite01").await.unwrap_err(),
            client.decline_challenge("invite01", None).await.unwrap_err(),
        ] {
            assert_eq!(error.downcast_ref::<HttpResponseError>().unwrap().status,
                reqwest::StatusCode::TEMPORARY_REDIRECT);
        }
        assert_eq!(server.received_requests().await.unwrap().len(), 4);
    }

    #[tokio::test]
    async fn get_challenges_parses_incoming_list() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/challenge"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "in": [
                    {"id": "c1", "challenger": {"id": "opp", "name": "Opponent"},
                     "timeControl": {"limit": 600, "increment": 0}},
                    {"id": "c2", "challenger": {"id": "opp", "name": "Opponent"},
                     "timeControl": {"type": "correspondence", "daysPerTurn": 3}},
                    {"id": "c3", "challenger": {"id": "opp", "name": "Opponent"},
                     "timeControl": {"type": "unlimited"}},
                    {"id": "c4", "challenger": {"id": "opp", "name": "Opponent"},
                     "timeControl": {"type": "future"}},
                    {"id": "c5", "challenger": {"id": "opp", "name": "Opponent"}}
                ],
                "out": []
            })))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let challenges = client.get_challenges().await.unwrap().incoming;
        assert_eq!(challenges.len(), 5);
        assert_eq!(challenges[0].id, "c1");
        assert_eq!(challenges[0].challenger.as_ref().map(|user| user.name.as_str()), Some("Opponent"));
        let clocks = challenges.iter().filter_map(|c| c.terms.time_control.as_ref()).collect::<Vec<_>>();
        assert_eq!(clocks[0].limit, Some(600));
        assert_eq!(clocks[0].increment, Some(0));
        assert_eq!(clocks[1].kind.as_deref(), Some("correspondence"));
        assert_eq!(clocks[1].days_per_turn, Some(3));
        assert_eq!(clocks[2].kind.as_deref(), Some("unlimited"));
        assert_eq!(clocks[3].kind.as_deref(), Some("future"));
        assert_eq!(challenges[4].terms.time_control, None);
    }

    #[tokio::test]
    async fn only_a_challenge_read_scope_denial_stops_list_retries() {
        for (status, reason, denied) in [
            (403, "Missing scope: challenge:read", true),
            (403, "Missing scope:\nchallenge:read", false),
            (403, "Missing scope: board:play", false),
            (403, "Access denied", false),
            (503, "Missing scope: challenge:read", false),
        ] {
            let server = MockServer::start().await;
            Mock::given(method("GET"))
                .and(path("/api/challenge"))
                .respond_with(ResponseTemplate::new(status).set_body_json(serde_json::json!({"error": reason})))
                .mount(&server)
                .await;
            let client = LichessClient::with_base_url("test-token".into(), server.uri());
            assert_eq!(is_challenge_read_denial(&client.get_challenges().await.unwrap_err()), denied);
        }
    }

    #[tokio::test]
    async fn get_challenge_terms_checks_the_requested_identity() {
        let server = MockServer::start().await;
        for requested in ["matching", "different"] {
            Mock::given(method("GET"))
                .and(path(format!("/api/challenge/{requested}/show")))
                .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                    "id": "matching", "variant": {"key": "fromPosition", "name": "From Position"},
                    "speed": "blitz", "timeControl": {"type": "clock", "limit": 180, "increment": 0}
                })))
                .mount(&server)
                .await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let terms = client.get_challenge_terms("matching").await.unwrap();
        assert_eq!(terms.variant.unwrap().key, "fromPosition");
        assert_eq!(terms.speed.as_deref(), Some("blitz"));
        assert_eq!(terms.time_control.unwrap().limit, Some(180));
        let error = client.get_challenge_terms("different").await.unwrap_err();
        assert!(error.to_string().contains("another challenge"));
    }

    #[tokio::test]
    async fn accept_challenge_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/c1/accept"))
            .respond_with(ResponseTemplate::new(200))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.accept_challenge("c1").await.unwrap();
    }

    #[tokio::test]
    async fn decline_challenge_posts_to_correct_path() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/challenge/c1/decline"))
            .respond_with(ResponseTemplate::new(200))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.decline_challenge("c1", None).await.unwrap();
    }

    #[tokio::test]
    async fn a_decline_with_a_reason_sends_it_as_a_form() {
        let server = MockServer::start().await;
        for (id, reason) in [("c1", "tooFast"), ("c2", "variant")] {
            Mock::given(method("POST"))
                .and(path(format!("/api/challenge/{id}/decline")))
                .and(header("content-type", "application/x-www-form-urlencoded"))
                .and(body_string(format!("reason={reason}")))
                .respond_with(ResponseTemplate::new(200))
                .expect(1)
                .mount(&server)
                .await;
        }
        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        client.decline_challenge("c1", Some(DeclineReason::TooFast)).await.unwrap();
        client.decline_challenge("c2", Some(DeclineReason::Variant)).await.unwrap();
    }

    #[tokio::test]
    async fn stream_lines_bails_on_error_status() {
        let server = MockServer::start().await;
        Mock::given(method("GET"))
            .and(path("/api/stream/event"))
            .respond_with(ResponseTemplate::new(404))
            .mount(&server)
            .await;

        let client = LichessClient::with_base_url("test-token".into(), server.uri());
        let result = client.stream_lines("/api/stream/event").await;
        assert!(result.is_err());
    }
}
