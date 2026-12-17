//! End-to-end scenarios for the AppLoad router.
//!
//! AppLoad's client reads its socket path from the first program argument and
//! keeps the socket private, so the router cannot be driven in-process. This
//! binary (harness = false) plays the tablet instead: it listens on a
//! SOCK_SEQPACKET socket, starts itself again as the real backend on that
//! socket, and speaks the wire protocol. Nothing here reaches the network:
//! without a saved token the router answers locally, and the signed-in
//! scenarios (built only with the test-endpoint feature) talk to a local mock
//! of lichess.org.
//!
//! Each scenario checks that the backend stays up, answers every request that
//! carries a request ID, rejects malformed input with an error message, and
//! exits cleanly when the frontend goes away.

use backend::backend_app::LichessBackend;
use serde_json::{json, Value};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::time::{Duration, Instant};

#[cfg(feature = "test-endpoint")]
#[path = "appload_router/mock_lichess.rs"]
mod mock_lichess;

const CHILD_ENV: &str = "APPLOAD_ROUTER_TEST_CHILD";
const FRONTEND_TO_BACKEND: u32 = 1;
const BACKEND_TO_FRONTEND: u32 = 2;
const NEW_COORDINATOR: u32 = 0xFFFF_FFFE;

fn main() {
    if std::env::var_os(CHILD_ENV).is_some() {
        run_backend();
        return;
    }
    let real = real_uptime::start();
    #[cfg(not(feature = "test-endpoint"))]
    assert!(!real, "REAL_UPTIME needs the test-endpoint scenarios");
    // ROUTER_SOAK=<cycles> runs only the long-session soak.
    #[cfg(feature = "test-endpoint")]
    if let Some(cycles) = std::env::var("ROUTER_SOAK").ok().and_then(|cycles| cycles.parse().ok()) {
        a_long_session_keeps_its_memory_flat(cycles);
        return;
    }
    // PROTOCOL_FUZZ=<messages> runs only the random-message fuzz.
    #[cfg(feature = "test-endpoint")]
    if let Some(count) = std::env::var("PROTOCOL_FUZZ").ok().and_then(|count| count.parse().ok()) {
        let seed = std::env::var("PROTOCOL_FUZZ_SEED").ok().and_then(|seed| seed.parse().ok()).unwrap_or(1);
        random_messages_never_stop_the_backend(count, seed);
        return;
    }
    // REAL_UPTIME=1 runs only the scenarios that sleep (see real_uptime)
    // whose wake reaches the backend through stream lines.
    #[cfg(feature = "test-endpoint")]
    if real {
        a_board_slept_on_is_reopened_at_the_wake();
        a_board_frame_read_after_a_sleep_is_not_taken_as_fresh();
        println!("appload_router: the sleep scenarios passed on the uptime file");
        return;
    }
    let started = Instant::now();
    let signed_out: &[fn()] = &[
        signed_out_requests_are_answered_without_the_network,
        malformed_and_unknown_messages_get_an_error_and_the_backend_keeps_running,
        settings_survive_a_frontend_reload,
        a_closed_frontend_stops_the_backend_cleanly,
        the_installed_backend_starts_and_stops,
    ];
    signed_out.iter().for_each(|scenario| scenario());
    #[cfg(feature = "test-endpoint")]
    {
        let signed_in: &[fn()] = &[
            a_signed_in_game_is_played_to_the_end,
            a_dropped_game_stream_catches_up_after_reconnecting,
            a_board_slept_on_is_reopened_at_the_wake,
            a_board_slept_on_before_its_answer_is_reopened,
            a_board_frame_read_after_a_sleep_is_not_taken_as_fresh,
            an_account_slept_on_catches_up_at_the_wake,
            an_account_stream_slept_on_before_its_answer_is_reopened,
            a_sleep_while_reconnecting_starts_the_backoff_over,
            a_seek_slept_on_is_withdrawn_at_the_wake,
            a_seek_whose_connection_drops_is_withdrawn,
            a_challenge_slept_on_is_withdrawn_at_the_wake,
            a_start_in_seconds_reaches_lichess_in_its_own_units,
            a_chat_limit_holds_the_presets_until_it_runs,
            a_chat_limit_stays_with_its_account,
            a_sixth_chat_line_waits_out_the_flood_window,
            the_opponents_chat_after_the_end_still_shows,
            a_board_opened_mid_game_does_not_show_old_chat_again,
            a_board_opened_mid_game_shows_a_line_said_as_the_game_ended,
            a_line_after_only_lichess_notices_still_shows,
            a_limited_chat_read_is_waited_out_after_the_end,
            a_limited_chat_read_as_a_board_opened_is_made_after_the_wait,
            a_computer_game_whose_answer_was_lost_is_found,
            a_left_computer_request_leaves_the_next_game_alone,
            an_accept_whose_answer_was_lost_is_settled,
            a_qr_code_slept_past_expires_at_the_wake,
            a_reply_slept_on_mid_body_fails_at_the_wake,
            a_move_slept_on_is_settled_at_the_wake,
            a_move_the_gateway_timed_out_is_settled_when_shown,
            a_challenge_canceled_quietly_is_noticed,
            a_revoked_token_signs_the_board_out_once,
            a_sign_out_lets_a_move_on_its_way_be_answered_first,
            signing_back_in_holds_the_next_move_behind_one_on_its_way,
            signing_out_withdraws_a_challenge_before_revoking,
            signing_out_withdraws_a_challenge_lichess_creates_meanwhile,
            home_lists_and_withdraws_challenges_the_account_sent,
            a_token_without_challenge_read_still_withdraws_a_lost_challenge,
            a_lost_challenge_is_tried_again_once_lichess_is_back,
            a_lost_challenge_is_withdrawn_after_a_restart,
            a_lost_challenge_is_tried_again_at_a_switch_and_its_old_list_stays_put,
            a_full_playing_list_says_more_games_are_on_lichess,
            switching_accounts_lets_a_move_on_its_way_be_answered,
            switching_accounts_keeps_a_left_action_s_limit_to_its_account,
            a_computer_game_takes_back_but_offers_no_draw,
            an_incoming_challenge_is_accepted_and_starts_a_game,
            a_late_swiss_announcement_reaches_the_open_board,
            a_listed_swiss_reaches_the_open_board_unannounced,
            a_listed_seek_game_offers_a_new_opponent_unannounced,
            a_late_seek_announcement_offers_a_new_opponent,
            a_rate_limited_move_says_to_wait_and_is_not_retried,
            a_seek_is_matched_and_a_cancelled_seek_is_withdrawn,
            a_correspondence_seek_is_outside_the_real_time_seek_limit,
            history_pages_without_repeats_and_exports_pgn_unchanged,
            a_finished_game_opens_in_review_with_cloud_evaluations,
            chat_presets_opponent_lines_and_a_claimed_win,
            draw_offers_are_declined_and_accepted_with_a_human,
            abort_add_time_takeback_and_resign_with_a_human,
            castling_posts_the_kings_move_and_chess960_takes_the_rook,
            a_correspondence_promotion_from_a_set_position,
            garbled_stream_lines_leave_the_game_playable,
            a_move_in_a_frame_not_read_is_fetched_again,
            leaving_the_board_still_sends_what_was_asked_on_it,
            closing_the_app_still_sends_a_resignation_on_its_way,
            a_move_sent_from_a_left_board_holds_the_next_there,
            a_takeback_sent_from_a_left_board_holds_moves_there,
            a_draw_declined_from_a_left_board_is_kept_where_it_is_reopened,
            answers_landing_with_no_board_open_are_kept_for_the_board_reopened,
            a_berserk_from_a_left_board_is_kept_where_it_is_reopened,
            a_lost_takeback_from_a_left_board_holds_moves_there,
            a_left_move_answered_before_the_snapshot_still_holds_the_next,
            a_playban_refuses_the_seek_and_keeps_the_sign_in,
            a_saved_sign_in_of_a_bot_account_is_refused,
            a_blitz_rematch_of_a_game_not_seen_paired_is_read_before_accepting,
            closing_after_leaving_still_sends_a_resignation_on_its_way,
            signing_out_still_sends_a_resignation_left_on_its_way,
            a_screen_reload_still_sends_a_resignation_on_its_way,
            challenges_to_a_friend_by_link_and_declined,
            a_pasted_token_signs_in_and_settings_survive_a_restart,
            a_first_sign_in_starts_from_the_accounts_lichess_preferences,
            a_reloaded_frontend_picks_the_game_up_again,
            slow_history_and_exports_can_be_cancelled,
            a_saved_sign_in_waits_out_lichess_being_down,
            the_opening_explorer_answers_refuses_and_waits,
            the_account_stream_reconnects_and_catches_up,
            home_ratings_and_the_challenge_list_refresh_on_request,
            a_reply_that_overtakes_our_slow_move,
            overlapping_home_refreshes_answer_the_newest,
            a_challenge_withdrawn_while_we_accept,
            a_reload_during_the_saved_sign_in_check,
            an_arena_game_berserks_claims_a_draw_and_is_left,
            a_qr_sign_in_from_the_phone,
            history_and_exports_recheck_filters_and_wait_out_limits,
            home_and_board_failures_read_plainly_and_wait_out_outages,
            a_set_position_review_is_proven_by_the_board,
            a_review_left_for_the_board_keeps_its_export_when_asked,
            invitations_outside_the_list_are_checked_before_accepting,
            an_invitation_lichess_no_longer_has_leaves_the_list,
            an_opponents_rematch_offer_is_listed_and_accepted,
            a_swiss_game_keeps_lichess_mandatory_rules,
            rated_takebacks_follow_the_account_preference,
            action_waits_reach_a_reloaded_screen,
            a_tablet_that_cannot_save_says_so,
            account_events_withdraw_invitations_finish_casually_and_wait_out_outages,
            the_emulator_signs_in_with_a_token_while_lichess_is_unreachable,
            a_move_with_a_revoked_token_signs_out,
            a_revoked_token_signs_out_from_any_request,
            game_creation_waits_out_maintenance_and_rate_limits,
            a_rate_limited_sign_in_is_waited_out_on_the_tablet,
            a_finish_heard_while_the_board_reconnects_is_carried_through,
            an_oversized_history_page_is_refused_plainly,
            switching_between_two_games_follows_the_open_one,
            a_home_with_several_games_shows_each_as_it_stands,
            a_removed_aborted_game_opens_as_aborted,
            a_boards_rules_are_read_from_the_game_stream,
            a_move_whose_answer_is_lost_holds_the_next,
            a_lost_move_is_released_by_the_next_stream_line,
            a_sign_out_during_a_slow_revocation_still_signs_out,
            a_revocation_failed_under_another_sign_in_is_told_at_its_sign_out,
            a_replaced_qr_token_is_revoked_but_not_a_pasted_one,
            closing_the_app_waits_for_a_sign_outs_revocation,
            closing_the_app_during_a_slow_qr_trade_revokes_its_token,
            a_clock_started_without_a_frame_runs_on_the_board,
            an_account_stream_wait_holds_only_that_account,
            a_limited_challenge_details_read_leaves_declining_open,
        ];
        signed_in.iter().for_each(|scenario| scenario());
        println!("appload_router: {} scenarios passed in {:?}", signed_out.len() + signed_in.len(), started.elapsed());
    }
    #[cfg(not(feature = "test-endpoint"))]
    println!(
        "appload_router: {} scenarios passed in {:?} (add --features test-endpoint for the signed-in games)",
        signed_out.len(), started.elapsed(),
    );
}

fn run_backend() {
    // A panic in any backend task fails the scenario: tokio would otherwise
    // drop the task and the router would carry on without its reply.
    let report = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        report(info);
        std::process::abort();
    }));
    let config = PathBuf::from(std::env::var_os("REMARKABLE_LICHESS_CONFIG_DIR").expect("config dir"));
    // Kept for a timed-out scenario to print, not shown on every run.
    let log = std::fs::File::create(config.join(BACKEND_LOG)).expect("backend log");
    log::set_logger(Box::leak(Box::new(FileLog(std::sync::Mutex::new(log))))).expect("one logger");
    log::set_max_level(log::LevelFilter::Info);
    // As main.rs reads it: the emulator signs in with a pasted token only.
    let qr_sign_in_available = !matches!(std::env::var("REMARKABLE_LICHESS_SIGN_IN").as_deref(), Ok("token"));
    let backend = LichessBackend::new(config.join("token")).with_qr_sign_in_available(qr_sign_in_available);
    let runtime = tokio::runtime::Builder::new_multi_thread().enable_all().build().unwrap();
    runtime.block_on(async move {
        let mut app = appload_client::AppLoad::new(backend).expect("connect to the test frontend");
        backend::backend_app::fit_replies_to_appload_socket();
        app.run().await.expect("AppLoad loop");
    });
}

const BACKEND_LOG: &str = "backend.log";

struct FileLog(std::sync::Mutex<std::fs::File>);

impl log::Log for FileLog {
    fn enabled(&self, _: &log::Metadata) -> bool {
        true
    }

    fn log(&self, record: &log::Record) {
        use std::io::Write;
        let _ = writeln!(self.0.lock().unwrap(), "{} {}: {}", record.level(), record.target(), record.args());
    }

    fn flush(&self) {}
}

/// The tablet's end of one backend process.
struct Frontend {
    name: String,
    socket: OwnedFd,
    child: Child,
    dir: TempDir,
}

struct TempDir(PathBuf);

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

impl Frontend {
    fn start(name: &str) -> Self {
        Self::start_with(name, |_| Vec::new())
    }

    /// Starts a backend after `prepare` fills its config directory; it returns extra environment.
    fn start_with(name: &str, prepare: impl FnOnce(&Path) -> Vec<(&'static str, String)>) -> Self {
        Self::start_program(name, &std::env::current_exe().unwrap(), prepare)
    }

    /// Like `start_with`, but runs `program`, such as the installed backend.
    fn start_program(name: &str, program: &Path, prepare: impl FnOnce(&Path) -> Vec<(&'static str, String)>) -> Self {
        let dir = std::env::temp_dir().join(format!("appload-router-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("s");
        let listener = seqpacket_listener(&path);
        let environment = prepare(&dir);
        let child = Command::new(program)
            .arg(&path)
            .env(CHILD_ENV, "1")
            .env("REMARKABLE_LICHESS_CONFIG_DIR", &dir)
            .envs(environment)
            .spawn()
            .expect("start the backend");
        let socket = accept_with_timeout(&listener, Duration::from_secs(20));
        Self { name: name.to_owned(), socket, child, dir: TempDir(dir) }
    }

    #[cfg(feature = "test-endpoint")]
    fn config_dir(&self) -> &Path {
        &self.dir.0
    }

    fn send_raw(&self, msg_type: u32, body: &str) {
        let mut header = [0u8; 8];
        header[..4].copy_from_slice(&msg_type.to_ne_bytes());
        header[4..].copy_from_slice(&(body.len() as u32).to_ne_bytes());
        send_record(&self.socket, &header);
        // AppLoad reads a body record after every header, even an empty one.
        send_record(&self.socket, body.as_bytes());
    }

    fn send(&self, message: Value) {
        if message["type"] == "SimulateSleep" && real_uptime::active() {
            real_uptime::sleep(Duration::from_millis(message["milliseconds"].as_u64().unwrap()));
            return;
        }
        self.send_raw(FRONTEND_TO_BACKEND, &message.to_string());
    }

    /// Replies until `done` is satisfied, or panics after the deadline.
    fn read_until(&mut self, what: &str, mut done: impl FnMut(&[Value]) -> bool) -> Vec<Value> {
        let deadline = Instant::now() + Duration::from_secs(15);
        let mut replies = Vec::new();
        while !done(&replies) {
            self.assert_alive(what);
            let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                panic!("{}: timed out waiting for {what}; replies so far: {replies:#?}\nbackend log:\n{}", self.name, self.backend_log());
            };
            let Some(header) = recv_record(&self.socket, remaining.min(Duration::from_millis(200))) else { continue };
            assert_eq!(header.len(), 8, "a reply starts with an 8-byte header");
            let msg_type = u32::from_ne_bytes(header[..4].try_into().unwrap());
            let length = u32::from_ne_bytes(header[4..].try_into().unwrap()) as usize;
            assert_eq!(msg_type, BACKEND_TO_FRONTEND, "replies use the backend-to-frontend type");
            let body = if length == 0 {
                Vec::new()
            } else {
                recv_record(&self.socket, Duration::from_secs(5)).expect("a reply body follows its header")
            };
            assert_eq!(body.len(), length, "the body matches its header length");
            let value: Value = serde_json::from_slice(&body).expect("every reply is JSON");
            assert!(value["type"].is_string(), "every reply names its type: {value}");
            replies.push(value);
        }
        replies
    }

    fn assert_alive(&mut self, what: &str) {
        if let Some(status) = self.child.try_wait().unwrap() {
            panic!("{}: the backend exited ({status}) while waiting for {what}\nbackend log:\n{}", self.name, self.backend_log());
        }
    }

    /// The backend's log and, when a mock Lichess is running, what it was asked.
    fn backend_log(&self) -> String {
        let log = std::fs::read_to_string(self.dir.0.join(BACKEND_LOG)).unwrap_or_default();
        #[cfg(feature = "test-endpoint")]
        let log = format!("{log}mock requests: {:#?}", mock_lichess::latest_requests());
        log
    }
}

impl Drop for Frontend {
    /// Closes the socket and waits for the backend to stop: whatever a scenario
    /// left running (a game stream, a seek, a sign-in), closing the tablet's end
    /// still ends the process cleanly.
    fn drop(&mut self) {
        unsafe { libc::shutdown(self.socket.as_raw_fd(), libc::SHUT_RDWR) };
        // As long as the backend stays for a QR trade and its revocation.
        let deadline = Instant::now() + Duration::from_secs(35);
        let status = loop {
            match self.child.try_wait() {
                Ok(Some(status)) => break Some(status),
                Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(20)),
                _ => break None,
            }
        };
        if status.is_none() {
            let _ = self.child.kill();
            let _ = self.child.wait();
        }
        if !std::thread::panicking() {
            assert!(status.is_some_and(|status| status.success()), "{}: the backend exits cleanly when the frontend closes: {status:?}\nbackend log:\n{}", self.name, self.backend_log());
        }
    }
}

fn has_type(replies: &[Value], kind: &str) -> bool {
    replies.iter().any(|reply| reply["type"] == kind)
}

fn answered(replies: &[Value], request_id: u64) -> bool {
    replies.iter().any(|reply| reply.to_string().contains(&format!("\"request_id\":{request_id}")))
}

fn signed_out_requests_are_answered_without_the_network() {
    // A saved token left blank is no sign-in at all.
    let mut frontend = Frontend::start_with("signed-out", |dir| {
        std::fs::write(dir.join("token"), " \n").unwrap();
        Vec::new()
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reload replies", |replies| {
        has_type(replies, "SettingsState") && has_type(replies, "AuthenticationRequired")
    });
    assert!(!has_type(&replies, "TokenVerified"), "no account is signed in: {replies:#?}");

    // Board commands with no game and no account are refused with their IDs.
    let requests = [
        json!({"type": "MakeMove", "from": "e2", "to": "e4", "request_id": 11}),
        json!({"type": "Resign", "request_id": 12}),
        json!({"type": "Abort", "request_id": 13}),
        json!({"type": "Berserk", "request_id": 14}),
        json!({"type": "AddTime", "seconds": 15, "request_id": 15}),
        json!({"type": "ClaimVictory", "request_id": 16}),
        json!({"type": "ClaimDraw", "request_id": 17}),
        json!({"type": "DrawAction", "accept": true, "request_id": 18}),
        json!({"type": "TakebackAction", "accept": true, "request_id": 19}),
        json!({"type": "RequestAnalysisPosition", "fen": "startpos", "request_id": 20}),
        json!({"type": "MakeAnalysisMove", "fen": "startpos", "from": "e2", "to": "e4", "request_id": 21}),
        json!({"type": "MakeAnalysisMove", "fen": "startpos", "from": "e2", "to": "e5", "request_id": 22}),
        json!({"type": "RequestAnalysisPosition", "fen": "not a position", "request_id": 23}),
    ];
    for request in &requests {
        // Board commands carry the board's game, as BoardScreen.qml sends them.
        let mut request = request.clone();
        if !request["type"].as_str().unwrap().contains("Analysis") {
            request["expected_game_id"] = json!("abcd1234");
        }
        frontend.send(request);
    }
    let ids: Vec<u64> = requests.iter().map(|request| request["request_id"].as_u64().unwrap()).collect();
    let replies = frontend.read_until("an answer to every request", |replies| ids.iter().all(|&id| answered(replies, id)));
    let by_id = |id: u64| replies.iter().find(|reply| answered(std::slice::from_ref(reply), id)).unwrap();
    assert_eq!(by_id(11)["type"], "MoveRejected");
    assert_eq!(by_id(11)["reason"], "Not connected to Lichess");
    for id in 12..=19 {
        let reply = by_id(id);
        assert_eq!(reply["type"], "GameActionFailed", "{reply}");
        assert_eq!(reply["game_id"], "abcd1234", "{reply}");
        assert_eq!(reply["message"], "Not connected to Lichess", "{reply}");
    }
    assert_eq!(by_id(20)["type"], "AnalysisPosition");
    assert_eq!(by_id(21)["san"], "e4");
    assert_eq!(by_id(22)["type"], "AnalysisFailed", "an illegal analysis move is refused");
    assert_eq!(by_id(22)["message"], "That move can't be played here.", "without the parser's words");
    assert_eq!(by_id(23)["type"], "AnalysisFailed", "an unreadable position is refused");
    assert_eq!(by_id(23)["message"], "This position can't be explored.", "without the parser's words");
    for reply in &replies {
        let text = reply.to_string();
        assert!(!text.contains("http://") && !text.contains("https://"), "no request URLs on screen: {text}");
    }

    // Reads that need an account say so, each to its own request.
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 24}));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "abcd1234", "request_id": 25}));
    frontend.send(json!({"type": "RequestCloudEvaluation", "fen": "startpos", "request_id": 26, "review_id": 1}));
    let replies = frontend.read_until("the account reads", |replies| (24..=26).all(|id| answered(replies, id)));
    let by_id = |id: u64| replies.iter().find(|reply| answered(std::slice::from_ref(reply), id)).unwrap();
    for (id, kind) in [(24, "GameHistoryFailed"), (25, "GameMovesFailed"), (26, "CloudEvaluationFailed")] {
        let reply = by_id(id);
        assert_eq!((&reply["type"], &reply["message"]), (&json!(kind), &json!("Not signed in to Lichess")), "{reply}");
    }
    assert!(!has_type(&replies, "TokenInvalid"), "a scoped read is not a sign-out: {replies:#?}");

    // So do requests that would start a game or export one.
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "request_id": 27}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "c1", "request_id": 28}));
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "abcd1234", "request_id": 29}));
    let replies = frontend.read_until("the account actions", |replies| (27..=29).all(|id| answered(replies, id)));
    let by_id = |id: u64| replies.iter().find(|reply| answered(std::slice::from_ref(reply), id)).unwrap();
    for (id, kind, message) in [
        (27, "SeekFailed", "Sign in to Lichess to find an opponent."),
        (28, "ChallengeActionFailed", "Sign in to Lichess to respond to challenges."),
        (29, "PgnExportFailed", "Not signed in to Lichess"),
    ] {
        let reply = by_id(id);
        assert_eq!(reply["type"], kind, "{reply}");
        assert!(reply.as_object().unwrap().values().any(|value| value == message), "{reply}");
    }

    // Requests that need no answer leave the backend running.
    frontend.send(json!({"type": "LeaveGame", "game_id": "abcd1234"}));
    frontend.send(json!({"type": "CancelLogin", "request_id": 30}));
    frontend.send(json!({"type": "RequestSettings"}));
    frontend.read_until("settings after unanswered requests", |replies| has_type(replies, "SettingsState"));
    frontend.send(json!({"type": "RequestAppInfo"}));
    let replies = frontend.read_until("the app version", |replies| has_type(replies, "AppInfo"));
    let info = replies.iter().find(|reply| reply["type"] == "AppInfo").unwrap();
    assert_eq!(info["version"], env!("CARGO_PKG_VERSION"), "the About screen shows the built version: {info}");
}

fn malformed_and_unknown_messages_get_an_error_and_the_backend_keeps_running() {
    let mut frontend = Frontend::start("malformed");
    let huge = format!("{{\"type\":\"MakeMove\",\"from\":\"{}\"}}", "x".repeat(150 * 1024));
    for body in ["", "not json", "{}", "[1,2,3]", r#"{"type":"NoSuchMessage"}"#, r#"{"type":"MakeMove"}"#,
                 r#"{"type":"AddTime","seconds":-5}"#, "{\"type\":\"Resign\"", huge.as_str()] {
        frontend.send_raw(FRONTEND_TO_BACKEND, body);
        let replies = frontend.read_until("an error for malformed input", |replies| has_type(replies, "ErrorMsg"));
        assert_eq!(replies.len(), 1, "one error per malformed message: {replies:#?}");
    }
    // Invalid UTF-8 is read lossily, then refused as malformed JSON.
    frontend.send_raw(FRONTEND_TO_BACKEND, "{\"type\":\"\u{fffd}\"}");
    frontend.read_until("an error for an unknown type", |replies| has_type(replies, "ErrorMsg"));
    frontend.send(json!({"type": "RequestAnalysisPosition", "fen": "startpos", "request_id": 1}));
    frontend.read_until("a normal answer afterwards", |replies| answered(replies, 1));
}

fn settings_survive_a_frontend_reload() {
    let mut frontend = Frontend::start("settings");
    frontend.send(json!({"type": "RequestSettings"}));
    let replies = frontend.read_until("the initial settings", |replies| has_type(replies, "SettingsState"));
    // SettingsState lists the settings beside its type, not nested.
    let settings_of = |replies: &[Value]| {
        let mut settings = replies.iter().rev().find(|reply| reply["type"] == "SettingsState").unwrap().clone();
        let object = settings.as_object_mut().unwrap();
        object.remove("type");
        object.remove("request_id");
        settings
    };
    let mut settings = settings_of(&replies);
    let original = settings.clone();
    let flipped = !settings["dark_mode"].as_bool().expect("settings carry dark_mode");
    settings["dark_mode"] = json!(flipped);
    let mut save = settings.as_object().unwrap().clone();
    save.insert("type".into(), json!("SaveSettings"));
    save.insert("request_id".into(), json!(7));
    frontend.send(Value::Object(save));
    let replies = frontend.read_until("the save confirmation", |replies| answered(replies, 7));
    assert!(!has_type(&replies, "ErrorMsg"), "saving the settings the backend sent works: {replies:#?}");

    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("settings after a reload", |replies| has_type(replies, "SettingsState"));
    let reloaded = settings_of(&replies);
    assert_eq!(reloaded["dark_mode"], json!(flipped), "the saved choice survives a reload");
    assert_eq!(reloaded, settings, "every saved setting survives a reload");
    assert_ne!(reloaded, original);
}

/// The installed backend, not this test's copy of its start-up: it makes its
/// settings folder, starts signed out, offers the emulator only a pasted
/// token, removes a copy of a token a crash left mid-save, and exits cleanly
/// when the frontend closes. Without an AppLoad
/// socket to reach it fails with a non-zero status instead of hanging.
fn the_installed_backend_starts_and_stops() {
    let program = Path::new(env!("CARGO_BIN_EXE_backend"));
    let mut config = None;
    let mut frontend = Frontend::start_program("installed", program, |dir| {
        let nested = dir.join("not").join("yet").join("there");
        config = Some(nested.clone());
        vec![("REMARKABLE_LICHESS_CONFIG_DIR", nested.display().to_string())]
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the signed-out start", |replies| has_type(replies, "AuthenticationRequired"));
    assert!(config.unwrap().is_dir(), "the backend makes its settings folder");
    drop(frontend);

    #[cfg(feature = "test-endpoint")]
    {
        let closed = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
        let base = std::env::temp_dir().join(format!("appload-router-claim-{}", std::process::id()));
        let config = base.join("config");
        std::fs::create_dir_all(&config).unwrap();
        let stray = config.join(".remarkable-lichess-0123456789abcdef0123456789abcdef.tmp");
        let start = |name: &str| {
            let config = config.display().to_string();
            let mut frontend = Frontend::start_program(name, program, |_| vec![
                ("REMARKABLE_LICHESS_CONFIG_DIR", config),
                ("REMARKABLE_LICHESS_TEST_BASE_URL", format!("http://{closed}")),
                ("REMARKABLE_LICHESS_SIGN_IN", "token".to_owned()),
            ]);
            frontend.send_raw(NEW_COORDINATOR, "");
            let replies = frontend.read_until("the token-only start", |replies| has_type(replies, "SignInOptions"));
            let options = replies.iter().find(|reply| reply["type"] == "SignInOptions").unwrap();
            assert_eq!(options["qr_available"], false, "{options}");
            frontend
        };
        // Another backend still alive (one waiting to close, say) holds the
        // folder: what may be its save in flight is left.
        let other = start("installed-first");
        std::fs::write(&stray, "lip_mid_save").unwrap();
        drop(start("installed-beside-another"));
        assert!(stray.exists(), "another backend's file is left");
        // With it gone, the file is what a crash left mid-save: a copy of a
        // token beside the settings.
        drop(other);
        drop(start("installed-token-only"));
        assert!(!stray.exists(), "the start-up removes what a crash left");
        let _ = std::fs::remove_dir_all(&base);
    }

    let dir = std::env::temp_dir().join(format!("appload-router-unreachable-{}", std::process::id()));
    let mut child = Command::new(program)
        .arg(dir.join("no-socket"))
        .env("REMARKABLE_LICHESS_CONFIG_DIR", &dir)
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .expect("start the installed backend");
    let deadline = Instant::now() + Duration::from_secs(10);
    let status = loop {
        if let Some(status) = child.try_wait().unwrap() {
            break status;
        }
        assert!(Instant::now() < deadline, "the backend hung without a socket");
        std::thread::sleep(Duration::from_millis(20));
    };
    let _ = std::fs::remove_dir_all(&dir);
    assert_eq!(status.code(), Some(1), "{status:?}");
}

fn a_closed_frontend_stops_the_backend_cleanly() {
    let mut frontend = Frontend::start("close");
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the reload replies", |replies| has_type(replies, "AuthenticationRequired"));
    // Closing the socket ends AppLoad's loop and sends the terminate message.
    let raw = frontend.socket.as_raw_fd();
    unsafe { libc::shutdown(raw, libc::SHUT_RDWR) };
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        if let Some(status) = frontend.child.try_wait().unwrap() {
            assert!(status.success(), "the backend exits cleanly when the frontend closes: {status}");
            break;
        }
        assert!(Instant::now() < deadline, "the backend kept running after the frontend closed");
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[cfg(feature = "test-endpoint")]
const GAME: &str = "/api/board/game/stream/g1";

/// Signs in with a saved token against a mock Lichess, opens Home, and resumes
/// game g1 (white, against `black`) from a snapshot after `moves`.
#[cfg(feature = "test-endpoint")]
fn signed_in_board(name: &str, moves: &[&str], black: Value) -> (mock_lichess::MockLichess, Frontend, BoardModel) {
    let (lichess, mut frontend) = signed_in(name);
    let board = resume(&lichess, &mut frontend, moves, black);
    (lichess, frontend, board)
}

/// Signs in with a saved token against a mock Lichess and opens Home.
#[cfg(feature = "test-endpoint")]
fn signed_in(name: &str) -> (mock_lichess::MockLichess, Frontend) {
    signed_in_with(name, |_| {})
}

/// As [`signed_in`], with `prepare` run on the mock before the backend starts.
#[cfg(feature = "test-endpoint")]
fn signed_in_with(name: &str, prepare: impl FnOnce(&mock_lichess::MockLichess)) -> (mock_lichess::MockLichess, Frontend) {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play,challenge:read"}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": [{
        "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "perf": "rapid", "speed": "rapid", "rated": false,
        "secondsLeft": 600, "source": "friend", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }]}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.route("GET /api/users/status", 200, json!([]));
    // Lichess's default takeback preference: always (Pref.Takeback.ALWAYS).
    lichess.route("GET /api/account/preferences", 200, json!({"prefs": {"takeback": 3, "moretime": 2}, "language": "en-GB"}));
    lichess.stream("/api/stream/event");
    lichess.stream(GAME);
    prepare(&lichess);

    let url = lichess.url();
    let mut frontend = Frontend::start_with(name, |dir| {
        std::fs::write(dir.join("token"), "saved-token").unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
    let verified = replies.iter().find(|reply| reply["type"] == "TokenVerified").unwrap();
    assert_eq!(verified["username"], "Me");
    assert!(!has_type(&replies, "AuthenticationRequired"), "the saved token signs in: {replies:#?}");
    frontend.send(json!({"type": "RequestHome", "request_id": 1}));
    let replies = frontend.read_until("Home", |replies| has_type(replies, "HomeState"));
    let home = replies.iter().find(|reply| reply["type"] == "HomeState").unwrap();
    assert!(home.to_string().contains(r#""game_id":"g1""#), "Home lists the game: {home}");
    assert!(home.get("more_on_lichess").is_none() && home.get("unlisted_my_turn").is_none(), "{home}");
    (lichess, frontend)
}

/// Opens game g1 (white, against `black`) from a snapshot after `moves`.
#[cfg(feature = "test-endpoint")]
fn resume(lichess: &mock_lichess::MockLichess, frontend: &mut Frontend, moves: &[&str], black: Value) -> BoardModel {
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, game_full(moves, black));
    let mut board = BoardModel::default();
    board.read(frontend, "the resumed board", moves.len());
    assert_eq!(board.last["your_color"], "white");
    board
}

#[cfg(feature = "test-endpoint")]
fn human() -> Value {
    json!({"id": "opp", "name": "Opp", "rating": 1500})
}

#[cfg(feature = "test-endpoint")]
fn game_full(moves: &[&str], black: Value) -> Value {
    json!({
        "type": "gameFull", "id": "g1", "rated": false, "variant": {"key": "standard", "name": "Standard"},
        "speed": "rapid", "perf": {"name": "Rapid"}, "createdAt": 1_700_000_000_000u64,
        "clock": {"initial": 600_000, "increment": 0},
        "white": {"id": "me", "name": "Me", "rating": 1500}, "black": black,
        "initialFen": "startpos", "state": game_state(moves, "started", None),
    })
}

#[cfg(feature = "test-endpoint")]
fn a_signed_in_game_is_played_to_the_end() {
    let (lichess, mut frontend, mut board) = signed_in_board("signed-in", &[], human());
    assert_eq!(board.last["legal_moves"].as_array().unwrap().len(), 20);
    for uci in ["f2f3", "g2g4"] {
        lichess.route(&format!("POST /api/board/game/g1/move/{uci}"), 200, json!({"ok": true}));
    }

    // A move the board should not have sent is refused on the tablet.
    let refused = |frontend: &mut Frontend, board: &BoardModel, request_id: u64, from: &str, to: &str| {
        frontend.send(json!({
            "type": "MakeMove", "from": from, "to": to, "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
        let is_refusal = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the refused move", |replies| replies.iter().any(is_refusal));
        replies.into_iter().find(is_refusal).unwrap()["reason"].clone()
    };
    assert_eq!(refused(&mut frontend, &board, 30, "e2", "e5"), "That move is not legal.");

    // Each of our moves is posted once, then Lichess echoes it and the opponent answers.
    let line = ["f2f3", "e7e5", "g2g4", "d8h4"];
    for (turn, pair) in line.chunks(2).enumerate() {
        let ours = pair[0];
        let request_id = 40 + turn as u64;
        let route = format!("POST /api/board/game/g1/move/{ours}");
        if turn == 0 {
            lichess.hold(&route);
        }
        frontend.send(json!({
            "type": "MakeMove", "from": &ours[..2], "to": &ours[2..], "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
        if turn == 0 {
            // A second move while Lichess has the first is refused, not queued.
            lichess.wait_for_request(&route);
            assert_eq!(refused(&mut frontend, &board, 31, "g2", "g4"), "A move is already being submitted.");
            lichess.release(&route);
        }
        let replies = frontend.read_until("the move to be submitted", |replies| has_type(replies, "MoveSubmitted"));
        assert!(!replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == request_id), "{replies:#?}");
        lichess.wait_for_request(&route);
        let played = &line[..turn * 2 + 1];
        lichess.push(GAME, game_state(played, "started", None));
        board.read(&mut frontend, "our move's echo", played.len());
        if turn == 0 {
            assert_eq!(refused(&mut frontend, &board, 32, "g2", "g4"), "It is not your turn.");
        }
        let played = &line[..turn * 2 + 2];
        let (status, winner) = if played.len() == line.len() { ("mate", Some("black")) } else { ("started", None) };
        lichess.push(GAME, game_state(played, status, winner));
        board.read(&mut frontend, "the opponent's reply", played.len());
        if turn == 0 {
            // A board that missed an update asks for the whole of it again.
            frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
            let replies = frontend.read_until("the snapshot", |replies| has_type(replies, "BoardState"));
            let snapshot = replies.iter().find(|reply| reply["type"] == "BoardState").unwrap();
            assert_eq!(snapshot["move_history"], json!(["f3", "e5"]), "the whole history, not an append: {snapshot}");
            assert_eq!(snapshot["position_id"].as_u64(), Some(board.position_id), "the same position: {snapshot}");
            frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g9"}));
            // A frame with only new clocks keeps the position, so a queued premove survives.
            let mut clocks = game_state(played, "started", None);
            clocks["wtime"] = json!(580_000);
            lichess.push(GAME, clocks);
            let replies = frontend.read_until("the clock-only frame", |replies| {
                replies.iter().any(|reply| reply["type"] == "BoardState" && reply["white_time_ms"] == 580_000)
            });
            for reply in replies.iter().filter(|reply| reply["type"] == "BoardState") {
                assert_eq!(reply["position_id"].as_u64(), Some(board.position_id), "the same position: {reply}");
                assert!(reply.get("appended_move").is_none(), "{reply}");
            }
        }
    }
    assert_eq!(board.sans, ["f3", "e5", "g4", "Qh4#"]);
    assert!(!board.others.iter().any(|reply| reply["game_id"] == "g9"), "nothing for a game not open: {:#?}", board.others);
    assert_eq!(board.last["last_move"], json!(["d8", "h4"]), "{}", board.last);
    assert_eq!(board.last["legal_moves"].as_array().unwrap().len(), 0, "a mated side has no moves");
    assert!(board.last["outcome"].is_object(), "the board shows the result: {}", board.last);

    // Lichess ends the stream and announces the finish on the account stream.
    lichess.close(GAME);
    lichess.push("/api/stream/event", json!({"type": "gameFinish", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "status": {"id": 30, "name": "mate"}, "winner": "black",
        "rated": false, "source": "friend", "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }}));
    let settle = Instant::now() + Duration::from_millis(500);
    let after = frontend.read_until("the finish event to settle", |_| Instant::now() >= settle);
    let finishes: Vec<&Value> = board.others.iter().chain(&after).filter(|reply| reply["type"] == "GameFinished").collect();
    assert_eq!(finishes.len(), 1, "the board and the account stream report one finish: {finishes:#?}");
    assert_eq!(finishes[0]["game_id"], "g1");
    assert_eq!(finishes[0]["rated"], false);

    let moves: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(moves, ["POST /api/board/game/g1/move/f2f3", "POST /api/board/game/g1/move/g2g4"], "each move posted once");
    assert!(!board.urls_shown, "no request URLs on screen");

    // The finished board is still there to ask for, with its result.
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
    let replies = frontend.read_until("the final snapshot", |replies| has_type(replies, "BoardState"));
    let last = replies.iter().find(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(last["move_history"], json!(["f3", "e5", "g4", "Qh4#"]), "{last}");
    assert!(last["outcome"].is_object(), "{last}");
    // Its Rematch challenges the same opponent on the same clock, sides swapped.
    let rematch = &last["rematch"];
    assert_eq!(rematch, &json!({"username": "Opp", "minutes": 10, "increment": 0, "rated": false, "color": "black"}), "{last}");
    lichess.stream("POST /api/challenge/Opp");
    let mut challenge = rematch.clone();
    challenge["type"] = json!("CreateChallenge");
    challenge["request_id"] = json!(45);
    frontend.send(challenge);
    lichess.push("POST /api/challenge/Opp", json!({"id": "re1", "url": "https://lichess.org/re1", "status": "created"}));
    let replies = frontend.read_until("the rematch challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["request_id"] == 45)
    });
    let created = replies.iter().find(|reply| reply["type"] == "ChallengeCreated").unwrap();
    assert_eq!(created["game_id"], "re1", "{created}");
    drop((frontend, lichess));
}

/// The tablet sleeps on an open board past the stream's idle time: lila
/// dropped the stream meanwhile, though no close reached the tablet. At the
/// wake the stream is opened again at once, rather than trusted for another
/// idle wait, even after a departure notice lapsed at a brief wake between
/// (which must not restart the idle wait); the board then shows what the
/// opponent played meanwhile. The sleeps are staged (SimulateSleep): the
/// boot clock moves ahead of the monotonic one, as in a suspend.
#[cfg(feature = "test-endpoint")]
fn a_board_slept_on_is_reopened_at_the_wake() {
    let (lichess, mut frontend, mut board) = signed_in_board("slept", &["e2e4"], human());
    // The opponent, to move, has left: lila refreshes the notice every 5 s.
    lichess.push(GAME, json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 20}));
    frontend.read_until("the departure", |replies| {
        replies.iter().any(|reply| reply["type"] == "OpponentGone" && reply["gone"] == true)
    });
    let opens = || count_opens(&lichess);
    assert_eq!(opens(), 1, "{:#?}", lichess.requests());
    // A first sleep, short of the idle time, outlasts the departure: it
    // lapses at the brief wake, and the stream is kept.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 25_000}));
    frontend.read_until("the lapsed departure", |replies| {
        replies.iter().any(|reply| reply["type"] == "OpponentGone" && reply["gone"] == false)
    });
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(opens(), 1, "{:#?}", lichess.requests());
    // Asleep again: the idle time since the last line has now gone by.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 15_000}));
    let woke = Instant::now();
    let deadline = woke + Duration::from_secs(10);
    while opens() < 2 {
        assert!(Instant::now() < deadline, "the stream slept on was kept: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(woke.elapsed() < Duration::from_secs(3), "reopened {:?} after the wake", woke.elapsed());
    let moves = ["e2e4", "e7e5"];
    lichess.push(GAME, game_full(&moves, human()));
    board.read(&mut frontend, "the board after the wake", moves.len());
    assert_eq!(board.sans, ["e4", "e5"]);
    assert_eq!(board.last["game_stream_connected"], true, "{}", board.last);
    // A short sleep keeps the stream, and the clock running on our turn
    // counts it: the board shows the time gone by asleep as spent.
    let before = board.last["white_time_ms"].as_u64().unwrap();
    assert_eq!(board.last["main_clock_paused"], false, "{}", board.last);
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 10_000}));
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
    let snapshot = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "g1";
    let replies = frontend.read_until("the board after a short sleep", |replies| replies.iter().any(snapshot));
    let after = replies.into_iter().rfind(snapshot).unwrap();
    let spent = before - after["white_time_ms"].as_u64().unwrap();
    assert!((10_000..12_000).contains(&spent), "{spent} ms spent in a 10 s sleep: {after}");
    assert_eq!(opens(), 2, "{:#?}", lichess.requests());
}

/// As the account stream above, the board's: a sleep before Lichess answered
/// counts toward the 30 seconds the board waits for its first line.
#[cfg(feature = "test-endpoint")]
fn a_board_slept_on_before_its_answer_is_reopened() {
    let (lichess, mut frontend) = signed_in_with("board-slept-before-answer", |lichess| lichess.hold_stream(GAME));
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(10);
    while count_opens(&lichess) < 1 {
        assert!(Instant::now() < deadline, "the board was not asked for: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    // Shorter than the wait for a stream's headers, so the request stands.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 15_000}));
    frontend.send(json!({"type": "RequestHome", "request_id": 2}));
    frontend.read_until("Home after the first sleep", |replies| has_type(replies, "HomeState"));
    lichess.release(&format!("GET {GAME}"));
    let deadline = Instant::now() + Duration::from_secs(10);
    while !lichess.stream_open(GAME) {
        assert!(Instant::now() < deadline, "the board was not answered: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(count_opens(&lichess), 1, "{:#?}", lichess.requests());
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 16_000}));
    let woke = Instant::now();
    let deadline = woke + Duration::from_secs(5);
    while count_opens(&lichess) < 2 {
        assert!(Instant::now() < deadline, "the board slept on since its request was kept: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(woke.elapsed() < Duration::from_secs(3), "reopened {:?} after the wake", woke.elapsed());
}

/// A board frame read after a short sleep was sent before it, or again
/// after it: its clocks are not taken as of the wake. The stream is opened
/// again and the snapshot sets the board.
#[cfg(feature = "test-endpoint")]
fn a_board_frame_read_after_a_sleep_is_not_taken_as_fresh() {
    let (lichess, mut frontend, mut board) = signed_in_board("frame-after-sleep", &["e2e4"], human());
    assert_eq!(count_opens(&lichess), 1, "{:#?}", lichess.requests());
    // Short of the idle time: only the frame after it reopens the stream.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 10_000}));
    frontend.send(json!({"type": "RequestHome", "request_id": 2}));
    frontend.read_until("Home after the sleep", |replies| has_type(replies, "HomeState"));
    let moves = ["e2e4", "e7e5"];
    lichess.push(GAME, game_state(&moves, "started", None));
    let deadline = Instant::now() + Duration::from_secs(10);
    while count_opens(&lichess) < 2 {
        assert!(Instant::now() < deadline, "the frame after the sleep was taken: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let mut full = game_full(&moves, human());
    full["state"]["wtime"] = json!(500_000);
    lichess.push(GAME, full);
    board.read(&mut frontend, "the board from the new snapshot", moves.len());
    assert_eq!(board.sans, ["e4", "e5"]);
    let white = board.last["white_time_ms"].as_u64().unwrap();
    assert!(white <= 500_000, "the snapshot's clock, not the frame's: {}", board.last);
}

#[cfg(feature = "test-endpoint")]
fn count_opens(lichess: &mock_lichess::MockLichess) -> usize {
    lichess.requests().iter().filter(|request| **request == format!("GET {GAME}")).count()
}

/// The tablet sleeps on Home past the account stream's idle time; a friend
/// challenged and a game started meanwhile. At the wake the stream is opened
/// again at once, the game it repeats is announced, and the challenges and
/// the account's preferences are read again.
#[cfg(feature = "test-endpoint")]
fn an_account_slept_on_catches_up_at_the_wake() {
    const EVENTS: &str = "/api/stream/event";
    const PREFERENCES: &str = "GET /api/account/preferences";
    let (lichess, mut frontend) = signed_in("slept-account");
    // Either may come first.
    lichess.wait_for_request(PREFERENCES);
    lichess.wait_for_request(&format!("GET {EVENTS}"));
    let count = |what: &str| lichess.requests().iter().filter(|request| *request == what).count();
    assert_eq!(count(&format!("GET {EVENTS}")), 1, "{:#?}", lichess.requests());
    let challenge = json!({
        "id": "c9", "url": "https://lichess.org/c9", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "correspondence",
        "timeControl": {"type": "correspondence", "daysPerTurn": 3}, "color": "random", "finalColor": "black",
        "perf": {"name": "Correspondence"}, "direction": "in",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge], "out": []}));
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 40_000}));
    let woke = Instant::now();
    let deadline = woke + Duration::from_secs(10);
    while count(&format!("GET {EVENTS}")) < 2 {
        assert!(Instant::now() < deadline, "the account stream slept on was kept: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(woke.elapsed() < Duration::from_secs(3), "reopened {:?} after the wake", woke.elapsed());
    lichess.push(EVENTS, json!({"type": "gameStart", "game": {
        "id": "g2", "gameId": "g2", "fullId": "g2abcd", "color": "black", "fen": "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "e2e4", "source": "friend", "speed": "correspondence", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 259_200,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let listed = |reply: &Value| reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "c9";
    let started = |reply: &Value| reply["type"] == "GameStarted" && reply["game_id"] == "g2";
    frontend.read_until("the caught-up account", |replies| {
        has_type(replies, "AccountEventsResumed") && replies.iter().any(started) && replies.iter().any(listed)
    });
    let deadline = Instant::now() + Duration::from_secs(5);
    while count(PREFERENCES) < 2 {
        assert!(Instant::now() < deadline, "the preferences were not read again: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// The tablet sleeps while Lichess has yet to answer the account stream's
/// request, and again soon after the answer. The stream's idle time counts
/// from the request, so the two sleeps together lapse it, though neither
/// alone would, and the stream is opened again at the second wake.
#[cfg(feature = "test-endpoint")]
fn an_account_stream_slept_on_before_its_answer_is_reopened() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in_with("slept-before-answer", |lichess| lichess.hold_stream(EVENTS));
    let opens = || lichess.requests().iter().filter(|request| **request == format!("GET {EVENTS}")).count();
    let deadline = Instant::now() + Duration::from_secs(10);
    while opens() < 1 {
        assert!(Instant::now() < deadline, "the account stream was not asked for: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    // Shorter than the wait for a stream's headers, so the request stands.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 15_000}));
    frontend.send(json!({"type": "RequestHome", "request_id": 2}));
    frontend.read_until("Home after the first sleep", |replies| has_type(replies, "HomeState"));
    lichess.release(&format!("GET {EVENTS}"));
    let deadline = Instant::now() + Duration::from_secs(10);
    while !lichess.stream_open(EVENTS) {
        assert!(Instant::now() < deadline, "the account stream was not answered: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(opens(), 1, "{:#?}", lichess.requests());
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 16_000}));
    let woke = Instant::now();
    let deadline = woke + Duration::from_secs(5);
    while opens() < 2 {
        assert!(Instant::now() < deadline, "the stream slept on since its request was kept: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(woke.elapsed() < Duration::from_secs(3), "reopened {:?} after the wake", woke.elapsed());
}

/// Lichess is out of reach long enough for the account stream's reconnect
/// delay to grow, then the tablet sleeps in that wait. The try at the wake
/// fails, as the Wi-Fi is not back yet; the next comes a second later, not
/// after the grown delay, so events are back moments after the Wi-Fi is.
#[cfg(feature = "test-endpoint")]
fn a_sleep_while_reconnecting_starts_the_backoff_over() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, frontend) = signed_in("slept-backoff");
    let opened = || lichess.requests().iter().filter(|request| **request == format!("GET {EVENTS}")).count();
    let wait_for = |count: usize, within: Duration| {
        let deadline = Instant::now() + within;
        while opened() < count {
            assert!(Instant::now() < deadline, "try {count} of the event stream did not come: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    wait_for(1, Duration::from_secs(5));
    // The stream ends, then each try is refused at once, after waits of 1,
    // 2 and 4 s: the wait after the fourth is 8 s.
    lichess.end_stream(EVENTS, 500, json!({"error": "Internal error"}));
    wait_for(4, Duration::from_secs(20));
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 60_000}));
    wait_for(5, Duration::from_secs(3));
    lichess.stream(EVENTS);
    let back = Instant::now();
    wait_for(6, Duration::from_secs(5));
    assert!(back.elapsed() < Duration::from_millis(2_500), "the backoff went on after the sleep: {:?}", back.elapsed());
    drop((frontend, lichess));
}

/// The tablet sleeps with a real-time seek open: lila dropped the seek's
/// connection meanwhile, though a pool may still pair it until lila notices.
/// At the wake the seek ends and is withdrawn at once.
#[cfg(feature = "test-endpoint")]
fn a_seek_slept_on_is_withdrawn_at_the_wake() {
    const SEEK: &str = "POST /api/board/seek";
    const CANCEL_SEEK: &str = "DELETE /api/board/seek";
    let (lichess, mut frontend) = signed_in("slept-seek");
    lichess.stream(SEEK);
    lichess.route(CANCEL_SEEK, 204, json!({}));
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 140}));
    frontend.read_until("the open seek", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 140)
    });
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 45_000}));
    let woke = Instant::now();
    frontend.read_until("the seek ended at the wake", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekEnded" && reply["request_id"] == 140)
    });
    lichess.wait_for_request(CANCEL_SEEK);
    assert!(woke.elapsed() < Duration::from_secs(3), "withdrawn {:?} after the wake", woke.elapsed());
    drop((frontend, lichess));
}

/// A seek's connection drops mid-stream. lila may not see the hang-up for
/// 10 s, while a pool can still pair the seek, so it is withdrawn, as a
/// seek the player left is. A seek Lichess itself closes is not.
#[cfg(feature = "test-endpoint")]
fn a_seek_whose_connection_drops_is_withdrawn() {
    const SEEK: &str = "POST /api/board/seek";
    const CANCEL_SEEK: &str = "DELETE /api/board/seek";
    let (lichess, mut frontend) = signed_in("dropped-seek");
    lichess.stream(SEEK);
    lichess.route(CANCEL_SEEK, 204, json!({}));
    let seek = |frontend: &mut Frontend, request_id: u32| {
        frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": request_id}));
        frontend.read_until("the open seek", |replies| {
            replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == request_id)
        });
    };
    let ended = |frontend: &mut Frontend, request_id: u32| {
        frontend.read_until("the seek ended", |replies| {
            replies.iter().any(|reply| reply["type"] == "SeekEnded" && reply["request_id"] == request_id)
        });
    };
    seek(&mut frontend, 150);
    lichess.close(SEEK);
    ended(&mut frontend, 150);
    std::thread::sleep(Duration::from_millis(300));
    assert!(!lichess.requests().iter().any(|request| request == CANCEL_SEEK), "{:#?}", lichess.requests());
    seek(&mut frontend, 151);
    lichess.cut(SEEK);
    ended(&mut frontend, 151);
    lichess.wait_for_request(CANCEL_SEEK);
    drop((frontend, lichess));
}

/// A Rematch of a 1.5-minute game (or a New game with such a start) sends
/// the start in seconds: a challenge takes it as clock.limit, a seek as a
/// fraction of a minute (lila ApiConfig.clockLimitSeconds,
/// HookConfig.validateTime). A start Lichess does not offer is refused on
/// the tablet.
#[cfg(feature = "test-endpoint")]
fn a_start_in_seconds_reaches_lichess_in_its_own_units() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SEEK: &str = "POST /api/board/seek";
    let (lichess, mut frontend) = signed_in("start-in-seconds");
    lichess.stream(FRIEND);
    lichess.stream(SEEK);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 0, "limit_seconds": 90, "increment": 3,
        "rated": true, "color": "white", "request_id": 9310,
    }));
    lichess.push(FRIEND, json!({"id": "ss000001", "url": "https://lichess.org/ss000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["request_id"] == 9310)
    });
    let body = lichess.body_of(FRIEND).unwrap_or_default();
    assert!(body.contains("clock.limit=90&clock.increment=3"), "{body}");
    frontend.send(json!({"type": "CancelMatch", "request_id": 9310}));
    frontend.send(json!({
        "type": "CreateSeek", "limit_seconds": 90, "increment": 10, "rated": false, "color": "random", "request_id": 9311,
    }));
    frontend.read_until("the open seek", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 9311)
    });
    let body = lichess.body_of(SEEK).unwrap_or_default();
    assert!(body.contains("time=1.5&increment=10"), "{body}");
    frontend.send(json!({"type": "CancelMatch", "request_id": 9311}));
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "limit_seconds": 20, "increment": 5,
        "rated": false, "color": "white", "request_id": 9312,
    }));
    let refused = |reply: &Value| reply["type"] == "ChallengeCreateFailed" && reply["request_id"] == 9312;
    let replies = frontend.read_until("the refused start", |replies| replies.iter().any(refused));
    assert_eq!(replies.into_iter().find(refused).unwrap()["message"], "Choose 15, 30, 45 or 90 seconds, or whole minutes.");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with(FRIEND)).count(), 1,
        "{:#?}", lichess.requests());
    // A finished 1.5+3 game's Rematch carries the start in seconds, and the
    // challenge sent from those terms goes as clock.limit=90.
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let mut full = game_full(&["e2e4", "e7e5"], human());
    full["clock"] = json!({"initial": 90_000, "increment": 3_000});
    full["state"] = game_state(&["e2e4", "e7e5"], "resign", Some("white"));
    lichess.push(GAME, full);
    let over = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "g1" && reply["outcome"].is_object();
    let replies = frontend.read_until("the finished 1.5+3 board", |replies| replies.iter().any(over));
    let rematch = replies.into_iter().rfind(over).unwrap()["rematch"].clone();
    assert_eq!(rematch, json!({"username": "Opp", "limit_seconds": 90, "increment": 3, "rated": false, "color": "black"}));
    const OPP: &str = "POST /api/challenge/Opp";
    lichess.stream(OPP);
    let mut challenge = rematch;
    challenge["type"] = json!("CreateChallenge");
    challenge["request_id"] = json!(9313);
    frontend.send(challenge);
    lichess.push(OPP, json!({"id": "re000090", "url": "https://lichess.org/re000090", "status": "created"}));
    frontend.read_until("the 1.5+3 rematch", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["request_id"] == 9313)
    });
    let body = lichess.body_of(OPP).unwrap_or_default();
    assert!(body.contains("clock.limit=90&clock.increment=3"), "{body}");
    drop((frontend, lichess));
}

/// The tablet sleeps while a friend's real-time challenge waits for an
/// answer, past the challenge stream's idle time: the connection lila kept
/// it by is gone. At the wake the player is told, and the challenge is
/// withdrawn, as nobody is at the board to play it.
#[cfg(feature = "test-endpoint")]
fn a_challenge_slept_on_is_withdrawn_at_the_wake() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SHOW: &str = "GET /api/challenge/sc000001/show";
    const CANCEL: &str = "POST /api/challenge/sc000001/cancel";
    let (lichess, mut frontend) = signed_in("slept-challenge");
    lichess.route(SHOW, 200, json!({"id": "sc000001", "status": "created"}));
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9298,
    }));
    lichess.push(FRIEND, json!({"id": "sc000001", "url": "https://lichess.org/sc000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "sc000001")
    });
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 90_000}));
    let woke = Instant::now();
    let lost = |reply: &Value| reply["type"] == "ChallengeResolved" && reply["game_id"] == "sc000001";
    let replies = frontend.read_until("the challenge lost to the sleep", |replies| replies.iter().any(lost));
    assert_eq!(replies.into_iter().find(lost).unwrap()["connection_lost"], true);
    lichess.wait_for_request(CANCEL);
    assert!(woke.elapsed() < Duration::from_secs(3), "withdrawn {:?} after the wake", woke.elapsed());
    drop((frontend, lichess));
}

/// Wi-Fi drops after a move is posted and before Lichess echoes it; the
/// opponent answers while the board is away. Lichess also refuses one move.
#[cfg(feature = "test-endpoint")]
fn a_dropped_game_stream_catches_up_after_reconnecting() {
    let (lichess, mut frontend, mut board) = signed_in_board("reconnect", &["e2e4", "e7e5"], human());
    lichess.route("POST /api/board/game/g1/move/d2d4", 400, json!({"error": "Not your turn, or game already over"}));
    lichess.route("POST /api/board/game/g1/move/g1f3", 200, json!({"ok": true}));

    // A refused move is answered with Lichess's own reason and leaves the board as it was.
    frontend.send(json!({
        "type": "MakeMove", "from": "d2", "to": "d4", "request_id": 50,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let is_refusal = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == 50;
    let replies = frontend.read_until("the refusal", |replies| replies.iter().any(is_refusal));
    let refusal = replies.iter().find(|reply| is_refusal(reply)).unwrap();
    assert_eq!(refusal["reason"], "Not your turn, or game already over", "{refusal}");
    assert!(refusal.get("held").is_none(), "Lichess refused it, not the backend: {refusal}");
    for reply in &replies {
        if reply["type"] == "BoardState" {
            assert_eq!(reply["position_history"].as_array().map(Vec::len).unwrap_or(3), 3, "the board keeps its position: {reply}");
        }
    }

    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 51,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    frontend.read_until("the move to be submitted", |replies| has_type(replies, "MoveSubmitted"));
    lichess.wait_for_request("POST /api/board/game/g1/move/g1f3");
    lichess.close(GAME);
    let reconnecting = frontend.read_until("the board to report the lost stream", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStreamReconnecting" ||
            (reply["type"] == "BoardState" && reply["game_stream_connected"] == false))
    });
    board.others.extend(reconnecting.iter().filter(|reply| reply["type"] != "BoardState").cloned());

    // The router opens the stream again; Lichess sends the game as it now stands.
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    lichess.push(GAME, game_full(&moves, human()));
    board.read(&mut frontend, "the board after reconnecting", moves.len());
    assert_eq!(board.sans, ["e4", "e5", "Nf3", "Nc6"]);
    assert_eq!(board.last["turn"], "white");
    assert_eq!(board.last["game_stream_connected"], true, "{}", board.last);
    assert!(!board.last["legal_moves"].as_array().unwrap().is_empty(), "it is our move again");
    let streams = lichess.requests().iter().filter(|request| request.starts_with("GET /api/board/game/stream/g1")).count();
    assert_eq!(streams, 2, "one reconnect: {:#?}", lichess.requests());
    let posted: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(posted, ["POST /api/board/game/g1/move/d2d4", "POST /api/board/game/g1/move/g1f3"], "nothing was posted again");
    assert!(!board.urls_shown, "no request URLs on screen");
}

/// The token is revoked while the game stream is down: the reconnect gets a
/// 401. The router signs the player out once, stops calling Lichess, and
/// refuses board commands locally.
#[cfg(feature = "test-endpoint")]
fn a_revoked_token_signs_the_board_out_once() {
    let (lichess, mut frontend, _board) = signed_in_board("revoked", &["e2e4", "e7e5"], human());
    lichess.end_stream(GAME, 401, json!({"error": "No such token"}));
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "TokenInvalid"));
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    assert_eq!(invalid["reason"], "Lichess rejected the current sign-in. Sign in again.");

    // Hang-ups of the old streams may still be logged; requests may not.
    let calls = || lichess.requests().into_iter().filter(|request| !request.starts_with("CLOSED ")).collect::<Vec<_>>();
    let after_sign_out = calls().len();
    let settle = Instant::now() + Duration::from_millis(1500);
    let later = frontend.read_until("the backend to settle", |_| Instant::now() >= settle);
    assert!(!has_type(&later, "TokenInvalid"), "one sign-out: {later:#?}");
    assert_eq!(calls()[after_sign_out..], [] as [String; 0], "no calls after the sign-out");
    assert!(lichess.requests().contains(&"CLOSED GET /api/stream/event".to_owned()), "the account stream is hung up");

    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 60, "expected_game_id": "g1",
    }));
    let replies = frontend.read_until("the refused move", |replies| {
        replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == 60)
    });
    let refusal = replies.iter().find(|reply| reply["type"] == "MoveRejected").unwrap();
    assert_eq!(refusal["reason"], "Not connected to Lichess", "{refusal}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/")), "nothing posted after the sign-out");

    // Logging out now revokes the saved token at the same host and forgets it.
    lichess.route("DELETE /api/token", 204, json!({}));
    frontend.send(json!({"type": "LogOut"}));
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    let signed_out = replies.iter().find(|reply| reply["type"] == "SignedOut").unwrap();
    assert_eq!(signed_out["token_revoked"], true, "{signed_out}");
    lichess.wait_for_request("DELETE /api/token");
    assert!(!frontend.config_dir().join("token").exists(), "the saved token is gone");
}

/// Signing out while a move is on its way: the saved token goes at once,
/// but the move is answered with it before it is revoked, and the sign-out
/// is reported after both.
#[cfg(feature = "test-endpoint")]
fn a_sign_out_lets_a_move_on_its_way_be_answered_first() {
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, mut frontend, board) = signed_in_board("sign-out-move", &["e2e4", "e7e5"], human());
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.hold(MOVE);
    lichess.route(REVOKE, 204, json!({}));
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 9201,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    frontend.send(json!({"type": "LogOut"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while frontend.config_dir().join("token").exists() {
        assert!(Instant::now() < deadline, "the saved token was never removed");
        std::thread::sleep(Duration::from_millis(20));
    }
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the move still out", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    assert!(!lichess.requests().iter().any(|request| request == REVOKE), "revoked before the move was answered: {:#?}", lichess.requests());
    lichess.release(MOVE);
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    let signed_out = replies.iter().find(|reply| reply["type"] == "SignedOut").unwrap();
    assert_eq!(signed_out["token_revoked"], true, "{signed_out}");
    let requests = lichess.requests();
    assert_eq!(requests.iter().filter(|request| *request == MOVE).count(), 1, "{requests:#?}");
    assert!(requests.iter().any(|request| request == REVOKE), "{requests:#?}");
}

/// The same account signs in again while a move sent before its sign-out is
/// still out: the game's next move waits for it, as from a board left, since
/// neither names its ply.
#[cfg(feature = "test-endpoint")]
fn signing_back_in_holds_the_next_move_behind_one_on_its_way() {
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    let (lichess, mut frontend, board) = signed_in_board("sign-back-in", &["e2e4", "e7e5"], human());
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.hold(MOVE);
    lichess.route("DELETE /api/token", 204, json!({}));
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 9271,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    frontend.send(json!({"type": "LogOut"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while frontend.config_dir().join("token").exists() {
        assert!(Instant::now() < deadline, "the saved token was never removed");
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.route("POST /api/token/test", 200, json!({"lip_again": {"userId": "me", "scopes": "board:play,challenge:read"}}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_again", "request_id": 9272}));
    frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 9272}));
    frontend.read_until("the same account again", |replies| has_type(replies, "TokenVerified"));

    let stream_opens = || lichess.requests().iter().filter(|request| **request == format!("GET {GAME}")).count();
    let opened = stream_opens();
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    while stream_opens() == opened {
        assert!(Instant::now() < deadline + Duration::from_secs(10), "the board never opened: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.push(GAME, game_full(&["e2e4", "e7e5"], human()));
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the board again", 2);
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 9273,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let is_refusal = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == 9273;
    let replies = frontend.read_until("the held move", |replies| replies.iter().any(is_refusal));
    let refusal = replies.into_iter().find(is_refusal).unwrap();
    assert_eq!(refusal["reason"], "Wait for your move to be sent.", "{refusal}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/f1c4")), "{:#?}", lichess.requests());

    // Another account's board of the game is not held by it.
    lichess.route("POST /api/board/game/g1/move/f1c4", 200, json!({"ok": true}));
    switch_to_other_account(&lichess, &mut frontend, 9274);
    let board = resume_as_other_account(&lichess, &mut frontend, &["e2e4", "e7e5"]);
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 9275,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let is_answer = |reply: &Value| reply["type"] == "MoveSubmitted" || (reply["request_id"] == 9275 && reply["type"] != "MovePreview");
    let replies = frontend.read_until("the other account's move", |replies| replies.iter().any(is_answer));
    let answer = replies.iter().find(|reply| is_answer(reply)).unwrap();
    assert_eq!(answer["type"], "MoveSubmitted", "held by the first account's move: {answer}");
    lichess.release(MOVE);
}

/// Signing out while a real-time challenge waits: the challenge is withdrawn
/// with the account's token before that token is revoked, so the withdrawal
/// is not refused and the challenge left open for lila's three hours.
#[cfg(feature = "test-endpoint")]
fn signing_out_withdraws_a_challenge_before_revoking() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const CANCEL: &str = "POST /api/challenge/so1/cancel";
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, mut frontend) = signed_in("sign-out-challenge");
    lichess.stream(FRIEND);
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.hold(CANCEL);
    lichess.route(REVOKE, 204, json!({}));
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 0,
        "rated": false, "color": "random", "request_id": 9231,
    }));
    lichess.push(FRIEND, json!({"id": "so1", "url": "https://lichess.org/so1", "status": "created"}));
    frontend.read_until("the challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "so1")
    });
    frontend.send(json!({"type": "LogOut"}));
    lichess.wait_for_request(CANCEL);
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the withdrawal still out", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    assert!(!lichess.requests().iter().any(|request| request == REVOKE), "revoked before the withdrawal: {:#?}", lichess.requests());
    lichess.release(CANCEL);
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    let signed_out = replies.iter().find(|reply| reply["type"] == "SignedOut").unwrap();
    assert_eq!(signed_out["token_revoked"], true, "{signed_out}");
    let requests = lichess.requests();
    let at = |wanted: &str| requests.iter().position(|request| request == wanted).unwrap();
    assert!(at(CANCEL) < at(REVOKE), "{requests:#?}");
}

/// A sign-out while Lichess is still creating a challenge: the challenge it
/// then creates is withdrawn, and the token revoked only once that is
/// answered, though the sign-out began waiting before the challenge existed.
#[cfg(feature = "test-endpoint")]
fn signing_out_withdraws_a_challenge_lichess_creates_meanwhile() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const CANCEL: &str = "POST /api/challenge/so2/cancel";
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, mut frontend) = signed_in("sign-out-creating");
    lichess.stream(FRIEND);
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.hold(CANCEL);
    lichess.route(REVOKE, 204, json!({}));
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 0,
        "rated": false, "color": "random", "request_id": 9241,
    }));
    lichess.wait_for_request(FRIEND);
    frontend.send(json!({"type": "LogOut"}));
    std::thread::sleep(Duration::from_millis(300));
    lichess.push(FRIEND, json!({"id": "so2", "url": "https://lichess.org/so2", "status": "created"}));
    lichess.wait_for_request(CANCEL);
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the withdrawal still out", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    assert!(!lichess.requests().iter().any(|request| request == REVOKE), "revoked before the withdrawal: {:#?}", lichess.requests());
    lichess.release(CANCEL);
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    assert!(!has_type(&replies, "ChallengeCreated"), "{replies:#?}");
    let requests = lichess.requests();
    let at = |wanted: &str| requests.iter().position(|request| request == wanted).unwrap();
    assert!(at(CANCEL) < at(REVOKE), "{requests:#?}");
}

/// Home lists what the account sent, and withdraws it: one Lichess no longer
/// has counts as withdrawn, one whose game has started is not withdrawn (a
/// cancel would abort that game), and New game's own wait for a challenge
/// withdrawn from Home ends as the player's doing.
#[cfg(feature = "test-endpoint")]
fn home_lists_and_withdraws_challenges_the_account_sent() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in("sent-challenges");
    let sent = |id: &str, days: u32| json!({
        "id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
        "challenger": {"id": "me", "name": "Me", "rating": 1500}, "destUser": {"id": "friend", "name": "Friend", "rating": 1600},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "correspondence",
        "timeControl": {"type": "correspondence", "daysPerTurn": days}, "color": "white", "finalColor": "white",
        "direction": "out",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": [sent("wd000001", 3), sent("wd000002", 5), sent("wd000003", 7)]}));
    frontend.send(json!({"type": "RequestChallenges"}));
    let outgoing = |reply: &Value| reply["outgoing"].as_array().map(|rows| rows.iter().map(|row| row["id"].clone()).collect::<Vec<_>>());
    let replies = frontend.read_until("the sent challenges", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply.get("outgoing").is_some())
    });
    let listed = replies.iter().find(|reply| reply["type"] == "PendingChallenges" && reply.get("outgoing").is_some()).unwrap();
    assert_eq!(outgoing(listed).unwrap(), [json!("wd000001"), json!("wd000002"), json!("wd000003")], "{listed}");
    assert_eq!(listed["outgoing"][0]["opponent"], "Friend", "{listed}");
    assert_eq!(listed["outgoing"][0]["days_per_turn"], 3, "{listed}");
    assert!(listed["challenges"].as_array().is_some_and(Vec::is_empty), "{listed}");

    // Each withdrawal reads first where the challenge stands.
    for id in ["wd000001", "wd000002", "wd000003", "wd000005"] {
        lichess.route(&format!("GET /api/challenge/{id}/show"), 200, json!({"id": id, "status": "created"}));
    }
    // Withdrawn: answered, and the next read no longer lists it.
    lichess.route("POST /api/challenge/wd000001/cancel", 200, json!({"ok": true}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": [sent("wd000002", 5), sent("wd000003", 7)]}));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000001", "request_id": 9261}));
    let replies = frontend.read_until("the withdrawal", |replies| answered(replies, 9261));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9261)).unwrap();
    assert_eq!((&answer["type"], &answer["challenge_id"]), (&json!("ChallengeCancelled"), &json!("wd000001")), "{answer}");
    // Already gone at Lichess (declined or expired meanwhile): as good as withdrawn.
    lichess.route("POST /api/challenge/wd000002/cancel", 404, json!({"error": "Not found"}));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000002", "request_id": 9262}));
    let replies = frontend.read_until("the withdrawal of a gone challenge", |replies| answered(replies, 9262));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9262)).unwrap();
    assert_eq!(answer["type"], "ChallengeCancelled", "{answer}");
    // Its game under way and past aborting: Lichess refuses, and the row goes.
    lichess.route("POST /api/challenge/wd000003/cancel", 400, json!({"error": "Missing opponentToken"}));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000003", "request_id": 9263}));
    let replies = frontend.read_until("the refused withdrawal", |replies| answered(replies, 9263));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9263)).unwrap();
    assert_eq!((&answer["type"], &answer["message"], &answer["gone"]),
        (&json!("ChallengeActionFailed"), &json!("This challenge was accepted, and its game has started."), &json!(true)), "{answer}");
    // Accepted before the account stream says so: Lichess would abort the new
    // game on a cancel, so none is sent.
    lichess.route("GET /api/challenge/wd000010/show", 200, json!({"id": "wd000010", "status": "accepted"}));
    lichess.route("POST /api/challenge/wd000010/cancel", 200, json!({"ok": true}));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000010", "request_id": 9277}));
    let replies = frontend.read_until("the withdrawal of a game started unseen", |replies| answered(replies, 9277));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9277)).unwrap();
    assert_eq!((&answer["type"], &answer["gone"]), (&json!("ChallengeActionFailed"), &json!(true)), "{answer}");
    // Declined or gone meanwhile: as good as withdrawn, with nothing to cancel.
    lichess.route("GET /api/challenge/wd000011/show", 200, json!({"id": "wd000011", "status": "declined"}));
    lichess.route("GET /api/challenge/wd000012/show", 404, json!({"error": "Not found"}));
    for (id, request_id) in [("wd000011", 9278), ("wd000012", 9279)] {
        lichess.route(&format!("POST /api/challenge/{id}/cancel"), 200, json!({"ok": true}));
        frontend.send(json!({"type": "CancelChallenge", "id": id, "request_id": request_id}));
        let replies = frontend.read_until("the withdrawal of a settled challenge", |replies| answered(replies, request_id));
        let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), request_id)).unwrap();
        assert_eq!(answer["type"], "ChallengeCancelled", "{answer}");
    }
    assert!(!lichess.requests().iter().any(|request| ["wd000010/cancel", "wd000011/cancel", "wd000012/cancel"]
        .iter().any(|cancel| request.contains(cancel))), "{:#?}", lichess.requests());

    // A game the account stream announced is not withdrawn: the cancel would abort it.
    lichess.push(EVENTS, json!({"type": "gameStart", "game": {
        "id": "wd000004", "gameId": "wd000004", "fullId": "wd000004abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "friend", "speed": "correspondence", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "friend", "username": "Friend", "rating": 1600}, "compat": {"bot": false, "board": true},
    }}));
    frontend.read_until("the started game", |replies| has_type(replies, "GameStarted"));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000004", "request_id": 9264}));
    let replies = frontend.read_until("the withdrawal of a started game", |replies| answered(replies, 9264));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9264)).unwrap();
    assert_eq!((&answer["type"], &answer["gone"]), (&json!("ChallengeActionFailed"), &json!(true)), "{answer}");
    assert!(!lichess.requests().iter().any(|request| request.contains("wd000004/cancel")), "{:#?}", lichess.requests());

    // New game waits on a real-time challenge withdrawn from Home: its wait
    // ends as withdrawn, not as canceled on Lichess.
    const FRIEND: &str = "POST /api/challenge/friend";
    lichess.stream(FRIEND);
    lichess.route("POST /api/challenge/wd000005/cancel", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 0,
        "rated": false, "color": "random", "request_id": 9265,
    }));
    lichess.push(FRIEND, json!({"id": "wd000005", "url": "https://lichess.org/wd000005", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "wd000005")
    });
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000005", "request_id": 9266}));
    lichess.wait_for_request("POST /api/challenge/wd000005/cancel");
    lichess.push(FRIEND, json!({"done": "canceled"}));
    let replies = frontend.read_until("the ended wait", |replies| {
        answered(replies, 9266) && replies.iter().any(|reply| reply["type"] == "ChallengeResolved")
    });
    let resolved = replies.iter().find(|reply| reply["type"] == "ChallengeResolved").unwrap();
    assert_eq!((&resolved["game_id"], &resolved["error"]), (&json!("wd000005"), &json!("You withdrew the challenge.")), "{resolved}");
    let cancels = lichess.requests().iter().filter(|request| request.as_str() == "POST /api/challenge/wd000005/cancel").count();
    assert_eq!(cancels, 1, "withdrawn once: {:#?}", lichess.requests());

    // A real-time challenge whose connection drops is left open, and Lichess
    // lists it no more once it goes Offline: Home keeps it, to withdraw.
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    // The tablet then reads where the challenge stands, to withdraw it: that
    // read is held here, so the player's own withdrawal on Home comes first.
    lichess.route("GET /api/challenge/wd000006/show", 200, json!({"id": "wd000006", "status": "offline"}));
    lichess.hold_next("GET /api/challenge/wd000006/show");
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": true, "color": "black", "request_id": 9267,
    }));
    lichess.push(FRIEND, json!({"id": "wd000006", "url": "https://lichess.org/wd000006", "status": "created",
        "destUser": {"id": "friend", "name": "Friend"}}));
    frontend.read_until("the second waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "wd000006")
    });
    lichess.close(FRIEND);
    let kept = |reply: &Value| reply["type"] == "PendingChallenges"
        && outgoing(reply).is_some_and(|ids| ids.contains(&json!("wd000006")));
    let replies = frontend.read_until("the lost challenge kept", |replies| {
        replies.iter().any(kept) && replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "wd000006")
    });
    let resolved = replies.iter().find(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "wd000006").unwrap();
    assert_eq!(resolved["connection_lost"], true, "{resolved}");
    let row = replies.iter().find(|reply| kept(reply)).unwrap()["outgoing"].as_array().unwrap()
        .iter().find(|row| row["id"] == "wd000006").unwrap().clone();
    assert_eq!(row, json!({
        "id": "wd000006", "opponent": "Friend", "your_color": "black", "limit_seconds": 300, "increment_seconds": 3,
        "time_control": "clock", "variant": "standard", "rated": true,
    }));
    frontend.send(json!({"type": "RequestChallenges"}));
    let read = |reply: &Value| reply["type"] == "PendingChallenges" && reply.get("cached").is_none();
    let replies = frontend.read_until("a read without it", |replies| replies.iter().any(read));
    assert!(kept(replies.iter().rfind(|reply| read(reply)).unwrap()), "{replies:#?}");
    lichess.wait_for_request("GET /api/challenge/wd000006/show");
    lichess.route("POST /api/challenge/wd000006/cancel", 200, json!({"ok": true}));
    frontend.send(json!({"type": "CancelChallenge", "id": "wd000006", "request_id": 9268}));
    let replies = frontend.read_until("the lost challenge withdrawn", |replies| answered(replies, 9268));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9268)).unwrap();
    assert_eq!(answer["type"], "ChallengeCancelled", "{answer}");
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("a read after the withdrawal", |replies| replies.iter().any(read));
    assert!(!replies.iter().any(kept), "{replies:#?}");
    // The tablet's own attempt finds it withdrawn already and sends nothing more.
    lichess.release("GET /api/challenge/wd000006/show");
    std::thread::sleep(Duration::from_millis(300));
    let cancels = lichess.requests().iter().filter(|request| request.as_str() == "POST /api/challenge/wd000006/cancel").count();
    assert_eq!(cancels, 1, "withdrawn once: {:#?}", lichess.requests());

    // Left to the tablet, a lost challenge Lichess still holds is withdrawn
    // (the player has left New game, and a friend could otherwise start a game
    // hours later), while one the friend has accepted is left to start.
    for (id, status, request_id) in [("wd000007", "offline", 9269), ("wd000008", "accepted", 9270)] {
        lichess.route(&format!("GET /api/challenge/{id}/show"), 200, json!({"id": id, "status": status}));
        lichess.route(&format!("POST /api/challenge/{id}/cancel"), 200, json!({"ok": true}));
        lichess.stream(FRIEND);
        frontend.send(json!({
            "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
            "rated": false, "color": "white", "request_id": request_id,
        }));
        lichess.push(FRIEND, json!({"id": id, "url": format!("https://lichess.org/{id}"), "status": "created"}));
        frontend.read_until("the challenge to lose", |replies| {
            replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == id)
        });
        lichess.close(FRIEND);
        let listed = |reply: &Value| reply["type"] == "PendingChallenges" && outgoing(reply).is_some_and(|ids| ids.contains(&json!(id)));
        let replies = frontend.read_until("the lost challenge settled", |replies| {
            replies.iter().rposition(|reply| reply["type"] == "PendingChallenges")
                .is_some_and(|last| replies.iter().position(listed).is_some_and(|first| first < last) && !listed(&replies[last]))
        });
        assert!(replies.iter().any(listed), "{replies:#?}");
        let cancels = lichess.requests().iter().filter(|request| *request == &format!("POST /api/challenge/{id}/cancel")).count();
        assert_eq!(cancels, usize::from(status == "offline"), "{status}: {:#?}", lichess.requests());
    }

    // Lichess out of reach at first: the tablet tries again.
    const SHOW: &str = "GET /api/challenge/wd000009/show";
    const CANCEL: &str = "POST /api/challenge/wd000009/cancel";
    lichess.route(SHOW, 500, json!({"error": "down"}));
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9276,
    }));
    lichess.push(FRIEND, json!({"id": "wd000009", "url": "https://lichess.org/wd000009", "status": "created"}));
    frontend.read_until("the challenge to lose", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "wd000009")
    });
    lichess.close(FRIEND);
    lichess.wait_for_request(SHOW);
    lichess.route(SHOW, 200, json!({"id": "wd000009", "status": "offline"}));
    lichess.wait_for_request(CANCEL);
    let reads = lichess.requests().iter().filter(|request| request.as_str() == SHOW).count();
    assert_eq!(reads, 2, "{:#?}", lichess.requests());

    // Lichess's account stream announces the challenger's own challenge, so
    // Home has usually listed it, Created, by the time its connection drops:
    // it is kept as Lichess listed it, and withdrawn all the same.
    let mut live = sent("wd000013", 3);
    live["speed"] = json!("blitz");
    live["timeControl"] = json!({"type": "clock", "limit": 300, "increment": 3, "show": "5+3"});
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": [live.clone()]}));
    lichess.route("GET /api/challenge/wd000013/show", 200, json!({"id": "wd000013", "status": "offline"}));
    lichess.route("POST /api/challenge/wd000013/cancel", 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9280,
    }));
    lichess.push(FRIEND, json!({"id": "wd000013", "url": "https://lichess.org/wd000013", "status": "created"}));
    lichess.push(EVENTS, json!({"type": "challenge", "challenge": live}));
    let listed = |reply: &Value| reply["type"] == "PendingChallenges" && reply.get("cached").is_none()
        && outgoing(reply).is_some_and(|ids| ids.contains(&json!("wd000013")));
    frontend.read_until("the announced challenge listed", |replies| {
        replies.iter().any(listed) && replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "wd000013")
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.close(FRIEND);
    lichess.wait_for_request("POST /api/challenge/wd000013/cancel");
    // The withdrawal's own update (cached), not a read that came meanwhile.
    let settled = |reply: &Value| reply["type"] == "PendingChallenges" && reply["cached"] == true
        && !outgoing(reply).is_some_and(|ids| ids.contains(&json!("wd000013")));
    frontend.read_until("the listed lost challenge withdrawn", |replies| replies.iter().any(settled));
}

/// A pasted board:play token can challenge and cancel but not read where a
/// challenge stands, nor list challenges. A real-time challenge whose
/// connection drops is withdrawn all the same, as before the status read,
/// and Home, which cannot list challenges, is not sent one.
#[cfg(feature = "test-endpoint")]
fn a_token_without_challenge_read_still_withdraws_a_lost_challenge() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SHOW: &str = "GET /api/challenge/nr000001/show";
    const CANCEL: &str = "POST /api/challenge/nr000001/cancel";
    let denied = json!({"error": "Missing scope: challenge:read"});
    let (lichess, mut frontend) = signed_in("no-challenge-read");
    lichess.route(SHOW, 403, denied.clone());
    lichess.route(CANCEL, 200, json!({"ok": true}));
    // The tablet's own status read is held until the denial has come.
    lichess.hold_next(SHOW);
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9290,
    }));
    lichess.push(FRIEND, json!({"id": "nr000001", "url": "https://lichess.org/nr000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "nr000001")
    });
    lichess.close(FRIEND);
    frontend.read_until("the lost challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "nr000001")
    });
    lichess.wait_for_request(SHOW);
    lichess.route("GET /api/challenge", 403, denied);
    frontend.send(json!({"type": "RequestChallenges"}));
    frontend.read_until("the denial", |replies| has_type(replies, "ChallengesLoadFailed"));
    lichess.release(SHOW);
    lichess.wait_for_request(CANCEL);
    std::thread::sleep(Duration::from_millis(300));
    let cancels = lichess.requests().iter().filter(|request| request.as_str() == CANCEL).count();
    assert_eq!(cancels, 1, "{:#?}", lichess.requests());
    // One lost once Home knows the denial is withdrawn too, and no list
    // reaches Home meanwhile.
    const SHOW2: &str = "GET /api/challenge/nr000002/show";
    const CANCEL2: &str = "POST /api/challenge/nr000002/cancel";
    lichess.route(SHOW2, 403, json!({"error": "Missing scope: challenge:read"}));
    lichess.route(CANCEL2, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9291,
    }));
    lichess.push(FRIEND, json!({"id": "nr000002", "url": "https://lichess.org/nr000002", "status": "created"}));
    let mut replies = frontend.read_until("the second waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "nr000002")
    });
    lichess.close(FRIEND);
    lichess.wait_for_request(CANCEL2);
    std::thread::sleep(Duration::from_millis(300));
    frontend.send(json!({"type": "RequestChallenges"}));
    replies.extend(frontend.read_until("the denial again", |replies| {
        has_type(replies, "ChallengesLoadFailed")
            && replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "nr000002")
    }));
    assert!(!has_type(&replies, "PendingChallenges"), "{replies:#?}");

    // Accepted meanwhile: its game is among those in progress, which any
    // token can read, and a cancel would abort it, so none is sent.
    const SHOW3: &str = "GET /api/challenge/nr000003/show";
    const CANCEL3: &str = "POST /api/challenge/nr000003/cancel";
    lichess.route(SHOW3, 403, json!({"error": "Missing scope: challenge:read"}));
    lichess.route(CANCEL3, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9292,
    }));
    lichess.push(FRIEND, json!({"id": "nr000003", "url": "https://lichess.org/nr000003", "status": "created"}));
    frontend.read_until("the third waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "nr000003")
    });
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": [{
        "gameId": "nr000003", "fullId": "nr000003abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "perf": "blitz", "speed": "blitz", "rated": false, "secondsLeft": 300, "source": "friend",
        "variant": {"key": "standard", "name": "Standard"}, "opponent": {"id": "friend", "username": "Friend", "rating": 1600},
    }]}));
    let playing_reads = || lichess.requests().iter().filter(|request| request.starts_with("GET /api/account/playing")).count();
    let before = playing_reads();
    lichess.close(FRIEND);
    lichess.wait_for_request(SHOW3);
    let deadline = Instant::now() + Duration::from_secs(10);
    while playing_reads() == before {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    assert!(!lichess.requests().iter().any(|request| request == CANCEL3), "{:#?}", lichess.requests());

    // A correspondence challenge whose connection drops stays open, and
    // Home, which cannot list it, is not where to withdraw it.
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 0, "increment": 0, "days": 3,
        "rated": false, "color": "white", "request_id": 9293,
    }));
    lichess.push(FRIEND, json!({"id": "nr000004", "url": "https://lichess.org/nr000004", "status": "created"}));
    frontend.read_until("the correspondence challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "nr000004")
    });
    lichess.close(FRIEND);
    let replies = frontend.read_until("the lost correspondence challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "nr000004")
    });
    let lost = replies.iter().find(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "nr000004").unwrap();
    assert_eq!((&lost["connection_lost"], &lost["error"]), (&json!(true),
        &json!("Lost the connection. The challenge stays open on lichess.org, where you can withdraw it.")), "{lost}");
}

/// A lost challenge's withdrawal backs off while Lichess is out of reach,
/// but tries again as soon as the account stream is back.
#[cfg(feature = "test-endpoint")]
fn a_lost_challenge_is_tried_again_once_lichess_is_back() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const EVENTS: &str = "/api/stream/event";
    const SHOW: &str = "GET /api/challenge/lw000001/show";
    const CANCEL: &str = "POST /api/challenge/lw000001/cancel";
    let (lichess, mut frontend) = signed_in("lost-challenge-wake");
    lichess.route(SHOW, 502, json!({}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9295,
    }));
    lichess.push(FRIEND, json!({"id": "lw000001", "url": "https://lichess.org/lw000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "lw000001")
    });
    lichess.close(FRIEND);
    // Tried at once, then after 2 and 4 seconds: the next waits 8.
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(SHOW)).count();
    let deadline = Instant::now() + Duration::from_secs(15);
    while reads() < 3 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let third = Instant::now();
    lichess.route(SHOW, 200, json!({"id": "lw000001", "status": "offline"}));
    lichess.route(CANCEL, 200, json!({"ok": true}));
    // The account stream drops and comes back.
    lichess.close(EVENTS);
    lichess.push(EVENTS, json!({"type": "notAnEventWeKnow"}));
    frontend.read_until("the account back", |replies| has_type(replies, "AccountEventsResumed"));
    lichess.wait_for_request(CANCEL);
    assert!(third.elapsed() < Duration::from_secs(7), "withdrawn {:?} after the last try", third.elapsed());

    // Back while an attempt is on its way, with no retry asleep to wake: the
    // attempt that then fails is made again at once, not after its wait.
    const SHOW2: &str = "GET /api/challenge/lw000002/show";
    lichess.route(SHOW2, 502, json!({}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9296,
    }));
    lichess.push(FRIEND, json!({"id": "lw000002", "url": "https://lichess.org/lw000002", "status": "created"}));
    frontend.read_until("the second waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "lw000002")
    });
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(SHOW2)).count();
    lichess.close(FRIEND);
    let deadline = Instant::now() + Duration::from_secs(15);
    while reads() < 2 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    // The third, after a 4 s wait, is held on its way.
    lichess.hold_next(SHOW2);
    while reads() < 3 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.close(EVENTS);
    lichess.push(EVENTS, json!({"type": "notAnEventWeKnow"}));
    frontend.read_until("the account back again", |replies| has_type(replies, "AccountEventsResumed"));
    lichess.release(SHOW2);
    let released = Instant::now();
    while reads() < 4 {
        assert!(released.elapsed() < Duration::from_secs(4), "the wake was lost, waited out 8 s: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }

    // Out of reach, then asleep past Lichess's three hours: lila has let the
    // challenge go, so at the wake none is withdrawn, and Home's next read
    // drops the row it kept.
    const SHOW3: &str = "GET /api/challenge/lw000003/show";
    const CANCEL3: &str = "POST /api/challenge/lw000003/cancel";
    lichess.route(SHOW3, 502, json!({}));
    lichess.route(CANCEL3, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9297,
    }));
    lichess.push(FRIEND, json!({"id": "lw000003", "url": "https://lichess.org/lw000003", "status": "created"}));
    frontend.read_until("the third waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "lw000003")
    });
    lichess.close(FRIEND);
    lichess.wait_for_request(SHOW3);
    let kept = |reply: &Value| reply["type"] == "PendingChallenges"
        && reply["outgoing"].as_array().is_some_and(|rows| rows.iter().any(|row| row["id"] == "lw000003"));
    let read = |reply: &Value| reply["type"] == "PendingChallenges" && reply.get("cached").is_none();
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("the lost row on Home", |replies| replies.iter().any(read));
    assert!(kept(replies.iter().rfind(|reply| read(reply)).unwrap()), "{replies:#?}");
    let kept_file = frontend.config_dir().join("lost-challenges.json");
    let saved = || std::fs::read_to_string(&kept_file).unwrap_or_default().contains("lw000003");
    assert!(saved(), "kept for a restart while it is tried");
    let tries = lichess.requests().iter().filter(|request| request.starts_with(SHOW3)).count();
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 4 * 60 * 60 * 1000}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while lichess.requests().iter().filter(|request| request.starts_with(SHOW3)).count() == tries {
        assert!(Instant::now() < deadline, "no try at the wake: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("Home after the long sleep", |replies| replies.iter().any(read));
    assert!(!kept(replies.iter().rfind(|reply| read(reply)).unwrap()), "{replies:#?}");
    let deadline = Instant::now() + Duration::from_secs(3);
    while saved() {
        assert!(Instant::now() < deadline, "still kept for a restart past its lifetime");
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(500));
    assert!(!lichess.requests().iter().any(|request| request == CANCEL3), "{:#?}", lichess.requests());
    let tried = lichess.requests().iter().filter(|request| request.starts_with(SHOW3)).count();
    std::thread::sleep(Duration::from_secs(3));
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with(SHOW3)).count(), tried,
        "tries go on past the lifetime: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// A real-time challenge whose connection drops stays acceptable on Lichess
/// for three hours. Closed before Lichess could be reached, the app takes
/// the withdrawal up again at the account's next sign-in, and Home lists the
/// challenge until then.
#[cfg(feature = "test-endpoint")]
fn a_lost_challenge_is_withdrawn_after_a_restart() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SHOW: &str = "GET /api/challenge/lr000001/show";
    const CANCEL: &str = "POST /api/challenge/lr000001/cancel";
    const KEPT: &str = "lost-challenges.json";
    let (lichess, mut frontend) = signed_in("lost-restart");
    lichess.route(SHOW, 500, json!({"error": "down"}));
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": true, "color": "black", "request_id": 9295,
    }));
    lichess.push(FRIEND, json!({"id": "lr000001", "url": "https://lichess.org/lr000001", "status": "created",
        "destUser": {"id": "friend", "name": "Friend"}}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "lr000001")
    });
    lichess.close(FRIEND);
    frontend.read_until("the lost challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["game_id"] == "lr000001")
    });
    lichess.wait_for_request(SHOW);
    // Its token refused at the next try (signed out elsewhere, say): kept
    // all the same, for the account's next sign-in.
    lichess.route(SHOW, 401, json!({"error": "No such token"}));
    let deadline = Instant::now() + Duration::from_secs(10);
    while lichess.requests().iter().filter(|request| request.as_str() == SHOW).count() < 2 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    let saved_dir = frontend.config_dir().to_owned();
    let kept = std::fs::read_to_string(saved_dir.join(KEPT)).unwrap_or_default();
    assert!(kept.contains("lr000001") && kept.contains(r#""account":"me""#), "{kept}");

    // Closed before Lichess answered; started again once it can.
    let url = lichess.url();
    let mut restarted = Frontend::start_with("lost-restart-again", |dir| {
        for file in ["token", KEPT] {
            std::fs::copy(saved_dir.join(file), dir.join(file)).unwrap();
        }
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    drop(frontend);
    lichess.route(SHOW, 200, json!({"id": "lr000001", "status": "offline"}));
    lichess.hold_next(CANCEL);
    restarted.send_raw(NEW_COORDINATOR, "");
    restarted.read_until("the saved sign-in after a restart", |replies| has_type(replies, "TokenVerified"));
    lichess.wait_for_request(CANCEL);
    restarted.send(json!({"type": "RequestChallenges"}));
    let listed = |reply: &Value| reply["type"] == "PendingChallenges"
        && reply["outgoing"].as_array().is_some_and(|rows| rows.iter().any(|row| row["id"] == "lr000001"));
    let replies = restarted.read_until("the kept challenge on Home", |replies| replies.iter().any(listed));
    let row = replies.iter().find(|reply| listed(reply)).unwrap()["outgoing"][0].clone();
    assert_eq!((&row["opponent"], &row["your_color"], &row["rated"]), (&json!("Friend"), &json!("black"), &json!(true)), "{row}");
    lichess.release(CANCEL);
    let gone = |reply: &Value| reply["type"] == "PendingChallenges"
        && !reply["outgoing"].as_array().is_some_and(|rows| rows.iter().any(|row| row["id"] == "lr000001"));
    restarted.read_until("the withdrawn challenge", |replies| replies.iter().any(gone));
    let deadline = Instant::now() + Duration::from_secs(5);
    while restarted.config_dir().join(KEPT).exists() {
        assert!(Instant::now() < deadline, "the withdrawn challenge is no longer kept");
        std::thread::sleep(Duration::from_millis(20));
    }
    let cancels = lichess.requests().iter().filter(|request| request.as_str() == CANCEL).count();
    assert_eq!(cancels, 1, "{:#?}", lichess.requests());
}

/// A lost challenge's withdrawal waiting out a retry tries again at once
/// when its account is switched away (a sign-out would revoke the token
/// next). Signed in again, the account's old list stays put: the earlier
/// sign-in's withdrawal, finishing then, shows Home nothing of it.
#[cfg(feature = "test-endpoint")]
fn a_lost_challenge_is_tried_again_at_a_switch_and_its_old_list_stays_put() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SHOW: &str = "GET /api/challenge/ls000001/show";
    const CANCEL: &str = "POST /api/challenge/ls000001/cancel";
    let (lichess, mut frontend) = signed_in("lost-switch");
    let invitation = json!({
        "id": "st000001", "url": "https://lichess.org/st000001", "status": "created",
        "challenger": {"id": "friend", "name": "Friend", "rating": 1600}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "correspondence",
        "timeControl": {"type": "correspondence", "daysPerTurn": 3}, "color": "white", "finalColor": "white",
        "direction": "in",
    });
    let has_old = |reply: &Value| reply["type"] == "PendingChallenges"
        && reply["challenges"].as_array().is_some_and(|rows| rows.iter().any(|row| row["id"] == "st000001"));
    lichess.route("GET /api/challenge", 200, json!({"in": [invitation], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    frontend.read_until("the first sign-in's list", |replies| replies.iter().any(has_old));

    lichess.route(SHOW, 500, json!({"error": "down"}));
    lichess.route(CANCEL, 200, json!({"ok": true}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9300,
    }));
    lichess.push(FRIEND, json!({"id": "ls000001", "url": "https://lichess.org/ls000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "ls000001")
    });
    lichess.close(FRIEND);
    let shows = || lichess.requests().iter().filter(|request| request.as_str() == SHOW).count();
    let wait_for_shows = |count: usize, within: Duration| {
        let deadline = Instant::now() + within;
        while shows() < count {
            assert!(Instant::now() < deadline, "{count} status reads: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    // Two tries fail; the next waits four seconds.
    wait_for_shows(2, Duration::from_secs(10));
    switch_to_other_account(&lichess, &mut frontend, 9301);
    wait_for_shows(3, Duration::from_millis(1500));

    // Back to the first account, whose old list held an invitation that is
    // gone now. Its earlier withdrawal is woken again by the switch, and its
    // cancel answered only once the account is back.
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.route(SHOW, 200, json!({"id": "ls000001", "status": "offline"}));
    lichess.hold(CANCEL);
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play,challenge:read"}}));
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    frontend.send(json!({"type": "SaveToken", "token": "saved-token", "request_id": 9302}));
    frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 9302}));
    let mut replies = frontend.read_until("the account back", |replies| has_type(replies, "TokenVerified"));
    lichess.wait_for_request(CANCEL);
    lichess.release(CANCEL);
    std::thread::sleep(Duration::from_millis(500));
    frontend.send(json!({"type": "RequestChallenges"}));
    replies.extend(frontend.read_until("the account's own list", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply.get("cached").is_none())
    }));
    assert!(!replies.iter().any(has_old), "the old sign-in's list reached Home: {replies:#?}");
}

/// Lichess lists at most 50 games in progress, with a count of every game on
/// the player's move: a full list says more may be on Lichess, and how many
/// on the player's move it left out.
#[cfg(feature = "test-endpoint")]
fn a_full_playing_list_says_more_games_are_on_lichess() {
    let (lichess, mut frontend) = signed_in("home-cap");
    let games: Vec<Value> = (0..50).map(|n| json!({
        "gameId": format!("c{n:07}"), "fullId": format!("c{n:07}abcd"), "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": true, "isMyTurn": n < 3,
        "lastMove": "", "perf": "correspondence", "speed": "correspondence", "rated": false, "secondsLeft": 86_400,
        "source": "friend", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": format!("o{n}"), "username": format!("O{n}"), "rating": 1500},
    })).collect();
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": games, "nbMyTurn": 7}));
    frontend.send(json!({"type": "RequestHome", "request_id": 9221}));
    let replies = frontend.read_until("the full list", |replies| {
        replies.iter().any(|reply| reply["type"] == "HomeState" && reply["request_id"] == 9221)
    });
    let home = replies.into_iter().find(|reply| reply["type"] == "HomeState" && reply["request_id"] == 9221).unwrap();
    assert_eq!(home["ongoing_games"].as_array().map(Vec::len), Some(50), "{home}");
    assert_eq!(home["more_on_lichess"], true, "{home}");
    assert_eq!(home["unlisted_my_turn"], 4, "{home}");

    // A game on the player's move that the account stream announces while
    // the list is read shows beside it, and so is not counted as left out.
    const PLAYING: &str = "GET /api/account/playing";
    lichess.hold(PLAYING);
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(PLAYING)).count();
    let before = reads();
    frontend.send(json!({"type": "RequestHome", "request_id": 9222}));
    let deadline = Instant::now() + Duration::from_secs(15);
    while reads() == before {
        assert!(Instant::now() < deadline, "Home was not read again: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "zz000001", "gameId": "zz000001", "fullId": "zz000001abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": true, "isMyTurn": true,
        "lastMove": "", "source": "friend", "speed": "correspondence", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 86_400,
        "opponent": {"id": "o99", "username": "O99", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    frontend.read_until("the announced game", |replies| has_type(replies, "GameStarted"));
    lichess.release(PLAYING);
    let replies = frontend.read_until("the list beside the announced game", |replies| {
        replies.iter().any(|reply| reply["type"] == "HomeState" && reply["request_id"] == 9222)
    });
    let home = replies.into_iter().find(|reply| reply["type"] == "HomeState" && reply["request_id"] == 9222).unwrap();
    assert_eq!(home["ongoing_games"].as_array().map(Vec::len), Some(51), "{home}");
    assert_eq!(home["unlisted_my_turn"], 3, "{home}");
}

/// Another account signs in while a move and a chat preset are on their way:
/// the move still goes with the first account's token rather than being cut
/// off, and neither answer reaches the other account's screen, nor does the
/// rate limit Lichess answered the move with hold the other account's moves.
#[cfg(feature = "test-endpoint")]
fn switching_accounts_lets_a_move_on_its_way_be_answered() {
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    const CHAT: &str = "POST /api/board/game/g1/chat";
    let (lichess, mut frontend, board) = signed_in_board("switch-move", &["e2e4", "e7e5"], human());
    lichess.route(CHAT, 200, json!({"ok": true}));
    lichess.hold(CHAT);
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    lichess.wait_for_request(CHAT);
    lichess.route(MOVE, 429, json!({"error": "Too many requests"}));
    lichess.hold(MOVE);
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 9211,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    switch_to_other_account(&lichess, &mut frontend, 9212);
    std::thread::sleep(Duration::from_millis(300));
    lichess.release(MOVE);
    lichess.release(CHAT);
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the move answered", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "ChatSent") && !has_type(&replies, "ChatFailed"), "{replies:#?}");
    assert!(!has_type(&replies, "MoveSubmissionCooldown"), "the first account's limit: {replies:#?}");
    let requests = lichess.requests();
    assert!(!requests.iter().any(|request| *request == format!("CLOSED {MOVE}")), "the move is cut off: {requests:#?}");
    assert!(!replies.iter().any(|reply| reply["type"] == "MoveSubmitted" || reply["type"] == "MoveRejected"),
        "no answer for a board the other account never opened: {replies:#?}");

    lichess.route(MOVE, 200, json!({"ok": true}));
    let board = resume_as_other_account(&lichess, &mut frontend, &["e2e4", "e7e5"]);
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 9213,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let is_answer = |reply: &Value| reply["type"] == "MoveSubmitted" || (reply["request_id"] == 9213 && reply["type"] != "MovePreview");
    let replies = frontend.read_until("the other account's move", |replies| replies.iter().any(is_answer));
    let answer = replies.iter().find(|reply| is_answer(reply)).unwrap();
    assert_eq!(answer["type"], "MoveSubmitted", "the first account's limit holds this one: {answer}");
}

/// A draw offer on its way when another account signs in: the rate limit
/// Lichess answers it with is the first account's, and the other account's
/// own offer goes at once.
#[cfg(feature = "test-endpoint")]
fn switching_accounts_keeps_a_left_action_s_limit_to_its_account() {
    const DRAW: &str = "POST /api/board/game/g1/draw/true";
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let (lichess, mut frontend, board) = signed_in_board("switch-action", &moves, human());
    lichess.route(DRAW, 429, json!({"error": "Too many requests"}));
    lichess.hold(DRAW);
    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "offer", "request_id": 9251,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(DRAW);
    switch_to_other_account(&lichess, &mut frontend, 9252);
    lichess.release(DRAW);
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the offer answered", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "GameActionCooldown"), "the first account's limit: {replies:#?}");
    lichess.route(DRAW, 200, json!({"ok": true}));
    let board = resume_as_other_account(&lichess, &mut frontend, &moves);
    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "offer", "request_id": 9253,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the other account's offer", |replies| answered(replies, 9253));
    let answer = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 9253)).unwrap();
    assert_eq!(answer["type"], "GameActionCompleted", "the first account's limit holds this one: {answer}");

    // Back to the first account: its wait is announced again, after the
    // sign-in names the account it is for.
    lichess.route("POST /api/token/test", 200, json!({"lip_me": {"userId": "me", "scopes": "board:play"}}));
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_me", "request_id": 9254}));
    frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 9254}));
    let replies = frontend.read_until("the first account's wait", |replies| {
        has_type(replies, "TokenVerified") && has_type(replies, "GameActionCooldown")
    });
    let verified = replies.iter().position(|reply| reply["type"] == "TokenVerified").unwrap();
    let wait = replies.iter().position(|reply| reply["type"] == "GameActionCooldown").unwrap();
    assert!(verified < wait, "{replies:#?}");
    assert!(replies[wait]["retry_after_ms"].as_u64().is_some_and(|ms| ms > 30_000), "{replies:#?}");
}

/// Pastes another account's token and completes the sign-in over the one open.
#[cfg(feature = "test-endpoint")]
fn switch_to_other_account(lichess: &mock_lichess::MockLichess, frontend: &mut Frontend, request_id: u64) {
    lichess.route("POST /api/token/test", 200, json!({"lip_other": {"userId": "other", "scopes": "board:play"}}));
    lichess.route("GET /api/account", 200, json!({"id": "other", "username": "Other", "perfs": {}}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_other", "request_id": request_id}));
    frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
    frontend.read_until("the switch", |replies| has_type(replies, "TokenVerified"));
}

/// Opens game g1 again, now played by the account [`switch_to_other_account`]
/// signed in, as white.
#[cfg(feature = "test-endpoint")]
fn resume_as_other_account(lichess: &mock_lichess::MockLichess, frontend: &mut Frontend, moves: &[&str]) -> BoardModel {
    let stream_opens = || lichess.requests().iter().filter(|request| **request == format!("GET {GAME}")).count();
    let opened = stream_opens();
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(15);
    while stream_opens() == opened {
        assert!(Instant::now() < deadline, "the other account's board never opened: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let mut full = game_full(moves, human());
    full["white"] = json!({"id": "other", "name": "Other", "rating": 1500});
    lichess.push(GAME, full);
    let mut board = BoardModel::default();
    board.read(frontend, "the other account's board", moves.len());
    board
}

/// The answer to a computer game request is lost, though Lichess started the
/// game: the account stream's announcement of a game at the requested level
/// opens it, rather than a retry starting a second one. A game against
/// another level, one announced before the request, or one the player has
/// moved in, is not taken for it; one found once the request is left is
/// aborted.
/// Without an announcement the player is pointed to Home, not told to retry,
/// as for a correspondence seek whose answer was lost.
#[cfg(feature = "test-endpoint")]
fn a_computer_game_whose_answer_was_lost_is_found() {
    const AI: &str = "POST /api/challenge/ai";
    let (lichess, mut frontend) = signed_in("lost-computer-game");
    let start_moved = |id: &str, level: u8, moved: bool| json!({"type": "gameStart", "game": {
        "id": id, "gameId": id, "fullId": format!("{id}abcd"), "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": moved, "isMyTurn": true,
        "lastMove": "", "source": "ai", "speed": "rapid", "rated": false, "status": {"id": 20, "name": "started"},
        "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": null, "username": format!("A.I. level {level}"), "ai": level},
        "compat": {"bot": false, "board": true},
    }});
    let start = |id: &str, level: u8| start_moved(id, level, false);
    // An older game at the same level, announced before the request.
    lichess.push("/api/stream/event", start("old00001", 4));
    frontend.read_until("the older game", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStarted" && reply["game_id"] == "old00001")
    });
    lichess.hang_up(AI);
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 9320}));
    lichess.wait_for_request(AI);
    lichess.push("/api/stream/event", start("lvl30001", 3));
    // An older game the player has moved in, first announced only now (a
    // reconnect replays every game in progress), is not taken either.
    lichess.push("/api/stream/event", start_moved("moved001", 4, true));
    lichess.push("/api/stream/event", start("lost0001", 4));
    let created = |reply: &Value| reply["type"] == "ComputerGameCreated" && reply["request_id"] == 9320;
    let replies = frontend.read_until("the found game", |replies| replies.iter().any(created));
    assert_eq!(replies.into_iter().find(created).unwrap()["game_id"], "lost0001");
    // Lost again, and nothing started this time.
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 9321}));
    let failed = |reply: &Value| reply["type"] == "MatchCreationFailed" && reply["request_id"] == 9321;
    let asked = Instant::now();
    let replies = frontend.read_until("the lost request", |replies| replies.iter().any(failed));
    assert!(asked.elapsed() >= Duration::from_secs(4), "looked for {:?}", asked.elapsed());
    assert_eq!(replies.into_iter().find(failed).unwrap()["message"],
        "Lichess didn't answer. If the game started, it is on Home.");
    assert_eq!(lichess.requests().iter().filter(|request| *request == AI).count(), 2, "{:#?}", lichess.requests());
    // Left while the game is looked for: one found then is aborted, as a
    // game whose answer came for a request left is.
    lichess.route("POST /api/board/game/left0001/abort", 200, json!({"ok": true}));
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 9323}));
    while lichess.requests().iter().filter(|request| *request == AI).count() < 3 {
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "CancelMatch", "request_id": 9323}));
    std::thread::sleep(Duration::from_millis(300));
    lichess.push("/api/stream/event", start("left0001", 4));
    lichess.wait_for_request("POST /api/board/game/left0001/abort");
    // A correspondence seek is one POST too: lost, it may be posted, so the
    // player is not told to post it again.
    lichess.hang_up("POST /api/board/seek");
    frontend.send(json!({"type": "CreateSeek", "days": 3, "rated": false, "request_id": 9322}));
    let failed = |reply: &Value| reply["type"] == "SeekFailed" && reply["request_id"] == 9322;
    let replies = frontend.read_until("the lost seek", |replies| replies.iter().any(failed));
    assert_eq!(replies.into_iter().find(failed).unwrap()["message"],
        "Lichess didn't answer. The seek may be posted; a game it pairs shows on Home.");
    drop((frontend, lichess));
}

/// A computer game request is left while Lichess is slow, and the player
/// asks again at once. The first answer is lost (a 504) after the second
/// game started: the first request's search does not take the second
/// game, announced after the second was sent, and so does not abort it.
#[cfg(feature = "test-endpoint")]
fn a_left_computer_request_leaves_the_next_game_alone() {
    const AI: &str = "POST /api/challenge/ai";
    const ABORT: &str = "POST /api/board/game/next0001/abort";
    let (lichess, mut frontend) = signed_in("left-computer-request");
    lichess.route(AI, 201, json!({"id": "next0001", "variant": {"key": "standard"}}));
    lichess.route(ABORT, 200, json!({"ok": true}));
    lichess.hold_next(AI);
    let ask = |frontend: &mut Frontend, request_id: u32| frontend.send(json!({
        "type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": request_id,
    }));
    ask(&mut frontend, 9340);
    lichess.wait_for_request(AI);
    frontend.send(json!({"type": "CancelMatch", "request_id": 9340}));
    ask(&mut frontend, 9341);
    let created = |reply: &Value| reply["type"] == "ComputerGameCreated" && reply["request_id"] == 9341;
    let replies = frontend.read_until("the second game", |replies| replies.iter().any(created));
    assert_eq!(replies.into_iter().find(created).unwrap()["game_id"], "next0001");
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "next0001", "gameId": "next0001", "fullId": "next0001abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "ai", "speed": "rapid", "rated": false, "status": {"id": 20, "name": "started"},
        "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": null, "username": "A.I. level 4", "ai": 4},
        "compat": {"bot": false, "board": true},
    }}));
    frontend.read_until("the second game announced", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStarted" && reply["game_id"] == "next0001")
    });
    lichess.route_raw(AI, 504, "<html>504 Gateway Time-out</html>".into(), &[("content-type", "text/html")]);
    lichess.release(AI);
    // The first request's search runs its 5 seconds and finds nothing.
    let released = Instant::now();
    while released.elapsed() < Duration::from_secs(7) && !lichess.requests().iter().any(|request| request == ABORT) {
        std::thread::sleep(Duration::from_millis(100));
    }
    assert!(!lichess.requests().iter().any(|request| request == ABORT), "{:#?}", lichess.requests());
    assert_eq!(lichess.requests().iter().filter(|request| *request == AI).count(), 2, "{:#?}", lichess.requests());
}

/// A game against Stockfish: created from New game, then a takeback goes
/// straight to Lichess (the AI accepts at once) while a draw offer, which
/// Lichess drops for AI games, is refused on the tablet.
#[cfg(feature = "test-endpoint")]
fn a_computer_game_takes_back_but_offers_no_draw() {
    let (lichess, mut frontend) = signed_in("stockfish");
    lichess.route("POST /api/challenge/ai", 201, json!({"id": "g1", "variant": {"key": "standard"}}));
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 69}));
    let replies = frontend.read_until("the computer game", |replies| has_type(replies, "ComputerGameCreated"));
    let created = replies.iter().find(|reply| reply["type"] == "ComputerGameCreated").unwrap();
    assert_eq!(created["game_id"], "g1");
    assert_eq!(created["request_id"], 69);
    lichess.wait_for_request("POST /api/challenge/ai");

    let mut board = resume(&lichess, &mut frontend, &["e2e4", "e7e5"], json!({"aiLevel": 4}));
    assert_eq!(board.last["can_offer_takeback"], true, "{}", board.last);
    assert_eq!(board.last["can_offer_draw"], false, "{}", board.last);

    // The move endpoint names no ply, so a takeback waits for a move being
    // sent, and a move for a takeback, rather than land on the other's board.
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.hold(MOVE);
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 66,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 67,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the takeback during the move", |replies| answered(replies, 67));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 67)).unwrap();
    assert_eq!((&refusal["type"], &refusal["message"]), (&json!("GameActionFailed"), &json!("Wait for your move to be sent.")), "{refusal}");
    lichess.release(MOVE);
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "started", None));
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3", "b8c6"], "started", None));
    board.read(&mut frontend, "the computer's reply", 4);

    const TAKEBACK: &str = "POST /api/board/game/g1/takeback/true";
    lichess.route(TAKEBACK, 200, json!({"ok": true}));
    lichess.hold(TAKEBACK);
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 70,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(TAKEBACK);
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 68,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the move during the takeback", |replies| answered(replies, 68));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 68)).unwrap();
    assert_eq!((&refusal["type"], &refusal["reason"]), (&json!("MoveRejected"), &json!("Wait for the takeback to be sent.")), "{refusal}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/f1c4")), "{:#?}", lichess.requests());
    lichess.release(TAKEBACK);
    // Lichess answers before its round goes back (BotPlayer.setTakeback), so
    // until the board shows the takeback a move still waits.
    let replies = frontend.read_until("the answered takeback", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameActionCompleted" && reply["request_id"] == 70)
    });
    board.others.extend(replies);
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 72,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the move before the takeback shows", |replies| answered(replies, 72));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 72)).unwrap();
    assert_eq!((&refusal["type"], &refusal["reason"]), (&json!("MoveRejected"), &json!("Wait for the takeback to reach the board.")), "{refusal}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/f1c4")), "{:#?}", lichess.requests());
    // Lichess rewinds both moves, since it is our turn.
    lichess.push(GAME, game_state(&["e2e4", "e7e5"], "started", None));
    board.read(&mut frontend, "the board after the takeback", 2);
    assert_eq!(board.last["legal_moves"].as_array().unwrap().len(), 29);

    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "offer", "request_id": 71,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the refused draw offer", |replies| answered(replies, 71));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 71)).unwrap();
    assert_eq!(refusal["type"], "GameActionFailed", "{refusal}");
    let replies: Vec<&Value> = board.others.iter().chain(&replies).collect();
    assert!(!replies.iter().any(|reply| reply["type"] == "GameActionFailed" && reply["request_id"] == 70), "the takeback went through");
    assert!(!lichess.requests().iter().any(|request| request.contains("/draw/")), "no draw offer reached Lichess");

    // The rewind can reach the board before Lichess's answer does: once
    // answered, the takeback already shows and a move goes at once.
    lichess.hold(TAKEBACK);
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 73,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let deadline = Instant::now() + Duration::from_secs(10);
    while lichess.requests().iter().filter(|request| request.as_str() == TAKEBACK).count() < 2 {
        assert!(Instant::now() < deadline, "no second takeback: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.push(GAME, game_state(&[], "started", None));
    board.read(&mut frontend, "the rewind before the answer", 0);
    lichess.release(TAKEBACK);
    let replies = frontend.read_until("the second answered takeback", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameActionCompleted" && reply["request_id"] == 73)
    });
    board.others.extend(replies);
    const OPENING: &str = "POST /api/board/game/g1/move/d2d4";
    lichess.route(OPENING, 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "d2", "to": "d4", "request_id": 74,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(OPENING);
    lichess.push(GAME, game_state(&["d2d4"], "started", None));
    lichess.push(GAME, game_state(&["d2d4", "d7d5"], "started", None));
    board.read(&mut frontend, "the computer's answer to d4", 2);

    // The connection drops once the takeback is out: Lichess may have taken
    // it, so the failure says the outcome is unknown and moves still wait.
    lichess.hang_up(TAKEBACK);
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 75,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the lost takeback", |replies| answered(replies, 75));
    let lost = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 75)).unwrap();
    assert_eq!((&lost["type"], &lost["outcome_unknown"]), (&json!("GameActionFailed"), &json!(true)), "{lost}");
    assert_eq!(lichess.requests().iter().filter(|request| request.as_str() == TAKEBACK).count(), 3, "not sent twice");
    frontend.send(json!({
        "type": "MakeMove", "from": "c2", "to": "c4", "request_id": 76,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the move after the lost takeback", |replies| answered(replies, 76));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 76)).unwrap();
    assert_eq!(refusal["reason"], "Wait for the takeback to reach the board.", "{refusal}");
}

/// The answer to accepting a challenge is lost. Where the game started (the
/// account stream announces it), the accept counts, rather than leave a
/// retry to find the challenge gone. Where nothing is announced, Lichess's
/// status of the challenge settles it: accepted counts too, still open fails.
#[cfg(feature = "test-endpoint")]
fn an_accept_whose_answer_was_lost_is_settled() {
    let (lichess, mut frontend) = signed_in("lost-accept");
    let challenge = |id: &str| json!({
        "id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "finalColor": "white", "perf": {"name": "Rapid"}, "direction": "in",
    });
    let ids = ["la000001", "la000002", "la000003"];
    lichess.route("GET /api/challenge", 200, json!({"in": ids.map(challenge), "out": []}));
    for id in ids {
        lichess.push("/api/stream/event", json!({"type": "challenge", "challenge": challenge(id)}));
        lichess.hang_up(&format!("POST /api/challenge/{id}/accept"));
    }
    frontend.read_until("the challenges on Home", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply["challenges"].as_array().is_some_and(|list| list.len() == 3))
    });
    let answered = |id: &'static str, request_id: u64| move |reply: &Value| reply["request_id"] == request_id &&
        (reply["type"] == "ChallengeAccepted" || reply["type"] == "ChallengeActionFailed") &&
        (reply["game_id"] == id || reply["challenge_id"] == id);
    // Announced: accepted.
    frontend.send(json!({"type": "AcceptChallenge", "id": ids[0], "request_id": 9330}));
    lichess.wait_for_request(&format!("POST /api/challenge/{}/accept", ids[0]));
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": ids[0], "gameId": ids[0], "fullId": "la000001abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "friend", "speed": "rapid", "rated": false, "status": {"id": 20, "name": "started"},
        "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let replies = frontend.read_until("the announced accept", |replies| replies.iter().any(answered(ids[0], 9330)));
    assert_eq!(replies.into_iter().find(answered(ids[0], 9330)).unwrap()["type"], "ChallengeAccepted");
    // Not announced, but Lichess shows it accepted: accepted.
    lichess.route(&format!("GET /api/challenge/{}/show", ids[1]), 200, json!({"id": ids[1], "status": "accepted"}));
    frontend.send(json!({"type": "AcceptChallenge", "id": ids[1], "request_id": 9331}));
    let replies = frontend.read_until("the accept Lichess shows", |replies| replies.iter().any(answered(ids[1], 9331)));
    assert_eq!(replies.into_iter().find(answered(ids[1], 9331)).unwrap()["type"], "ChallengeAccepted");
    // Still open on Lichess: the accept failed.
    lichess.route(&format!("GET /api/challenge/{}/show", ids[2]), 200, json!({"id": ids[2], "status": "created"}));
    frontend.send(json!({"type": "AcceptChallenge", "id": ids[2], "request_id": 9332}));
    let replies = frontend.read_until("the accept that did not go", |replies| replies.iter().any(answered(ids[2], 9332)));
    assert_eq!(replies.into_iter().find(answered(ids[2], 9332)).unwrap()["type"], "ChallengeActionFailed");
    drop((frontend, lichess));
}

/// A friend's challenge arrives on the account stream; the player accepts it
/// from Home and the game starts.
#[cfg(feature = "test-endpoint")]
fn an_incoming_challenge_is_accepted_and_starts_a_game() {
    let (lichess, mut frontend) = signed_in("challenge");
    let challenge = json!({
        "id": "c1", "url": "https://lichess.org/c1", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "finalColor": "white", "perf": {"name": "Rapid"}, "direction": "in",
        "rules": ["noAbort", "noEarlyDraw"],
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge.clone()], "out": []}));
    lichess.push("/api/stream/event", json!({"type": "challenge", "challenge": challenge}));
    let replies = frontend.read_until("the challenge on Home", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply["challenges"].as_array().is_some_and(|list| !list.is_empty()))
    });
    let pending = replies.iter().rev().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!(pending["challenges"][0]["id"], "c1", "{pending}");
    assert!(!pending.to_string().contains("https://"), "no links on screen: {pending}");

    lichess.route("POST /api/challenge/c1/accept", 200, json!({"ok": true}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "c1", "request_id": 80}));
    lichess.wait_for_request("POST /api/challenge/c1/accept");
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "c1", "gameId": "c1", "fullId": "c1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "source": "friend", "speed": "rapid", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let replies = frontend.read_until("the accepted challenge and its game", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeAccepted" && reply["request_id"] == 80) &&
            has_type(replies, "GameStarted")
    });
    let accepted = replies.iter().find(|reply| reply["type"] == "ChallengeAccepted").unwrap();
    assert_eq!(accepted["game_id"], "c1", "{accepted}");
    let started = replies.iter().find(|reply| reply["type"] == "GameStarted").unwrap();
    assert_eq!(started["game_id"], "c1", "{started}");
    assert_eq!(started["board_supported"], true, "{started}");
    assert_eq!(started["color"], "white", "{started}");
    let accepts = lichess.requests().iter().filter(|request| request.contains("/accept")).count();
    assert_eq!(accepts, 1, "accepted once: {:#?}", lichess.requests());

    // gameFull leaves the challenge's rules out; the board keeps them from the
    // challenge: no abort, and so no resign, until both players have moved.
    let mut full = game_full(&[], human());
    full["id"] = json!("c1");
    lichess.stream("/api/board/game/stream/c1");
    frontend.send(json!({"type": "ResumeGame", "game_id": "c1"}));
    lichess.push("/api/board/game/stream/c1", full);
    let board_after = |frontend: &mut Frontend, what: &str, move_count: usize| {
        let is_board = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "c1"
            && reply["fen"].as_str().is_some_and(|fen| fen.ends_with(if move_count == 0 { " 0 1" } else { " 2" }));
        let replies = frontend.read_until(what, |replies| replies.iter().any(is_board));
        replies.into_iter().rfind(is_board).unwrap()
    };
    let board = board_after(&mut frontend, "the ruled board", 0);
    assert_eq!((&board["can_abort"], &board["resign_unavailable"]), (&json!(false), &json!(true)), "{board}");
    lichess.push("/api/board/game/stream/c1", game_state(&["e2e4", "e7e5"], "started", None));
    let board = board_after(&mut frontend, "the board both sides moved on", 2);
    assert!(board.get("resign_unavailable").is_none(), "resign once both have moved: {board}");
    assert_eq!(board["can_offer_draw"], false, "no draw before ply 60: {board}");
    // The opponent leaves: Lichess takes a win claim but refuses a draw
    // claim before ply 60, so the board offers only the win and the backend
    // posts no draw claim.
    lichess.push("/api/board/game/stream/c1", game_state(&["e2e4", "e7e5", "g1f3"], "started", None));
    lichess.push("/api/board/game/stream/c1", json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 0}));
    let departed = |reply: &Value| reply["type"] == "OpponentGone" && reply["game_id"] == "c1" && reply["gone"] == true;
    let replies = frontend.read_until("the departure", |replies| replies.iter().any(departed));
    let gone = replies.into_iter().rfind(departed).unwrap();
    assert_eq!((&gone["claim_win_in_seconds"], &gone["draw_claimable"]), (&json!(0), &json!(false)), "{gone}");
    frontend.send(json!({"type": "ClaimDraw", "request_id": 81, "expected_game_id": "c1"}));
    let failed = |reply: &Value| reply["type"] == "GameActionFailed" && reply["request_id"] == 81;
    let replies = frontend.read_until("the refused draw claim", |replies| replies.iter().any(failed));
    let claim = replies.into_iter().find(failed).unwrap();
    assert_eq!(claim["message"], "This game allows no draw until each side has made 30 moves.", "{claim}");
    assert!(!lichess.requests().iter().any(|request| request.contains("claim-draw")), "{:#?}", lichess.requests());
}

/// A game's own stream names an arena but never a Swiss (BotJsonView.gameFull
/// has tournamentId only), so a board opened before the account stream
/// announces the game, as from Home's cache just after start-up, takes the
/// Swiss from that announcement: no abort, and Swiss rules from then on.
#[cfg(feature = "test-endpoint")]
fn a_late_swiss_announcement_reaches_the_open_board() {
    let (lichess, mut frontend, board) = signed_in_board("late-swiss", &[], human());
    assert!(board.last.get("paired_event").is_none(), "{}", board.last);
    assert_eq!(board.last["can_abort"], true, "{}", board.last);
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "source": "swiss", "swissId": "s1", "speed": "rapid", "rated": true,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let is_swiss = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "g1" && reply["paired_event"] == "swiss";
    let replies = frontend.read_until("the board's Swiss", |replies| replies.iter().any(is_swiss));
    let swiss = replies.iter().rfind(|reply| is_swiss(reply)).unwrap();
    assert_eq!(swiss["can_abort"], false, "a Swiss allows no abort: {swiss}");
    lichess.push(GAME, game_state(&["e2e4"], "started", None));
    let replies = frontend.read_until("the next board", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["fen"].as_str().is_some_and(|fen| fen.contains(" b ")))
    });
    let next = replies.iter().rfind(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(next["paired_event"], "swiss", "the session keeps it: {next}");
}

/// lila keeps only the last 32 announcements of the account stream's connect
/// burst, which leads with clock games, so an account with many games may
/// never hear of the open board's: Home's read of the playing list, which
/// names every game's source, tells the board instead.
#[cfg(feature = "test-endpoint")]
fn a_listed_swiss_reaches_the_open_board_unannounced() {
    let (lichess, mut frontend, board) = signed_in_board("listed-swiss", &[], human());
    assert!(board.last.get("paired_event").is_none(), "{}", board.last);
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": [{
        "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "perf": "rapid", "speed": "rapid", "rated": true,
        "secondsLeft": 600, "source": "swiss", "swissId": "s1", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }]}));
    frontend.send(json!({"type": "RequestHome", "request_id": 9330}));
    let is_swiss = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "g1" && reply["paired_event"] == "swiss";
    let replies = frontend.read_until("the listed Swiss on the board", |replies| replies.iter().any(is_swiss));
    let swiss = replies.iter().rfind(|reply| is_swiss(reply)).unwrap();
    assert_eq!(swiss["can_abort"], false, "a Swiss allows no abort: {swiss}");
}

/// Nor does a game's own stream name a seek (gameFull has no source): a board
/// opened before the account stream announces a lobby game still offers a
/// new opponent when it ends.
#[cfg(feature = "test-endpoint")]
fn a_late_seek_announcement_offers_a_new_opponent() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, _board) = signed_in_board("late-seek", &moves, human());
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "hasMoved": true, "isMyTurn": true, "lastMove": "e7e5", "source": "lobby", "speed": "rapid", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 590,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    frontend.read_until("the announced game", |replies| has_type(replies, "HomeGameUpdated") || has_type(replies, "GameStarted"));
    lichess.push(GAME, game_state(&moves, "resign", Some("black")));
    let finished = |reply: &Value| reply["type"] == "BoardState" && reply["outcome"].is_object();
    let replies = frontend.read_until("the resigned game", |replies| replies.iter().any(finished));
    let resigned = replies.into_iter().rfind(finished).unwrap();
    assert_eq!(resigned["rematch"]["new_opponent"], true, "{resigned}");
}

/// Unannounced (see a_listed_swiss_reaches_the_open_board_unannounced), a
/// lobby game listed by Home's read still offers a new opponent at the end.
#[cfg(feature = "test-endpoint")]
fn a_listed_seek_game_offers_a_new_opponent_unannounced() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, _board) = signed_in_board("listed-seek", &moves, human());
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": [{
        "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "hasMoved": true, "isMyTurn": true, "lastMove": "e7e5", "perf": "rapid", "speed": "rapid", "rated": false,
        "secondsLeft": 590, "source": "lobby", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }]}));
    frontend.send(json!({"type": "RequestHome", "request_id": 9331}));
    frontend.read_until("the listed game", |replies| {
        replies.iter().any(|reply| reply["type"] == "HomeState" && reply["request_id"] == 9331)
    });
    lichess.push(GAME, game_state(&moves, "resign", Some("black")));
    let finished = |reply: &Value| reply["type"] == "BoardState" && reply["outcome"].is_object();
    let replies = frontend.read_until("the resigned game", |replies| replies.iter().any(finished));
    let resigned = replies.into_iter().rfind(finished).unwrap();
    assert_eq!(resigned["rematch"]["new_opponent"], true, "{resigned}");
}

/// Lichess rate-limits a move. The player is told to wait, for at least the
/// minute Lichess asks of clients or longer if Lichess names a longer wait,
/// and a second try is refused on the tablet instead of being posted again.
#[cfg(feature = "test-endpoint")]
fn a_rate_limited_move_says_to_wait_and_is_not_retried() {
    let (lichess, mut frontend, board) = signed_in_board("rate-limited", &["e2e4", "e7e5"], human());
    lichess.route_with_headers("POST /api/board/game/g1/move/g1f3", 429, json!({"error": "Too many requests"}), &[("retry-after", "120")]);
    let mut waits = Vec::new();
    for request_id in [90, 91] {
        frontend.send(json!({
            "type": "MakeMove", "from": "g1", "to": "f3", "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
        let is_refusal = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the rate-limit refusal", |replies| replies.iter().any(is_refusal));
        let refusal = replies.iter().find(|reply| is_refusal(reply)).unwrap();
        assert_eq!(refusal["reason"], "Lichess is limiting moves. Wait before trying again.", "{refusal}");
        waits.push(refusal["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {refusal}")));
    }
    assert!((110_000..=120_000).contains(&waits[0]), "Lichess's longer wait wins: {waits:?}");
    assert!(waits[1] <= waits[0] && waits[1] > 100_000, "the second try reports what is left: {waits:?}");
    let posted = lichess.requests().iter().filter(|request| request.contains("/move/")).count();
    assert_eq!(posted, 1, "the wait is kept on the tablet: {:#?}", lichess.requests());

    // Game actions have their own wait: a rate-limited resignation is Lichess's
    // refusal, and a second one is held on the tablet, marked as held.
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    lichess.route_with_headers(RESIGN, 429, json!({"error": "Too many requests"}), &[("retry-after", "90")]);
    let mut refusals = Vec::new();
    for request_id in [92, 93] {
        frontend.send(json!({"type": "Resign", "request_id": request_id, "expected_game_id": "g1"}));
        let failed = |reply: &Value| reply["type"] == "GameActionFailed" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the rate-limited resignation", |replies| replies.iter().any(failed));
        let refusal = replies.into_iter().find(failed).unwrap();
        assert_eq!(refusal["message"], "Lichess is limiting game actions. Wait before trying again.", "{refusal}");
        assert!(refusal["retry_after_ms"].as_u64().is_some_and(|wait| wait > 80_000), "{refusal}");
        refusals.push(refusal);
    }
    assert!(refusals[0].get("held").is_none(), "Lichess refused the first: {}", refusals[0]);
    assert_eq!(refusals[1]["held"], true, "the tablet held the second: {}", refusals[1]);
    assert_eq!(lichess.requests().iter().filter(|request| *request == RESIGN).count(), 1, "{:#?}", lichess.requests());

    // The tablet sleeps through both waits, which count the time asleep:
    // the move goes at the wake.
    lichess.route("POST /api/board/game/g1/move/g1f3", 200, json!({"ok": true}));
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 125_000}));
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 94,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let answered = |reply: &Value| reply["type"] == "MoveSubmitted" || (reply["type"] == "MoveRejected" && reply["request_id"] == 94);
    let replies = frontend.read_until("the move after the sleep", |replies| replies.iter().any(answered));
    let answer = replies.into_iter().find(answered).unwrap();
    assert_eq!(answer["type"], "MoveSubmitted", "{answer}");
    lichess.wait_for_request("POST /api/board/game/g1/move/g1f3");
    assert_eq!(lichess.requests().iter().filter(|request| request.contains("/move/")).count(), 2, "{:#?}", lichess.requests());
}

/// A real-time seek stays open at Lichess while the tablet waits. One is
/// matched: the game starts from the lobby and Lichess ends the seek. The next
/// is cancelled: the router hangs up, which is how Lichess withdraws a seek.
/// A correspondence seek is answered at once with its id, and one already
/// posted still reports after a cancel and a reload.
#[cfg(feature = "test-endpoint")]
fn a_seek_is_matched_and_a_cancelled_seek_is_withdrawn() {
    const SEEK: &str = "POST /api/board/seek";
    let (lichess, mut frontend) = signed_in("seek");
    lichess.stream(SEEK);
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 100}));
    frontend.read_until("the posted seek", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 100)
    });
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "s1", "gameId": "s1", "fullId": "s1abcd", "color": "black", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": false, "lastMove": "", "source": "lobby", "speed": "rapid", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let replies = frontend.read_until("the matched game", |replies| has_type(replies, "GameStarted"));
    let started = replies.iter().find(|reply| reply["type"] == "GameStarted").unwrap();
    assert_eq!(started["game_id"], "s1", "{started}");
    assert_eq!(started["from_realtime_lobby"], true, "a lobby game opens without a Resume tap: {started}");
    assert_eq!(started["from_lobby"], true, "{started}");
    assert_eq!(started["color"], "black", "{started}");
    lichess.close(SEEK);
    frontend.read_until("the ended seek", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekEnded" && reply["request_id"] == 100)
    });
    let refused_seek = |frontend: &mut Frontend, request_id: u32| {
        lichess.end_stream(SEEK, 429, json!({"error": "Please only run 1 request(s) at a time"}));
        frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": request_id}));
        let failed = |reply: &Value| reply["type"] == "SeekFailed" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the refused seek", |replies| replies.iter().any(failed));
        lichess.stream(SEEK);
        replies.into_iter().find(failed).unwrap()["message"].as_str().unwrap().to_owned()
    };
    // Lichess ended that seek itself, so an open one is another app's.
    assert_eq!(refused_seek(&mut frontend, 1001),
        "This account already has a seek open, perhaps in another app. Try again once it ends.");

    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 101}));
    frontend.read_until("the second seek", |replies| {
        replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 101)
    });
    // The hang-up shows at lila only at its next write, while a pool can
    // still pair the seek: it is cancelled as well.
    const CANCEL_SEEK: &str = "DELETE /api/board/seek";
    lichess.route(CANCEL_SEEK, 204, json!({}));
    lichess.hold_next(CANCEL_SEEK);
    frontend.send(json!({"type": "CancelMatch", "request_id": 101}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while lichess.requests().iter().filter(|request| *request == &format!("CLOSED {SEEK}")).count() < 1 {
        assert!(Instant::now() < deadline, "the cancelled seek was never hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.wait_for_request(CANCEL_SEEK);
    let settle = Instant::now() + Duration::from_millis(300);
    // SeekScreen clears its wait itself; the cancel needs no answer, and no failure follows.
    let replies = frontend.read_until("the cancel to settle", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "SeekFailed") && !has_type(&replies, "ErrorMsg"), "{replies:#?}");
    let seeks = || lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count();
    assert_eq!(seeks(), 3, "each seek posted once: {:#?}", lichess.requests());
    // lila cancels the account's seek whatever it is: the next waits until
    // the cancel is answered. lila frees its one seek per account once it
    // sees the hang-up, which can lag: a seek posted then is told so.
    lichess.end_stream(SEEK, 429, json!({"error": "Please only run 1 request(s) at a time"}));
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 1011}));
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(seeks(), 3, "posted before the cancel was answered: {:#?}", lichess.requests());
    // Left while it waits for that cancel: nobody would take it, so it is
    // never posted.
    frontend.send(json!({"type": "CancelMatch", "request_id": 1011}));
    std::thread::sleep(Duration::from_millis(200));
    lichess.release(CANCEL_SEEK);
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(seeks(), 3, "a seek left waiting was posted: {:#?}", lichess.requests());
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 1012}));
    let failed = |reply: &Value| reply["type"] == "SeekFailed" && reply["request_id"] == 1012;
    let replies = frontend.read_until("the refused seek", |replies| replies.iter().any(failed));
    lichess.stream(SEEK);
    assert_eq!(replies.into_iter().find(failed).unwrap()["message"], "Lichess is still closing your last seek. Try again in a few seconds.");
    // The seek Lichess ended itself was not cancelled.
    assert_eq!(lichess.requests().iter().filter(|request| *request == CANCEL_SEEK).count(), 1, "{:#?}", lichess.requests());

    // A correspondence seek is not held open: Lichess answers with its id.
    // A day count Lichess does not offer is refused on the tablet.
    lichess.end_stream(SEEK, 200, json!({"id": "cs1"}));
    frontend.send(json!({"type": "CreateSeek", "days": 4, "rated": false, "color": "random", "request_id": 102}));
    let failed = |reply: &Value| reply["type"] == "SeekFailed" && reply["request_id"] == 102;
    let replies = frontend.read_until("the refused days", |replies| replies.iter().any(failed));
    assert_eq!(replies.iter().find(|reply| failed(reply)).unwrap()["message"], "Choose 1, 2, 3, 5, 7, 10 or 14 days per move.");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count(), 4, "{:#?}", lichess.requests());
    frontend.send(json!({"type": "CreateSeek", "days": 3, "rated": true, "color": "random", "rating_range": [1400, 1700], "request_id": 103}));
    let posted = |reply: &Value| reply["type"] == "CorrespondenceSeekPosted" && reply["request_id"] == 103;
    let replies = frontend.read_until("the correspondence seek", |replies| replies.iter().any(posted));
    let seek = replies.iter().find(|reply| posted(reply)).unwrap();
    assert_eq!((&seek["seek_id"], &seek["days"]), (&json!("cs1"), &json!(3)), "{seek}");
    assert!(!has_type(&replies, "SeekCreated"), "nothing waits on a correspondence seek: {replies:#?}");

    // Lichess cannot withdraw a correspondence seek, so one already posted
    // still reports after a cancel and a reload, for Home to say it is out.
    lichess.route(SEEK, 200, json!({"id": "cs2"}));
    lichess.hold(SEEK);
    let posted_seeks = || lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count();
    let before = posted_seeks();
    frontend.send(json!({"type": "CreateSeek", "days": 5, "rated": false, "color": "random", "request_id": 104}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while posted_seeks() == before {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    frontend.send(json!({"type": "CancelMatch", "request_id": 104}));
    frontend.send(json!({"type": "CancelMatch"}));
    // The reloaded screen never sent that id: right after the sign-in, which
    // resets its seek memory, it is told the post is still out.
    frontend.send_raw(NEW_COORDINATOR, "");
    let announced = |reply: &Value| reply["type"] == "CorrespondenceSeekPosting" && reply["request_id"] == 104;
    let replies = frontend.read_until("the reload while posting", |replies| replies.iter().any(announced));
    let position = |replies: &[Value], test: &dyn Fn(&Value) -> bool| replies.iter().position(test);
    assert!(position(&replies, &|reply| reply["type"] == "TokenVerified") < position(&replies, &announced), "{replies:#?}");
    assert_eq!(replies[position(&replies, &announced).unwrap()]["days"], 5, "{replies:#?}");
    assert!(!has_type(&replies, "CorrespondenceSeekPosted"), "{replies:#?}");
    // The reloaded screen, starting its ids again, cannot post a second game meanwhile.
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "request_id": 105}));
    let replies = frontend.read_until("the refused second game", |replies| answered(replies, 105));
    let refused = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 105)).unwrap();
    assert_eq!((&refused["type"], &refused["message"]),
        (&json!("SeekFailed"), &json!("Another game or link is being created.")), "{refused}");
    lichess.release(SEEK);
    let posted = |reply: &Value| reply["type"] == "CorrespondenceSeekPosted" && reply["request_id"] == 104;
    let replies = frontend.read_until("the seek posted before the cancel", |replies| replies.iter().any(posted));
    let seek = replies.iter().find(|reply| posted(reply)).unwrap();
    assert_eq!((&seek["seek_id"], &seek["days"]), (&json!("cs2"), &json!(5)), "{seek}");
    assert_eq!(posted_seeks(), before + 1, "posted once: {:#?}", lichess.requests());

    // An outcome the closing screen may have missed is repeated, announced
    // first, after the next screen signs in.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the repeated outcome", |replies| replies.iter().any(posted));
    let verified = position(&replies, &|reply| reply["type"] == "TokenVerified");
    let (announcement, outcome) = (position(&replies, &announced), position(&replies, &posted));
    assert!(verified < announcement && announcement < outcome, "{replies:#?}");
    assert_eq!(replies[outcome.unwrap()]["seek_id"], "cs2", "{replies:#?}");
    assert_eq!(posted_seeks(), before + 1, "nothing is posted again: {:#?}", lichess.requests());

    // Someone joins the posted seek: a lobby start, though it waits for Resume.
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "cs2game1", "gameId": "cs2game1", "fullId": "cs2game1abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "lobby", "speed": "correspondence", "rated": false, "secondsLeft": 432_000,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let replies = frontend.read_until("the joined seek", |replies| has_type(replies, "GameStarted"));
    let started = replies.iter().find(|reply| reply["type"] == "GameStarted").unwrap();
    assert_eq!((&started["game_id"], &started["speed"]), (&json!("cs2game1"), &json!("correspondence")), "{started}");
    assert_eq!((&started["from_lobby"], &started["from_realtime_lobby"]), (&json!(true), &json!(false)), "{started}");
    // Before the account's first move Home reads "Your turn", as lila's
    // lobby does; the start still names the seek's days.
    assert_eq!(started["home_game"]["correspondence_seconds_left"], Value::Null, "{started}");
    assert_eq!(started["seconds_left"], 432_000, "{started}");

    // When the poster gets Black, the joiner moves first: the Home row shows
    // no clock, but the start still names the seek's days. A friend's
    // correspondence game was no seek, so names none.
    for (id, source, expected) in [("cs2game2", "lobby", json!(432_000)), ("cs2game3", "friend", Value::Null)] {
        lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
            "id": id, "gameId": id, "fullId": format!("{id}abcd"), "color": "black",
            "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": false,
            "lastMove": "", "source": source, "speed": "correspondence", "rated": false, "secondsLeft": 432_000,
            "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"},
            "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
        }}));
        let is_start = |reply: &Value| reply["type"] == "GameStarted" && reply["game_id"] == id;
        let replies = frontend.read_until("the start as Black", |replies| replies.iter().any(is_start));
        let started = replies.iter().find(|reply| is_start(reply)).unwrap();
        assert_eq!((&started["color"], &started["seconds_left"]), (&json!("black"), &expected), "{started}");
        assert!(started["home_game"].get("correspondence_seconds_left").is_none(), "not the account's turn: {started}");
    }
}

/// Game history pages through the router, with the cursor carried by the
/// frontend between pages. Two games share the page boundary's timestamp, so
/// Lichess sends the earlier one again; it must not be listed twice. A game
/// drawn on time is named from its final position, one drawn by repetition
/// from its moves, and a provisional opponent rating is marked. Then one game's PGN is exported and saved
/// exactly as Lichess sent it.
#[cfg(feature = "test-endpoint")]
fn history_pages_without_repeats_and_exports_pgn_unchanged() {
    const HISTORY: &str = "GET /api/games/user/me";
    let (lichess, mut frontend) = signed_in("history");
    // Newest first; games 19 and 20 (0-based) were created in the same millisecond.
    let created = |index: i64| if index == 20 { 1_700_000_000_000 - 19 * 60_000 } else { 1_700_000_000_000 - index * 60_000 };
    let row = |index: i64| json!({
        "id": format!("hist{index:04}"), "rated": false, "variant": "standard", "speed": "rapid", "status": "mate",
        "createdAt": created(index), "lastMoveAt": created(index) + 600_000, "winner": "white",
        "players": {
            "white": {"user": {"id": "me", "name": "Me"}, "rating": 1500},
            "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500},
        },
        "clock": {"initial": 600, "increment": 0, "totalTime": 600},
    }).to_string();
    // Black flagged against a lone king: a draw, as Lichess names it. A
    // draw by repetition shows in the moves.
    let row = |index: i64| if index == 2 {
        let mut repeated: Value = serde_json::from_str(&row(2)).unwrap();
        repeated["status"] = json!("draw");
        repeated.as_object_mut().unwrap().remove("winner");
        repeated["moves"] = json!("Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 Ng1 Ng8");
        repeated.to_string()
    } else if index != 1 { row(index) } else {
        let mut drawn: Value = serde_json::from_str(&row(1)).unwrap();
        drawn["status"] = json!("outoftime");
        drawn.as_object_mut().unwrap().remove("winner");
        drawn["lastFen"] = json!("8/8/8/4k3/8/8/2q5/K7 b - - 10 60");
        drawn["players"]["black"]["provisional"] = json!(true);
        drawn.to_string()
    };
    let ndjson = |range: std::ops::Range<i64>| range.map(|index| row(index) + "\n").collect::<String>();
    let ndjson_headers = [("content-type", "application/x-ndjson")];
    lichess.route_raw(HISTORY, 200, ndjson(0..21), &ndjson_headers);

    frontend.send(json!({"type": "RequestGameHistory", "request_id": 110}));
    let page = |replies: &[Value], id: u64| replies.iter().find(|reply| reply["type"] == "GameHistory" && reply["request_id"] == id).cloned();
    let replies = frontend.read_until("the first history page", |replies| page(replies, 110).is_some());
    let first = page(&replies, 110).unwrap();
    let ids = |page: &Value| page["games"].as_array().unwrap().iter().map(|game| game["game_id"].as_str().unwrap().to_owned()).collect::<Vec<_>>();
    let first_ids = ids(&first);
    assert_eq!(first_ids.len(), 20, "{first_ids:?}");
    assert_eq!(first_ids[0], "hist0000");
    assert!(first["next_cursor"].is_object(), "there is another page: {first}");
    let drawn = &first["games"][1];
    assert_eq!((&drawn["result"], &drawn["termination"]), (&json!("draw"), &json!("Black ran out of time")), "{drawn}");
    assert_eq!(drawn["opponent_provisional"], true, "{drawn}");
    assert_eq!(first["games"][2]["termination"], "Threefold repetition", "{first}");
    assert!(first["games"][2].get("moves").is_none(), "the moves are not sent on: {first}");
    assert!(first["games"][0].get("opponent_provisional").is_none(), "{first}");
    assert!(lichess.requests().iter().any(|request| {
        request.starts_with(HISTORY) && request.contains("lastFen=true") && request.contains("moves=true")
    }),
        "{:#?}", lichess.requests());

    // Lichess answers "until" with every game before it, the tied one included.
    lichess.route_raw(HISTORY, 200, ndjson(19..25), &ndjson_headers);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 111, "cursor": first["next_cursor"]}));
    let replies = frontend.read_until("the second history page", |replies| page(replies, 111).is_some());
    let second = page(&replies, 111).unwrap();
    let second_ids = ids(&second);
    assert_eq!(second_ids, ["hist0020", "hist0021", "hist0022", "hist0023", "hist0024"], "no repeat across pages");
    assert!(second["next_cursor"].is_null(), "the archive ends here: {second}");
    let reads: Vec<String> = lichess.requests().into_iter().filter(|request| request.starts_with(HISTORY)).collect();
    assert_eq!(reads.len(), 2, "{reads:#?}");
    assert!(reads[1].contains(&format!("until={}", created(19) + 1)), "the second page starts below the boundary: {reads:#?}");

    let pgn = "[Event \"Casual rapid game\"]\n[Site \"https://lichess.org/hist0001\"]\n[Date \"2023.11.14\"]\n\
        [White \"Me\"]\n[Black \"Opp\"]\n[Result \"1-0\"]\n[Variant \"Standard\"]\n[TimeControl \"600+0\"]\n\
        [Termination \"Normal\"]\n[GameId \"hist0001\"]\n\n1. e4 { [%clk 0:10:00] } 1... e5 { [%clk 0:10:00] } 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7# 1-0\n\n\n";
    lichess.route_raw("GET /game/export/hist0001", 200, pgn.to_owned(), &[("content-type", "application/x-chess-pgn")]);
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "hist0001", "request_id": 120}));
    let replies = frontend.read_until("the exported PGN", |replies| {
        replies.iter().any(|reply| reply["request_id"] == 120 && (reply["type"] == "PgnExported" || reply["type"] == "PgnExportFailed"))
    });
    let exported = replies.iter().find(|reply| reply["request_id"] == 120).unwrap();
    assert_eq!(exported["type"], "PgnExported", "{exported}");
    let saved = std::fs::read(exported["path"].as_str().unwrap()).expect("the export is on disk");
    assert_eq!(saved, pgn.as_bytes(), "saved byte for byte");
    // A tablet that cannot write the file says so instead of naming a path.
    let exports = frontend.config_dir().join("exports");
    std::fs::remove_dir_all(&exports).unwrap();
    std::fs::write(&exports, "").unwrap();
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "hist0001", "request_id": 121}));
    let replies = frontend.read_until("the unsaved PGN", |replies| answered(replies, 121));
    let unsaved = replies.iter().find(|reply| reply["request_id"] == 121).unwrap();
    assert_eq!((&unsaved["type"], &unsaved["message"]), (&json!("PgnExportFailed"), &json!("Could not save the PGN file.")), "{unsaved}");
    std::fs::remove_file(&exports).unwrap();
}

/// A finished game opens in review: its moves are replayed into positions
/// with clocks and Lichess's analysis, and positions get cloud evaluations,
/// or a plain "unavailable" when Lichess has none. A side line saved in the
/// review is there again when the game is reviewed anew. Evaluations still
/// waiting when the review drops its queue, or when another review replaces
/// it, are never answered.
#[cfg(feature = "test-endpoint")]
fn a_finished_game_opens_in_review_with_cloud_evaluations() {
    let (lichess, mut frontend) = signed_in("review");
    lichess.route("GET /game/export/hist0001", 200, json!({
        "id": "hist0001", "rated": false, "variant": "standard", "speed": "rapid", "status": "mate", "winner": "white",
        "createdAt": 1_700_000_000_000u64,
        "players": {
            "white": {"user": {"id": "me", "name": "Me"}, "rating": 1500, "analysis": {"inaccuracy": 0, "mistake": 0, "blunder": 0, "acpl": 5}},
            "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500, "analysis": {"inaccuracy": 0, "mistake": 0, "blunder": 1, "acpl": 140}},
        },
        "moves": "e4 e5 Qh5 Nc6 Bc4 Nf6 Qxf7#",
        // Centiseconds left after each move.
        "clocks": [60_000, 60_000, 59_000, 58_000, 57_500, 56_000, 57_000],
        "analysis": [{"eval": 30}, {"eval": 25}, {"eval": -40}, {"eval": -30}, {"eval": -35},
            {"mate": 1, "best": "g7g6", "variation": "g6 Qf3 Nf6",
             "judgment": {"name": "Blunder", "comment": "Checkmate is now unavoidable."}}, {"mate": 0}],
        "clock": {"initial": 600, "increment": 0, "totalTime": 600},
    }));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": 130}));
    let replies = frontend.read_until("the review", |replies| answered(replies, 130));
    let review = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 130)).unwrap();
    assert_eq!(review["type"], "GameMoves", "{review}");
    assert_eq!(review["moves"], json!(["e4", "e5", "Qh5", "Nc6", "Bc4", "Nf6", "Qxf7#"]));
    assert_eq!(review["fens"].as_array().unwrap().len(), 8, "the start and every move");
    assert_eq!(review["fens"][7], "r1bqkb1r/pppp1Qpp/2n2n2/4p3/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 0 4");
    assert_eq!(review["your_color"], "white");
    assert_eq!(review["archive_outcome"], json!({"result": "win", "termination": "Checkmate"}));
    assert_eq!(review["clock_ms"], json!([600_000, 600_000, 590_000, 580_000, 575_000, 560_000, 570_000]), "centiseconds become ms");
    assert_eq!(review["analysis"][5]["judgment"], "Blunder");
    assert_eq!(review["analysis"][5]["mate_in"], 1);
    assert_eq!(review["analysis"][0]["eval_cp"], 30);
    assert_eq!(review["analysis"][5]["best"], "g7g6");
    assert_eq!(review["analysis"][5]["best_line"], json!(["g6", "Qf3", "Nf6"]), "Lichess's line, replayed");
    assert_eq!(review["archive_analysis"]["acpl"], 5);
    assert_eq!(review["opponent_analysis"]["blunders"], 1, "{review}");

    let fen = "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 3 3";
    lichess.route("GET /api/cloud-eval", 200, json!({
        "fen": fen, "knodes": 50_000, "depth": 40, "pvs": [{"moves": "g7g6 h5f3 g8f6", "cp": 20}],
    }));
    frontend.send(json!({"type": "RequestCloudEvaluation", "fen": fen, "request_id": 131}));
    let replies = frontend.read_until("the cloud evaluation", |replies| answered(replies, 131));
    let cloud = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 131)).unwrap();
    assert_eq!(cloud["type"], "CloudEvaluation", "{cloud}");
    assert_eq!(cloud["requested_fen"], fen);
    assert_eq!(cloud["evaluation"]["best_line"], json!(["g6", "Qf3", "Nf6"]), "the line reads as SAN");
    assert_eq!(cloud["evaluation"]["eval_cp"], 20);
    assert_eq!(cloud["evaluation"]["depth"], 40);
    lichess.route("GET /api/cloud-eval", 404, json!({"error": "No cloud evaluation available for that position"}));
    frontend.send(json!({"type": "RequestCloudEvaluation", "fen": "8/8/8/8/8/2k5/8/K7 w - - 0 1", "request_id": 132}));
    let replies = frontend.read_until("the missing evaluation", |replies| answered(replies, 132));
    let missing = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 132)).unwrap();
    assert_eq!(missing["type"], "CloudEvaluationUnavailable", "no evaluation is not a failure: {missing}");

    // A side line after 1.e4 e5, saved for this game and found again when the
    // review is opened anew. Saving before loading would overwrite lines on
    // disk the screen has not seen, so it is refused.
    let after_e5 = review["fens"][2].clone();
    let line = json!({"positions": [{"ply": 2, "fen": after_e5, "nodes": [
        {"parent": null, "san": "Nf3", "fen": "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"},
        {"parent": 0, "san": "Nc6", "fen": "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"},
    ]}]});
    let saved = |frontend: &mut Frontend, request_id: u32, variations: &Value| {
        frontend.send(json!({"type": "SaveReviewVariations", "review_id": 130, "request_id": request_id, "variations": variations}));
        let replies = frontend.read_until("a variation save", |replies| {
            replies.iter().any(|reply| reply["request_id"] == request_id && reply["type"].as_str().is_some_and(|kind| kind.starts_with("ReviewVariationsSave")))
        });
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let early = saved(&mut frontend, 133, &line);
    assert_eq!(early["type"], "ReviewVariationsSaveFailed", "{early}");
    assert_eq!(early["message"], "Reload the review before saving variations.", "{early}");
    let loaded = |frontend: &mut Frontend, review_id: u32| {
        frontend.send(json!({"type": "RequestReviewVariations", "review_id": review_id}));
        let replies = frontend.read_until("the saved variations", |replies| {
            replies.iter().any(|reply| reply["type"] == "ReviewVariations" && reply["review_id"] == review_id)
        });
        replies.into_iter().find(|reply| reply["type"] == "ReviewVariations").unwrap()["variations"].clone()
    };
    assert_eq!(loaded(&mut frontend, 130), json!({"positions": []}), "none saved yet");
    assert_eq!(saved(&mut frontend, 134, &line)["type"], "ReviewVariationsSaved");
    let mut illegal = line.clone();
    illegal["positions"][0]["nodes"][1]["san"] = json!("Ke3");
    let refused = saved(&mut frontend, 135, &illegal);
    assert_eq!(refused["type"], "ReviewVariationsSaveFailed", "an illegal move is not saved: {refused}");
    assert_eq!(refused["message"], "Could not save variations.", "not reported as full: {refused}");
    let files = std::fs::read_dir(frontend.config_dir().join("review-variations-v1")).unwrap()
        .map(|entry| entry.unwrap().file_name().into_string().unwrap()).collect::<Vec<_>>();
    assert_eq!(files.len(), 1, "{files:?}");
    let hashed = files[0].strip_suffix(".json").is_some_and(|name| name.len() == 64 && name.bytes().all(|byte| byte.is_ascii_hexdigit()));
    assert!(hashed, "a hashed name, with no game or account names on disk: {files:?}");

    frontend.send(json!({"type": "CancelGameReview", "request_id": 130, "retain_archive": false}));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": 136}));
    frontend.read_until("the review again", |replies| answered(replies, 136));
    assert_eq!(loaded(&mut frontend, 136), line, "the saved line, not the refused one");

    // Evaluations for the open review queue behind a slow answer, up to a
    // full queue. A cancel for another review leaves them be; closing the
    // review's queue hangs up and drops them unanswered. One for a review
    // that is not open is never sent.
    const CLOUD: &str = "/api/cloud-eval";
    let cloud_reads = || lichess.requests().iter().filter(|request| request.starts_with(&format!("GET {CLOUD}?"))).count();
    let evaluate = |frontend: &Frontend, request_id: u32, review_id: u32| {
        frontend.send(json!({"type": "RequestCloudEvaluation", "fen": fen, "request_id": request_id, "review_id": review_id}));
    };
    let settle = |frontend: &mut Frontend, what: &str| {
        let until = Instant::now() + Duration::from_millis(400);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    let asked = cloud_reads();
    evaluate(&frontend, 137, 999);
    let replies = settle(&mut frontend, "an evaluation for a closed review");
    assert!(!replies.iter().any(|reply| reply["request_id"] == 137), "{replies:#?}");
    assert_eq!(cloud_reads(), asked, "{:#?}", lichess.requests());
    lichess.stream(CLOUD);
    evaluate(&frontend, 138, 136);
    evaluate(&frontend, 139, 136);
    // Earlier evaluations are on record too, so wait for this one's read.
    let deadline = Instant::now() + Duration::from_secs(5);
    while cloud_reads() == asked {
        assert!(Instant::now() < deadline, "the slow evaluation was never read: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    // Four wait behind the slow one; a fifth is refused rather than queued.
    for request_id in 141..=144 {
        evaluate(&frontend, request_id, 136);
    }
    let replies = frontend.read_until("the full queue", |replies| answered(replies, 144));
    let busy = replies.iter().find(|reply| reply["request_id"] == 144).unwrap();
    assert_eq!((&busy["type"], &busy["message"]),
        (&json!("CloudEvaluationFailed"), &json!("Cloud evaluation is busy. Try again shortly.")), "{busy}");
    let queued = |reply: &Value| [138, 139, 141, 142, 143].contains(&reply["request_id"].as_u64().unwrap_or(0));
    assert!(!replies.iter().any(queued), "{replies:#?}");
    frontend.send(json!({"type": "CancelCloudEvaluations", "review_id": 999}));
    let replies = settle(&mut frontend, "a cancel for another review");
    assert!(!lichess.requests().contains(&format!("CLOSED GET {CLOUD}")), "{:#?}", lichess.requests());
    assert!(!replies.iter().any(queued), "{replies:#?}");
    frontend.send(json!({"type": "CancelCloudEvaluations", "review_id": 136}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !lichess.requests().contains(&format!("CLOSED GET {CLOUD}")) {
        assert!(Instant::now() < deadline, "the slow evaluation was never hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let replies = settle(&mut frontend, "the cancelled evaluations");
    assert!(!replies.iter().any(queued), "{replies:#?}");
    assert_eq!(cloud_reads(), asked + 1, "the queued evaluations are dropped, not sent: {:#?}", lichess.requests());
    lichess.end_stream(CLOUD, 200, json!({"fen": fen, "knodes": 50_000, "depth": 38, "pvs": [{"moves": "g8f6", "cp": 15}]}));
    evaluate(&frontend, 140, 136);
    let replies = frontend.read_until("an evaluation after the cancel", |replies| answered(replies, 140));
    let cloud = replies.iter().find(|reply| reply["request_id"] == 140).unwrap();
    assert_eq!((&cloud["type"], &cloud["evaluation"]["best_line"]), (&json!("CloudEvaluation"), &json!(["Nf6"])), "{cloud}");

    // A new review replaces the open one without a cancel: its queue hangs
    // up too, and what waited in it is never sent or answered.
    let hung_up = || lichess.requests().iter().filter(|request| **request == format!("CLOSED GET {CLOUD}")).count();
    let (asked, closed) = (cloud_reads(), hung_up());
    lichess.stream(CLOUD);
    evaluate(&frontend, 145, 136);
    evaluate(&frontend, 146, 136);
    let deadline = Instant::now() + Duration::from_secs(5);
    while cloud_reads() == asked {
        assert!(Instant::now() < deadline, "the slow evaluation was never read: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": 147}));
    let replies = frontend.read_until("the replacing review", |replies| answered(replies, 147));
    let deadline = Instant::now() + Duration::from_secs(5);
    while hung_up() == closed {
        assert!(Instant::now() < deadline, "the replaced review's evaluation was never hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let later = settle(&mut frontend, "the replaced review's evaluations");
    let stale = |reply: &Value| [145, 146].contains(&reply["request_id"].as_u64().unwrap_or(0));
    assert!(!replies.iter().chain(&later).any(stale), "{replies:#?} {later:#?}");
    assert_eq!(cloud_reads(), asked + 1, "the queued evaluation is dropped, not sent: {:#?}", lichess.requests());
}

/// Lichess limits player chat (a 429): the preset is not sent, and the
/// presets wait out the minute Lichess asks of any rate-limited client
/// instead of posting into it. The minute is staged as a sleep; after it a
/// preset posts again.
#[cfg(feature = "test-endpoint")]
fn a_chat_limit_holds_the_presets_until_it_runs() {
    const CHAT: &str = "POST /api/board/game/g1/chat";
    let (lichess, mut frontend, _board) = signed_in_board("chat-limit", &["e2e4"], human());
    lichess.route(CHAT, 429, json!({"error": "Too many requests"}));
    let failed = |text: &'static str| move |reply: &Value| reply["type"] == "ChatFailed" && reply["text"] == text;
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    let replies = frontend.read_until("the limited preset", |replies| replies.iter().any(failed("Good luck")));
    let limited = replies.into_iter().find(failed("Good luck")).unwrap();
    assert_eq!(limited["message"], "Lichess is limiting chat. Wait before trying again.", "{limited}");
    assert!(limited["retry_after_ms"].as_u64().is_some_and(|wait| (59_000..=60_000).contains(&wait)), "{limited}");
    lichess.route(CHAT, 200, json!({"ok": true}));
    let posts = || lichess.requests().iter().filter(|request| *request == CHAT).count();
    // The same preset and another one alike are held on the tablet.
    for text in ["Good luck", "Have fun!"] {
        frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": text}));
        let replies = frontend.read_until("the held preset", |replies| replies.iter().any(failed(text)));
        let held = replies.into_iter().find(failed(text)).unwrap();
        assert_eq!(held["message"], "Lichess is limiting chat. Wait before trying again.", "{held}");
        assert!(held["retry_after_ms"].as_u64().is_some_and(|wait| wait <= 60_000), "{held}");
    }
    assert_eq!(posts(), 1, "{:#?}", lichess.requests());
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 61_000}));
    std::thread::sleep(Duration::from_millis(300));
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    frontend.read_until("the preset after the wait", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChatSent" && reply["text"] == "Good luck")
    });
    assert_eq!(posts(), 2, "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess limits each user's chat: a limit one account met does not hold
/// another account's presets once it signs in on the tablet.
#[cfg(feature = "test-endpoint")]
fn a_chat_limit_stays_with_its_account() {
    const CHAT: &str = "POST /api/board/game/g1/chat";
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, _board) = signed_in_board("chat-limit-switch", &moves, human());
    lichess.route(CHAT, 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    frontend.read_until("the limited preset", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChatFailed" && reply["retry_after_ms"].is_u64())
    });
    lichess.route(CHAT, 200, json!({"ok": true}));
    switch_to_other_account(&lichess, &mut frontend, 9260);
    resume_as_other_account(&lichess, &mut frontend, &moves);
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    let answered = |reply: &Value| matches!(reply["type"].as_str(), Some("ChatSent" | "ChatFailed")) && reply["text"] == "Good luck";
    let replies = frontend.read_until("the other account's preset", |replies| replies.iter().any(answered));
    let answer = replies.into_iter().find(answered).unwrap();
    assert_eq!(answer["type"], "ChatSent", "the first account's limit held it: {answer}");
    assert_eq!(lichess.requests().iter().filter(|request| *request == CHAT).count(), 2, "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess closes the game stream at the end, while the players can still
/// chat: the opponent's lines the stream did not show, said as it closed or
/// after, are read from the game's chat, and so is our own preset's echo. A
/// failed read is tried again at the next.
#[cfg(feature = "test-endpoint")]
fn the_opponents_chat_after_the_end_still_shows() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let (lichess, mut frontend, mut board) = signed_in_board("chat-after-end", &["e2e4"], human());
    let line = |reply: &Value| reply["type"] == "ChatLine";
    lichess.push(GAME, json!({"type": "chatLine", "room": "player", "username": "Opp", "text": "Good luck"}));
    frontend.read_until("the line the stream showed", |replies| replies.iter().any(line));
    lichess.route(CHAT, 503, json!({"error": "Service unavailable"}));
    let finished = ["e2e4", "e7e5"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    lichess.wait_for_request(CHAT);
    // Said as the stream closed: after the stream's own line, so new.
    lichess.route(CHAT, 200, json!([
        {"text": "Good luck", "user": "opp"}, {"text": "Well played", "user": "opp"},
        {"text": "Thank you", "user": "me"}, {"text": "Game over", "user": "lichess"},
    ]));
    let confirmed = |reply: &Value| reply["type"] == "ChatSent" && reply["text"] == "Thank you";
    let replies = frontend.read_until("the line said as the stream closed", |replies| {
        replies.iter().any(line) && replies.iter().any(confirmed)
    });
    let lines: Vec<_> = replies.iter().filter(|reply| line(reply)).collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["text"], "Well played", "not the line the stream showed: {lines:#?}");
    assert_eq!(lines[0]["game_id"], "g1", "{lines:#?}");
    assert_eq!(lines[0]["username"], "Opp", "named as the stream names the opponent: {lines:#?}");
    // (Our own line there confirms the preset, as the stream's echo would.)
    // Said later: the next read shows it.
    lichess.route(CHAT, 200, json!([
        {"text": "Good luck", "user": "opp"}, {"text": "Well played", "user": "opp"},
        {"text": "Thank you", "user": "me"}, {"text": "Game over", "user": "lichess"},
        {"text": "Good game", "user": "opp"},
    ]));
    let replies = frontend.read_until("the line said after", |replies| replies.iter().any(line));
    let lines: Vec<_> = replies.iter().filter(|reply| line(reply)).collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["text"], "Good game", "{lines:#?}");
    drop((frontend, lichess));
}

/// A chat read Lichess held off (a rate limit, or maintenance) holds the
/// account's next ones for the wait it named: the reads after the end wait it out, rather than ask
/// again at once or give up.
#[cfg(feature = "test-endpoint")]
fn a_limited_chat_read_is_waited_out_after_the_end() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let (lichess, mut frontend) = signed_in_with("chat-read-limit", |lichess| {
        // (A 429 waits Lichess's minute at least; maintenance names its own.)
        lichess.route_with_headers(CHAT, 503, json!({"error": "Service unavailable"}), &[("retry-after", "2")]);
    });
    let opened = ["e2e4", "e7e5", "g1f3"];
    let mut board = resume(&lichess, &mut frontend, &opened, human());
    lichess.wait_for_request(CHAT);
    let limited_at = Instant::now();
    let reads = || lichess.requests().iter().filter(|request| *request == CHAT).count();
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}]));
    let finished = ["e2e4", "e7e5", "g1f3", "b8c6"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    let deadline = Instant::now() + Duration::from_secs(15);
    while reads() < 2 {
        assert!(Instant::now() < deadline, "no read after the wait: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(limited_at.elapsed() >= Duration::from_millis(1_500), "read again within the wait");
    // The reads go on: a line said after the first is shown.
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}, {"text": "gg", "user": "opp"}]));
    let said = |reply: &Value| reply["type"] == "ChatLine" && reply["text"] == "gg";
    frontend.read_until("the line after the wait", |replies| replies.iter().any(said));
    drop((frontend, lichess));
}

/// The read as a board opened mid-game, held off by Lichess, is made once
/// the wait it named runs out: the game ending after it then still tells
/// the greeting said before the board opened from the line said at the end.
#[cfg(feature = "test-endpoint")]
fn a_limited_chat_read_as_a_board_opened_is_made_after_the_wait() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let (lichess, mut frontend) = signed_in_with("chat-open-read-limit", |lichess| {
        lichess.route_with_headers(CHAT, 503, json!({"error": "Service unavailable"}), &[("retry-after", "2")]);
    });
    let opened = ["e2e4", "e7e5", "g1f3"];
    let mut board = resume(&lichess, &mut frontend, &opened, human());
    lichess.wait_for_request(CHAT);
    let limited_at = Instant::now();
    let reads = || lichess.requests().iter().filter(|request| *request == CHAT).count();
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}]));
    let deadline = Instant::now() + Duration::from_secs(10);
    while reads() < 2 {
        assert!(Instant::now() < deadline, "the read as the board opened was not made again: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let waited = limited_at.elapsed();
    assert!(waited >= Duration::from_millis(1_500), "read again within the wait");
    assert!(waited < Duration::from_millis(4_500), "read again {waited:?} after a 2 s wait");
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(reads(), 2, "read once after the wait: {:#?}", lichess.requests());
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}, {"text": "gg", "user": "opp"}]));
    let finished = ["e2e4", "e7e5", "g1f3", "b8c6"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    let line = |reply: &Value| reply["type"] == "ChatLine";
    let replies = frontend.read_until("the line said as the game ended", |replies| replies.iter().any(line));
    let lines: Vec<_> = replies.iter().filter(|reply| line(reply)).collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["text"], "gg", "{lines:#?}");
    let settle = Instant::now() + Duration::from_millis(300);
    let replies = frontend.read_until("no further line", |_| Instant::now() >= settle);
    assert!(!replies.iter().any(line), "{replies:#?}");
    drop((frontend, lichess));
}

/// A board there from the start whose stream showed only Lichess's own
/// notices takes every player's line of the first read after the end as
/// new: the notices, which a read may or may not keep, are no line to start
/// after.
#[cfg(feature = "test-endpoint")]
fn a_line_after_only_lichess_notices_still_shows() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let (lichess, mut frontend, mut board) = signed_in_board("chat-after-notices", &["e2e4"], human());
    lichess.push(GAME, json!({"type": "chatLine", "room": "player", "username": "lichess", "text": "White offers draw"}));
    lichess.push(GAME, json!({"type": "chatLine", "room": "player", "username": "lichess", "text": "Black + 15 seconds"}));
    lichess.route(CHAT, 200, json!([{"text": "White offers draw", "user": "lichess"}, {"text": "gg", "user": "opp"}]));
    let finished = ["e2e4", "e7e5"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    let said = |reply: &Value| reply["type"] == "ChatLine" && reply["text"] == "gg";
    let replies = frontend.read_until("the opponent's line after the end", |replies| replies.iter().any(said));
    assert_eq!(replies.iter().filter(|reply| said(reply)).count(), 1, "{replies:#?}");
    drop((frontend, lichess));
}

/// A board opened mid-game has not seen the lines said before it: without
/// a read as it opened, the first chat read after the end is taken as
/// shown, and only lines after it are new, so the opponent's old greeting is
/// not shown again.
#[cfg(feature = "test-endpoint")]
fn a_board_opened_mid_game_does_not_show_old_chat_again() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let opened = ["e2e4", "e7e5", "g1f3"];
    let (lichess, mut frontend, mut board) = signed_in_board("chat-mid-game", &opened, human());
    // The read as the board opened went unanswered (no route yet).
    lichess.wait_for_request(CHAT);
    let reads = || lichess.requests().iter().filter(|request| *request == CHAT).count();
    let before_end = reads();
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}]));
    let finished = ["e2e4", "e7e5", "g1f3", "b8c6"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    let deadline = Instant::now() + Duration::from_secs(15);
    while reads() == before_end {
        assert!(Instant::now() < deadline, "no read after the end: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}, {"text": "Good game", "user": "opp"}]));
    let line = |reply: &Value| reply["type"] == "ChatLine";
    let replies = frontend.read_until("the line said after the end", |replies| replies.iter().any(line));
    let lines: Vec<_> = replies.iter().filter(|reply| line(reply)).collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["text"], "Good game", "{lines:#?}");
    drop((frontend, lichess));
}

/// A board opened mid-game reads the chat as it opens, so a line said as
/// the game ended, already in the first read after the end, still shows,
/// while the greeting said before the board opened does not.
#[cfg(feature = "test-endpoint")]
fn a_board_opened_mid_game_shows_a_line_said_as_the_game_ended() {
    const CHAT: &str = "GET /api/board/game/g1/chat";
    let (lichess, mut frontend) = signed_in_with("chat-mid-game-open", |lichess| {
        lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}]));
    });
    let opened = ["e2e4", "e7e5", "g1f3"];
    let mut board = resume(&lichess, &mut frontend, &opened, human());
    lichess.wait_for_request(CHAT);
    lichess.route(CHAT, 200, json!([{"text": "Hello", "user": "opp"}, {"text": "gg", "user": "opp"}]));
    let finished = ["e2e4", "e7e5", "g1f3", "b8c6"];
    lichess.push(GAME, game_state(&finished, "resign", Some("white")));
    board.read(&mut frontend, "the finished board", finished.len());
    let line = |reply: &Value| reply["type"] == "ChatLine";
    let replies = frontend.read_until("the line said as the game ended", |replies| replies.iter().any(line));
    let lines: Vec<_> = replies.iter().filter(|reply| line(reply)).collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["text"], "gg", "{lines:#?}");
    // One read as the board opened, then those after the end.
    let settle = Instant::now() + Duration::from_millis(300);
    let replies = frontend.read_until("no further line", |_| Instant::now() >= settle);
    assert!(!replies.iter().any(line), "{replies:#?}");
    drop((frontend, lichess));
}

/// Lichess drops a sixth chat line within ten seconds while its POST still
/// answers ok: the sixth preset is held as a limit instead of shown as sent.
/// Only lines Lichess took count.
#[cfg(feature = "test-endpoint")]
fn a_sixth_chat_line_waits_out_the_flood_window() {
    const CHAT: &str = "POST /api/board/game/g1/chat";
    let (lichess, mut frontend, _board) = signed_in_board("chat-flood", &["e2e4"], human());
    // A line Lichess refused is not in its count.
    lichess.route(CHAT, 400, json!({"error": "Not your game"}));
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Hello"}));
    frontend.read_until("the refused line", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChatFailed" && reply["text"] == "Hello")
    });
    lichess.route(CHAT, 200, json!({"ok": true}));
    let presets = ["Good luck", "Have fun!", "You too!", "Good game", "Well played"];
    for text in presets {
        frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": text}));
        frontend.read_until(text, |replies| replies.iter().any(|reply| reply["type"] == "ChatSent" && reply["text"] == text));
    }
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Thank you"}));
    let answered = |reply: &Value| matches!(reply["type"].as_str(), Some("ChatSent" | "ChatFailed")) && reply["text"] == "Thank you";
    let replies = frontend.read_until("the sixth preset", |replies| replies.iter().any(answered));
    let answer = replies.into_iter().find(answered).unwrap();
    assert_eq!(answer["type"], "ChatFailed", "{answer}");
    let wait = answer["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait: {answer}"));
    assert!(wait > 0 && wait <= 10_000, "{answer}");
    assert_eq!(lichess.requests().iter().filter(|request| *request == CHAT).count(), 6, "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// The social side of a live game: a chat preset goes to Lichess once, any
/// other text never does, the opponent's lines arrive as one plain line, and
/// when the opponent leaves, the player can claim the win.
#[cfg(feature = "test-endpoint")]
fn chat_presets_opponent_lines_and_a_claimed_win() {
    let (lichess, mut frontend, board) = signed_in_board("chat", &["e2e4"], human());
    lichess.route("POST /api/board/game/g1/chat", 200, json!({"ok": true}));
    let sent = |replies: &[Value], text: &str| replies.iter().any(|reply| reply["type"] == "ChatSent" && reply["text"] == text);
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    frontend.read_until("the sent preset", |replies| sent(replies, "Good luck"));
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    frontend.read_until("the preset again", |replies| sent(replies, "Good luck"));
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "free text"}));
    let replies = frontend.read_until("the refused text", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChatFailed" || reply["type"] == "ErrorMsg")
    });
    assert!(!sent(&replies, "free text"), "{replies:#?}");
    let chats = lichess.requests().iter().filter(|request| request.ends_with("/chat")).count();
    assert_eq!(chats, 1, "one preset, posted once; free text never: {:#?}", lichess.requests());
    // Each account keeps its own log: back from another account, the game's
    // sent preset is still sent.
    lichess.route("DELETE /api/token", 204, json!({}));
    lichess.route("POST /api/token/test", 200, json!({
        "lip_other": {"userId": "other", "scopes": "board:play"}, "lip_me": {"userId": "me", "scopes": "board:play"},
    }));
    for (token, account, request_id) in [("lip_other", "other", 135), ("lip_me", "me", 136)] {
        frontend.send(json!({"type": "LogOut"}));
        frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
        lichess.route("GET /api/account", 200, json!({"id": account, "username": account, "perfs": {}}));
        frontend.send(json!({"type": "SaveToken", "token": token, "request_id": request_id}));
        frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
        frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
        frontend.read_until("the switch", |replies| has_type(replies, "TokenVerified"));
    }
    resume(&lichess, &mut frontend, &["e2e4"], human());
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Good luck"}));
    frontend.read_until("the preset after the switch", |replies| sent(replies, "Good luck"));
    let chats = lichess.requests().iter().filter(|request| request.ends_with("/chat")).count();
    assert_eq!(chats, 1, "not posted again: {:#?}", lichess.requests());

    // Only the opponent's player-room lines reach the board, as one plain line.
    for (room, username, text) in [
        ("spectator", "someone", "spectator line"),
        ("player", "Me", "my own echo"),
        ("player", "Me", "Have fun!"),
        ("player", "lichess", "Takeback sent"),
        ("player", "Opp", "you too!\n\u{202e}gg\twp"),
    ] {
        lichess.push(GAME, json!({"type": "chatLine", "room": room, "username": username, "text": text}));
    }
    let replies = frontend.read_until("the opponent's line", |replies| has_type(replies, "ChatLine"));
    let lines: Vec<&Value> = replies.iter().filter(|reply| reply["type"] == "ChatLine").collect();
    assert_eq!(lines.len(), 1, "{lines:#?}");
    assert_eq!(lines[0]["username"], "Opp");
    assert_eq!(lines[0]["text"], "you too! gg wp", "control and direction marks are gone");
    // Our own preset in the stream, posted where no answer came back (or on
    // the website), counts as sent: the board says so, and it goes no more.
    assert!(sent(&replies, "Have fun!"), "{replies:#?}");
    frontend.send(json!({"type": "SendChat", "game_id": "g1", "text": "Have fun!"}));
    frontend.read_until("the echoed preset", |replies| sent(replies, "Have fun!"));
    let chats = lichess.requests().iter().filter(|request| request.ends_with("/chat")).count();
    assert_eq!(chats, 1, "the echoed preset is not posted: {:#?}", lichess.requests());

    // A Board-API opponent who leaves and comes back gets no "back" event
    // (RoundAsyncActor.setOnline serves web players only); their move ends
    // the departure, so our next turn offers no stale claim.
    let is_gone = |reply: &Value| reply["type"] == "OpponentGone" && reply["gone"] == true;
    lichess.push(GAME, json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 0}));
    frontend.read_until("the first departure", |replies| replies.iter().any(is_gone));
    lichess.push(GAME, game_state(&["e2e4", "e7e5"], "started", None));
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "started", None));
    let after = |reply: &Value| reply["type"] == "BoardState" && reply["last_move"] == json!(["g1", "f3"]);
    let replies = frontend.read_until("our move after their return", |replies| replies.iter().any(after));
    let board_after = replies.iter().rfind(|reply| after(reply)).unwrap();
    assert!(board_after.get("opponent_departure").is_none_or(Value::is_null), "{board_after}");
    // A departure Lichess stops refreshing (every 5 s while away) has ended.
    lichess.push(GAME, json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 20}));
    frontend.read_until("a countdown", |replies| replies.iter().any(is_gone));
    let back = |reply: &Value| reply["type"] == "OpponentGone" && reply["gone"] == false;
    frontend.read_until("the lapsed departure", |replies| replies.iter().any(back));

    // They come back on the Board API, which streams no return: Lichess's
    // refusal of the claim ends the departure at once, not when it lapses.
    lichess.push(GAME, json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 0}));
    frontend.read_until("a departure to claim", |replies| replies.iter().any(is_gone));
    lichess.route("POST /api/board/game/g1/claim-victory", 400, json!({"error": "You cannot claim victory in this game"}));
    let asked = Instant::now();
    frontend.send(json!({"type": "ClaimVictory", "request_id": 139, "expected_game_id": "g1"}));
    let replies = frontend.read_until("the refused claim", |replies| {
        answered(replies, 139) && replies.iter().any(back) && has_type(replies, "BoardState")
    });
    assert!(asked.elapsed() < Duration::from_secs(6), "ended by the refusal, not the lapse");
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 139)).unwrap();
    assert_eq!(refusal["type"], "GameActionFailed", "{refusal}");
    assert_eq!(refusal["message"], "You cannot claim victory in this game", "{refusal}");
    let board_after = replies.iter().rfind(|reply| reply["type"] == "BoardState").unwrap();
    assert!(board_after.get("opponent_departure").is_none_or(Value::is_null), "{board_after}");

    // The opponent leaves on their move; Lichess opens the claim at once.
    lichess.push(GAME, json!({"type": "opponentGone", "gone": true, "claimWinInSeconds": 0}));
    let replies = frontend.read_until("the opponent gone", |replies| replies.iter().any(is_gone));
    let noticed = Instant::now();
    let gone = replies.iter().find(|reply| is_gone(reply)).unwrap();
    assert_eq!(gone["claim_win_in_seconds"], 0, "{gone}");
    lichess.route("POST /api/board/game/g1/claim-victory", 200, json!({"ok": true}));
    let claims = || lichess.requests().iter().filter(|request| *request == "POST /api/board/game/g1/claim-victory").count();
    let before = claims();
    frontend.send(json!({"type": "ClaimVictory", "request_id": 140, "expected_game_id": "g1"}));
    // lila rounds its countdown down: a 0 can come up to a second before it
    // takes the claim, so one tapped at once waits out that second.
    while claims() == before {
        assert!(noticed.elapsed() < Duration::from_secs(5), "the claim was never sent: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    assert!(noticed.elapsed() >= Duration::from_millis(700), "sent {:?} after the notice", noticed.elapsed());
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "timeout", Some("white")));
    let finished = |reply: &Value| reply["type"] == "BoardState" && reply["outcome"].is_object();
    let replies = frontend.read_until("the claimed win", |replies| replies.iter().any(finished));
    let last = replies.iter().find(|reply| finished(reply)).unwrap();
    assert_eq!(last["outcome"]["result"], "white", "{last}");
    assert_eq!(last["outcome"]["reason"], "Black left the game", "{last}");
    assert!(!board.others.iter().chain(&replies).any(|reply| reply["type"] == "GameActionFailed" && reply["request_id"] == 140),
        "the claim went through");

    // A sign-out while the account read is out still keeps the limit
    // Lichess answers it with: the account waits at its next sign-in.
    lichess.route("GET /api/account", 429, json!({"error": "Too many requests"}));
    lichess.hold("GET /api/account");
    let asked = lichess.requests().iter().filter(|request| *request == "GET /api/account").count();
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 141}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while lichess.requests().iter().filter(|request| *request == "GET /api/account").count() == asked {
        assert!(Instant::now() < deadline, "the account is read: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "LogOut"}));
    frontend.read_until("the sign-out mid-read", |replies| has_type(replies, "SignedOut"));
    lichess.release("GET /api/account");
    std::thread::sleep(Duration::from_millis(300));
    frontend.send(json!({"type": "SaveToken", "token": "lip_me", "request_id": 142}));
    let replies = frontend.read_until("the sign-in after it", |replies| answered(replies, 142));
    let refused = replies.iter().find(|reply| reply["request_id"] == 142).unwrap();
    assert_eq!((&refused["type"], &refused["account_only"]), (&json!("LoginFailed"), &json!(true)), "{refused}");
}

/// Draw offers with a human: the opponent's offer shows on the board and is
/// declined, then our offer is posted, shown as ours, and accepted.
#[cfg(feature = "test-endpoint")]
fn draw_offers_are_declined_and_accepted_with_a_human() {
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let (lichess, mut frontend, board) = signed_in_board("draws", &moves, human());
    assert_eq!(board.last["can_offer_draw"], true, "{}", board.last);
    let state = |extra: Value| {
        let mut state = game_state(&moves, "started", None);
        for (key, value) in extra.as_object().unwrap() {
            state[key] = value.clone();
        }
        state
    };
    let board_where = |frontend: &mut Frontend, what: &str, test: &dyn Fn(&Value) -> bool| {
        let replies = frontend.read_until(what, |replies| replies.iter().any(|reply| reply["type"] == "BoardState" && test(reply)));
        replies.into_iter().find(|reply| reply["type"] == "BoardState" && test(reply)).unwrap()
    };

    lichess.push(GAME, state(json!({"bdraw": true})));
    let offered = board_where(&mut frontend, "the opponent's offer", &|reply| reply["draw_offered_by_opponent"] == true);
    lichess.route("POST /api/board/game/g1/draw/false", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "DrawAction", "accept": false, "offer_intent": "decline", "request_id": 150,
        "expected_game_id": "g1", "expected_position_id": offered["position_id"],
    }));
    // Lichess doesn't stream a declined offer; the board updates from the backend's record.
    lichess.wait_for_request("POST /api/board/game/g1/draw/false");
    board_where(&mut frontend, "the declined offer", &|reply| reply["draw_offered_by_opponent"] == false);

    lichess.route("POST /api/board/game/g1/draw/true", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "offer", "request_id": 151,
        "expected_game_id": "g1", "expected_position_id": offered["position_id"],
    }));
    lichess.wait_for_request("POST /api/board/game/g1/draw/true");
    // Lichess answers 200 to an offer it drops too (BotPlayer.offerDraw), so
    // the button rests only once the stream shows the offer (BoardDrawOffer).
    let done = |reply: &Value| reply["type"] == "GameActionCompleted" && reply["request_id"] == 151;
    let replies = frontend.read_until("the posted offer", |replies| replies.iter().any(done));
    assert!(!replies.iter().any(|reply| reply["type"] == "BoardState" && reply["can_offer_draw"] == false), "{replies:#?}");
    // A snapshot without the flag (a dropped offer) leaves the button.
    lichess.push(GAME, state(json!({})));
    board_where(&mut frontend, "the dropped offer", &|reply| reply["can_offer_draw"] == true);
    lichess.push(GAME, state(json!({"wdraw": true})));
    let ours = board_where(&mut frontend, "our offer", &|reply| reply["draw_offered_by_you"] == true);
    assert_eq!(ours["can_offer_draw"], false, "{ours}");
    // The opponent's decline clears the flag, and the offer stays rested.
    lichess.push(GAME, state(json!({})));
    let declined = board_where(&mut frontend, "our declined offer", &|reply| reply["draw_offered_by_you"] == false);
    assert_eq!(declined["can_offer_draw"], false, "{declined}");
    // Lichess keeps when this player last offered, but no snapshot says so:
    // leaving the board and coming back keeps the offer rested.
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the stream is closed: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let back = resume(&lichess, &mut frontend, &moves, human());
    assert_eq!(back.last["can_offer_draw"], false, "{}", back.last);
    lichess.push(GAME, state(json!({"wdraw": true})));
    board_where(&mut frontend, "our offer again", &|reply| reply["draw_offered_by_you"] == true);
    lichess.push(GAME, game_state(&moves, "draw", None));
    let drawn = board_where(&mut frontend, "the agreed draw", &|reply| reply["outcome"].is_object());
    assert_eq!(drawn["outcome"]["result"], "draw", "{drawn}");
    assert_eq!(drawn["can_offer_draw"], false, "{drawn}");
    let posted: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/draw/")).collect();
    assert_eq!(posted, ["POST /api/board/game/g1/draw/false", "POST /api/board/game/g1/draw/true"]);
}

/// The other board actions with a human: abort before the second move; then,
/// in another game, give time (refusing a gift out of range and a second
/// action while it posts), offer a takeback in a casual game, and resign.
#[cfg(feature = "test-endpoint")]
fn abort_add_time_takeback_and_resign_with_a_human() {
    let finished_board = |frontend: &mut Frontend, what: &str| {
        let finished = |reply: &Value| reply["type"] == "BoardState" && reply["outcome"].is_object();
        let replies = frontend.read_until(what, |replies| replies.iter().any(finished));
        replies.into_iter().find(finished).unwrap()
    };
    let completed = |frontend: &mut Frontend, what: &str, id: u64| {
        let replies = frontend.read_until(what, |replies| answered(replies, id));
        let reply = replies.into_iter().find(|reply| answered(std::slice::from_ref(reply), id)).unwrap();
        assert_eq!(reply["type"], "GameActionCompleted", "{reply}");
    };

    let (lichess, mut frontend, board) = signed_in_board("abort", &["e2e4"], human());
    assert_eq!(board.last["can_abort"], true, "{}", board.last);
    lichess.route("POST /api/board/game/g1/abort", 200, json!({"ok": true}));
    frontend.send(json!({"type": "Abort", "request_id": 160, "expected_game_id": "g1"}));
    completed(&mut frontend, "the abort", 160);
    lichess.push(GAME, game_state(&["e2e4"], "aborted", None));
    let aborted = finished_board(&mut frontend, "the aborted game");
    assert_eq!(aborted["outcome"]["reason"], "Aborted", "{aborted}");
    // The backend goes before its mock Lichess, so no stream breaks mid-line.
    drop((frontend, lichess));

    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let (lichess, mut frontend, board) = signed_in_board("resign", &moves, human());
    assert_eq!(board.last["can_abort"], false);
    assert_eq!(board.last["can_give_time"], true);
    assert_eq!(board.last["can_offer_takeback"], true, "a casual game with a human: {}", board.last);
    let refused = |frontend: &mut Frontend, what: &str, id: u64| {
        let replies = frontend.read_until(what, |replies| answered(replies, id));
        let reply = replies.into_iter().find(|reply| answered(std::slice::from_ref(reply), id)).unwrap();
        assert_eq!(reply["type"], "GameActionFailed", "{reply}");
        // Refused by the backend itself: nothing went to Lichess.
        assert_eq!(reply["held"], true, "{reply}");
        reply["message"].as_str().unwrap().to_owned()
    };
    frontend.send(json!({"type": "AddTime", "seconds": 90, "request_id": 158, "expected_game_id": "g1"}));
    assert_eq!(refused(&mut frontend, "a gift too large", 158), "Time gift must be between 5 and 60 seconds");
    // A second action while one is posting is refused rather than queued.
    lichess.route("POST /api/round/g1/add-time/15", 200, json!({"ok": true}));
    lichess.hold("POST /api/round/g1/add-time/15");
    frontend.send(json!({"type": "AddTime", "seconds": 15, "request_id": 161, "expected_game_id": "g1"}));
    lichess.wait_for_request("POST /api/round/g1/add-time/15");
    frontend.send(json!({"type": "Resign", "request_id": 159, "expected_game_id": "g1"}));
    assert_eq!(refused(&mut frontend, "a second action", 159), "A board action is already in progress.");
    lichess.release("POST /api/round/g1/add-time/15");
    completed(&mut frontend, "the time gift", 161);
    // A pasted token without challenge:write: Lichess refuses the gift
    // (Round.apiAddTime), and the board stops offering it.
    lichess.route("POST /api/round/g1/add-time/20", 403, json!({"error": "Missing scope: challenge:write"}));
    frontend.send(json!({"type": "AddTime", "seconds": 20, "request_id": 164, "expected_game_id": "g1"}));
    let replies = frontend.read_until("the refused gift and the board after it", |replies| {
        answered(replies, 164) && replies.iter().any(|reply| reply["type"] == "BoardState" && reply["can_give_time"] == false)
    });
    let reply = replies.iter().find(|reply| reply["request_id"] == 164).unwrap();
    assert!(reply.get("held").is_none(), "Lichess refused it: {reply}");
    assert_eq!(reply["message"], "Giving time needs a Lichess token with challenge:write permission.", "{reply}");
    // So does the board opened again, for the rest of the sign-in.
    let closed = || lichess.requests().iter().filter(|request| **request == format!("CLOSED GET {GAME}")).count();
    let closes = closed();
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while closed() == closes {
        assert!(Instant::now() < deadline, "the stream was not hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let board = resume(&lichess, &mut frontend, &moves, human());
    assert_eq!(board.last["can_give_time"], false, "{}", board.last);
    lichess.route("POST /api/board/game/g1/takeback/true", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 162,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    completed(&mut frontend, "the takeback offer", 162);
    let mut offered = game_state(&moves, "started", None);
    offered["wtakeback"] = json!(true);
    lichess.push(GAME, offered);
    let replies = frontend.read_until("our takeback offer", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["takeback_offered_by_you"] == true)
    });
    assert!(!has_type(&replies, "GameActionFailed"), "{replies:#?}");

    lichess.route("POST /api/board/game/g1/resign", 200, json!({"ok": true}));
    frontend.send(json!({"type": "Resign", "request_id": 163, "expected_game_id": "g1"}));
    completed(&mut frontend, "the resignation", 163);
    lichess.push(GAME, game_state(&moves, "resign", Some("black")));
    let resigned = finished_board(&mut frontend, "the resigned game");
    assert_eq!(resigned["outcome"]["result"], "black", "{resigned}");
    assert_eq!(resigned["outcome"]["reason"], "White resigned", "{resigned}");
    let actions: Vec<String> = lichess.requests().into_iter().filter(|request| request.starts_with("POST /api/")).collect();
    assert_eq!(actions, [
        "POST /api/token/test", "POST /api/round/g1/add-time/15", "POST /api/round/g1/add-time/20",
        "POST /api/board/game/g1/takeback/true",
        "POST /api/board/game/g1/resign",
    ], "each action posted once");
}

/// Castling through the router: the board offers the king's two-square move,
/// which is what is posted, and Lichess's echo shows the rook moved too. A
/// Chess960 game offers and posts king-takes-rook, the only castle Lichess
/// takes there, even from the standard squares. A variant with other rules
/// is refused with a reason rather than half-supported.
#[cfg(feature = "test-endpoint")]
fn castling_posts_the_kings_move_and_chess960_takes_the_rook() {
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6"];
    let (lichess, mut frontend, mut board) = signed_in_board("castling", &moves, human());
    let castle = board.last["legal_moves"].as_array().unwrap().iter()
        .find(|m| m["san"] == "O-O").cloned().expect("castling is offered");
    assert_eq!((castle["from"].as_str(), castle["to"].as_str()), (Some("e1"), Some("g1")), "{castle}");
    lichess.route("POST /api/board/game/g1/move/e1g1", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "e1", "to": "g1", "request_id": 170,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request("POST /api/board/game/g1/move/e1g1");
    let played: Vec<&str> = moves.iter().copied().chain(["e1g1"]).collect();
    lichess.push(GAME, game_state(&played, "started", None));
    board.read(&mut frontend, "the castled board", played.len());
    assert_eq!(board.sans.last().map(String::as_str), Some("O-O"));
    assert_eq!(board.last["fen"], "r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 4", "the rook moved too");
    assert!(board.last.get("variant").is_none(), "Standard is left out");
    // The backend goes before its mock Lichess, so no stream breaks mid-line.
    drop((frontend, lichess));

    let (lichess, mut frontend) = signed_in("chess960");
    let mut full = game_full(&[], human());
    full["variant"] = json!({"key": "chess960", "name": "Chess960"});
    full["initialFen"] = json!("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the Chess960 board", 0);
    let castles: Vec<(&str, &str)> = board.last["legal_moves"].as_array().unwrap().iter()
        .filter(|m| m["san"].as_str().is_some_and(|san| san.starts_with("O-O")))
        .map(|m| (m["from"].as_str().unwrap(), m["to"].as_str().unwrap())).collect();
    assert_eq!(castles, [("e1", "h1"), ("e1", "a1")], "king-takes-rook only");
    assert_eq!(board.last["variant"], "chess960", "a premoved castle takes the rook");
    lichess.route("POST /api/board/game/g1/move/e1h1", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "e1", "to": "h1", "request_id": 171,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request("POST /api/board/game/g1/move/e1h1");
    lichess.push(GAME, game_state(&["e1h1"], "started", None));
    board.read(&mut frontend, "the castled Chess960 board", 1);
    assert_eq!(board.sans.last().map(String::as_str), Some("O-O"));
    assert_eq!(board.last["fen"], "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 b kq - 1 1", "the rook moved too");
    assert_eq!(board.last["last_move"], json!(["e1", "h1"]));
    // Its Rematch is a Chess960 challenge; a start Lichess would not take as
    // one of the 960 is left for Lichess to pick.
    lichess.push(GAME, game_state(&["e1h1"], "resign", Some("white")));
    let replies = frontend.read_until("the finished Chess960 board", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["rematch"].is_object())
    });
    let finished = replies.iter().rev().find(|reply| reply["type"] == "BoardState" && reply["rematch"].is_object()).unwrap();
    let rematch = &finished["rematch"];
    assert_eq!(rematch, &json!({
        "username": "Opp", "minutes": 10, "increment": 0, "rated": false, "color": "black", "variant": "chess960",
    }), "{finished}");
    lichess.stream("POST /api/challenge/Opp");
    let mut challenge = rematch.clone();
    challenge["type"] = json!("CreateChallenge");
    challenge["request_id"] = json!(172);
    frontend.send(challenge);
    lichess.push("POST /api/challenge/Opp", json!({"id": "re960", "url": "https://lichess.org/re960", "status": "created"}));
    frontend.read_until("the Chess960 rematch", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["request_id"] == 172)
    });
    let body = lichess.body_of("POST /api/challenge/Opp").unwrap_or_default();
    assert!(body.contains("variant=chess960") && !body.contains("fen="), "{body}");
    // Another variant is refused before anything is posted.
    let asked = lichess.requests().len();
    frontend.send(json!({
        "type": "CreateChallenge", "username": "Opp", "minutes": 10, "increment": 0, "rated": false,
        "color": "white", "variant": "atomic", "request_id": 173,
    }));
    let replies = frontend.read_until("the refused variant", |replies| {
        replies.iter().any(|reply| reply["request_id"] == 173 && reply["type"] == "ChallengeCreateFailed")
    });
    let refused = replies.iter().find(|reply| reply["request_id"] == 173).unwrap();
    assert_eq!(refused["message"], "Choose Standard or Chess960 for tablet play.", "{refused}");
    assert!(lichess.requests()[asked..].iter().all(|request| !request.contains("/api/challenge/")), "{:#?}", lichess.requests());
    drop((frontend, lichess));

    let (lichess, mut frontend) = signed_in("crazyhouse");
    let mut full = game_full(&[], human());
    full["variant"] = json!({"key": "crazyhouse", "name": "Crazyhouse"});
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let replies = frontend.read_until("the refused Crazyhouse game", |replies| has_type(replies, "GameStreamFailed"));
    let failed = replies.iter().find(|reply| reply["type"] == "GameStreamFailed").unwrap();
    assert_eq!(failed["message"], "Couldn't load this game: Crazyhouse games are not supported yet", "{failed}");
    assert!(!has_type(&replies, "BoardState"), "no half-supported board: {replies:#?}");
    drop((frontend, lichess));

    // A set position the board cannot replay is named, not left as a parser error.
    let (lichess, mut frontend) = signed_in("kingless");
    let mut full = game_full(&[], human());
    full["variant"] = json!({"key": "fromPosition", "name": "From Position"});
    full["initialFen"] = json!("8/8/8/8/8/8/8/8 w - - 0 1");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let replies = frontend.read_until("the refused position", |replies| has_type(replies, "GameStreamFailed"));
    let failed = replies.iter().find(|reply| reply["type"] == "GameStreamFailed").unwrap();
    assert_eq!(failed["message"], "Couldn't load this game: its starting position can't be played on the tablet", "{failed}");
    assert!(!has_type(&replies, "BoardState"), "no board: {replies:#?}");
}

/// A one-day correspondence game from a set position: the board names the
/// terms in the singular, offers every promotion, and posts the chosen piece.
#[cfg(feature = "test-endpoint")]
fn a_correspondence_promotion_from_a_set_position() {
    let (lichess, mut frontend) = signed_in("correspondence");
    let mut full = game_full(&[], human());
    full["variant"] = json!({"key": "fromPosition", "name": "From Position"});
    full["initialFen"] = json!("8/4P1k1/8/8/8/8/6K1/8 w - - 0 1");
    full["speed"] = json!("correspondence");
    full["perf"] = json!({"name": "Correspondence"});
    full["clock"] = Value::Null;
    full["daysPerTurn"] = json!(1);
    // Correspondence clocks are the time left on the day to move.
    full["state"]["wtime"] = json!(80_000_000);
    full["state"]["btime"] = json!(86_400_000);
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the correspondence board", 0);
    assert_eq!(board.last["game_details"], "Correspondence • From Position • 1 day/move");
    assert_eq!(board.last["correspondence_time_ms"], 80_000_000);
    assert_eq!(board.last["review_requires_initial_fen"], true, "a set position needs its FEN in review");
    let promotions: Vec<&str> = board.last["legal_moves"].as_array().unwrap().iter()
        .filter(|m| m["from"] == "e7").map(|m| m["san"].as_str().unwrap()).collect();
    assert_eq!(promotions, ["e8=Q", "e8=R", "e8=B", "e8=N+"]);

    // An underpromotion to a knight, which checks.
    lichess.route("POST /api/board/game/g1/move/e7e8n", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "e7", "to": "e8", "promotion": "n", "request_id": 180,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request("POST /api/board/game/g1/move/e7e8n");
    let mut state = game_state(&["e7e8n"], "started", None);
    state["wtime"] = json!(80_000_000);
    state["btime"] = json!(86_400_000);
    lichess.push(GAME, state);
    board.read(&mut frontend, "the promoted board", 1);
    assert_eq!(board.sans, ["e8=N+"]);
    assert_eq!(board.last["in_check"], true);
    assert_eq!(board.last["fen"], "4N3/6k1/8/8/8/8/6K1/8 b - - 0 1");
    let posted: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(posted, ["POST /api/board/game/g1/move/e7e8n"], "the chosen piece is posted");
    assert_eq!(board.last["can_give_time"], false, "black's turn has only just begun");

    // Once black has used more than an hour, a gift restarts their day
    // (lila Moretimer). Short of it the board says how long; no frame marks
    // the hour passing, so the screen asks for the board again then.
    let mut state = game_state(&["e7e8n"], "started", None);
    state["wtime"] = json!(86_400_000);
    state["btime"] = json!(86_400_000 - 3_600_500);
    lichess.push(GAME, state);
    let waiting = |reply: &Value| reply["type"] == "BoardState" && reply["black_time_ms"] == 86_400_000 - 3_600_500;
    let replies = frontend.read_until("the gift's wait", |replies| replies.iter().any(waiting));
    let wait = replies.iter().find(|reply| waiting(reply)).unwrap();
    assert_eq!((&wait["can_give_time"], &wait["give_time_resets_days"]), (&json!(false), &json!(1)), "{wait}");
    let left = wait["give_time_available_in_ms"].as_u64().expect("the wait is named");
    assert!(left <= 1_500, "{wait}");
    std::thread::sleep(Duration::from_millis(left + 100));
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
    let giftable = |reply: &Value| reply["type"] == "BoardState" && reply["can_give_time"] == true;
    let replies = frontend.read_until("the gift offered", |replies| replies.iter().any(giftable));
    assert!(replies.iter().find(|reply| giftable(reply)).unwrap().get("give_time_available_in_ms").is_none(), "{replies:#?}");
    let offered = replies.iter().find(|reply| giftable(reply)).unwrap();
    assert_eq!(offered["give_time_resets_days"], 1, "{offered}");
    lichess.route("POST /api/round/g1/add-time/15", 200, json!({"ok": true}));
    frontend.send(json!({"type": "AddTime", "seconds": 15, "request_id": 181, "expected_game_id": "g1"}));
    let replies = frontend.read_until("the gift", |replies| answered(replies, 181) && has_type(replies, "BoardState"));
    let done = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 181)).unwrap();
    assert_eq!(done["type"], "GameActionCompleted", "{done}");
    let after = replies.iter().rfind(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(after["can_give_time"], false, "{after}");
    // No frame marks their next hour passing, so the board says when the
    // gift comes back.
    assert_eq!(after["give_time_resets_days"], 1, "{after}");
    let wait = after["give_time_available_in_ms"].as_u64();
    assert!(wait.is_some_and(|wait| (3_590_000..=3_602_000).contains(&wait)), "{after}");
    assert!(after["correspondence_time_ms"].as_u64().is_some_and(|time| time > 86_000_000), "a full day again: {after}");
}

/// Lichess removes an aborted game, so opening one the account stream saw
/// aborted finds nothing: it opens as aborted, not as an error. A game the
/// tablet never saw finish says Lichess could not find it, not a bare
/// "Not found".
#[cfg(feature = "test-endpoint")]
fn a_removed_aborted_game_opens_as_aborted() {
    let (lichess, mut frontend) = signed_in("removed-game");
    lichess.push("/api/stream/event", json!({"type": "gameFinish", "game": {
        "id": "gone0001", "gameId": "gone0001", "fullId": "gone0001abcd", "color": "white",
        "status": {"id": 25, "name": "aborted"}, "rated": true, "source": "friend", "speed": "rapid",
        "variant": {"key": "standard", "name": "Standard"}, "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }}));
    frontend.read_until("the abort", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameFinished" && reply["game_id"] == "gone0001")
    });
    for id in ["gone0001", "miss0001"] {
        lichess.route(&format!("GET /api/board/game/stream/{id}"), 404, json!({"error": "Not found"}));
    }
    frontend.send(json!({"type": "ResumeGame", "game_id": "gone0001"}));
    let replies = frontend.read_until("the removed game", |replies| has_type(replies, "FinalPositionUnavailable"));
    let board = replies.iter().find(|reply| reply["type"] == "FinalPositionUnavailable").unwrap();
    assert_eq!((&board["game_id"], &board["outcome"]["result"]), (&json!("gone0001"), &json!("aborted")), "{board}");
    assert_eq!(board["rated"], true, "{board}");
    assert!(!has_type(&replies, "GameStreamFailed"), "{replies:#?}");

    // A decided game Lichess then refuses keeps the result gameFinish named.
    lichess.push("/api/stream/event", json!({"type": "gameFinish", "game": {
        "id": "mate0001", "gameId": "mate0001", "fullId": "mate0001abcd", "color": "white",
        "status": {"id": 30, "name": "mate"}, "winner": "black", "rated": false, "source": "friend", "speed": "rapid",
        "variant": {"key": "standard", "name": "Standard"}, "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }}));
    frontend.read_until("the mate", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameFinished" && reply["game_id"] == "mate0001")
    });
    lichess.route("GET /api/board/game/stream/mate0001", 404, json!({"error": "Not found"}));
    frontend.send(json!({"type": "ResumeGame", "game_id": "mate0001"}));
    let replies = frontend.read_until("the refused mate", |replies| has_type(replies, "FinalPositionUnavailable"));
    let board = replies.iter().find(|reply| reply["type"] == "FinalPositionUnavailable").unwrap();
    assert_eq!((&board["game_id"], &board["outcome"]["result"], &board["outcome"]["reason"]),
        (&json!("mate0001"), &json!("black"), &json!("Checkmate")), "{board}");

    frontend.send(json!({"type": "ResumeGame", "game_id": "miss0001"}));
    let replies = frontend.read_until("the missing game", |replies| has_type(replies, "GameStreamFailed"));
    let failed = replies.iter().find(|reply| reply["type"] == "GameStreamFailed").unwrap();
    assert_eq!((&failed["game_id"], &failed["message"]), (&json!("miss0001"), &json!("Lichess couldn't find this game.")), "{failed}");

    // An id lila could not have made reads as missing, and nothing is sent
    // for it: in a path its dot segments and `?` would reach another route.
    let before = lichess.requests().len();
    for id in ["../../../account", "x/../../seek?"] {
        frontend.send(json!({"type": "ResumeGame", "game_id": id}));
        let replies = frontend.read_until("the impossible game", |replies| has_type(replies, "GameStreamFailed"));
        let failed = replies.iter().find(|reply| reply["type"] == "GameStreamFailed").unwrap();
        assert_eq!((&failed["game_id"], &failed["message"]), (&json!(id), &json!("Lichess couldn't find this game.")), "{failed}");
        frontend.send(json!({"type": "AcceptChallenge", "id": id, "request_id": 2090}));
        let replies = frontend.read_until("the impossible challenge", |replies| answered(replies, 2090));
        let reply = replies.iter().find(|reply| reply["request_id"] == 2090).unwrap();
        assert_eq!(reply["type"], "ChallengeActionFailed", "{reply}");
        frontend.send(json!({"type": "DeclineChallenge", "id": id, "request_id": 2091}));
        let replies = frontend.read_until("the impossible decline", |replies| answered(replies, 2091));
        let reply = replies.iter().find(|reply| reply["request_id"] == 2091).unwrap();
        // As for a challenge Lichess no longer has: the invitation goes.
        assert_eq!(reply["type"], "ChallengeDeclined", "{reply}");
    }
    let sent = lichess.requests()[before..].to_vec();
    assert!(sent.iter().all(|request| request == "GET /api/challenge"), "only the invitations are refreshed: {sent:#?}");
    drop((frontend, lichess));
}

/// A board no challenge list gave rules to (a challenge accepted before a
/// restart, one this account sent, a bulk pairing) reads them from the first
/// line of Lichess's game stream, once a sign-in, and follows them: here no
/// abort. A reconnect reads nothing again.
#[cfg(feature = "test-endpoint")]
fn a_boards_rules_are_read_from_the_game_stream() {
    const RULES: &str = "GET /api/stream/game/g1";
    let (lichess, mut frontend) = signed_in("rules-read");
    let first_line = json!({
        "id": "g1", "variant": "standard", "speed": "rapid", "perf": "rapid", "rated": false, "source": "api",
        "createdAt": 1_700_000_000_000u64, "rules": ["noAbort", "noRematch"],
    });
    let reads = || lichess.requests().iter().filter(|request| request.as_str() == RULES).count();
    let reach = |count: usize| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while reads() < count {
            assert!(Instant::now() < deadline, "the rules were not read: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    let reconnect = |frontend: &mut Frontend| {
        lichess.close(GAME);
        lichess.push(GAME, game_full(&[], human()));
        frontend.read_until("the reconnected board", |replies| {
            replies.iter().any(|reply| reply["type"] == "BoardState" && reply["from_game_stream"] == true)
        })
    };
    // Lichess limits these streams per address: a refused read is tried again
    // at the board's next start.
    lichess.route(RULES, 429, json!({}));
    let opened = resume(&lichess, &mut frontend, &[], human());
    assert_eq!(opened.last["can_abort"], true, "{}", opened.last);
    reach(1);

    lichess.route_raw(RULES, 200, format!("{first_line}\n"), &[("content-type", "application/x-ndjson")]);
    let no_abort = |reply: &Value| reply["type"] == "BoardState" && reply["can_abort"] == false;
    if !reconnect(&mut frontend).iter().any(no_abort) {
        frontend.read_until("the board's rules", |replies| replies.iter().any(no_abort));
    }
    assert_eq!(reads(), 2, "{:#?}", lichess.requests());

    let replies = reconnect(&mut frontend);
    let board = replies.iter().rev().find(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(board["can_abort"], false, "the rules are kept: {board}");
    let settle = Instant::now() + Duration::from_millis(400);
    frontend.read_until("the reconnect to settle", |_| Instant::now() >= settle);
    assert_eq!(reads(), 2, "read once: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess is slow to revoke a signed-out token. Meanwhile the app reloads
/// and another account signs in and out: that sign-out still forgets and
/// revokes its token, and one SignedOut answers once both are revoked.
#[cfg(feature = "test-endpoint")]
fn a_sign_out_during_a_slow_revocation_still_signs_out() {
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, mut frontend) = signed_in("slow-revoke");
    let revokes = || lichess.requests().iter().filter(|request| *request == REVOKE).count();
    lichess.route(REVOKE, 204, json!({}));
    lichess.hold(REVOKE);
    frontend.send(json!({"type": "LogOut"}));
    lichess.wait_for_request(REVOKE);
    // A second tap while the revocation is on its way: nothing more is
    // revoked, and no clean sign-out is reported before the first ends.
    frontend.send(json!({"type": "LogOut"}));
    let settle = Instant::now() + Duration::from_millis(300);
    let tapped = frontend.read_until("the second tap", |_| Instant::now() >= settle);
    assert!(!has_type(&tapped, "SignedOut"), "{tapped:#?}");
    assert_eq!(revokes(), 1, "{:#?}", lichess.requests());
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the reloaded sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    lichess.route("POST /api/token/test", 200, json!({"lip_other": {"userId": "other", "scopes": "board:play"}}));
    lichess.route("GET /api/account", 200, json!({"id": "other", "username": "Other", "perfs": {}}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_other", "request_id": 760}));
    frontend.read_until("the other account's token", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 760}));
    frontend.read_until("the other account", |replies| has_type(replies, "TokenVerified"));
    assert!(frontend.config_dir().join("token").exists());

    frontend.send(json!({"type": "LogOut"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while revokes() < 2 {
        assert!(Instant::now() < deadline, "the second token is revoked too: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!frontend.config_dir().join("token").exists(), "the second token is forgotten");
    let settle = Instant::now() + Duration::from_millis(300);
    let early = frontend.read_until("the held revocations", |_| Instant::now() >= settle);
    assert!(!has_type(&early, "SignedOut"), "the reply waits for both revocations: {early:#?}");
    lichess.release(REVOKE);
    let mut replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    let settle = Instant::now() + Duration::from_millis(300);
    replies.extend(frontend.read_until("the sign-out to settle", |_| Instant::now() >= settle));
    let signed_out = replies.iter().filter(|reply| reply["type"] == "SignedOut").collect::<Vec<_>>();
    assert_eq!(signed_out.len(), 1, "{replies:#?}");
    assert_eq!(signed_out[0]["token_revoked"], true, "{replies:#?}");
}

/// A sign-out's revocation fails only once the app has reloaded and another
/// account has signed in: no sign-in screen is left to say so, and the token
/// is still live at Lichess. The next sign-out says it, and only that one.
/// A 401 counts as revoked only for "No such token".
#[cfg(feature = "test-endpoint")]
fn a_revocation_failed_under_another_sign_in_is_told_at_its_sign_out() {
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, mut frontend) = signed_in("lost-revoke");
    let sign_in = |frontend: &mut Frontend, request_id: u32| {
        frontend.send(json!({"type": "SaveToken", "token": "lip_other", "request_id": request_id}));
        frontend.read_until("the other account's token", |replies| has_type(replies, "SignInReady"));
        frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
        frontend.read_until("the other account", |replies| has_type(replies, "TokenVerified"));
    };
    let sign_out = |frontend: &mut Frontend| {
        frontend.send(json!({"type": "LogOut"}));
        let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
        replies.into_iter().find(|reply| reply["type"] == "SignedOut").unwrap()["token_revoked"].clone()
    };
    lichess.route(REVOKE, 503, json!({}));
    lichess.hold(REVOKE);
    frontend.send(json!({"type": "LogOut"}));
    lichess.wait_for_request(REVOKE);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the reloaded sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    lichess.route("POST /api/token/test", 200, json!({"lip_other": {"userId": "other", "scopes": "board:play"}}));
    lichess.route("GET /api/account", 200, json!({"id": "other", "username": "Other", "perfs": {}}));
    sign_in(&mut frontend, 760);
    lichess.release(REVOKE);
    let settle = Instant::now() + Duration::from_millis(500);
    let after = frontend.read_until("the failed revocation", |_| Instant::now() >= settle);
    assert!(!has_type(&after, "SignedOut"), "the other account keeps the screen: {after:#?}");

    lichess.route(REVOKE, 204, json!({}));
    assert_eq!(sign_out(&mut frontend), false, "the first token is still live at Lichess");
    sign_in(&mut frontend, 761);
    assert_eq!(sign_out(&mut frontend), true, "told once");

    // A 401 is a revoked token only when Lichess has no such token: a closed
    // account's keeps its token (OAuthServer.auth), live if it is reopened.
    lichess.route(REVOKE, 401, json!({"error": "No such user"}));
    sign_in(&mut frontend, 762);
    assert_eq!(sign_out(&mut frontend), false, "a closed account's token is kept at Lichess");
    lichess.route(REVOKE, 401, json!({"error": "No such token"}));
    sign_in(&mut frontend, 763);
    assert_eq!(sign_out(&mut frontend), true, "a token Lichess no longer has");
    drop((frontend, lichess));
}

/// A QR sign-in's token lives a year at Lichess and only the tablet holds
/// it. Starting up keeps it as the app's own; when its check fails and the
/// player signs in again with another token, it is revoked. A pasted token
/// replaced that way is left alone: it may serve the player's other tools,
/// and so is one saved over a marked token by a build that knew no marker.
#[cfg(feature = "test-endpoint")]
fn a_replaced_qr_token_is_revoked_but_not_a_pasted_one() {
    const REVOKE: &str = "DELETE /api/token";
    let digest = |token: &str| -> String {
        use sha2::{Digest, Sha256};
        Sha256::digest(token.as_bytes()).iter().map(|byte| format!("{byte:02x}")).collect()
    };
    let start = |name: &str, mark: Option<String>, account: u16| {
        let lichess = mock_lichess::MockLichess::start();
        lichess.route("GET /api/account", account, json!({"id": "me", "username": "Me", "perfs": {}}));
        lichess.route("POST /api/token/test", 200, json!({
            "lio_old": {"userId": "me", "scopes": "board:play"}, "lip_new": {"userId": "me", "scopes": "board:play"},
        }));
        lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
        lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
        lichess.route(REVOKE, 204, json!({}));
        lichess.stream("/api/stream/event");
        let url = lichess.url();
        let frontend = Frontend::start_with(name, |dir| {
            std::fs::write(dir.join("token"), "lio_old").unwrap();
            if let Some(mark) = mark {
                std::fs::write(dir.join("token-minted"), mark).unwrap();
            }
            vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
        });
        frontend.send_raw(NEW_COORDINATOR, "");
        (lichess, frontend)
    };
    let sign_in_again = |lichess: &mock_lichess::MockLichess, frontend: &mut Frontend| {
        frontend.read_until("the failed check", |replies| has_type(replies, "AuthenticationCheckFailed"));
        lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
        frontend.send(json!({"type": "SaveToken", "token": "lip_new", "request_id": 770}));
        frontend.read_until("the new token", |replies| has_type(replies, "SignInReady"));
        frontend.send(json!({"type": "CompleteSignIn", "request_id": 770}));
        frontend.read_until("the new sign-in", |replies| has_type(replies, "TokenVerified"));
        assert_eq!(std::fs::read_to_string(frontend.config_dir().join("token")).unwrap(), "lip_new");
        assert!(!frontend.config_dir().join("token-minted").exists(), "a pasted token is not the app's own");
    };
    let revokes = |lichess: &mock_lichess::MockLichess| lichess.requests().iter().filter(|request| *request == REVOKE).count();

    let (lichess, mut frontend) = start("minted-kept", Some(digest("lio_old")), 200);
    frontend.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
    assert!(frontend.config_dir().join("token-minted").exists(), "starting up keeps the token the app's own");
    drop((frontend, lichess));

    // Marked as this build marks, and as an earlier build did (empty).
    for (name, mark) in [("minted-replaced", digest("lio_old")), ("minted-replaced-earlier", String::new())] {
        let (lichess, mut frontend) = start(name, Some(mark), 500);
        sign_in_again(&lichess, &mut frontend);
        let deadline = Instant::now() + Duration::from_secs(5);
        while revokes(&lichess) == 0 {
            assert!(Instant::now() < deadline, "the replaced QR token is revoked: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        drop((frontend, lichess));
    }

    // A seek open as the QR token is replaced is cancelled with it before it
    // is revoked: a cancel after would be refused, and the seek stay open
    // to pairing until lila noticed the hang-up.
    {
        const SEEK: &str = "POST /api/board/seek";
        const CANCEL_SEEK: &str = "DELETE /api/board/seek";
        let (lichess, mut frontend) = start("minted-replaced-seeking", Some(digest("lio_old")), 200);
        frontend.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
        lichess.stream(SEEK);
        lichess.route(CANCEL_SEEK, 204, json!({}));
        lichess.hold(CANCEL_SEEK);
        frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 771}));
        frontend.read_until("the open seek", |replies| {
            replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 771)
        });
        frontend.send(json!({"type": "SaveToken", "token": "lip_new", "request_id": 772}));
        frontend.read_until("the new token", |replies| has_type(replies, "SignInReady"));
        frontend.send(json!({"type": "CompleteSignIn", "request_id": 772}));
        frontend.read_until("the new sign-in", |replies| has_type(replies, "TokenVerified"));
        lichess.wait_for_request(CANCEL_SEEK);
        std::thread::sleep(Duration::from_millis(500));
        assert_eq!(revokes(&lichess), 0, "revoked before the seek was cancelled: {:#?}", lichess.requests());
        // A seek the new token opens meanwhile is that token's to withdraw:
        // it does not hold the replaced token's revocation.
        frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 773}));
        std::thread::sleep(Duration::from_millis(200));
        lichess.release(CANCEL_SEEK);
        frontend.read_until("the new token's seek", |replies| {
            replies.iter().any(|reply| reply["type"] == "SeekCreated" && reply["request_id"] == 773)
        });
        let deadline = Instant::now() + Duration::from_secs(5);
        while revokes(&lichess) == 0 {
            assert!(Instant::now() < deadline, "the replaced QR token is revoked: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(lichess.requests().iter().filter(|request| *request == CANCEL_SEEK).count(), 1,
            "the new seek stays open: {:#?}", lichess.requests());
        drop((frontend, lichess));
    }

    for (name, mark) in [("pasted-replaced", None), ("pasted-over-a-mark", Some(digest("lio_gone")))] {
        let (lichess, mut frontend) = start(name, mark, 500);
        sign_in_again(&lichess, &mut frontend);
        std::thread::sleep(Duration::from_millis(300));
        assert_eq!(revokes(&lichess), 0, "a pasted token is left alone: {:#?}", lichess.requests());
        drop((frontend, lichess));
    }
}

/// The player signs out and closes the app at once, while Lichess is still
/// revoking the token: the backend stays until the revocation is answered,
/// rather than leave a token live at Lichess that the tablet has forgotten.
#[cfg(feature = "test-endpoint")]
fn closing_the_app_waits_for_a_sign_outs_revocation() {
    const REVOKE: &str = "DELETE /api/token";
    let (lichess, frontend) = signed_in("revoke-on-exit");
    lichess.route(REVOKE, 204, json!({}));
    lichess.hold(REVOKE);
    frontend.send(json!({"type": "LogOut"}));
    lichess.wait_for_request(REVOKE);
    let answer_after = Duration::from_millis(800);
    let closed = std::thread::scope(|scope| {
        scope.spawn(|| {
            std::thread::sleep(answer_after);
            lichess.release(REVOKE);
        });
        let started = Instant::now();
        drop(frontend);
        started.elapsed()
    });
    assert!(closed >= answer_after - Duration::from_millis(100), "the backend left after {closed:?}");
}

/// The player approves a QR sign-in on the phone and closes the app while
/// Lichess is slow to trade the code: the token it then issues is one only
/// the tablet would know of. The backend stays for the trade, revokes that
/// token, and leaves once Lichess answers.
#[cfg(feature = "test-endpoint")]
fn closing_the_app_during_a_slow_qr_trade_revokes_its_token() {
    const TRADE: &str = "POST /api/token";
    const REVOKE: &str = "DELETE /api/token";
    let lichess = mock_lichess::MockLichess::start();
    lichess.route(TRADE, 200, json!({"token_type": "Bearer", "access_token": "lio_qr", "expires_in": 31_536_000}));
    lichess.route(REVOKE, 204, json!({}));
    lichess.hold(TRADE);
    let url = lichess.url();
    let mut frontend = Frontend::start_with("exit-during-trade", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    frontend.send(json!({"type": "StartLogin", "request_id": 1}));
    let replies = frontend.read_until("the code", |replies| has_type(replies, "LoginChallenge"));
    let challenge = replies.into_iter().find(|reply| reply["type"] == "LoginChallenge").unwrap();
    let authorize = challenge["authorize_url"].as_str().unwrap().to_owned();
    let (redirect, state) = (query_value(&authorize, "redirect_uri"), query_value(&authorize, "state"));
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    lichess.wait_for_request(TRADE);
    // Longer than a revocation may take, and shorter than the trade's own limit.
    let answer_after = Duration::from_secs(12);
    let closed = std::thread::scope(|scope| {
        scope.spawn(|| {
            std::thread::sleep(answer_after);
            lichess.release(TRADE);
        });
        let started = Instant::now();
        drop(frontend);
        started.elapsed()
    });
    assert!(lichess.requests().iter().any(|request| request == REVOKE), "the issued token is revoked: {:#?}", lichess.requests());
    assert!(closed < answer_after + Duration::from_secs(5), "the backend leaves once revoked: {closed:?}");
    drop(lichess);
}

/// A move whose answer is lost may have been played. The board rolls it
/// back, but the next move, which names no ply, waits for Lichess to show
/// the board: posted now it could land after an opponent's reply not seen.
#[cfg(feature = "test-endpoint")]
fn a_move_whose_answer_is_lost_holds_the_next() {
    const LOST: &str = "POST /api/board/game/g1/move/e2e4";
    let (lichess, mut frontend, mut board) = signed_in_board("lost-move", &[], human());
    lichess.hang_up(LOST);
    let make_move = |frontend: &mut Frontend, board: &BoardModel, request_id: u64, from: &str, to: &str| {
        frontend.send(json!({
            "type": "MakeMove", "from": from, "to": to, "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
        let replies = frontend.read_until("the move's answer", |replies| {
            replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == request_id)
        });
        replies.into_iter().find(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == request_id).unwrap()
    };
    let lost = make_move(&mut frontend, &board, 1, "e2", "e4");
    assert_eq!(lost["outcome_unknown"], true, "{lost}");
    let held = make_move(&mut frontend, &board, 2, "d2", "d4");
    assert_eq!(held["reason"], "Wait for the board to show whether your move was played.", "{held}");
    assert!(held.get("outcome_unknown").is_none(), "{held}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/d2d4")), "{:#?}", lichess.requests());
    // A takeback asked now could go to a board Lichess has moved past: there
    // an accept would propose one of ours, the move having declined theirs.
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "request_id": 4,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the takeback after the lost move", |replies| answered(replies, 4));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 4)).unwrap();
    assert_eq!((&refusal["type"], &refusal["message"]),
        (&json!("GameActionFailed"), &json!("Wait for the board to show whether your move was played.")), "{refusal}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/takeback/")), "{:#?}", lichess.requests());

    // Lichess played it, and the opponent answered: the board shows both.
    lichess.push(GAME, game_state(&["e2e4"], "started", None));
    lichess.push(GAME, game_state(&["e2e4", "e7e5"], "started", None));
    board.read(&mut frontend, "the lost move and its answer", 2);
    const NEXT: &str = "POST /api/board/game/g1/move/g1f3";
    lichess.route(NEXT, 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 3,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(NEXT);
    drop((frontend, lichess));
}

/// The hold on a lost move ends at the next line on the game stream, a
/// keepalive too: Lichess sends a played move's frame before it. The hold
/// keeps until then however long that takes.
#[cfg(feature = "test-endpoint")]
fn a_lost_move_is_released_by_the_next_stream_line() {
    const LOST: &str = "POST /api/board/game/g1/move/e2e4";
    const NEXT: &str = "POST /api/board/game/g1/move/d2d4";
    let (lichess, mut frontend, board) = signed_in_board("lost-move-line", &[], human());
    lichess.hang_up(LOST);
    lichess.route(NEXT, 200, json!({"ok": true}));
    let make_move = |frontend: &mut Frontend, request_id: u64, from: &str, to: &str| {
        frontend.send(json!({
            "type": "MakeMove", "from": from, "to": to, "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
    };
    let rejection = |frontend: &mut Frontend, request_id: u64| {
        let replies = frontend.read_until("the move's answer", |replies| {
            replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == request_id)
        });
        replies.into_iter().find(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == request_id).unwrap()
    };
    make_move(&mut frontend, 1, "e2", "e4");
    assert_eq!(rejection(&mut frontend, 1)["outcome_unknown"], true);
    // Well past the old five-second release, nothing has come on the stream.
    std::thread::sleep(Duration::from_secs(6));
    make_move(&mut frontend, 2, "d2", "d4");
    assert_eq!(rejection(&mut frontend, 2)["reason"], "Wait for the board to show whether your move was played.");
    assert!(!lichess.requests().iter().any(|request| request.starts_with(NEXT)), "{:#?}", lichess.requests());
    // A keepalive with no move frame before it: the move was not played.
    lichess.push_raw(GAME, "");
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut request_id = 3;
    while !lichess.requests().iter().any(|request| request.starts_with(NEXT)) {
        assert!(Instant::now() < deadline, "the keepalive never released the hold: {:#?}", lichess.requests());
        make_move(&mut frontend, request_id, "d2", "d4");
        std::thread::sleep(Duration::from_millis(200));
        request_id += 1;
    }
    drop((frontend, lichess));
}

/// lila starts a bulk pairing's clocks at its startClocksAt, and a challenge's
/// at an organizer's start-clocks call, with no frame on the Board stream and
/// no first-move deadline. On the account's turn the board reads the playing
/// list until its secondsLeft shows the clock running, then runs it, and stops
/// asking.
#[cfg(feature = "test-endpoint")]
fn a_clock_started_without_a_frame_runs_on_the_board() {
    const PLAYING: &str = "GET /api/account/playing";
    let (lichess, mut frontend, _board) = signed_in_board("start-clocks", &[], human());
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(PLAYING)).count();
    let reach = |count: usize| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while reads() < count {
            assert!(Instant::now() < deadline, "the playing list was not read: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    // A full clock is a clock not yet started: the board keeps it standing.
    let opened = reads();
    reach(opened + 1);
    lichess.route(PLAYING, 200, json!({"nowPlaying": [{
        "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "perf": "rapid", "speed": "rapid", "rated": false,
        "secondsLeft": 580, "source": "api", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }]}));
    let replies = frontend.read_until("the running clock", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["main_clock_paused"] == false)
    });
    let running = replies.iter().find(|reply| reply["type"] == "BoardState" && reply["main_clock_paused"] == false).unwrap();
    assert!(running["white_time_ms"].as_u64().is_some_and(|ms| (570_000..=580_000).contains(&ms)), "{running}");
    assert_eq!(running["black_time_ms"], 590_000, "the opponent's clock waits for its turn: {running}");
    let asked = reads();
    let settle = Instant::now() + Duration::from_millis(2_600);
    frontend.read_until("the probe to rest", |_| Instant::now() >= settle);
    assert_eq!(reads(), asked, "the running clock is not asked about again: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess limits the account event stream per account
/// (Limiters.eventStreamApi): a wait one account earned holds its own stream
/// only. Another account signed in meanwhile hears its events at once, and the
/// first account, back, still waits it out.
#[cfg(feature = "test-endpoint")]
fn an_account_stream_wait_holds_only_that_account() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in("stream-waits");
    let opened = || lichess.requests().iter().filter(|request| **request == format!("GET {EVENTS}")).count();
    let reach = |count: usize, what: &str| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while opened() < count {
            assert!(Instant::now() < deadline, "{what}: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    reach(1, "the event stream was never opened");
    lichess.end_stream(EVENTS, 429, json!({}));
    reach(2, "the stream was not retried");
    // The refusal is answered at once, but the backend records its wait on
    // reading it, which nothing reports: a sign-out first would drop it.
    std::thread::sleep(Duration::from_millis(500));
    let limited = opened();

    lichess.stream(EVENTS);
    lichess.route("DELETE /api/token", 204, json!({}));
    lichess.route("POST /api/token/test", 200, json!({
        "lip_other": {"userId": "other", "scopes": "board:play"}, "lip_me": {"userId": "me", "scopes": "board:play"},
    }));
    let switch = |frontend: &mut Frontend, token: &str, account: &str, request_id: u32| {
        frontend.send(json!({"type": "LogOut"}));
        frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
        lichess.route("GET /api/account", 200, json!({"id": account, "username": account, "perfs": {}}));
        frontend.send(json!({"type": "SaveToken", "token": token, "request_id": request_id}));
        frontend.read_until("the pasted token", |replies| has_type(replies, "SignInReady"));
        frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
        frontend.read_until("the sign-in", |replies| has_type(replies, "TokenVerified"));
    };
    switch(&mut frontend, "lip_other", "other", 140);
    reach(limited + 1, "another account's stream waited out the first one's limit");
    lichess.push(EVENTS, json!({"type": "notAnEventWeKnow"}));

    let before = opened();
    switch(&mut frontend, "lip_me", "me", 141);
    let settle = Instant::now() + Duration::from_millis(1500);
    frontend.read_until("the account's own wait", |_| Instant::now() >= settle);
    assert_eq!(opened(), before, "the limited account still waits: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess limiting challenge-detail reads holds only those reads: the accept
/// says so, a reloaded screen is told the cause, and a decline, which needs no
/// details, is still posted.
#[cfg(feature = "test-endpoint")]
fn a_limited_challenge_details_read_leaves_declining_open() {
    let (lichess, mut frontend) = signed_in("details-limit");
    let act = |frontend: &mut Frontend, kind: &str, id: &str, request_id: u64| {
        frontend.send(json!({"type": kind, "id": id, "request_id": request_id}));
        let replies = frontend.read_until("the invitation reply", |replies| answered(replies, request_id));
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    lichess.route("GET /api/challenge/busy0001/show", 429, json!({}));
    let waiting = act(&mut frontend, "AcceptChallenge", "busy0001", 610);
    assert_eq!(waiting["type"], "ChallengeActionFailed", "{waiting}");
    assert_eq!(waiting["message"], "Lichess is limiting challenge details. Try again in 60s.", "{waiting}");
    assert!(waiting["details_retry_after_ms"].as_u64().is_some_and(|wait| (55_000..=60_000).contains(&wait)), "{waiting}");
    assert_eq!(waiting["wait_reason"], "rate_limited", "{waiting}");
    assert!(waiting.get("retry_after_ms").is_none(), "declining stays open: {waiting}");
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded details wait", |replies| {
        has_type(replies, "TokenVerified") && has_type(replies, "ChallengeDetailsCooldown")
    });
    let replayed = replies.iter().find(|reply| reply["type"] == "ChallengeDetailsCooldown").unwrap();
    assert_eq!(replayed["wait_reason"], "rate_limited", "the reloaded screen keeps the cause: {replayed}");
    assert!(replayed["retry_after_ms"].as_u64().is_some_and(|wait| wait <= 60_000), "{replayed}");
    lichess.route("POST /api/challenge/busy0001/decline", 200, json!({"ok": true}));
    let declined = act(&mut frontend, "DeclineChallenge", "busy0001", 611);
    assert_eq!(declined["type"], "ChallengeDeclined", "{declined}");
    let posts = lichess.requests().iter().filter(|request| request.starts_with("POST /api/challenge/busy0001/")).count();
    assert_eq!(posts, 1, "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess drops the account event stream. The router reconnects on its own
/// and, with the first line, says events are back and reloads the challenge
/// list, so a challenge sent meanwhile shows; a game that started meanwhile
/// is announced from the reconnected stream.
#[cfg(feature = "test-endpoint")]
fn the_account_stream_reconnects_and_catches_up() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in("events");
    let opened = |count: usize| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while lichess.requests().iter().filter(|request| **request == format!("GET {EVENTS}")).count() < count {
            assert!(Instant::now() < deadline, "the event stream was not reopened: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    opened(1);
    let challenge = json!({
        "id": "c9", "url": "https://lichess.org/c9", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "correspondence",
        "timeControl": {"type": "correspondence", "daysPerTurn": 3}, "color": "random", "finalColor": "black",
        "perf": {"name": "Correspondence"}, "direction": "in",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge], "out": []}));
    lichess.close(EVENTS);
    opened(2);
    lichess.push(EVENTS, json!({"type": "gameStart", "game": {
        "id": "g2", "gameId": "g2", "fullId": "g2abcd", "color": "black", "fen": "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "e2e4", "source": "friend", "speed": "correspondence", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 259_200,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let listed = |reply: &Value| reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "c9";
    let replies = frontend.read_until("the caught-up account", |replies| {
        has_type(replies, "AccountEventsResumed") && has_type(replies, "GameStarted") && replies.iter().any(listed)
    });
    let started = replies.iter().find(|reply| reply["type"] == "GameStarted").unwrap();
    assert_eq!(started["game_id"], "g2", "{started}");
    assert_eq!(started["speed"], "correspondence", "{started}");
    assert_eq!(started["from_realtime_lobby"], false, "a friend's game waits for Resume: {started}");
    assert!(started.get("from_lobby").is_none(), "a friend's game is not from the lobby: {started}");
    let resumed = replies.iter().position(|reply| reply["type"] == "AccountEventsResumed").unwrap();
    assert!(resumed < replies.iter().position(listed).unwrap(), "events are back before the reloaded list: {replies:#?}");
    assert!(!has_type(&replies, "TokenInvalid") && !has_type(&replies, "AuthenticationRequired"), "{replies:#?}");

    // Each reconnect repeats the games in progress. A repeat updates the
    // Home row (here, the move made meanwhile) once, and announces nothing.
    lichess.close(EVENTS);
    opened(3);
    let moved = json!({"type": "gameStart", "game": {
        "id": "g2", "gameId": "g2", "fullId": "g2abcd", "color": "black", "fen": "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "hasMoved": true, "isMyTurn": false, "lastMove": "e7e5", "source": "friend", "speed": "correspondence", "rated": false,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 259_200,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }});
    lichess.push(EVENTS, moved.clone());
    lichess.push(EVENTS, moved);
    let replies = frontend.read_until("the repeated game", |replies| has_type(replies, "HomeGameUpdated"));
    let settle = Instant::now() + Duration::from_millis(300);
    let later = frontend.read_until("the repeat to settle", |_| Instant::now() >= settle);
    let updates: Vec<&Value> = replies.iter().chain(&later).filter(|reply| reply["type"] == "HomeGameUpdated").collect();
    assert_eq!(updates.len(), 1, "{replies:#?}\n{later:#?}");
    assert_eq!((&updates[0]["game"]["game_id"], &updates[0]["game"]["is_my_turn"], &updates[0]["game"]["last_move"]),
               (&json!("g2"), &json!(false), &json!("e7e5")), "{}", updates[0]);
    assert!(!replies.iter().chain(&later).any(|reply| reply["type"] == "GameStarted"), "{replies:#?}\n{later:#?}");
}

/// A withdrawn invitation, or one accepted on the phone, leaves the list as
/// soon as Lichess says so. A finish
/// event that calls the game rated cannot override the casual board. The
/// account stream waits out an outage, says when it is back, and a revoked
/// token on reconnecting signs the tablet out once.
#[cfg(feature = "test-endpoint")]
fn account_events_withdraw_invitations_finish_casually_and_wait_out_outages() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend, _board) = signed_in_board("account-events", &["e2e4"], human());
    let challenge = json!({
        "id": "inv00001", "url": "https://lichess.org/inv00001", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "perf": {"name": "Rapid"}, "direction": "in",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge.clone()], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    let listed = |reply: &Value| reply["type"] == "PendingChallenges" && reply.to_string().contains("inv00001");
    frontend.read_until("the invitation listed", |replies| replies.iter().any(listed));
    // The list read the event prompts is held, and would still list it: the
    // event alone takes the invitation off.
    lichess.hold("GET /api/challenge");
    lichess.push(EVENTS, json!({"type": "challengeCanceled", "challenge": challenge}));
    let replies = frontend.read_until("the withdrawn invitation gone", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && !listed(reply))
    });
    assert!(!replies.iter().any(listed), "{replies:#?}");
    let trimmed = replies.iter().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!(trimmed["cached"], true, "the kept list trimmed, not a read: {trimmed}");
    lichess.release("GET /api/challenge");
    let settle = Instant::now() + Duration::from_millis(400);
    let replies = frontend.read_until("the stale list", |_| Instant::now() >= settle);
    assert!(!replies.iter().any(listed), "a stale read does not bring it back: {replies:#?}");

    // An invitation accepted on the phone starts its game, which takes it off too.
    let mut accepted = challenge.clone();
    accepted["id"] = json!("inv00002");
    lichess.route("GET /api/challenge", 200, json!({"in": [accepted.clone()], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    let second = |reply: &Value| reply["type"] == "PendingChallenges" && reply.to_string().contains("inv00002");
    frontend.read_until("the second invitation listed", |replies| replies.iter().any(second));
    lichess.hold("GET /api/challenge");
    lichess.push(EVENTS, json!({"type": "gameStart", "game": {
        "id": "inv00002", "gameId": "inv00002", "fullId": "inv00002full", "color": "black",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": false,
        "lastMove": "", "source": "friend", "speed": "rapid", "rated": false, "secondsLeft": 600,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }}));
    let replies = frontend.read_until("the accepted invitation gone", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && !second(reply))
    });
    assert!(!replies.iter().any(second), "{replies:#?}");
    let trimmed = replies.iter().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!(trimmed["cached"], true, "the kept list trimmed, not a read: {trimmed}");
    lichess.release("GET /api/challenge");

    lichess.push(EVENTS, json!({"type": "gameFinish", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "status": {"id": 31, "name": "resign"}, "winner": "white",
        "rated": true, "source": "friend", "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "ratingDiff": 7,
    }}));
    let replies = frontend.read_until("the finish", |replies| has_type(replies, "GameFinished"));
    let finished = replies.iter().find(|reply| reply["type"] == "GameFinished").unwrap();
    assert_eq!(finished["rated"], false, "the casual board wins: {finished}");
    assert!(!has_type(&replies, "RatingDiff"), "nor does it name a rating change: {replies:#?}");

    // A rated finish for a game not on the board names the rating change; a
    // casual one, and an aborted one, name none.
    let finish = |id: &str, status: &str, diff: i32| json!({"type": "gameFinish", "game": {
        "id": id, "gameId": id, "fullId": format!("{id}full"), "color": "white", "status": {"id": 31, "name": status},
        "rated": true, "source": "friend", "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "ratingDiff": diff,
    }});
    lichess.push(EVENTS, finish("rated01", "aborted", -3));
    lichess.push(EVENTS, finish("rated02", "resign", 9));
    let diff = |reply: &Value| reply["type"] == "RatingDiff";
    let replies = frontend.read_until("the rated finish", |replies| replies.iter().any(diff));
    let diffs: Vec<&Value> = replies.iter().filter(|reply| diff(reply)).collect();
    assert_eq!(diffs, [&json!({"type": "RatingDiff", "game_id": "rated02", "rating_diff": 9})], "{replies:#?}");
    let rated = replies.iter().find(|reply| reply["type"] == "GameFinished" && reply["game_id"] == "rated02").unwrap();
    assert_eq!(rated["rated"], true, "{rated}");

    let opened = || lichess.requests().iter().filter(|request| **request == format!("GET {EVENTS}")).count();
    let before = opened();
    lichess.end_stream(EVENTS, 503, json!({}));
    lichess.route_with_headers(&format!("GET {EVENTS}"), 503, json!({}), &[("retry-after", "1")]);
    let deadline = Instant::now() + Duration::from_secs(10);
    while opened() < before + 1 {
        assert!(Instant::now() < deadline, "the stream was not retried: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.stream(EVENTS);
    lichess.push(EVENTS, json!({"type": "notAnEventWeKnow"}));
    let replies = frontend.read_until("the account back", |replies| has_type(replies, "AccountEventsResumed"));
    assert!(!has_type(&replies, "TokenInvalid"), "{replies:#?}");
    let retries = opened() - before;
    assert_eq!(retries, 2, "one refused try, then the open stream: {:#?}", lichess.requests());

    lichess.end_stream(EVENTS, 401, json!({"error": "No such token"}));
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "TokenInvalid"));
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    assert_eq!(invalid["reason"], "Lichess rejected the current sign-in. Sign in again.", "{invalid}");
    let settle = Instant::now() + Duration::from_millis(2500);
    let later = frontend.read_until("the backend to settle", |_| Instant::now() >= settle);
    assert!(!has_type(&later, "TokenInvalid"), "signed out once: {later:#?}");
    assert_eq!(opened() - before, 3, "no retry after the rejection: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess is slow to answer our move's POST, but the game stream echoes the
/// move and brings the opponent's reply first. The board moves on; the slow
/// answer, when it comes, is a failure for a move Lichess already played, and
/// the board pays it no heed. The next move is posted as usual. A slow
/// resignation overtaken by the opponent's gets no late refusal either.
#[cfg(feature = "test-endpoint")]
fn a_reply_that_overtakes_our_slow_move() {
    const OURS: &str = "POST /api/board/game/g1/move/e2e4";
    let (lichess, mut frontend, mut board) = signed_in_board("overtaken", &[], human());
    let settle = |frontend: &mut Frontend, what: &str| {
        let until = Instant::now() + Duration::from_millis(400);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    lichess.route(OURS, 200, json!({"ok": true}));
    lichess.hold(OURS);
    lichess.route("POST /api/board/game/g1/move/d2d4", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "e2", "to": "e4", "request_id": 280,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(OURS);
    let replies = settle(&mut frontend, "the move while Lichess is slow");
    let preview = replies.iter().find(|reply| reply["type"] == "MovePreview").unwrap_or_else(|| panic!("{replies:#?}"));
    assert_eq!((&preview["request_id"], &preview["turn"]), (&json!(280), &json!("black")), "{preview}");
    assert!(!has_type(&replies, "MoveSubmitted") && !has_type(&replies, "MoveRejected"), "{replies:#?}");

    lichess.push(GAME, game_state(&["e2e4"], "started", None));
    lichess.push(GAME, game_state(&["e2e4", "e7e5"], "started", None));
    board.read(&mut frontend, "the reply before our POST returns", 2);
    assert_eq!(board.sans, ["e4", "e5"]);
    assert_eq!(board.last["turn"], "white", "{}", board.last);
    lichess.route(OURS, 400, json!({"error": "Not your turn, or game already over"}));
    lichess.release(OURS);
    let replies = settle(&mut frontend, "the slow answer");
    assert!(!has_type(&replies, "MoveRejected") && !has_type(&replies, "MoveSubmitted"), "nothing late for a settled move: {replies:#?}");
    assert!(!has_type(&replies, "BoardState"), "the board stays put: {replies:#?}");
    frontend.send(json!({
        "type": "MakeMove", "from": "d2", "to": "d4", "request_id": 281,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    board.read(&mut frontend, "the next move, posted at once", 3);
    assert_eq!(board.sans, ["e4", "e5", "d4"]);
    assert!(board.others.iter().any(|reply| reply["type"] == "MoveSubmitted" && reply["from"] == "d2"), "{:#?}", board.others);

    lichess.push(GAME, game_state(&["e2e4", "e7e5", "d2d4"], "started", None));
    let replies = settle(&mut frontend, "the echo of the next move");
    for reply in replies.iter().filter(|reply| reply["type"] == "BoardState") {
        assert!(reply.get("appended_move").is_none(), "the echo adds nothing: {reply}");
    }
    let posted: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(posted, [OURS, "POST /api/board/game/g1/move/d2d4"], "each move posted once");

    // The opponent resigns while our own slow resignation is on its way;
    // Lichess's late refusal of ours is not shown on the finished board.
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    lichess.route(RESIGN, 400, json!({"error": "This game cannot be resigned"}));
    lichess.hold(RESIGN);
    frontend.send(json!({"type": "Resign", "request_id": 282, "expected_game_id": "g1"}));
    lichess.wait_for_request(RESIGN);
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "d2d4"], "resign", Some("white")));
    let replies = frontend.read_until("the opponent's resignation", |replies| has_type(replies, "GameFinished"));
    assert_eq!(replies.iter().find(|reply| reply["type"] == "GameFinished").unwrap()["game_id"], "g1");
    lichess.release(RESIGN);
    let replies = settle(&mut frontend, "the late refusal");
    assert!(!replies.iter().any(|reply| reply["request_id"] == 282), "nothing late for a finished game: {replies:#?}");
    frontend.assert_alive("after the slow answers");
}

/// Lichess is slow with the game list, and Home asks again before it
/// answers: a games-only refresh after a full one, as a game event sends.
/// Only the newest games read is answered, as Home only takes the newest;
/// the full refresh's ratings are not abandoned.
#[cfg(feature = "test-endpoint")]
fn overlapping_home_refreshes_answer_the_newest() {
    const PLAYING: &str = "GET /api/account/playing";
    let (lichess, mut frontend) = signed_in("overlap");
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(PLAYING)).count();
    let before = reads();
    lichess.hold(PLAYING);
    frontend.send(json!({"type": "RequestHome", "request_id": 290}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while reads() < before + 1 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    frontend.send(json!({"type": "RequestHome", "request_id": 291, "games_only": true}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while reads() < before + 2 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(10));
    }
    let replies = frontend.read_until("the ratings of the full refresh", |replies| {
        replies.iter().any(|reply| reply["type"] == "HomeRatings" && reply["request_id"] == 290)
    });
    assert!(!has_type(&replies, "HomeState"), "the games are still loading: {replies:#?}");
    lichess.release(PLAYING);
    let mut replies = frontend.read_until("the newest games", |replies| {
        replies.iter().any(|reply| reply["type"] == "HomeState" && reply["request_id"] == 291)
    });
    let until = Instant::now() + Duration::from_millis(400);
    replies.extend(frontend.read_until("anything late", |_| Instant::now() >= until));
    let states: Vec<&Value> = replies.iter().filter(|reply| reply["type"] == "HomeState").collect();
    assert_eq!(states.len(), 1, "the replaced read is not answered: {states:#?}");
    assert!(states[0].to_string().contains(r#""game_id":"g1""#), "{}", states[0]);
    assert!(!replies.iter().any(|reply| reply["request_id"] == 290), "nothing for the replaced read: {replies:#?}");
    assert_eq!(reads(), before + 2, "{:#?}", lichess.requests());
}

/// The challenger withdraws an invitation while Lichess is slow to answer
/// our accept. A second tap is not sent again, a decline meanwhile is refused
/// on the tablet, the row goes, and Lichess's late "Not found" is told as a
/// challenge that is no longer there.
#[cfg(feature = "test-endpoint")]
fn a_challenge_withdrawn_while_we_accept() {
    const ACCEPT: &str = "POST /api/challenge/c2/accept";
    let (lichess, mut frontend) = signed_in("withdrawn");
    let challenge = json!({
        "id": "c2", "url": "https://lichess.org/c2", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "finalColor": "white", "perf": {"name": "Rapid"}, "direction": "in",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge.clone()], "out": []}));
    lichess.push("/api/stream/event", json!({"type": "challenge", "challenge": challenge.clone()}));
    frontend.read_until("the challenge on Home", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "c2")
    });
    lichess.route(ACCEPT, 404, json!({"error": "Not found"}));
    lichess.hold(ACCEPT);
    frontend.send(json!({"type": "AcceptChallenge", "id": "c2", "request_id": 81}));
    lichess.wait_for_request(ACCEPT);
    frontend.send(json!({"type": "AcceptChallenge", "id": "c2", "request_id": 81}));
    frontend.send(json!({"type": "DeclineChallenge", "id": "c2", "request_id": 82}));
    let refused = |reply: &Value| reply["type"] == "ChallengeActionFailed" && reply["request_id"] == 82;
    let replies = frontend.read_until("the decline meanwhile", |replies| replies.iter().any(refused));
    let reply = replies.iter().find(|reply| refused(reply)).unwrap();
    assert_eq!(reply["message"], "A challenge response is already in progress.", "{reply}");

    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    let mut withdrawn = challenge;
    withdrawn["status"] = json!("canceled");
    lichess.push("/api/stream/event", json!({"type": "challengeCanceled", "challenge": withdrawn}));
    frontend.read_until("the row to go", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply["challenges"] == json!([]))
    });
    lichess.release(ACCEPT);
    let failed = |reply: &Value| reply["type"] == "ChallengeActionFailed" && reply["request_id"] == 81;
    let replies = frontend.read_until("the late answer", |replies| replies.iter().any(failed));
    let reply = replies.iter().find(|reply| failed(reply)).unwrap();
    assert_eq!(reply["message"], "This challenge is no longer available.", "{reply}");
    assert_eq!(reply["challenge_id"], "c2", "{reply}");
    assert_eq!(reply["gone"], true, "no read brings it back: {reply}");
    let calls: Vec<String> = lichess.requests().into_iter().filter(|request| request.starts_with("POST /api/challenge/")).collect();
    assert_eq!(calls, [ACCEPT], "accepted once and nothing declined: {calls:#?}");
    assert!(!has_type(&replies, "GameStarted") && !has_type(&replies, "ChallengeAccepted"), "{replies:#?}");
}

/// The frontend reloads while Lichess is slow to confirm the saved sign-in.
/// The reloaded screen gets its settings and one answer once Lichess does,
/// not a sign-out and not two answers.
#[cfg(feature = "test-endpoint")]
fn a_reload_during_the_saved_sign_in_check() {
    const ACCOUNT: &str = "GET /api/account";
    let lichess = mock_lichess::MockLichess::start();
    lichess.route(ACCOUNT, 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.hold(ACCOUNT);
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play"}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let mut frontend = Frontend::start_with("reload-check", |dir| {
        std::fs::write(dir.join("token"), "saved-token").unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    let settle = |frontend: &mut Frontend, what: &str, ms: u64| {
        let until = Instant::now() + Duration::from_millis(ms);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    let unanswered = |replies: &[Value]| !has_type(replies, "TokenVerified") && !has_type(replies, "AuthenticationRequired")
        && !has_type(replies, "TokenInvalid") && !has_type(replies, "AuthenticationCheckFailed");
    frontend.send_raw(NEW_COORDINATOR, "");
    lichess.wait_for_request(ACCOUNT);
    let replies = settle(&mut frontend, "the check while Lichess is slow", 300);
    assert!(has_type(&replies, "SettingsState") && unanswered(&replies), "{replies:#?}");
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = settle(&mut frontend, "the reload during the check", 300);
    assert!(has_type(&replies, "SettingsState") && unanswered(&replies), "the reloaded screen gets its settings: {replies:#?}");
    lichess.release(ACCOUNT);
    let mut replies = frontend.read_until("the sign-in", |replies| has_type(replies, "TokenVerified"));
    replies.extend(settle(&mut frontend, "anything after the sign-in", 500));
    let verified: Vec<&Value> = replies.iter().filter(|reply| reply["type"] == "TokenVerified").collect();
    assert_eq!(verified.len(), 1, "one answer: {replies:#?}");
    assert_eq!(verified[0]["username"], "Me");
    assert!(!has_type(&replies, "AuthenticationRequired") && !has_type(&replies, "TokenInvalid"), "{replies:#?}");
    let reads = lichess.requests().iter().filter(|request| *request == ACCOUNT).count();
    assert!(reads <= 2, "at most one fresh check for the reload: {:#?}", lichess.requests());
    assert!(frontend.config_dir().join("token").exists());
    frontend.send(json!({"type": "RequestHome", "request_id": 310}));
    frontend.read_until("Home after the sign-in", |replies| answered(replies, 310));
}

/// An arena game: berserk is offered before the first move and gone once
/// taken, abort is not offered, and Lichess's refusal of a draw claim is
/// shown with its reason. Leaving another game changes nothing; leaving this
/// one hangs up its stream and refuses moves until the game is resumed.
#[cfg(feature = "test-endpoint")]
fn an_arena_game_berserks_claims_a_draw_and_is_left() {
    let (lichess, mut frontend) = signed_in("arena");
    let settle = |frontend: &mut Frontend, what: &str| {
        let until = Instant::now() + Duration::from_millis(300);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    let mut full = game_full(&[], human());
    full["tournamentId"] = json!("arena1");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full.clone());
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the arena board", 0);
    assert_eq!((&board.last["can_berserk"], &board.last["can_abort"]), (&json!(true), &json!(false)), "{}", board.last);

    lichess.route("POST /api/board/game/g1/berserk", 200, json!({"ok": true}));
    frontend.send(json!({"type": "Berserk", "request_id": 320, "expected_game_id": "g1"}));
    let done = |reply: &Value| reply["type"] == "GameActionCompleted" && reply["request_id"] == 320;
    let replies = frontend.read_until("the berserk", |replies| {
        replies.iter().any(done) && replies.iter().any(|reply| reply["type"] == "BoardState" && reply["can_berserk"] == false)
    });
    assert_eq!(replies.iter().find(|reply| done(reply)).unwrap()["action"], "Berserk");

    lichess.route("POST /api/board/game/g1/claim-draw", 400, json!({"error": "Cannot claim a draw"}));
    frontend.send(json!({"type": "ClaimDraw", "request_id": 321, "expected_game_id": "g1"}));
    let failed = |reply: &Value| reply["type"] == "GameActionFailed" && reply["request_id"] == 321;
    let replies = frontend.read_until("the refused claim", |replies| replies.iter().any(failed));
    let claim = replies.iter().find(|reply| failed(reply)).unwrap();
    assert_eq!((&claim["action"], &claim["message"]), (&json!("ClaimDraw"), &json!("Cannot claim a draw")), "{claim}");

    let hung_up = || lichess.requests().iter().filter(|request| **request == format!("CLOSED GET {GAME}")).count();
    frontend.send(json!({"type": "LeaveGame", "game_id": "g9"}));
    settle(&mut frontend, "leaving another game");
    assert_eq!(hung_up(), 0, "{:#?}", lichess.requests());
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while hung_up() == 0 {
        assert!(Instant::now() < deadline, "the stream was not hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({
        "type": "MakeMove", "from": "e2", "to": "e4", "request_id": 322,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let refused = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == 322;
    let replies = frontend.read_until("a move after leaving", |replies| replies.iter().any(refused));
    assert_eq!(replies.iter().find(|reply| refused(reply)).unwrap()["reason"], "No active game");
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/")), "{:#?}", lichess.requests());

    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let mut again = BoardModel::default();
    again.read(&mut frontend, "the board resumed", 0);
    assert!(again.position_id > board.position_id, "a new position for the new attachment");
    let streams = lichess.requests().iter().filter(|request| request.starts_with(&format!("GET {GAME}"))).count();
    assert_eq!(streams, 2, "{:#?}", lichess.requests());
    drop((frontend, lichess));

    // An arena made without berserk: its tournament lists no berserkable, read
    // once, and the open board stops offering it. The board asks for the read
    // itself: lila keeps only the last 32 announcements of the account
    // stream's connect burst, which leads with clock games, so an account
    // with many games may never hear of this one.
    let (lichess, mut frontend) = signed_in("arena-no-berserk");
    const ARENA: &str = "GET /api/tournament/arena2";
    lichess.route(ARENA, 200, json!({"id": "arena2", "fullName": "No Berserk Arena", "system": "arena"}));
    lichess.hold_next(ARENA);
    let mut full = game_full(&[], human());
    full["tournamentId"] = json!("arena2");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the arena board", 0);
    assert_eq!(board.last["can_berserk"], true, "unread, berserk stays on offer");
    lichess.wait_for_request(ARENA);
    lichess.release(ARENA);
    frontend.read_until("the board without berserk, never announced", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["can_berserk"] == false)
    });
    let start = json!({"type": "gameStart", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "hasMoved": false, "isMyTurn": true, "lastMove": "", "source": "arena", "speed": "rapid", "rated": true,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
        "tournamentId": "arena2",
    }});
    // Announced, twice, the arena is not read again.
    lichess.push("/api/stream/event", start.clone());
    lichess.push("/api/stream/event", start);
    let until = Instant::now() + Duration::from_millis(300);
    let replies = frontend.read_until("the announcements", |_| Instant::now() >= until);
    assert!(!replies.iter().any(|reply| reply["type"] == "BoardState" && reply["can_berserk"] == true), "{replies:#?}");
    let reads = lichess.requests().iter().filter(|request| *request == ARENA).count();
    assert_eq!(reads, 1, "{:#?}", lichess.requests());

    // A board opened again keeps what the arena said.
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the stream was not hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let mut full = game_full(&[], human());
    full["tournamentId"] = json!("arena2");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let mut again = BoardModel::default();
    again.read(&mut frontend, "the arena board reopened", 0);
    assert_eq!(again.last["can_berserk"], false, "{}", again.last);
}

#[cfg(feature = "test-endpoint")]
fn query_value(url: &str, name: &str) -> String {
    let raw = url.split(['?', '&']).find_map(|pair| pair.strip_prefix(&format!("{name}="))).unwrap_or_else(|| panic!("{name} in {url}"));
    let mut bytes = Vec::new();
    let mut iter = raw.bytes();
    while let Some(byte) = iter.next() {
        if byte == b'%' {
            let hex: String = [iter.next().unwrap() as char, iter.next().unwrap() as char].into_iter().collect();
            bytes.push(u8::from_str_radix(&hex, 16).unwrap());
        } else {
            bytes.push(byte);
        }
    }
    String::from_utf8(bytes).unwrap()
}

#[cfg(feature = "test-endpoint")]
fn phone_visits(redirect_uri: &str, query: &str) -> String {
    use std::io::{Read, Write};
    let address = redirect_uri.trim_start_matches("http://").trim_end_matches('/');
    let mut stream = std::net::TcpStream::connect(address).unwrap();
    stream.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
    // The headers trail the request line, as they can over a slow network:
    // the page must still arrive whole.
    write!(stream, "GET /?{query} HTTP/1.1\r\n").unwrap();
    std::thread::sleep(Duration::from_millis(50));
    write!(stream, "Host: {address}\r\nConnection: close\r\n\r\n").unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).expect("the page arrives whole");
    response
}

/// The QR code names the tablet's LAN address, found as the backend finds it.
#[cfg(feature = "test-endpoint")]
fn has_routable_address() -> bool {
    std::net::UdpSocket::bind("0.0.0.0:0")
        .and_then(|socket| socket.connect("1.1.1.1:80").and_then(|()| socket.local_addr()))
        .is_ok_and(|address| !address.ip().is_loopback() && !address.ip().is_unspecified())
}

/// Lichess sends the challenge list's headers, then the tablet sleeps
/// before the body comes. The read ends at the wake, not after its wait
/// runs again awake, and the player reads plain words, not the internal
/// timeout's.
#[cfg(feature = "test-endpoint")]
fn a_reply_slept_on_mid_body_fails_at_the_wake() {
    const LIST: &str = "/api/challenge";
    let (lichess, mut frontend) = signed_in("slept-mid-body");
    // Headers at once, a body never.
    lichess.stream_as(LIST, "application/json");
    frontend.send(json!({"type": "RequestChallenges"}));
    let deadline = Instant::now() + Duration::from_secs(10);
    while !lichess.stream_open(LIST) {
        assert!(Instant::now() < deadline, "the list was not asked for: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 25_000}));
    let woke = Instant::now();
    let replies = frontend.read_until("the list cut off by the sleep", |replies| has_type(replies, "ChallengesLoadFailed"));
    assert!(woke.elapsed() < Duration::from_secs(3), "failed {:?} after the wake", woke.elapsed());
    let failed = replies.into_iter().find(|reply| reply["type"] == "ChallengesLoadFailed").unwrap();
    let message = failed["message"].as_str().unwrap();
    assert!(message.starts_with("Couldn't load challenges. ") && !message.contains("timed out"), "{failed}");
}

/// A move is posted, and the tablet sleeps before Lichess answers. At the
/// wake the move is reported as one whose outcome is unknown, at once and
/// in plain words, and the board settles it when Lichess shows it played.
#[cfg(feature = "test-endpoint")]
fn a_move_slept_on_is_settled_at_the_wake() {
    const MOVE: &str = "POST /api/board/game/g1/move/e2e4";
    let (lichess, mut frontend, mut board) = signed_in_board("slept-move", &[], human());
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.hold(MOVE);
    frontend.send(json!({
        "type": "MakeMove", "from": "e2", "to": "e4", "request_id": 1,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    // Past the request's 20 seconds, short of the stream's 30.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 21_000}));
    let woke = Instant::now();
    let answered = |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == 1;
    let replies = frontend.read_until("the move slept on", |replies| replies.iter().any(answered));
    assert!(woke.elapsed() < Duration::from_secs(3), "answered {:?} after the wake", woke.elapsed());
    let lost = replies.into_iter().find(answered).unwrap();
    assert_eq!((&lost["outcome_unknown"], &lost["reason"]), (&json!(true), &json!("Lichess didn't answer in time. Try again.")), "{lost}");
    // The frame read after the sleep is not taken as of the wake: the
    // stream is opened again, and its snapshot settles the move.
    lichess.push(GAME, game_state(&["e2e4"], "started", None));
    let deadline = Instant::now() + Duration::from_secs(10);
    while count_opens(&lichess) < 2 {
        assert!(Instant::now() < deadline, "the stream was not opened again: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.push(GAME, game_full(&["e2e4"], human()));
    board.read(&mut frontend, "the move Lichess played", 1);
    assert_eq!(board.sans, ["e4"]);
    assert_eq!(lichess.requests().iter().filter(|request| *request == MOVE).count(), 1, "{:#?}", lichess.requests());
}

/// The proxy in front of lila answers a move 504, having stopped waiting
/// for lila, which may still play it: the move is reported as one whose
/// outcome is unknown and the board settles it when Lichess shows it. A 502
/// (lila was not there to take it) is a plain refusal.
#[cfg(feature = "test-endpoint")]
fn a_move_the_gateway_timed_out_is_settled_when_shown() {
    const MOVE: &str = "POST /api/board/game/g1/move/e2e4";
    let (lichess, mut frontend, mut board) = signed_in_board("gateway-move", &[], human());
    let html = [("content-type", "text/html")];
    lichess.route_raw(MOVE, 504, "<html>504 Gateway Time-out</html>".into(), &html);
    frontend.send(json!({
        "type": "MakeMove", "from": "e2", "to": "e4", "request_id": 1,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let answered = |id: u64| move |reply: &Value| reply["type"] == "MoveRejected" && reply["request_id"] == id;
    let replies = frontend.read_until("the move the gateway lost", |replies| replies.iter().any(answered(1)));
    let lost = replies.into_iter().find(answered(1)).unwrap();
    assert_eq!((&lost["outcome_unknown"], &lost["reason"]), (&json!(true), &json!("Lichess didn't answer in time. Try again.")), "{lost}");
    lichess.push(GAME, game_state(&["e2e4"], "started", None));
    board.read(&mut frontend, "the move Lichess played", 1);
    assert_eq!(board.sans, ["e4"]);
    assert_eq!(lichess.requests().iter().filter(|request| *request == MOVE).count(), 1, "{:#?}", lichess.requests());

    lichess.push(GAME, game_state(&["e2e4", "d7d5"], "started", None));
    board.read(&mut frontend, "the opponent's reply", 2);
    lichess.route_raw("POST /api/board/game/g1/move/e4d5", 502, "<html>502 Bad Gateway</html>".into(), &html);
    frontend.send(json!({
        "type": "MakeMove", "from": "e4", "to": "d5", "request_id": 2,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the move lila never took", |replies| replies.iter().any(answered(2)));
    let refused = replies.into_iter().find(answered(2)).unwrap();
    assert_eq!((refused.get("outcome_unknown"), &refused["reason"]),
        (None, &json!("Lichess is having trouble. Try again shortly.")), "{refused}");
}

/// Lichess cancels a sent challenge in its store without a word on the
/// challenge's stream, as a second challenge to the same player from
/// lichess.org does. Within a minute the tablet reads its status and tells
/// the player it was canceled, rather than waiting on it for good. (The
/// minute is staged as a sleep, short of the stream's 75 idle seconds.)
#[cfg(feature = "test-endpoint")]
fn a_challenge_canceled_quietly_is_noticed() {
    const FRIEND: &str = "POST /api/challenge/friend";
    const SHOW: &str = "GET /api/challenge/qc000001/show";
    let (lichess, mut frontend) = signed_in("quiet-cancel");
    lichess.route(SHOW, 200, json!({"id": "qc000001", "status": "created"}));
    lichess.stream(FRIEND);
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 5, "increment": 3,
        "rated": false, "color": "white", "request_id": 9299,
    }));
    lichess.push(FRIEND, json!({"id": "qc000001", "url": "https://lichess.org/qc000001", "status": "created"}));
    frontend.read_until("the waiting challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "qc000001")
    });
    lichess.route(SHOW, 200, json!({"id": "qc000001", "status": "canceled"}));
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 61_000}));
    let woke = Instant::now();
    let resolved = |reply: &Value| reply["type"] == "ChallengeResolved" && reply["game_id"] == "qc000001";
    let replies = frontend.read_until("the quietly canceled challenge", |replies| replies.iter().any(resolved));
    assert!(woke.elapsed() < Duration::from_secs(3), "noticed {:?} after the minute", woke.elapsed());
    let resolution = replies.into_iter().find(resolved).unwrap();
    assert_eq!(resolution["error"], "The challenge was canceled on Lichess.", "{resolution}");
    assert!(resolution.get("connection_lost").is_none(), "{resolution}");
    assert!(!lichess.requests().iter().any(|request| request.ends_with("/cancel")), "nothing to withdraw: {:#?}", lichess.requests());
}

/// The tablet sleeps on the QR code past its five minutes. At the wake the
/// sign-in says the code expired, at once rather than five minutes later,
/// and the tablet stops listening for the phone; nothing is traded.
#[cfg(feature = "test-endpoint")]
fn a_qr_code_slept_past_expires_at_the_wake() {
    if !has_routable_address() {
        println!("appload_router: slept QR code skipped, this machine has no routable address");
        return;
    }
    let lichess = mock_lichess::MockLichess::start();
    let url = lichess.url();
    let mut frontend = Frontend::start_with("qr-slept", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the signed-out screen", |replies| has_type(replies, "AuthenticationRequired"));
    frontend.send(json!({"type": "StartLogin", "request_id": 501}));
    let code = |reply: &Value| reply["type"] == "LoginChallenge" && reply["request_id"] == 501;
    let replies = frontend.read_until("the sign-in code", |replies| replies.iter().any(code));
    let challenge = replies.into_iter().find(code).unwrap();
    let redirect = query_value(challenge["authorize_url"].as_str().unwrap(), "redirect_uri");
    let address = redirect.trim_start_matches("http://").trim_end_matches('/').to_owned();
    assert!(std::net::TcpStream::connect(&address).is_ok(), "the code listens at {address}");
    // A sleep short of the five minutes leaves the code standing.
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 200_000}));
    let failed = |reply: &Value| reply["type"] == "LoginFailed" && reply["request_id"] == 501;
    let until = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the code after a short sleep", |_| Instant::now() >= until);
    assert!(!replies.iter().any(failed), "the code outlived a short sleep: {replies:#?}");
    assert!(std::net::TcpStream::connect(&address).is_ok(), "the code still listens at {address}");
    frontend.send(json!({"type": "SimulateSleep", "milliseconds": 101_000}));
    let woke = Instant::now();
    let replies = frontend.read_until("the expired code", |replies| replies.iter().any(failed));
    assert!(woke.elapsed() < Duration::from_secs(3), "expired {:?} after the wake", woke.elapsed());
    assert_eq!(replies.into_iter().find(failed).unwrap()["reason"], "The sign-in code expired. Start again.");
    let deadline = Instant::now() + Duration::from_secs(5);
    while std::net::TcpStream::connect(&address).is_ok() {
        assert!(Instant::now() < deadline, "an expired code still listens at {address}");
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!lichess.requests().iter().any(|request| request == "POST /api/token"), "nothing to trade: {:#?}", lichess.requests());
}

/// Signing in with the QR code, the phone played by the test: a cancelled
/// code stops listening; a sign-in declined on the phone and a code Lichess
/// refuses are reported; a visit with the wrong state is turned away and
/// trades nothing; the right one trades the code for a token, which is saved
/// only once the player continues. A token the sign-in cannot use is revoked,
/// even one Lichess issues after a cancel cut the trade short.
#[cfg(feature = "test-endpoint")]
fn a_qr_sign_in_from_the_phone() {
    const TOKEN: &str = "POST /api/token";
    if !has_routable_address() {
        println!("appload_router: QR sign-in skipped, this machine has no routable address");
        return;
    }
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"lio_qr": {"userId": "me", "scopes": "board:play,challenge:read,challenge:write"}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let base = url.clone();
    let mut frontend = Frontend::start_with("qr", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the signed-out screen", |replies| has_type(replies, "AuthenticationRequired"));
    let settle = |frontend: &mut Frontend, what: &str| {
        let until = Instant::now() + Duration::from_millis(400);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    let start = |frontend: &mut Frontend, request_id: u64| {
        frontend.send(json!({"type": "StartLogin", "request_id": request_id}));
        let replies = frontend.read_until("the sign-in code", |replies| {
            replies.iter().any(|reply| reply["type"] == "LoginChallenge" && reply["request_id"] == request_id)
        });
        let challenge = replies.into_iter().find(|reply| reply["type"] == "LoginChallenge").unwrap();
        let authorize = challenge["authorize_url"].as_str().unwrap().to_owned();
        assert!(authorize.starts_with(&format!("{base}/oauth?response_type=code&client_id=remarkable-lichess&")), "{authorize}");
        assert!(authorize.contains("scope=board%3Aplay") && authorize.contains("code_challenge_method=S256"), "{authorize}");
        assert!(challenge["qr_size"].as_u64().is_some_and(|size| size >= 21), "{challenge}");
        assert_eq!(challenge["expires_in_secs"], 300, "{challenge}");
        (query_value(&authorize, "redirect_uri"), query_value(&authorize, "state"))
    };
    let exchanges = || lichess.requests().iter().filter(|request| *request == TOKEN).count();

    let (redirect, _) = start(&mut frontend, 401);
    frontend.send(json!({"type": "StartLogin", "request_id": 401}));
    let replies = settle(&mut frontend, "a repeated start");
    assert!(!has_type(&replies, "LoginChallenge"), "the same request keeps its code: {replies:#?}");
    frontend.send(json!({"type": "CancelLogin", "request_id": 401}));
    let address = redirect.trim_start_matches("http://").trim_end_matches('/').to_owned();
    let deadline = Instant::now() + Duration::from_secs(5);
    while std::net::TcpStream::connect(&address).is_ok() {
        assert!(Instant::now() < deadline, "a cancelled code still listens at {address}");
        std::thread::sleep(Duration::from_millis(20));
    }

    let (redirect, state) = start(&mut frontend, 404);
    let page = phone_visits(&redirect, &format!("error=access_denied&error_description=The+user+denied+access&state={state}"));
    assert!(page.starts_with("HTTP/1.1 200") && page.contains("Sign-in was cancelled."), "{page}");
    let declined = |reply: &Value| reply["type"] == "LoginFailed" && reply["request_id"] == 404;
    let replies = frontend.read_until("the declined sign-in", |replies| replies.iter().any(declined));
    assert_eq!(replies.iter().find(|reply| declined(reply)).unwrap()["reason"], "Lichess declined the sign-in: The user denied access");
    assert_eq!(exchanges(), 0, "nothing to trade: {:#?}", lichess.requests());

    lichess.route(TOKEN, 400, json!({"error": "invalid_grant", "error_description": "The code has expired"}));
    let (redirect, state) = start(&mut frontend, 402);
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    let failed = |reply: &Value| reply["type"] == "LoginFailed" && reply["request_id"] == 402;
    let replies = frontend.read_until("the refused code", |replies| replies.iter().any(failed));
    assert_eq!(replies.iter().find(|reply| failed(reply)).unwrap()["reason"], "Lichess rejected the sign-in: The code has expired");
    assert!(!frontend.config_dir().join("token").exists());

    lichess.route(TOKEN, 200, json!({"token_type": "Bearer", "access_token": "lio_qr", "expires_in": 31_536_000}));
    // A minted token lives a year at Lichess: one the sign-in cannot use is
    // revoked, whether verification fails or the player walks away.
    lichess.route("DELETE /api/token", 200, json!({}));
    let revokes = || lichess.requests().iter().filter(|request| *request == "DELETE /api/token").count();
    let wait_for_revokes = |count: usize| {
        let deadline = Instant::now() + Duration::from_secs(5);
        while revokes() < count {
            assert!(Instant::now() < deadline, "the unused token was not revoked: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    let grant = json!({"lio_qr": {"userId": "me", "scopes": "board:play,challenge:read,challenge:write"}});
    lichess.route("POST /api/token/test", 200, json!({"lio_qr": null}));
    let (redirect, state) = start(&mut frontend, 405);
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    let unconfirmed = |reply: &Value| reply["type"] == "LoginFailed" && reply["request_id"] == 405;
    frontend.read_until("the unconfirmed token", |replies| replies.iter().any(unconfirmed));
    wait_for_revokes(1);
    lichess.route("POST /api/token/test", 200, grant.clone());
    let (redirect, state) = start(&mut frontend, 406);
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    frontend.read_until("the verified code", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CancelLogin", "request_id": 406}));
    wait_for_revokes(2);
    assert!(!frontend.config_dir().join("token").exists());
    // Cancelled while Lichess trades the code: the token it issues anyway is
    // revoked as it arrives.
    lichess.hold(TOKEN);
    let (redirect, state) = start(&mut frontend, 407);
    let before = exchanges();
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    let deadline = Instant::now() + Duration::from_secs(5);
    while exchanges() == before {
        assert!(Instant::now() < deadline, "the code was never traded: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "CancelLogin", "request_id": 407}));
    settle(&mut frontend, "the cancel during the trade");
    lichess.release(TOKEN);
    wait_for_revokes(3);
    assert!(!frontend.config_dir().join("token").exists());

    // A mark that cannot be written keeps the token from being saved: left
    // unmarked, no later sign-in would revoke it.
    let marker = frontend.config_dir().join("token-minted");
    std::fs::create_dir(&marker).unwrap();
    let (redirect, state) = start(&mut frontend, 408);
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    frontend.read_until("the verified code", |replies| has_type(replies, "SignInReady"));
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 408}));
    let unsaved = |reply: &Value| reply["type"] == "LoginFailed" && reply["request_id"] == 408;
    let replies = frontend.read_until("the unsaved sign-in", |replies| replies.iter().any(unsaved));
    assert_eq!(replies.iter().find(|reply| unsaved(reply)).unwrap()["reason"], "Could not save the verified sign-in on this device.");
    wait_for_revokes(4);
    assert!(!frontend.config_dir().join("token").exists());
    std::fs::remove_dir(&marker).unwrap();

    let (redirect, state) = start(&mut frontend, 403);
    let before = exchanges();
    assert!(phone_visits(&redirect, "code=abc&state=forged").starts_with("HTTP/1.1 404"), "a forged visit is turned away");
    let replies = settle(&mut frontend, "the forged visit");
    assert!(!has_type(&replies, "LoginVerifying") && !has_type(&replies, "LoginFailed"), "{replies:#?}");
    assert_eq!(exchanges(), before, "nothing is traded for a forged visit");
    assert!(phone_visits(&redirect, &format!("code=abc&state={state}")).starts_with("HTTP/1.1 200"));
    let replies = frontend.read_until("the verified code", |replies| has_type(replies, "SignInReady"));
    assert!(replies.iter().any(|reply| reply["type"] == "LoginVerifying" && reply["request_id"] == 403), "{replies:#?}");
    assert_eq!(exchanges(), before + 1);
    assert!(!frontend.config_dir().join("token").exists(), "saved only once the player continues");
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 403}));
    let replies = frontend.read_until("the sign-in", |replies| has_type(replies, "TokenVerified"));
    assert_eq!(replies.iter().find(|reply| reply["type"] == "TokenVerified").unwrap()["username"], "Me");
    assert_eq!(std::fs::read_to_string(frontend.config_dir().join("token")).unwrap().trim(), "lio_qr");
    let mark = std::fs::read_to_string(frontend.config_dir().join("token-minted")).unwrap();
    assert!(mark.len() == 64 && mark.bytes().all(|byte| byte.is_ascii_hexdigit()), "the token is marked as the app's own, by digest: {mark}");
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(revokes(), 4, "the installed token is kept: {:#?}", lichess.requests());
    // Signing out forgets the mark with the token.
    frontend.send(json!({"type": "LogOut"}));
    frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    assert!(!frontend.config_dir().join("token-minted").exists());
}

/// Home asks again for ratings and challenges. Ratings come back for the
/// speeds the player has played; a cached copy is shown first when asked
/// for; a failed refresh keeps the last ratings; a rate limit is waited out
/// on the tablet. The challenge list reloads on request, replays its last
/// copy, and waits out a rate limit without asking Lichess again.
#[cfg(feature = "test-endpoint")]
fn home_ratings_and_the_challenge_list_refresh_on_request() {
    let (lichess, mut frontend) = signed_in("ratings");
    let account_reads = || lichess.requests().iter().filter(|request| *request == "GET /api/account").count();
    let ratings_reply = |frontend: &mut Frontend, what: &str, request_id: u64| {
        let answer = |reply: &Value| reply["type"] == "HomeRatings" && reply["request_id"] == request_id;
        let replies = frontend.read_until(what, |replies| replies.iter().any(answer));
        let cached = replies.iter().find(|reply| reply["type"] == "HomeRatingsCached").cloned();
        (replies.into_iter().find(answer).unwrap(), cached)
    };
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {
        "rapid": {"games": 12, "rating": 1612, "rd": 60, "prog": 4},
        "blitz": {"games": 0, "rating": 1500, "rd": 500, "prog": 0, "prov": true},
        "classical": {"games": 3, "rating": 1480, "rd": 150, "prog": 0, "prov": true},
        "chess960": {"games": 7, "rating": 1555, "rd": 90, "prog": 0},
        "atomic": {"games": 9, "rating": 1700, "rd": 80, "prog": 0},
    }}));
    // Chess960 has one rating for every speed; variants the tablet can't play stay out.
    let played = json!([
        {"speed": "rapid", "rating": 1612}, {"speed": "classical", "rating": 1480, "provisional": true},
        {"speed": "chess960", "rating": 1555},
    ]);
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 5}));
    let (ratings, cached) = ratings_reply(&mut frontend, "the ratings", 5);
    assert_eq!(ratings["ratings"], played, "an unplayed speed is left out: {ratings}");
    assert!(ratings.get("message").is_none() && cached.is_none(), "{ratings}");

    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 6, "replay_cached": true}));
    let (ratings, cached) = ratings_reply(&mut frontend, "the cached ratings", 6);
    let cached = cached.expect("the last ratings are shown while Lichess answers");
    assert_eq!((&cached["request_id"], &cached["ratings"]), (&json!(6), &played), "{cached}");
    assert_eq!(ratings["ratings"], played, "{ratings}");

    lichess.route("GET /api/account", 500, json!({"error": "Internal server error"}));
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 7}));
    let (ratings, _) = ratings_reply(&mut frontend, "the failed refresh", 7);
    assert_eq!(ratings["message"], "Couldn't refresh ratings.", "{ratings}");
    assert_eq!(ratings["ratings"], played, "a failed refresh keeps the last ratings: {ratings}");
    assert!(ratings.get("retry_after_ms").is_none(), "{ratings}");

    lichess.route("GET /api/account", 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 8}));
    let (ratings, _) = ratings_reply(&mut frontend, "the limited refresh", 8);
    assert_eq!(ratings["message"], "Lichess is limiting rating requests. Trying again shortly.", "{ratings}");
    let wait = ratings["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {ratings}"));
    assert!(wait >= 59_000, "{ratings}");
    assert_eq!(ratings["ratings"], played, "{ratings}");
    let asked = account_reads();
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 9, "replay_cached": true}));
    let (ratings, cached) = ratings_reply(&mut frontend, "the refresh during the wait", 9);
    assert!(cached.is_none(), "a cached copy is not offered as fresh during the wait: {cached:?}");
    assert!(ratings["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{ratings}");
    assert_eq!(account_reads(), asked, "the wait is kept on the tablet: {:#?}", lichess.requests());
    // A reload during the wait still signs in, and Home is told of the wait
    // with the last ratings instead of reading the account again.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded ratings wait", |replies| has_type(replies, "TokenVerified"));
    let waits = replies.iter().find(|reply| reply["type"] == "HomeReadCooldowns")
        .unwrap_or_else(|| panic!("the wait is replayed: {replies:#?}"));
    assert_eq!(waits["ratings"]["message"], "Lichess is limiting rating requests. Trying again shortly.", "{waits}");
    assert!(waits["ratings"]["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{waits}");
    assert_eq!(waits["ratings"]["ratings"], played, "{waits}");
    assert!(waits.get("games").is_none(), "only the ratings wait: {waits}");
    assert_eq!(account_reads(), asked, "the reload keeps the wait: {:#?}", lichess.requests());

    let challenge_reads = || lichess.requests().iter().filter(|request| *request == "GET /api/challenge").count();
    let challenge = json!({
        "id": "c7", "url": "https://lichess.org/c7", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "correspondence",
        "timeControl": {"type": "correspondence", "daysPerTurn": 3}, "color": "random", "finalColor": "black",
        "perf": {"name": "Correspondence"}, "direction": "in",
    });
    let listed = |reply: &Value| reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "c7";
    lichess.route("GET /api/challenge", 200, json!({"in": [challenge], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("the reloaded challenges", |replies| replies.iter().any(listed));
    assert!(replies.iter().any(|reply| reply["type"] == "ChallengesLoading" && reply["loading"] == true), "{replies:#?}");
    let row = &replies.iter().find(|reply| listed(reply)).unwrap()["challenges"][0];
    assert_eq!((&row["challenger"], &row["days_per_turn"], &row["board_supported"]), (&json!("Opp"), &json!(3), &json!(true)), "{row}");
    assert!(replies.iter().find(|reply| listed(reply)).unwrap().get("cached").is_none(), "a read's own list: {replies:#?}");
    // A replayed list says it is the kept one, so Home keeps a list error
    // shown through it.
    let replayed = |replies: &[Value]| replies.iter().filter(|reply| listed(reply)).all(|reply| reply["cached"] == true);

    lichess.route("GET /api/challenge", 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "RequestChallenges", "replay_cached": true}));
    let replies = frontend.read_until("the limited challenges", |replies| has_type(replies, "ChallengesLoadFailed"));
    let failed = replies.iter().position(|reply| reply["type"] == "ChallengesLoadFailed").unwrap();
    assert!(replies[..failed].iter().any(listed), "the replayed list stays on Home: {replies:#?}");
    assert!(replayed(&replies[..failed]), "{replies:#?}");
    assert_eq!(replies[failed]["message"], "Lichess is limiting challenge updates. The list will refresh shortly.", "{replies:#?}");
    assert!(replies[failed]["retry_after_ms"].as_u64().is_some_and(|wait| wait >= 59_000), "{replies:#?}");
    let replies = frontend.read_until("the retry flag", |replies| has_type(replies, "ChallengeRetryPending"));
    assert_eq!(replies.iter().find(|reply| reply["type"] == "ChallengeRetryPending").unwrap()["pending"], true);
    let asked = challenge_reads();
    frontend.send(json!({"type": "RequestChallenges", "replay_cached": true}));
    let replies = frontend.read_until("the challenges during the wait", |replies| has_type(replies, "ChallengesLoadFailed"));
    assert!(replies.iter().any(listed), "{replies:#?}");
    assert!(replayed(&replies), "{replies:#?}");
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(challenge_reads(), asked, "the wait is kept on the tablet: {:#?}", lichess.requests());
    // A reloaded Home is told the list is waiting to refresh, before the
    // sign-in that would make it read again.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded retry flag", |replies| has_type(replies, "TokenVerified"));
    let position = |kind: &str| replies.iter().position(|reply| reply["type"] == kind);
    let pending = position("ChallengeRetryPending").unwrap_or_else(|| panic!("the retry is replayed: {replies:#?}"));
    assert_eq!(replies[pending]["pending"], true, "{replies:#?}");
    assert!(Some(pending) < position("TokenVerified"), "{replies:#?}");
    assert_eq!(challenge_reads(), asked, "the reload keeps the wait: {:#?}", lichess.requests());

    // Lichess limits the account read per user, so the ratings wait holds
    // this account under any token, and not another account's sign-in.
    lichess.route("DELETE /api/token", 204, json!({}));
    frontend.send(json!({"type": "LogOut"}));
    frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    // A reloaded sign-in screen is told the wait holds that account only.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    let cooldown = replies.iter().find(|reply| reply["type"] == "SignInCooldown")
        .unwrap_or_else(|| panic!("the wait is replayed: {replies:#?}"));
    assert_eq!(cooldown["account_only"], true, "{cooldown}");
    assert_eq!(cooldown["message"], "Lichess is limiting this account's requests. Try again in a minute or sign in with another account.");
    // A token Lichess does not know names no account: it is not held by the
    // wait, and the account read refuses it, as without one.
    lichess.route("GET /api/account", 401, json!({"error": "No such token"}));
    lichess.route("POST /api/token/test", 200, json!({"lip_typo": null}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_typo", "request_id": 748}));
    let replies = frontend.read_until("a mistyped token", |replies| answered(replies, 748));
    let typo = replies.iter().find(|reply| reply["request_id"] == 748).unwrap();
    assert_eq!(typo["type"], "LoginFailed", "{typo}");
    assert_eq!(typo["reason"], "Lichess rejected this sign-in. Check the token and its permissions.", "{typo}");
    // A shorter token-check outage holds every account, but only for its own
    // time: a reloaded screen is not held for this account's longer wait.
    lichess.route_with_headers("POST /api/token/test", 503, json!({"error": "Service unavailable"}), &[("retry-after", "2")]);
    frontend.send(json!({"type": "SaveToken", "token": "lip_any", "request_id": 747}));
    frontend.read_until("the limited token check", |replies| answered(replies, 747));
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the screen during both waits", |replies| has_type(replies, "AuthenticationRequired"));
    let cooldown = replies.iter().find(|reply| reply["type"] == "SignInCooldown")
        .unwrap_or_else(|| panic!("the wait is replayed: {replies:#?}"));
    assert!(cooldown["retry_after_ms"].as_u64().is_some_and(|left| left <= 2_000), "{cooldown}");
    assert!(cooldown.get("account_only").is_none(), "{cooldown}");
    std::thread::sleep(Duration::from_millis(2_100));
    lichess.route("GET /api/account", 200, json!({"id": "other", "username": "Other", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({
        "lip_me_again": {"userId": "me", "scopes": "board:play"}, "lip_other": {"userId": "other", "scopes": "board:play"},
    }));
    let asked = account_reads();
    let settled = |request_id: u64| move |reply: &Value| {
        reply["request_id"] == request_id && (reply["type"] == "SignInReady" || reply["type"] == "LoginFailed")
    };
    frontend.send(json!({"type": "SaveToken", "token": "lip_me_again", "request_id": 749}));
    let replies = frontend.read_until("the same account's new token", |replies| replies.iter().any(settled(749)));
    let refused = replies.iter().find(|reply| settled(749)(reply)).unwrap();
    assert_eq!(refused["type"], "LoginFailed", "{refused}");
    assert!(refused["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{refused}");
    assert_eq!(refused["account_only"], true, "another account can still sign in: {refused}");
    let account_wait = "Lichess is limiting this account's requests. Try again in a minute or sign in with another account.";
    assert_eq!(refused["reason"], account_wait, "{refused}");
    assert_eq!(account_reads(), asked, "the account is not read again: {:#?}", lichess.requests());
    frontend.send(json!({"type": "SaveToken", "token": "lip_other", "request_id": 750}));
    let replies = frontend.read_until("another account's paste", |replies| replies.iter().any(settled(750)));
    assert_eq!(replies.iter().find(|reply| settled(750)(reply)).unwrap()["type"], "SignInReady", "{replies:#?}");
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 750}));
    let replies = frontend.read_until("the other account", |replies| has_type(replies, "TokenVerified"));
    let verified = replies.iter().find(|reply| reply["type"] == "TokenVerified").unwrap();
    assert_eq!(verified["username"], "Other", "{verified}");
    // That account's own limit leaves the first one's in place.
    lichess.route("GET /api/account", 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "RequestHomeRatings", "request_id": 751}));
    let (ratings, _) = ratings_reply(&mut frontend, "the other account's limit", 751);
    assert!(ratings["retry_after_ms"].as_u64().is_some_and(|left| left >= 59_000), "{ratings}");
    frontend.send(json!({"type": "LogOut"}));
    frontend.read_until("the second sign-out", |replies| has_type(replies, "SignedOut"));
    let asked = account_reads();
    frontend.send(json!({"type": "SaveToken", "token": "lip_me_again", "request_id": 752}));
    let replies = frontend.read_until("the first account again", |replies| replies.iter().any(settled(752)));
    let refused = replies.iter().find(|reply| settled(752)(reply)).unwrap();
    assert_eq!((&refused["type"], &refused["account_only"]), (&json!("LoginFailed"), &json!(true)), "{refused}");
    assert_eq!(account_reads(), asked, "{:#?}", lichess.requests());
    // A sign-in cancelled while its token check is out still keeps the limit
    // Lichess answers the check with.
    let checks = || lichess.requests().iter().filter(|request| *request == "POST /api/token/test").count();
    lichess.route("POST /api/token/test", 429, json!({"error": "Too many requests"}));
    lichess.hold("POST /api/token/test");
    let asked = checks();
    frontend.send(json!({"type": "SaveToken", "token": "lip_third", "request_id": 753}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while checks() == asked {
        assert!(Instant::now() < deadline, "the token is checked: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "CancelLogin", "request_id": 753}));
    lichess.release("POST /api/token/test");
    std::thread::sleep(Duration::from_millis(300));
    frontend.send(json!({"type": "SaveToken", "token": "lip_third", "request_id": 754}));
    let replies = frontend.read_until("the sign-in after the cancel", |replies| replies.iter().any(settled(754)));
    let refused = replies.iter().find(|reply| settled(754)(reply)).unwrap();
    assert_eq!(refused["type"], "LoginFailed", "{refused}");
    assert!(refused["retry_after_ms"].as_u64().is_some_and(|left| left >= 55_000), "{refused}");
    assert!(refused.get("account_only").is_none(), "{refused}");
    assert_eq!(checks(), asked + 1, "not checked again: {:#?}", lichess.requests());
    frontend.assert_alive("after the waits");
}

/// The opening explorer beside a review: statistics come back with readable
/// moves; a refused rated-games database is an explorer answer, not a reason
/// to sign out; inconsistent counts, a line that does not reach the position
/// and a plain failure read plainly; a slow lookup is cancelled;
/// a rate limit is waited out on the tablet. A lookup for a review that is not
/// open gets no answer. A Chess960 review reads Lichess's Chess960 games.
#[cfg(feature = "test-endpoint")]
fn the_opening_explorer_answers_refuses_and_waits() {
    const MASTERS: &str = "/explorer/masters";
    const RATED: &str = "/explorer/lichess";
    let (lichess, mut frontend) = signed_in("explorer");
    lichess.route("GET /game/export/hist0001", 200, json!({
        "id": "hist0001", "rated": false, "variant": "standard", "speed": "rapid", "status": "resign", "winner": "white",
        "createdAt": 1_700_000_000_000u64,
        "players": {"white": {"user": {"id": "me", "name": "Me"}, "rating": 1500}, "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500}},
        "moves": "e4 e5 Nf3", "clock": {"initial": 600, "increment": 0, "totalTime": 600},
    }));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": 200}));
    let replies = frontend.read_until("the review", |replies| answered(replies, 200));
    let review = replies.into_iter().find(|reply| reply["request_id"] == 200).unwrap();
    let (start, after_e5) = (review["fens"][0].clone(), review["fens"][2].clone());
    let lookup = |request_id: u32, review_id: u32, database: &str| json!({
        "type": "RequestOpeningExplorer", "request_id": request_id, "review_id": review_id, "database": database,
        "fen": after_e5, "root_fen": start, "played_san": ["e4", "e5"],
    });
    let answer = |frontend: &mut Frontend, request_id: u32| {
        let replies = frontend.read_until("an explorer answer", |replies| {
            replies.iter().any(|reply| reply["request_id"] == request_id && reply["type"].as_str().is_some_and(|kind| kind.starts_with("OpeningExplorer")))
        });
        assert!(!has_type(&replies, "TokenInvalid") && !has_type(&replies, "AuthenticationRequired"), "{replies:#?}");
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };

    frontend.send(lookup(201, 999, "masters"));
    lichess.route(&format!("GET {MASTERS}"), 200, json!({
        "white": 100, "draws": 50, "black": 30, "opening": {"eco": "C40", "name": "King's Knight Opening"},
        "moves": [{"uci": "g1f3", "white": 60, "draws": 30, "black": 20}, {"uci": "f1c4", "white": 30, "draws": 15, "black": 8}],
    }));
    frontend.send(lookup(202, 200, "masters"));
    let stats = answer(&mut frontend, 202);
    assert_eq!(stats["type"], "OpeningExplorer", "{stats}");
    assert_eq!(stats["data"]["opening"]["name"], "King's Knight Opening", "{stats}");
    let sans = stats["data"]["moves"].as_array().unwrap().iter().map(|row| row["san"].clone()).collect::<Vec<_>>();
    assert_eq!(sans, [json!("Nf3"), json!("Bc4")], "{stats}");
    let asked = lichess.requests().into_iter().filter(|request| request.starts_with(&format!("GET {MASTERS}"))).collect::<Vec<_>>();
    assert_eq!(asked.len(), 1, "the closed review's lookup was never sent: {asked:#?}");
    assert!(asked[0].contains("play=e2e4%2Ce7e5"), "the line is sent from the start position: {asked:#?}");

    lichess.route(&format!("GET {RATED}"), 401, json!({"error": "No such token"}));
    frontend.send(lookup(203, 200, "lichess"));
    let denied = answer(&mut frontend, 203);
    assert_eq!(denied["message"], "Lichess denied access to this opening database.", "{denied}");
    frontend.send(json!({"type": "RequestHome", "request_id": 204}));
    frontend.read_until("Home after the refusal", |replies| has_type(replies, "HomeState"));

    lichess.route(&format!("GET {RATED}"), 200, json!({
        "white": 10, "draws": 0, "black": 0, "moves": [{"uci": "g1f3", "white": 60, "draws": 0, "black": 0}],
    }));
    frontend.send(lookup(205, 200, "lichess"));
    let inconsistent = answer(&mut frontend, 205);
    assert_eq!(inconsistent["message"], "Lichess returned inconsistent opening statistics. Try again.", "{inconsistent}");

    // A line that does not reach the position shown is refused without a lookup.
    let asked = lichess.requests().iter().filter(|request| request.starts_with("GET /explorer/")).count();
    let mut astray = lookup(211, 200, "lichess");
    astray["played_san"] = json!(["e4", "e6"]);
    frontend.send(astray);
    let astray = answer(&mut frontend, 211);
    assert_eq!((&astray["type"], &astray["message"]), (&json!("OpeningExplorerFailed"), &json!("Could not reconstruct this position.")), "{astray}");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with("GET /explorer/")).count(), asked);
    // Lichess failing without a wait reads plainly and sets none.
    lichess.route(&format!("GET {RATED}"), 500, json!({"error": "boom"}));
    frontend.send(lookup(212, 200, "lichess"));
    let failed = answer(&mut frontend, 212);
    assert_eq!((&failed["message"], &failed.get("retry_after_ms")), (&json!("Could not load opening statistics."), &None), "{failed}");

    lichess.stream_as(RATED, "application/json");
    frontend.send(lookup(206, 200, "lichess"));
    // Three earlier lookups reached the rated database; wait for this fourth.
    let deadline = Instant::now() + Duration::from_secs(5);
    while lichess.requests().iter().filter(|request| request.starts_with(&format!("GET {RATED}"))).count() < 4 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    frontend.send(json!({"type": "CancelOpeningExplorer", "review_id": 200}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !lichess.requests().iter().any(|request| *request == format!("CLOSED GET {RATED}")) {
        assert!(Instant::now() < deadline, "the slow lookup was never hung up: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }

    lichess.end_stream(RATED, 429, json!({"error": "Too many requests"}));
    frontend.send(lookup(207, 200, "lichess"));
    let limited = answer(&mut frontend, 207);
    let wait = limited["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {limited}"));
    assert!(wait >= 59_000, "at least Lichess's minute: {limited}");
    let settle = Instant::now() + Duration::from_millis(300);
    let replies = frontend.read_until("the cancel to settle", |_| Instant::now() >= settle);
    assert!(!replies.iter().any(|reply| reply["request_id"] == 206 || reply["request_id"] == 201), "{replies:#?}");
    let sent = lichess.requests().iter().filter(|request| request.starts_with("GET /explorer/")).count();
    frontend.send(lookup(208, 200, "masters"));
    let waiting = answer(&mut frontend, 208);
    assert!(waiting["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "the wait covers both databases: {waiting}");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with("GET /explorer/")).count(), sent,
        "the wait is kept on the tablet: {:#?}", lichess.requests());
    drop((frontend, lichess));

    // A Chess960 review reads Lichess's own Chess960 games, its castles
    // spelled king-takes-rook as Lichess plays them; Masters has none.
    let (lichess, mut frontend) = signed_in("explorer960");
    lichess.route("GET /game/export/hist0960", 200, json!({
        "id": "hist0960", "rated": false, "variant": "chess960", "speed": "rapid", "status": "resign", "winner": "white",
        "createdAt": 1_700_000_000_000u64, "initialFen": "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1",
        "players": {"white": {"user": {"id": "me", "name": "Me"}, "rating": 1500}, "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500}},
        "moves": "O-O O-O-O", "clock": {"initial": 600, "increment": 0, "totalTime": 600},
    }));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0960", "request_id": 220}));
    let replies = frontend.read_until("the Chess960 review", |replies| answered(replies, 220));
    let review = replies.into_iter().find(|reply| reply["request_id"] == 220).unwrap();
    let chess960_lookup = |request_id: u32, database: &str| json!({
        "type": "RequestOpeningExplorer", "request_id": request_id, "review_id": 220, "database": database,
        "fen": review["fens"][2], "root_fen": review["fens"][0], "played_san": ["O-O", "O-O-O"],
    });
    lichess.route(&format!("GET {RATED}"), 200, json!({
        "white": 3, "draws": 0, "black": 1, "moves": [{"uci": "h2h3", "white": 2, "draws": 0, "black": 1}],
    }));
    frontend.send(chess960_lookup(221, "lichess"));
    let stats = answer(&mut frontend, 221);
    assert_eq!((&stats["type"], &stats["data"]["moves"][0]["san"]), (&json!("OpeningExplorer"), &json!("h3")), "{stats}");
    let asked = lichess.requests().into_iter().filter(|request| request.starts_with(&format!("GET {RATED}"))).collect::<Vec<_>>();
    assert_eq!(asked.len(), 1, "{asked:#?}");
    assert!(asked[0].contains("variant=chess960") && asked[0].contains("play=e1h1%2Ce8a8"), "{asked:#?}");
    frontend.send(chess960_lookup(222, "masters"));
    let masters = answer(&mut frontend, 222);
    assert_eq!((&masters["type"], &masters["message"]), (&json!("OpeningExplorerFailed"),
        &json!("The Masters database has no Chess960 games. Choose Lichess games.")), "{masters}");
    assert!(!lichess.requests().iter().any(|request| request.starts_with(&format!("GET {MASTERS}"))), "{:#?}", lichess.requests());
}

/// The tablet starts while Lichess is failing. The saved sign-in is kept, not
/// thrown away as if revoked; a "come back later" wait is honoured without
/// asking Lichess again; once Lichess answers, a retry signs in.
#[cfg(feature = "test-endpoint")]
fn a_saved_sign_in_waits_out_lichess_being_down() {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 500, json!({"error": "Internal server error"}));
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play"}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let mut frontend = Frontend::start_with("lichess-down", |dir| {
        std::fs::write(dir.join("token"), "saved-token").unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    let check = |frontend: &mut Frontend, what: &str| {
        let replies = frontend.read_until(what, |replies| has_type(replies, "AuthenticationCheckFailed"));
        assert!(!has_type(&replies, "AuthenticationRequired") && !has_type(&replies, "TokenInvalid"), "{replies:#?}");
        replies.into_iter().find(|reply| reply["type"] == "AuthenticationCheckFailed").unwrap()
    };
    frontend.send_raw(NEW_COORDINATOR, "");
    let failed = check(&mut frontend, "the failed check");
    // Lichess answered, so the reason is its trouble, not the tablet's connection.
    assert_eq!(failed["message"], "Could not verify your saved Lichess sign-in. Lichess is having trouble. Try again shortly.", "{failed}");
    assert!(failed.get("retry_after_ms").is_none(), "{failed}");
    assert!(frontend.config_dir().join("token").exists(), "an outage keeps the saved sign-in");

    lichess.route_with_headers("GET /api/account", 503, json!({"error": "Service unavailable"}), &[("retry-after", "2")]);
    frontend.send(json!({"type": "RetryAuthentication"}));
    let unavailable = check(&mut frontend, "the unavailable check");
    assert_eq!(unavailable["message"], "Lichess sign-in is temporarily unavailable.", "{unavailable}");
    let wait = unavailable["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {unavailable}"));
    assert!((1_000..=2_000).contains(&wait), "{unavailable}");
    let asked = lichess.requests().iter().filter(|request| *request == "GET /api/account").count();
    frontend.send(json!({"type": "RetryAuthentication"}));
    let early = check(&mut frontend, "the retry during the wait");
    assert!(early["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{early}");
    assert_eq!(lichess.requests().iter().filter(|request| *request == "GET /api/account").count(), asked,
        "the wait is kept on the tablet: {:#?}", lichess.requests());

    std::thread::sleep(Duration::from_millis(wait + 100));
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    frontend.send(json!({"type": "RetryAuthentication"}));
    let replies = frontend.read_until("the sign-in once Lichess is back", |replies| has_type(replies, "TokenVerified"));
    assert_eq!(replies.iter().find(|reply| reply["type"] == "TokenVerified").unwrap()["username"], "Me");
}

/// Lichess is slow to answer a history page and a PGN export, and the player
/// backs out of each. The router hangs up, sends nothing late for the
/// cancelled request and saves no partial file; asking again works.
#[cfg(feature = "test-endpoint")]
fn slow_history_and_exports_can_be_cancelled() {
    const HISTORY: &str = "/api/games/user/me";
    const EXPORT: &str = "/game/export/hist0001";
    let (lichess, mut frontend) = signed_in("cancel");
    let hung_up = |path: &str| {
        let deadline = Instant::now() + Duration::from_secs(5);
        while !lichess.requests().iter().any(|request| *request == format!("CLOSED GET {path}")) {
            assert!(Instant::now() < deadline, "{path} was never hung up: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    // A stream that sends nothing stands in for a slow answer.
    lichess.stream(HISTORY);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 190}));
    lichess.wait_for_request(&format!("GET {HISTORY}"));
    frontend.send(json!({"type": "CancelGameHistory", "request_id": 190}));
    hung_up(HISTORY);
    lichess.stream_as(EXPORT, "application/x-chess-pgn");
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "hist0001", "request_id": 191}));
    lichess.wait_for_request(&format!("GET {EXPORT}"));
    frontend.send(json!({"type": "CancelPgnExport", "request_id": 191}));
    hung_up(EXPORT);
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the cancels to settle", |_| Instant::now() >= settle);
    assert!(!replies.iter().any(|reply| reply["request_id"] == 190 || reply["request_id"] == 191),
        "nothing answers a cancelled request: {replies:#?}");
    assert!(!frontend.config_dir().join("exports").join("hist0001.pgn").exists(), "no partial export");

    lichess.end_stream(HISTORY, 200, json!({}));
    let game = json!({
        "id": "hist0001", "rated": false, "variant": "standard", "speed": "rapid", "status": "resign",
        "createdAt": 1_700_000_000_000u64, "lastMoveAt": 1_700_000_600_000u64, "winner": "black",
        "players": {"white": {"user": {"id": "me", "name": "Me"}, "rating": 1500}, "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500}},
        "clock": {"initial": 600, "increment": 0, "totalTime": 600},
    });
    lichess.route_raw(&format!("GET {HISTORY}"), 200, format!("{game}\n"), &[("content-type", "application/x-ndjson")]);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 192}));
    let replies = frontend.read_until("the history page", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameHistory" && reply["request_id"] == 192)
    });
    let page = replies.iter().find(|reply| reply["request_id"] == 192).unwrap();
    assert_eq!(page["games"][0]["game_id"], "hist0001", "{page}");

    lichess.end_stream(EXPORT, 200, json!({}));
    let pgn = "[Event \"Casual rapid game\"]\n[Site \"https://lichess.org/hist0001\"]\n[Result \"0-1\"]\n\
        [GameId \"hist0001\"]\n\n1. e4 e5 2. Qh5 Nc6 0-1\n\n\n";
    lichess.route_raw(&format!("GET {EXPORT}"), 200, pgn.to_owned(), &[("content-type", "application/x-chess-pgn")]);
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "hist0001", "request_id": 193}));
    let replies = frontend.read_until("the export", |replies| {
        replies.iter().any(|reply| reply["request_id"] == 193 && reply["type"].as_str().is_some_and(|kind| kind.starts_with("PgnExport")))
    });
    let exported = replies.iter().find(|reply| reply["request_id"] == 193).unwrap();
    assert_eq!(exported["type"], "PgnExported", "{exported}");
    assert_eq!(std::fs::read(exported["path"].as_str().unwrap()).unwrap(), pgn.as_bytes());
}

/// History with filters drops rows that contradict them, lists a game once
/// and flags the user's games Lichess hides. Failures read plainly. A rate
/// limit, or an outage with a retry time, makes the next request wait without
/// asking Lichess again. PGN exports fail and wait the same way; an id that is
/// not a Lichess id is refused without a request.
#[cfg(feature = "test-endpoint")]
fn history_and_exports_recheck_filters_and_wait_out_limits() {
    const HISTORY: &str = "GET /api/games/user/me";
    const EXPORT: &str = "GET /game/export/hist0001";
    let (lichess, mut frontend) = signed_in("history-limits");
    let row = |id: Option<&str>, rated: bool, my_color: &str| {
        let (white, black) = if my_color == "white" { ("me", "opp") } else { ("opp", "me") };
        let mut game = json!({
            "rated": rated, "variant": "standard", "speed": "rapid", "status": "resign",
            "createdAt": 1_700_000_000_000u64, "lastMoveAt": 1_700_000_600_000u64, "winner": "white",
            "players": {
                "white": {"user": {"id": white, "name": white}, "rating": 1500},
                "black": {"user": {"id": black, "name": black}, "rating": 1500},
            },
            "clock": {"initial": 600, "increment": 0, "totalTime": 600},
        });
        if let Some(id) = id {
            game["id"] = json!(id);
        }
        format!("{game}\n")
    };
    let ndjson = [("content-type", "application/x-ndjson")];
    // Lichess's filter let through a black game and a casual one; one game has
    // no id to open, and the first game comes round again.
    let page = [
        row(Some("hist0001"), true, "white"), row(Some("hist0002"), true, "black"),
        row(Some("hist0003"), false, "white"), row(None, true, "white"), row(Some("hist0001"), true, "white"),
    ].concat();
    lichess.route_raw(HISTORY, 200, page, &ndjson);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 300, "rated": true, "color": "white"}));
    let replies = frontend.read_until("the filtered page", |replies| answered(replies, 300));
    let reply = replies.iter().find(|reply| reply["request_id"] == 300).unwrap();
    assert_eq!(reply["type"], "GameHistory", "{reply}");
    let ids: Vec<&str> = reply["games"].as_array().unwrap().iter().map(|game| game["game_id"].as_str().unwrap()).collect();
    assert_eq!(ids, ["hist0001"], "only rated white games, once: {reply}");
    assert_eq!(reply["has_unavailable_games"], true, "a game without an id is flagged: {reply}");
    let read = lichess.requests().into_iter().rfind(|request| request.starts_with(HISTORY)).unwrap();
    assert!(read.contains("rated=true") && read.contains("color=white"), "the filters go to Lichess: {read}");
    // The same page filtered to black games keeps only the black one.
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 299, "color": "black"}));
    let replies = frontend.read_until("the black page", |replies| answered(replies, 299));
    let reply = replies.iter().find(|reply| reply["request_id"] == 299).unwrap();
    let ids: Vec<&str> = reply["games"].as_array().unwrap().iter().map(|game| game["game_id"].as_str().unwrap()).collect();
    assert_eq!(ids, ["hist0002"], "only black games: {reply}");

    let history_reply = |frontend: &mut Frontend, request_id: u64| {
        frontend.send(json!({"type": "RequestGameHistory", "request_id": request_id}));
        let replies = frontend.read_until("the history reply", |replies| answered(replies, request_id));
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let history_reads = || lichess.requests().iter().filter(|request| request.starts_with(HISTORY)).count();
    lichess.route(HISTORY, 500, json!({"error": "boom"}));
    let reply = history_reply(&mut frontend, 301);
    assert_eq!(reply["type"], "GameHistoryFailed", "{reply}");
    assert_eq!(reply["message"], "Could not load games from Lichess. Try again.", "no HTTP details: {reply}");
    assert!(reply["retry_after_ms"].is_null(), "a plain failure can be retried at once: {reply}");

    // Two downloads already running for the account is no rate limit: the
    // next read goes to Lichess.
    lichess.route(HISTORY, 429, json!({"error": "Please only run 2 request(s) at a time"}));
    let reply = history_reply(&mut frontend, 3011);
    assert_eq!(reply["type"], "GameHistoryFailed", "{reply}");
    assert!(reply["message"].as_str().is_some_and(|message| message.starts_with("Lichess runs two game downloads")), "{reply}");
    assert_eq!(reply["retry_after_ms"], 5_000, "{reply}");
    let reads = history_reads();
    lichess.route_raw(HISTORY, 200, row(Some("hist0001"), true, "white"), &ndjson);
    let reply = history_reply(&mut frontend, 3012);
    assert_eq!(reply["type"], "GameHistory", "no wait is kept: {reply}");
    assert_eq!(history_reads(), reads + 1);

    lichess.route(HISTORY, 429, json!({}));
    let reply = history_reply(&mut frontend, 302);
    assert_eq!(reply["message"], "Lichess limited game history requests.", "{reply}");
    assert!(reply["retry_after_ms"].as_u64().is_some_and(|wait| wait > 1_000), "{reply}");
    let reads = history_reads();
    lichess.route_raw(HISTORY, 200, row(Some("hist0001"), true, "white"), &ndjson);
    let reply = history_reply(&mut frontend, 303);
    assert_eq!(reply["type"], "GameHistoryFailed", "still waiting: {reply}");
    assert_eq!(reply["message"], "Lichess limited game history requests.", "{reply}");
    assert_eq!(history_reads(), reads, "the wait is kept without asking Lichess");

    let export_reply = |frontend: &mut Frontend, game_id: &str, request_id: u64| {
        frontend.send(json!({"type": "RequestPgnExport", "game_id": game_id, "request_id": request_id}));
        let replies = frontend.read_until("the export reply", |replies| answered(replies, request_id));
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let export_reads = || lichess.requests().iter().filter(|request| request.starts_with("GET /game/export/")).count();
    let reply = export_reply(&mut frontend, "../token", 310);
    assert_eq!(reply["type"], "PgnExportFailed", "{reply}");
    assert_eq!(reply["message"], "This game does not have a valid Lichess ID.", "{reply}");
    assert_eq!(export_reads(), 0, "nothing is fetched for an id that is not Lichess's");

    lichess.route(EXPORT, 500, json!({"error": "boom"}));
    let reply = export_reply(&mut frontend, "hist0001", 311);
    assert_eq!(reply["message"], "Could not download the game's PGN from Lichess.", "{reply}");
    assert!(reply["retry_after_ms"].is_null(), "{reply}");
    // A deleted game is gone for good: no retry advice.
    lichess.route(EXPORT, 404, json!({"error": "Not found"}));
    let reply = export_reply(&mut frontend, "hist0001", 314);
    assert_eq!(reply["message"], "Lichess couldn't find this game.", "{reply}");

    lichess.route_with_headers(EXPORT, 503, json!({}), &[("retry-after", "30")]);
    let reply = export_reply(&mut frontend, "hist0001", 312);
    assert_eq!(reply["message"], "Lichess game exports are temporarily unavailable. Try again shortly.", "{reply}");
    assert!(reply["retry_after_ms"].as_u64().is_some_and(|wait| (25_000..=30_000).contains(&wait)), "Lichess's retry time: {reply}");
    let reads = export_reads();
    lichess.route_raw(EXPORT, 200, "[Event \"x\"]\n\n1. e4 *\n".to_owned(), &[("content-type", "application/x-chess-pgn")]);
    let reply = export_reply(&mut frontend, "hist0001", 313);
    assert_eq!(reply["type"], "PgnExportFailed", "still waiting: {reply}");
    assert!(reply["retry_after_ms"].as_u64().is_some_and(|wait| wait <= 30_000), "{reply}");
    assert_eq!(export_reads(), reads, "the outage wait is kept without asking Lichess");
    assert!(!frontend.config_dir().join("exports").join("hist0001.pgn").exists(), "no file from a failed export");

    drop((frontend, lichess));
}

/// Home shows its last games at once, then reads plainly when Lichess fails
/// and waits out an outage without asking again. A game Lichess cannot find
/// fails to open with its reason. The opponent's status badges reach the
/// board. The game stream waits out an outage, says so, and comes back to a
/// game that ended meanwhile, which is reported finished once.
#[cfg(feature = "test-endpoint")]
fn home_and_board_failures_read_plainly_and_wait_out_outages() {
    const PLAYING: &str = "GET /api/account/playing";
    let (lichess, mut frontend) = signed_in("board-edges");
    let home_reply = |frontend: &mut Frontend, request_id: u64, replay_cached: bool| {
        frontend.send(json!({"type": "RequestHome", "request_id": request_id, "games_only": true, "replay_cached": replay_cached}));
        frontend.read_until("the Home reply", |replies| {
            replies.iter().any(|reply| reply["request_id"] == request_id && (reply["type"] == "HomeState" || reply["type"] == "HomeLoadFailed"))
        })
    };
    let reads = || lichess.requests().iter().filter(|request| request.starts_with(PLAYING)).count();
    lichess.route(PLAYING, 500, json!({"error": "boom"}));
    let replies = home_reply(&mut frontend, 2, true);
    let cached = replies.iter().find(|reply| reply["type"] == "HomeGamesCached" && reply["request_id"] == 2);
    assert!(cached.is_some_and(|cached| cached.to_string().contains(r#""game_id":"g1""#)), "the last list first: {replies:#?}");
    let failed = replies.iter().find(|reply| reply["type"] == "HomeLoadFailed").unwrap();
    assert!(failed["message"].as_str().unwrap().starts_with("Couldn't load your games. "), "{failed}");
    assert!(!failed["message"].as_str().unwrap().contains("500"), "no HTTP details: {failed}");
    assert_eq!(failed["lichess_answered"], true, "{failed}");
    assert!(failed["retry_after_ms"].is_null(), "{failed}");
    assert!(failed.to_string().contains(r#""game_id":"g1""#), "the games stay listed: {failed}");

    lichess.route_with_headers(PLAYING, 503, json!({}), &[("retry-after", "30")]);
    let replies = home_reply(&mut frontend, 3, false);
    let failed = replies.iter().find(|reply| reply["type"] == "HomeLoadFailed").unwrap();
    assert_eq!(failed["message"], "Lichess game-list updates are temporarily unavailable. Retrying automatically.", "{failed}");
    assert!(failed["retry_after_ms"].as_u64().is_some_and(|wait| (25_000..=30_000).contains(&wait)), "{failed}");
    let before = reads();
    let replies = home_reply(&mut frontend, 4, true);
    let failed = replies.iter().find(|reply| reply["type"] == "HomeLoadFailed").unwrap();
    assert!(failed["retry_after_ms"].as_u64().is_some_and(|wait| wait <= 30_000), "still waiting: {failed}");
    assert!(failed.to_string().contains(r#""game_id":"g1""#), "{failed}");
    assert!(!has_type(&replies, "HomeGamesCached"), "the wait replies with the list itself: {replies:#?}");
    assert_eq!(reads(), before, "the wait is kept without asking Lichess");
    // A reloaded Home learns of the wait, with the list, before the sign-in
    // that would make it read again.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded Home", |replies| has_type(replies, "TokenVerified"));
    let position = |kind: &str| replies.iter().position(|reply| reply["type"] == kind);
    let waits = &replies[position("HomeReadCooldowns").unwrap_or_else(|| panic!("{replies:#?}"))];
    assert!(position("HomeReadCooldowns") < position("TokenVerified"), "{replies:#?}");
    assert_eq!(waits["username"], replies[position("TokenVerified").unwrap()]["username"], "{waits}");
    assert_eq!(waits["games"]["message"], "Lichess game-list updates are temporarily unavailable. Retrying automatically.", "{waits}");
    assert!(waits["games"]["retry_after_ms"].as_u64().is_some_and(|wait| wait <= 30_000), "{waits}");
    assert!(waits["games"]["cached_games"].to_string().contains(r#""game_id":"g1""#), "{waits}");
    assert!(waits.get("ratings").is_none(), "only the games wait: {waits}");
    assert_eq!(reads(), before, "the reload keeps the wait: {:#?}", lichess.requests());

    lichess.route("GET /api/board/game/stream/g7", 404, json!({"error": "No such game"}));
    frontend.send(json!({"type": "ResumeGame", "game_id": "g7"}));
    let replies = frontend.read_until("the refusal", |replies| has_type(replies, "GameStreamFailed"));
    let refused = replies.iter().find(|reply| reply["type"] == "GameStreamFailed").unwrap();
    assert_eq!(refused["game_id"], "g7", "{refused}");
    assert_eq!(refused["message"], "No such game", "Lichess's reason: {refused}");

    lichess.route("GET /api/users/status", 200, json!([
        {"id": "opp", "name": "Opp", "title": "FM", "online": true, "playing": true, "patronColor": 4},
    ]));
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, game_full(&["e2e4", "e7e5"], human()));
    let replies = frontend.read_until("the status badges", |replies| has_type(replies, "PlayerStatuses"));
    let statuses = replies.iter().find(|reply| reply["type"] == "PlayerStatuses").unwrap();
    assert_eq!(statuses["players"], json!([{
        "id": "opp", "title": "FM", "online": true, "playing": true, "streaming": false, "patron": true, "flair": null,
    }]), "{statuses}");

    // Lichess is down for a second: the board says how long it waits, then that it is retrying.
    lichess.end_stream(GAME, 503, json!({}));
    lichess.route_with_headers(&format!("GET {GAME}"), 503, json!({}), &[("retry-after", "1")]);
    let replies = frontend.read_until("the outage wait", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStreamReconnecting" && reply["retry_after_ms"].is_u64())
    });
    let waiting = replies.iter().find(|reply| reply["type"] == "GameStreamReconnecting" && reply["retry_after_ms"].is_u64()).unwrap();
    assert!(waiting["retry_after_ms"].as_u64().unwrap() <= 1_000, "{waiting}");
    assert_eq!(waiting["wait_reason"], "unavailable", "{waiting}");
    lichess.stream(GAME);
    frontend.read_until("the retry", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStreamReconnecting" && reply["retry_after_ms"].is_null())
    });
    // The game ended while the board was away.
    let mut over = game_full(&["f2f3", "e7e5", "g2g4", "d8h4"], human());
    over["state"] = game_state(&["f2f3", "e7e5", "g2g4", "d8h4"], "mate", Some("black"));
    lichess.push(GAME, over);
    let replies = frontend.read_until("the finished board", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["outcome"].is_object())
    });
    let board = replies.iter().rfind(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(board["move_history"], json!(["f3", "e5", "g4", "Qh4#"]), "{board}");
    assert_eq!(board["legal_moves"].as_array().map(Vec::len), Some(0), "{board}");
    let settle = Instant::now() + Duration::from_millis(500);
    let later = frontend.read_until("the finish to settle", |_| Instant::now() >= settle);
    let finishes = replies.iter().chain(&later).filter(|reply| reply["type"] == "GameFinished").count();
    assert_eq!(finishes, 1, "{replies:#?}\n{later:#?}");
    drop((frontend, lichess));
}

/// A game from a set position ends on the board, and Lichess's export leaves
/// out the starting position. The review fails but keeps the export; the
/// retry carries the board's start and line digest and opens from the kept
/// export without asking Lichess, once. Exports that disagree with the board,
/// or that Lichess is still writing, are refused with the reason.
#[cfg(feature = "test-endpoint")]
fn a_set_position_review_is_proven_by_the_board() {
    // Exports take a full Lichess id, which g1 is not.
    const STREAM: &str = "/api/board/game/stream/set00001";
    const EXPORT: &str = "GET /game/export/set00001";
    const START: &str = "8/4P1k1/8/8/8/8/6K1/8 w - - 0 1";
    let (lichess, mut frontend) = signed_in("set-review");
    lichess.stream(STREAM);
    let mut full = game_full(&[], human());
    full["id"] = json!("set00001");
    full["variant"] = json!({"key": "fromPosition", "name": "From Position"});
    full["initialFen"] = json!(START);
    full["state"] = game_state(&["e7e8q"], "resign", Some("white"));
    frontend.send(json!({"type": "ResumeGame", "game_id": "set00001"}));
    lichess.push(STREAM, full);
    let replies = frontend.read_until("the finished board", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["terminal_line_hash"].is_string())
    });
    let board = replies.iter().find(|reply| reply["type"] == "BoardState" && reply["terminal_line_hash"].is_string()).unwrap();
    assert_eq!(board["review_requires_initial_fen"], true, "{board}");
    let line_hash = board["terminal_line_hash"].as_str().unwrap().to_owned();

    let export = |initial_fen: Option<&str>, moves: &str, status: &str| {
        let mut export = json!({
            "id": "set00001", "rated": false, "variant": "fromPosition", "speed": "rapid", "status": status, "winner": "white",
            "createdAt": 1_700_000_000_000u64,
            "players": {
                "white": {"user": {"id": "me", "name": "Me"}, "rating": 1500},
                "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500},
            },
            "moves": moves, "clock": {"initial": 600, "increment": 0, "totalTime": 600},
        });
        if let Some(fen) = initial_fen {
            export["initialFen"] = json!(fen);
        }
        export
    };
    let review = |frontend: &mut Frontend, request: Value| {
        let request_id = request["request_id"].as_u64().unwrap();
        frontend.send(request);
        let replies = frontend.read_until("the review reply", |replies| {
            replies.iter().any(|reply| reply["request_id"] == request_id && reply["type"].as_str().is_some_and(|kind| kind.starts_with("GameMoves")))
        });
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let exports = || lichess.requests().iter().filter(|request| request.starts_with(EXPORT)).count();
    let proven = |request_id: u64| json!({
        "type": "RequestGameMoves", "game_id": "set00001", "request_id": request_id, "requires_initial_fen": true,
        "expected_initial_fen": START, "expected_line_hash": line_hash,
    });

    lichess.route(EXPORT, 200, export(None, "e8=Q", "resign"));
    let failed = review(&mut frontend, json!({"type": "RequestGameMoves", "game_id": "set00001", "request_id": 500, "requires_initial_fen": true}));
    assert_eq!(failed["type"], "GameMovesFailed", "{failed}");
    assert_eq!(failed["message"], "Lichess did not provide this game's starting position. Try again or export its PGN.");
    assert_eq!((&failed["missing_initial_fen"], &failed["archive_retained"], &failed["pgn_fallback"]), (&json!(true), &json!(true), &json!(true)), "{failed}");
    assert_eq!(exports(), 1);

    // Lichess is failing now; the kept export answers the proven retry.
    lichess.route(EXPORT, 500, json!({"error": "boom"}));
    let mut retry = proven(501);
    retry["retry_from_request_id"] = json!(500);
    retry["local_archive_only"] = json!(true);
    let opened = review(&mut frontend, retry);
    assert_eq!(opened["type"], "GameMoves", "{opened}");
    assert_eq!(opened["moves"], json!(["e8=Q"]), "{opened}");
    assert_eq!(opened["fens"][0], START, "{opened}");
    assert_eq!(opened["line_hash"], line_hash.as_str(), "{opened}");
    assert_ne!(opened["initial_fen_inferred"], true, "the start came from the board: {opened}");
    assert_eq!(exports(), 1, "the kept export, not another request");

    let mut again = proven(502);
    again["retry_from_request_id"] = json!(500);
    again["local_archive_only"] = json!(true);
    let failed = review(&mut frontend, again);
    assert_eq!(failed["message"], "Could not verify the saved replay. Try again.", "the export is kept once: {failed}");
    assert_eq!(exports(), 1);

    let failed = review(&mut frontend, proven(503));
    assert_eq!(failed["message"], "Could not open this game. Try again.", "no HTTP details: {failed}");
    assert_eq!(exports(), 2);
    lichess.route(EXPORT, 404, json!({"error": "Not found"}));
    let failed = review(&mut frontend, proven(599));
    assert_eq!(failed["message"], "Lichess couldn't find this game.", "gone for good: {failed}");
    assert_eq!(exports(), 3);
    lichess.route(EXPORT, 500, json!({"error": "boom"}));

    for (request_id, initial_fen, moves, status, message, pgn_fallback) in [
        (504, START, "e8=Q Kh6", "resign", "Lichess's export has different moves than this game. Try again or export its PGN.", json!(true)),
        (505, START, "e8=Q Kh6", "started", "Lichess is still updating this game's replay. Try again shortly.", Value::Null),
        (506, "8/4P1k1/8/8/8/8/5K2/8 w - - 0 1", "e8=Q", "resign",
            "Lichess's export starts from a different position than this game. Try again or export its PGN.", json!(true)),
        (507, START, "e8=Q Kf7", "resign", "Could not replay this game. Try again or export its PGN.", json!(true)),
    ] {
        lichess.route(EXPORT, 200, export(Some(initial_fen), moves, status));
        let failed = review(&mut frontend, proven(request_id));
        assert_eq!(failed["type"], "GameMovesFailed", "{failed}");
        assert_eq!(failed["message"], message, "{failed}");
        assert_eq!(failed["pgn_fallback"], pgn_fallback, "{failed}");
        assert!(failed.get("missing_initial_fen").is_none(), "{failed}");
    }

    // Lichess limits exports: each later review, a kept-archive retry
    // included, waits on the tablet instead of asking again.
    lichess.route(EXPORT, 429, json!({"error": "Too many requests"}));
    let limited = review(&mut frontend, proven(508));
    assert_eq!((&limited["type"], &limited["message"]), (&json!("GameMovesFailed"), &json!("Lichess limited game export requests.")), "{limited}");
    let wait = limited["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {limited}"));
    assert!(wait >= 59_000, "{limited}");
    let asked = exports();
    let mut kept = proven(509);
    kept["retry_from_request_id"] = json!(508);
    kept["local_archive_only"] = json!(true);
    for request in [proven(510), kept] {
        let waiting = review(&mut frontend, request);
        assert_eq!(waiting["message"], "Lichess limited game export requests.", "{waiting}");
        assert!(waiting["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{waiting}");
    }
    assert_eq!(exports(), asked, "the wait is kept on the tablet: {:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Lichess's export of a set-position game still reads as a standard game,
/// so Review infers the usual start and opens. The finished board then shows
/// the real start; leaving Review for it keeps the export only when asked to,
/// and the board's retry replays that export from the board's start without
/// asking Lichess again. Closing that review again without keeping it lets
/// the export go.
#[cfg(feature = "test-endpoint")]
fn a_review_left_for_the_board_keeps_its_export_when_asked() {
    const START: &str = "rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/RNB1KBNR w KQkq - 0 1";
    let (lichess, mut frontend) = signed_in("kept-review");
    // The third keeps the export, then lets it go when the board is left too.
    for (id, retain, released) in [("kept0001", true, false), ("kept0002", false, false), ("kept0003", true, true)] {
        let opens = retain && !released;
        let stream = format!("/api/board/game/stream/{id}");
        let export_route = format!("GET /game/export/{id}");
        lichess.stream(&stream);
        let mut full = game_full(&["e2e4"], human());
        full["id"] = json!(id);
        full["variant"] = json!({"key": "fromPosition", "name": "From Position"});
        full["initialFen"] = json!(START);
        frontend.send(json!({"type": "ResumeGame", "game_id": id}));
        lichess.push(&stream, full);
        frontend.read_until("the game on the board", |replies| has_type(replies, "BoardState"));

        let review = |frontend: &mut Frontend, request: Value| {
            let request_id = request["request_id"].as_u64().unwrap();
            frontend.send(request);
            let replies = frontend.read_until("the review reply", |replies| {
                replies.iter().any(|reply| reply["request_id"] == request_id && reply["type"].as_str().is_some_and(|kind| kind.starts_with("GameMoves")))
            });
            replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
        };
        lichess.route(&export_route, 200, json!({
            "id": id, "rated": false, "variant": "standard", "speed": "rapid", "status": "resign", "winner": "white",
            "createdAt": 1_700_000_000_000u64,
            "players": {
                "white": {"user": {"id": "me", "name": "Me"}, "rating": 1500},
                "black": {"user": {"id": "opp", "name": "Opp"}, "rating": 1500},
            },
            "moves": "e4 e5", "clock": {"initial": 600, "increment": 0, "totalTime": 600},
        }));
        let request_id = match id { "kept0001" => 600, "kept0002" => 610, _ => 620 };
        let inferred = review(&mut frontend, json!({"type": "RequestGameMoves", "game_id": id, "request_id": request_id}));
        assert_eq!((&inferred["type"], &inferred["initial_fen_inferred"], &inferred["archive_retained"]),
                   (&json!("GameMoves"), &json!(true), &json!(true)), "{inferred}");
        assert_ne!(inferred["fens"][0], START, "{inferred}");

        lichess.push(&stream, game_state(&["e2e4", "e7e5"], "resign", Some("white")));
        let replies = frontend.read_until("the finished board", |replies| {
            replies.iter().any(|reply| reply["type"] == "BoardState" && reply["terminal_line_hash"].is_string())
        });
        let board = replies.iter().find(|reply| reply["type"] == "BoardState" && reply["terminal_line_hash"].is_string()).unwrap();
        assert_eq!(board["review_requires_initial_fen"], true, "{board}");
        let line_hash = board["terminal_line_hash"].as_str().unwrap().to_owned();

        frontend.send(json!({"type": "CancelGameReview", "request_id": request_id, "retain_archive": retain}));
        if released {
            frontend.send(json!({"type": "CancelGameReview", "request_id": request_id, "retain_archive": false}));
        }
        lichess.route(&export_route, 500, json!({"error": "boom"}));
        let asked = lichess.requests().iter().filter(|request| request.starts_with(&export_route)).count();
        let reply = review(&mut frontend, json!({
            "type": "RequestGameMoves", "game_id": id, "request_id": request_id + 1, "requires_initial_fen": true,
            "expected_initial_fen": START, "expected_line_hash": line_hash,
            "retry_from_request_id": request_id, "local_archive_only": true,
        }));
        if opens {
            assert_eq!((&reply["type"], &reply["fens"][0], &reply["line_hash"]),
                       (&json!("GameMoves"), &json!(START), &json!(line_hash)), "{reply}");
            assert_ne!(reply["initial_fen_inferred"], true, "the start came from the board: {reply}");
        } else {
            assert_eq!(reply["message"], "Could not verify the saved replay. Try again.", "{reply}");
        }
        let now = lichess.requests().iter().filter(|request| request.starts_with(&export_route)).count();
        assert_eq!(now, asked, "the retry stays on the tablet");
    }
    drop((frontend, lichess));
}

/// A Swiss pairing, known from its start (the game's own snapshot names only
/// an arena), offers no abort, takeback or extra time, and no draw before
/// ply 60, as Lichess allows none of them there.
#[cfg(feature = "test-endpoint")]
fn a_swiss_game_keeps_lichess_mandatory_rules() {
    const SWISS: &str = "/api/board/game/stream/sw000001";
    let (lichess, mut frontend) = signed_in("swiss-game");
    lichess.stream(SWISS);
    lichess.push("/api/stream/event", json!({"type": "gameStart", "game": {
        "id": "sw000001", "gameId": "sw000001", "fullId": "sw000001abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "swiss", "speed": "rapid", "rated": true, "secondsLeft": 600,
        "status": {"id": 20, "name": "started"}, "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    let replies = frontend.read_until("the Swiss start", |replies| replies.iter().any(|reply| reply["type"] == "GameStarted" && reply["game_id"] == "sw000001"));
    // Named as an event pairing, so the next round can open from a result.
    let started = replies.iter().find(|reply| reply["type"] == "GameStarted").unwrap();
    assert_eq!(started["paired_event"], "swiss", "{started}");
    frontend.send(json!({"type": "ResumeGame", "game_id": "sw000001"}));
    let mut full = game_full(&[], human());
    full["id"] = json!("sw000001");
    full["rated"] = json!(true);
    // 1.5 s left to make the first move.
    full["state"]["expiration"] = json!({"idleMillis": 13_500, "millisToMove": 15_000});
    lichess.push(SWISS, full);
    let board = |frontend: &mut Frontend, what: &str, plies: usize| {
        let at = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "sw000001" &&
            reply["move_history"].as_array().map_or(plies == 0, |history| history.len() == plies);
        let replies = frontend.read_until(what, |replies| replies.iter().any(at));
        replies.into_iter().rfind(at).unwrap()
    };
    let opened = board(&mut frontend, "the Swiss board", 0);
    assert_eq!((&opened["can_abort"], &opened["can_give_time"]), (&json!(false), &json!(false)), "{opened}");
    assert_eq!(opened["paired_event"], "swiss", "{opened}");
    assert_eq!(opened["main_clock_paused"], true, "{opened}");
    assert!(opened["first_move_time_ms"].as_u64().is_some_and(|left| left <= 1_500), "{opened}");
    // At the deadline Lichess starts a Swiss game's clock rather than abort
    // it, and streams nothing: a board asked for then shows it running.
    std::thread::sleep(Duration::from_millis(1_800));
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "sw000001"}));
    let running = board(&mut frontend, "the board after the deadline", 0);
    assert_eq!(running["main_clock_paused"], false, "{running}");
    assert!(running.get("first_move_time_ms").is_none_or(Value::is_null), "{running}");
    let charged = opened["white_time_ms"].as_u64().unwrap() - running["white_time_ms"].as_u64().unwrap();
    assert!((1..=1_000).contains(&charged), "the mover pays from the deadline: {running}");
    assert_eq!(running["black_time_ms"], opened["black_time_ms"], "{running}");
    // The Swiss has its own chat (RoundGame.hasChat): a preset is not posted.
    frontend.send(json!({"type": "SendChat", "game_id": "sw000001", "text": "Good luck"}));
    let replies = frontend.read_until("the refused preset", |replies| has_type(replies, "ChatFailed"));
    let refused = replies.iter().find(|reply| reply["type"] == "ChatFailed").unwrap();
    assert_eq!(refused["message"], "Lichess has no player chat in this game.", "{refused}");
    lichess.push(SWISS, game_state(&["e2e4", "e7e5"], "started", None));
    let played = board(&mut frontend, "two plies in", 2);
    assert_eq!((&played["can_offer_draw"], &played["can_offer_takeback"], &played["can_give_time"]),
        (&json!(false), &json!(false), &json!(false)), "{played}");
    // Its result offers no rematch (Rematcher.couldRematch).
    lichess.push(SWISS, game_state(&["e2e4", "e7e5"], "resign", Some("white")));
    let over = frontend.read_until("the Swiss result", |replies| replies.iter().any(|reply| reply["type"] == "BoardState" && reply["outcome"].is_object()));
    let over = over.iter().rfind(|reply| reply["type"] == "BoardState" && reply["outcome"].is_object()).unwrap();
    assert!(over.get("rematch").is_none(), "{over}");
    assert!(!lichess.requests().iter().any(|request| request.ends_with("/chat")), "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// Rated takebacks follow the account's own takeback preference, read once
/// per sign-in: Lichess allows one when both players' preferences say
/// always (Takebacker.isAllowedByPrefs), its default.
#[cfg(feature = "test-endpoint")]
fn rated_takebacks_follow_the_account_preference() {
    const RATED: &str = "/api/board/game/stream/rt000001";
    let (lichess, mut frontend) = signed_in("rated-takeback");
    lichess.wait_for_request("GET /api/account/preferences");
    lichess.stream(RATED);
    frontend.send(json!({"type": "ResumeGame", "game_id": "rt000001"}));
    let mut full = game_full(&["e2e4", "e7e5"], human());
    full["id"] = json!("rt000001");
    full["rated"] = json!(true);
    lichess.push(RATED, full.clone());
    let at = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == "rt000001";
    let replies = frontend.read_until("the rated board", |replies| replies.iter().any(at));
    let board = replies.iter().rfind(|reply| at(reply)).unwrap();
    assert_eq!((&board["rated"], &board["can_offer_takeback"]), (&json!(true), &json!(true)), "{board}");
    // Changed on Lichess meanwhile (a tablet stays signed in for weeks): read
    // again once the account stream is back, as after every wake.
    lichess.route("GET /api/account/preferences", 200, json!({"prefs": {"takeback": 1, "moretime": 2}, "language": "en-GB"}));
    lichess.close("/api/stream/event");
    lichess.push("/api/stream/event", json!({"type": "notAnEventWeKnow"}));
    frontend.read_until("the changed preference on the open board", |replies| {
        replies.iter().any(|reply| at(reply) && reply["can_offer_takeback"] == false)
    });
    let reads = lichess.requests().iter().filter(|request| request.as_str() == "GET /api/account/preferences").count();
    assert_eq!(reads, 2, "{:#?}", lichess.requests());
    drop((frontend, lichess));

    // Read late, after a rated board opened: unread, the board allows casual
    // takebacks only, and the preference reaches the open board once read.
    const PREFERENCES: &str = "GET /api/account/preferences";
    let (lichess, mut frontend) = signed_in_with("rated-takeback-late", |lichess| lichess.hold(PREFERENCES));
    lichess.wait_for_request(PREFERENCES);
    lichess.stream(RATED);
    frontend.send(json!({"type": "ResumeGame", "game_id": "rt000001"}));
    lichess.push(RATED, full);
    let replies = frontend.read_until("the rated board, preferences unread", |replies| replies.iter().any(at));
    let board = replies.iter().rfind(|reply| at(reply)).unwrap();
    assert_eq!(board["can_offer_takeback"], false, "unread, a rated game takes none: {board}");
    lichess.release(PREFERENCES);
    let replies = frontend.read_until("the preference on the open board", |replies| {
        replies.iter().any(|reply| at(reply) && reply["can_offer_takeback"] == true)
    });
    assert!(replies.iter().any(at), "{replies:#?}");
    drop((frontend, lichess));

    // A read that fails is made again, and the open board then takes the
    // preference: one failure would otherwise cost the whole sign-in.
    let (lichess, mut frontend) = signed_in_with("rated-takeback-retried", |lichess| {
        lichess.route(PREFERENCES, 500, json!({"error": "Internal error"}));
    });
    lichess.wait_for_request(PREFERENCES);
    lichess.stream(RATED);
    frontend.send(json!({"type": "ResumeGame", "game_id": "rt000001"}));
    let mut full = game_full(&["e2e4", "e7e5"], human());
    full["id"] = json!("rt000001");
    full["rated"] = json!(true);
    lichess.push(RATED, full);
    let replies = frontend.read_until("the rated board, preferences failed", |replies| replies.iter().any(at));
    let board = replies.iter().rfind(|reply| at(reply)).unwrap();
    assert_eq!(board["can_offer_takeback"], false, "{board}");
    lichess.route(PREFERENCES, 200, json!({"prefs": {"takeback": 3, "moretime": 2}, "language": "en-GB"}));
    frontend.read_until("the preference read again", |replies| {
        replies.iter().any(|reply| at(reply) && reply["can_offer_takeback"] == true)
    });
    let reads = lichess.requests().iter().filter(|request| request.as_str() == PREFERENCES).count();
    // Two, unless the board took over the 2 s first wait to open.
    assert!((2..=3).contains(&reads), "{:#?}", lichess.requests());
    drop((frontend, lichess));

    // Still failing when the account stream comes back (the network with
    // it, as after a wake): read again then, not at the end of the backoff.
    let (lichess, frontend) = signed_in_with("rated-takeback-resumed", |lichess| {
        lichess.route(PREFERENCES, 500, json!({"error": "Internal error"}));
    });
    let reads = || lichess.requests().iter().filter(|request| request.as_str() == PREFERENCES).count();
    let deadline = Instant::now() + Duration::from_secs(10);
    while reads() < 2 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    // The next read waits 4 s.
    lichess.route(PREFERENCES, 200, json!({"prefs": {"takeback": 3, "moretime": 2}, "language": "en-GB"}));
    let resumed = Instant::now();
    lichess.close("/api/stream/event");
    lichess.push("/api/stream/event", json!({"type": "notAnEventWeKnow"}));
    while reads() < 3 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(resumed.elapsed() < Duration::from_millis(2500), "read at the backoff's end: {:?}", resumed.elapsed());
    // That read stood for the stream's return: no second one follows.
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(reads(), 3, "{:#?}", lichess.requests());
    drop((frontend, lichess));
}

/// An opponent's Rematch reaches the tablet only as an account-stream
/// challenge event (Lichess never lists it). The offer is listed, stays
/// through list reads, leaves when withdrawn (or when a newer offer for the
/// game replaces it, as Lichess may not say it was withdrawn), and is
/// accepted with Lichess's own accept, its terms already known; its game,
/// created just after, opens once Lichess has it. An offer already gone says
/// so, and an offer for someone else is not listed.
#[cfg(feature = "test-endpoint")]
fn an_opponents_rematch_offer_is_listed_and_accepted() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in("rematch-offer");
    let offer = |id: &str, dest: &str| json!({"type": "challenge", "challenge": {
        "id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": dest, "name": dest, "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "perf": {"icon": "#", "name": "Rapid"}, "rematchOf": "g1",
    }, "compat": {"bot": false, "board": true}});
    let ids = |reply: &Value| reply["challenges"].as_array().map(|list| {
        list.iter().map(|challenge| challenge["id"].as_str().unwrap_or_default().to_owned()).collect::<Vec<_>>()
    }).unwrap_or_default();
    let read_reply = |reply: &Value| reply["type"] == "PendingChallenges" && reply.get("cached").is_none();
    frontend.send(json!({"type": "RequestChallenges"}));
    frontend.read_until("the empty list", |replies| replies.iter().any(read_reply));

    lichess.push(EVENTS, offer("next1234", "me"));
    // Listed at once, then kept by the list read the event prompts.
    let replies = frontend.read_until("the offer and the read after it", |replies| {
        replies.iter().any(|reply| read_reply(reply) && ids(reply) == ["next1234"])
    });
    let first = replies.iter().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!((&first["cached"], ids(first)), (&json!(true), vec!["next1234".to_owned()]), "{first}");
    let row = &first["challenges"][0];
    assert_eq!((&row["rematch_of"], &row["challenger"], &row["board_supported"], &row["limit_seconds"]),
        (&json!("g1"), &json!("Opp"), &json!(true), &json!(600)), "{row}");

    // Someone else's offer is not this account's to answer.
    lichess.push(EVENTS, offer("else1234", "someone"));
    let replies = frontend.read_until("the read after the other offer", |replies| replies.iter().any(read_reply));
    assert!(replies.iter().filter(|reply| reply["type"] == "PendingChallenges").all(|reply| ids(reply) == ["next1234"]), "{replies:#?}");

    lichess.push(EVENTS, json!({"type": "challengeCanceled", "challenge": {"id": "next1234", "status": "canceled"}}));
    frontend.read_until("the withdrawn offer", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply).is_empty())
    });
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("the read after the withdrawal", |replies| replies.iter().any(read_reply));
    assert!(ids(replies.iter().find(|reply| read_reply(reply)).unwrap()).is_empty(), "{replies:#?}");

    // A quick pairing keeps its source in a rematch, and Lichess keeps a
    // Blitz game from a pool off the Board API: the board says so, and
    // refuses it without asking Lichess.
    lichess.push(EVENTS, json!({"type": "gameStart", "game": {
        "id": "pool1234", "gameId": "pool1234", "fullId": "pool1234abcd", "color": "white",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "hasMoved": false, "isMyTurn": true,
        "lastMove": "", "source": "pool", "speed": "rapid", "rated": false, "status": {"id": 20, "name": "started"},
        "variant": {"key": "standard", "name": "Standard"}, "secondsLeft": 600,
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500}, "compat": {"bot": false, "board": true},
    }}));
    frontend.read_until("the pool game", |replies| has_type(replies, "GameStarted"));
    let mut blitz = offer("blitz123", "me");
    blitz["challenge"]["rematchOf"] = json!("pool1234");
    blitz["challenge"]["speed"] = json!("blitz");
    blitz["challenge"]["timeControl"] = json!({"type": "clock", "limit": 180, "increment": 2, "show": "3+2"});
    lichess.push(EVENTS, blitz);
    let replies = frontend.read_until("the blitz rematch offer", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply) == ["blitz123"])
    });
    let listed = replies.iter().find(|reply| reply["type"] == "PendingChallenges" && ids(reply) == ["blitz123"]).unwrap();
    let row = &listed["challenges"][0];
    assert_eq!((&row["board_supported"], &row["board_unavailable_reason"]),
        (&json!(false), &json!("Lichess allows Rapid or slower for a rematch of a lobby game on the tablet.")), "{row}");
    frontend.send(json!({"type": "AcceptChallenge", "id": "blitz123", "request_id": 899}));
    let replies = frontend.read_until("the refused blitz rematch", |replies| answered(replies, 899));
    let refused = replies.iter().find(|reply| reply["request_id"] == 899).unwrap();
    assert_ne!(refused["type"], "ChallengeAccepted", "{refused}");
    assert!(!lichess.requests().iter().any(|request| request.contains("/api/challenge/blitz123")), "{:#?}", lichess.requests());
    lichess.push(EVENTS, json!({"type": "challengeCanceled", "challenge": {"id": "blitz123", "status": "canceled"}}));
    frontend.read_until("the withdrawn blitz offer", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply).is_empty())
    });

    // Withdrawn without a cancel (Lichess drops the offer before it could
    // say so): offered again under a new id, the new offer replaces it.
    lichess.push(EVENTS, offer("stale123", "me"));
    frontend.read_until("the offer later withdrawn", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply) == ["stale123"])
    });
    // Offered again and accepted: Lichess's accept takes the offer as is.
    lichess.push(EVENTS, offer("next1234", "me"));
    frontend.read_until("the second offer and the read after it", |replies| {
        replies.iter().any(|reply| read_reply(reply) && ids(reply) == ["next1234"])
    });
    lichess.route("POST /api/challenge/next1234/accept", 200, json!({"ok": true}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "next1234", "request_id": 900}));
    let replies = frontend.read_until("the accepted offer", |replies| answered(replies, 900));
    let accepted = replies.iter().find(|reply| reply["request_id"] == 900).unwrap();
    assert_eq!((&accepted["type"], &accepted["game_id"]), (&json!("ChallengeAccepted"), &json!("next1234")), "{accepted}");
    let asked: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/api/challenge/next1234")).collect();
    assert_eq!(asked, ["POST /api/challenge/next1234/accept"], "no details lookup: {asked:#?}");

    // Lichess creates the game just after answering the accept: its stream
    // is not found at first, and the board waits for it rather than failing.
    const NEXT: &str = "/api/board/game/stream/next1234";
    lichess.route(&format!("GET {NEXT}"), 404, json!({"error": "No such game"}));
    frontend.send(json!({"type": "ResumeGame", "game_id": "next1234"}));
    lichess.wait_for_request(&format!("GET {NEXT}"));
    std::thread::sleep(Duration::from_millis(300));
    lichess.stream(NEXT);
    let mut full = game_full(&[], human());
    full["id"] = json!("next1234");
    lichess.push(NEXT, full);
    let replies = frontend.read_until("the rematch board", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["game_id"] == "next1234") || has_type(replies, "GameStreamFailed")
    });
    assert!(!has_type(&replies, "GameStreamFailed"), "{replies:#?}");
    let tries = lichess.requests().iter().filter(|request| *request == &format!("GET {NEXT}")).count();
    assert!(tries >= 2, "asked again: {:#?}", lichess.requests());

    // An offer Lichess has already dropped says so in its own words.
    lichess.push(EVENTS, offer("gone5678", "me"));
    frontend.read_until("the dropped offer", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply) == ["gone5678"])
    });
    lichess.route("POST /api/challenge/gone5678/accept", 404, json!({"error": "Not found"}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "gone5678", "request_id": 901}));
    let replies = frontend.read_until("the refused rematch", |replies| {
        answered(replies, 901) && replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply).is_empty())
    });
    let refused = replies.iter().find(|reply| reply["request_id"] == 901).unwrap();
    assert_eq!((&refused["type"], &refused["message"]),
        (&json!("ChallengeActionFailed"), &json!("This rematch offer is no longer available.")), "{refused}");
    assert_eq!(refused["gone"], true, "{refused}");
    drop((frontend, lichess));
}

/// An invitation Lichess no longer has (withdrawn or expired without a cancel
/// event) leaves the list when a response to it is refused, and a list read
/// already under way does not bring it back; a request during that read gets
/// the kept list and joins it. Another refusal rereads the list. Declining an
/// invitation the board cannot play tells the challenger why, and declining
/// one Lichess no longer has counts as declined.
#[cfg(feature = "test-endpoint")]
fn an_invitation_lichess_no_longer_has_leaves_the_list() {
    const LIST: &str = "GET /api/challenge";
    let (lichess, mut frontend) = signed_in("gone-invitations");
    let invitation = |id: &str, variant: (&str, &str), speed: &str, limit: u32| json!({
        "id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": variant.0, "name": variant.1}, "rated": false, "speed": speed,
        "timeControl": {"type": "clock", "limit": limit, "increment": 0},
        "color": "random", "perf": {"name": "Rapid"}, "direction": "in",
    });
    let standard = ("standard", "Standard");
    lichess.route(LIST, 200, json!({"in": [
        invitation("expired1", standard, "rapid", 600), invitation("atomic01", ("atomic", "Atomic"), "rapid", 600),
        invitation("bullet01", standard, "bullet", 60), invitation("rapid001", standard, "rapid", 600),
    ], "out": []}));
    let ids = |reply: &Value| reply["challenges"].as_array().map(|list| {
        list.iter().map(|challenge| challenge["id"].as_str().unwrap_or_default().to_owned()).collect::<Vec<_>>()
    });
    frontend.send(json!({"type": "RequestChallenges"}));
    let replies = frontend.read_until("the invitations", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply).is_some_and(|ids| ids.len() == 4))
    });
    let listed = replies.iter().rfind(|reply| reply["type"] == "PendingChallenges").unwrap();
    let unplayable: Vec<&Value> = listed["challenges"].as_array().unwrap().iter().filter(|row| row["board_supported"] == false).collect();
    assert_eq!(unplayable.len(), 2, "{listed}");

    // The list alone (its query aside), not one challenge's status.
    let reads = |lichess: &mock_lichess::MockLichess| lichess.requests().iter()
        .filter(|request| request.as_str() == LIST || request.starts_with(&format!("{LIST}?"))).count();
    let wait_for_reads = |lichess: &mock_lichess::MockLichess, count: usize| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while reads(lichess) < count {
            assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    };
    // A read that is under way, and will still list the invitation.
    lichess.hold(LIST);
    let before = reads(&lichess);
    frontend.send(json!({"type": "RequestChallenges"}));
    wait_for_reads(&lichess, before + 1);
    // A request meanwhile, say from a reloaded Home, gets the kept list and
    // joins the read under way.
    frontend.send(json!({"type": "RequestChallenges"}));
    let kept_then_loading = |replies: &[Value]| replies.iter().position(|reply| reply["type"] == "PendingChallenges")
        .is_some_and(|at| replies[at..].iter().any(|reply| reply["type"] == "ChallengesLoading"));
    let replies = frontend.read_until("the request during the read", kept_then_loading);
    let kept = replies.iter().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!((&kept["cached"], ids(kept).map(|ids| ids.len())), (&json!(true), Some(4)), "{kept}");
    let loading = replies.iter().rfind(|reply| reply["type"] == "ChallengesLoading").unwrap();
    assert_eq!(loading["loading"], true, "{loading}");
    assert_eq!(reads(&lichess), before + 1, "{:#?}", lichess.requests());
    lichess.route("POST /api/challenge/expired1/accept", 404, json!({"error": "Not found"}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "expired1", "request_id": 760}));
    let without = |reply: &Value| reply["type"] == "PendingChallenges" && ids(reply).is_some_and(|ids| !ids.contains(&"expired1".to_owned()));
    let mut replies = frontend.read_until("the refused accept", |replies| answered(replies, 760) && replies.iter().any(without));
    let refused = replies.iter().find(|reply| reply["request_id"] == 760).unwrap();
    assert_eq!((&refused["type"], &refused["message"]), (&json!("ChallengeActionFailed"), &json!("This challenge is no longer available.")), "{refused}");
    assert_eq!(refused["gone"], true, "{refused}");
    let changed = replies.iter().find(|reply| without(reply)).unwrap();
    assert_eq!(changed["cached"], true, "the kept list trimmed, not a read: {changed}");
    lichess.release(LIST);
    // The held read, then the one the refusal asked for.
    wait_for_reads(&lichess, before + 2);
    let settle = Instant::now() + Duration::from_millis(400);
    replies.extend(frontend.read_until("the rereads to settle", |_| Instant::now() >= settle));
    let lists: Vec<&Value> = replies.iter().filter(|reply| reply["type"] == "PendingChallenges").collect();
    assert!(lists.iter().all(|reply| without(reply)), "the invitation stays off: {lists:#?}");
    assert_eq!(lists.last().and_then(|reply| ids(reply)).map(|ids| ids.len()), Some(3), "{lists:#?}");
    assert!(lists.last().unwrap().get("cached").is_none(), "the reread's own list: {lists:#?}");

    // Any other refusal from Lichess rereads the list, and keeps the row.
    let before = reads(&lichess);
    lichess.route("POST /api/challenge/rapid001/accept", 400, json!({"error": "This challenge is not for you"}));
    frontend.send(json!({"type": "AcceptChallenge", "id": "rapid001", "request_id": 761}));
    let replies = frontend.read_until("the other refusal", |replies| answered(replies, 761));
    let refused = replies.iter().find(|reply| reply["request_id"] == 761).unwrap();
    assert_eq!(refused["message"], "This challenge is not for you", "{refused}");
    wait_for_reads(&lichess, before + 1);

    for (id, request_id, reason) in [
        ("atomic01", 762, Some("reason=variant")), ("bullet01", 763, Some("reason=tooFast")), ("rapid001", 764, None),
    ] {
        let route = format!("POST /api/challenge/{id}/decline");
        lichess.route(&route, 200, json!({"ok": true}));
        frontend.send(json!({"type": "DeclineChallenge", "id": id, "request_id": request_id}));
        // Each decline rereads the list; a request during that read joins it.
        let reread = |replies: &[Value]| replies.iter().position(|reply| reply["request_id"] == request_id)
            .is_some_and(|at| replies[at..].iter().any(|reply| reply["type"] == "PendingChallenges"));
        let replies = frontend.read_until("the decline and its reread", reread);
        let declined = replies.iter().find(|reply| reply["request_id"] == request_id).unwrap();
        assert_eq!(declined["type"], "ChallengeDeclined", "{declined}");
        assert_eq!(lichess.body_of(&route).as_deref(), reason, "{id}");
    }

    // Declining one Lichess no longer has is a decline all the same.
    lichess.route(LIST, 200, json!({"in": [invitation("expired2", standard, "rapid", 600)], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    frontend.read_until("the next invitation", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply) == Some(vec!["expired2".to_owned()]))
    });
    lichess.route("POST /api/challenge/expired2/decline", 404, json!({"error": "Not found"}));
    let before = reads(&lichess);
    frontend.send(json!({"type": "DeclineChallenge", "id": "expired2", "request_id": 765}));
    let replies = frontend.read_until("the gone decline and its reread", |replies| {
        answered(replies, 765) && replies.iter().any(|reply| reply["type"] == "PendingChallenges")
    });
    let declined = replies.iter().find(|reply| reply["request_id"] == 765).unwrap();
    assert_eq!((&declined["type"], &declined["challenge_id"]), (&json!("ChallengeDeclined"), &json!("expired2")), "{declined}");
    assert_eq!(reads(&lichess), before + 1, "{:#?}", lichess.requests());
    let listed = replies.iter().find(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert_eq!(ids(listed), Some(vec![]), "a read that still lists it leaves it off: {listed}");

    // Lichess answers alike for one accepted on the phone before the account
    // stream says so: its status shows that, and the player is told the game
    // is on rather than that it was declined.
    lichess.route(LIST, 200, json!({"in": [invitation("phone001", standard, "rapid", 600)], "out": []}));
    frontend.send(json!({"type": "RequestChallenges"}));
    frontend.read_until("the invitation taken on the phone", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && ids(reply) == Some(vec!["phone001".to_owned()]))
    });
    lichess.route("POST /api/challenge/phone001/decline", 404, json!({"error": "Not found"}));
    lichess.route("GET /api/challenge/phone001/show", 200, json!({"id": "phone001", "status": "accepted"}));
    frontend.send(json!({"type": "DeclineChallenge", "id": "phone001", "request_id": 766}));
    let replies = frontend.read_until("the decline of an accepted invitation", |replies| answered(replies, 766));
    let refused = replies.iter().find(|reply| reply["request_id"] == 766).unwrap();
    assert_eq!(refused["type"], "ChallengeActionFailed", "{refused}");
    assert_eq!(refused["message"], "This challenge was accepted, and its game has started.", "{refused}");
    drop((frontend, lichess));
}

/// The challenge list reads plainly when the token lacks the permission or
/// Lichess fails. An invitation that is not in the list has its terms read
/// before it is accepted: a bullet game is refused without accepting, a rapid
/// one is accepted, and terms that are gone, unreadable or too vague to judge
/// are refused plainly. When Lichess cannot show terms, the tablet waits it out
/// for every invitation without asking again; declining needs no terms.
#[cfg(feature = "test-endpoint")]
fn invitations_outside_the_list_are_checked_before_accepting() {
    const LIST: &str = "GET /api/challenge";
    let (lichess, mut frontend) = signed_in("invitations");
    let list_failure = |frontend: &mut Frontend| {
        frontend.send(json!({"type": "RequestChallenges"}));
        let replies = frontend.read_until("the list failure", |replies| has_type(replies, "ChallengesLoadFailed"));
        replies.into_iter().find(|reply| reply["type"] == "ChallengesLoadFailed").unwrap()
    };
    lichess.route(LIST, 500, json!({"error": "boom"}));
    let failed = list_failure(&mut frontend);
    assert!(failed["message"].as_str().unwrap().starts_with("Couldn't load challenges. "), "{failed}");
    assert!(!failed["message"].as_str().unwrap().contains("500"), "{failed}");
    assert!(failed.get("retryable").is_none(), "{failed}");
    lichess.route(LIST, 403, json!({"error": "Missing scope: challenge:read"}));
    let denial = "To see incoming challenges, sign in with a token with Read challenges (challenge:read) permission.";
    let failed = list_failure(&mut frontend);
    assert_eq!(failed["message"], denial);
    assert_eq!(failed["retryable"], false, "retrying cannot help: {failed}");
    // The token's permissions hold for the session: asking again cannot help.
    let lists = || lichess.requests().iter().filter(|request| request.as_str() == LIST).count();
    let before = lists();
    lichess.route(LIST, 200, json!({"in": [], "out": []}));
    assert_eq!(list_failure(&mut frontend)["message"], denial);
    assert_eq!(lists(), before, "the denial is not asked again");
    // A rematch offer still reaches the board by the stream, and a reloaded
    // screen sees it after the denial, which empties the list.
    lichess.push("/api/stream/event", json!({"type": "challenge", "challenge": {
        "id": "offer001", "url": "https://lichess.org/offer001", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "perf": {"icon": "#", "name": "Rapid"}, "rematchOf": "g1",
    }, "compat": {"bot": false, "board": true}}));
    let offered = |replies: &[Value]| replies.iter().any(|reply| {
        reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "offer001"
    });
    frontend.read_until("the rematch offer", offered);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.send(json!({"type": "RequestChallenges", "replay_cached": true}));
    let replies = frontend.read_until("the reloaded offer", offered);
    let denied_at = replies.iter().position(|reply| reply["type"] == "ChallengesLoadFailed").expect("the denial is said again");
    let offered_at = replies.iter().rposition(|reply| reply["type"] == "PendingChallenges").unwrap();
    assert!(denied_at < offered_at, "the offer follows the denial: {replies:#?}");
    assert_eq!(lists(), before, "still not asked again");

    let terms = |id: &str, speed: &str, limit: u32| json!({
        "id": id, "status": "created", "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": speed,
        "timeControl": {"type": "clock", "limit": limit, "increment": 0},
        "challenger": {"id": "opp", "name": "Opp"}, "destUser": {"id": "me", "name": "Me"}, "color": "random", "direction": "in",
    });
    let act = |frontend: &mut Frontend, kind: &str, id: &str, request_id: u64| {
        frontend.send(json!({"type": kind, "id": id, "request_id": request_id}));
        let replies = frontend.read_until("the invitation reply", |replies| answered(replies, request_id));
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let posts = |id: &str| lichess.requests().iter().filter(|request| request.starts_with(&format!("POST /api/challenge/{id}/"))).count();
    let shows = || lichess.requests().iter().filter(|request| request.ends_with("/show")).count();

    lichess.route("GET /api/challenge/bullet01/show", 200, terms("bullet01", "bullet", 60));
    let refused = act(&mut frontend, "AcceptChallenge", "bullet01", 600);
    assert_eq!(refused["type"], "ChallengeActionFailed", "{refused}");
    assert_eq!(refused["message"], "Lichess allows Blitz or slower for challenges played on the tablet.", "{refused}");
    assert!(refused.get("gone").is_none(), "a refusal on the tablet leaves it listed: {refused}");
    assert_eq!(posts("bullet01"), 0, "a game the board cannot play is not accepted");

    lichess.route("GET /api/challenge/rapid001/show", 200, terms("rapid001", "rapid", 600));
    lichess.route("POST /api/challenge/rapid001/accept", 200, json!({"ok": true}));
    let accepted = act(&mut frontend, "AcceptChallenge", "rapid001", 601);
    assert_eq!((&accepted["type"], &accepted["game_id"]), (&json!("ChallengeAccepted"), &json!("rapid001")), "{accepted}");
    assert_eq!(posts("rapid001"), 1);

    // Terms that cannot be read, or say too little to judge, are never accepted.
    let mut vague = terms("vague001", "rapid", 600);
    vague.as_object_mut().unwrap().remove("speed");
    vague.as_object_mut().unwrap().remove("timeControl");
    lichess.route("GET /api/challenge/vague001/show", 200, vague);
    lichess.route("GET /api/challenge/gone0001/show", 404, json!({"error": "Not found"}));
    lichess.route("GET /api/challenge/fail0001/show", 500, json!({"error": "boom"}));
    for (id, request_id, message) in [
        ("vague001", 605, "Couldn't check whether this challenge can be played on the tablet. Try again."),
        ("gone0001", 606, "This challenge is no longer available."),
        ("fail0001", 607, "Lichess is having trouble. Try again shortly."),
    ] {
        let refused = act(&mut frontend, "AcceptChallenge", id, request_id);
        assert_eq!((&refused["type"], &refused["message"]), (&json!("ChallengeActionFailed"), &json!(message)), "{refused}");
        assert_eq!(posts(id), 0, "{id}");
    }

    lichess.route_with_headers("GET /api/challenge/slow0001/show", 503, json!({}), &[("retry-after", "20")]);
    let waiting = act(&mut frontend, "AcceptChallenge", "slow0001", 602);
    assert_eq!(waiting["message"], "Lichess challenge details are temporarily unavailable. Try again in 20s.", "{waiting}");
    assert!(waiting["details_retry_after_ms"].as_u64().is_some_and(|wait| (15_000..=20_000).contains(&wait)), "{waiting}");
    assert!(waiting.get("retry_after_ms").is_none(), "declining stays open: {waiting}");
    assert!(waiting.get("wait_reason").is_none(), "an outage names no reason: {waiting}");
    let before = shows();
    lichess.route("GET /api/challenge/slow0002/show", 200, terms("slow0002", "rapid", 600));
    let waiting = act(&mut frontend, "AcceptChallenge", "slow0002", 603);
    assert!(waiting["details_retry_after_ms"].as_u64().is_some_and(|wait| wait <= 20_000), "{waiting}");
    assert_eq!((shows(), posts("slow0002")), (before, 0), "the wait holds for every invitation");
    lichess.route("POST /api/challenge/slow0002/decline", 200, json!({"ok": true}));
    let declined = act(&mut frontend, "DeclineChallenge", "slow0002", 604);
    assert_eq!(declined["type"], "ChallengeDeclined", "{declined}");
    assert_eq!(posts("slow0002"), 1);
    drop((frontend, lichess));
}

/// Lichess's game actions are down for a while: the board hears how long
/// before the action fails, and a second action waits without posting.
/// Declining a challenge is rate limited the same way. Once Lichess reports
/// the game finished, an action waits for the final position instead of
/// posting. A reload tells the new screen about every wait still running.
#[cfg(feature = "test-endpoint")]
fn action_waits_reach_a_reloaded_screen() {
    let (lichess, mut frontend, _board) = signed_in_board("waits", &["e2e4", "e7e5"], human());
    let action = |frontend: &mut Frontend, message: Value| {
        let request_id = message["request_id"].as_u64().unwrap();
        frontend.send(message);
        frontend.read_until("the action reply", |replies| {
            replies.iter().any(|reply| reply["request_id"] == request_id && reply["type"] == "GameActionFailed")
        })
    };
    let unavailable = "Lichess game actions are temporarily unavailable. Wait before trying again.";
    lichess.route_with_headers("POST /api/board/game/g1/resign", 503, json!({}), &[("retry-after", "30")]);
    let replies = action(&mut frontend, json!({"type": "Resign", "request_id": 700, "expected_game_id": "g1"}));
    let wait = replies.iter().position(|reply| reply["type"] == "GameActionCooldown").expect("the wait is announced");
    let failed = replies.iter().position(|reply| reply["type"] == "GameActionFailed").unwrap();
    assert!(wait < failed, "the wait reaches the board first: {replies:#?}");
    assert!(replies[wait]["retry_after_ms"].as_u64().is_some_and(|ms| (25_000..=30_000).contains(&ms)), "{}", replies[wait]);
    assert_eq!(replies[wait]["wait_reason"], "unavailable");
    assert_eq!(replies[failed]["message"], unavailable, "{}", replies[failed]);
    assert_eq!(replies[failed]["wait_reason"], "unavailable");
    lichess.route("POST /api/board/game/g1/abort", 200, json!({"ok": true}));
    let replies = action(&mut frontend, json!({"type": "Abort", "request_id": 701, "expected_game_id": "g1"}));
    let failed = replies.iter().find(|reply| reply["type"] == "GameActionFailed").unwrap();
    assert_eq!(failed["message"], unavailable, "{failed}");
    assert!(failed["retry_after_ms"].as_u64().is_some_and(|ms| ms <= 30_000), "{failed}");
    assert!(!lichess.requests().iter().any(|request| request.ends_with("/abort")), "the wait holds without posting");

    lichess.route("POST /api/challenge/c9/decline", 429, json!({}));
    frontend.send(json!({"type": "DeclineChallenge", "id": "c9", "request_id": 702}));
    let replies = frontend.read_until("the limited decline", |replies| answered(replies, 702));
    let limited = replies.iter().find(|reply| reply["request_id"] == 702).unwrap();
    assert_eq!(limited["type"], "ChallengeActionFailed", "{limited}");
    assert!(limited["message"].as_str().unwrap().starts_with("Lichess is limiting challenge responses. Try again in "), "{limited}");
    assert!(limited["retry_after_ms"].as_u64().is_some_and(|ms| ms >= 59_000), "at least Lichess's minute: {limited}");
    assert!(limited.get("wait_reason").is_none(), "a rate limit is not an outage: {limited}");
    // Accepting meanwhile waits too, without asking Lichess.
    let responses = |lichess: &mock_lichess::MockLichess| lichess.requests().iter().filter(|request| request.starts_with("POST /api/challenge/c9/")).count();
    let asked = responses(&lichess);
    frontend.send(json!({"type": "AcceptChallenge", "id": "c9", "request_id": 704}));
    let replies = frontend.read_until("the waiting accept", |replies| answered(replies, 704));
    let waiting = replies.iter().find(|reply| reply["request_id"] == 704).unwrap();
    assert_eq!(waiting["type"], "ChallengeActionFailed", "{waiting}");
    assert!(waiting["message"].as_str().unwrap().starts_with("Lichess is limiting challenge responses. Try again in "), "{waiting}");
    assert!(waiting["retry_after_ms"].as_u64().is_some_and(|ms| ms <= limited["retry_after_ms"].as_u64().unwrap()), "{waiting}");
    assert_eq!(responses(&lichess), asked, "{:#?}", lichess.requests());

    lichess.push("/api/stream/event", json!({"type": "gameFinish", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "status": {"id": 31, "name": "resign"}, "winner": "white",
        "rated": false, "source": "friend", "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }}));
    frontend.read_until("the finish", |replies| has_type(replies, "GameFinished"));
    let replies = action(&mut frontend, json!({"type": "Abort", "request_id": 703, "expected_game_id": "g1"}));
    let failed = replies.iter().find(|reply| reply["type"] == "GameActionFailed").unwrap();
    assert_eq!(failed["message"], "The game ended. Waiting for the final position.", "{failed}");

    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reload", |replies| has_type(replies, "TokenVerified"));
    let action_wait = replies.iter().find(|reply| reply["type"] == "GameActionCooldown").expect("the action wait is replayed");
    assert!(action_wait["retry_after_ms"].as_u64().is_some_and(|ms| ms <= 30_000), "{action_wait}");
    assert_eq!(action_wait["wait_reason"], "unavailable", "{action_wait}");
    let response_wait = replies.iter().find(|reply| reply["type"] == "ChallengeActionCooldown").expect("the response wait is replayed");
    assert!(response_wait["retry_after_ms"].as_u64().is_some_and(|ms| (1..=60_000).contains(&ms)), "{response_wait}");
    drop((frontend, lichess));
}

/// The tablet's storage fails. A saved token that cannot be read is reported,
/// not taken for a sign-out. A token Lichess accepts is still not installed
/// when it cannot be saved, so the next start is not signed out by surprise. A settings change that cannot be saved answers with the settings
/// as they stand on disk, and a sign-out that cannot remove the token says so.
#[cfg(feature = "test-endpoint")]
fn a_tablet_that_cannot_save_says_so() {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"lip_good": {"userId": "me", "scopes": "board:play,challenge:read"}}));
    let url = lichess.url();
    // A directory where each file belongs makes every replace fail.
    let mut frontend = Frontend::start_with("cannot-save", |dir| {
        for file in ["token", "settings.json"] {
            std::fs::create_dir_all(dir.join(file).join("occupied")).unwrap();
        }
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    // An unreadable token is not taken for a sign-out.
    let replies = frontend.read_until("the failed check", |replies| has_type(replies, "AuthenticationCheckFailed"));
    let check = replies.iter().find(|reply| reply["type"] == "AuthenticationCheckFailed").unwrap();
    assert_eq!(check["message"], "Could not read your saved Lichess sign-in.", "{check}");
    assert!(!has_type(&replies, "AuthenticationRequired"), "{replies:#?}");
    frontend.send(json!({"type": "SaveToken", "token": "lip_good", "request_id": 710}));
    frontend.read_until("the verified token", |replies| {
        replies.iter().any(|reply| reply["type"] == "SignInReady" && reply["request_id"] == 710)
    });
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 710}));
    let replies = frontend.read_until("the unsaved sign-in", |replies| answered(replies, 710) && has_type(replies, "LoginFailed"));
    let failed = replies.iter().find(|reply| reply["type"] == "LoginFailed").unwrap();
    assert_eq!(failed["reason"], "Could not save the verified sign-in on this device.", "{failed}");
    assert!(!has_type(&replies, "TokenVerified"), "{replies:#?}");
    frontend.send(json!({"type": "RequestHome", "request_id": 711}));
    let settle = Instant::now() + Duration::from_millis(400);
    let replies = frontend.read_until("Home while signed out", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "HomeState"), "the account was not installed: {replies:#?}");
    assert!(!lichess.requests().iter().any(|request| request.starts_with("GET /api/account/playing")), "{:#?}", lichess.requests());

    frontend.send(json!({"type": "SaveSettings", "request_id": 712, "dark_mode": true, "auto_queen_promotion": false, "board_theme": "blue"}));
    let replies = frontend.read_until("the unsaved settings", |replies| answered(replies, 712));
    let failed = replies.iter().find(|reply| reply["request_id"] == 712).unwrap();
    assert_eq!(failed["type"], "SettingsSaveFailed", "{failed}");
    assert!(failed["message"].as_str().unwrap().starts_with("failed to save settings: "), "the prefix the screen strips: {failed}");
    // The settings are flattened into the reply.
    assert_eq!((&failed["dark_mode"], &failed["board_theme"]), (&json!(false), &json!("brown")), "the settings on disk, not the unsaved change: {failed}");

    // Signing out cannot remove the saved token either, and says so plainly.
    frontend.send(json!({"type": "LogOut"}));
    let replies = frontend.read_until("the failed sign-out", |replies| has_type(replies, "LogoutFailed"));
    let failed = replies.iter().find(|reply| reply["type"] == "LogoutFailed").unwrap();
    assert_eq!(failed["message"], "Could not remove the saved sign-in from this tablet.", "{failed}");
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    drop((frontend, lichess));
}

/// The emulator offers only a pasted token, and here Lichess cannot be
/// reached. The sign-in screen hears both at once; a QR request is refused
/// with what to do instead, and a pasted token fails plainly without being
/// saved.
#[cfg(feature = "test-endpoint")]
fn the_emulator_signs_in_with_a_token_while_lichess_is_unreachable() {
    // A port nothing listens on.
    let closed = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
    let mut frontend = Frontend::start_with("token-only", |_| vec![
        ("REMARKABLE_LICHESS_TEST_BASE_URL", format!("http://{closed}")),
        ("REMARKABLE_LICHESS_SIGN_IN", "token".to_owned()),
    ]);
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the sign-in screen", |replies| {
        has_type(replies, "AuthenticationRequired") && has_type(replies, "SignInOptions") && has_type(replies, "ConnectivityState")
    });
    let options = replies.iter().find(|reply| reply["type"] == "SignInOptions").unwrap();
    assert_eq!(options["qr_available"], false, "{options}");
    let connectivity = replies.iter().find(|reply| reply["type"] == "ConnectivityState").unwrap();
    assert_eq!(connectivity["online"], false, "{connectivity}");
    let expected = if connectivity["wifi_connected"] == false { "Wi-Fi is disconnected" } else { "Can't reach Lichess" };
    assert_eq!(connectivity["message"], expected, "{connectivity}");

    frontend.send(json!({"type": "StartLogin", "request_id": 720}));
    let replies = frontend.read_until("the refused QR", |replies| answered(replies, 720));
    let refused = replies.iter().find(|reply| reply["request_id"] == 720).unwrap();
    assert_eq!((&refused["type"], &refused["reason"]),
        (&json!("LoginFailed"), &json!("Use a personal access token to sign in with the emulator.")), "{refused}");
    assert!(!has_type(&replies, "LoginChallenge"), "{replies:#?}");

    frontend.send(json!({"type": "SaveToken", "token": "lip_good", "request_id": 721}));
    let replies = frontend.read_until("the unreachable sign-in", |replies| answered(replies, 721));
    let failed = replies.iter().find(|reply| reply["request_id"] == 721).unwrap();
    assert_eq!(failed["type"], "LoginFailed", "{failed}");
    assert_eq!(failed["reason"], "Could not verify your sign-in. Check your connection and try again.", "{failed}");
    assert!(!frontend.config_dir().join("token").exists(), "nothing is saved");
}

/// The token is revoked between moves: Lichess answers the move with a 401.
/// The tablet signs out once, the move is not reported as Lichess's refusal,
/// and the next move is refused on the tablet without being posted.
#[cfg(feature = "test-endpoint")]
fn a_move_with_a_revoked_token_signs_out() {
    let (lichess, mut frontend, board) = signed_in_board("revoked-move", &["e2e4", "e7e5"], human());
    lichess.route("POST /api/board/game/g1/move/g1f3", 401, json!({"error": "No such token"}));
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 730,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "TokenInvalid"));
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    assert_eq!(invalid["reason"], "Lichess rejected the current sign-in. Sign in again.", "{invalid}");
    assert!(!replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["reason"] == "No such token"), "{replies:#?}");
    frontend.send(json!({
        "type": "MakeMove", "from": "b1", "to": "c3", "request_id": 731,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let replies = frontend.read_until("the local refusal", |replies| answered(replies, 731));
    let refused = replies.iter().find(|reply| reply["request_id"] == 731).unwrap();
    assert_eq!(refused["type"], "MoveRejected", "{refused}");
    let settle = Instant::now() + Duration::from_millis(400);
    let later = frontend.read_until("the backend to settle", |_| Instant::now() >= settle);
    assert!(!has_type(&later, "TokenInvalid"), "signed out once: {later:#?}");
    let moves: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(moves, ["POST /api/board/game/g1/move/g1f3"], "nothing posted after the sign-out");
    drop((frontend, lichess));
}

/// Whichever request first meets a revoked token signs the tablet out, once,
/// with the same reason: a history page, a PGN export, a review, a board
/// action, the challenge list, a challenge response, Home's games or ratings,
/// or a seek. The request itself gets no reply carrying Lichess's 401 text.
#[cfg(feature = "test-endpoint")]
fn a_revoked_token_signs_out_from_any_request() {
    let cases = [
        ("revoked-history", "GET /api/games/user/me", json!({"type": "RequestGameHistory", "request_id": 740})),
        ("revoked-pgn", "GET /game/export/abcd1234", json!({"type": "RequestPgnExport", "game_id": "abcd1234", "request_id": 741})),
        ("revoked-review", "GET /game/export/abcd1234", json!({"type": "RequestGameMoves", "game_id": "abcd1234", "request_id": 742})),
        ("revoked-resign", "POST /api/board/game/g1/resign", json!({"type": "Resign", "request_id": 743, "expected_game_id": "g1"})),
        ("revoked-challenges", "GET /api/challenge", json!({"type": "RequestChallenges"})),
        ("revoked-decline", "POST /api/challenge/c9/decline", json!({"type": "DeclineChallenge", "id": "c9", "request_id": 745})),
        ("revoked-home", "GET /api/account/playing", json!({"type": "RequestHome", "request_id": 746})),
        ("revoked-ratings", "GET /api/account", json!({"type": "RequestHome", "request_id": 747})),
        ("revoked-seek", "POST /api/board/seek", json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 748})),
    ];
    for (name, route, request) in cases {
        let (lichess, mut frontend) = signed_in(name);
        if request["type"] == "Resign" {
            resume(&lichess, &mut frontend, &["e2e4"], human());
        }
        lichess.route(route, 401, json!({"error": "No such token"}));
        frontend.send(request);
        let replies = frontend.read_until("the sign-out", |replies| has_type(replies, "TokenInvalid"));
        let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
        assert_eq!(invalid["reason"], "Lichess rejected the current sign-in. Sign in again.", "{name}: {invalid}");
        let settle = Instant::now() + Duration::from_millis(300);
        let later = frontend.read_until("the sign-out to settle", |_| Instant::now() >= settle);
        let all: Vec<&Value> = replies.iter().chain(&later).collect();
        assert!(!all.iter().any(|reply| reply.to_string().contains("No such token")), "{name}: {all:#?}");
        assert_eq!(all.iter().filter(|reply| reply["type"] == "TokenInvalid").count(), 1, "{name}: signed out once: {all:#?}");
        drop((frontend, lichess));
    }
}

/// A game's own Blitz rematch offer, for a game this sign-in never saw paired
/// (played elsewhere, or before the app started): lila makes the rematch
/// under that game's source (Rematcher.rematch) and keeps a Blitz lobby or
/// pool game off the Board API, so the game is read before accepting. A
/// lobby game's rematch is refused on the tablet; a friend game's is taken.
#[cfg(feature = "test-endpoint")]
fn a_blitz_rematch_of_a_game_not_seen_paired_is_read_before_accepting() {
    const EVENTS: &str = "/api/stream/event";
    let (lichess, mut frontend) = signed_in("unseen-rematch");
    let offer = |id: &str, rematch_of: &str| json!({"type": "challenge", "challenge": {
        "id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "blitz",
        "timeControl": {"type": "clock", "limit": 180, "increment": 2, "show": "3+2"},
        "color": "random", "perf": {"icon": "#", "name": "Blitz"}, "rematchOf": rematch_of,
    }, "compat": {"bot": false, "board": true}});
    let export = |id: &str, source: &str| json!({
        "id": id, "rated": false, "variant": "standard", "speed": "blitz", "source": source,
        "status": "resign", "moves": "e4 e5", "players": {"white": {}, "black": {}},
    });
    lichess.route("GET /game/export/lobby001", 200, export("lobby001", "lobby"));
    lichess.route("GET /game/export/frnd0001", 200, export("frnd0001", "friend"));
    lichess.route("POST /api/challenge/next0001/accept", 200, json!({"ok": true}));
    lichess.route("POST /api/challenge/next0002/accept", 200, json!({"ok": true}));
    let accept = |frontend: &mut Frontend, id: &str, request_id: u64| {
        frontend.send(json!({"type": "AcceptChallenge", "id": id, "request_id": request_id}));
        let replies = frontend.read_until("the accept", |replies| answered(replies, request_id));
        replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap()
    };
    let listed = |frontend: &mut Frontend, id: &str| {
        frontend.read_until("the offer listed", |replies| replies.iter().any(|reply| {
            reply["type"] == "PendingChallenges" && reply.to_string().contains(id)
        }));
    };
    lichess.push(EVENTS, offer("next0001", "lobby001"));
    listed(&mut frontend, "next0001");
    let refused = accept(&mut frontend, "next0001", 940);
    assert_eq!(refused["type"], "ChallengeActionFailed", "{refused}");
    assert_eq!(refused["message"], "Lichess allows Rapid or slower for a rematch of a lobby game on the tablet.", "{refused}");
    assert!(lichess.requests().iter().any(|request| request.starts_with("GET /game/export/lobby001")), "{:#?}", lichess.requests());
    assert!(!lichess.requests().iter().any(|request| request == "POST /api/challenge/next0001/accept"), "{:#?}", lichess.requests());

    lichess.push(EVENTS, offer("next0002", "frnd0001"));
    listed(&mut frontend, "next0002");
    let taken = accept(&mut frontend, "next0002", 941);
    assert_ne!(taken["type"], "ChallengeActionFailed", "{taken}");
    assert!(lichess.requests().iter().any(|request| request == "POST /api/challenge/next0002/accept"), "{:#?}", lichess.requests());

    // The read keeps to the game export's wait: one limited is accepted
    // unread, and the next read waits with every other export.
    lichess.route("GET /game/export/limt0001", 429, json!({"error": "Too many requests. Try again later."}));
    lichess.route("POST /api/challenge/next0003/accept", 200, json!({"ok": true}));
    lichess.route("POST /api/challenge/next0004/accept", 200, json!({"ok": true}));
    lichess.push(EVENTS, offer("next0003", "limt0001"));
    listed(&mut frontend, "next0003");
    let taken = accept(&mut frontend, "next0003", 942);
    assert_ne!(taken["type"], "ChallengeActionFailed", "{taken}");
    lichess.push(EVENTS, offer("next0004", "limt0002"));
    listed(&mut frontend, "next0004");
    let taken = accept(&mut frontend, "next0004", 943);
    assert_ne!(taken["type"], "ChallengeActionFailed", "{taken}");
    assert!(!lichess.requests().iter().any(|request| request.starts_with("GET /game/export/limt0002")),
        "a read during the export wait: {:#?}", lichess.requests());
    frontend.send(json!({"type": "RequestPgnExport", "game_id": "abcd1234", "request_id": 944}));
    let replies = frontend.read_until("the export held", |replies| answered(replies, 944));
    let held = replies.iter().find(|reply| reply["request_id"] == 944).unwrap();
    assert!(held["retry_after_ms"].as_u64().is_some_and(|wait| wait > 50_000), "the limit holds every export: {held}");
}

/// A saved sign-in whose account is a BOT now: the screen is told why as a
/// TokenInvalid (no request to answer), nothing is read for the account, and
/// the saved token is left for a new sign-in to replace.
#[cfg(feature = "test-endpoint")]
fn a_saved_sign_in_of_a_bot_account_is_refused() {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "title": "BOT", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play,bot:play"}}));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let mut frontend = Frontend::start_with("saved-bot", |dir| {
        std::fs::write(dir.join("token"), "saved-token").unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the refused saved sign-in", |replies| has_type(replies, "TokenInvalid"));
    assert!(!has_type(&replies, "TokenVerified"), "{replies:#?}");
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    assert_eq!(invalid["reason"],
        "This is a Lichess BOT account, which cannot play on a board. Sign in with a regular account.", "{invalid}");
    assert!(!lichess.requests().iter().any(|request| request.starts_with("GET /api/stream/event")),
        "no account stream for a refused sign-in: {:#?}", lichess.requests());
    assert_eq!(std::fs::read_to_string(frontend.config_dir().join("token")).unwrap(), "saved-token");
}

/// An account with a playban is refused seeks with 403 and lila's reason
/// (CtrlFilters.NoPlayban), as is one with a game on (NoCurrentGame). Only a
/// 401 is about the credential: the refusal is shown in Lichess's words, the
/// sign-in stays, and nothing holds the next request. Nor does a seek still
/// open from another app (lila's boardApiConcurrency, a 429 that is no rate
/// limit): the next seek and a computer game are both posted.
#[cfg(feature = "test-endpoint")]
fn a_playban_refuses_the_seek_and_keeps_the_sign_in() {
    const SEEK: &str = "POST /api/board/seek";
    let (lichess, mut frontend) = signed_in("playban");
    let seek = |frontend: &mut Frontend, request_id: u32| {
        frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": true, "color": "random", "request_id": request_id}));
        let matches = |reply: &Value| reply["type"] == "SeekFailed" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the refused seek", |replies| replies.iter().any(matches));
        assert!(!has_type(&replies, "TokenInvalid") && !has_type(&replies, "AuthenticationRequired"), "{replies:#?}");
        replies.into_iter().find(|reply| matches(reply)).unwrap()
    };
    let banned = "Banned from playing for 12 minutes. Reason: Too many aborts, unplayed games, or rage quits.";
    lichess.route(SEEK, 403, json!({"error": banned}));
    let refused = seek(&mut frontend, 140);
    assert_eq!(refused["message"], banned, "{refused}");
    assert!(refused.get("wait_reason").is_none() && refused.get("retry_after_ms").is_none(), "{refused}");
    lichess.route(SEEK, 403, json!({"error": "You are already playing someone"}));
    let playing = seek(&mut frontend, 141);
    assert_eq!(playing["message"], "You are already playing someone", "not held by the ban before: {playing}");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count(), 2, "{:#?}", lichess.requests());
    // A seek still open from another app: lila's one-seek-per-account limit
    // answers 429 too, but holds neither the next seek nor a computer game.
    lichess.route(SEEK, 429, json!({"error": "Please only run 1 request(s) at a time"}));
    let open = seek(&mut frontend, 142);
    assert_eq!(open["message"], "This account already has a seek open, perhaps in another app. Try again once it ends.", "{open}");
    assert!(open.get("wait_reason").is_none() && open.get("retry_after_ms").is_none(), "{open}");
    assert!(open.get("held_routes").is_none(), "{open}");
    let again = seek(&mut frontend, 143);
    assert_eq!(again["message"], open["message"], "posted again, not held: {again}");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count(), 4, "{:#?}", lichess.requests());
    lichess.route("POST /api/challenge/ai", 201, json!({"id": "g2", "variant": {"key": "standard"}}));
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 144}));
    frontend.read_until("the computer game", |replies| {
        replies.iter().any(|reply| reply["type"] == "ComputerGameCreated" && reply["request_id"] == 144)
    });
    frontend.send(json!({"type": "RequestSettings"}));
    let replies = frontend.read_until("the account still signed in", |replies| has_type(replies, "SettingsState"));
    assert!(!has_type(&replies, "TokenInvalid"), "{replies:#?}");
}

/// Lichess turns away a seek while it is down for maintenance and names a
/// wait. A computer game asked for meanwhile is refused on the tablet, and a
/// reloaded screen still knows the wait. On another tablet a friend challenge
/// is rate-limited: Lichess limits challenges per user and other games per
/// address, so a computer game is still posted while the next challenge
/// waits out the minute on the tablet, a reloaded screen is told only
/// challenges wait, another account is not held and the account finds its
/// wait again on signing back in, and another account's challenge is posted.
/// A rate-limited seek holds computer games but not links, and a rate-limited
/// link holds challenges; a reloaded screen is told which routes each holds.
#[cfg(feature = "test-endpoint")]
fn game_creation_waits_out_maintenance_and_rate_limits() {
    const SEEK: &str = "POST /api/board/seek";
    const AI: &str = "POST /api/challenge/ai";
    const FRIEND: &str = "POST /api/challenge/friend";
    let reply_to = |frontend: &mut Frontend, kind: &str, request_id: u32| {
        let matches = |reply: &Value| reply["type"] == kind && reply["request_id"] == request_id;
        let replies = frontend.read_until(kind, |replies| replies.iter().any(matches));
        replies.into_iter().find(|reply| matches(reply)).unwrap()
    };
    let posted = |lichess: &mock_lichess::MockLichess, prefix: &str| {
        lichess.requests().iter().filter(|request| request.starts_with(prefix)).count()
    };

    let (lichess, mut frontend) = signed_in("creation-outage");
    lichess.route_with_headers(SEEK, 503, json!({"error": "Maintenance"}), &[("retry-after", "30")]);
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 120}));
    let failed = reply_to(&mut frontend, "SeekFailed", 120);
    assert_eq!(failed["message"], "Lichess game creation is temporarily unavailable. Try again in 30s.", "{failed}");
    assert_eq!(failed["wait_reason"], "unavailable", "{failed}");
    assert!(failed.get("held_routes").is_none(), "an outage holds every route: {failed}");
    assert!((25_000..=30_000).contains(&failed["retry_after_ms"].as_u64().unwrap()), "{failed}");

    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 121}));
    let refused = reply_to(&mut frontend, "MatchCreationFailed", 121);
    assert!(refused["message"].as_str().unwrap().starts_with("Lichess game creation is temporarily unavailable."), "{refused}");
    assert_eq!(refused["wait_reason"], "unavailable", "{refused}");
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded wait", |replies| {
        has_type(replies, "TokenVerified") && has_type(replies, "MatchCreationCooldown")
    });
    let wait = replies.iter().find(|reply| reply["type"] == "MatchCreationCooldown").unwrap();
    assert_eq!(wait["wait_reason"], "unavailable", "{wait}");
    assert!(wait["retry_after_ms"].as_u64().unwrap() <= 30_000, "{wait}");
    assert_eq!(posted(&lichess, AI), 0, "the wait is kept on the tablet: {:#?}", lichess.requests());
    drop(frontend);

    let (lichess, mut frontend) = signed_in("creation-limit");
    lichess.route(FRIEND, 429, json!({"error": "Too many requests"}));
    frontend.send(json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 10, "increment": 0,
        "rated": false, "color": "random", "request_id": 122,
    }));
    let limited = reply_to(&mut frontend, "ChallengeCreateFailed", 122);
    assert_eq!(limited["message"], "Lichess is limiting game creation. Try again in 60s.", "{limited}");
    assert!(limited["wait_reason"].is_null(), "a rate limit is not an outage: {limited}");
    assert!(limited.get("held_routes").is_none(), "the account's own limit: {limited}");
    assert!((55_000..=60_000).contains(&limited["retry_after_ms"].as_u64().unwrap()), "{limited}");

    lichess.route(AI, 201, json!({"id": "g2", "variant": {"key": "standard"}}));
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 123}));
    reply_to(&mut frontend, "ComputerGameCreated", 123);
    assert_eq!(posted(&lichess, AI), 1, "{:#?}", lichess.requests());
    let challenge = |frontend: &mut Frontend, request_id: u32| {
        frontend.send(json!({
            "type": "CreateChallenge", "username": "friend", "minutes": 10, "increment": 0,
            "rated": false, "color": "random", "request_id": request_id,
        }));
        reply_to(frontend, "ChallengeCreateFailed", request_id)
    };
    let waiting = challenge(&mut frontend, 124);
    assert!(waiting["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{waiting}");
    assert!(waiting["retry_after_ms"].as_u64().unwrap() <= limited["retry_after_ms"].as_u64().unwrap(), "{waiting}");
    assert_eq!(posted(&lichess, FRIEND), 1, "the challenge waits on the tablet: {:#?}", lichess.requests());
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded challenge wait", |replies| {
        has_type(replies, "TokenVerified") && has_type(replies, "MatchCreationCooldown")
    });
    let waits = replies.iter().filter(|reply| reply["type"] == "MatchCreationCooldown").collect::<Vec<_>>();
    assert_eq!(waits.len(), 1, "{replies:#?}");
    assert_eq!(waits[0]["challenges_only"], true, "{replies:#?}");
    assert!(waits[0]["wait_reason"].is_null(), "{replies:#?}");

    // The wait is the account's own: another account is not told of it, and
    // the account finds it again on signing back in.
    lichess.route("DELETE /api/token", 204, json!({}));
    lichess.route("POST /api/token/test", 200, json!({
        "lip_other": {"userId": "other", "scopes": "board:play"}, "lip_me": {"userId": "me", "scopes": "board:play"},
    }));
    let switch = |frontend: &mut Frontend, token: &str, account: &str, request_id: u32| {
        frontend.send(json!({"type": "LogOut"}));
        frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
        lichess.route("GET /api/account", 200, json!({"id": account, "username": account, "perfs": {}}));
        frontend.send(json!({"type": "SaveToken", "token": token, "request_id": request_id}));
        reply_to(frontend, "SignInReady", request_id);
        frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
        frontend.read_until("the sign-in", |replies| has_type(replies, "TokenVerified"));
        // Whatever the sign-in sent comes before the settings it is asked for next.
        frontend.send(json!({"type": "RequestSettings"}));
        let replies = frontend.read_until("the settings after the sign-in", |replies| has_type(replies, "SettingsState"));
        replies.into_iter().filter(|reply| reply["type"] == "MatchCreationCooldown").collect::<Vec<_>>()
    };
    assert_eq!(switch(&mut frontend, "lip_other", "other", 126), Vec::<Value>::new(), "not another account's wait");
    let found = switch(&mut frontend, "lip_me", "me", 127);
    assert_eq!(found.len(), 1, "{found:#?}");
    assert_eq!(found[0]["challenges_only"], true, "{found:#?}");
    let waiting = challenge(&mut frontend, 128);
    assert!(waiting["retry_after_ms"].as_u64().unwrap() <= limited["retry_after_ms"].as_u64().unwrap(), "{waiting}");
    assert_eq!(posted(&lichess, FRIEND), 1, "the account's wait holds again: {:#?}", lichess.requests());
    switch(&mut frontend, "lip_other", "other", 129);
    let limited = challenge(&mut frontend, 125);
    assert!((55_000..=60_000).contains(&limited["retry_after_ms"].as_u64().unwrap()), "a fresh wait: {limited}");
    assert_eq!(posted(&lichess, FRIEND), 2, "another account's challenge is posted: {:#?}", lichess.requests());
    // That account's wait leaves the first one's in place.
    let found = switch(&mut frontend, "lip_me", "me", 130);
    assert_eq!(found.len(), 1, "the first account still waits: {found:#?}");
    challenge(&mut frontend, 131);
    assert_eq!(posted(&lichess, FRIEND), 2, "{:#?}", lichess.requests());
    drop(frontend);

    // A sign-out while the creation is out waits for its answer, as what it
    // created is withdrawn with the token, and still keeps the limit Lichess
    // answers it with.
    let (lichess, mut frontend) = signed_in("creation-sign-out");
    lichess.route(AI, 429, json!({"error": "Too many requests"}));
    lichess.hold(AI);
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 132}));
    lichess.wait_for_request(AI);
    lichess.route("DELETE /api/token", 204, json!({}));
    frontend.send(json!({"type": "LogOut"}));
    let settle = Instant::now() + Duration::from_millis(400);
    let replies = frontend.read_until("the creation still out", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    lichess.release(AI);
    frontend.read_until("the sign-out mid-creation", |replies| has_type(replies, "SignedOut"));
    frontend.send(json!({"type": "SaveToken", "token": "saved-token", "request_id": 133}));
    reply_to(&mut frontend, "SignInReady", 133);
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 133}));
    frontend.read_until("the sign-in again", |replies| has_type(replies, "TokenVerified"));
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 134}));
    let waiting = reply_to(&mut frontend, "MatchCreationFailed", 134);
    assert!(waiting["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{waiting}");
    assert_eq!(posted(&lichess, AI), 1, "the wait is kept: {:#?}", lichess.requests());
    drop(frontend);

    // A seek's rate limit is setupPost's, which computer games share and
    // links do not; a link's is the address's challenge limit, which
    // challenges to a player share. A reloaded screen is told which wait
    // holds which routes.
    const OPEN: &str = "POST /api/challenge/open";
    let (lichess, mut frontend) = signed_in("creation-routes");
    let reloaded_waits = |frontend: &mut Frontend| {
        frontend.send_raw(NEW_COORDINATOR, "");
        let mut replies = frontend.read_until("the sign-in again", |replies| has_type(replies, "TokenVerified"));
        frontend.send(json!({"type": "RequestSettings"}));
        replies.extend(frontend.read_until("the settings after the reload", |replies| has_type(replies, "SettingsState")));
        let mut routes = replies.iter().filter(|reply| reply["type"] == "MatchCreationCooldown")
            .map(|reply| reply["held_routes"].as_str().unwrap_or("every route").to_owned()).collect::<Vec<_>>();
        routes.sort();
        routes
    };
    lichess.route(SEEK, 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random", "request_id": 135}));
    let limited = reply_to(&mut frontend, "SeekFailed", 135);
    assert!(limited["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{limited}");
    assert_eq!(limited["held_routes"], "seeks_and_computer", "{limited}");
    frontend.send(json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 136}));
    let waiting = reply_to(&mut frontend, "MatchCreationFailed", 136);
    assert!(waiting["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{waiting}");
    assert_eq!(waiting["held_routes"], "seeks_and_computer", "{waiting}");
    assert_eq!(posted(&lichess, AI), 0, "a computer game shares the seek's limit: {:#?}", lichess.requests());
    lichess.route(OPEN, 200, json!({
        "id": "open1", "url": "https://lichess.org/open1", "status": "created",
        "urlWhite": "https://lichess.org/open1?color=white", "urlBlack": "https://lichess.org/open1?color=black",
    }));
    frontend.send(json!({"type": "CreateOpenChallenge", "minutes": 5, "increment": 3, "rated": false, "request_id": 137}));
    reply_to(&mut frontend, "OpenChallengeCreated", 137);
    assert_eq!(reloaded_waits(&mut frontend), ["seeks_and_computer"]);

    lichess.route(OPEN, 429, json!({"error": "Too many requests"}));
    frontend.send(json!({"type": "CreateOpenChallenge", "minutes": 5, "increment": 3, "rated": false, "request_id": 138}));
    let limited = reply_to(&mut frontend, "MatchCreationFailed", 138);
    assert!(limited["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{limited}");
    assert_eq!(limited["held_routes"], "challenges_and_links", "{limited}");
    let waiting = challenge(&mut frontend, 139);
    assert!(waiting["message"].as_str().unwrap().starts_with("Lichess is limiting game creation."), "{waiting}");
    assert_eq!(waiting["held_routes"], "challenges_and_links", "not the account's own limit: {waiting}");
    assert_eq!(posted(&lichess, FRIEND), 0, "a challenge shares the link's limit: {:#?}", lichess.requests());
    assert_eq!(reloaded_waits(&mut frontend), ["challenges_and_links", "seeks_and_computer"]);
}

/// AppLoad reopens the app while a game is on: the backend keeps the sign-in
/// but drops the game stream and the board it fed. A move from the old screen
/// is refused rather than posted against a board nobody sees; the new screen
/// opens the game afresh, with the move the opponent made meanwhile, and play
/// goes on from there.
#[cfg(feature = "test-endpoint")]
fn a_reloaded_frontend_picks_the_game_up_again() {
    let (lichess, mut frontend, stale) = signed_in_board("reload", &["e2e4", "e7e5"], human());
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the sign-in again", |replies| has_type(replies, "TokenVerified"));
    assert!(!has_type(&replies, "AuthenticationRequired"), "the reload keeps the sign-in: {replies:#?}");
    let account_checks = lichess.requests().iter().filter(|request| *request == "GET /api/account").count();
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the old game stream was kept: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }

    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 170,
        "expected_game_id": "g1", "expected_position_id": stale.position_id,
    }));
    let replies = frontend.read_until("the stale move", |replies| {
        replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == 170)
    });
    let refused = replies.iter().find(|reply| reply["request_id"] == 170).unwrap();
    assert_eq!(refused["reason"], "No active game", "{refused}");

    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let board = resume(&lichess, &mut frontend, &moves, human());
    assert_eq!(board.sans, ["e4", "e5", "Nf3", "Nc6"], "the whole game, as Lichess has it");
    assert_eq!(board.last["turn"], "white", "{}", board.last);
    // Position ids never repeat across attachments, so the old screen's id
    // cannot pass for the new board's.
    assert_ne!(board.position_id, stale.position_id);
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 172,
        "expected_game_id": "g1", "expected_position_id": stale.position_id,
    }));
    let replies = frontend.read_until("the stale id on the new board", |replies| {
        replies.iter().any(|reply| reply["type"] == "MoveRejected" && reply["request_id"] == 172)
    });
    assert_eq!(replies.iter().find(|reply| reply["request_id"] == 172).unwrap()["reason"], "Board changed.");
    lichess.route("POST /api/board/game/g1/move/f1c4", 200, json!({"ok": true}));
    frontend.send(json!({
        "type": "MakeMove", "from": "f1", "to": "c4", "request_id": 171,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    frontend.read_until("the next move", |replies| has_type(replies, "MoveSubmitted"));
    let posted = lichess.requests().iter().filter(|request| request.contains("/move/")).cloned().collect::<Vec<_>>();
    assert_eq!(posted, ["POST /api/board/game/g1/move/f1c4"], "only the new screen's move is posted");
    let rechecks = lichess.requests().iter().filter(|request| *request == "GET /api/account").count();
    assert_eq!(rechecks, account_checks, "the reload asks Lichess nothing about the account");
}

/// The account stream reports the opponent's resignation, then the game
/// stream drops before it brings the final state. The board is told while it
/// reconnects that the game is over, offers no move meanwhile, and the
/// stream's return settles the result. The same holds when the finish was
/// heard before the board opened on a stale snapshot. A finish that leaves
/// the mode out takes the open board's.
#[cfg(feature = "test-endpoint")]
fn a_finish_heard_while_the_board_reconnects_is_carried_through() {
    let finish_event = json!({"type": "gameFinish", "game": {
        "id": "g1", "gameId": "g1", "fullId": "g1abcd", "color": "white", "status": {"id": 31, "name": "resign"}, "winner": "white",
        "rated": false, "source": "friend", "speed": "rapid", "variant": {"key": "standard", "name": "Standard"},
        "opponent": {"id": "opp", "username": "Opp", "rating": 1500},
    }});
    let (lichess, mut frontend, _board) = signed_in_board("finish-reconnect", &["e2e4", "e7e5"], human());
    lichess.push("/api/stream/event", finish_event.clone());
    frontend.read_until("the finish", |replies| has_type(replies, "GameFinished"));
    lichess.end_stream(GAME, 503, json!({}));
    lichess.route_with_headers(&format!("GET {GAME}"), 503, json!({}), &[("retry-after", "1")]);
    let waiting = |reply: &Value| reply["type"] == "GameStreamReconnecting" && reply["retry_after_ms"].is_u64();
    let replies = frontend.read_until("the outage wait", |replies| replies.iter().any(waiting));
    let notice = replies.iter().find(|reply| waiting(reply)).unwrap();
    assert_eq!(notice["game_id"], "g1", "{notice}");
    assert_eq!(notice["finish"], json!({"aborted": false, "rated": false}), "the board knows the game is over: {notice}");
    assert_eq!(notice["wait_reason"], "unavailable", "{notice}");
    // Meanwhile the board offers no move in the finished game.
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
    let replies = frontend.read_until("the waiting board", |replies| has_type(replies, "BoardState"));
    let waiting_board = replies.iter().find(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(waiting_board["awaiting_final_position"], true, "{waiting_board}");
    assert_eq!(waiting_board["legal_moves"].as_array().map(Vec::len), Some(0), "{waiting_board}");

    // Lichess is slow to answer the retry, slower than the five seconds
    // the board gives a finished game's last frame: those count from the
    // answer, so the frame is still read on this connection.
    lichess.hold_stream(GAME);
    lichess.stream(GAME);
    frontend.read_until("the retry", |replies| {
        replies.iter().any(|reply| reply["type"] == "GameStreamReconnecting" && reply["retry_after_ms"].is_null())
    });
    std::thread::sleep(Duration::from_secs(6));
    lichess.release(&format!("GET {GAME}"));
    let deadline = Instant::now() + Duration::from_secs(10);
    while !lichess.stream_open(GAME) {
        assert!(Instant::now() < deadline, "the retry was not answered: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let asked = count_opens(&lichess);
    let mut over = game_full(&["e2e4", "e7e5"], human());
    over["state"] = game_state(&["e2e4", "e7e5"], "resign", Some("white"));
    lichess.push(GAME, over);
    let replies = frontend.read_until("the settled result", |replies| {
        replies.iter().any(|reply| reply["type"] == "BoardState" && reply["outcome"].is_object())
    });
    let board = replies.iter().rfind(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(board["outcome"]["result"], "white", "{board}");
    assert_eq!(board["legal_moves"].as_array().map(Vec::len), Some(0), "{board}");
    let settle = Instant::now() + Duration::from_millis(400);
    let later = frontend.read_until("the board to settle", |_| Instant::now() >= settle);
    let finishes = replies.iter().chain(&later).filter(|reply| reply["type"] == "GameFinished").count();
    assert_eq!(finishes, 0, "the finish was already reported: {later:#?}");
    assert_eq!(count_opens(&lichess), asked, "the slow answer's stream was kept: {:#?}", lichess.requests());
    drop((frontend, lichess));

    // Here the finish is heard before the board opens, and the stream's
    // first snapshot still says the game is on: the outage that follows
    // still freezes the board.
    let (lichess, mut frontend) = signed_in("finish-before-board");
    lichess.push("/api/stream/event", finish_event.clone());
    frontend.read_until("the early finish", |replies| has_type(replies, "GameFinished"));
    // The board calls the game rated; the account stream's casual word wins.
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let mut rated = game_full(&["e2e4", "e7e5"], human());
    rated["rated"] = json!(true);
    lichess.push(GAME, rated);
    BoardModel::default().read(&mut frontend, "the stale board", 2);
    lichess.end_stream(GAME, 503, json!({}));
    lichess.route_with_headers(&format!("GET {GAME}"), 503, json!({}), &[("retry-after", "30")]);
    let replies = frontend.read_until("the outage wait", |replies| replies.iter().any(waiting));
    let notice = replies.iter().find(|reply| waiting(reply)).unwrap();
    assert_eq!(notice["finish"], json!({"aborted": false, "rated": false}), "{notice}");
    frontend.send(json!({"type": "RequestBoardSnapshot", "game_id": "g1"}));
    let replies = frontend.read_until("the frozen board", |replies| has_type(replies, "BoardState"));
    let frozen = replies.iter().find(|reply| reply["type"] == "BoardState").unwrap();
    assert_eq!(frozen["awaiting_final_position"], true, "{frozen}");
    assert_eq!(frozen["legal_moves"].as_array().map(Vec::len), Some(0), "{frozen}");
    assert_eq!(frozen["rated"], false, "{frozen}");
    drop((frontend, lichess));

    // A finish that leaves the mode out takes the open board's: rated, so
    // its rating change is named.
    let (lichess, mut frontend) = signed_in("finish-board-mode");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let mut rated = game_full(&["e2e4", "e7e5"], human());
    rated["rated"] = json!(true);
    lichess.push(GAME, rated);
    BoardModel::default().read(&mut frontend, "the rated board", 2);
    let mut unmoded = finish_event.clone();
    let game = unmoded["game"].as_object_mut().unwrap();
    game.remove("rated");
    game.insert("ratingDiff".into(), json!(5));
    lichess.push("/api/stream/event", unmoded);
    let replies = frontend.read_until("the finish and its change", |replies| {
        has_type(replies, "GameFinished") && has_type(replies, "RatingDiff")
    });
    let finished = replies.iter().find(|reply| reply["type"] == "GameFinished").unwrap();
    assert_eq!(finished["rated"], true, "{finished}");
    let change = replies.iter().find(|reply| reply["type"] == "RatingDiff").unwrap();
    assert_eq!(change["rating_diff"], 5, "{change}");
}

/// A History page whose names alone overflow one AppLoad record is refused
/// plainly instead of breaking the connection, which still answers the next
/// page. A game too long for one Review reply, or an export Review cannot
/// trust, points at its PGN instead.
#[cfg(feature = "test-endpoint")]
fn an_oversized_history_page_is_refused_plainly() {
    const HISTORY: &str = "GET /api/games/user/me";
    let (lichess, mut frontend) = signed_in("oversized-history");
    let ndjson = [("content-type", "application/x-ndjson")];
    let row = |id: String, opponent: &str| format!("{}\n", json!({
        "id": id, "rated": true, "variant": "standard", "speed": "rapid", "status": "resign",
        "createdAt": 1_700_000_000_000u64, "winner": "white",
        "players": {"white": {"user": {"id": "me", "name": "me"}, "rating": 1500},
                    "black": {"user": {"id": "opp", "name": opponent}, "rating": 1500}},
    }));
    let huge = "n".repeat(12 * 1024);
    lichess.route_raw(HISTORY, 200, (0..20).map(|index| row(format!("big{index:05}"), &huge)).collect(), &ndjson);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 316}));
    let replies = frontend.read_until("the oversized page", |replies| answered(replies, 316));
    let reply = replies.iter().find(|reply| reply["request_id"] == 316).unwrap();
    assert_eq!(reply["type"], "GameHistoryFailed", "{reply}");
    assert_eq!(reply["message"], "This History page is too large to load. Change filters and try again.", "{reply}");
    lichess.route_raw(HISTORY, 200, row("hist0001".into(), "Opp"), &ndjson);
    frontend.send(json!({"type": "RequestGameHistory", "request_id": 317}));
    let replies = frontend.read_until("the next page", |replies| answered(replies, 317));
    let page = replies.iter().find(|reply| reply["request_id"] == 317).unwrap();
    assert_eq!(page["type"], "GameHistory", "{page}");
    assert!(page.to_string().contains("hist0001"), "{page}");

    // A game whose every position cannot fit one reply opens no Review: the
    // screen is pointed at the PGN instead, with no retry offered.
    let shuffles = ["Nf3 Nf6 Ng1 Ng8"; 1500].join(" ");
    lichess.route("GET /game/export/hist0001", 200, json!({
        "id": "hist0001", "rated": false, "variant": "standard", "speed": "rapid", "status": "draw",
        "players": {"white": {"user": {"id": "me", "name": "Me"}}, "black": {"user": {"id": "opp", "name": "Opp"}}},
        "moves": shuffles,
    }));
    frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": 318}));
    let replies = frontend.read_until("the oversized game", |replies| answered(replies, 318));
    let failed = replies.iter().find(|reply| reply["request_id"] == 318).unwrap();
    assert_eq!(failed["type"], "GameMovesFailed", "{failed}");
    assert_eq!(failed["message"], "This game is too large for Review. Export its PGN instead.", "{failed}");
    assert_eq!(failed["review_supported"], false, "{failed}");
    assert!(failed.get("retry_after_ms").is_none(), "{failed}");

    // An export Review cannot trust is refused plainly, pointing at the PGN.
    for (request_id, broken, message) in [
        (319, json!({"variant": 42}), "Could not verify this game's variant. Try again or export its PGN."),
        (320, json!({"variant": "fromPosition", "initialFen": ""}),
            "Could not read this game's starting position. Try again or export its PGN."),
        (321, json!({"moves": null}), "Could not read this game's moves. Try again or export its PGN."),
    ] {
        let mut export = json!({
            "id": "hist0001", "rated": false, "variant": "standard", "speed": "rapid", "status": "resign", "winner": "white",
            "players": {"white": {"user": {"id": "me", "name": "Me"}}, "black": {"user": {"id": "opp", "name": "Opp"}}},
            "moves": "e4 e5",
        });
        for (key, value) in broken.as_object().unwrap() {
            if value.is_null() {
                export.as_object_mut().unwrap().remove(key);
            } else {
                export[key] = value.clone();
            }
        }
        lichess.route("GET /game/export/hist0001", 200, export);
        frontend.send(json!({"type": "RequestGameMoves", "game_id": "hist0001", "request_id": request_id}));
        let replies = frontend.read_until("the untrusted export", |replies| answered(replies, request_id));
        let failed = replies.iter().find(|reply| reply["request_id"] == request_id).unwrap();
        assert_eq!((&failed["type"], &failed["message"]), (&json!("GameMovesFailed"), &json!(message)), "{failed}");
        assert_eq!(failed["pgn_fallback"], true, "{failed}");
    }
}

/// Lichess rate-limits checking a pasted token. The screen is told to wait
/// at least Lichess's minute; pasting again during the wait is refused on the
/// tablet without sending the token, as is an older screen's paste that names
/// no request, which is told how long to wait. Nothing is saved. The same
/// holds when only the token check is limited, for Lichess's own wait.
#[cfg(feature = "test-endpoint")]
fn a_rate_limited_sign_in_is_waited_out_on_the_tablet() {
    const ACCOUNT: &str = "GET /api/account";
    const TOKEN_TEST: &str = "POST /api/token/test";
    let lichess = mock_lichess::MockLichess::start();
    lichess.route(ACCOUNT, 429, json!({"error": "Too many requests"}));
    lichess.route(TOKEN_TEST, 429, json!({"error": "Too many requests"}));
    let url = lichess.url();
    let mut frontend = Frontend::start_with("limited-sign-in", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    let refused = |frontend: &mut Frontend, request_id: u64| {
        frontend.send(json!({"type": "SaveToken", "token": "lip_good", "request_id": request_id}));
        let replies = frontend.read_until("the limited sign-in", |replies| answered(replies, request_id));
        let failed = replies.into_iter().find(|reply| reply["request_id"] == request_id).unwrap();
        assert_eq!((&failed["type"], &failed["reason"]), (&json!("LoginFailed"), &json!("Lichess limited sign-in requests.")), "{failed}");
        assert!(failed.get("account_only").is_none(), "an unknown account's wait holds every sign-in: {failed}");
        failed["retry_after_ms"].as_u64().unwrap_or_else(|| panic!("a wait is named: {failed}"))
    };
    let wait = refused(&mut frontend, 730);
    assert!(wait >= 59_000, "at least Lichess's minute: {wait}");
    let sent = || lichess.requests().iter()
        .filter(|request| request.starts_with(ACCOUNT) || request.starts_with(TOKEN_TEST)).count();
    let asked = sent();
    assert!(asked >= 1, "{:#?}", lichess.requests());
    assert!(refused(&mut frontend, 731) <= wait);

    frontend.send(json!({"type": "SaveToken", "token": "lip_good"}));
    let replies = frontend.read_until("the older screen's refusal", |replies| has_type(replies, "TokenInvalid"));
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    let reason = invalid["reason"].as_str().unwrap();
    let seconds = reason.strip_prefix("Lichess is limiting sign-in requests. Wait ")
        .and_then(|rest| rest.strip_suffix("s before trying again."))
        .and_then(|seconds| seconds.parse::<u64>().ok())
        .unwrap_or_else(|| panic!("{invalid}"));
    assert!((1..=60).contains(&seconds), "{invalid}");
    assert_eq!(sent(), asked, "the wait is kept on the tablet: {:#?}", lichess.requests());
    assert!(!frontend.config_dir().join("token").exists(), "nothing is saved");

    // A reloaded sign-in screen is told of the wait before it offers a paste.
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded sign-in wait", |replies| has_type(replies, "AuthenticationRequired"));
    let position = |kind: &str| replies.iter().position(|reply| reply["type"] == kind);
    let cooldown = &replies[position("SignInCooldown").unwrap_or_else(|| panic!("the wait is replayed: {replies:#?}"))];
    assert_eq!(cooldown["message"], "Lichess limited sign-in requests.", "{cooldown}");
    assert!(cooldown.get("account_only").is_none(), "{cooldown}");
    assert!(cooldown["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{cooldown}");
    assert!(position("SignInCooldown") < position("AuthenticationRequired"), "{replies:#?}");
    assert_eq!(sent(), asked, "{:#?}", lichess.requests());
    drop((frontend, lichess));

    // On another tablet the account answers but the token check is limited:
    // that wait is kept too, and told to a reloaded screen.
    let lichess = mock_lichess::MockLichess::start();
    lichess.route(ACCOUNT, 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route_with_headers(TOKEN_TEST, 429, json!({"error": "Too many requests"}), &[("retry-after", "90")]);
    let url = lichess.url();
    let mut frontend = Frontend::start_with("limited-token-check", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    let wait = refused(&mut frontend, 732);
    assert!((89_000..=90_000).contains(&wait), "Lichess's own wait: {wait}");
    assert!(refused(&mut frontend, 733) <= wait);
    let checks = lichess.requests().iter().filter(|request| request.starts_with(TOKEN_TEST)).count();
    assert_eq!(checks, 1, "the second paste is refused on the tablet: {:#?}", lichess.requests());
    frontend.send_raw(NEW_COORDINATOR, "");
    let replies = frontend.read_until("the reloaded token-check wait", |replies| has_type(replies, "SignInCooldown"));
    let cooldown = replies.iter().find(|reply| reply["type"] == "SignInCooldown").unwrap();
    assert!(cooldown["retry_after_ms"].as_u64().is_some_and(|left| left <= wait), "{cooldown}");
}

/// Signing in by pasting a token: a blank one is refused on the tablet, and
/// one without Board play, one Lichess no longer knows, or one for another
/// account is refused and not saved, and a good one with stray
/// whitespace is saved trimmed once the screen completes the sign-in. Settings saved then (with one
/// unknown piece set) and the token both survive restarting the backend.
#[cfg(feature = "test-endpoint")]
fn a_pasted_token_signs_in_and_settings_survive_a_restart() {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.route("GET /api/users/status", 200, json!([]));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let mut frontend = Frontend::start_with("pasted-token", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]);
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
    let token_file = frontend.config_dir().join("token");

    let refused = |frontend: &mut Frontend, token: &str, request_id: u32| {
        frontend.send(json!({"type": "SaveToken", "token": token, "request_id": request_id}));
        let replies = frontend.read_until("a refused token", |replies| {
            replies.iter().any(|reply| reply["type"] == "LoginFailed" && reply["request_id"] == request_id)
        });
        assert!(!has_type(&replies, "TokenVerified"), "{replies:#?}");
        replies.into_iter().find(|reply| reply["type"] == "LoginFailed").unwrap()
    };
    let blank = refused(&mut frontend, "  \n", 120);
    assert_eq!(blank["reason"], "Enter a personal access token.", "{blank}");
    assert!(!lichess.requests().iter().any(|request| request.starts_with("GET /api/account")),
        "a blank token is never sent: {:#?}", lichess.requests());

    lichess.route("POST /api/token/test", 200, json!({"lip_readonly": {"userId": "me", "scopes": "challenge:read"}}));
    let readonly = refused(&mut frontend, "lip_readonly", 121);
    assert_eq!(readonly["reason"], "Create a Lichess token with Board play (board:play) permission.", "{readonly}");
    assert!(!token_file.exists(), "a refused token is not saved");

    let rejected = "Lichess rejected this sign-in. Check the token and its permissions.";
    // The account read took the token, so a grant not found yet is a
    // replica behind (lila AccessTokenApi.test reads one), not a refusal.
    lichess.route("POST /api/token/test", 200, json!({"lip_revoked": null}));
    let revoked = refused(&mut frontend, "lip_revoked", 123);
    assert_eq!(revoked["reason"], "Could not verify your sign-in. Lichess has not confirmed this token yet. Try again in a moment.", "{revoked}");
    lichess.route("POST /api/token/test", 200, json!({"lip_other": {"userId": "someone", "scopes": "board:play"}}));
    let other = refused(&mut frontend, "lip_other", 124);
    assert_eq!(other["reason"], "Could not verify your sign-in. Lichess named another account for this token.", "{other}");
    lichess.route("GET /api/account", 401, json!({"error": "No such token"}));
    let unknown = refused(&mut frontend, "lip_unknown", 125);
    assert_eq!(unknown["reason"], rejected, "{unknown}");
    // The account read needs no scope, so a 403 is a block in front of
    // Lichess, not a verdict on the token.
    lichess.route("GET /api/account", 403, json!({"error": "Forbidden"}));
    let blocked = refused(&mut frontend, "lip_blocked", 126);
    assert_ne!(blocked["reason"], rejected, "{blocked}");
    // lila answers every Board API call from a bot account with 403
    // (NoBot), so a BOT account is refused here, not after the first move.
    lichess.route("POST /api/token/test", 200, json!({"lip_bot": {"userId": "me", "scopes": "board:play,bot:play"}}));
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "title": "BOT", "perfs": {}}));
    let bot = refused(&mut frontend, "lip_bot", 127);
    assert_eq!(bot["reason"],
        "This is a Lichess BOT account, which cannot play on a board. Sign in with a regular account.", "{bot}");
    assert!(!token_file.exists(), "a bot account's token is not saved");
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "title": "GM", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"lip_titled": {"userId": "me", "scopes": "board:play"}}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_titled", "request_id": 128}));
    frontend.read_until("a titled player's token", |replies| {
        replies.iter().any(|reply| reply["type"] == "SignInReady" && reply["request_id"] == 128)
    });
    frontend.send(json!({"type": "CancelLogin", "request_id": 128}));
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    // A screen from before request IDs is told plainly, with no request to match.
    lichess.route("POST /api/token/test", 200, json!({"lip_revoked": null}));
    frontend.send(json!({"type": "SaveToken", "token": "lip_revoked"}));
    let replies = frontend.read_until("the older screen's refusal", |replies| has_type(replies, "TokenInvalid"));
    let invalid = replies.iter().find(|reply| reply["type"] == "TokenInvalid").unwrap();
    assert_eq!(invalid["reason"], "Could not verify the token.", "{invalid}");
    assert!(!token_file.exists(), "no refused token is saved");

    lichess.route("POST /api/token/test", 200, json!({"lip_good": {"userId": "me", "scopes": "board:play,challenge:read"}}));
    frontend.send(json!({"type": "SaveToken", "token": " lip_good\n", "request_id": 122}));
    frontend.read_until("the verified token", |replies| {
        replies.iter().any(|reply| reply["type"] == "SignInReady" && reply["request_id"] == 122)
    });
    // The sign-in screen finishes its own animation before the account is installed.
    assert!(!token_file.exists(), "nothing is saved before the screen completes the sign-in");
    frontend.send(json!({"type": "CompleteSignIn", "request_id": 122}));
    let replies = frontend.read_until("the good token", |replies| has_type(replies, "TokenVerified"));
    let verified = replies.iter().find(|reply| reply["type"] == "TokenVerified").unwrap();
    assert_eq!(verified["username"], "Me", "{verified}");
    assert_eq!(std::fs::read_to_string(&token_file).unwrap().trim_end(), "lip_good", "saved without the stray spaces");

    frontend.send(json!({"type": "RequestSettings"}));
    let replies = frontend.read_until("the default settings", |replies| has_type(replies, "SettingsState"));
    // The settings are flattened into the reply; drop its tags to compare them.
    let settings = |mut reply: Value| {
        let fields = reply.as_object_mut().unwrap();
        fields.remove("type");
        fields.remove("request_id");
        reply
    };
    let defaults = settings(replies.into_iter().find(|reply| reply["type"] == "SettingsState").unwrap());
    assert_eq!(defaults["dark_mode"], false, "{defaults}");
    frontend.send(json!({
        "type": "SaveSettings", "request_id": 123, "dark_mode": true, "auto_queen_promotion": true,
        "confirm_moves": "always", "board_theme": "blue", "piece_set": "plaid", "show_coordinates": false,
    }));
    let replies = frontend.read_until("the saved settings", |replies| {
        replies.iter().any(|reply| reply["type"] == "SettingsState" && reply["request_id"] == 123)
    });
    let saved = settings(replies.into_iter().find(|reply| reply["request_id"] == 123).unwrap());
    for (key, value) in [
        // The old switch reads as its choice.
        ("dark_mode", json!(true)), ("auto_queen", json!("always")), ("confirm_moves", json!("always")),
        ("board_theme", json!("blue")), ("show_coordinates", json!(false)), ("piece_set", defaults["piece_set"].clone()),
    ] {
        assert_eq!(saved[key], value, "{key} in {saved}");
    }

    let saved_dir = frontend.config_dir().to_owned();
    let mut restarted = Frontend::start_with("pasted-token-restarted", |dir| {
        for file in ["token", "settings.json"] {
            std::fs::copy(saved_dir.join(file), dir.join(file)).unwrap();
        }
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    drop(frontend);
    restarted.send_raw(NEW_COORDINATOR, "");
    let replies = restarted.read_until("the saved sign-in after a restart", |replies| has_type(replies, "TokenVerified"));
    assert!(!has_type(&replies, "AuthenticationRequired"), "{replies:#?}");
    restarted.send(json!({"type": "RequestSettings"}));
    let replies = restarted.read_until("the settings after a restart", |replies| has_type(replies, "SettingsState"));
    let reloaded = settings(replies.into_iter().find(|reply| reply["type"] == "SettingsState").unwrap());
    assert_eq!(reloaded, saved, "settings survive a restart");
}

/// A first sign-in on a tablet with nothing chosen starts from the account's
/// Lichess preferences: the screen is told and they are saved. A tablet with
/// settings of its own keeps them, and the saved sign-in at the next start
/// reads the preferences (for takebacks) but seeds nothing, unless the first
/// sign-in's read never got an answer.
#[cfg(feature = "test-endpoint")]
fn a_first_sign_in_starts_from_the_accounts_lichess_preferences() {
    const PREFERENCES: &str = "GET /api/account/preferences";
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"lip_good": {"userId": "me", "scopes": "board:play,preference:read"}}));
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": []}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.route("GET /api/users/status", 200, json!([]));
    lichess.stream("/api/stream/event");
    let preferences = json!({"prefs": {
        "dark": true, "theme": "blue", "pieceSet": "merida", "autoQueen": 3, "premove": false, "captured": true,
        "highlight": true, "destination": false, "coords": 0, "submitMove": 16, "confirmResign": 1,
    }, "language": "en-GB"});
    lichess.route(PREFERENCES, 200, preferences.clone());
    let url = lichess.url();
    let preference_reads = || lichess.requests().iter().filter(|request| request.starts_with(PREFERENCES)).count();
    let sign_in = |frontend: &mut Frontend, request_id: u32| {
        frontend.send_raw(NEW_COORDINATOR, "");
        frontend.read_until("the sign-in screen", |replies| has_type(replies, "AuthenticationRequired"));
        frontend.send(json!({"type": "SaveToken", "token": "lip_good", "request_id": request_id}));
        frontend.read_until("the verified token", |replies| {
            replies.iter().any(|reply| reply["type"] == "SignInReady" && reply["request_id"] == request_id)
        });
        frontend.send(json!({"type": "CompleteSignIn", "request_id": request_id}));
        frontend.read_until("the signed-in account", |replies| has_type(replies, "TokenVerified"))
    };
    let unprompted_settings = |replies: &[Value]| {
        replies.iter().any(|reply| reply["type"] == "SettingsState" && reply["request_id"].is_null())
    };

    let mut frontend = Frontend::start_with("lichess-preferences", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]);
    let mut replies = sign_in(&mut frontend, 801);
    if !unprompted_settings(&replies) {
        replies = frontend.read_until("the account's preferences", unprompted_settings);
    }
    let mut seeded = replies.into_iter().find(|reply| reply["type"] == "SettingsState").unwrap();
    seeded.as_object_mut().unwrap().remove("type");
    // Marked, so a save the screen has on its way is not taken as answered.
    assert_eq!(seeded.as_object_mut().unwrap().remove("from_lichess"), Some(json!(true)), "{seeded}");
    for (key, value) in [
        ("auto_queen", json!("always")), ("confirm_moves", json!("always")), ("premoves_enabled", json!(false)),
        ("minimal_highlights", json!(true)), ("show_coordinates", json!(false)), ("show_captured_pieces", json!(true)),
        ("highlight_last_move", json!(true)), ("board_theme", json!("blue")), ("piece_set", json!("merida")),
        // A site theme says nothing about an e-ink screen, and the tablet's
        // own resign guard stays as it was.
        ("dark_mode", json!(false)), ("confirm_resign", json!(false)), ("live_clock_enabled", json!(true)),
    ] {
        assert_eq!(seeded[key], value, "{key} in {seeded}");
    }
    let settings_file = frontend.config_dir().join("settings.json");
    let saved: Value = serde_json::from_str(&std::fs::read_to_string(&settings_file).unwrap()).unwrap();
    assert_eq!(saved, seeded, "the screen is shown what is saved");
    assert!(!frontend.config_dir().join("settings-seed").exists(), "the seed is no longer owed");
    assert_eq!(preference_reads(), 1);

    // The saved sign-in at the next start leaves even a missing file alone.
    let saved_dir = frontend.config_dir().to_owned();
    let mut restarted = Frontend::start_with("lichess-preferences-restarted", |dir| {
        std::fs::copy(saved_dir.join("token"), dir.join("token")).unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]
    });
    drop(frontend);
    restarted.send_raw(NEW_COORDINATOR, "");
    restarted.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
    let settle = Instant::now() + Duration::from_millis(1500);
    let later = restarted.read_until("the backend to settle", |_| Instant::now() >= settle);
    assert!(!unprompted_settings(&later), "{later:#?}");
    // Each sign-in reads the preferences once, for the takeback rule.
    assert_eq!(preference_reads(), 2, "{:#?}", lichess.requests());
    assert!(!restarted.config_dir().join("settings.json").exists());
    drop(restarted);

    // Settings chosen on the tablet are kept.
    let chosen = r#"{"dark_mode":true,"show_coordinates":true,"piece_set":"chessnut"}"#;
    let mut chosen_tablet = Frontend::start_with("lichess-preferences-chosen", |dir| {
        std::fs::write(dir.join("settings.json"), chosen).unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]
    });
    let replies = sign_in(&mut chosen_tablet, 802);
    let settle = Instant::now() + Duration::from_millis(1500);
    let later = chosen_tablet.read_until("the backend to settle", |_| Instant::now() >= settle);
    assert!(!unprompted_settings(&replies) && !unprompted_settings(&later), "{replies:#?} {later:#?}");
    assert_eq!(std::fs::read_to_string(chosen_tablet.config_dir().join("settings.json")).unwrap(), chosen);
    assert_eq!(preference_reads(), 3, "{:#?}", lichess.requests());
    drop(chosen_tablet);

    // A first sign-in whose read Lichess never answers before the tablet
    // stops (the network down, the battery out) still owes its seed: the
    // saved sign-in at the next start makes it.
    lichess.route(PREFERENCES, 500, json!({"error": "Internal error"}));
    let mut unanswered = Frontend::start_with("lichess-preferences-unanswered", |_| vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]);
    sign_in(&mut unanswered, 803);
    let deadline = Instant::now() + Duration::from_secs(15);
    while preference_reads() < 4 {
        assert!(Instant::now() < deadline, "{:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!unanswered.config_dir().join("settings.json").exists());
    let unanswered_dir = unanswered.config_dir().to_owned();
    let mut resumed = Frontend::start_with("lichess-preferences-resumed", |dir| {
        for file in ["token", "settings-seed"] {
            std::fs::copy(unanswered_dir.join(file), dir.join(file)).unwrap();
        }
        lichess.route(PREFERENCES, 200, preferences.clone());
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url.clone())]
    });
    drop(unanswered);
    resumed.send_raw(NEW_COORDINATOR, "");
    let from_lichess = |reply: &Value| reply["type"] == "SettingsState" && reply["from_lichess"] == true;
    let mut replies = resumed.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
    if !replies.iter().any(from_lichess) {
        replies = resumed.read_until("the owed seed", |replies| replies.iter().any(from_lichess));
    }
    let resumed_seed = replies.into_iter().find(from_lichess).unwrap();
    assert_eq!(resumed_seed["piece_set"], "merida", "{resumed_seed}");
    assert!(resumed.config_dir().join("settings.json").exists());
    assert!(!resumed.config_dir().join("settings-seed").exists());
}

/// Challenges made from the tablet: one to a friend is declined, with the
/// friend's reason when Lichess names it, the next is accepted, and a third
/// loses its connection. One the player stops waiting for is withdrawn,
/// unless it is a correspondence challenge, which Lichess keeps for two
/// weeks to be answered in its own time; a bad name, a rated game from
/// a position and a broken position are refused before anything is posted.
/// An open challenge hands back its links, and an incoming challenge is
/// declined.
#[cfg(feature = "test-endpoint")]
fn challenges_to_a_friend_by_link_and_declined() {
    const FRIEND: &str = "POST /api/challenge/friend";
    let (lichess, mut frontend) = signed_in("friend-challenge");
    let challenge = |request_id: u32| json!({
        "type": "CreateChallenge", "username": "friend", "minutes": 10, "increment": 0,
        "rated": false, "color": "random", "request_id": request_id,
    });
    let resolved = |frontend: &mut Frontend, what: &str, request_id: u32| {
        let replies = frontend.read_until(what, |replies| {
            replies.iter().any(|reply| reply["type"] == "ChallengeResolved" && reply["request_id"] == request_id)
        });
        let created = replies.iter().find(|reply| reply["type"] == "ChallengeCreated").cloned();
        (created, replies.into_iter().find(|reply| reply["type"] == "ChallengeResolved").unwrap())
    };
    for (request_id, id, done, error) in [
        // Named as Lichess writes the name, not as it was typed.
        (110, "fc1", "declined", json!("Friend declined the challenge.")),
        (111, "fc2", "accepted", Value::Null),
        // Withdrawn on lichess.org, or replaced by a newer challenge to the friend.
        (118, "fc6", "canceled", json!("The challenge was canceled on Lichess.")),
    ] {
        lichess.stream(FRIEND);
        frontend.send(challenge(request_id));
        lichess.push(FRIEND, json!({"id": id, "url": format!("https://lichess.org/{id}"), "status": "created",
            "destUser": {"id": "friend", "name": "Friend", "rating": 1500}}));
        lichess.push(FRIEND, json!({"done": done}));
        let (created, ended) = resolved(&mut frontend, done, request_id);
        let created = created.expect("ChallengeCreated comes before the outcome");
        assert_eq!(created["game_id"], id, "{created}");
        assert_eq!(ended["game_id"], id, "{ended}");
        assert_eq!(ended["error"], error, "{ended}");
        assert!(ended.get("connection_lost").is_none(), "{ended}");
        lichess.close(FRIEND);
    }

    // The friend's reason comes on the account stream, before or after the
    // challenge's own stream ends.
    for (request_id, id, reason_first) in [(116, "fc4", true), (117, "fc5", false)] {
        lichess.stream(FRIEND);
        frontend.send(challenge(request_id));
        lichess.push(FRIEND, json!({"id": id, "url": format!("https://lichess.org/{id}"), "status": "created"}));
        frontend.read_until("the challenge to be sent", |replies| {
            replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == id)
        });
        let declined = json!({"type": "challengeDeclined", "challenge": {
            "id": id, "declineReason": "I'm not accepting challenges at the moment.", "declineReasonKey": "generic",
        }});
        if reason_first {
            // Separate connections: give the account event time to land first.
            lichess.push("/api/stream/event", declined);
            std::thread::sleep(Duration::from_millis(200));
            lichess.push(FRIEND, json!({"done": "declined"}));
        } else {
            lichess.push(FRIEND, json!({"done": "declined"}));
            std::thread::sleep(Duration::from_millis(200));
            lichess.push("/api/stream/event", declined);
        }
        let (_, ended) = resolved(&mut frontend, "the declined challenge", request_id);
        assert_eq!(ended["error"], "Declined: \u{201c}I'm not accepting challenges at the moment.\u{201d}", "{ended}");
        lichess.close(FRIEND);
    }

    lichess.stream(FRIEND);
    frontend.send(challenge(112));
    lichess.push(FRIEND, json!({"id": "fc3", "url": "https://lichess.org/fc3", "status": "created"}));
    frontend.read_until("the third challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "fc3")
    });
    lichess.close(FRIEND);
    let (_, lost) = resolved(&mut frontend, "the lost challenge", 112);
    assert_eq!(lost["connection_lost"], true, "{lost}");
    assert_eq!(lost["error"], "Lost the challenge connection. It is withdrawn once Lichess can be reached, unless the game started.", "{lost}");

    // Lichess keeps a correspondence challenge open without its stream.
    lichess.stream(FRIEND);
    let mut by_post = challenge(119);
    by_post["days"] = json!(3);
    by_post["minutes"] = json!(0);
    frontend.send(by_post);
    lichess.push(FRIEND, json!({"id": "fc7", "url": "https://lichess.org/fc7", "status": "created"}));
    frontend.read_until("the correspondence challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "fc7")
    });
    lichess.close(FRIEND);
    let (_, lost) = resolved(&mut frontend, "the lost correspondence challenge", 119);
    assert_eq!((&lost["connection_lost"], &lost["error"]), (&json!(true),
        &json!("Lost the connection. The challenge stays open on Lichess; Home lists it, where you can withdraw it.")), "{lost}");

    // lila keeps a real-time challenge whose wait stopped acceptable for
    // three hours: one the player stops waiting for is withdrawn.
    lichess.route("POST /api/challenge/fc8/cancel", 200, json!({"ok": true}));
    for (request_id, id, days) in [(1191, "fc8", None), (1192, "fc9", Some(3))] {
        lichess.stream(FRIEND);
        let mut asked = challenge(request_id);
        if let Some(days) = days {
            asked["days"] = json!(days);
            asked["minutes"] = json!(0);
        }
        frontend.send(asked);
        lichess.push(FRIEND, json!({"id": id, "url": format!("https://lichess.org/{id}"), "status": "created"}));
        frontend.read_until("the challenge to stop waiting for", |replies| {
            replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == id)
        });
        let hang_ups = || lichess.requests().iter().filter(|request| *request == &format!("CLOSED {FRIEND}")).count();
        let before = hang_ups();
        frontend.send(json!({"type": "CancelMatch", "request_id": request_id}));
        let deadline = Instant::now() + Duration::from_secs(5);
        while hang_ups() == before {
            assert!(Instant::now() < deadline, "the wait never hung up: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        std::thread::sleep(Duration::from_millis(400));
        let cancel = format!("POST /api/challenge/{id}/cancel");
        assert_eq!(lichess.requests().contains(&cancel), days.is_none(), "{:#?}", lichess.requests());
        lichess.end_stream(FRIEND, 404, json!({}));
    }
    let cancels: Vec<String> = lichess.requests().into_iter().filter(|request| request.ends_with("/cancel")).collect();
    assert_eq!(cancels, ["POST /api/challenge/fc8/cancel"], "a challenge Lichess settled is not withdrawn");

    // A withdrawal Lichess cannot take (out of reach) is tried again, as a
    // lost challenge's is, with the challenge listed on Home meanwhile.
    const CANCEL10: &str = "POST /api/challenge/fc10/cancel";
    lichess.route(CANCEL10, 500, json!({"error": "down"}));
    lichess.route("GET /api/challenge/fc10/show", 200, json!({"id": "fc10", "status": "offline"}));
    lichess.stream(FRIEND);
    frontend.send(challenge(1193));
    lichess.push(FRIEND, json!({"id": "fc10", "url": "https://lichess.org/fc10", "status": "created"}));
    frontend.read_until("the challenge to stop waiting for", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreated" && reply["game_id"] == "fc10")
    });
    frontend.send(json!({"type": "CancelMatch", "request_id": 1193}));
    let kept = |reply: &Value, listed: bool| reply["type"] == "PendingChallenges" && reply["cached"] == true
        && reply["outgoing"].as_array().is_some_and(|rows| rows.iter().any(|row| row["id"] == "fc10")) == listed;
    frontend.read_until("the challenge kept after a failed withdrawal", |replies| replies.iter().any(|reply| kept(reply, true)));
    lichess.route(CANCEL10, 200, json!({"ok": true}));
    frontend.read_until("the challenge withdrawn at last", |replies| replies.iter().any(|reply| kept(reply, false)));
    let cancels = lichess.requests().iter().filter(|request| request.as_str() == CANCEL10).count();
    assert!(cancels >= 2, "{:#?}", lichess.requests());
    let deadline = Instant::now() + Duration::from_secs(5);
    while frontend.config_dir().join("lost-challenges.json").exists() {
        assert!(Instant::now() < deadline, "no longer kept once withdrawn");
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.end_stream(FRIEND, 404, json!({}));

    let posted = lichess.requests().iter().filter(|request| request.starts_with("POST /api/challenge/")).count();
    frontend.send(json!({
        "type": "CreateChallenge", "username": "a/b", "minutes": 10, "increment": 0,
        "rated": false, "color": "random", "request_id": 113,
    }));
    let replies = frontend.read_until("the refused name", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeCreateFailed" && reply["request_id"] == 113)
    });
    let refused = replies.iter().find(|reply| reply["type"] == "ChallengeCreateFailed").unwrap();
    assert!(refused["message"].as_str().unwrap().contains("Lichess username"), "{refused}");
    // Lichess refuses a rated game from a position, and the board could not play a broken one.
    for (request_id, rated, fen, message) in [
        (114, true, "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1", "A game from a position cannot be rated."),
        (115, false, "8/8/8/8 w - - 0 1", "That starting position is not valid."),
    ] {
        frontend.send(json!({
            "type": "CreateChallenge", "username": "friend", "minutes": 10, "increment": 0,
            "rated": rated, "color": "random", "fen": fen, "request_id": request_id,
        }));
        let replies = frontend.read_until("the refused position", |replies| {
            replies.iter().any(|reply| reply["type"] == "ChallengeCreateFailed" && reply["request_id"] == request_id)
        });
        let refused = replies.iter().find(|reply| reply["request_id"] == request_id).unwrap();
        assert_eq!(refused["message"], message, "{refused}");
    }
    let after = lichess.requests().iter().filter(|request| request.starts_with("POST /api/challenge/")).count();
    assert_eq!(after, posted, "a bad name or position is never posted: {:#?}", lichess.requests());

    // lila's openCreate takes challenge:write alone: a pasted token with
    // board:play plays every other way, and is told why a link needs more.
    lichess.route("POST /api/challenge/open", 403, json!({"error": "Missing scope: challenge:write"}));
    frontend.send(json!({"type": "CreateOpenChallenge", "minutes": 5, "increment": 3, "rated": false, "request_id": 9113}));
    let replies = frontend.read_until("the link refused for its scope", |replies| {
        replies.iter().any(|reply| reply["request_id"] == 9113 && reply["message"].is_string())
    });
    let refused = replies.iter().find(|reply| reply["request_id"] == 9113 && reply["message"].is_string()).unwrap();
    assert_eq!(refused["message"], "Sharing a link needs a Lichess token with challenge:write permission.", "{refused}");
    lichess.route("POST /api/challenge/open", 200, json!({
        "id": "open1", "url": "https://lichess.org/open1", "status": "created",
        "urlWhite": "https://lichess.org/open1?color=white", "urlBlack": "https://lichess.org/open1?color=black",
    }));
    frontend.send(json!({"type": "CreateOpenChallenge", "minutes": 5, "increment": 3, "rated": false, "request_id": 114}));
    let replies = frontend.read_until("the open challenge", |replies| has_type(replies, "OpenChallengeCreated"));
    let open = replies.iter().find(|reply| reply["type"] == "OpenChallengeCreated").unwrap();
    assert_eq!(open["request_id"], 114, "{open}");
    assert_eq!(open["game_id"], "open1", "{open}");
    assert_eq!(open["url_white"], "https://lichess.org/open1?color=white", "{open}");
    assert_eq!(open["url_black"], "https://lichess.org/open1?color=black", "{open}");
    for side in ["join", "white", "black"] {
        assert!(open["qr_codes"][side].is_object(), "a QR code to scan for {side}: {open}");
    }

    // A link or computer game Lichess makes after the player left its
    // request is withdrawn: the link cancelled, the game aborted.
    let settle = |frontend: &mut Frontend, what: &str| {
        let until = Instant::now() + Duration::from_millis(400);
        frontend.read_until(what, |_| Instant::now() >= until)
    };
    lichess.route("POST /api/challenge/open1/cancel", 200, json!({"ok": true}));
    lichess.route("POST /api/challenge/ai", 201, json!({"id": "ai1", "variant": {"key": "standard"}}));
    lichess.route("POST /api/board/game/ai1/abort", 200, json!({"ok": true}));
    for (kind, create, created, withdraw) in [
        ("link", json!({"type": "CreateOpenChallenge", "minutes": 5, "increment": 3, "rated": false, "request_id": 9118}),
            "POST /api/challenge/open", "POST /api/challenge/open1/cancel"),
        ("computer game", json!({"type": "ChallengeAi", "level": 4, "minutes": 10, "increment": 0, "color": "white", "request_id": 9119}),
            "POST /api/challenge/ai", "POST /api/board/game/ai1/abort"),
    ] {
        let request_id = create["request_id"].clone();
        let posts = || lichess.requests().iter().filter(|request| *request == created).count();
        let before = posts();
        lichess.hold(created);
        frontend.send(create);
        let deadline = Instant::now() + Duration::from_secs(5);
        while posts() == before {
            assert!(Instant::now() < deadline, "the {kind} was never posted: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        frontend.send(json!({"type": "CancelMatch", "request_id": request_id}));
        settle(&mut frontend, "the cancel");
        lichess.release(created);
        let deadline = Instant::now() + Duration::from_secs(5);
        while !lichess.requests().iter().any(|request| request == withdraw) {
            assert!(Instant::now() < deadline, "the {kind} made after the cancel was left: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        let replies = settle(&mut frontend, "the withdrawal");
        assert!(!replies.iter().any(|reply| reply["request_id"] == request_id), "nothing reports the {kind}: {replies:#?}");
    }

    let incoming = json!({
        "id": "in1", "url": "https://lichess.org/in1", "status": "created",
        "challenger": {"id": "opp", "name": "Opp", "rating": 1500}, "destUser": {"id": "me", "name": "Me", "rating": 1500},
        "variant": {"key": "standard", "name": "Standard"}, "rated": false, "speed": "rapid",
        "timeControl": {"type": "clock", "limit": 600, "increment": 0, "show": "10+0"},
        "color": "random", "finalColor": "white", "perf": {"name": "Rapid"}, "direction": "in",
    });
    lichess.route("GET /api/challenge", 200, json!({"in": [incoming.clone()], "out": []}));
    lichess.push("/api/stream/event", json!({"type": "challenge", "challenge": incoming}));
    frontend.read_until("the incoming challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "PendingChallenges" && reply["challenges"][0]["id"] == "in1")
    });
    lichess.route("POST /api/challenge/in1/decline", 200, json!({"ok": true}));
    frontend.send(json!({"type": "DeclineChallenge", "id": "in1", "request_id": 115}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    let replies = frontend.read_until("the declined challenge", |replies| {
        replies.iter().any(|reply| reply["type"] == "ChallengeDeclined" && reply["request_id"] == 115)
    });
    let declined = replies.iter().find(|reply| reply["type"] == "ChallengeDeclined").unwrap();
    assert_eq!(declined["challenge_id"], "in1", "{declined}");
    let declines = lichess.requests().iter().filter(|request| request.ends_with("/decline")).count();
    assert_eq!(declines, 1, "declined once: {:#?}", lichess.requests());
}

/// lila limits real-time seeks with computer games (setupPost) but posts a
/// correspondence seek with no limit (Setup.boardApiHook): a real-time
/// seek's wait leaves it free. A limit Lichess puts on one anyway is no
/// group's, so it holds every route.
#[cfg(feature = "test-endpoint")]
fn a_correspondence_seek_is_outside_the_real_time_seek_limit() {
    const SEEK: &str = "POST /api/board/seek";
    let reply_to = |frontend: &mut Frontend, kinds: &[&str], request_id: u32| {
        let matches = |reply: &Value| kinds.iter().any(|kind| reply["type"] == *kind) && reply["request_id"] == request_id;
        let replies = frontend.read_until("the reply", |replies| replies.iter().any(matches));
        replies.into_iter().find(|reply| matches(reply)).unwrap()
    };
    let seeks = |lichess: &mock_lichess::MockLichess| lichess.requests().iter().filter(|request| request.starts_with(SEEK)).count();
    let (lichess, mut frontend) = signed_in("correspondence-limit");
    lichess.route(SEEK, 429, json!({"error": "Too many requests"}));
    let real_time = json!({"type": "CreateSeek", "minutes": 10, "increment": 0, "rated": false, "color": "random"});
    let correspondence = json!({"type": "CreateSeek", "days": 3, "rated": false, "color": "random"});
    let with_id = |request: &Value, request_id: u32| { let mut request = request.clone(); request["request_id"] = json!(request_id); request };
    frontend.send(with_id(&real_time, 900));
    let limited = reply_to(&mut frontend, &["SeekFailed"], 900);
    assert_eq!(limited["held_routes"], "seeks_and_computer", "{limited}");

    lichess.route(SEEK, 200, json!({"id": "cs9"}));
    frontend.send(with_id(&correspondence, 901));
    let posted = reply_to(&mut frontend, &["SeekFailed", "CorrespondenceSeekPosted"], 901);
    assert_eq!(posted["type"], "CorrespondenceSeekPosted", "{posted}");
    assert_eq!(seeks(&lichess), 2);
    frontend.send(with_id(&real_time, 902));
    let held = reply_to(&mut frontend, &["SeekFailed"], 902);
    assert_eq!(held["held_routes"], "seeks_and_computer", "the real-time limit still holds: {held}");
    assert_eq!(seeks(&lichess), 2, "held on the tablet");
    drop((frontend, lichess));

    let (lichess, mut frontend) = signed_in("correspondence-limited");
    lichess.route(SEEK, 429, json!({"error": "Too many requests"}));
    frontend.send(with_id(&correspondence, 903));
    let limited = reply_to(&mut frontend, &["SeekFailed"], 903);
    assert!(limited["held_routes"].is_null(), "no group's limit: {limited}");
    frontend.send(json!({"type": "CreateOpenChallenge", "minutes": 10, "increment": 0, "rated": false, "request_id": 904}));
    let held = reply_to(&mut frontend, &["MatchCreationFailed", "OpenChallengeCreated"], 904);
    assert_eq!(held["type"], "MatchCreationFailed", "every route waits: {held}");
    assert_eq!(lichess.requests().iter().filter(|request| request.starts_with("POST /api/challenge/open")).count(), 0);
    drop((frontend, lichess));
}

/// The opponent's move comes in a board frame the backend cannot read, and
/// Lichess then sends only keepalives while it waits for ours. The board
/// opens the stream again rather than wait for a frame that will not come,
/// and the snapshot shows the move.
#[cfg(feature = "test-endpoint")]
fn a_move_in_a_frame_not_read_is_fetched_again() {
    let (lichess, mut frontend, mut board) = signed_in_board("unread-move", &["e2e4"], human());
    let streams = || lichess.requests().iter().filter(|request| request.starts_with("GET /api/board/game/stream/g1")).count();
    lichess.push(GAME, json!({
        "type": "gameState", "moves": "e2e4 e7e5", "wtime": "soon", "btime": 1, "winc": 0, "binc": 0, "status": "started",
    }));
    let deadline = Instant::now() + Duration::from_secs(6);
    while streams() < 2 {
        assert!(Instant::now() < deadline, "the stream is opened again: {:#?}", lichess.requests());
        lichess.push(GAME, json!(null));
        std::thread::sleep(Duration::from_millis(200));
    }
    lichess.push(GAME, game_full(&["e2e4", "e7e5"], human()));
    board.read(&mut frontend, "the move after the snapshot", 2);
    assert_eq!(board.sans, ["e4", "e5"]);
    assert_eq!(board.last["turn"], "white", "{}", board.last);
    drop((frontend, lichess));
}

/// A move and a draw offer are on their way when the player leaves the
/// board. Both still reach Lichess, as a chat preset does: cutting the
/// request off would not unsend it, only lose word of whether it went.
#[cfg(feature = "test-endpoint")]
fn leaving_the_board_still_sends_what_was_asked_on_it() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, board) = signed_in_board("leave-sent", &moves, human());
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    const DRAW: &str = "POST /api/board/game/g1/draw/true";
    for route in [MOVE, DRAW] {
        lichess.route(route, 200, json!({"ok": true}));
        lichess.hold(route);
    }
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 301,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "offer", "request_id": 302,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    lichess.wait_for_request(DRAW);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the stream is closed: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    for route in [MOVE, DRAW] {
        lichess.release(route);
    }
    let until = Instant::now() + Duration::from_millis(400);
    let replies = frontend.read_until("the answers after leaving", |_| Instant::now() >= until);
    let answered = |reply: &&Value| reply["type"] != "MovePreview" && matches!(reply["request_id"].as_u64(), Some(301 | 302));
    assert!(!replies.iter().any(|reply| answered(&reply)), "nothing for a board left: {replies:#?}");
    let given_up: Vec<String> = lichess.requests().into_iter().filter(|request| request.starts_with("CLOSED POST")).collect();
    assert!(given_up.is_empty(), "requests cut off: {given_up:#?}");
    frontend.assert_alive("after leaving with requests out");
}

/// A move is still on its way when the player leaves the board and comes
/// back. The board opened again shows the game before it, but the next move
/// or takeback, which names no ply, waits for it to be answered, and then
/// for Lichess to show the board, rather than land beside it unseen.
#[cfg(feature = "test-endpoint")]
fn a_move_sent_from_a_left_board_holds_the_next_there() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, board) = signed_in_board("left-move", &moves, human());
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.route("POST /api/board/game/g1/move/d2d4", 200, json!({"ok": true}));
    lichess.hold(MOVE);
    let make_move = |frontend: &mut Frontend, request_id: u64, position_id: u64| {
        frontend.send(json!({
            "type": "MakeMove", "from": "d2", "to": "d4", "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": position_id,
        }));
        // MoveSubmitted names the move, not the request.
        let settled = |reply: &Value| reply["type"] == "MoveSubmitted"
            || reply["type"] == "MoveRejected" && reply["request_id"] == request_id;
        let replies = frontend.read_until(&format!("the answer to move {request_id}"), |replies| replies.iter().any(settled));
        replies.into_iter().find(settled).unwrap()
    };
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 321,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the stream is closed: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let back = resume(&lichess, &mut frontend, &moves, human());
    let held = make_move(&mut frontend, 322, back.position_id);
    assert_eq!((&held["type"], &held["reason"], &held["held"]), (&json!("MoveRejected"), &json!("Wait for your move to be sent."), &json!(true)), "{held}");
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 323,
        "expected_game_id": "g1", "expected_position_id": back.position_id,
    }));
    let replies = frontend.read_until("the takeback behind the move", |replies| answered(replies, 323));
    let refusal = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 323)).unwrap();
    assert_eq!((&refusal["type"], &refusal["message"]), (&json!("GameActionFailed"), &json!("Wait for your move to be sent.")), "{refusal}");
    // Answered, but not yet shown by the stream: still held.
    lichess.release(MOVE);
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let reply = make_move(&mut frontend, 324, back.position_id);
        if reply["reason"] == "Wait for the board to show whether your move was played." {
            break;
        }
        assert_eq!(reply["reason"], "Wait for your move to be sent.", "{reply}");
        assert!(Instant::now() < deadline, "the answer reaches the board: {reply}");
        std::thread::sleep(Duration::from_millis(50));
    }
    let mut now = back;
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "started", None));
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3", "b8c6"], "started", None));
    now.read(&mut frontend, "the move and the reply", 4);
    let sent = make_move(&mut frontend, 325, now.position_id);
    assert_eq!(sent["type"], "MoveSubmitted", "{sent}");
    let posted: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(posted, [MOVE, "POST /api/board/game/g1/move/d2d4"], "{posted:#?}");
    frontend.assert_alive("after the held moves");
}

/// The same for a takeback offer on its way when the board is left: moves
/// on the board opened again wait for it to be answered, then for the
/// takeback to show.
#[cfg(feature = "test-endpoint")]
fn a_takeback_sent_from_a_left_board_holds_moves_there() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, board) = signed_in_board("left-takeback", &moves, human());
    const TAKEBACK: &str = "POST /api/board/game/g1/takeback/true";
    lichess.route(TAKEBACK, 200, json!({"ok": true}));
    lichess.hold(TAKEBACK);
    let refusal = |frontend: &mut Frontend, request_id: u64, position_id: u64| {
        frontend.send(json!({
            "type": "MakeMove", "from": "d2", "to": "d4", "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": position_id,
        }));
        let settled = |reply: &Value| reply["type"] == "MoveSubmitted"
            || reply["type"] == "MoveRejected" && reply["request_id"] == request_id;
        let replies = frontend.read_until(&format!("the answer to move {request_id}"), |replies| replies.iter().any(settled));
        let reply = replies.into_iter().find(settled).unwrap();
        assert_eq!(reply["type"], "MoveRejected", "{reply}");
        reply["reason"].as_str().unwrap().to_owned()
    };
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 331,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(TAKEBACK);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(&lichess) {
        assert!(Instant::now() < deadline, "the stream is closed: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
    let back = resume(&lichess, &mut frontend, &moves, human());
    assert_eq!(refusal(&mut frontend, 332, back.position_id), "Wait for the takeback to be sent.");
    lichess.release(TAKEBACK);
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let reason = refusal(&mut frontend, 333, back.position_id);
        if reason == "Wait for the takeback to reach the board." {
            break;
        }
        assert_eq!(reason, "Wait for the takeback to be sent.");
        assert!(Instant::now() < deadline, "the answer reaches the board: {reason}");
        std::thread::sleep(Duration::from_millis(50));
    }
    assert!(!lichess.requests().iter().any(|request| request.contains("/move/")), "{:#?}", lichess.requests());
    frontend.assert_alive("after the held takeback");
}

/// A long session on the tablet: a game opened, a move played, Home read
/// and the board left, over and over. The backend's resident memory after
/// the first cycles stays where it was at the end: nothing grows per game
/// visited. Run with ROUTER_SOAK=<cycles>; not part of the suite.
/// ROUTER_SOAK_SLEEP=1 puts the tablet to sleep (simulated) once a cycle,
/// so the connection pools are rebuilt at each wake: none may be left open.
#[cfg(feature = "test-endpoint")]
fn a_long_session_keeps_its_memory_flat(cycles: usize) {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend) = signed_in("soak");
    lichess.route("POST /api/board/game/g1/move/g1f3", 200, json!({"ok": true}));
    let rss_kib = |frontend: &Frontend| {
        let status = std::fs::read_to_string(format!("/proc/{}/status", frontend.child.id())).unwrap();
        status.lines().find_map(|line| line.strip_prefix("VmRSS:"))
            .and_then(|kib| kib.trim().trim_end_matches("kB").trim().parse::<u64>().ok()).unwrap()
    };
    let warm = cycles.min(50);
    let mut settled_rss = 0;
    let mut settled_fds = 0;
    let open_fds = |frontend: &Frontend| {
        std::fs::read_dir(format!("/proc/{}/fd", frontend.child.id())).map_or(0, |entries| entries.count())
    };
    let sleeps = std::env::var("ROUTER_SOAK_SLEEP").is_ok_and(|value| value == "1");
    let started = Instant::now();
    for cycle in 0..cycles {
        let mut board = resume(&lichess, &mut frontend, &moves, human());
        frontend.send(json!({
            "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 1000 + cycle,
            "expected_game_id": "g1", "expected_position_id": board.position_id,
        }));
        lichess.wait_for_request("POST /api/board/game/g1/move/g1f3");
        lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "started", None));
        board.read(&mut frontend, "the move", 3);
        if sleeps {
            frontend.send(json!({"type": "SimulateSleep", "milliseconds": 3_000}));
        }
        frontend.send(json!({"type": "RequestHome", "request_id": 900_000 + cycle}));
        frontend.read_until("Home", |replies| answered(replies, 900_000 + cycle as u64));
        // A board frame read only after the sleep reopens the stream, so the
        // board may be left with its stream closed and a retry pending.
        let opens = || lichess.requests().iter().filter(|request| **request == format!("GET {GAME}")).count();
        let (down_at_leave, opens_at_leave) = (board_stream_closed(&lichess), opens());
        frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
        let deadline = Instant::now() + Duration::from_secs(5);
        while !board_stream_closed(&lichess) {
            assert!(Instant::now() < deadline, "the stream is closed (cycle {cycle}): {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(5));
        }
        if down_at_leave {
            // Past the first retry's wait: leaving cancelled it.
            std::thread::sleep(Duration::from_millis(1_500));
            assert!(board_stream_closed(&lichess) && opens() <= opens_at_leave + 1,
                "the retry ran after the leave (cycle {cycle}): {:#?}", lichess.requests());
        }
        if cycle + 1 == warm {
            settled_rss = rss_kib(&frontend);
            settled_fds = open_fds(&frontend);
        }
        if (cycle + 1) % 1000 == 0 {
            println!("soak: RSS {} KiB, {} open files after {} cycles", rss_kib(&frontend), open_fds(&frontend), cycle + 1);
        }
    }
    let (final_rss, final_fds) = (rss_kib(&frontend), open_fds(&frontend));
    println!("soak: {cycles} cycles in {:?}; RSS {settled_rss} KiB after {warm}, {final_rss} KiB at the end; \
        {settled_fds} then {final_fds} open files", started.elapsed());
    frontend.assert_alive("after the soak");
    assert!(final_rss < settled_rss + 4 * 1024, "memory grew from {settled_rss} KiB to {final_rss} KiB");
    // Each stream wait opens a timer (wake_timer): none may be left open.
    assert!(final_fds <= settled_fds + 8, "open files grew from {settled_fds} to {final_fds}");
}

/// Whether the board stream opened last is closed: an earlier board's close
/// does not count.
#[cfg(feature = "test-endpoint")]
fn board_stream_closed(lichess: &mock_lichess::MockLichess) -> bool {
    let requests = lichess.requests();
    let opened = requests.iter().rposition(|request| *request == format!("GET {GAME}"));
    requests.iter().rposition(|request| *request == format!("CLOSED GET {GAME}")) > opened
}

#[cfg(feature = "test-endpoint")]
fn wait_for_the_board_stream_closed(lichess: &mock_lichess::MockLichess) {
    let deadline = Instant::now() + Duration::from_secs(5);
    while !board_stream_closed(lichess) {
        assert!(Instant::now() < deadline, "the stream is closed: {:#?}", lichess.requests());
        std::thread::sleep(Duration::from_millis(20));
    }
}

#[cfg(feature = "test-endpoint")]
fn last_board_where(frontend: &mut Frontend, what: &str, test: &dyn Fn(&Value) -> bool) -> Value {
    let replies = frontend.read_until(what, |replies| replies.iter().any(|reply| reply["type"] == "BoardState" && test(reply)));
    replies.into_iter().filter(|reply| reply["type"] == "BoardState" && test(reply)).last().unwrap()
}

/// A draw decline sent from a board since left, answered once the board is
/// open again from a snapshot taken before it landed. Lichess streams no
/// decline, so the reopened board learns it from the answer: the offer goes,
/// and an Accept is refused rather than posted as an offer of our own.
#[cfg(feature = "test-endpoint")]
fn a_draw_declined_from_a_left_board_is_kept_where_it_is_reopened() {
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let (lichess, mut frontend, _board) = signed_in_board("left-decline", &moves, human());
    let mut offered = game_state(&moves, "started", None);
    offered["bdraw"] = json!(true);
    lichess.push(GAME, offered);
    let shown = last_board_where(&mut frontend, "the opponent's offer", &|reply| reply["draw_offered_by_opponent"] == true);
    const DECLINE: &str = "POST /api/board/game/g1/draw/false";
    const YES: &str = "POST /api/board/game/g1/draw/true";
    lichess.route(DECLINE, 200, json!({"ok": true}));
    lichess.route(YES, 200, json!({"ok": true}));
    lichess.hold(DECLINE);
    frontend.send(json!({
        "type": "DrawAction", "accept": false, "offer_intent": "decline", "request_id": 901,
        "expected_game_id": "g1", "expected_position_id": shown["position_id"],
    }));
    lichess.wait_for_request(DECLINE);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let mut full = game_full(&moves, human());
    full["state"]["bdraw"] = json!(true);
    lichess.push(GAME, full);
    let back = last_board_where(&mut frontend, "the reopened board", &|reply| reply["draw_offered_by_opponent"] == true);
    lichess.release(DECLINE);
    let until = Instant::now() + Duration::from_millis(800);
    let replies = frontend.read_until("the decline's answer", |_| Instant::now() >= until);
    let latest = replies.iter().rfind(|reply| reply["type"] == "BoardState").cloned().unwrap_or(back.clone());
    assert_eq!(latest["draw_offered_by_opponent"], false, "{latest}");
    frontend.send(json!({
        "type": "DrawAction", "accept": true, "offer_intent": "accept", "request_id": 902,
        "expected_game_id": "g1", "expected_position_id": latest["position_id"],
    }));
    let replies = frontend.read_until("the accept", |replies| answered(replies, 902));
    let reply = replies.iter().find(|reply| answered(std::slice::from_ref(reply), 902)).unwrap();
    let posted = lichess.requests().iter().any(|request| request == YES);
    assert!(!posted, "an Accept on a board left showing a declined offer posted our own offer: {reply}");
}

/// A gift of time and then a draw decline sent from a board, each answered
/// once it is left and no board of that game is open: the answers are kept
/// for the account, so the board opened again from a snapshot taken before
/// them offers no gift Lichess refused for the token's scope, and shows no
/// offer Lichess took the decline of (it streams no decline).
#[cfg(feature = "test-endpoint")]
fn answers_landing_with_no_board_open_are_kept_for_the_board_reopened() {
    let moves = ["e2e4", "e7e5", "g1f3", "b8c6"];
    let (lichess, mut frontend, board) = signed_in_board("left-no-board", &moves, human());
    assert_eq!(board.last["can_give_time"], true, "{}", board.last);
    const GIFT: &str = "POST /api/round/g1/add-time/20";
    const DECLINE: &str = "POST /api/board/game/g1/draw/false";
    lichess.route(GIFT, 403, json!({"error": "Missing scope: challenge:write"}));
    lichess.route(DECLINE, 200, json!({"ok": true}));
    // Each answer lands with no board open, then the board opens again.
    // `nth`: the request to wait for, as earlier ones of the route count.
    let left_answer = |frontend: &mut Frontend, key: &str, nth: usize, moves: &[&str], bdraw: bool| -> Value {
        let deadline = Instant::now() + Duration::from_secs(15);
        while lichess.requests().iter().filter(|request| request.as_str() == key).count() < nth {
            assert!(Instant::now() < deadline, "no request {nth} for {key}: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
        frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
        wait_for_the_board_stream_closed(&lichess);
        lichess.release(key);
        let until = Instant::now() + Duration::from_millis(600);
        let replies = frontend.read_until("the answer with no board open", |_| Instant::now() >= until);
        assert!(!replies.iter().any(|reply| reply["type"] == "BoardState"), "{replies:#?}");
        frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
        let mut full = game_full(moves, human());
        full["state"]["bdraw"] = json!(bdraw);
        lichess.push(GAME, full);
        let back = last_board_where(frontend, "the reopened board", &|reply| reply["game_id"] == "g1");
        let until = Instant::now() + Duration::from_millis(400);
        let replies = frontend.read_until("the reopened board settled", |_| Instant::now() >= until);
        replies.iter().rfind(|reply| reply["type"] == "BoardState").cloned().unwrap_or(back)
    };
    lichess.hold(GIFT);
    frontend.send(json!({"type": "AddTime", "seconds": 20, "request_id": 905, "expected_game_id": "g1"}));
    let reopened = left_answer(&mut frontend, GIFT, 1, &moves, false);
    assert_eq!(reopened["can_give_time"], false, "the refused gift was kept: {reopened}");

    let mut offered = game_state(&moves, "started", None);
    offered["bdraw"] = json!(true);
    lichess.push(GAME, offered);
    let shown = last_board_where(&mut frontend, "the opponent's offer", &|reply| reply["draw_offered_by_opponent"] == true);
    lichess.hold(DECLINE);
    frontend.send(json!({
        "type": "DrawAction", "accept": false, "offer_intent": "decline", "request_id": 906,
        "expected_game_id": "g1", "expected_position_id": shown["position_id"],
    }));
    let reopened = left_answer(&mut frontend, DECLINE, 1, &moves, true);
    assert_eq!(reopened["draw_offered_by_opponent"], false, "the decline was kept: {reopened}");

    // A decline holds to the offer it answered: opened again once the game
    // has gone on (Lichess allows that side a new offer 20 plies later), the
    // board shows the new offer.
    let later = ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6"];
    let mut offered = game_state(&later, "started", None);
    offered["bdraw"] = json!(true);
    lichess.push(GAME, offered);
    let shown = last_board_where(&mut frontend, "the next offer", &|reply| reply["draw_offered_by_opponent"] == true);
    lichess.hold(DECLINE);
    frontend.send(json!({
        "type": "DrawAction", "accept": false, "offer_intent": "decline", "request_id": 908,
        "expected_game_id": "g1", "expected_position_id": shown["position_id"],
    }));
    let much_later = [&later[..], &["b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "d7d6", "c2c3", "e8g8",
        "h2h3", "c6b8", "d2d4", "b8d7", "c3c4", "c7c6", "c4b5", "a6b5", "b1c3", "c8b7"]].concat();
    let reopened = left_answer(&mut frontend, DECLINE, 2, &much_later, true);
    assert_eq!(reopened["draw_offered_by_opponent"], true, "a new offer is no declined one: {reopened}");
}

/// An arena berserk sent from a board since left, answered with no board of
/// that game open: the board opened again from a snapshot taken before it
/// landed offers berserk no more, as Lichess took it.
#[cfg(feature = "test-endpoint")]
fn a_berserk_from_a_left_board_is_kept_where_it_is_reopened() {
    let (lichess, mut frontend) = signed_in("left-berserk");
    let mut full = game_full(&[], human());
    full["tournamentId"] = json!("arena1");
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full.clone());
    let mut board = BoardModel::default();
    board.read(&mut frontend, "the arena board", 0);
    assert_eq!(board.last["can_berserk"], true, "{}", board.last);
    const BERSERK: &str = "POST /api/board/game/g1/berserk";
    lichess.route(BERSERK, 200, json!({"ok": true}));
    lichess.hold(BERSERK);
    frontend.send(json!({"type": "Berserk", "request_id": 907, "expected_game_id": "g1"}));
    lichess.wait_for_request(BERSERK);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    lichess.release(BERSERK);
    let until = Instant::now() + Duration::from_millis(600);
    frontend.read_until("the berserk's answer with no board open", |_| Instant::now() >= until);
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, full);
    let back = last_board_where(&mut frontend, "the reopened board", &|reply| reply["game_id"] == "g1");
    let until = Instant::now() + Duration::from_millis(400);
    let replies = frontend.read_until("the reopened board settled", |_| Instant::now() >= until);
    let latest = replies.iter().rfind(|reply| reply["type"] == "BoardState").cloned().unwrap_or(back);
    assert_eq!(latest["can_berserk"], false, "the berserk was kept: {latest}");
}

/// A takeback offer from a board since left whose connection drops once
/// sent: Lichess may have taken it, so the reopened board holds moves for
/// its echo, as the board that sent it would have.
#[cfg(feature = "test-endpoint")]
fn a_lost_takeback_from_a_left_board_holds_moves_there() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, board) = signed_in_board("left-lost-takeback", &moves, human());
    const TAKEBACK: &str = "POST /api/board/game/g1/takeback/true";
    const MOVE: &str = "POST /api/board/game/g1/move/d2d4";
    lichess.route(TAKEBACK, 200, json!({"ok": true}));
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.hold(TAKEBACK);
    lichess.hang_up(TAKEBACK);
    frontend.send(json!({
        "type": "TakebackAction", "accept": true, "offer_intent": "offer", "request_id": 911,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(TAKEBACK);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    let back = resume(&lichess, &mut frontend, &moves, human());
    lichess.release(TAKEBACK);
    let deadline = Instant::now() + Duration::from_secs(5);
    let mut request_id = 912;
    loop {
        frontend.send(json!({
            "type": "MakeMove", "from": "d2", "to": "d4", "request_id": request_id,
            "expected_game_id": "g1", "expected_position_id": back.position_id,
        }));
        let settled = |reply: &Value| reply["type"] == "MoveSubmitted"
            || reply["type"] == "MoveRejected" && reply["request_id"] == request_id;
        let replies = frontend.read_until("the move", |replies| replies.iter().any(settled));
        let reply = replies.into_iter().find(settled).unwrap();
        if reply["reason"] == "Wait for the takeback to be sent." {
            assert!(Instant::now() < deadline);
            request_id += 1;
            std::thread::sleep(Duration::from_millis(50));
            continue;
        }
        assert_eq!(reply["reason"], "Wait for the takeback to reach the board.", "{reply}");
        break;
    }
}

/// A move from a board since left is answered before the reopened board's
/// snapshot, taken before the move landed, is read. The answer waits in the
/// game's memory for that board, which then holds the next move.
#[cfg(feature = "test-endpoint")]
fn a_left_move_answered_before_the_snapshot_still_holds_the_next() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, board) = signed_in_board("left-early-answer", &moves, human());
    const MOVE: &str = "POST /api/board/game/g1/move/g1f3";
    const NEXT: &str = "POST /api/board/game/g1/move/d2d4";
    lichess.route(MOVE, 200, json!({"ok": true}));
    lichess.route(NEXT, 200, json!({"ok": true}));
    lichess.hold(MOVE);
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 921,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    lichess.wait_for_request(MOVE);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    let deadline = Instant::now() + Duration::from_secs(5);
    while lichess.requests().iter().filter(|request| *request == &format!("GET {GAME}")).count() < 2 {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(20));
    }
    lichess.release(MOVE);
    std::thread::sleep(Duration::from_millis(500));
    lichess.push(GAME, game_full(&moves, human()));
    let back = last_board_where(&mut frontend, "the reopened board", &|reply| reply["position_id"].is_u64());
    frontend.send(json!({
        "type": "MakeMove", "from": "d2", "to": "d4", "request_id": 922,
        "expected_game_id": "g1", "expected_position_id": back["position_id"],
    }));
    let settled = |reply: &Value| reply["type"] == "MoveSubmitted"
        || reply["type"] == "MoveRejected" && reply["request_id"] == 922;
    let replies = frontend.read_until("the next move", |replies| replies.iter().any(settled));
    let reply = replies.into_iter().find(settled).unwrap();
    assert_eq!(reply["type"], "MoveRejected", "{reply}");
}


/// A resignation on its way when the board is left, then the app is
/// closed: exit waits for it as for one sent from the board open.
#[cfg(feature = "test-endpoint")]
fn closing_after_leaving_still_sends_a_resignation_on_its_way() {
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    let (lichess, frontend, _board) = signed_in_board("exit-left-resign", &["e2e4", "e7e5"], human());
    lichess.route(RESIGN, 200, json!({"ok": true}));
    lichess.hold(RESIGN);
    frontend.send(json!({"type": "Resign", "request_id": 941, "expected_game_id": "g1"}));
    lichess.wait_for_request(RESIGN);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    let answer_after = Duration::from_secs(2);
    let closed = std::thread::scope(|scope| {
        scope.spawn(|| {
            std::thread::sleep(answer_after);
            lichess.release(RESIGN);
        });
        let started = Instant::now();
        drop(frontend);
        started.elapsed()
    });
    let requests = lichess.requests();
    assert!(!requests.iter().any(|request| *request == format!("CLOSED {RESIGN}")), "the resignation is cut off: {requests:#?}");
    assert!(closed >= answer_after, "the backend left before the answer: {closed:?}");
    drop(lichess);
}

/// The screen reloads (a new coordinator) while a resignation is on its
/// way: the account stays signed in, so the resignation still goes, as from
/// a board left.
#[cfg(feature = "test-endpoint")]
fn a_screen_reload_still_sends_a_resignation_on_its_way() {
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    let (lichess, mut frontend, _board) = signed_in_board("reload-resign", &["e2e4", "e7e5"], human());
    lichess.route(RESIGN, 200, json!({"ok": true}));
    lichess.hold(RESIGN);
    frontend.send(json!({"type": "Resign", "request_id": 961, "expected_game_id": "g1"}));
    lichess.wait_for_request(RESIGN);
    frontend.send_raw(NEW_COORDINATOR, "");
    wait_for_the_board_stream_closed(&lichess);
    std::thread::sleep(Duration::from_millis(300));
    lichess.release(RESIGN);
    let until = Instant::now() + Duration::from_millis(400);
    frontend.read_until("the reloaded screen", |_| Instant::now() >= until);
    let requests = lichess.requests();
    assert!(!requests.iter().any(|request| *request == format!("CLOSED {RESIGN}")), "the resignation is cut off: {requests:#?}");
    frontend.assert_alive("after the reload");
}


/// A resignation left on its way from a board still goes at sign-out, as
/// at exit or a reload: cutting it off would not take back one Lichess has,
/// only lose one not yet out. The token is revoked once it is answered.
#[cfg(feature = "test-endpoint")]
fn signing_out_still_sends_a_resignation_left_on_its_way() {
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    let (lichess, mut frontend, _board) = signed_in_board("signout-left-resign", &["e2e4", "e7e5"], human());
    lichess.route(RESIGN, 200, json!({"ok": true}));
    lichess.hold(RESIGN);
    frontend.send(json!({"type": "Resign", "request_id": 951, "expected_game_id": "g1"}));
    lichess.wait_for_request(RESIGN);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    wait_for_the_board_stream_closed(&lichess);
    lichess.route("DELETE /api/token", 204, json!({}));
    frontend.send(json!({"type": "LogOut"}));
    let until = Instant::now() + Duration::from_millis(800);
    let replies = frontend.read_until("the resignation still out", |_| Instant::now() >= until);
    assert!(!has_type(&replies, "SignedOut"), "{replies:#?}");
    assert!(!lichess.requests().iter().any(|request| request == "DELETE /api/token"), "revoked first: {:#?}", lichess.requests());
    lichess.release(RESIGN);
    frontend.read_until("the sign-out", |replies| has_type(replies, "SignedOut"));
    let requests = lichess.requests();
    assert!(!requests.iter().any(|request| *request == format!("CLOSED {RESIGN}")), "the resignation is cut off: {requests:#?}");
    assert!(requests.iter().any(|request| request == "DELETE /api/token"), "{requests:#?}");
}

/// The app is closed while Lichess is slow to take a resignation. The
/// backend waits for the answer before it exits, as it does for a token
/// revocation, rather than cut the request off.
#[cfg(feature = "test-endpoint")]
fn closing_the_app_still_sends_a_resignation_on_its_way() {
    const RESIGN: &str = "POST /api/board/game/g1/resign";
    let (lichess, frontend, _board) = signed_in_board("exit-resign", &["e2e4", "e7e5"], human());
    lichess.route(RESIGN, 200, json!({"ok": true}));
    lichess.hold(RESIGN);
    frontend.send(json!({"type": "Resign", "request_id": 311, "expected_game_id": "g1"}));
    lichess.wait_for_request(RESIGN);
    let answer_after = Duration::from_secs(2);
    let closed = std::thread::scope(|scope| {
        scope.spawn(|| {
            std::thread::sleep(answer_after);
            lichess.release(RESIGN);
        });
        let started = Instant::now();
        drop(frontend);
        started.elapsed()
    });
    let requests = lichess.requests();
    assert!(!requests.iter().any(|request| *request == format!("CLOSED {RESIGN}")), "the resignation is cut off: {requests:#?}");
    assert!(closed >= answer_after && closed < answer_after + Duration::from_secs(5), "the backend leaves once answered: {closed:?}");
    drop(lichess);
}

/// Garbled and hostile stream lines: none may crash the backend (any panic
/// aborts it here), put an impossible position on the board, or stop the
/// game from going on once Lichess makes sense again. An unknown status
/// then ends the game with a readable reason.
#[cfg(feature = "test-endpoint")]
fn garbled_stream_lines_leave_the_game_playable() {
    let moves = ["e2e4", "e7e5"];
    let (lichess, mut frontend, mut board) = signed_in_board("garbled", &moves, human());
    let lines = [
        json!("not an object"),
        json!({"type": "gameState"}),
        json!({"type": "gameState", "moves": 42, "status": "started"}),
        json!({"type": "gameState", "moves": "e2e4 e7e5 e1e8", "wtime": 1, "btime": 1, "winc": 0, "binc": 0, "status": "started"}),
        json!({"type": "gameState", "moves": "e2e4 e7e5 zz99", "wtime": 1, "btime": 1, "winc": 0, "binc": 0, "status": "started"}),
        json!({"type": "gameState", "moves": "e2e4 e7e5", "wtime": -5, "btime": 1e300, "winc": 0, "binc": 0, "status": "started"}),
        json!({"type": "chatLine", "room": "player", "username": "Opp", "text": "x".repeat(200_000)}),
        json!({"type": "opponentGone", "gone": "yes"}),
        json!({"type": "somethingNew", "payload": [1, 2, 3]}),
        json!({"type": "gameFull", "id": "other123", "state": {"type": "gameState", "moves": ""}}),
        // A whole snapshot, but of another game.
        { let mut other = game_full(&["d2d4"], human()); other["id"] = json!("other123"); other },
    ];
    for line in lines {
        lichess.push(GAME, line);
    }
    // Lines that are not JSON at all.
    lichess.push(GAME, json!(null));
    let settle = Instant::now() + Duration::from_millis(1500);
    let replies = frontend.read_until("the garbled lines to settle", |_| Instant::now() >= settle);
    for reply in replies.iter().filter(|reply| reply["type"] == "BoardState") {
        let fen = reply["fen"].as_str().unwrap_or_default();
        assert!(fen.is_empty() || fen.starts_with("rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR"),
            "no impossible position reaches the board: {reply}");
    }
    for reply in replies.iter().filter(|reply| reply["type"] == "ChatLine") {
        assert!(reply["text"].as_str().unwrap().chars().count() <= 140, "an overlong line is cut");
    }

    // Lichess makes sense again: a snapshot, then play goes on.
    lichess.push(GAME, game_full(&moves, human()));
    lichess.route("POST /api/board/game/g1/move/g1f3", 200, json!({"ok": true}));
    let settle = Instant::now() + Duration::from_millis(300);
    let replies = frontend.read_until("the resync", |_| Instant::now() >= settle);
    if let Some(latest) = replies.iter().rev().find(|reply| reply["type"] == "BoardState") {
        board.position_id = latest["position_id"].as_u64().unwrap();
        board.last = latest.clone();
    }
    frontend.send(json!({
        "type": "MakeMove", "from": "g1", "to": "f3", "request_id": 190,
        "expected_game_id": "g1", "expected_position_id": board.position_id,
    }));
    let answer = |reply: &Value| reply["type"] == "MoveSubmitted" || (reply["type"] == "MoveRejected" && reply["request_id"] == 190);
    let replies = frontend.read_until("the move after the noise", |replies| replies.iter().any(answer));
    let answer = replies.iter().find(|reply| answer(reply)).unwrap();
    assert_eq!(answer["type"], "MoveSubmitted", "the game is still playable: {answer}");
    lichess.wait_for_request("POST /api/board/game/g1/move/g1f3");

    // A status this app has never heard of is a new kind of ending: the game
    // ends with a readable reason instead of freezing as if still in play.
    lichess.push(GAME, game_state(&["e2e4", "e7e5", "g1f3"], "someNewEnding", None));
    let finished = |reply: &Value| reply["type"] == "BoardState" && reply["outcome"].is_object();
    let replies = frontend.read_until("the unknown ending", |replies| replies.iter().any(finished) && has_type(replies, "GameFinished"));
    let ended = replies.iter().find(|reply| finished(reply)).unwrap();
    assert_eq!(ended["outcome"]["reason"], "Some New Ending", "{ended}");
    assert_eq!(ended["legal_moves"], json!([]), "no moves in an ended game");
}

/// Home lists every game in progress as Lichess has it: a correspondence
/// game on the player's move shows its time left, a game against Stockfish
/// on its own move names the level and shows no clock, and a variant the
/// board cannot play is listed with why, so it is never opened.
#[cfg(feature = "test-endpoint")]
fn a_home_with_several_games_shows_each_as_it_stands() {
    let lichess = mock_lichess::MockLichess::start();
    lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
    lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play"}}));
    let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
    let game = |id: &str, speed: &str, variant: &str, my_turn: bool, opponent: Value| json!({
        "gameId": id, "fullId": format!("{id}full"), "color": "white", "fen": start, "hasMoved": true,
        "isMyTurn": my_turn, "lastMove": "e7e5", "speed": speed, "perf": speed, "rated": false,
        "secondsLeft": 172_800, "source": "friend",
        "variant": {"key": variant, "name": if variant == "atomic" { "Atomic" } else { "Standard" }},
        "opponent": opponent,
    });
    lichess.route("GET /api/account/playing", 200, json!({"nowPlaying": [
        game("corr0001", "correspondence", "standard", true, json!({"id": "pen", "username": "Penpal", "rating": 1600})),
        game("ai000001", "rapid", "standard", false, json!({"id": null, "username": null, "ai": 3})),
        game("atom0001", "rapid", "atomic", true, json!({"id": "boom", "username": "Boom", "rating": 1400})),
    ]}));
    lichess.route("GET /api/challenge", 200, json!({"in": [], "out": []}));
    lichess.route("GET /api/users/status", 200, json!([]));
    lichess.stream("/api/stream/event");
    let url = lichess.url();
    let mut frontend = Frontend::start_with("several-games", |dir| {
        std::fs::write(dir.join("token"), "saved-token").unwrap();
        vec![("REMARKABLE_LICHESS_TEST_BASE_URL", url)]
    });
    frontend.send_raw(NEW_COORDINATOR, "");
    frontend.read_until("the saved sign-in", |replies| has_type(replies, "TokenVerified"));
    frontend.send(json!({"type": "RequestHome", "request_id": 1}));
    let replies = frontend.read_until("Home", |replies| has_type(replies, "HomeState"));
    let home = replies.iter().find(|reply| reply["type"] == "HomeState").unwrap();
    let games = home["ongoing_games"].as_array().unwrap_or_else(|| panic!("{home}"));
    let ids: Vec<&str> = games.iter().map(|game| game["game_id"].as_str().unwrap()).collect();
    assert_eq!(ids, ["corr0001", "ai000001", "atom0001"], "{home}");

    let (correspondence, computer, atomic) = (&games[0], &games[1], &games[2]);
    assert_eq!((&correspondence["is_my_turn"], &correspondence["correspondence_seconds_left"]),
        (&json!(true), &json!(172_800)), "{correspondence}");
    assert!(correspondence.get("clock_seconds_left").is_none(), "{correspondence}");
    assert_eq!(correspondence["opponent_name"], "Penpal", "{correspondence}");
    assert_eq!(correspondence["last_move"], "e7e5", "{correspondence}");
    assert_eq!(computer["opponent_name"], "Stockfish level 3", "{computer}");
    assert_eq!(computer["is_my_turn"], false, "{computer}");
    assert!(computer.get("clock_seconds_left").is_none() && computer.get("correspondence_seconds_left").is_none(),
        "only the player's own running time is shown: {computer}");
    assert_eq!(atomic["board_supported"], false, "{atomic}");
    assert_eq!(atomic["board_unavailable_reason"], "Atomic games can't be played on the tablet.", "{atomic}");
    drop((frontend, lichess));
}

/// Two games at once, as correspondence players keep them: leaving the
/// board hangs up its stream, the other game opens with its own colour and
/// moves (its optional player badges failing quietly, asked once), a request
/// still naming the left game is refused, and coming back opens the first
/// game again where it stood.
#[cfg(feature = "test-endpoint")]
fn switching_between_two_games_follows_the_open_one() {
    const SECOND: &str = "/api/board/game/stream/g2";
    let board_of = |frontend: &mut Frontend, what: &str, game_id: &str, plies: usize| {
        let open = |reply: &Value| reply["type"] == "BoardState" && reply["game_id"] == game_id &&
            reply["move_history"].as_array().is_some_and(|history| history.len() == plies);
        let replies = frontend.read_until(what, |replies| replies.iter().any(open));
        replies.into_iter().rfind(open).unwrap()
    };
    let hung_up = |lichess: &mock_lichess::MockLichess, path: &str, times: usize| {
        let deadline = Instant::now() + Duration::from_secs(5);
        let closed = || lichess.requests().iter().filter(|request| **request == format!("CLOSED GET {path}")).count();
        while closed() < times {
            assert!(Instant::now() < deadline, "{path} was never hung up: {:#?}", lichess.requests());
            std::thread::sleep(Duration::from_millis(10));
        }
    };

    let (lichess, mut frontend, _) = signed_in_board("two-games", &["e2e4", "e7e5"], human());
    lichess.stream(SECOND);
    frontend.send(json!({"type": "LeaveGame", "game_id": "g1"}));
    hung_up(&lichess, GAME, 1);

    // The optional player badges fail for this one: asked once, then let be.
    let statuses = || lichess.requests().iter().filter(|request| request.starts_with("GET /api/users/status")).count();
    lichess.route("GET /api/users/status", 500, json!({"error": "boom"}));
    let asked = statuses();
    frontend.send(json!({"type": "ResumeGame", "game_id": "g2"}));
    let mut second = game_full(&["d2d4"], json!({"id": "me", "name": "Me", "rating": 1500}));
    second["id"] = json!("g2");
    second["white"] = human();
    lichess.push(SECOND, second);
    let board = board_of(&mut frontend, "the second game", "g2", 1);
    assert_eq!(board["your_color"], "black", "{board}");
    let settle = Instant::now() + Duration::from_millis(500);
    let replies = frontend.read_until("the badges to settle", |_| Instant::now() >= settle);
    assert!(!has_type(&replies, "PlayerStatuses") && !has_type(&replies, "ErrorMsg"), "{replies:#?}");
    assert_eq!(statuses(), asked + 1, "{:#?}", lichess.requests());
    assert!(board["legal_moves"].as_array().is_some_and(|moves| !moves.is_empty()), "black to move: {board}");

    // The first game's board is gone: a move for it is refused, not posted.
    frontend.send(json!({"type": "MakeMove", "from": "g1", "to": "f3", "request_id": 401, "expected_game_id": "g1"}));
    let replies = frontend.read_until("the stale move", |replies| answered(replies, 401));
    let stale = replies.iter().find(|reply| reply["request_id"] == 401).unwrap();
    assert_eq!((&stale["type"], &stale["reason"]),
        (&json!("MoveRejected"), &json!("The active game changed before this request could be sent.")), "{stale}");
    lichess.route("POST /api/board/game/g2/move/d7d5", 200, json!({"ok": true}));
    frontend.send(json!({"type": "MakeMove", "from": "d7", "to": "d5", "request_id": 402, "expected_game_id": "g2"}));
    let moved = |reply: &Value| reply["type"] == "BoardState" && reply["resolved_move_request_id"] == 402;
    frontend.read_until("our move in the second game", |replies| replies.iter().any(moved));
    let posts: Vec<String> = lichess.requests().into_iter().filter(|request| request.contains("/move/")).collect();
    assert_eq!(posts, ["POST /api/board/game/g2/move/d7d5"], "only the open game is played");

    // Coming back opens the first game where it stood, and hangs up the second.
    frontend.send(json!({"type": "LeaveGame", "game_id": "g2"}));
    hung_up(&lichess, SECOND, 1);
    frontend.send(json!({"type": "ResumeGame", "game_id": "g1"}));
    lichess.push(GAME, game_full(&["e2e4", "e7e5"], human()));
    let board = board_of(&mut frontend, "the first game again", "g1", 2);
    assert_eq!(board["your_color"], "white", "{board}");
    drop((frontend, lichess));
}

#[cfg(feature = "test-endpoint")]
fn game_state(moves: &[&str], status: &str, winner: Option<&str>) -> Value {
    let mut state = json!({
        "type": "gameState", "moves": moves.join(" "), "wtime": 590_000, "btime": 590_000, "winc": 0, "binc": 0,
        "status": status,
    });
    if let Some(winner) = winner {
        state["winner"] = json!(winner);
    }
    state
}

/// BoardScreen's view of the game: whole histories replace it, appends extend it.
#[cfg(feature = "test-endpoint")]
#[derive(Default)]
struct BoardModel {
    position_id: u64,
    sans: Vec<String>,
    last: Value,
    /// Replies other than BoardState, in order.
    others: Vec<Value>,
    urls_shown: bool,
}

#[cfg(feature = "test-endpoint")]
impl BoardModel {
    /// Applies BoardStates until the board holds `plies` moves.
    fn read(&mut self, frontend: &mut Frontend, what: &str, plies: usize) {
        let mut applied = 0;
        let replies = frontend.read_until(what, |replies| {
            for reply in &replies[applied..] {
                applied += 1;
                if reply["type"] != "BoardState" {
                    self.others.push(reply.clone());
                    continue;
                }
                assert_eq!(reply["game_id"], "g1");
                if let Some(history) = reply["move_history"].as_array() {
                    self.sans = history.iter().map(|san| san.as_str().unwrap().to_owned()).collect();
                } else if let Some(san) = reply["appended_move"].as_str() {
                    assert_eq!(reply["previous_position_id"].as_u64(), Some(self.position_id), "an append follows the board: {reply}");
                    self.sans.push(san.to_owned());
                }
                self.position_id = reply["position_id"].as_u64().unwrap();
                self.last = reply.clone();
            }
            !self.last.is_null() && self.sans.len() == plies
        });
        self.urls_shown |= replies.iter().any(|reply| reply.to_string().contains("http://"));
    }
}

fn seqpacket_listener(path: &Path) -> OwnedFd {
    unsafe {
        let fd = libc::socket(libc::AF_UNIX, libc::SOCK_SEQPACKET | libc::SOCK_CLOEXEC, 0);
        assert!(fd >= 0, "socket: {}", std::io::Error::last_os_error());
        let fd = OwnedFd::from_raw_fd(fd);
        let mut address: libc::sockaddr_un = std::mem::zeroed();
        address.sun_family = libc::AF_UNIX as libc::sa_family_t;
        let bytes = path.as_os_str().as_encoded_bytes();
        assert!(bytes.len() < address.sun_path.len(), "socket path too long: {}", path.display());
        for (slot, byte) in address.sun_path.iter_mut().zip(bytes) {
            *slot = *byte as libc::c_char;
        }
        let length = std::mem::size_of::<libc::sockaddr_un>() as libc::socklen_t;
        assert_eq!(libc::bind(fd.as_raw_fd(), &address as *const _ as *const libc::sockaddr, length), 0,
            "bind: {}", std::io::Error::last_os_error());
        assert_eq!(libc::listen(fd.as_raw_fd(), 1), 0, "listen: {}", std::io::Error::last_os_error());
        fd
    }
}

fn poll(fd: &OwnedFd, timeout: Duration) -> bool {
    let mut descriptor = libc::pollfd { fd: fd.as_raw_fd(), events: libc::POLLIN, revents: 0 };
    let millis = timeout.as_millis().min(i32::MAX as u128) as i32;
    unsafe { libc::poll(&mut descriptor, 1, millis) > 0 }
}

fn accept_with_timeout(listener: &OwnedFd, timeout: Duration) -> OwnedFd {
    assert!(poll(listener, timeout), "the backend never connected");
    let fd = unsafe { libc::accept4(listener.as_raw_fd(), std::ptr::null_mut(), std::ptr::null_mut(), libc::SOCK_CLOEXEC) };
    assert!(fd >= 0, "accept: {}", std::io::Error::last_os_error());
    unsafe { OwnedFd::from_raw_fd(fd) }
}

fn send_record(fd: &OwnedFd, bytes: &[u8]) {
    let sent = unsafe { libc::send(fd.as_raw_fd(), bytes.as_ptr().cast(), bytes.len(), libc::MSG_NOSIGNAL) };
    assert_eq!(sent, bytes.len() as isize, "send: {}", std::io::Error::last_os_error());
}

/// One SOCK_SEQPACKET record, or None if nothing arrived in time.
fn recv_record(fd: &OwnedFd, timeout: Duration) -> Option<Vec<u8>> {
    if !poll(fd, timeout) {
        return None;
    }
    let mut buffer = vec![0u8; 1 << 20];
    let received = unsafe { libc::recv(fd.as_raw_fd(), buffer.as_mut_ptr().cast(), buffer.len(), 0) };
    assert!(received >= 0, "recv: {}", std::io::Error::last_os_error());
    if received == 0 {
        panic!("the backend closed the socket");
    }
    buffer.truncate(received as usize);
    Some(buffer)
}

/// Well-formed messages of every type with extreme or nonsensical values
/// (zero and maximal numbers, empty, huge and path-like ids, broken FENs),
/// sent to a signed-in backend with a board open, while Lichess's endpoints
/// one by one answer errors, waits and bodies of the wrong shape. The backend keeps
/// answering, and no task panics: the test backend aborts on a panic. Run
/// with PROTOCOL_FUZZ=<messages> [PROTOCOL_FUZZ_SEED=<n>]; not part of the
/// suite. Timing decides which replies a step sees, so a seed replays
/// closely rather than exactly.
#[cfg(feature = "test-endpoint")]
const LICHESS_ROUTES: &[&str] = &[
    "GET /api/account", "GET /api/account/preferences", "POST /api/token/test", "DELETE /api/token",
    "GET /api/account/playing", "GET /api/challenge", "GET /api/users/status", "POST /api/board/seek",
    "POST /api/challenge/ai", "POST /api/challenge/open", "POST /api/challenge/abcdefgh",
    "POST /api/challenge/abcdefgh/accept", "POST /api/challenge/abcdefgh/decline", "POST /api/challenge/lobby001/accept",
    "GET /api/games/user/me", "GET /game/export/abcdefgh", "GET /game/export/g1", "GET /api/cloud-eval",
    "POST /api/board/game/g1/move/e2e4", "POST /api/board/game/g1/resign", "POST /api/board/game/g1/abort",
    "POST /api/board/game/g1/berserk", "POST /api/board/game/g1/draw/true", "POST /api/board/game/g1/draw/false",
    "POST /api/board/game/g1/takeback/true", "POST /api/board/game/g1/takeback/false",
    "POST /api/board/game/g1/claim-victory", "POST /api/board/game/g1/claim-draw", "POST /api/board/game/g1/chat",
    "POST /api/round/g1/add-time/15",
];

#[cfg(feature = "test-endpoint")]
fn random_messages_never_stop_the_backend(count: usize, seed: u64) {
    struct Random(std::cell::Cell<u64>);
    impl Random {
        fn next(&self) -> u64 {
            let mut state = self.0.get();
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            self.0.set(state);
            state
        }
        fn pick<T: Clone>(&self, items: &[T]) -> T {
            items[(self.next() % items.len() as u64) as usize].clone()
        }
        fn chance(&self, percent: u64) -> bool {
            self.next() % 100 < percent
        }
        fn number(&self) -> Value {
            let random = self.next() as u32;
            json!(self.pick(&[0, 1, 2, 3, 7, 59, 60, 180, 181, 10_000, u32::MAX - 1, u32::MAX, random]))
        }
        // Mostly absent, as older clients send it; otherwise a start Lichess
        // takes in seconds, or one it does not.
        fn limit_seconds(&self) -> Value {
            if self.chance(75) { Value::Null } else { json!(self.pick(&[15, 30, 45, 90, 0, 20, 60, u32::MAX])) }
        }
        fn maybe(&self, value: Value) -> Value {
            if self.chance(20) { Value::Null } else { value }
        }
        fn id(&self) -> Value {
            let long = "x".repeat(4_000);
            json!(self.pick(&["", "g1", "g1abcd", "abcdefgh", "../../account", "a?b", "é", "\u{0}", "lobby001", long.as_str()]))
        }
        fn fen(&self) -> Value {
            json!(self.pick(&[
                "startpos", "", "8/8/8/8/8/8/8/8 w - - 0 1",
                "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                "k7/8/8/8/8/8/8/K7 b - - 99 200", "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
                "kkkkkkkk/8/8/8/8/8/8/KKKKKKKK w - - 0 1", "not a fen", "8/8/8/8/8/8/8/8 w KQkq - 0 4294967295",
            ]))
        }
        fn square(&self) -> Value {
            json!(self.pick(&["e2", "e4", "g1", "f3", "a7", "a8", "h8", "z9", "", "e2e4"]))
        }
        fn text(&self) -> Value {
            let long = "word ".repeat(2_000);
            json!(self.pick(&["", "Hello!", "gg", "\u{301}\u{301}\u{301}", "\u{200b}", "<b>x</b>", long.as_str()]))
        }
    }
    let random = Random(std::cell::Cell::new(seed.max(1).wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1));
    let (lichess, mut frontend) = signed_in("fuzz");
    lichess.route("POST /api/board/game/g1/move/e2e4", 200, json!({"ok": true}));
    let _board = resume(&lichess, &mut frontend, &[], human());
    let started = Instant::now();
    let (mut signed_out, mut sign_ins, mut attempts) = (false, 0, 0u32);
    for sent in 0..count {
        let r = &random;
        let request_id = r.maybe(r.number());
        let message = match r.next() % 37 {
            0 => json!({"type": "StartLogin", "request_id": request_id}),
            1 => json!({"type": "CancelLogin", "request_id": request_id}),
            2 => json!({"type": "CompleteSignIn", "request_id": r.number()}),
            3 => json!({"type": "RetryAuthentication"}),
            4 => json!({"type": "SaveToken", "token": r.id(), "request_id": request_id}),
            5 => json!({"type": "RequestHome", "request_id": request_id, "games_only": r.chance(50), "replay_cached": r.chance(50)}),
            6 => json!({"type": "RequestHomeRatings", "request_id": r.number(), "replay_cached": r.chance(50)}),
            7 => json!({"type": r.pick(&["ResumeGame", "RequestBoardSnapshot", "LeaveGame"]), "game_id": r.id()}),
            8 => json!({
                "type": "CreateSeek", "minutes": r.number(), "limit_seconds": r.limit_seconds(), "increment": r.number(),
                "days": r.maybe(r.number()),
                "rated": r.chance(50), "color": r.pick(&["white", "black", "random", "", "purple"]),
                "rating_range": r.maybe(json!({"min": r.number(), "max": r.number()})),
                "variant": r.maybe(json!(r.pick(&["standard", "chess960", "fromPosition", "atomic", ""]))), "request_id": request_id,
            }),
            9 => json!({
                "type": "CreateChallenge", "username": r.id(), "minutes": r.number(), "limit_seconds": r.limit_seconds(),
                "increment": r.number(),
                "days": r.maybe(r.number()), "rated": r.chance(50), "color": r.pick(&["white", "black", "random", ""]),
                "fen": r.maybe(r.fen()), "variant": r.maybe(json!(r.pick(&["standard", "chess960", "fromPosition"]))),
                "request_id": request_id,
            }),
            10 => json!({
                "type": "ChallengeAi", "level": r.pick(&[0, 1, 4, 8, 9, 255]), "minutes": r.number(),
                "limit_seconds": r.limit_seconds(), "increment": r.number(),
                "days": r.maybe(r.number()), "color": r.maybe(json!(r.pick(&["white", "black", "random"]))),
                "fen": r.maybe(r.fen()), "variant": r.maybe(json!("chess960")), "request_id": request_id,
            }),
            11 => json!({"type": r.pick(&["CancelMatch", "CancelSeek"]), "request_id": request_id}),
            12 => json!({
                "type": "MakeMove", "from": r.square(), "to": r.square(),
                "promotion": r.maybe(json!(r.pick(&["q", "n", "k", "x", ""]))), "request_id": request_id,
                "expected_game_id": r.id(), "expected_position_id": r.maybe(r.number()),
            }),
            13 => json!({"type": r.pick(&["Resign", "Abort", "Berserk", "ClaimVictory", "ClaimDraw"]), "request_id": request_id}),
            14 => json!({
                "type": r.pick(&["DrawAction", "TakebackAction"]), "accept": r.chance(50), "request_id": request_id,
                "offer_intent": r.maybe(json!(r.pick(&["offer", "accept", "decline", "cancel"]))),
                "expected_position_id": r.maybe(r.number()),
            }),
            15 => json!({"type": "AddTime", "seconds": r.number(), "request_id": request_id}),
            16 => json!({"type": "SendChat", "game_id": r.id(), "text": r.text()}),
            17 => json!({"type": "RequestChallenges", "replay_cached": r.chance(50)}),
            18 => json!({"type": r.pick(&["AcceptChallenge", "DeclineChallenge", "CancelChallenge"]), "id": r.id(), "request_id": request_id}),
            19 => json!({"type": "RequestSettings"}),
            20 => json!({
                "type": "SaveSettings", "request_id": request_id, "dark_mode": r.maybe(json!(r.chance(50))),
                "auto_queen": r.maybe(json!(r.pick(&["always", "never", "premove", "x"]))),
                "confirm_moves": r.maybe(json!(r.pick(&["always", "never", "correspondence", ""]))),
                "board_theme": r.pick(&["brown", "", "../../etc"]), "piece_set": r.pick(&["cburnett", "", "x".repeat(300).as_str()]),
            }),
            21 => json!({"type": "LogOut"}),
            22 => json!({"type": "RequestAppInfo"}),
            23 => json!({
                "type": "RequestGameHistory", "request_id": request_id, "rated": r.maybe(json!(r.chance(50))),
                "speed": r.maybe(json!(r.pick(&["blitz", "rapid", "classical", "correspondence", "ultraBullet", "x"]))),
                "color": r.maybe(json!(r.pick(&["white", "black", "x"]))),
                "cursor": r.maybe(json!({
                    "until_ms": r.pick(&[i64::MIN, -1, 0, 1, 1_700_000_000_000, i64::MAX]),
                    "seen_at_cutoff": [r.id(), r.id()], "extra_rows_at_cutoff": r.maybe(json!(r.pick(&[1, 2, 50]))),
                })),
            }),
            24 => json!({"type": r.pick(&["CancelGameHistory", "CancelPgnExport"]), "request_id": r.number()}),
            25 => json!({"type": "RequestPgnExport", "game_id": r.id(), "request_id": r.number()}),
            26 => json!({
                "type": "CreateOpenChallenge", "minutes": r.number(), "limit_seconds": r.limit_seconds(),
                "increment": r.number(), "rated": r.chance(50),
                "variant": r.maybe(json!("chess960")), "request_id": request_id,
            }),
            27 => json!({
                "type": "RequestGameMoves", "game_id": r.id(), "request_id": request_id,
                "requires_initial_fen": r.chance(50), "expected_initial_fen": r.maybe(r.fen()),
                "expected_line_hash": r.maybe(r.id()), "retry_from_request_id": r.maybe(r.number()),
                "local_archive_only": r.chance(50),
            }),
            28 => json!({"type": "CancelGameReview", "request_id": r.number(), "retain_archive": r.chance(50)}),
            29 => json!({"type": r.pick(&["RequestReviewVariations", "CancelCloudEvaluations", "CancelOpeningExplorer"]), "review_id": r.number()}),
            30 => json!({
                "type": "SaveReviewVariations", "review_id": r.number(), "request_id": r.number(),
                "variations": {"positions": [{
                    "ply": r.number(), "fen": r.fen(),
                    "nodes": [{"parent": r.maybe(r.number()), "san": r.pick(&["e4", "Nf3", "O-O", "zz", ""]), "fen": r.fen()}],
                }]},
            }),
            31 => json!({"type": "RequestCloudEvaluation", "fen": r.fen(), "request_id": request_id, "review_id": r.maybe(r.number())}),
            32 => json!({
                "type": "RequestOpeningExplorer", "request_id": r.number(), "review_id": r.number(),
                "database": r.pick(&["masters", "lichess", "x"]), "fen": r.fen(), "root_fen": r.fen(),
                "played_san": [r.pick(&["e4", "e5", "Nf3", "zz"]), r.pick(&["e4", "d5", ""])],
            }),
            33 => json!({"type": "RequestAnalysisPosition", "fen": r.fen(), "request_id": request_id}),
            34 => json!({
                "type": "MakeAnalysisMove", "fen": r.fen(), "from": r.square(), "to": r.square(),
                "promotion": r.maybe(json!(r.pick(&["q", "x"]))), "request_id": request_id,
            }),
            // The tablet sleeps: every wait a sleep covers ends at the wake.
            35 => json!({"type": "SimulateSleep", "milliseconds": r.pick(&[0u64, 500, 4_000, 31_000, 3_600_000])}),
            _ => json!({"type": "RequestHome", "request_id": Value::Null}),
        };
        let kind = message["type"].as_str().unwrap_or_default().to_owned();
        let sent_at = Instant::now();
        frontend.send(message);
        if sent % 50 == 49 {
            // Lichess turns odd too: an endpoint at a time answers an error,
            // a wait, a body that is no JSON or not the expected shape.
            for _ in 0..4 {
                let route = r.pick(LICHESS_ROUTES);
                let status = r.pick(&[200, 200, 201, 204, 400, 401, 403, 404, 429, 500, 503]);
                let body = r.pick(&[
                    "{}", "[]", "null", "\"\"", "{\"error\":\"No such thing\"}", "{\"ok\":true}", "not json",
                    "<!doctype html><title>x</title>", "{\"id\":\"g1\"}", "{\"nowPlaying\":\"x\"}",
                    "{\"in\":[{\"id\":7}],\"out\":null}", "{\"id\":\"me\",\"username\":\"Me\",\"perfs\":[]}",
                    "{\"saved-token\":{\"userId\":\"me\",\"scopes\":\"\"}}", "{\"error\":{\"global\":[\"Bad form\"]}}",
                ]);
                let content_type = if body.starts_with('<') { "text/html" } else { "application/json" };
                let retry_after = r.pick(&["0", "1", "90", "99999999", "Wed, 21 Oct 2015 07:28:00 GMT", "x"]);
                if r.chance(30) {
                    lichess.route_raw(route, status, body.to_owned(), &[("content-type", content_type), ("retry-after", retry_after)]);
                } else {
                    lichess.route_raw(route, status, body.to_owned(), &[("content-type", content_type)]);
                }
            }
        }
        if std::env::var_os("PROTOCOL_FUZZ_TRACE").is_some() {
            eprintln!("fuzz {sent} {kind} send {:?}", sent_at.elapsed());
        }
        // The tablet reads every reply as it comes: replies left unread
        // fill the socket, and a backend blocked replying reads no more.
        while let Some(header) = recv_record(&frontend.socket, Duration::ZERO) {
            if u32::from_ne_bytes(header[4..8].try_into().unwrap()) > 0 {
                let body = recv_record(&frontend.socket, Duration::from_secs(5)).expect("a reply body follows its header");
                let reply: Value = serde_json::from_slice(&body).expect("every reply is JSON");
                if ["SignedOut", "TokenInvalid", "AuthenticationRequired"].contains(&reply["type"].as_str().unwrap_or_default()) {
                    signed_out = true;
                }
            }
        }
        if sent % 25 == 24 || sent + 1 == count {
            if signed_out {
                // Signed in again, as the player would, so the rest of the
                // run reaches Lichess; a wait Lichess named may refuse it.
                lichess.route("GET /api/account", 200, json!({"id": "me", "username": "Me", "perfs": {}}));
                lichess.route("POST /api/token/test", 200, json!({"saved-token": {"userId": "me", "scopes": "board:play,challenge:read"}}));
                // A request id of its own each time, and only that attempt's
                // answers: a random SaveToken's may land too, and the backend
                // takes a repeated attempt for the one already under way.
                attempts += 1;
                let mine = 4_000_000_000u32 + attempts;
                frontend.send(json!({"type": "SaveToken", "token": "saved-token", "request_id": mine}));
                let ready = |reply: &Value| reply["type"] == "SignInReady" && reply["request_id"] == mine;
                let replies = frontend.read_until("the token checked again", |replies| {
                    replies.iter().any(|reply| {
                        ready(reply) || (matches!(reply["type"].as_str(), Some("LoginFailed" | "SignInCooldown")) && reply["request_id"] == mine)
                    })
                });
                if std::env::var_os("PROTOCOL_FUZZ_TRACE").is_some() {
                    let kinds = replies.iter().filter_map(|reply| reply["type"].as_str()).collect::<Vec<_>>();
                    eprintln!("fuzz {sent} sign-in again: {kinds:?} {}", replies.last().map(Value::to_string).unwrap_or_default());
                }
                if replies.iter().any(ready) {
                    frontend.send(json!({"type": "CompleteSignIn", "request_id": mine}));
                    let replies = frontend.read_until("signed in again", |replies| {
                        replies.iter().any(|reply| reply["type"] == "TokenVerified" || (reply["type"] == "LoginFailed" && reply["request_id"] == mine))
                    });
                    if has_type(&replies, "TokenVerified") {
                        signed_out = false;
                        sign_ins += 1;
                    }
                }
            }
            let asked = Instant::now();
            frontend.send(json!({"type": "RequestAppInfo"}));
            frontend.read_until("the backend still answering", |replies| has_type(replies, "AppInfo"));
            if std::env::var_os("PROTOCOL_FUZZ_TRACE").is_some() {
                eprintln!("fuzz {sent} checkpoint {:?}", asked.elapsed());
            }
        }
    }
    let requests = lichess.requests();
    let distinct = requests.iter().map(|request| request.split('?').next().unwrap_or_default()).collect::<std::collections::BTreeSet<_>>();
    println!("protocol fuzz: {count} messages from seed {seed} answered in {:?}; Lichess asked {} times at {} routes",
             started.elapsed(), requests.len(), distinct.len());
    println!("protocol fuzz: signed in again {sign_ins} times");
    drop((frontend, lichess));
}

/// A sleep the backend reads from the kernel's uptime, as on the tablet,
/// rather than from SimulateSleep's test hook. With REAL_UPTIME=1, and
/// /proc/uptime bind-mounted to a writable file in a private mount
/// namespace, this keeps the file at the time since boot, and SimulateSleep
/// moves it forward instead of reaching the backend:
///   printf '%015.2f 0000000000.00\n' "$(cut -d' ' -f1 /proc/uptime)" > /tmp/uptime
///   unshare -m sh -c 'mount --bind /tmp/uptime /proc/uptime &&
///     REAL_UPTIME=1 cargo test --features transport,test-endpoint --test appload_router'
/// (ROUTER_SOAK and ROUTER_SOAK_SLEEP=1 run the soak that way.) Only the
/// boot clock moves: the kernel's boot-time timer, which ends a quiet wait
/// at the wake, fires only after a real suspend, so the scenarios run are
/// those whose wake the backend sees by a line arriving.
mod real_uptime {
    use std::io::{Seek, Write};
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::sync::OnceLock;
    use std::time::{Duration, Instant};

    static SLEPT_MS: AtomicU64 = AtomicU64::new(0);
    static BASE: OnceLock<(Instant, f64)> = OnceLock::new();

    pub fn active() -> bool {
        BASE.get().is_some()
    }

    /// Starts keeping the file, if REAL_UPTIME=1.
    pub fn start() -> bool {
        if std::env::var("REAL_UPTIME").as_deref() != Ok("1") {
            return false;
        }
        let text = std::fs::read_to_string("/proc/uptime").unwrap();
        let since_boot: f64 = text.split_whitespace().next().and_then(|uptime| uptime.parse().ok()).expect("an uptime");
        BASE.set((Instant::now(), since_boot)).unwrap();
        let mut file = std::fs::OpenOptions::new().write(true).open("/proc/uptime")
            .expect("REAL_UPTIME needs /proc/uptime bind-mounted to a writable file");
        std::thread::spawn(move || loop {
            write(&mut file);
            std::thread::sleep(Duration::from_millis(5));
        });
        true
    }

    // The same length each time, written in place: a reader sees one whole
    // line, old or new.
    fn write(file: &mut std::fs::File) {
        let (at, since_boot) = *BASE.get().unwrap();
        let uptime = since_boot + at.elapsed().as_secs_f64() + SLEPT_MS.load(Ordering::SeqCst) as f64 / 1000.0;
        file.seek(std::io::SeekFrom::Start(0)).unwrap();
        file.write_all(format!("{uptime:015.2} 0000000000.00\n").as_bytes()).unwrap();
    }

    /// Moves the uptime forward, and lets the file show it.
    pub fn sleep(duration: Duration) {
        SLEPT_MS.fetch_add(u64::try_from(duration.as_millis()).unwrap(), Ordering::SeqCst);
        std::thread::sleep(Duration::from_millis(20));
    }
}
