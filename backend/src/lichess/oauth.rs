//! Lichess OAuth2 authorization-code flow with PKCE, driven entirely from this
//! device with no server of our own.
//!
//! The reMarkable has no web browser, so the user can't complete a consent
//! screen on the tablet itself. Instead we bind a one-shot HTTP listener on the
//! tablet's own Wi-Fi address, put that address in `redirect_uri`, and show the
//! authorize URL as a QR code. The user scans it with a phone, approves on
//! lichess.org, and Lichess redirects the *phone* back to the tablet over the
//! local network, delivering the code. PKCE means the code alone is useless to
//! anyone who intercepts it -- the verifier never leaves this process.
//!
//! Lichess accepts a plain-http redirect to a non-loopback host: lila only
//! flags it (`RedirectUri.insecure` -> a "Does not use a secure connection"
//! notice on the consent screen), it does not reject it. That notice is
//! expected here and is why the sign-in screen says the hop stays on the
//! local network.
//!
//! Alternatives considered: (1) a device-code flow like `gh auth login` -- the
//! best UX by far, but Lichess implements no device authorization grant, so
//! there is nothing to talk to; (2) a hosted relay that catches the redirect
//! and shows a short code to type on the tablet -- works across networks
//! instead of requiring one Wi-Fi, and PKCE keeps the relay unable to spend the
//! code, but it means running and trusting a server for a local-only app.

use super::client::{rate_limit_error, service_wait_error, LICHESS_USER_AGENT};
use anyhow::{anyhow, bail, Context, Result};
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use futures_util::{stream::FuturesUnordered, StreamExt};
use sha2::{Digest, Sha256};
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};

/// Lichess requires no app registration -- any `client_id` works and is shown
/// verbatim on the consent screen, so this is user-facing text, not a secret.
pub const CLIENT_ID: &str = "remarkable-lichess";

/// Exactly the scopes this app uses, matching what the old paste-a-token screen
/// told people to tick by hand.
pub const SCOPES: [&str; 4] = [
    "board:play",
    "challenge:read",
    "challenge:write",
    "preference:read",
];

/// How long a displayed QR stays valid before the listener gives up. Long
/// enough to find a phone and log into Lichess on it, short enough that a
/// forgotten sign-in screen doesn't hold a port open indefinitely.
pub const LOGIN_TIMEOUT: Duration = Duration::from_secs(300);
// The whole trade of a sign-in code for a token, connecting included.
pub const TOKEN_EXCHANGE_TIMEOUT: Duration = Duration::from_secs(20);

const CALLBACK_READ_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_CALLBACK_CONNECTIONS: usize = 4;
const MAX_REQUEST_BYTES: usize = 8192;
/// How long the listener waits after a failed accept before the next.
const CALLBACK_ACCEPT_RETRY: Duration = Duration::from_millis(100);
/// How long an answered connection may keep sending before it is closed.
const CALLBACK_DRAIN_TIMEOUT: Duration = Duration::from_secs(2);
/// Answered connections drained at once. More are closed at once, so a
/// flood of visits on the network cannot pile up open sockets.
static CALLBACK_DRAINS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(8);

pub struct PendingLogin {
    pub authorize_url: String,
    redirect_uri: String,
    state: String,
    verifier: String,
    listener: TcpListener,
}

/// Binds the callback listener and builds the URL to display. Fails when the
/// tablet has no routable address, which is the one precondition the user has
/// to fix themselves (connect to Wi-Fi) before any of this can work.
pub async fn begin(base_url: &str) -> Result<PendingLogin> {
    let ip = lan_address()
        .ok_or_else(|| anyhow!("this reMarkable isn't on a Wi-Fi network yet"))?;
    // Port 0 lets the OS pick a free one; binding to 0.0.0.0 (not `ip`) so the
    // callback still arrives if the interface address changes between now and
    // the redirect.
    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, 0))
        .await
        .context("couldn't open a local port for the sign-in callback")?;
    let port = listener
        .local_addr()
        .context("couldn't read the callback port")?
        .port();
    let verifier = random_secret()?;
    let state = random_secret()?;
    let redirect_uri = format!("http://{ip}:{port}/");
    let authorize_url = authorize_url(
        base_url,
        &redirect_uri,
        &state,
        &code_challenge(&verifier),
    );
    Ok(PendingLogin {
        authorize_url,
        redirect_uri,
        state,
        verifier,
        listener,
    })
}

