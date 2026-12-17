//! A stand-in for lichess.org that the router harness controls line by line.
//!
//! wiremock answers with whole bodies, but the Board API is built on NDJSON
//! streams that stay open while the game goes on. This server keeps each
//! stream open and writes a line only when the scenario pushes one, so a test
//! can make a move, see the POST, and only then send the opponent's reply.
//! Requests are logged in arrival order, as is a client hanging up a stream
//! ("CLOSED METHOD /path"); unknown routes get a 404. Stream paths are GETs
//! unless they start with a method ("POST /api/board/seek"). A held route
//! answers only once released, as a slow Lichess would; a hung-up one never.

use std::collections::{HashMap, HashSet};
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;

#[derive(Default)]
struct State {
    /// "METHOD /path?query", in arrival order.
    requests: Vec<String>,
    /// "METHOD /path" to (status, body, header lines including content-type).
    routes: HashMap<String, (u16, String, String)>,
    /// Stream paths ("GET /path") to the writer of the open connection, if any.
    streams: HashMap<String, Option<mpsc::UnboundedSender<String>>>,
    /// Stream paths whose head names a type other than NDJSON.
    stream_types: HashMap<String, String>,
    /// Routes ("METHOD /path") that answer only once released: a slow reply.
    held: HashSet<String>,
    /// Routes whose next request alone is held, until `release`.
    hold_next: HashSet<String>,
    /// Routes with a request held by `hold_next`.
    held_one: HashSet<String>,
    /// Streams whose answer waits until `release`; `hold` leaves streams be.
    held_streams: HashSet<String>,
    /// Routes ("METHOD /path") that close the connection unanswered.
    hung_up: HashSet<String>,
    /// Streams to end without their last chunk, as a dropped connection.
    cut_streams: HashSet<String>,
    /// "METHOD /path?query" to the body it carried, for requests that had one.
    bodies: Vec<(String, String)>,
}

/// The newest mock's state, for a timed-out scenario to print its requests.
static LATEST: Mutex<Option<std::sync::Weak<Mutex<State>>>> = Mutex::new(None);

/// The requests the newest mock has seen, or none if it is gone.
pub fn latest_requests() -> Vec<String> {
    let latest = LATEST.lock().unwrap().as_ref().and_then(std::sync::Weak::upgrade);
    latest.map(|state| state.lock().unwrap().requests.clone()).unwrap_or_default()
}

pub struct MockLichess {
    // Serves the connections; dropped with the mock.
    _runtime: tokio::runtime::Runtime,
    address: SocketAddr,
    state: Arc<Mutex<State>>,
}

impl MockLichess {
    pub fn start() -> Self {
        let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().unwrap();
        let listener = runtime.block_on(TcpListener::bind("127.0.0.1:0")).unwrap();
        let address = listener.local_addr().unwrap();
        let state = Arc::new(Mutex::new(State::default()));
        *LATEST.lock().unwrap() = Some(Arc::downgrade(&state));
        let accepted = state.clone();
        runtime.spawn(async move {
            while let Ok((socket, _)) = listener.accept().await {
                tokio::spawn(serve(socket, accepted.clone()));
            }
        });
        Self { _runtime: runtime, address, state }
    }

    pub fn url(&self) -> String {
        format!("http://{}", self.address)
    }

    pub fn route(&self, method_and_path: &str, status: u16, body: serde_json::Value) {
        self.route_with_headers(method_and_path, status, body, &[]);
    }

    pub fn route_with_headers(&self, method_and_path: &str, status: u16, body: serde_json::Value, headers: &[(&str, &str)]) {
        let mut all = vec![("content-type", "application/json")];
        all.extend_from_slice(headers);
        self.route_raw(method_and_path, status, body.to_string(), &all);
    }

    /// A route with any body; `headers` should name its content-type.
    pub fn route_raw(&self, method_and_path: &str, status: u16, body: String, headers: &[(&str, &str)]) {
        let headers = headers.iter().map(|(name, value)| format!("{name}: {value}\r\n")).collect();
        self.state.lock().unwrap().routes.insert(method_and_path.to_owned(), (status, body, headers));
    }

    pub fn stream(&self, path: &str) {
        self.state.lock().unwrap().streams.insert(stream_key(path), None);
    }

    /// A stream whose head names `content_type`: a slow answer of that type.
    pub fn stream_as(&self, path: &str, content_type: &str) {
        let mut state = self.state.lock().unwrap();
        state.streams.insert(stream_key(path), None);
        state.stream_types.insert(stream_key(path), content_type.to_owned());
    }

