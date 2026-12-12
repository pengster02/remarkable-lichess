//! End-to-end scenarios for the AppLoad router while signed out.
//!
//! AppLoad's client reads its socket path from the first program argument and
//! keeps the socket private, so the router cannot be driven in-process. This
//! binary (harness = false) plays the tablet instead: it listens on a
//! SOCK_SEQPACKET socket, starts itself again as the real backend on that
//! socket, and speaks the wire protocol. Nothing here reaches the network:
//! without a saved token the router answers locally.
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

const CHILD_ENV: &str = "APPLOAD_ROUTER_TEST_CHILD";
const FRONTEND_TO_BACKEND: u32 = 1;
const BACKEND_TO_FRONTEND: u32 = 2;
const NEW_COORDINATOR: u32 = 0xFFFF_FFFE;

fn main() {
    if std::env::var_os(CHILD_ENV).is_some() {
        run_backend();
        return;
    }
    let started = Instant::now();
    signed_out_requests_are_answered_without_the_network();
    malformed_and_unknown_messages_get_an_error_and_the_backend_keeps_running();
    settings_survive_a_frontend_reload();
    a_closed_frontend_stops_the_backend_cleanly();
    println!("appload_router: 4 scenarios passed in {:?}", started.elapsed());
}

fn run_backend() {
    let config = PathBuf::from(std::env::var_os("REMARKABLE_LICHESS_CONFIG_DIR").expect("config dir"));
    let backend = LichessBackend::new(config.join("token"));
    let runtime = tokio::runtime::Builder::new_multi_thread().enable_all().build().unwrap();
    runtime.block_on(async move {
        let mut app = appload_client::AppLoad::new(backend).expect("connect to the test frontend");
        app.run().await.expect("AppLoad loop");
    });
}

/// The tablet's end of one backend process.
struct Frontend {
    socket: OwnedFd,
    child: Child,
    _dir: TempDir,
}

struct TempDir(PathBuf);

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

impl Frontend {
    fn start(name: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("appload-router-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("s");
        let listener = seqpacket_listener(&path);
        let child = Command::new(std::env::current_exe().unwrap())
            .arg(&path)
            .env(CHILD_ENV, "1")
            .env("REMARKABLE_LICHESS_CONFIG_DIR", &dir)
            .spawn()
            .expect("start the backend");
        let socket = accept_with_timeout(&listener, Duration::from_secs(20));
        Self { socket, child, _dir: TempDir(dir) }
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
        self.send_raw(FRONTEND_TO_BACKEND, &message.to_string());
    }

    /// Replies until `done` is satisfied, or panics after the deadline.
    fn read_until(&mut self, what: &str, mut done: impl FnMut(&[Value]) -> bool) -> Vec<Value> {
        let deadline = Instant::now() + Duration::from_secs(15);
        let mut replies = Vec::new();
        while !done(&replies) {
            self.assert_alive(what);
            let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                panic!("timed out waiting for {what}; replies so far: {replies:#?}");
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
            panic!("the backend exited ({status}) while waiting for {what}");
        }
    }
}

impl Drop for Frontend {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn has_type(replies: &[Value], kind: &str) -> bool {
    replies.iter().any(|reply| reply["type"] == kind)
}

fn answered(replies: &[Value], request_id: u64) -> bool {
    replies.iter().any(|reply| reply.to_string().contains(&format!("\"request_id\":{request_id}")))
}

fn signed_out_requests_are_answered_without_the_network() {
    let mut frontend = Frontend::start("signed-out");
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
    assert_eq!(by_id(23)["type"], "AnalysisFailed", "an unreadable position is refused");
    for reply in &replies {
        let text = reply.to_string();
        assert!(!text.contains("http://") && !text.contains("https://"), "no request URLs on screen: {text}");
    }

    // Requests that need no answer leave the backend running.
    frontend.send(json!({"type": "LeaveGame", "game_id": "abcd1234"}));
    frontend.send(json!({"type": "CancelLogin", "request_id": 30}));
    frontend.send(json!({"type": "RequestSettings"}));
    frontend.read_until("settings after unanswered requests", |replies| has_type(replies, "SettingsState"));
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