impl PendingLogin {
    /// Waits for the phone's redirect, then trades the code for a token.
    pub async fn complete(&self, base_url: &str) -> Result<String> {
        let code = self.wait_for_code().await?;
        exchange_code(base_url, &self.redirect_uri, &self.verifier, &code).await
    }

    /// The trade of a code from `wait_for_code` for a token, owning what it
    /// needs, so it can run on after this attempt is dropped: Lichess may
    /// issue the token however the attempt ends.
    pub fn exchange(&self, base_url: &str, code: String) -> impl std::future::Future<Output = Result<String>> + Send + 'static {
        let (base_url, redirect_uri, verifier) = (base_url.to_owned(), self.redirect_uri.clone(), self.verifier.clone());
        async move { exchange_code(&base_url, &redirect_uri, &verifier, &code).await }
    }

    /// Waits for the phone's redirect and returns its code.
    pub async fn wait_for_code(&self) -> Result<String> {
        // Serial reads wait behind browser preconnects. Spawned readers need cleanup on cancellation.
        let mut requests = FuturesUnordered::new();
        loop {
            let (stream, target) = tokio::select! {
                Some(request) = requests.next(), if !requests.is_empty() => request,
                incoming = self.listener.accept(), if requests.len() < MAX_CALLBACK_CONNECTIONS => {
                    // accept(2) reports a failed connection's own error, or
                    // a short fd shortage, and the listener goes on: one
                    // phone connection dropping is no reason to rescan.
                    let mut stream = match incoming {
                        Ok((stream, _)) => stream,
                        Err(error) => {
                            log::warn!("sign-in callback connection failed: {error}");
                            tokio::time::sleep(CALLBACK_ACCEPT_RETRY).await;
                            continue;
                        }
                    };
                    requests.push(async move {
                        let target = read_request_target(&mut stream).await;
                        (stream, target)
                    });
                    continue;
                }
            };
            let Some(target) = target else {
                respond(stream, "400 Bad Request", "Bad request.").await;
                continue;
            };
            match callback_outcome(&target, &self.state) {
                CallbackOutcome::Code(code) => {
                    respond(
                        stream,
                        "200 OK",
                        "You can close this tab and go back to your reMarkable to finish signing in.",
                    )
                    .await;
                    return Ok(code);
                }
                CallbackOutcome::Denied(reason) => {
                    respond(stream, "200 OK", "Sign-in was cancelled.").await;
                    bail!("{reason}");
                }
                CallbackOutcome::NotTheCallback => {
                    respond(stream, "404 Not Found", "Nothing here.").await;
                }
            }
        }
    }
}

enum CallbackOutcome {
    Code(String),
    Denied(String),
    NotTheCallback,
}

fn callback_outcome(target: &str, expected_state: &str) -> CallbackOutcome {
    let Some(("/", query)) = target.split_once('?') else {
        return CallbackOutcome::NotTheCallback;
    };
    let (mut state, mut code, mut error, mut description) = (None, None, None, None);
    for (key, value) in form_urlencoded::parse(query.as_bytes()) {
        let parameter = match key.as_ref() {
            "state" => &mut state,
            "code" => &mut code,
            "error" => &mut error,
            "error_description" => &mut description,
            _ => continue,
        };
        if parameter.replace(value).is_some() {
            return CallbackOutcome::NotTheCallback;
        }
    }
    // Both aborting on a mismatch and honoring errors before checking state let an unrelated redirect end this attempt.
    if state.as_deref() != Some(expected_state) {
        return CallbackOutcome::NotTheCallback;
    }
    match (code, error) {
        (Some(code), None) if !code.is_empty() => CallbackOutcome::Code(code.into_owned()),
        (None, Some(error)) if !error.is_empty() => {
            let reason = description.as_deref().filter(|value| !value.is_empty()).unwrap_or(&error);
            CallbackOutcome::Denied(format!("Lichess declined the sign-in: {reason}"))
        }
        _ => CallbackOutcome::NotTheCallback,
    }
}