    /// Writes one NDJSON line to the open stream, waiting for the router to open it.
    pub fn push(&self, path: &str, line: serde_json::Value) {
        self.push_raw(path, &line.to_string());
    }

    /// Writes a raw line, such as the blank keepalive Lichess sends.
    pub fn push_raw(&self, path: &str, line: &str) {
        let key = stream_key(path);
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            let writer = self.state.lock().unwrap().streams.get(&key).cloned().flatten();
            if let Some(writer) = writer {
                if writer.send(format!("{line}\n")).is_ok() {
                    return;
                }
            }
            assert!(Instant::now() < deadline, "the router never opened {path}; requests: {:#?}", self.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// Ends the open stream, as Lichess does when a game is over. Waits for
    /// the router to open it: a request is logged before its stream is.
    pub fn close(&self, path: &str) {
        let key = stream_key(path);
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            if let Some(slot @ Some(_)) = self.state.lock().unwrap().streams.get_mut(&key) {
                *slot = None;
                return;
            }
            assert!(Instant::now() < deadline, "the router never opened {path}; requests: {:#?}", self.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// Drops the open stream's connection mid-body, as a lost network would:
    /// unlike `close`, without the chunk that ends the body.
    pub fn cut(&self, path: &str) {
        self.state.lock().unwrap().cut_streams.insert(stream_key(path));
        self.close(path);
    }

    /// Ends the open stream and answers the path as a plain route from now on.
    pub fn end_stream(&self, path: &str, status: u16, body: serde_json::Value) {
        let key = stream_key(path);
        let mut state = self.state.lock().unwrap();
        state.streams.remove(&key);
        state.stream_types.remove(&key);
        state.routes.insert(key, (status, body.to_string(), "content-type: application/json\r\n".to_owned()));
    }

    /// Holds back the answer to a route until `release`, as a slow Lichess would.
    pub fn hold(&self, method_and_path: &str) {
        self.state.lock().unwrap().held.insert(method_and_path.to_owned());
    }

    /// Whether a client holds the stream open: its headers are on their way.
    pub fn stream_open(&self, path: &str) -> bool {
        self.state.lock().unwrap().streams.get(&stream_key(path)).is_some_and(Option::is_some)
    }

    /// Holds back a stream's headers, as a slow Lichess would, until `release`.
    pub fn hold_stream(&self, method_and_path: &str) {
        self.state.lock().unwrap().held_streams.insert(stream_key(method_and_path));
    }

    /// Holds back the answer to the route's next request alone, until
    /// `release`: later ones are answered as they come.
    pub fn hold_next(&self, method_and_path: &str) {
        self.state.lock().unwrap().hold_next.insert(method_and_path.to_owned());
    }

    /// Closes each request's connection unanswered, as a dropped network
    /// would once the request is out.
    pub fn hang_up(&self, method_and_path: &str) {
        self.state.lock().unwrap().hung_up.insert(method_and_path.to_owned());
    }

    /// Sends the held answer, as the route then stands.
    pub fn release(&self, method_and_path: &str) {
        let mut state = self.state.lock().unwrap();
        state.held.remove(method_and_path);
        state.hold_next.remove(method_and_path);
        state.held_one.remove(method_and_path);
        state.held_streams.remove(&stream_key(method_and_path));
    }

    pub fn requests(&self) -> Vec<String> {
        self.state.lock().unwrap().requests.clone()
    }

    /// The body of the latest request that had one, matched as `requests()` lists it.
    pub fn body_of(&self, request: &str) -> Option<String> {
        self.state.lock().unwrap().bodies.iter().rev()
            .find(|(sent, _)| sent == request).map(|(_, body)| body.clone())
    }

    /// Waits until a request starting with `prefix` has arrived.
    pub fn wait_for_request(&self, prefix: &str) {
        let deadline = Instant::now() + Duration::from_secs(15);
        while !self.requests().iter().any(|request| request.starts_with(prefix)) {
            assert!(Instant::now() < deadline, "no request for {prefix}; requests: {:#?}", self.requests());
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}

impl Drop for MockLichess {
    fn drop(&mut self) {
        // Close the streams first so their tasks end with the runtime.
        self.state.lock().unwrap().streams.clear();
    }
}

fn stream_key(path: &str) -> String {
    if path.contains(' ') { path.to_owned() } else { format!("GET {path}") }
}

async fn serve(socket: TcpStream, state: Arc<Mutex<State>>) {
    let mut reader = BufReader::new(socket);
    loop {
        let mut request_line = String::new();
        if reader.read_line(&mut request_line).await.unwrap_or(0) == 0 {
            return;
        }
        let mut parts = request_line.split_whitespace();
        let (Some(method), Some(target)) = (parts.next(), parts.next()) else { return };
        let (method, target) = (method.to_owned(), target.to_owned());
        let mut content_length = 0;
        loop {
            let mut header = String::new();
            if reader.read_line(&mut header).await.unwrap_or(0) == 0 {
                return;
            }
            let header = header.trim_end();
            if header.is_empty() {
                break;
            }
            if let Some((name, value)) = header.split_once(':') {
                if name.eq_ignore_ascii_case("content-length") {
                    content_length = value.trim().parse().unwrap_or(0);
                }
            }
        }
        let mut body = vec![0; content_length];
        if reader.read_exact(&mut body).await.is_err() {
            return;
        }
        let path = target.split('?').next().unwrap_or_default();
        let key = format!("{method} {path}");
        let (route, is_stream, held_alone) = {
            let mut state = state.lock().unwrap();
            let held_alone = state.hold_next.remove(&key);
            if held_alone {
                state.held_one.insert(key.clone());
            }
            state.requests.push(format!("{method} {target}"));
            if !body.is_empty() {
                state.bodies.push((format!("{method} {target}"), String::from_utf8_lossy(&body).into_owned()));
            }
            (state.routes.get(&key).cloned(), state.streams.contains_key(&key), held_alone)
        };
        if is_stream {
            stream(reader.into_inner(), &key, state).await;
            return;
        }
        let mut route = route;
        let still_held = |state: &State| state.held.contains(&key) || (held_alone && state.held_one.contains(&key));
        while still_held(&state.lock().unwrap()) {
            // A request given up while held is logged as closed, as a stream is.
            let gone = tokio::select! {
                read = reader.fill_buf() => matches!(read, Ok([]) | Err(_)),
                _ = tokio::time::sleep(Duration::from_millis(10)) => false,
            };
            if gone {
                state.lock().unwrap().requests.push(format!("CLOSED {key}"));
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
            route = state.lock().unwrap().routes.get(&key).cloned();
        }
        if state.lock().unwrap().hung_up.contains(&key) {
            return;
        }
        let (status, body, headers) = route.unwrap_or_else(|| {
            (404, r#"{"error":"Not found"}"#.to_owned(), "content-type: application/json\r\n".to_owned())
        });
        let response = format!(
            "HTTP/1.1 {status} {}\r\ncontent-length: {}\r\n{headers}\r\n{body}",
            if status < 400 { "OK" } else { "Error" },
            body.len(),
        );
        if reader.get_mut().write_all(response.as_bytes()).await.is_err() {
            return;
        }
    }
}

async fn stream(socket: TcpStream, key: &str, state: Arc<Mutex<State>>) {
    while state.lock().unwrap().held_streams.contains(key) {
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    let (writer, mut lines) = mpsc::unbounded_channel();
    let content_type = {
        let mut state = state.lock().unwrap();
        state.streams.insert(key.to_owned(), Some(writer));
        state.stream_types.get(key).cloned().unwrap_or_else(|| "application/x-ndjson".to_owned())
    };
    let (mut incoming, mut socket) = socket.into_split();
    let head = format!("HTTP/1.1 200 OK\r\ncontent-type: {content_type}\r\ntransfer-encoding: chunked\r\n\r\n");
    if socket.write_all(head.as_bytes()).await.is_err() {
        return;
    }
    let mut scratch = [0u8; 64];
    loop {
        tokio::select! {
            line = lines.recv() => {
                let Some(line) = line else { break };
                let chunk = format!("{:x}\r\n{line}\r\n", line.len());
                if socket.write_all(chunk.as_bytes()).await.is_err() {
                    return;
                }
            }
            read = incoming.read(&mut scratch) => {
                if matches!(read, Ok(0) | Err(_)) {
                    // Refuse lines before the close shows, so a push made
                    // after it waits for the next stream instead of being lost.
                    lines.close();
                    state.lock().unwrap().requests.push(format!("CLOSED {key}"));
                    return;
                }
            }
        }
    }
    if state.lock().unwrap().cut_streams.remove(key) {
        return;
    }
    let _ = socket.write_all(b"0\r\n\r\n").await;
}
