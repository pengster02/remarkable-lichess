# remarkable-lichess

Play Lichess on a reMarkable tablet.

A [Lichess Board API](https://lichess.org/api#tag/Board) client built for
[AppLoad](https://github.com/asivery/rm-appload) on reMarkable e-ink devices —
QML frontend, Rust backend. Sign in by scanning a QR code, then play real rated
or casual games, review finished ones, and explore candidate lines, all on a
screen designed for paper rather than pixels.

<p align="center">
  <img src="docs/images/live-play.png" width="270" alt="A live rated game with player cards, clocks, a selected knight and its legal-move dots">
  <img src="docs/images/review.png" width="270" alt="Reviewing a finished game with a tappable score sheet">
  <img src="docs/images/settings.png" width="270" alt="Settings with a live board preview">
</p>

> **Status:** functional, but not a packaged release — you build and deploy it
> yourself. See [Build and deploy](#build-and-deploy-to-a-tablet). A final
> real-device pass for ghosting, latency, and Paper Pro Move orientation is
> still outstanding ([its checklist](docs/TABLET_CHECKLIST.md)). On a landscape surface (xochitl turns with a Type Folio)
> the live board and Review put the board beside the rest; that layout is
> checked only in the offscreen harness so far. Screenshots below come from the offscreen capture harness
> (`scripts/ui-screenshots.sh`) at the device's real 954×1696 canvas, with
> sample data.

---

## Contents

- [Screenshots](#screenshots)
- [Features](#features)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Run locally](#run-locally)
- [Build and deploy to a tablet](#build-and-deploy-to-a-tablet)
- [Validate changes](#validate-changes)
- [Repository layout](#repository-layout)
- [Designed for e-ink](#designed-for-e-ink)
- [Documentation](#documentation)
- [Credits and licenses](#credits-and-licenses)

---

## Screenshots

### Signing in

Scan the QR code with your phone and approve on lichess.org — an OAuth PKCE flow
that never asks you to type a token on a tablet keyboard. The redirect comes
straight back to the device over your local network. If you have no camera
handy, the full URL is one tap away, and a personal access token still works
as a fallback: its screen shows a second QR code that opens Lichess's token
page with the needed permissions already ticked. On later launches, a quiet startup screen checks the saved
sign-in first; the sign-in screen appears only when credentials are missing or
rejected. If the check fails because Lichess is unavailable, retry with the
saved sign-in or choose a different account.

| Scan to sign in | Token fallback |
| --- | --- |
| <img src="docs/images/sign-in.png" width="330" alt="Sign-in screen showing a QR code to scan and three numbered steps"> | <img src="docs/images/sign-in-token.png" width="330" alt="Token sign-in with a QR code for Lichess's token page, three steps, and the token field"> |

### Home and starting a game

Your ratings and ongoing games on one screen, each game with a small board of
the current position, whose move it is, and the time left (Lichess lists up to
50 games, its most urgent first; a full list counts as "50+", and a note says
so, with how many games on your move it left out). New games can be an auto-paired
open seek, a direct challenge by username, a shareable open challenge link, or
a game against Stockfish levels 1–8. Choose **Days** for a correspondence
game (1–14 days per move) as a seek, a challenge or against Stockfish; a
posted seek waits on Home with a notice until someone joins.
For an open challenge, scan the QR code with your phone or share the link.
Choose White or Black if you want the link to claim a specific side. New game
shows your rating for the chosen speed and remembers your last setup for the
rest of the session. Quick pairing can keep to **Opponents** within ±200 or
±400 of that rating, by clock or by days. Otherwise Lichess pairs a real-time
seek near your rating ("Near") and a correspondence seek with anyone ("Any");
the form says why when a provisional rating, or none yet, leaves no choice.
Every kind of game can be **Standard** or **Chess960**, and Lichess deals one of
the 960 starts. A Chess960 game shows your Chess960 rating, a single rating for
every speed, and centres the Opponents range on it. Lichess rates a Chess960
challenge only with a clock, so New game says so before sending a rated one by
days.

| Home | New game | Challenges and computer |
| --- | --- | --- |
| <img src="docs/images/home.png" width="250" alt="Home screen with New game, History and Settings, ongoing games with board thumbnails, and ratings"> | <img src="docs/images/new-game.png" width="250" alt="New game screen with mode, time controls including correspondence Days, your rating for that speed, an opponent rating range, Standard or Chess960, rated/casual, and color"> | <img src="docs/images/new-game-challenges.png" width="250" alt="Challenge a friend by username, with the Send challenge button docked at the bottom"> |

### Live play

Both players' names, titles, ratings, provisional markers, and clocks sit above
and below the board. A single non-blocking profile lookup enriches the bars with
presence, streaming, patron, and flair labels; it never polls during play. Turn,
submission, check, premove, and connection status share one compact band that
refreshes on its own so the rest of the screen stays still; a draw or takeback
offer appears there with one-tap Accept and Decline. The rated/casual, speed,
starting minutes, and increment description stays in the top bar. Move
prompts name the move in SAN ("Confirm Rxe4"). While a move waits for
**Confirm**, the board shows it played: the piece on its new square, a captured
piece gone, castling and promotion done, and the from and to squares marked.
**Cancel** puts the real position back, and nothing is sent before Confirm.
Below the board, a fixed
two-control strip, **Actions** and **Moves**, and under it the latest moves of
the score sheet; tap one to look at that position. **Actions → Refresh screen**
clears ghosting across the whole window. A real-time game keeps you on the
board until it ends; in a correspondence or untimed game the top bar's
**‹ Home** stays available between moves, and **Next game (N)** joins the strip
when another game awaits your move. There, **Actions → Explore position** lets
you try moves for both sides on the board without an engine or opening
explorer; none of them is sent. **Back to game** returns to the game. If the
opponent moves meanwhile, you keep exploring: the status line names their move,
and the clocks stay live.

| Your move | Piece selected | Game actions |
| --- | --- | --- |
| <img src="docs/images/live-board.png" width="250" alt="A rated rapid game with the opponent's last move outlined and the latest moves under the toolbar"> | <img src="docs/images/live-play.png" width="250" alt="A knight selected with dots on its legal squares"> | <img src="docs/images/live-actions.png" width="250" alt="Game actions: offer draw or takeback, give time, flip, draw on board, refresh screen, and resign"> |

| Move list | Confirming a resignation | Game over |
| --- | --- | --- |
| <img src="docs/images/live-moves.png" width="250" alt="Moves overlay showing the score sheet during a live game"> | <img src="docs/images/resign-confirm.png" width="250" alt="Game actions with Resign armed into Confirm resignation and Keep playing"> | <img src="docs/images/game-over.png" width="250" alt="Game over card under the board offering Review game, Rematch, New game, Show board, New opponent, and Home, with Good game, Well played and Thank you chat presets above the board"> |

Destructive actions arm into an explicit confirm/cancel pair rather than firing
on one tap. Abort only appears through the first ply; after both players move it
is replaced by resign, and draw and takeback become available.

When a game ends, the result card under the board also offers **Rematch**: the
same opponent, clock or days per move, rated or casual, and starting position
(a Chess960 game keeps its start, except against Stockfish, where Lichess deals
a new one), with the colors swapped (against Stockfish, the same level).
Personal tokens
have no rematch offer, so it is sent as a fresh challenge and waits for the
answer in New game like **Challenge a friend**. A game paired from an open seek
adds **New opponent**, which seeks again with the same clock, mode and variant
(a correspondence seek goes back Home with its notice). Both are in **Actions**
too while the game is over.

Chat needs no keyboard. The opponent's newest line shows on the status line,
for example `MagnusFan: Good luck!`, until your next move after it showed: a
line that sat behind an offer's Accept and Decline, came while **Moves** or
**Actions** covered the board, or came while your move was on its way, stays
until the move after. Spectator chat is never shown.
As on Lichess, until the game's fifth half-move **Actions** offers the start
presets (Hello, Good luck, Have fun!, You too!); when the game ends, the end
presets (Good game, Well played, Thank you) sit above the board beside the
result card. Each preset is sent once per game, and games against Stockfish
have no chat.

### Review and analysis

Finished standard and Chess960 games, and games started from a custom position,
are replayable.
Tap the score sheet to jump to a move. The board and move list stay in sync, and
network analysis runs on request. On an analysed game, each of your
inaccuracies, mistakes and blunders gets a `?!`, `?` or `??` badge on its
square; as on Lichess, an arrow shows the better move wherever the analysis
found one, a blue arrow the best move from the position shown, grey arrows
each way on where your saved lines part from the game, and a promotion its
piece; **Menu → Next mistake** (and the **Next ›** button under the board)
jumps straight to the next one.

| History | Replay | Review options |
| --- | --- | --- |
| <img src="docs/images/game-history.png" width="250" alt="Game history with results, rating changes, openings, and a filter"> | <img src="docs/images/review.png" width="250" alt="Reviewing a game at a mistake: a ? badge on the moved piece, an arrow for the better move, and the paged score sheet in sync"> | <img src="docs/images/review-menu.png" width="250" alt="Review options with accuracy, jumps to your next inaccuracy, mistake or blunder, the Show arrows toggle, opening explorer, cloud evaluation, flip board, Export PGN, and Refresh screen"> |

| Cloud evaluation | Explore |
| --- | --- |
| <img src="docs/images/cloud-eval.png" width="330" alt="Cached Lichess cloud evaluation beside the move, with score, depth, best move, and its arrow on the board"> | <img src="docs/images/explore.png" width="330" alt="Explore mode with a candidate line under the board"> |

**Cloud evaluation** pulls Lichess's cached analysis for the current position —
score, depth, node count, and the best line in SAN. In **Explore**, tap or drag
to try a move. Playing the game's own move follows the game instead of saving a
copy. Use **‹** and **›** to step through the line and back into the game, and
the end buttons to jump to the line's start or end.
**Lines** lists saved branches by move number, including those saved at other
moves, and can delete the current move and everything after it. The app saves
branches locally by account, game, and starting position. The score sheet keeps
the archived moves available for choosing a different starting position.

Choose **Menu → Opening explorer** to look up the displayed position in the
Masters or Lichess rated database. The panel shows the opening name when
available and the results for common continuations. Tap a move to try it in
Explore. Both databases use your Lichess sign-in. A Chess960 game looks up
its positions in the Lichess database only, as Masters has no Chess960
games.

Choose **Menu → Export PGN** in Review to save the original Lichess game with
its clocks and annotations when available. For variants without replay, tap
**Export PGN** on the Game History card. The dialog shows the saved file path.

The default tablet export directory is
`/home/root/.config/remarkable-lichess/exports`. Copy the file from the
tablet over SSH, or from the current default emulator container.
Replace `GAMEID` with the game ID shown in the filename.

```sh
scp root@10.11.99.1:/home/root/.config/remarkable-lichess/exports/GAMEID.pgn .
docker cp remarkable-lichess-local:/var/lib/remarkable-lichess/config/exports/GAMEID.pgn .
```

### Settings

Board palette and piece set changes are previewed live on a real board using the
same renderer as gameplay, so what you see in Settings is exactly what you get.

| Appearance | Display and gameplay | Dark mode | Green board, dark |
| --- | --- | --- | --- |
| <img src="docs/images/settings.png" width="200" alt="Settings with dark mode toggle, board palettes, piece sets, and a live board preview"> | <img src="docs/images/settings-gameplay.png" width="200" alt="Board display and gameplay toggles"> | <img src="docs/images/settings-dark.png" width="200" alt="Settings in dark mode"> | <img src="docs/images/settings-themes.png" width="200" alt="The green board palette previewed in dark mode"> |

Four board palettes (brown, blue, green, mono), three piece sets (cburnett,
merida, chessnut), a high-contrast theme with a dark mode, and toggles for
coordinates, captured pieces, last-move highlighting, minimal highlights,
premoves (on by default, as on Lichess), the live clock, and an extra
resign/abort guard. Two settings are choices, as on Lichess:

- **Auto-queen**: **Never**, **When premoving** (the default: a premove
  promotes to a queen, a move on your turn asks) or **Always**.
- **Confirm moves**: **Never**, **Correspondence only** (the default),
  **Correspondence and unlimited** or **Always** (every game but bullet).
  Moves against the computer, and premoves, are sent at once, as on Lichess.

A settings file from before a choice keeps its old switch: on becomes Always,
off becomes Never. A choice saved in a form this version cannot read (a hand
edit, or a later version's file) takes its default alone; the other choices
are kept. A save keeps any setting this version does not know, so a later
version's choices outlive a downgrade.

The first sign-in on a tablet where nothing has been chosen yet starts from
your Lichess preferences (the `preference:read` scope): auto-queen, premoves,
move confirmation, coordinates, last-move highlighting, captured pieces, legal
destinations, and the board palette and piece set when the tablet has them.
Dark mode, the live clock and the resign guard keep the tablet's defaults.
Settings already saved on the tablet are never replaced.

---

## Features

**Play**
- Rated and casual games over the Lichess Board API
- Open seeks with auto-pairing, direct challenges, open challenge links
- Incoming challenges on Home with the challenger's title and rating, the
  side you would play, the terms and any rules, as Lichess shows them. One
  that comes while Review, History, Settings, New game or a board you may
  leave shows is offered in the top bar ("New challenge · View"), which opens
  Home, as is an opponent's rematch offer once you leave its board; a game in
  play or a seek waiting keeps you where you are
- Challenges you sent listed on Home under them, each with Withdraw
- Opponent rating range (±200 or ±400 of your rating) for open seeks
- Correspondence games (days per move): create, resume, leave between moves,
  and go to the next game awaiting your move
- Games against Stockfish, levels 1–8
- Tap or drag input, legal-target display, premoves, promotion picker
- Standard, From Position and Chess960 games; castle by moving the king two
  squares or onto its own rook (in Chess960 onto the rook only), as on Lichess
- Move confirmation (never, correspondence, correspondence and unlimited,
  or always but bullet) with the move shown on the board before it is sent
- Engine-free Explore of the position in a correspondence or untimed game
- Clocks with first-move deadlines
- Player titles, provisional ratings, and one-shot presence/profile metadata
- Draw and takeback offers (takebacks also against Stockfish, which Lichess
  applies at once; a declined takeback is said on the status line), abort,
  resign, opponent-left claims, time gifts; a challenge's no-abort rule keeps
  Resign closed until both players have moved; where the opponent can't
  checkmate the player, Game actions offers "Claim a draw" and says that a
  claim or a resignation ends the game in a draw, as Lichess scores both; and
  where the player can't checkmate, the claim on an opponent who left is
  offered as a draw, which is how Lichess scores it
- The opponent's chat line and one-tap preset messages, once per game (not in
  arena, Swiss or simul games, which have the event's chat)
- Berserk in eligible arena games (one Lichess refuses because the opponent's
  reply crossed it says it came too late); after an arena or Swiss game the
  board opens the next pairing, as Lichess does. One paired while Review,
  History, Settings, New game or another game's board shows is offered in the
  top bar ("Arena game started · Play"), as its first move has a deadline
- Reconnect and game-over handling
- Rematch (same terms, colors swapped) and New opponent for seek games, from
  the result card

**Review**
- Filterable game history (rated/casual, speed, color played) with older games
  loaded on demand
- Replay with tappable notation, first/previous/next/last, board flip
- Judgment badges, best-move arrows, Lichess's suggested line for each
  judged move, and jumps to your next inaccuracy, mistake or blunder
- Accuracy and mistake counts for you and your opponent
- On-demand cached Lichess cloud evaluation with a SAN best line
- On-demand master and rated-game opening statistics with playable moves
- Local PGN export with the original Lichess tags, clocks, and annotations
- Explore mode with locally saved variation branches (a damaged file, or
  another replay's lines that left no room, is kept aside under another
  name, and the board of each replay concerned says so)

**Built for the device**
- High-contrast paper and dark themes, e-ink-focused sizing, minimal animation
- Changed-square-only board clearing instead of full-board black flashes
- Fast-refresh regions for clocks and status, `Content` refresh for the
  settled position
- Swipe left or right to turn pages; a short diagonal swipe off the board
  cleans the whole screen (also **Refresh screen** in live Actions and Review)
- Drag hysteresis so pen jitter is not read as a drag
- Touch targets around 9 mm

---

## How it works

The frontend is Qt Quick/QML compiled into a single `resources.rcc`. The Rust
backend owns authentication, the Lichess HTTP and streaming APIs, chess rules,
persistence, and the AppLoad message protocol. They talk over AppLoad's local
socket using tagged JSON.

```
QML (frontend/ui)                     Rust (backend/src)
─────────────────                     ──────────────────
main.qml  ──FrontendMessage(JSON)──▶  backend_app.rs ──▶ lichess/client.rs ──▶ Lichess API
   ▲                                        │                                       │
   │                                        ├──▶ game/session.rs  ◀── game stream ───┘
   └────────BackendMessage(JSON)────────────┴──▶ game/rules.rs, game/replay.rs
```

1. `main.qml` sends a tagged JSON `FrontendMessage`.
2. `backend_app.rs` handles it, calling the Lichess client or the chess modules.
3. The backend replies with a tagged JSON `BackendMessage`.
4. `main.qml` updates global state, navigates if needed, or forwards the message
   to the active screen's `handleMessage`.

Every wire message is defined in [`backend/src/protocol.rs`](backend/src/protocol.rs).
Add or rename messages there first, then update both routing sides.

Notable properties:

- The board state shown is always the one the Lichess game stream reports. QML
  never infers whether abort, draw, takeback, Berserk, or a time gift is legal;
  those come from backend-derived flags.
- Every move goes through `MoveRequestGate`. The gate stays closed until the
  exact move appears in the authoritative stream, so a double tap cannot submit
  twice and no extra e-ink redraw happens between HTTP acceptance and the real
  `BoardState`.
- A double tap is one choice. A second tap where the first landed, inside the
  platform's double-tap time, is swallowed when the first changed the control
  under the finger (a new screen, an armed "Confirm resign", a flipped
  toggle), so a double tap on Resign only arms it and one on Settings never
  flips Dark mode. The double-tap time counts from when the first tap's
  answer is drawn, so a re-tap made while a slow screen was still being
  built is caught too, and it runs on `SteadyClock.js`, so a tablet clock
  set back between the taps lets no second tap through. A tap made anywhere
  before that answer was drawn, on what the answer brought up (the new
  screen, a sheet) or on the control the first tap changed (anywhere along
  an armed Resign), is swallowed as well: nobody saw what it landed on. A
  quick second tap on the same, unchanged control (a step arrow), on
  anything that was already there, or onto a button just beside a tap that
  nothing took, still counts, unless that miss came quickly after a tap
  that changed the button: a triple tap whose middle tap missed an armed
  Sign out is one choice.
- A move waiting for Confirm, and every move tried in a live game's Explore,
  is played by the backend's stateless `MakeAnalysisMove` (which also names
  the captured piece), never by QML and never through `MoveRequestGate`.
  Only Confirm sends the move.
- One-shot requests have a 20-second deadline. Event and game streams
  reconnect after 30 seconds without a line or keepalive, so a half-open TCP
  connection cannot silently freeze the board. A stream lost to the tablet
  sleeping reconnects at once on wake, and a sleep spent waiting to reconnect
  starts the backoff over; only streams that fail while awake back off.
  Deadlines count the sleep too: a stream slept on past its 30 seconds is
  reopened at the wake, the 30 seconds before its first line counting from the
  request (so a sleep before Lichess answered counts), and a response body, a
  refusal's included, and the sign-in's token trade end within the deadline
  even across a sleep (the player reads "Lichess didn't answer in time. Try
  again."). A board frame read after a sleep, or any line read once the 30
  seconds ran out asleep, reopens the stream, so a fresh snapshot sets the
  clocks rather than a frame from before the sleep; pooled connections are
  dropped after a sleep, so the first move at the wake does not go out on one
  Lichess closed meanwhile.
- Closing the app with a tap on AppLoad's X unloads only the screens: the
  backend keeps following the games, so a board opened again shows the moves
  and offers made meanwhile. A real-time seek or challenge still waiting is
  withdrawn as the screen goes; a correspondence challenge stays open and is
  listed on Home. A chat line said while the app is closed is not shown yet.
  A press and hold on X ends the backend too; the sign-in and settings are
  kept. This was checked in an AppLoad emulator, not yet on a tablet.
- A saved sign-in that could not be checked at start-up, because Lichess did
  not answer or refused without naming a wait, is checked again by itself
  while the start-up screen shows: after 5 seconds, then after 10, 20 and 40,
  then every minute. A tablet opened before its Wi-Fi is back reaches Home
  once Lichess answers, with no tap. The reason and both buttons stay where
  they are meanwhile, and Try again still checks at once. When Home opens this
  way, a finger's or the pen's tap does nothing for a second, so one meant for
  Try again or Sign in again cannot open a game Home lists there.
- A board that Lichess opens, not your own tap, takes no finger's or pen's tap
  for its first second either: a seek paired while New game posts it or waits,
  a friend's accept, a shared link joined, the next arena or Swiss pairing
  after a finished game, or a late match for a seek already closed or for a
  seek or real-time challenge whose answer was lost. A tap meant for Cancel,
  the result card or a game on Home then cannot open the new game's Game
  actions or pick up a piece. A board opened by your own tap (Resume, Next
  game, Accept, a computer game) takes taps at once.

---

## Requirements

To run the emulator:

- Docker
- Clones of [`rm-appload`](https://github.com/asivery/rm-appload) and
  [`xovi`](https://github.com/asivery/xovi) beside this repository, or
  `APPLOAD_HOST` / `XOVI_HOST` pointing at them. The emulator image ships Qt
  6.4, and current AppLoad needs two lines changed for it; the image builds
  AppLoad from a copy with those changes (`docker/local-pc/build-appload.sh`)
  and never edits your clone.

To deploy to hardware:

- A reMarkable with XOVI and AppLoad installed, reachable over SSH
- Python 3 on the build and deployment host
- A Rust toolchain with the `aarch64-unknown-linux-gnu` target, plus
  [`cross`](https://github.com/cross-rs/cross) — `build-rm.sh` cross-compiles in
  a Linux container, so Docker is needed here too

Check XOVI/AppLoad compatibility against your tablet's current firmware before
deploying.

---

## Run locally

macOS cannot host AppLoad backends — they need Linux `AF_UNIX SOCK_SEQPACKET` —
so local development runs in a Docker PC emulator reached over noVNC.

```bash
./scripts/connect-lichess.sh
```

Paste the token at the hidden prompt. The script validates it, writes the
gitignored `.lichess-token`, and starts the emulator. Create a token with the
scopes `board:play`, `challenge:read`, `challenge:write`, and `preference:read`.

Later runs:

```bash
./scripts/run-local.sh
```

Then open <http://localhost:6080/vnc.html>. The container is named
`remarkable-lichess-local` and noVNC listens on the host's loopback interface.
The launcher waits up to 180 seconds for noVNC to initialize a desktop
connection. Set `READY_TIMEOUT` in seconds for a slower first build. If startup
times out, follow the remaining build with `docker logs -f remarkable-lichess-local`.

Container replacements keep sign-in status, settings, review branches, and PGN
exports in the Docker volume `remarkable-lichess-local-config`. The launcher
copies configuration from an older emulator before replacing its container.
Each custom `NAME` has its own config volume. Compiled files are scoped to the
selected checkouts and image.

A repo-local `.lichess-token` stays on the host and seeds the first launch of a
new volume. Use `./scripts/connect-lichess.sh` again to replace the saved sign-in,
or change it in the app. Signing out in the app persists across launches. The
emulator mounts `backend/` and `frontend/` as read-only sources. Keep a custom
`TOKEN_FILE` in the checkout root or another host-only directory.

The Docker emulator opens the token form by default. Use the prompt above or
the in-app field. Tablet QR sign-in requires your phone to reach the backend's
callback address.

For a quick frontend-only redeploy into a running emulator:

```bash
docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess/frontend &&
   /usr/lib/qt6/libexec/rcc --binary -o /tmp/remarkable-lichess-resources.rcc application.qrc &&
   install -m 0644 /tmp/remarkable-lichess-resources.rcc /workspace/rm-appload/applications_root/remarkable-lichess/resources.rcc &&
   pkill -x appload'
```

AppLoad restarts on its own. Loose QML edits are not picked up — the RCC has to
be rebuilt.
Restart with `./scripts/run-local.sh` after frontend/backend message changes
so the QML bundle and backend use the same protocol.

---

## Build and deploy to a tablet

```bash
./scripts/build-rm.sh
TABLET_HOST=10.11.99.1 ./scripts/deploy.sh
```

`build-rm.sh` publishes `dist/remarkable-lichess` after the backend, manifest,
and resources are ready. A failed build leaves the previous bundle available.
`deploy.sh` takes a local snapshot before uploading, then stages and validates
the copy under `/home/root/xovi/exthome/appload-backups`. It installs the bundle
and keeps the previously installed version there for rollback.

To check the aarch64 backend on the host first, run `./scripts/arm-smoke.py --build`.
It runs the binary under qemu-user, not on the tablet; see the developer handoff.

The build uses a local Qt resource compiler when available. Set `RCC_BIN` to
select a particular `rcc` executable. With no host compiler, Docker builds a
small Ubuntu Qt compiler image on first use. Later builds reuse the cached image
and compile the resource bundle with networking disabled.

After a deploy, close the app and tap reload in AppLoad's app list (or restart
xochitl) before opening it again. A reopen alone starts the new backend but can
keep QML from the old version: AppLoad registers the new resources under the
app's old path, and xochitl's QML engine keeps the screens it compiled from the
old ones.

> Keep staging and rollback directories outside AppLoad's app root. AppLoad
> scans every child directory, and a duplicate manifest ID can shadow the live installation.

---

## Validate changes

Backend tests, including `wiremock`-backed Lichess client coverage:

```bash
cd backend
cargo test
cargo clippy --all-targets -- -D warnings
```

On Linux, add the transport feature to also build and run the AppLoad router
tests in `backend_app.rs` and `tests/appload_router.rs`, which plays the tablet
over a real AppLoad socket. Plain `cargo test` skips both. The test-only
`test-endpoint` feature adds signed-in scenarios against a local mock of
lichess.org and its opening explorer. A scenario can also stage a suspend
with the test-only `SimulateSleep` message (`boot_clock::simulate_sleep`): the
boot clock moves on by the time slept, and every wake-timer wait it covers
ends, as on a real wake. The scenarios:

- Signing in: a QR sign-in from the phone, a QR code slept on past its five
  minutes (expired at the wake, and no longer listened for), a pasted token
  and tokens Lichess refuses or grants to another account, a BOT account (the
  Board API refuses bots) refused at sign-in, a token Lichess has not
  confirmed yet, a QR token revoked when it goes unused (one Lichess issues
  after a cancel included) or is replaced by another sign-in, while a pasted
  one is left alone (so is one an older build saved over a marked QR token:
  the mark holds a digest of its token), a QR token whose mark cannot be
  written neither saved nor left live, a sign-out revoked before the app
  closes, a token from a QR trade still under way when the app closes revoked,
  a sign-out during a slow revocation after a reload and another sign-in, a
  revocation that fails after a reload and another sign-in reported at the
  next sign-out, a closed account's sign-out not told its token is revoked
  (Lichess keeps it; only "No such token" counts), settings kept across a
  restart, a first sign-in starting from the account's Lichess preferences, an
  outage at start-up, a reload during the sign-in check, a revoked token, a
  rate-limited sign-in or token check (another account still signs in, a wait
  that holds one account says so and outlasts another account's, a mistyped
  token is still refused, and a limit answered after a sign-out or a cancelled
  sign-in still holds), storage that cannot be read or written (at sign-out
  too), a copy of a token a crash left mid-save removed at start-up (but not
  while another backend still holds the settings folder, as its save may be in
  flight), the emulator's token-only sign-in while Lichess is unreachable.
- Playing: a game to mate and its rematch, moves refused on the tablet or by
  Lichess (one that lost a race to the game's end or a passed turn, which lila
  answers in its log's words, is said plainly), a move posted just before a
  sleep (its outcome unknown at the wake, then settled by the board),
  castling, a correspondence promotion and a gift that restarts the opponent's
  day (the board says how long until it is offered, and a board asked for once
  that wait passes offers it), a game against Stockfish (a lost answer to its
  creation, a reply cut off mid-body included, settled by the account stream's
  announcement of a game the player has not moved in, never by a second game,
  and a game found once the request is left aborted, and a lost correspondence
  seek is not posted again; a move and a takeback never post together, and a
  move waits until the board shows an answered takeback, or one whose answer
  was lost), draw offers (one made after a move whose own game-stream line
  Lichess dropped still shows), takebacks that follow the account's preference
  (read again after a failed read, at once if the account stream comes back
  meanwhile, so one failure does not cost a rated board its takebacks for the
  whole sign-in, and whenever the account stream is back after an outage, as
  after every wake, so a preference changed on Lichess reaches a sign-in kept
  for weeks; settings are seeded from the first read only, and a first sign-in
  whose read got no answer before the tablet stopped is seeded at the next
  start from the saved token), abort, time gifts (one refused for want of the
  token's challenge:write scope) and a second action while one posts,
  resigning, an arena berserk and an arena without one (read once per arena,
  also when the board opens, as the account stream may never announce the
  game), a Swiss game's mandatory rules and the clock Lichess starts at its
  missed first-move deadline, a clock started with no frame by a bulk pairing
  or an organizer (read from the playing list on the account's turn, against
  the clock Lichess holds, so a 0+N clock and time added before the start
  count), a board opened before the account stream announces its game taking
  the event or seek that paired it from Home's read of the playing list too,
  as lila keeps only the last 32 announcements of the connect burst, a
  challenge's own rules (read from Lichess's game stream for a board no
  challenge list named, once, or again at its next start when refused), a
  refused draw claim (and none offered or posted when the opponent leaves a
  noEarlyDraw game before ply 60, where Lichess takes only the win claim),
  chat (our own preset echoed by the game stream counts as sent, the
  opponent's lines after the end, when Lichess has closed the game stream, are
  read from the game's chat for two minutes while the board stays open, from
  the stream's own last line on (Lichess's own notices such as "Black + 15
  seconds", which it may not keep, neither kept nor matched, so a board there
  from the start whose stream showed only those takes the whole read as new; a
  board opened mid-game reads the chat as it opens (a read Lichess holds off
  or one that fails on the way is made again once the wait Lichess asked of
  chat reads runs out, or 5 s later when it named none, three tries in all
  until the game ends) and takes only what follows as new, or without that
  read takes the first read after the end as already shown), so a line said as
  it closed or while it was down still shows, and a failed read is tried again
  at the next, and after a 429 every preset is held on the tablet for the
  wait, which the refusal names, then posts again) and a claimed win (sent a
  second after a countdown of 0, which Lichess rounds down, and a claim
  refused once the opponent is back), leaving a board (a rested draw offer
  stays rested on return), switching between two games, a Chess960 game that
  offers and posts castling as king-takes-rook, even from e1, and whose
  Rematch is a Chess960 challenge, the refusal of a variant with other rules
  (Crazyhouse, and Atomic for a new challenge), a starting position the board
  cannot replay, and a 90-second start (as a 1.5-minute game's Rematch carries
  it, and whose board reads 1.5 min as Lichess writes it) sent as
  clock.limit=90 to a challenge and as time=1.5 to a seek, while a start
  Lichess does not offer is refused on the tablet.
- Unreliable connections: a dropped game stream, a dropped account stream that
  repeats the games in progress, a reload mid-game, a chat or draw/abort limit
  that stays with the account it held (kept for it when the answer lands after
  a switch or sign-out, and shown again at its next sign-in), a sixth chat
  line within 10 s (held as a limit, as Lichess drops it while still answering
  ok, counting only lines Lichess took or may have), a seek whose connection
  drops (withdrawn, as lila may not notice for 10 s) or whose answer is lost
  (a matching game started within 20 s opens), a real-time friend challenge
  whose answer is lost (the friend's accept within 20 s opens, as Lichess
  keeps such a challenge about that long), a rate-limited move, a move whose
  answer is lost to a timeout or to a gateway 504 (the next waits for the game
  stream to show the board, its next line even a keepalive, however long that
  takes), a move while the account's own takeback stands and the game stream
  is down (it waits until the board shows whether the takeback was accepted),
  replies that overtake a slow move or resignation, garbled stream lines, a
  move in a board frame not read (the stream is opened again), a move or offer
  still on its way when the board is left, the screen reloads, the app closes,
  or the account signs out or switches (it still reaches Lichess, with the
  token revoked at sign-out only once it is answered, holds the next move or
  takeback on that game until Lichess shows it, and a board opened again
  learns its answer, even one that landed with no board open: a declined draw
  (only while the board shows the offer it answered, so a later offer still
  shows), a berserk, a gift Lichess refused), an unknown ending, Home (a full
  list of Lichess's 50 games says more may be on Lichess, and how many on the
  player's move it left out) and game-stream outages that are waited out, an
  account-stream outage, a limit on that stream that holds only its own
  account, and a token revoked while it reconnects or before a move or any
  other request, an aborted game Lichess has since removed, a game or
  challenge id Lichess could not have made (refused unsent), a game that ended
  while the board was away or that the account stream reported as over while
  the board reconnects, and action and Home waits that a reloaded screen is
  told about.
- Home and challenges: several games in progress at once, rating and challenge
  refreshes, overlapping Home refreshes, incoming and outgoing challenges,
  open challenge links (one refused to a token without challenge:write told
  why, and a link or computer game Lichess made after its request was left
  withdrawn), a challenge withdrawn while accepting or while listed or
  accepted on the phone, an accept whose answer was lost (settled by the
  game's announcement or by Lichess's status of the challenge), a computer
  game whose answer was lost (found among games announced since, not one the
  next request may have started), an opponent's rematch offer (listed,
  withdrawn and accepted, and refused when it is a Blitz rematch of a pool
  game, read from Lichess first when the tablet never saw that game paired,
  while a stored rematch challenge, which Lichess joins as a friend game,
  plays at Blitz), rating changes after a rated finish, an invitation Lichess
  no longer has (accepting fails, declining succeeds, unless it was accepted
  on the phone, which is said), a sent challenge Lichess cancels without a
  word on its stream (noticed within a minute), invitations checked before
  accepting (terms gone, unreadable or too vague included, and a limit on
  reading them that leaves declining open), declines that say why in both
  directions, a real-time challenge the player stops waiting for withdrawn
  (tried again, and listed on Home, when Lichess cannot be reached; a
  correspondence one is left open for Lichess's two weeks), challenges the
  account sent listed on Home and withdrawn from there (a real-time one whose
  connection dropped kept there, though Lichess lists it no more, and
  withdrawn by the tablet once Lichess can be reached, also when Home listed
  it before the drop (the account stream announces the challenger's own
  challenge) and with a token that cannot read challenges (the games in
  progress then show whether it was accepted, and New game points a
  correspondence one lost with such a token at lichess.org rather than Home),
  and after the app is closed and started again within those three hours (kept
  in the config folder's lost-challenges.json for the account's next sign-in,
  where a row another version wrote is written back unchanged for a day, also
  after a refused token, and tried once more before a sign-out or switch
  revokes the token or the app exits, or as soon as the account stream is back
  after an outage, while an earlier sign-in's withdrawal finishing later shows
  Home nothing), unless the friend has accepted it, one Lichess no longer has
  counts as withdrawn, one whose game has started is left to it, since a
  cancel would abort that game, even before the account stream says so
  (Lichess is asked where it stands first), and New game's wait for one
  withdrawn says so), a challenge to a name with no active Lichess account
  (said in a sentence, the name kept to correct), a token without challenge
  permission (rematch offers still listed from the stream, after a reload too,
  and dropped after Lichess forgets them), real-time and correspondence seeks
  (a real-time one cancelled, or left unended, is withdrawn at once with
  DELETE /api/board/seek, which a pool could otherwise still pair until lila
  noticed the hang-up, and the next waits for that cancel, which withdraws any
  seek of the account, and is not posted if left while it waits; a sign-out or
  switch revokes the old token once its own withdrawals are answered, not held
  by a seek the next sign-in opens), and game creation that waits out
  maintenance and rate limits (counting the time the tablet slept), even
  across a reload or answered after a sign-out (a challenge's limit is its
  account's own, and a correspondence seek is outside the real-time seek
  limit), a seek whose chosen colour Lichess refuses to keep the account's
  sides even (New game names the side or Random to choose instead), a
  correspondence seek refused while the account plays as many games as Lichess
  allows, and a seek refused for a playban, shown in Lichess's words, or for a
  game on (New game names the opponent and says to finish that game first),
  both with the sign-in kept, or for a seek still open from another app, or
  the tablet's own just cancelled one Lichess is still closing (lila's one
  seek per account, a 429 that holds neither the next seek nor a computer
  game).
- History and review: history paging and filters (a filtered page lila cut a
  row short goes on to older games), a game drawn on time named from its final
  position and one drawn by repetition from its moves, a provisional opponent
  rating, a game Lichess no longer has, a page or a game too large to send,
  PGN export, failed and rate-limited loads (an account already running as
  many downloads as Lichess allows is no rate limit), cancelled loads, review
  with Lichess's suggested lines and both players' summaries, cloud
  evaluations, a full evaluation queue and one dropped when another review
  replaces it, a set-position review proven by the board or kept for it, the
  opening explorer (a Chess960 review looks its positions up in the Lichess
  database, as Masters has no Chess960 games) and saved variations (a damaged
  file, or other replays' branches that leave no room, kept aside under
  another name, and lines larger than the tablet's AppLoad socket can send,
  neither saved nor sent).

Each scenario ends by closing the socket, and the backend must then exit
cleanly, whatever it still had open. One scenario runs the built `backend`
binary itself: it must create its settings folder, start signed out, and exit
with status 1 when there is no AppLoad socket to reach.

The feature lets an environment variable redirect the router, so it never goes
into a device build and refuses to compile with `production`:

```bash
cargo test --features transport,test-endpoint
cargo clippy --features transport,test-endpoint --all-targets -- -D warnings
```

The live-session scenario backtest (`game/session_scenarios.rs`) runs 120
random games by default. Raise `SCENARIO_CASES` for a longer run, and set
`SCENARIO_FROM` to start at a later seed than 1, so the run tries games the
default never does:

```bash
SCENARIO_CASES=5000 cargo test --release --lib scenarios
```

```bash
SCENARIO_FROM=30001 SCENARIO_CASES=50000 cargo test --release --lib scenarios
```

A long session on the tablet has its own run, outside the suite:
`ROUTER_SOAK=<cycles>` makes the router opening a game, playing a move,
reading Home and leaving, over and over, then compares the backend's
resident memory and open files after the first 50 cycles with the end (each
stream wait opens a timer, so a leak shows there). A 12,000-cycle run
grew about 0.8 MiB, levelling off: allocator settling, not a game kept per
visit (with `MALLOC_ARENA_MAX=1` it is flat from 6,000 cycles on).
`ROUTER_SOAK_SLEEP=1` also puts the tablet to sleep (simulated) once a
cycle; 1,000 such cycles stayed at about 23 MB and 11 open files.
`REAL_UPTIME=1`, run under `unshare -m` with /proc/uptime bind-mounted to a
writable file, makes the sleeps of the router's wake scenarios (and of
`ROUTER_SOAK_SLEEP=1`) move that file instead of the backend's test hook,
so the backend reads them through its own uptime path; the kernel's
boot-time timer still fires only after a real suspend (the doc comment on
`real_uptime` in backend/tests/appload_router.rs has the commands).

```bash
ROUTER_SOAK=5000 cargo test --features transport,test-endpoint --test appload_router
```

Another run outside the suite fuzzes the protocol: `PROTOCOL_FUZZ=<messages>`
(with `PROTOCOL_FUZZ_SEED=<n>`, default 1) sends a signed-in backend with a
board open well-formed messages of every type with extreme or nonsensical
values (zero and maximal numbers, empty, huge and path-like ids, broken FENs),
while every 50 messages four of Lichess's endpoints start answering errors,
waits and bodies of the wrong shape. It reads replies as the tablet does,
signs in again after a sign-out (a wait Lichess named may refuse that), and
checks every 25 messages that the backend still answers; a panic in any task
aborts the test backend. The end line says how often Lichess was asked and
at how many routes. `PROTOCOL_FUZZ_TRACE=1` prints each message sent; timing
decides which replies a step sees, so a seed replays closely, not exactly.

```bash
PROTOCOL_FUZZ=20000 PROTOCOL_FUZZ_SEED=3 cargo test --features transport,test-endpoint --test appload_router
```

The same checks also run on real games. Point `REAL_GAMES` at an NDJSON
export with moves and clocks, such as a finished arena's
`https://lichess.org/api/tournament/{id}/games?moves=true&clocks=true` or a
Swiss's `https://lichess.org/api/swiss/{id}/games?clocks=true`; both answer
without a token. For correspondence and unlimited games, which no tournament
holds, POST up to 300 game ids (from
`https://lichess.org/api/user/{name}/perf/correspondence`, say) to
`https://lichess.org/api/games/export/_ids`. Each standard or From
Position game is streamed to the session with its real clocks (a full day,
or Lichess's unlimited value, at each correspondence ply) and end, its
History row must name the same ending, and Review must reach the same line:

```bash
REAL_GAMES=/path/to/games.ndjson cargo test --release --lib real_games -- --ignored
```

Exported with `evals=true` as well, the analysed games check Review: every
judgment reaches its move, each player's badges add up to Lichess's counts,
and every best move and suggested line survives the legality checks:

```bash
REAL_GAMES=/path/to/games.ndjson cargo test --release --features transport --lib real_analysed -- --ignored
```

The same exports check robustness too: every field of a game, of its
`gameFull` and of a mid-game `gameState` is replaced in turn by a value of
another shape or out of range, and nothing that still parses may panic the
session, History or Review (`MANGLE_GAMES` caps the games, 300 by default):

```bash
REAL_GAMES=/path/to/games.ndjson cargo test --release --lib real_games_survive -- --ignored
```

Saved PGN exports check against real ones as well. POST the same ids to
`https://lichess.org/api/games/export/_ids?clocks=true&evals=true&opening=true&literate=true`
with `Accept: application/x-chess-pgn` (an arena's games come the same way,
variants included, from its `/api/tournament/{id}/games`), and point
`REAL_PGNS` at the folder of `.pgn` files: every game must keep, byte for
byte:

```bash
REAL_PGNS=/path/to/pgns cargo test --release --lib real_lichess_exports -- --ignored
```

Lichess's monthly archives at `https://database.lichess.org` hold the same
PGN, clocks and some evals included, without the `GameId` header the API
adds: the start of one is enough (`curl -r 0-8388607`, then `zstd -dc`, which
stops at the cut), with the last, cut game dropped and a `[GameId "…"]` line
taken from each game's `Site` added after it. The same folder checks Review's
replay: every game, standard or Chess960, must replay, and each move come
back spelled as Lichess spelled it:

```bash
REAL_PGNS=/path/to/pgns cargo test --release --lib real_pgn_moves -- --ignored
```

Check the lockfile against the RustSec advisory database before a release
(install the tool once with `cargo install cargo-audit --locked`):

```bash
cargo audit
```

`cargo test` on macOS skips the transport-gated streaming code, so borrow and
move errors in it only surface when you compile for the device. A plain
`cargo check --target aarch64-unknown-linux-gnu` won't do it on macOS — there is
no `aarch64-linux-gnu-gcc` to link against — so use `cross`, which runs the
build in a Linux container:

```bash
cross check --features transport --target aarch64-unknown-linux-gnu
```

QML lint and interaction tests, using the emulator's Qt:

```bash
docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess &&
   /usr/lib/qt6/bin/qmllint --import disable --type disable --property disable \
   --unqualified disable --unused-imports disable --deprecated disable \
   --signal disable --required disable --alias disable frontend/ui/*.qml'

docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess &&
   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner \
   -input frontend/tests -import frontend/ui -import frontend/tests/imports'
```

`scripts/qml-tests.sh` runs the same suite and also fails on a script error,
a binding loop or a failed assignment, which qmltestrunner only prints; pass
it qmltestrunner arguments (such as `-input frontend/tests/tst_live_layout.qml`)
to run less.

[`docs/DEVELOPER_HANDOFF.md`](docs/DEVELOPER_HANDOFF.md) carries a 20-step
emulator smoke test for changes that touch live play.

---

## Repository layout

```
backend/src/
  protocol.rs          Every frontend/backend JSON message
  backend_app.rs       Request and event router; holds the event and game
                       streams open and reconnects them
  settings.rs          The tablet's settings (settings.json)
  credentials.rs       The saved Lichess token
  chat.rs              Chat presets and the opponent's lines
  variations.rs        Review lines saved per game
  pgn_export.rs        PGN files written to the exports folder
  lost_challenges.rs   Real-time challenges still to withdraw
  qr.rs                QR codes for sign-in and challenge links
  boot_clock.rs        Receipt times that count the tablet's sleep
  wake_timer.rs        Waits that count the tablet's sleep
  storage.rs           Atomic file replacement
  appload_socket.rs    The AppLoad socket's send buffer
  game/
    session.rs         Lichess game stream and authoritative board state
    session_scenarios.rs  Random-game backtests of the session
    rules.rs           Legal moves and move generation
    outcome.rs         Endings only the final position can tell
    replay.rs          PGN replay for review
  lichess/
    client.rs          HTTP endpoints, streams and response parsing
    stream.rs          NDJSON line parsing
    oauth.rs           PKCE sign-in
    models.rs          API types
backend/tests/
  appload_router.rs    The router driven as the tablet drives it, against a
                       mock Lichess

frontend/
  ui/
    main.qml               AppLoad endpoint, routing, navigation, shared state
    BoardScreen.qml        Live game interaction
    GameReviewScreen.qml   Replay, tappable notation, exploration
    Theme.qml              App chrome
    BoardStyle.qml         Board palettes and piece sets
    ChessDisplay.qml       API-value to display-string mappings
    EinkRefreshArea.qml    Refresh-policy wrapper
    MoveRequestGate.qml    Move submission gating
    ...                    Shared controls and dialogs
  tests/                   QML interaction tests
  stress/                  Random-play, memory-soak and takeback-race runs
  screenshots/             Screen captures and the UI audit
  assets/                  Piece sets, the Inter UI font and the icon font

scripts/
  connect-lichess.sh   Save a token and start the emulator
  run-local.sh         Start the emulator
  standin-lichess.py   Stand in for Lichess in the emulator's signed-in screens
  build-rm.sh          Cross-compile and stage dist/
  tablet-package.py    Swap a finished build into dist/ and copy it for
                       deploy.sh
  arm-smoke.py         Run the aarch64 backend under qemu before deploying
  deploy.sh            Stage-and-swap deploy over SSH
  qml-tests.sh         The QML tests, failing on script errors too
  newer-qt-tests.sh    The QML tests under another Qt release
  ui-screenshots.sh    Capture every screen at the device canvas
  ui-audit.sh          Automated UI audit of every screen
  monkey.sh, screen-soak.sh, chooser-soak.sh, takeback-race.sh
                       The frontend/stress runs
  mutation-sweep.py, qml-block-coverage.py, sliced-sweep.py
                       How much of a UI file its tests pin down
  build-icon-font.py   Rebuild the icon font subset
  tests/               Tests of the scripts and the bundled fonts

docker/local-pc/       The emulator image
docker/tablet-rcc/     The image build-rm.sh compiles the QML resources in
docs/                  Design notes, audits, and the developer handoff
```

---

## Designed for e-ink

The constraints that shaped this app, and that changes should respect:

- **The board is the primary surface.** Frequent review actions live in one
  compact line directly beneath it.
- **Refresh is a budget, not a freebie.** Only frequently changing regions such
  as clocks use `Fast`; the settled position returns to `Content`. Piece changes
  clear only the affected squares.
- **Board marks are ink, not fills.** The selection is a heavy frame, each legal
  target a small dot (corner wedges on a capture), and the last move a solid
  outline, so every square keeps its shade. Showing every legal target adds
  about a third of a square of redraw per tap on average, where full-square
  fills cost about two and a half. Minimal highlights (selection only) remain a
  setting.
- **No cosmetic animation, and no always-on engine.** Network-heavy analysis is
  explicitly requested, never continuous.
- **One top bar, no bottom Back buttons.** Every screen names itself, its way
  back, and the connection state in the same 96 px bar, so screens start right
  under it and keep the space for content.
- **Shared components over screen-local variants.** Overlays use `AppDialog`,
  confirmations use `ConfirmAction`, list rows use `ListRow`, icons come from
  one bundled icon font through `Icon` and button `icon.name`, and notation
  uses one `MoveListRow` in both live and review contexts.
- **One typeface everywhere.** UI text is set in the bundled Inter
  (`font.family: theme.fontFamily`, weight only through `font.bold`), so the
  tablet, the emulator and the capture harness share metrics.
- **Large overlays clean up after themselves.** An overlay covering more than a
  third of the screen asks for one Content refresh of that area when it opens
  and closes, so its ghost does not linger.
- **Avoid Qt `Popup`.** AppLoad's host scaling can place it outside the scaled
  canvas; use an in-canvas high-`z` `Item` overlay instead.

---

## Documentation

| Document | What's in it |
| --- | --- |
| [`docs/DEVELOPER_HANDOFF.md`](docs/DEVELOPER_HANDOFF.md) | The fastest path to running, understanding, and extending the app |
| [`docs/remarkable-appload-platform-notes.md`](docs/remarkable-appload-platform-notes.md) | AppLoad, XOVI, e-ink refresh, build, and deploy constraints |
| [`docs/ui-audit.md`](docs/ui-audit.md) | The UI audit harness, its findings and their status |
| [`docs/TABLET_CHECKLIST.md`](docs/TABLET_CHECKLIST.md) | Step-by-step checks that need a real reMarkable, each with what should happen |
| [`docs/ui-gap-research.md`](docs/ui-gap-research.md) | What Lichess mobile, lila, chessground, KOReader and Oxide do that this app doesn't yet, with source links |

Known remaining work includes a final real-device pass for ghosting, latency,
and Paper Pro Move orientation; `docs/TABLET_CHECKLIST.md` lists its steps.

A real-time challenge whose connection drops before anyone answers turns
"offline" on Lichess: Lichess leaves it out of the challenge list but lets the
friend accept it for up to three hours. The tablet withdraws it as soon as
Lichess can be reached, unless the friend accepted first, after a restart too,
and Home lists it with Withdraw until then. That needs the account that sent
it signed in: signed out, or signed in to another account, the friend can
still accept it until the three hours are up.

---

## Credits and licenses

This project is an unofficial client and is not affiliated with Lichess or
reMarkable.

- **Lichess** — the [Board API](https://lichess.org/api#tag/Board) and cloud
  evaluation. Lichess is free and open source; consider
  [donating](https://lichess.org/patron).
- **[rm-appload](https://github.com/asivery/rm-appload)** and
  **[xovi](https://github.com/asivery/xovi)** by asivery — the platform this
  runs on.
- **Piece sets**, all as distributed by Lichess in `lichess-org/lila`:
  *cburnett* by Colin M.L. Burnett, *merida* by Armando Hernandez Marroquin, and
  *chessnut* by Alexis Luengas. Per-set license terms are in each directory
  under `frontend/assets/pieces/`.
- **[Inter](https://github.com/rsms/inter)** by The Inter Project Authors — the
  UI typeface, bundled as a subset (Latin with Vietnamese, Greek and Cyrillic)
  under the SIL Open Font License 1.1.
  See [`frontend/assets/fonts/LICENSE-Inter.txt`](frontend/assets/fonts/LICENSE-Inter.txt).
- **AppIconGlyphs.ttf** — a subset of Google's
  [Material Symbols Rounded](https://github.com/google/material-design-icons),
  Apache License 2.0, rebuilt with `scripts/build-icon-font.py`. See
  [`frontend/assets/fonts/LICENSE-AppIconGlyphs.txt`](frontend/assets/fonts/LICENSE-AppIconGlyphs.txt).
- **[shakmaty](https://github.com/niklasf/shakmaty)** — chess rules in Rust.

No license has been chosen for this repository's own code yet.

Never commit `.lichess-token`, and never print its contents in logs.