/// The trade, ended by the wake timer once its wait has passed: reqwest's
/// own timeout stands still while the tablet sleeps.
async fn exchange_code(
    base_url: &str,
    redirect_uri: &str,
    verifier: &str,
    code: &str,
) -> Result<String> {
    let mut exchange = std::pin::pin!(exchange_code_unbounded(base_url, redirect_uri, verifier, code));
    if let Ok(result) = crate::wake_timer::timeout(TOKEN_EXCHANGE_TIMEOUT, exchange.as_mut()).await {
        return result;
    }
    // At a wake past the wait, the timer and a reply that came just before
    // the sleep are ready together, and the connection's own task may not
    // have read the reply yet. A token Lichess minted is lost for good if
    // dropped here, so the reply gets a moment awake to be read.
    tokio::time::timeout(EXCHANGE_WAKE_GRACE, exchange).await
        .unwrap_or_else(|_| Err(super::client::BodyTimeout).context("Lichess didn't answer in time. Try again."))
}

/// How long the trade may still finish once its wait has passed.
const EXCHANGE_WAKE_GRACE: Duration = Duration::from_secs(1);

async fn exchange_code_unbounded(
    base_url: &str,
    redirect_uri: &str,
    verifier: &str,
    code: &str,
) -> Result<String> {
    // Keep the proof at the configured endpoint. Following a redirect can
    // replay the form, and stripping auth headers leaves that form intact.
    let http = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .timeout(TOKEN_EXCHANGE_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .user_agent(LICHESS_USER_AGENT)
        .build()
        .expect("reqwest client with a timeout always builds");
    let response = http
        .post(format!("{base_url}/api/token"))
        .form(&[
            ("grant_type", "authorization_code"),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirect_uri),
            ("client_id", CLIENT_ID),
        ])
        .send()
        .await
        .context("couldn't reach Lichess to finish signing in")?;
    if response.status().is_redirection() {
        bail!("Lichess redirected the sign-in request. Try again.");
    }
    if response.status() == reqwest::StatusCode::TOO_MANY_REQUESTS {
        return Err(rate_limit_error("exchange_code", &response));
    }
    if let Some(error) = service_wait_error("exchange_code", &response) {
        return Err(error);
    }
    if !response.status().is_success() {
        let status = response.status();
        // A server fault is no verdict on the sign-in, and its body is not a
        // reason to show the player.
        if status.is_server_error() {
            bail!("Lichess is having trouble. Try again shortly.");
        }
        let body = response.text().await.unwrap_or_default();
        let reason = serde_json::from_str::<serde_json::Value>(&body)
            .ok()
            .and_then(|v| {
                v.get("error_description")
                    .or_else(|| v.get("error"))
                    .and_then(|e| e.as_str())
                    .map(str::to_owned)
            })
            .unwrap_or_else(|| format!("HTTP {}", status.as_u16()));
        bail!("Lichess rejected the sign-in: {reason}");
    }
    let body: serde_json::Value = response
        .json()
        .await
        .context("Lichess sent an unreadable sign-in reply")?;
    body.get("access_token")
        .and_then(|t| t.as_str())
        .filter(|t| !t.is_empty())
        .map(str::to_owned)
        .ok_or_else(|| anyhow!("Lichess sent no access token"))
}

fn authorize_url(base_url: &str, redirect_uri: &str, state: &str, challenge: &str) -> String {
    format!(
        "{base_url}/oauth?response_type=code&client_id={}&redirect_uri={}&scope={}&code_challenge_method=S256&code_challenge={}&state={}",
        encode(CLIENT_ID),
        encode(redirect_uri),
        encode(&SCOPES.join(" ")),
        encode(challenge),
        encode(state),
    )
}

fn code_challenge(verifier: &str) -> String {
    URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

/// 32 bytes, the size RFC 7636 recommends for a code verifier; the CSRF `state`
/// reuses it since it wants the same unguessability.
fn random_secret() -> Result<String> {
    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|e| anyhow!("no system randomness available: {e}"))?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}

/// A connected UDP socket sends nothing -- it just makes the kernel resolve
/// which interface would carry traffic to that address, which is the only
/// portable way to learn our own LAN address without pulling in a libc
/// `getifaddrs` binding or parsing `/proc/net/route`.
fn lan_address() -> Option<IpAddr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect(("1.1.1.1", 80)).ok()?;
    let ip = socket.local_addr().ok()?.ip();
    (!ip.is_loopback() && !ip.is_unspecified()).then_some(ip)
}

async fn read_request_target(stream: impl AsyncRead + Unpin) -> Option<String> {
    let mut reader = BufReader::new(stream.take(MAX_REQUEST_BYTES as u64));
    let mut line = Vec::new();
    // One timer for the whole request line: a timer per read would restart
    // with each fragment a slow sender trickles in. Only the request line is
    // read; a full HTTP parser would also wait for headers this has no use for.
    tokio::time::timeout(CALLBACK_READ_TIMEOUT, reader.read_until(b'\n', &mut line))
        .await
        .ok()?
        .ok()?;
    let line = std::str::from_utf8(line.strip_suffix(b"\n")?).ok()?;
    let mut parts = line.split_ascii_whitespace();
    match (parts.next(), parts.next(), parts.next(), parts.next()) {
        (Some("GET"), Some(target), Some("HTTP/1.0" | "HTTP/1.1"), None) => Some(target.to_owned()),
        _ => None,
    }
}

async fn respond(mut stream: TcpStream, status: &str, message: &str) {
    let body = format!(
        "<!doctype html><meta name=viewport content=\"width=device-width,initial-scale=1\">\
         <title>Lichess for reMarkable</title>\
         <body style=\"font:16px/1.5 system-ui;margin:3rem;text-align:center\">{message}</body>"
    );
    let response = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(response.as_bytes()).await;
    let _ = stream.flush().await;
    // Only the request line has been read. Closing with the headers still
    // unread makes the kernel reset the connection, and the phone can lose
    // the page. Half-close, then drain what the browser still sends, without
    // holding up the sign-in.
    let _ = stream.shutdown().await;
    let Ok(permit) = CALLBACK_DRAINS.try_acquire() else { return };
    tokio::spawn(async move {
        let _permit = permit;
        let mut sink = [0; 4096];
        let _ = tokio::time::timeout(CALLBACK_DRAIN_TIMEOUT, async {
            while let Ok(1..) = stream.read(&mut sink).await {}
        })
        .await;
    });
}

fn encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(byte as char)
            }
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use wiremock::matchers::{header, method, path};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    #[tokio::test]
    async fn token_exchange_stays_on_the_configured_endpoint() {
        let server = MockServer::start().await;
        let redirected = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token"))
            .respond_with(ResponseTemplate::new(307)
                .insert_header("Location", redirected.uri().as_str())
                .set_body_json(serde_json::json!({"error": "fixture-code fixture-verifier"})))
            .mount(&server)
            .await;
        Mock::given(method("POST"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"access_token": "fixture-token"})))
            .mount(&redirected)
            .await;

        let result = exchange_code(&server.uri(), "http://127.0.0.1/", "fixture-verifier", "fixture-code").await;
        assert!(redirected.received_requests().await.unwrap().is_empty());
        let error = result.expect_err("a redirect cannot complete sign-in").to_string();
        assert!(error.contains("redirected"));
        assert!(!error.contains("fixture-code") && !error.contains("fixture-verifier"));
    }

    #[tokio::test]
    async fn token_exchange_identifies_remarkable_lichess() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token"))
            .and(header("User-Agent", "remarkable-lichess"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({"access_token": "fixture-token"})))
            .mount(&server)
            .await;
        let result = exchange_code(&server.uri(), "http://127.0.0.1/", "fixture-verifier", "fixture-code").await;
        assert_eq!(result.unwrap(), "fixture-token");
    }

    #[test]
    fn code_challenge_matches_rfc7636_example() {
        // The verifier/challenge pair published in RFC 7636 appendix B, so this
        // pins our S256 derivation against the spec, not against ourselves.
        assert_eq!(
            code_challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
    }

    #[test]
    fn random_secrets_differ_and_are_url_safe() {
        let a = random_secret().unwrap();
        let b = random_secret().unwrap();
        assert_ne!(a, b);
        assert!(a.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    }

    #[test]
    fn authorize_url_percent_encodes_redirect_and_scopes() {
        let url = authorize_url(
            "https://lichess.org",
            "http://192.168.1.7:41234/",
            "state-value",
            "challenge-value",
        );
        assert!(url.starts_with("https://lichess.org/oauth?response_type=code"));
        assert!(url.contains("redirect_uri=http%3A%2F%2F192.168.1.7%3A41234%2F"));
        assert!(url.contains("scope=board%3Aplay%20challenge%3Aread%20challenge%3Awrite%20preference%3Aread"));
        assert!(url.contains("code_challenge_method=S256"));
        assert!(url.contains("code_challenge=challenge-value"));
        assert!(url.contains("state=state-value"));
    }

    #[test]
    fn callback_accepts_a_matching_state() {
        match callback_outcome("/?code=abc123&state=expected", "expected") {
            CallbackOutcome::Code(code) => assert_eq!(code, "abc123"),
            _ => panic!("expected a code"),
        }
    }

    #[test]
    fn callback_ignores_unrelated_requests() {
        for target in [
            "/favicon.ico",
            "/favicon.ico?code=abc123&state=expected",
            "/?code=abc123",
            "/?code=abc123&state=previous-attempt",
            "/?error=access_denied",
            "/?error=access_denied&state=previous-attempt",
            "/?code=abc123&state=expected&state=previous-attempt",
            "/?code=first&code=second&state=expected",
            "/?error=first&error=second&state=expected",
            "/?code=abc123&error=access_denied&state=expected",
            "/?code=&state=expected",
            "/?error=&state=expected",
            "/?state=expected",
        ] {
            assert!(
                matches!(callback_outcome(target, "expected"), CallbackOutcome::NotTheCallback),
                "unexpected callback outcome for {target}",
            );
        }
    }

    #[test]
    fn callback_reports_a_declined_authorization() {
        match callback_outcome(
            "/?error=access_denied&error_description=Access+denied&state=expected",
            "expected",
        ) {
            CallbackOutcome::Denied(reason) => {
                assert_eq!(reason, "Lichess declined the sign-in: Access denied");
            }
            _ => panic!("expected a denial"),
        }
    }

    #[test]
    fn callback_handles_non_ascii_query_text() {
        // A broken escape is kept as written, as form decoding does.
        match callback_outcome("/?code=abc123&state=%✓", "%✓") {
            CallbackOutcome::Code(code) => assert_eq!(code, "abc123"),
            _ => panic!("expected the code for the state as written"),
        }
        assert!(matches!(callback_outcome("/?code=abc123&state=%✓", "expected"), CallbackOutcome::NotTheCallback));
        match callback_outcome("/?code=%C3%A9t%C3%A9%E2%9C%93&state=expected", "expected") {
            CallbackOutcome::Code(code) => assert_eq!(code, "été✓"),
            _ => panic!("expected the decoded code"),
        }
        match callback_outcome("/?code=caf\u{e9}&state=expected", "expected") {
            CallbackOutcome::Code(code) => assert_eq!(code, "café"),
            _ => panic!("expected the raw non-ASCII code"),
        }
    }

    #[test]
    fn callback_decodes_form_encoding() {
        match callback_outcome("/?code=abc%2B123+suffix&state=expected", "expected") {
            CallbackOutcome::Code(code) => assert_eq!(code, "abc+123 suffix"),
            _ => panic!("expected a decoded code"),
        }
    }

    #[tokio::test]
    async fn callback_reader_requires_a_complete_get_request_line() {
        for invalid in [
            "GET /callback",
            "GET /callback HTTP/1.1",
            "GET /callback\r\n",
            "GET /callback HTTP/1.1 extra\r\n",
            "POST /callback HTTP/1.1\r\n",
        ] {
            assert_eq!(read_request_target(invalid.as_bytes()).await, None, "{invalid:?}");
        }
        for valid in ["GET /callback HTTP/1.1\r\n", "GET /callback HTTP/1.0\n"] {
            assert_eq!(
                read_request_target(valid.as_bytes()).await.as_deref(),
                Some("/callback"),
            );
        }
    }

    #[tokio::test]
    async fn callback_reader_caps_the_request_line() {
        let path = "a".repeat(MAX_REQUEST_BYTES - "GET / HTTP/1.1\r\n".len());
        let at_limit = format!("GET /{path} HTTP/1.1\r\n");
        let past_limit = format!("GET /{path}a HTTP/1.1\r\n");

        assert_eq!(
            read_request_target(at_limit.as_bytes()).await.unwrap().len(),
            path.len() + 1,
        );
        assert_eq!(read_request_target(past_limit.as_bytes()).await, None);
    }

    #[tokio::test(start_paused = true)]
    async fn callback_reader_deadline_spans_all_fragments() {
        let (mut sender, receiver) = tokio::io::duplex(64);
        let (target, ()) = tokio::join!(read_request_target(receiver), async {
            sender.write_all(b"GET /callback ").await.unwrap();
            tokio::time::sleep(Duration::from_secs(6)).await;
            sender.write_all(b"HTTP/1.1").await.unwrap();
            tokio::time::sleep(Duration::from_secs(6)).await;
            let _ = sender.write_all(b"\r\n").await;
        });

        assert_eq!(target, None);
    }

    #[tokio::test]
    async fn exchange_code_returns_the_access_token() {
        use wiremock::matchers::{body_string_contains, method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token"))
            .and(body_string_contains("grant_type=authorization_code"))
            .and(body_string_contains("code_verifier=the-verifier"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "access_token": "lip_granted",
                "token_type": "Bearer"
            })))
            .mount(&server)
            .await;

        let token = exchange_code(&server.uri(), "http://192.168.1.7:41234/", "the-verifier", "the-code")
            .await
            .unwrap();
        assert_eq!(token, "lip_granted");
    }

    #[tokio::test]
    async fn a_live_callback_survives_unrelated_and_long_requests_and_yields_a_token() {
        use wiremock::matchers::{body_string_contains, method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token"))
            .and(body_string_contains("code=the-code"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({
                "access_token": "lip_granted"
            })))
            .expect(1)
            .mount(&server)
            .await;

        let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let pending = PendingLogin {
            authorize_url: String::new(),
            redirect_uri: format!("http://127.0.0.1:{port}/"),
            state: "current-attempt".into(),
            verifier: "the-verifier".into(),
            listener,
        };

        let browser = tokio::spawn(async move {
            let _preconnect = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            for (request_line, status) in [
                ("POST /?code=the-code&state=current-attempt HTTP/1.1", "400 Bad Request"),
                ("GET /favicon.ico HTTP/1.1", "404 Not Found"),
                ("GET /?error=access_denied&state=previous-attempt HTTP/1.1", "404 Not Found"),
                ("GET /?code=old-code&state=previous-attempt HTTP/1.1", "404 Not Found"),
                ("GET /?code=the-code&state=current-attempt HTTP/1.1", "200 OK"),
            ] {
                let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
                // Only the request line is read: headers left over, like a
                // phone's long cookie line, must not cost the page.
                let filler = "a".repeat(64 * 1024);
                stream
                    .write_all(format!("{request_line}\r\nHost: x\r\nX-Filler: {filler}\r\n\r\n").as_bytes())
                    .await
                    .unwrap();
                let mut reply = Vec::new();
                stream.read_to_end(&mut reply).await.unwrap();
                assert!(String::from_utf8_lossy(&reply).starts_with(&format!("HTTP/1.1 {status}\r\n")));
            }
        });

        let token = tokio::time::timeout(Duration::from_secs(5), pending.complete(&server.uri()))
            .await
            .expect("callback should finish")
            .unwrap();
        tokio::time::timeout(Duration::from_secs(5), browser)
            .await
            .expect("browser should receive its replies")
            .unwrap();
        assert_eq!(token, "lip_granted");
    }

    #[tokio::test]
    async fn exchange_code_surfaces_a_rejection_reason() {
        use wiremock::matchers::{method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/api/token"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({
                "error": "invalid_grant",
                "error_description": "Authorization code expired"
            })))
            .mount(&server)
            .await;

        let error = exchange_code(&server.uri(), "http://192.168.1.7:41234/", "v", "c")
            .await
            .unwrap_err()
            .to_string();
        assert!(error.contains("Authorization code expired"), "got: {error}");
    }

    #[tokio::test]
    async fn exchange_code_calls_a_server_fault_trouble_not_a_rejection() {
        for status in [500u16, 502, 503] {
            let server = MockServer::start().await;
            Mock::given(method("POST"))
                .and(path("/api/token"))
                .respond_with(ResponseTemplate::new(status)
                    .set_body_json(serde_json::json!({"error_description": "fixture-verifier fixture-code"})))
                .expect(1).mount(&server).await;
            let error = exchange_code(&server.uri(), "http://127.0.0.1/", "fixture-verifier", "fixture-code")
                .await.unwrap_err();
            assert_eq!(error.to_string(), "Lichess is having trouble. Try again shortly.", "HTTP {status}");
        }
        let server = MockServer::start().await;
        Mock::given(method("POST")).and(path("/api/token"))
            .respond_with(ResponseTemplate::new(400).set_body_string("")).expect(1).mount(&server).await;
        let error = exchange_code(&server.uri(), "http://127.0.0.1/", "v", "c").await.unwrap_err();
        assert_eq!(error.to_string(), "Lichess rejected the sign-in: HTTP 400");
    }

    #[tokio::test]
    async fn exchange_code_preserves_the_retry_hint_without_the_echoed_form() {
        for status in [reqwest::StatusCode::TOO_MANY_REQUESTS, reqwest::StatusCode::SERVICE_UNAVAILABLE] {
            let server = MockServer::start().await;
            Mock::given(method("POST"))
                .and(path("/api/token"))
                .respond_with(ResponseTemplate::new(status.as_u16())
                    .insert_header("Date", "Sun, 06 Nov 1994 08:49:37 GMT")
                    .insert_header("Retry-After", "Sun, 06 Nov 1994 08:52:37 GMT")
                    .set_body_json(serde_json::json!({"error_description": "fixture-verifier fixture-code"})))
                .expect(1).mount(&server).await;
            let error = exchange_code(&server.uri(), "http://127.0.0.1/", "fixture-verifier", "fixture-code")
                .await.unwrap_err();
            assert_eq!(crate::lichess::client::http_retry_after(&error, status), Some(Duration::from_secs(180)));
            let message = format!("{error:#}");
            assert!(!message.contains("fixture-verifier") && !message.contains("fixture-code"));
        }
    }
}
