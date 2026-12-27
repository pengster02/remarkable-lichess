# Developer handoff

Last updated: 2026-12-24

This is the fastest path to understanding, running, and safely extending
`remarkable-lichess`.

## What the app is

A Lichess Board API client for reMarkable AppLoad. The frontend is Qt Quick/QML
compiled into `resources.rcc`; the Rust backend handles authentication, Lichess
HTTP/streaming APIs, chess rules, persistence, and the AppLoad message protocol.

The current UI supports:

- token setup, home ratings, ongoing games, seeks (optionally limited to
  opponents near your rating), direct/open/AI challenges;
- live games with tap or drag input, legal targets, premoves, promotion,
  move confirmation (never, correspondence only, always) with the move shown
  on the board, engine-free Explore in correspondence and untimed games,
  clocks, both players' names/titles/ratings, provisional
  markers, one-shot presence/profile metadata,
  contract-gated draw/takeback,
  abort/resign, opponent-left claims, time gifts, typed action-completion
  feedback, the opponent's chat line and one-tap preset chat, reconnect and
  game-over states;
- game-history filters, finished-game review, and local PGN export;
- clickable move notation, first/previous/next/last, board flip, annotations,
  locally saved branches in Explore, on-demand opening statistics, and cached
  Lichess cloud evaluation with a SAN best line;
- e-ink-focused sizing, high-contrast paper and dark palettes, minimal animation,
  four board palettes, three common piece sets, a live settings preview, drag
  hysteresis, fast clock refresh regions, and changed-square-only board clearing.

## Read these files first

| Area | Entry point | Purpose |
| --- | --- | --- |
| Frontend shell | `frontend/ui/main.qml` | AppLoad endpoint, message routing, navigation, shared state |
| Live board | `frontend/ui/BoardScreen.qml` | Game interaction and live-game actions |
| Live chat | `frontend/ui/GameChat.qml`, `ChatPresetGrid.qml`, `backend/src/chat.rs` | Opponent's player-room line and preset-only, once-per-game chat |
| Review | `frontend/ui/GameReviewScreen.qml` | Replay navigation, clickable moves, candidate exploration |
| Review marks | `frontend/ui/BoardArrows.qml`, `ReviewMemory.js`, `backend/src/game/replay.rs` | Best-move and cloud arrows, judgment badges, judged-move jumps; legal `best` moves only |
| Review variations | `frontend/ui/VariationTree.js`, `backend/src/variations.rs` | Branch navigation and per-account, per-game persistence |
| Opening explorer | `frontend/ui/OpeningExplorerDialog.qml`, `backend/src/game/replay.rs` | On-demand database results and legal continuation moves |
| PGN export | `frontend/ui/PgnExportDialog.qml`, `backend/src/pgn_export.rs` | Scoped download, raw file validation, and atomic save |
| Visual system | `frontend/ui/Theme.qml`, `BoardStyle.qml`, `BoardPreview.qml`, `ChessDisplay.qml` | App chrome, board appearance, settings preview, and API-to-display mappings |
| Shared controls | `frontend/ui/AppButton.qml`, `AppDialog.qml`, `BoardToolButton.qml`, `ConfirmAction.qml`, `EinkRefreshArea.qml`, `MoveRequestGate.qml`, `MoveListRow.qml`, `MoveListCell.qml`, `PromotionDialog.qml`, `AppTextField.qml`, `ListRow.qml`, `Icon.qml`, `CardAction.qml` | Consistent actions, confirmations, overlays, refresh policy, move submission, score-sheet rows, promotion choices, inputs, list rows, icons, and press-scoped card buttons |
| App chrome | `frontend/ui/TopBar.qml`, `main.qml` | The one top bar: Back, the screen title, and connection state with the account |
| Wire contract | `backend/src/protocol.rs` | Every frontend/backend JSON message |
| Backend router | `backend/src/backend_app.rs` | Dispatches frontend requests and backend events |
| Live chess state | `backend/src/game/session.rs` | Lichess game stream and authoritative board state |
| Chess calculations | `backend/src/game/rules.rs`, `game/replay.rs` | Legal moves, analysis moves, and PGN replay |
| Lichess client | `backend/src/lichess/client.rs` | HTTP endpoints and response parsing |
| Persistence | `backend/src/settings.rs` | Token and user settings |

Runtime flow:

1. `main.qml` sends a tagged JSON `FrontendMessage`.
2. `backend_app.rs` handles it and uses the Lichess client or chess modules.
3. The backend returns a tagged JSON `BackendMessage`.
4. `main.qml` updates global state, navigates when required, or forwards the
   message to the loaded screen's `handleMessage`.

Add or rename messages in `protocol.rs` first, then update both routing sides.

The frontend never outlives the backend, so it needs no "backend gone"
state. When the backend's socket closes (a crash, or it exits), AppLoad
ends its read loop and force-closes the app's frontend (rm-appload
`src/management.cpp`: `terminate`, then `closeUIInstance(id, true)`). That
force-close is itself unsafe in rm-appload df974a6: it runs on AppLoad's
socket thread, while the GUI thread runs `terminate` too after a crash,
and in the emulator it took AppLoad down in 5 of 30 backend kills (round
307). Keep the backend alive while the frontend is open;
`docs/upstream/rm-appload-terminate-on-gui-thread.patch` is the AppLoad
fix.

The backend can outlive the frontend, though. A press and hold on the
AppLoad window's X terminates the app: AppLoad sends
`MSG_SYSTEM_TERMINATE`, the backend lets a move or action already sent
finish and exits, and opening the app again starts both afresh. A plain
tap on X closes only the frontend: AppLoad unloads the QML and sends
`MSG_SYSTEM_LOST_COORDINATOR`, which the backend does not handle, so it
keeps running, signed in, with its account stream open. Opening the app
again sends `MSG_SYSTEM_NEW_COORDINATOR`, on which the backend drops the
old screen's requests and answers the new frontend's from the start. New
game withdraws a waiting seek or real-time challenge as it closes, so a
tap on X still ends them at Lichess (round 310).

Screens compile when first opened. AppLoad loads `resources.rcc` into
xochitl's own QML engine under `qrc:/<prefix>/ui/`, where the prefix is ten
letters from `rand()` (rm-appload `src/library.cpp`, `randString`). When
xochitl starts, AppLoad lists its apps before it seeds `rand()` from the
clock (`loadApplications`, then `qtfb::management::start`, in both
`xovi/template/src/main.cpp` and the emulator's `src/main.cpp`). So that
prefix repeats from boot to boot while the installed apps stay the same:
all 40 recent emulator runs here used `ILCPSKLRYV`, the first ten letters
unseeded glibc `rand()` gives. A reload of AppLoad's list draws a new,
clock-seeded one. Qt names its disk cache files after the path and checks
each file's time stamp, which the rcc keeps. So if xochitl's cache is on, a
boot reuses what the last one compiled. But after an install, an update or
a list reload, the first open of each screen compiles its QML from source,
and each reload leaves behind a set of files that nothing reads again (77
files, 2 MB, once every screen is open). With no cache, every boot
compiles. Within a session the engine keeps what it compiled; a screen
opened again takes no compile.

Round 156 measured this with a scratch host that registers the rcc as
AppLoad does, on a 2.3 GHz Xeon core. Compiling took: `main.qml` 65–85 ms,
BoardScreen 160–240, GameReviewScreen 75–100, SeekScreen 42–57, HomeScreen
28–37, the rest under 25. Creating a compiled screen took: Settings 25 ms
(90 the first time, decoding piece images), Review about 30, the board
about 18, Home 8. The tablet's ARM cores are several times slower. So
`main.qml` compiles the board, New game and Review on Qt's loader thread
1.5 s after Home first loads (`warmScreenFiles`), one at a time, board
first. Opened 3 s after Home, they took 31, 17 and 44 ms instead of 180, 55
and 121 (Qt 6.12.1, with no disk cache, as a new prefix leaves it). The
cost: Qt runs a screen's own synchronous load on the same thread, so a
screen opened during a compile waits for it to finish. Review opened 20 ms
into the board's compile took 242 ms instead of 113. Compiling one screen at
a time means the board never waits behind another. The held compiled
types add 5–6 MB resident until the screens are first opened (66.7 to 72.4
MB on 6.4.2, 65.1 to 70.1 on 6.12.1), and nothing after: opening the three
screens takes 26–28 MB with or without the warm-up (92.8 MB either way on
6.4.2, 92.5 against 92.6 on 6.12.1). In the AppLoad emulator,
with no tap, Qt's cache log showed Home loading at 1.88 s and the board,
New game and Review compiling from 3.56, 3.92 and 3.97 s, in turn.
`tst_screen_warm_up.qml` checks the order, one at a time, nothing before
sign-in, once per app, and that the opened screen is the warmed type; nine
mutations of the warm-up each failed it. The full suite then found an app
closed mid-compile (a test's teardown; on the tablet, AppLoad closing the
app when its backend stops, while xochitl's engine lives on): the compile
finished afterwards and its callback reached for the closed app ("Cannot
call method 'warmNextScreen' of null"). The components are now the app's
children, so they go with it, and the suite closes an app mid-compile and
checks that nothing is logged and New game is not compiled. Qt 6.4 (the emulator
image) also never reuses its disk cache for a file with an inline
`component` (BoardScreen, HomeScreen, SeekScreen, SettingsScreen: "Checksum
mismatch"); 6.5 and later do.

Home is compiled ahead too, before sign-in (round 157). An app open waits on
the startup screen while the backend checks the saved sign-in with Lichess,
and only then did Home compile: 28–37 ms here with no disk cache, about 25
of the 36–40 ms its load took. `main.qml` now compiles Home on the loader
thread 100 ms after it starts if nobody is signed in yet (`homeWarmUp`).
Handling TokenVerified then took 11–14 ms when the check outlasted the
compile (200 or 400 ms after start), 20–23 at 120 ms and the same 36–37 at
50 ms (Qt 6.12.1, no disk cache). With no saved sign-in, AuthenticationRequired
comes with the backend's first messages (18–20 ms after the app in the
AppLoad emulator; a saved sign-in's TokenVerified at 37–42 ms against the
local stand-in, which answers at once), so the sign-in screen has loaded
before Home's compile starts, and Home compiles while someone signs in.
Only an AuthenticationRequired landing while Home compiles (at 120 ms here)
made the sign-in screen wait for it: 36–40 ms instead of 26–27, and none at
20, 105 or 140 ms. In the AppLoad emulator (Qt 6.4.2, which always compiles
Home, as its disk cache misses on inline components), with the stand-in
holding both sign-in reads 0.4 s (`SIGN_IN_AFTER=0.4`, TokenVerified at 0.84
s), Home loaded 16 ms after TokenVerified instead of 42–57, and nothing was
logged. `tst_screen_warm_up.qml` checks that Home compiles before
sign-in off the main thread, once, that TokenVerified opens the compiled
type, that the sign-in screen loads first, and that a sign-in that came
first compiles nothing; eight mutations of it each failed.

Filling Home is linear in its games (round 158): handling a HomeState took
33–38 ms with 12 games, 52–57 with 30 and 79–99 with 50 (Lichess's most),
plus 8–30 ms for the frame, on Qt 6.4.2 and 6.12.1; a re-read of the same
games took 1–2 ms, as rows are kept by id. Each row costs about 1.5 ms, three
quarters of it the mini board (1.15 ms: 0.3 for the 32 squares' Repeater,
0.55–0.65 for the pieces, half of that the Repeater itself). The leanest
mini board that keeps the items `tst_home_layout.qml` reads (32 dark
squares, one image per piece) saves about 0.2 ms a board, some 10 ms of 50
games, so it was left as it is. Round 160 builds the mini boards page by
page instead (below).

Back to Home now draws its games, ratings and challenges in its first frame
(round 159). Each return built a new Home whose first frame said "Loading
your games…" with no ratings or challenges; the backend's cached lists
landed a few ms later, then the reads. In the AppLoad emulator, with the
stand-in holding the list read 0.5 s and the ratings read 0.3 s
(`PLAYING_AFTER=0.5 SIGN_IN_AFTER=0.3`, plus `INCOMING=stay` for a
challenge), that was three looks for e-ink: "Loading your games…" (frame
23 ms after the tap), the cached rows with "Showing the last loaded
games." (8 ms later) and the fresh rows at 0.52 s. `main.qml` now keeps
what the backend's cached lists would replay: `HomeReadState.lastGames`
(every games read and cached list it tracks, moved on by account events
and board turns as a wait's list is, with the games seen to finish) and
`lastChallenges` (each PendingChallenges after its answered-challenge
filter, less those answered since), with its own `speedRatings`. A new Home
starts from them, shown as a cached list is, and still asks for the cached
lists, which replace them; a wait's list still wins. A challenge whose
answer is still on its way is left out until Lichess lists it again, so
the line under its section ("Accepting challenge…") says it, as before
(`tst_app_message_routing` holds that line on a return). The first frame then
held the game, ratings and challenge (33 ms after the tap), and the
looks fell to two. They are the account's: kept by `main.qml` rather than
saved by a closing Home, whose teardown runs after a sign-out's reset, and
cleared with the rest of its state. A last list with no game still shows
"Loading your games…", as the backend's empty cached list does, but keeps
its finished games out of a late read. `tst_home_return.qml` (23 test
rows) covers the first frame, a board's move, a finish, an account event,
a board's read, a failed read, a cached list, clocks run meanwhile, a
wait, answered, unreadable and in-flight challenges, sign-out and another
account; 27 of 28 mutations failed it, and so does seeding the in-flight
challenge. The survivor stops trimming the finished list to
the games a read still lists, which only bounds the list; its 128-game cap
already does that.

Home builds a game row's mini board only once the row reaches the page
shown (round 160). The board's squares and pieces are three quarters of a
row's cost (round 158), and round 159 moved the rows of a returning Home
before its first frame: with 50 games, Back to Home took 110–120 ms to
build the screen, then the frame. `MiniBoard.drawn` leaves the squares,
pieces and last-move outline unbuilt while the thumbnail keeps its size
and its word on whether the position can be drawn, so the row lays out as
it will and no page moves when a board is built (the page stops matched
those with every board built at 12, 30 and 50 games). A row's board is
due when the row is one of the first rows a page could hold, or once its
column has placed it above the shown page's bottom; `HomeGameRow` keeps a
board once built, and a page turn builds the boards it shows in the
change that shows them. Back to 50 games now takes 49–59 ms before its
frame (30 games 36–42 ms, 12 games 26–28 ms), and a first read of 50
games 49–50 ms rather than 79–99, on Qt 6.4.2 and 6.12.1; turning to the
second page of the 954×1696 canvas built four boards.
`tst_home_boards.qml` (9 tests) covers the first page, page turns, a
returning Home, rows a read adds, a row pushed down, sections above the
games and an undrawable position; all 15 mutations of the change fail it.

History needed no such change: its cards are appended as pages arrive
(`historyCardIndices`), not rebuilt, so each 20-game page (the backend's
`HISTORY_PAGE_SIZE`) cost 22–34 ms to handle and 3–23 ms to draw whether
it was the first page or the sixth (120 games), on Qt 6.4.2 and 6.12.1.
Back from Review to History rebuilds every loaded card, as the visit
History hands Review keeps its games and position rather than the screen:
before its frame that took 43 ms with 20 games, 104–117 with 60, 191–218
with 120 and 309–342 with 200 (Qt 6.4.2; about 1.5 ms a card, then a 28–55
ms frame). Two fifths of a card is its Retry review and Export PGN buttons,
built hidden on every card for the rare replay that falls back to PGN: 120
cards took 150 ms with them and 87 without (round 164). They stay, because
the suite reads them on cards that do not show them
(`tst_game_history_screen`, `tst_app_message_routing`), so building them
only when shown would change those tests, which is the owner's call;
trimming `AppButton` itself (its e-ink refresh area and icon loader) saved
about 0.03 ms a button, not worth a change to every screen's control.

A board kept open through a long game holds its memory (round 165). The
soak opens a fresh board each cycle, so a scratch test played a random
300-ply legal game (python-chess) into one board a move at a time: each
move cost about 2 ms whether it was the 10th or the 290th (96–111 ms per
50 on Qt 6.4.2, 86–97 on 6.12.1), and 4,000 more frames of the final
position (clock syncs, a draw offer made and withdrawn every 20) took
0.1–0.15 ms each with memory flat (91 MB on 6.4.2, 103 on 6.12.1). Eight
such games opened one after another on the board, Home between them, held
at 95 MB on 6.4.2 and 103–105 on 6.12.1 from the first game on.

Review builds its score sheet once when a replay opens (round 162). A
random game of 80, 160, 300 or 600 plies, analysed and with clocks, took
79–135, 116–176, 224–248 and 411–471 ms to open, plus a 25–104 ms frame
(Qt 6.4.2 and 6.12.1); with no score sheet it took 30–38 ms at any length.
`main.qml` hands Review its moves, positions, clocks and analysis one after
another, and the sheet's Repeater, given `moveRows()` itself, rebuilt every
line whenever a line's text changed: once for the moves, again for the
clocks, again for the analysis. The Repeater is now keyed by the line count
and each line reads its moves from `sheetRows` by index, so clocks,
judgments and numbers arriving later fill the same lines. Opening now takes
45–60, 67–81, 96–129 and 176–199 ms, plus a 14–59 ms frame. Every line is
still built when Review opens, as existing tests read every line's cells;
each costs about 0.45 ms. Stepping through the game (1–5 ms, then a 9–22 ms
frame) and Back (11–27 ms, then 17–71) did not change. The builds thrown
away also held memory: a copy of the memory soak that reviews the 300-ply
game each round (and steps to its end) held at 191–196 MB on Qt 6.4.2 and
244–253 on 6.12.1 with the old sheet, and at 143–153 and 177–185 (level
from round 550) with this one, and its 800 rounds took 305 s instead of
503–525. `tst_review_sheet.qml` (6 tests) checks that the lines built on
open stay while clocks, analysis, a later start and other moves of the
same length fill them, and that a change of length or a Black-first start
reshapes the sheet correctly; all 8 mutations of the change fail it. With
rounds 159 and 160 in, the monkey passed seeds 1 to 8 (about 2,950 steps
each) on Qt 6.4.2, and with round 162 as well on 6.12.1, each from a fresh
harvest.

An independent review of rounds 159–162 (round 163) found the Review sheet
and the page-built boards sound, and two narrow ways the games a returning
Home starts from could differ from what the account list knew; both showed
for one look, until the backend's cached list replaced them. A read that
landed after a board had shown a turn (the opponent's reply to a move, while
the read asked for after the move was out) was kept as Lichess gave it, so
the return showed the turn and thumbnail from before the reply; the account
list and a cached list's replay already keep such turns. `main.qml` now
gives `HomeReadState.rememberGames` the read's rows with the turns seen
while it was out (`gamesWithTurns`, which a cached list's replay shares),
under the account list's rule: a turn seen before the read was asked for
gives way to it. And a game heard to finish before any list was kept (just
after sign-in, before the first read landed) had no list to keep it, so a
read a moment behind Lichess put it back in the return; the games
`main.qml` has heard finish since its last read now join the kept list's.
The review also noted that Home restored its games, and built the first
page's boards, before `main.qml` gave it the chosen colours, pieces and
highlights, so a non-default look built those boards twice; they are now
given first. With dark mode, the blue board and Merida pieces, the first
Back to Home with 50 games took 67–70 ms before its frame and now takes
50–53, and later ones 48–49 rather than 53–57 (Qt 6.4.2; the default look
costs what it did). `tst_home_last_games.qml` (5 tests) covers both turns, both kinds
of finish and the look, and fails on the code before; all 12 mutations of
the change fail it or `tst_app_message_routing`, including one that lets
every turn seen outrank a read. Round 162 also passed the monkey on Qt
6.4.2 (seeds 1 to 8, about 2,950 steps each), and round 163 on 6.12.1.
In the AppLoad emulator at round 163's head (round 166), with the real
backend and the stand-in holding the list read 0.5 s and the ratings read
0.3 s (`PLAYING_AFTER=0.5 SIGN_IN_AFTER=0.3 INCOMING=stay`), Back to Home
drew the game, the cached-list note, the ratings and the challenge 19 ms
after the tap, the fresh read replaced them at about 0.5 s, "Loading your
games…" never showed and nothing was logged.

Round 167 played a 120-ply game in the AppLoad emulator: the app sent
White's 60 moves through the real backend, the stand-in answered with
Black's (`OPPONENT_MOVES`), the app resigned, and History opened the game in
Review. The stand-in's export then carried no `clocks` or `analysis`, which
lila sends for a timed, analysed game, so a scratch wrapper added both; the
stand-in now exports a timed game's clocks and, with `ANALYSIS`, its
analysis (below). Review built its 60 score-sheet lines once at round 163's head and
three times (180 builds) at round 161's, and its first frame came 199–209 ms
after the tap against 284–313 (three runs each). Both showed the same sheet,
matching python-chess's moves (the first line "b3" at 10:00, the fourth ply
"Nf6" marked ?! at 9:57, the last "Ra7" at 8:30). Stepping (6–13 ms to the
frame) and Back to History (41–58 ms) were the same in both, and nothing was
logged. Against the stand-in's own export (`ANALYSIS=1`, round 169) the same
game listed its summary in History (6 inaccuracies, 9 mistakes, 15 blunders,
no accuracy, so the card says "Accuracy n/a"), and Review got all 120
clocks (the times played, 9:50 to 9:44) and judgments, its sheet built once.

A long session in the AppLoad emulator (round 168) ran the packaged app at
round 163's head with the real backend for 50 minutes: 516 rounds of Home,
History, Review of a finished game (stepped to its end and back), Back,
Settings, New game and the finished game's board, against the stand-in
with clocks and analysis in its export. The app's resident memory averaged
147.8 MB over rounds 50–150 and 148.1 over rounds 450–516 (146.5 to 149.5
throughout); the backend's averaged 18.05 MB, then 18.16, 18.22, 18.26 and
18.28 over each later hundred rounds, adding less each time, as the router
soak's allocator settling does, with 15 open files and 5 threads from start
to end. No round stalled and nothing was logged.

At rest the packaged app draws nothing (round 170, AppLoad emulator, frames
counted while each screen sat untouched): Home, a board before the first
move, a board whose opponent thinks before the clocks start, a finished
game, History, Review, Settings and New game each drew 0 frames in 12–20
s. A running 10-minute clock drew 2 frames in 20 s on the player's turn and
1 in 17 s on the opponent's, the 10-second cadence above a minute. On a
30-second game left to run out, the player's clock drew 0:26, 0:21 and
0:16 five seconds apart, then each second from 0:14 to 0:01, "<1s" and 0:00
at the flag, one frame each. Within a band the refreshes keep the clock's
own phase (whole-second crossings counted from the last time Lichess sent),
so the numbers shown are not round, and the main clock goes from 0:16 to
0:14, as the band of one-second refreshes begins at the 15.0 s crossing.
Refreshing on round numbers instead (0:25, 0:20, 0:15) would change the
cadence cases `tst_app_message_routing` and `tst_top_corner_layout` pin, so
it is left to the owner.

Review's jumps to judged moves (round 171, AppLoad emulator, the same
120-ply game against the stand-in with `ANALYSIS=1`) went where lila's
next-move rule puts them. Review options listed "Next inaccuracy ?! (6)",
"Next mistake ? (9)" and "Next blunder ?? (15)", the counts in the History
card's summary from Lichess; the opponent's caption gave 7, 9 and 15. From
the start, each row and then the panel's "Next ›" stepped through the
player's moves of that kind and wrapped back to the first, and "Next ›" on
an opponent's blunder stepped through the opponent's 15 and round again:
53 jumps, each to lila's next move of that kind by that side, each closing
Review options and leaving the move's line on the shown page of the score
sheet. Every judgment line ("Blunder. Best: 7… fxg6") matched the best move
python-chess names for that position, with the right move number.

The same check on a game from a position with Black to move (round 172,
"r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 17", 81
plies, the player White) passed as well. The repository's stand-in takes
only positions with White to move, which its tests pin, so this run used a
scratch copy that lets Opp move first from such a position. The score
sheet began "17. … Qf6?!" and ended on line 57, 41 lines in all; every
judged move's side matched python-chess's; Review options' counts (0, 3
and 33, the inaccuracy row disabled) matched the History summary; and 58
jumps, the player's and the opponent's, each went to lila's next move of
that kind by that side, with judgment lines numbered from move 17 ("Blunder.
Best: 18… Qxg5").

A takeback to the very start of such a game (round 174, the same position,
the player Black and so first to move, with the scratch stand-in) also
behaved as lila's rules have it. The board opened on "Your move" with
Abort offered and no Takeback; after the player's move it read "Waiting for
opponent" with Abort still offered; after Opp's reply Takeback was offered
and Abort gone. The takeback, once Opp accepted, put the board back at the
starting position with no moves, "Your move", Abort offered again and
Takeback not, and the game went on from there to a resignation.

Explore in Review from that position (round 176, the 81-ply game above,
from its first position): three moves made on the board read "17. … Nf6"
and "18. Ng5 d5" in the line, and the position after them was
python-chess's (`r1bqkb1r/ppp2ppp/2n2n2/3pp1N1/2B1P3/8/PPPP1PPP/RNBQK2R w
KQkq - 0 19`). The opening explorer was asked
with the game's starting position and the moves played from it
(`fen=…+b+KQkq+-+3+17&play=g8f6,f3g5,d7d5`), as lila's explorer takes them,
and the cloud with the position reached; its best line read "best 19.
Bxd5". The stand-in lists no games that deep, so the explorer's table was
empty.

At round 163's head the full suite passed (3566) on Qt 6.4.2 and 6.12.1
(round 173). A second, independent review of round 163's change (round 175)
found no bugs: the fresh read's turns follow the account list's rule, the
finished set stays per account and is cleared on sign-out and account
switch, and late answers for an older read are dropped. It found two
places where the tests would miss a regression, both now covered in
`tst_home_last_games.qml` (7 tests): a failed read that hands back the
backend's cached list keeps a game heard to finish out of the return, and
a read that already has the turn and position a board showed while it was
out (the placement alone, as the backend lists it) keeps its own row with
its time left. Dropping the finished games from the failed read's list, or
treating every fresh row as moved on, now fails one of these; before, each
passed the file's five tests.

Hour clocks fit Review's score sheet (round 177, a scratch test on the six
canvases, each move's clock at 1:30:20 or so). The sheet's cells are 178–183
px wide, too narrow for the clock beside the move, so it sits under it, and
its right edge reaches 111 px: it fits on every canvas. The only move that
shrank was "Nbxd7+??", from 36 to 34 px (33 turned), which the cell's
horizontal fit allows.

Real games Lichess analysed come through Review as Lichess shows them
(round 178): 226 analysed games from public Lichess exports (92 standard,
109 From Position, 25 Chess960; 12,699 plies, 3,088 judgments), each turned
into Review's per-move analysis by the backend's own code and opened from
History, on the six canvases, under Qt 6.4.2 and 6.12.1. The backend's positions matched
python-chess's at every ply; each side's counts of each kind matched
Lichess's summary for that player; the jumps from the start (4,205) went
through that side's moves of that kind in order and wrapped back to the
first; every ply's evaluation read as lila's `renderEval` writes the
export's score ("+0.7", "#-3"); and every judgment row held Lichess's
comment and suggested line, numbered from the judged position as
python-chess numbers it, cut only at whole moves. On the 954-px portrait
canvas 3,042 lines lost moves and 46 fit whole; none was elided, and on the
landscape canvases one line kept only its first move. Reading a move's side
from its ply's parity instead of its position fails 9,310 of these checks.

`tst_real_game_replay.qml`'s checks also hold on every real game we have
(round 179, a scratch fixture of 1,660 exports: standard, From Position and
Chess960; 89,002 plies with 55 en passant captures, 246 promotions and 88
Chess960 castles, 12 moving only the king and 17 only the rook). In Review,
every position's last-move squares, checked king, side to move and move
label, and every game's score sheet, matched python-chess's; on the live
board and through its history, 203 of them (all 83 Chess960 games and 120
others) matched in position, marks, material and trays. A Chess960 castle is
marked from the king's square to its rook's, as Lichess marks it; marking
the king's own squares instead fails 65 of the 88. A test that opens
thousands of screens in one loop needs `wait(0)` between them: the old
screens are deleted on the event loop, and without it this run ran out of
memory, where with it it stayed near 250 MB.

Lichess's longest opening names (round 180, the 3,177 names of
lichess-org/chess-openings, up to 99 characters such as "Queen's Pawn Game:
Accelerated London System, Steinitz Countergambit, Morris Countergambit
Accepted") fit History's cards on the six canvases: two lines at most, cut
between words where they run over, never past the edge. Review's start
panel, though, let Qt elide them inside a word ("…London Sy…") on every
canvas. It now cuts them between words as History does (the shared
`ChessDisplay.fitAtWordBoundary`), and Review options still show the whole
name; `tst_game_review_layout.qml` checks this on the Move's two canvases.
The opening explorer wraps the same name, with its ECO code, to three lines
and pages the rest: with twelve moves listed, Close stayed on screen and
every move was reached in one to four pages on each canvas (round 181).
Four monkey seeds of about 2,950 steps each passed on Qt 6.12.1 after the
change.

The board's Game actions menu repeats the top bar's description in full,
and on one line: the longest the backend writes, "Rated Classical • From
Position • 180 min + 180 sec/move", was 28 px wider than the card on every
canvas, and printed over its border (round 182). It now wraps, and only
between the parts ("Rated Classical • From Position •" / "180 min + 180
sec/move"): `ChessDisplay.partLineWidths` gives each line the width of the
whole parts that fit, which `onLineLaidOut` applies, so the text itself
stays the top bar's. A part wider than the card wraps between its words.
`tst_live_layout.qml` checks the breaks on four canvases and after a turn,
and `tst_chess_display.qml` the widths. The new `tst_text_bounds.qml` then
fills every screen with the longest values (20-character names of the
widest letters, a titled provisional 2999, this description, the longest
opening name) and checks, on the six canvases and after turning, that no
shown text runs past its own width or the screen: it found only this menu.
A scratch copy of the monkey that gave half its replies these longest
values and ran the same check after every step found the menu on the old
code in two seeds of 3,000 steps, and nothing on the new, nor in eight more
seeds at 5f1a775, four on Qt 6.12.1 and four on 6.4.2. Full suites:
3,570 of 3,570 at f74e212 on Qt 6.5.3, 6.8.3 and 6.9.3; 3,722 of 3,722 with
this change on 6.4.2 and 6.12.1.

Three more layout checks followed, each first as a probe in a scratch
copy of `main.qml` that looked at every frame Qt drew while the whole suite
ran, on the six canvases. No shown text ran past its own width or the
screen, on Qt 6.4.2 or 6.12.1 (round 184; the same probe caught the menu
above on the old code). No shown text was painted over another unless an
opaque card lay between them (round 185). The only reports came from five
double-tap tests that emit `frameSwapped` by hand straight after opening
Settings, before Qt has laid it out; they are not frames Qt drew. And a
tap on the middle of every shown control reached that control, not some
other touch area painted over it (round 186). Two
new tests keep these, on the screens `tst_text_bounds.qml` and
`tst_touch_bounds.qml` open, on three canvases and turned onto the other
three: `test_noTextDrawnOverAnother` caught a dialog title moved onto the
dialog's first line and a History card's details moved onto its meta line,
and `test_aTapOnAControlReachesIt` caught a stray touch area left over the
board's toolbar. Some touch areas are left out of the tap check, because
they are meant to take the tap:

- a touch area of a quarter of the screen or more (a dialog's backdrop
  means the dialog is open over the control). Since round 321's
  window-wide watch, which the test counts as a touch area, every tap
  met this case first, so the check has passed without looking: see
  `touch-bounds-point-handlers.patch` (round 345);
- the result card's tap guards, which hold its buttons for a moment on
  purpose;
- a panel's own background touch area, under the panel's contents;
- a control under an opaque panel.

Full suites with the two tests: 3,866 of 3,866 on Qt 6.4.2 and 6.12.1.
Both probes then ran on every frame through eight seeds of the scratch
long-values monkey, four on each Qt, about 2,950 steps each (round 187).
They found no overlap and no stray touch area. The only reports were the
touch areas the monkey itself lays over texts to see that they are drawn.

`tst_theme_contrast.qml` holds the theme's colour pairs to 4.5:1. Round 188
measured the screens themselves. It took each shown text's colour as drawn,
through its own and its ancestors' opacity, against the first opaque fill
painted under the middle of its text. That covered the same 24 screens, on
paper and in dark mode. Everything was at least 4.84:1, the lowest being
black coordinates on dark-mode brown squares. `tst_text_bounds.qml`'s
`test_everyTextContrastsWithWhatIsUnderIt` keeps this. It caught a muted
colour lightened to 2.2:1 and a History line dimmed to 45%.

One case is not on those screens: a king in check on an edge square. Its
square's coordinate then lies partly on the red check disc: about a tenth of
the glyph on a live square, up to two fifths on a 60 px one. On a light
square the coordinate's deep tone of the palette's dark shade falls to 2.5:1
against that red. A square in check now draws its coordinates in black,
4.6:1 on the disc (4.8:1 in dark mode) and more on the square and the
disc's paper ring. Out of check, the light squares keep the deep tone.
`tst_board_square_marks.qml` checks every palette and shade, and that the
labels do reach the disc on 100 and 60 px squares.

A render of the marks over a labelled corner square showed three more
cases. The selection frame, the premove dashes and the capture wedges are
drawn over the corners, deeper than a label can step in without running into
the piece. They left only scraps of the labels, such as a stray stroke of
the "1" and the top of the "a". A square now hides its coordinates while one
of those marks shows, and shows them again when the mark goes. The move dot,
the check disc and the last-move outline keep them; the labels still step
inside the outline. `test_marksOverTheCornersHideTheCoordinates` covers each
mark and its clearing. Full suites with the round's tests: 3,916 of 3,916 on
Qt 6.4.2 and 6.12.1.

Round 189 measured the controls the same way. It took each enabled
control's outline: a button's frame or fill, or the row or tile rectangle
around a touch area. It read that outline against what is painted 4 px
outside each edge, on the same 24 screens on paper and in dark mode. Paper
was clean. Dark mode had 16 controls under the 3:1 a control's outline
needs, all for one reason. The accent's deep blue is 2.7:1 on the dark page
and 2.2:1 on a card. It was the only edge of every primary button (New game,
Find an opponent, Accept) and of the highlighted board buttons (Draw offer,
Back to game). It also marked states the scan does not reach: a focused
field's frame, which came out fainter than the unfocused one, the selected
segment or New game mode, a switched-on toggle, and Home's your-move and
invitation rails. The critical red (Resign, Sign out) is 1.8:1 on the dark
page. No blue can be 3:1 on a dark card and still hold the white label at
4.5:1 on itself.

So `Theme.qml` now has `accentEdge` and `criticalEdge`. In dark mode they
are light tones of the two hues, 6.4:1 and 5.8:1 on a card. On paper they
are the fills themselves, so paper is unchanged. Edges, frames and rails use
them, and fills under a label keep the deep tones. A filled button in dark
mode also takes a 2 px outline in its edge tone. A selected segment or New
game mode takes a 2 px edge, which on paper is the fill's own colour.
`tst_text_bounds.qml`'s `test_everyControlOutlineStandsOutFromThePage`
holds the screens to 3:1. It failed the 14 dark-mode screens on the old
theme, and caught a paper outline lightened to `#c8c0b0` on 23 screens. The
new `tst_dark_mode_edges.qml` holds each control and state the scan cannot
reach. Full suites with the round's tests: 3,972 of 3,972 on Qt 6.4.2 and
6.12.1.

Round 190 checked two floors the theme sets, across the same 24 screens on
all six canvases. One floor is the ~9 mm finger target (`touchTarget`, 96
px). Measured on each panel's own density, every enabled control was 96 px
or more across: 9.2 mm on the 264 PPI Paper Pro Move, 10.6 and 10.8 mm on
the 229 and 226 PPI panels. The other is the caption size, the legibility
floor (`fontCaption`, 30 px). No shown text was set below it. Both now hold
in the suite on three canvases, as opened and turned.
`tst_touch_bounds.qml`'s `test_everyControlIsAFingerWide` caught every
screen with a planted 72 px touch target. `tst_text_bounds.qml`'s
`test_everyTextIsAtLeastTheCaptionSize` caught 63 of 72 rows with the small
role set 4 px under the floor. The three Home screens passed because they
show no text in that role. Full suites with both tests: 4,116 of 4,116 on Qt
6.4.2 and 6.12.1.

The contrast and outline tests run on the 954×1696 canvas. Round 191 ran
both checks in a scratch copy on the other five canvases, on paper and in
dark mode (240 screen states). Every text held 4.5:1. Every control's
outline held 3:1 except one reading. In landscape the top bar's "2
challenges" chip ends 4 px above the bar's 2 px divider rule, and the
check's sample point 4 px below the chip lands on that rule. Against the
page on its other three sides the chip is 6.1:1 on paper and 7.8:1 in dark
mode.

Round 192 put both checks into a scratch copy of `main.qml` as a probe
that measured every frame Qt drew while the whole suite ran, once as the
tests set it and once with dark mode forced on (10,482 frames, 5,919
distinct states, both modes together). That reaches the passing states the screen tests
don't open: confirmations, notices, held and failed chat presets, the
draft and challenge chips. No text came under 4.5:1. The only control
readings were the same divider sample: the "Unsaved variations" and
challenge chips also sit above it in portrait, at 2.2:1 on paper and
2.6:1 in dark mode against the 2 px rule. Eight seeds of the long-values
monkey on Qt 6.12.1 (about 2,950 steps each, four forced dark, turning
across the six canvases) gave only that reading. A planted muted text of
3.2:1 and the old dark accent edge were caught on 342 dark-mode readings
of one test file. With the probe in place, one existing check,
`verify(waitForRendering(title))` in `test_statusStripMarksWhoActs`,
times out. The probe reads each text's layout on every frame, so no
frame is left to draw. The test passes without the probe.

Round 193 put a probe in a scratch copy of `main.qml` that logged every
shown text whose layout reported itself cut short, on every frame of the
whole suite and of two long-values monkey seeds. Three cuts were real.
The board's top bar left the title 681 px on the 954×1696 canvas beside a
short account name, and 447 px beside a 20-character one. Every
description the backend writes was wider: "Rated Blitz • 3 min + 2
sec/move" is 689 px at the title size, "Rated Correspondence • 3
days/move" 814 px. A scratch measurement of 11 descriptions × 2 accounts
on the six canvases found all 22 rows at 954×1696 cut. The board names the
account in its own player bar, so the top bar now leaves it out there
(`navigationShowsAccount: false` on `BoardScreen`), which gives the title
841 px. A title still too wide steps down toward the caption size
(`fontSizeMode: Text.HorizontalFit`, `minimumPixelSize: fontCaption`).
The title's text stays the full description, as the tests require. After
the change no description was cut during play on any canvas. Once a game
ends and Back shows, 6 variant descriptions at 954×1696 would need 24–28
px and are elided; the Game actions menu shows each in full. History's
"Unknown" result is 167 px at full size in a 152 px column; it now steps
down to fit (32 px), with the caption size as the floor. The page counter
was sized by "5 / 5", but the bundled font's digits differ in width ("1"
15.5 px, "5" 23.0, "4" 24.3), so "3 / 5", "4 / 5", "2 / 7" and "10 / 11"
lost their ends on ordinary move-list and History pages. It is now sized
with every digit measured as the widest one. Both measurements read their
`FontMetrics`' font in the binding: a binding that only calls
`advanceWidth` is first worked out before the metrics take their font,
and is not worked out again. That left "Unknown" measured at the default
size (55 px) until the new History test caught it. Left as they are: the
unsaved-variations chip squeezes short titles to 94–114 px. "Game" and the
114 px "History" now fit at a smaller size; at 94 px "History" and
"Settings" still lose their ends. The review error after a game, the
final position notice and the status strip's "Draw offered · The
connection to Lichess failed. Try again." are cut in rare states, and
tests pin their texts. Long names and chat lines are elided by design.
New tests, each failing on the code before this round:
`tst_live_layout.qml`'s `test_theBoardTitleShowsTheDescriptionWhole`,
`tst_game_history_screen.qml`'s `test_aResultWiderThanItsColumnStepsDownWhole`
and `tst_eink_paged_flickable.qml`'s
`test_aFooterPagersCounterShowsEveryPageWhole`.

With the fixes, the probe's run of the whole suite went from 52 distinct
cuts to 33. Of the 20 that went, 13 were top-bar titles (12 on the
board), 6 were "Unknown" on each canvas and 1 was "4 / 5". The only new
entry is the From Position description above with Back shown, now cut at
666 px rather than 549. Full suites: 4,126 of 4,126 on Qt 6.4.2 and
6.12.1.

Round 194 took up the short titles. Tests pin the chip's labels, so the
title side gives way: Back shows only its chevron when the title would not
fit whole beside its label even at the caption size, the way iOS's back
button gives way to the title. Back stays a 96 px touch target going to
the same place, and its label returns once the chip goes. On the 954×1696
canvas, "History", "Settings", "New game" and "Review" beside "Unsaved
variations · Reopen" or "Draft retry available shortly" now have 185–205
px and show whole. Beside shorter chips, and on the other canvases, Back
keeps its label. The decision uses Back's labelled width and the title's
width at the caption size, both measured apart from the title's own
layout, so it sets up no binding loop. A scratch check over 170 bars (four
widths × seven titles × six chips) found the measured width equal to
Back's real one in every row where the label showed. Finished games gain
from it too: with Back shown at 954×1696, 2 of the 11 descriptions are
still cut rather than 3. The From Position and King of the Hill
descriptions would need 27–28 px. `tst_top_bar.qml`'s
`test_backGivesUpItsLabelBeforeTheTitleIsCut` fails its three long-chip
rows on the previous code. Full suites: 4,132 of 4,132 on Qt 6.4.2 and
6.12.1.

Round 195 took up the cuts in rare states. A failure beside an open offer
is named after it ("Draw offered · The connection to Lichess failed. Try
again."). Accept and Decline keep their 220 px each, which leaves the
status 364 px on the 954×1696 canvas, so it needs three lines at the
caption size. The status band is 108 px tall, and three lines at 30 px are
111 px as Text lays them out (37 px each, a little more than the font's
36.3 px line spacing). So "Try again." was cut. A status that needs three
lines at the caption size now draws them about 4% closer, which is just
enough (107.5 px). A hidden copy of the status, wrapped at that size and
width, gives the line count and Text's own line height. One that fits in
two lines keeps its size and spacing: the first try drew every wrapped
status closer, and `test_aLongNoticeWrapsInTheBandBeforeItElides` caught
two-line notices at the label size coming out 1 px short of two full
lines. The final-position notice ("Final position unavailable · showing
last loaded position", 784 px) sat on one elided line in its 432 px slot
beside the status; it now wraps to the band's two lines (three since
Round 224, which also makes the status leave it room). The review error
in the waiting-review pair stays capped at two lines. Its height comes out
of the board's room, and at 660 px only "PGN." is lost, beside the Export
PGN button. On Home with both chips up (eight invitations and a saved
draft) the app's name gets no room and lays out no line. Home needs no
name to be recognised, so that stays too. New tests, each failing on the
code before this round: `tst_board_prompts.qml`'s
`test_aFailureBesideAnOpenOfferShowsWhole` (draw and takeback) and
`tst_app_message_routing.qml`'s
`test_theUnavailableFinishNoticeShowsWhole`. Full suites: 4,135 of 4,135
on Qt 6.4.2 and 6.12.1.

Round 196 measured names against their slots. Lichess names run to 20
characters, and realistic ones that long (Alexander_Petrovich7,
MagnusCarlsenFan2024) are 370-436 px at the board's body size. A player
card leaves its name 359 px in portrait beside a title and a rating, and
265-350 px beside the landscape board, so each was cut there; a sent
challenge's Withdraw leaves its name 406 px on the 954 px canvas, where
"GM" and such a name are 558-618 px at the heading size. Both names now
step down to the caption size before they elide, as the top bar's title
does. Over two such names, title and rating on every screen and canvas,
the board cards cut 56 times before and 36 after, the sent row twice
before and once after. What stays cut is a titled opponent's name beside
the landscape board (265-273 px against 323 px or more at the caption
size) and the widest names elsewhere. History, Review and Home's game rows
already show such names whole at full size, and their tests pin eliding
for names past Lichess's limit, so they are unchanged. New tests in
`tst_text_bounds.qml`, failing five rows on the code before this round:
`test_aLongNameStepsDownOnAPlayerCard` and
`test_aLongNameStepsDownOnASentChallenge`, on all six canvases. Each
measures the name at full and caption size against its room and expects it
whole at full size, whole and smaller, or elided at the caption size. Full
suites: 4,147 of 4,147 on Qt 6.4.2 and 6.12.1.

Round 197 put the backend's longest messages in every slot that shows one.
A probe swapped each message the suite's replies carry for the longest the
backend sends (100 characters of its own, and Lichess's reasons passed
through up to 240) and noted every text that came out cut. Of 28 slots,
four cut. A game action's failure beside an open offer sat in the room
Accept and Decline left it: 220 px each, though their labels are 101-106
px at the caption size, left the status 364 px in portrait and 270-280 px
beside the landscape board. Over ten realistic reasons, both offers and
the six canvases, 66 of 120 statuses lost their ends ("Takeback offered ·
Lichess is having trouble. Try again shortly."). The buttons are now 160
px; the status gets 484 px on the 954 px canvas and 390-400 px in
landscape, and 16 stay cut: the four longest reasons (55-63 characters)
beside the landscape board. The offer's name stays in front of the reason,
so Accept never reads as an answer to the notice, and that cut stays. The
waiting-review pair's error was held to two lines even with no board drawn
yet ("Game ended · waiting for the final position"), where nothing gives
way for a third. Lichess's "Lichess runs two game downloads at a time per
account, and two are running. Try again shortly." needs three lines of the
660 px column and lost its end on every canvas; with no board it now shows
whole, and under a frozen board it stays at two. Chat presets' caption cut
only past realistic chat lengths, and Review's position status only for
messages AnalysisFailed never carries, so both are unchanged. New tests in
`tst_text_bounds.qml`, failing 48 rows on the code before this round:
`test_aFailureBesideAnOfferShowsWhole` (ten reasons on the portrait
canvases, the six shorter ones beside the landscape board, draw and
takeback) and `test_aReviewErrorWithNoBoardShowsWhole` (six canvases).
Full suites: 4,249 of 4,249 on Qt 6.4.2 and 6.12.1.

Round 198 checked the README against the code. Its layout named
`settings.rs` for the token (`credentials.rs` saves it) and `stream.rs`
for the held-open streams (it parses NDJSON lines; `client.rs` opens the
streams and `backend_app.rs` keeps them), and it left out a dozen backend
files, the router test, `frontend/stress` and `screenshots`,
`docker/tablet-rcc` and most scripts; it lists them now. "Dark-first"
became a high-contrast theme with a dark mode (the app starts in light
mode), "per-user toggles" became toggles (one `settings.json` per tablet),
Chess960 games are named among the replayable ones, and the live status is
a band, not one line. The README's images all dated from 5 December,
before the board's top bar gave the account's room to the title, Resign's
cancel became Keep playing, the actions card was pinned to the top, New
game gained Standard and Chess960, evaluations dropped a trailing zero and
dark mode's switches gained an outline. Sixteen are replaced from
`scripts/ui-screenshots.sh` (which writes to `ui-screenshots/` whatever
`OUT` says), downscaled to 600 px wide and saved as 256-colour PNGs like
the old ones; the four Settings and sign-in images were unchanged. Each
README image and its capture: cloud-eval review-04-cloud, explore
review-07-explore, game-history history-01-page1, game-over
live-40-game-over-rematch, home home-00-games, live-actions
live-22-actions, live-board live-01-your-move, live-moves live-24-moves,
live-play live-03-selected, new-game seek-31-rating-range,
new-game-challenges seek-06-challenge, resign-confirm
live-35-resign-armed, review review-02-mid-judgment, review-menu
review-09-menu, settings 12-settings, settings-dark 13-settings-dark,
settings-gameplay settings-confirm-moves, settings-themes
settings-board-green-dark, sign-in login-06-qr, sign-in-token
login-14-token.

Round 199 backtested head (e81d884) after rounds 195-198. The UI audit
(`scripts/ui-audit.sh`) visits 51 states with 0 findings, and its
self-test sees all 13 checks fire. All 67 files in `frontend/ui` pass
qmllint with the suite's settings. The monkey ran four new seeds (197-200,
about 2,950 steps each) on a fresh harvest of the suite's replies (90
message types, 1,567 messages): no failure and no warning on Qt 6.12.1 or
6.4.2.

Round 200 was an independent review of the UI changes since a9d79f2
(rounds 180-197). It found no binding loops, no measure that fails to
re-run, and no text that the changes cut or let run over, and it raised
three minor points. First, the board's top bar left the account out even
while no board was drawn, so during "Loading game…" and while a finished
game waited for its final position nothing on screen named the signed-in
account. The top bar now names it until the board, and with it your own
player card, is drawn (`navigationShowsAccount:
boardScreen.awaitingBoard`);
`test_theTopBarNamesTheAccountUntilTheBoardIsDrawn` in
`tst_text_bounds.qml` checks both waits and the drawn board on the six
canvases, and fails on all six without the change. Second, Back gives up
its label even where the title is still cut beside the chevron alone (a
variant description on the 954 px bar). This is kept: the chevron alone
gives the title about 90 px more, so more of it shows. Third, a sent
challenge's rating follows a stepped-down name's baseline, which puts it
up to 6 px above the name line at the 30 px floor. This is kept too: it
stays inside the row's top padding, clear of everything else, and on the
name's baseline.
With the change the full suite passes, 4,255 of 4,255, on Qt 6.4.2 and
6.12.1.

Round 201 read every one of the 282 captures (`scripts/ui-screenshots.sh`)
for how each screen looks and reads, three reviewers apart, and checked each
point against the tests before changing anything. Five changes came of it,
each with a test that fails without it on Qt 6.4.2 and passes on 6.4.2 and
6.12.1:

- **A failed save keeps the restored switch in view.** On the 954 px canvas
  Board display and Gameplay share a page; a failed save of Premoves showed
  the notice, and the plan the notice brings kept Board display at the top,
  which pushed Premoves, the switch just put back, onto the next page.
  While the notice stands and you have not moved since, the new plan opens
  on the page that shows that switch (`SettingsScreen.replanAnchor`);
  `test_aFailedSaveKeepsTheRestoredSwitchInViewAsTheNoticeReplans` in
  `tst_settings_screen.qml`.
- **Moves keeps its label while you look back.** Viewing an earlier move,
  the row is Actions | Moves | Return to live, and Moves at a finger's width
  (96 px) shrank "Moves" against its outline; it now takes its label's width
  plus the small spacing on each side, and the other two keep the rest
  (Actions still the wider); `test_movesKeepsItsLabelWhileViewingHistory` in
  `tst_live_layout.qml`.
- **Sign-in's step 2 follows a failure or a wait.** Beside "Sign-in didn't
  finish" or "Lichess asked to wait", step 2 still said "The code appears
  below in a moment." or "The code works for 5 minutes."; it now says "Try
  again shows a new code." (`codeLifetimeText()` itself is unchanged);
  `test_theCodeStepFollowsAFailureOrAWait` in `tst_login_screen.qml`.
- **Export PGN names the file.** The dialog opened on "Save game abc12345 as
  a PGN file."; it now reads "Save this game as a PGN file." over "It is
  saved on this tablet as abc12345.pgn.", the name the backend gives the
  file (`pgn_export.rs`); `test_exportNamesTheFileBeforeTheSave` in
  `tst_app_message_routing.qml`.
- **A failed sign-out says the tablet is still signed in.** The backend
  removes the saved token first, so a failure leaves the account signed in
  and usable; a muted line under the reason now says so
  (`settingsLogOutStillSignedIn`); `test_aFailedSignOutSaysTheTabletIsStillSignedIn`
  in `tst_settings_screen.qml`.

Kept, because a test pins the present text or layout, or because the
present design is deliberate: "Draw on board", Review's "Next ›", "Lines"
and "Menu", New game's "Near:" and "no Rapid rating", History's filtered
empty detail, "Opening game…", the no-start "First move deadline missed"
(lila always names a winner for a no-start, so a History row without one
cannot occur), "Drawing · tap or drag", the Actions state labels, "Move in
~", "Disconnected", "Opponent left", the Explore wording, "Random color",
"Casual · White", "Posting seek", the Game actions title that repeats the
description (round 182), the result card's reserved chat line, the
backend's own wording ("•", "limited"), the TRY marker's small capitals,
and History's "Review unavailable · Export PGN" (tapping the row exports).
Four more are left for the owner, each needing a test change or a design
call: Home's ratings notice kept whole on the next page would move the
ratings off the page that `tst_home_screen.qml:676` pins; the sign-out note
keeping "lichess.org/account/oauth/…" whole on one line needs word joiners
in the text that `tst_app_message_routing.qml` and `tst_login_layout.qml`
compare exactly; two reviewers found the coordinates hard to read under the
wide merida and chessnut pieces, but moving them above the pieces would
clash with the contrast probes; and the TopBar's dot sits one dropped
glyph's width from an elided account, which happens only past 40% of the
bar (a 20-character Lichess name fits on the 954 px canvas), and moving it
would break the dot-before-account rule the tests pin. On the token page a
token error takes the slot of the no-camera instructions, so a reader with
no camera loses them just when the token was refused; showing both would
grow the form toward the keyboard, and `tst_login_screen.qml` pins the
shared slot (its height is the notice's), so this too is the owner's call.
With the changes the full suite passes, 4,260 of 4,260, on Qt 6.4.2 and
6.12.1, and qmllint reports nothing in the four changed screens.

Round 202 ran the round-201 changes in the AppLoad emulator (the packaged
resources.rcc at head, the real backend, the stand-in Lichess) with real
write failures. A small LD_PRELOAD shim made the backend's writes in its
config folder fail with EROFS while a switch file existed: creating a
`.remarkable-lichess-*.tmp` file (every atomic save, settings and PGNs
alike) and removing `token`. AppLoad passes the backend most of its own
environment but not LD_PRELOAD, so the shim has to go in a wrapper put in
place of `backend/entry`; set on appload alone it never reaches the
backend. What the emulator showed, on the 405×540 window:

- A failed save of "Extra resign confirmation" (the last Gameplay switch)
  showed "Settings not saved · The tablet would not let the app save its
  settings. · Your last saved settings are still in use." with the switch
  back off and still on the page (3/4) the notice's plan opened on; the
  next page showed the account, and nothing was written.
- A failed sign-out showed "The tablet would not let the app remove its
  saved sign-in." with "This tablet is still signed in." under it, the
  token stayed, and Home then refreshed its games and ratings as before.
  With the fault off, Sign out removed the token, sent DELETE /api/token
  and opened the sign-in page on a fresh code.
- Export PGN from Review saved `exports/StandIn1.pgn` ("PGN saved ·
  Saved on this tablet:" over the path); Save again with the fault on
  showed "Could not save the PGN file. · Nothing new was saved. The
  earlier file is still here:" with the path, and the first file was
  unchanged to the byte, with no temporary file left beside it. Review
  saves at once, so the "It is saved on this tablet as ….pgn" line (shown
  before a save, from rows Review cannot open) stays the suite's to check.
- Viewing 1. e4 in a live game, the row read Actions | Moves | Return to
  live with "Moves" whole.

The stand-in had never served a PGN: `/game/export` answered JSON to every
request, so Export PGN against it always failed with "Could not download
the game's PGN from Lichess." It now answers lila's PGN when the Accept
header asks for application/x-chess-pgn, as the backend does: lila's tags
in its order (GameId among them, which the backend checks against the game
it asked for), then the moves with each one's `[%clk]` and the result.
`test_save_pgn_reads_lilas_pgn_with_its_game_id_and_each_moves_clock` in
`scripts/tests/test_standin_lichess.py` checks it (it fails on the old
stand-in), and the file's 58 tests pass.

Round 203 used the same shim on Review's saved lines. In Explore, 1. d4
with the fault on showed "Could not save variations." in red under "Line
from the starting position · 1 move", the line stayed on the board, and
no file was written; 1… d5 with the fault off cleared the error and saved
both moves. With the fault on again, 2. c4 failed the same way; Back to
History then showed "Unsaved variations · Reopen" in the top bar, and
Reopen brought Review back with the line, whose Lines dialog showed the
failure, "Retry saving" and "1. d4 d5 2. c4". With the fault off, Retry
saving wrote all three moves, the error and the button went away, and no
temporary file was left. Unsaved lines live only for the session (see the
note on `reviewVariationDrafts` in `main.qml`), so a restart while the
tablet refuses writes loses them; that is the design. One option for the
backend owner: a failed line save always reads "Could not save
variations.", while a failed settings save carries the OS error, which
lets Settings say "The tablet's storage is full." or "The tablet would
not let the app save its settings."; carrying it for lines too would let
Review say which.

Round 204 took the shim further. It now reads the error to give from
`EROFS_ERRNO` (30, read-only, unless set; 28 plays a full disk), which
AppLoad passes on to the backend as it does the other `EROFS_*`
variables. Starting with no saved token and the fault on, a token typed on
"Sign in with a token" was checked with Lichess (`POST /api/token/test`,
`GET /api/account`), then the page said "Could not save the verified
sign-in on this device." and kept the typed token; the app stayed signed
out and wrote nothing. Sign in again with the fault off opened Home and
wrote the token and the settings seeded from the account. With
`EROFS_ERRNO=28`, a settings toggle showed "SETTINGS NOT SAVED", "The
tablet's storage is full." and "Your last saved settings are still in
use.", with the switch back off. The sign-in page shows the backend's
reason as it comes, so a second option for the backend owner: that reason
is the app's only text that says "device" where 30 others say "tablet",
and like a failed line save it drops the OS error, which
`sign_in_removal_failure` already turns into "The tablet would not let
the app …" for sign-out.

Round 205 started the emulator with damaged files put in the config folder
before the app opened. A settings file cut off mid-value opened on the
defaults without a word (the backend's choice: settings never block a
start), and the next toggle wrote a whole file in its place. An empty
token file opened "Scan to sign in" without a call to Lichess, as no
saved sign-in does. A saved-lines file cut off mid-position was renamed
`<name>.json.<n>.set-aside` when the game's Review opened, which said
"Earlier saved variations for this game could not be read. They were
kept aside in another file, and new lines save afresh."; a new line in
Explore saved to a fresh file beside it, and Review reopened from History
drew the line without the notice. Nothing needed fixing.

Round 206 saved the PGN of the two variant games Review opens. A Chess960
game (`VARIANT=chess960`) castled king onto rook (`e1h1`, "4. O-O" in
Review); Export PGN saved `[Variant "Chess960"]`, its FEN and `[SetUp
"1"]`, and python-chess replayed the saved file as Chess960 through the
castle. A From Position game (`FEN=7k/P7/8/8/8/8/8/K7 w - - 0 1`)
promoted with check (`a7a8q`, "1. a8=Q+"); the saved file named `From
Position` and its FEN and replayed from it. The backend's PGN check took
both. A second stand-in test,
`test_save_pgn_of_a_game_from_a_position_names_its_variant_and_start`,
keeps the From Position export so; the file's 59 tests pass.

Round 207 had round 201's frontend changes reviewed by a fresh reader, who
confirmed one defect: a failed sign-out could leave Sign out, its reason
and "This tablet is still signed in." on a page the reader was not shown.
The reason and the note are laid out after `revealAccount` has run, so the
plan they bring (with the Cancel row an armed sign-out reserves) can split
the account group between the About card and Sign out. `replanAnchor` then
kept About at the top of the page. On the Paper Pro Move held sideways
(1696×954) the reader stayed at 2649 with Sign out at 3021. A sweep over
the six canvases also found the Paper Pro upright (1620×2160) doing the
same: About at 1896, Sign out on the page at 3145. A second case was found
on 1696×954: with a save notice standing, arming Sign out on the last page
went back to About's page. `revealAccount` now shows the page holding the
Sign out row. While Sign out is armed, busy or failed, a new plan made
before the reader moves keeps that row in view, as a failed save's plan
keeps the restored switch (`accountRevealedTop`, `signOutSpeaks`). The
committed code failed 7 of the sweep's 38 rows. The fix passes all 38 on
Qt 6.4.2 and 6.12.1: failed sign-out from the last page and from page one,
then a second failure, and arming then cancelling, each with and without a
save notice. A new data-driven test,
`test_signOutStaysInViewWhenTheAccountGroupPages`, covers both canvases. It
fails on the committed code and passes on the fix. The full suite passed,
4262 tests, on Qt 6.4.2 and 6.12.1. The reviewer found
nothing else confirmed in round 201's changes: the four suites,
`replanAnchor` and `revealedTop` over 48 states, toolbar widths on six
canvases, and the PGN detail were all sound.

Round 208 ran the round-207 Settings in the AppLoad emulator: the packaged
rcc at d015b28, the real backend, and the shim refusing the sign-in's
removal (405×540 window).
- A failed sign-out made the account group too tall for page 2. The plan
  gained page 3 and the app showed it whole: About, Sign out, the reason
  and "This tablet is still signed in.".
- With the fault off, Sign out removed the sign-in file, revoked the token
  once (`DELETE /api/token`) and opened "Scan to sign in".
- After signing in again, a refused settings save put the notice up and the
  switch back off, still in view on page 3/4.
- On page 4/4 with the notice standing, the armed Sign out showed its
  Cancel row, and a failed sign-out kept the reason and the note on that
  page.
- Dismissing the notice took the plan to three pages, and the reader stayed
  on 3/3 with Sign out, the reason and the note.
The app log had no QML errors.

Round 209 had a fresh reader review round 207's fix (d015b28), who
confirmed two defects with one cause. `accountRevealedTop` stored the page
top that `revealAccount` chose. The fix compared it with the pager's
`replanOrigin`, but nothing kept the two in step, and neither was cleared
when the reader turned a page.
- **After a page back.** The reveal runs before the reason is laid out, so
  the stored top was the old plan's page: 2649 on 1696×954, 1896 on
  1620×2160. That is the page just before Sign out's. One Previous from
  Sign out's page landed on it exactly, and the next plan (a dismissed or
  cleared save notice, or a screen turn) pulled the reader back to Sign out.
- **Cancel after a failure answered elsewhere.** The reader signed out from
  the last page, turned to page one, and the failure brought them back to
  Sign out. Arming again and cancelling then left them on the page before
  it: About alone on 1696×954, Board display on 1620×2160. The arm's
  reveal stored the new page, but `replanOrigin` still held the old one,
  so the rule missed and the default anchor applied. On 1620×2160 this was
  a regression.

The page top is now a flag, `keepSignOutInView`.
- `revealAccount` sets it whenever Sign out has more to say than its name.
- It is cleared by the reader's own page turns (the pager's
  `pageNavigationRequested`), by a failed save's reveal, and by Sign out
  falling silent.
- The latest reveal wins: `revealAccount` also clears `revealedTop`, and a
  page turn clears both.

The reviewer's five assertions fail on d015b28 and pass now, on Qt 6.4.2
and 6.12.1. So do the 38 rows of the round-207 sweep and the settings
file. The full suite passed on Qt 6.4.2 and 6.12.1 (4265 tests each). Round 207's own test passed on
1696×954 without reaching the new rule: there the default anchor already
kept the reader on Sign out. Two new tests keep these cases:
`test_cancelKeepsSignOutInViewAfterAFailureAnsweredElsewhere` (both
canvases) and `test_aPageTurnEndsTheHoldOnSignOut` (Previous, a failed
save, Dismiss, then a turn to landscape). Both fail on d015b28 and pass now.
Left as it was: with Sign out armed, a failed save shows the switch it put
back and leaves the armed button on another page, as before round 207. The
save is the later action, so it wins.

The fix also ran in the AppLoad emulator: the packaged rcc at c35578f
with the real backend, which saw refused writes through the EROFS shim.
- A refused sign-out added page 3/3 with About, Sign out, the reason and
  the note.
- Previous led to 2/3 (Board display and Gameplay). A refused Premoves
  save put the switch back and showed the notice, and the reader stayed
  on those switches.
- Dismiss left the reader on 2/3, where d015b28 pulled them to Sign out.
- On 3/3, arming Sign out showed Cancel next to it. Cancel kept Sign out,
  the reason and the note in view.
- The app log had no QML errors.

Round 210 had a fresh reader review round 209's fix (c35578f). They found
nothing wrong with the Sign out hold. They confirmed two defects in how a
refused save's switch stays in view:
- **A second refusal in the same words.** `saveError` kept its text, so
  `onSaveErrorChanged` never queued a reveal. Round 209's page turn had
  already cleared the first reveal's top, so a screen turn left the switch
  just put back on another page. On 1404×1872 and 1620×2160 this was new
  in round 209, where the stale top had matched by luck. On 954×1696, and
  for a second refusal on another page, both trees failed.
- **A reveal that found its control already shown.** The notice's own plan
  had moved the view before the queued reveal ran, so the reveal stored a
  page top short of the pager's `replanOrigin`. The next screen turn missed
  the match and dropped the tile: on 2160×1620 the reader went to 0, and
  the piece sets were at 1703. This dates from before round 207.

Both came from the same kind of match round 209 removed for Sign out: a
stored page top compared with the pager's replan origin. The changes:
- The failed-save hold is now a flag too, `keepChangedControlInView`.
  `revealLastChange` sets it while the notice stands. It clears when the
  reader moves, when Sign out is revealed, and when the notice goes.
- main.qml counts refusals (`settingsSaveRefusals`). Settings reveals the
  switch on every count, so a refusal in the same words still shows its
  switch.
- Both holds now end when the reader moves. That means `replanOrigin`
  changing outside a reveal of the screen's own (`revealing`). Settings'
  viewport moves only by page turns, swipes, its own reveals, and new
  plans, which leave `replanOrigin` as it was. This also covers the
  pager's `pageNavigationRequested` and a test's direct `moveTo`.

The reviewer's tests fail on c35578f and pass now, on Qt 6.4.2 and 6.12.1:
- the same-message and stale-origin cases;
- their 38-row scenario file and swipe file, which passed before as well;
- the earlier repro file.

The round-207 sweep, tst_settings_screen and tst_double_tap pass too, and
the full suite passed on Qt 6.4.2 and 6.12.1 (4275 tests each). Three new
tests keep the cases, with 12 rows in all, and 5 of the rows fail on
c35578f:
- `test_aSecondRefusalInTheSameWordsKeepsItsSwitchInView` (three portrait
  canvases);
- `test_aSecondRefusalOnAnotherPageKeepsItsTileInView`;
- `test_aRestoredPieceSetStaysInViewThroughATurn` (all six canvases).

The reviewer also saw Cancel, confirm and re-arming move contentY twice
in one step on 1620×2160 and 1696×954, for example 1896 → 3145 → 1896.
`pageGroups` reads `armed` before the Column lays out again. The final
position is right and round 207's code did the same, so it is recorded
only.

Round 211 had a fresh reader review round 210 (f7f92ce). They confirmed
one new defect and three older ones:
- **New: a page turn back onto the reveal's page kept the hold.** A held
  plan moves the view while `replanning` is set, so the pager's
  `replanOrigin` stays on the reveal's page. One Previous from the held
  page that landed exactly there wrote the same value, so no change
  signal fired, and the next screen turn pulled the reader back. Cases:
  Premoves or a board palette on 954×1696; a failed sign-out on 1620×2160.
- **Older: a screen turn anchored by a y from the old layout.** On
  2160×1620, a reader with Board display at the top of the page landed on
  Appearance after turning to portrait; 1872×1404 did the same.
- **Older: Dismiss after a held turn.** Dismiss went back to the page the
  reader had chosen before the refusal, and left Premoves, which the hold
  had kept in view, off the page.
- **Older, left as it is: a refusal answered after the reader left
  Settings and came back.** `lastChangedControl` belongs to the screen
  that made the change, so the new screen reveals nothing; the notice
  still shows and the switch is still put back. The reply is a local file
  write answered within milliseconds of the tap, so this is recorded and
  not fixed.

The changes:
- Settings keeps the reader's place as `pageAnchor`: the section at the
  page top and how far into it, not a y.
  - It records the place whenever the view moves outside a new plan: a
    page turn, a swipe, or one of the screen's own reveals.
  - A reveal records the page it chose even when it did not move.
  - A hold that ends without the reader moving records the page it kept
    them on.
  - The default anchor in `replanAnchor` uses that section's place in
    the current layout. A notice does not reflow the column, so there the
    result is the same as before. On a turn it follows the section.
- Both holds end on any view move outside a new plan and outside the
  screen's own reveals (the pager's `contentY`, read directly), not on
  `replanOrigin` changes.

The reviewers' tests from rounds 209 and 210 pass on Qt 6.4.2 and 6.12.1,
apart from the left-as-is refusal after returning. So do the round-207
sweep, tst_settings_screen and tst_double_tap. Four new tests (five rows)
keep the cases, and all five rows fail on f7f92ce:
- `test_previousOntoTheRevealedPageEndsTheHold`;
- `test_previousFromAFailedSignOutThenATurnKeepsThePage`;
- `test_aScreenTurnKeepsTheSectionAtThePageTop` (two landscape canvases);
- `test_dismissAfterAHeldTurnKeepsTheSwitch`.

At c4213f8 the monkey passed on Qt 6.12.1 with a fresh harvest: seeds
211–214, about 2,960 steps each. The harvest's run of the whole suite
passed 4280 of 4280.

Round 212 had a fresh reader review round 211 (c4213f8). They confirmed
two new defects and one older one, each failing on Qt 6.4.2 and 6.12.1:
- **New: a reveal or a hold's end overwrote the reader's place.** Round
  211 recorded the page the view was on, and a plan leaves the view on a
  page stop at or above the reader's row. On 2160×1620 the reader picked
  Merida on the piece sets' page (1212). The notice put the view at 1048,
  the reveal found Merida already shown and recorded 1048, and Dismiss,
  or a later piece set that saved, went to page 0 with the piece sets on
  the next page.
- **New: turning back after a hold had ended lost its control.** On
  1872×1404, Premoves was revealed at 1961 and the turn to portrait was
  held at 1608, a page that opens on Board display. Dismiss recorded
  Board display, so turning back showed Board display (1400) and left
  Premoves on the next page. Live clock, Extra resign confirmation, the
  blue board and Sign out after Cancel (1696×954) did the same.
- **Older: the place inside Appearance was a pixel offset into the
  card.** Upright, the Paper Pro Move's board is 24 px taller, so on
  1696×954 a reader with the palettes at the top of the page landed on
  page 0 after a turn.

The changes:
- The reader's place is now the page row at the top and how far into
  it, with its section as a fallback. It is recorded only when the view
  itself moves outside a new plan: a page turn, a swipe, or a reveal
  that moved it.
- A reveal and the end of a hold keep their control (`anchoredControl`)
  until the reader moves, and every plan keeps that control in view.
  When the reader changes another control on the same page, that one
  takes over.

All 11 of the reviewer's rows pass now on both Qt versions. So do their
sweeps: 14 turn rows, 194 hold rows, the Sign out and notice files, and
the earlier reviewers' files apart from the left-as-is refusal after
returning. Six new tests (nine rows) keep the cases, and all nine rows
fail on c4213f8:
- `test_dismissKeepsThePieceSetsTheReaderChoseFrom`;
- `test_aSavedPieceSetAfterARefusalKeepsThePage`;
- `test_turningBackAfterDismissKeepsTheControlPutBack` (four controls);
- `test_turningBackAfterCancelKeepsSignOut`;
- `test_dismissAfterAHeldTurnKeepsThePieceSets`;
- `test_aTurnKeepsThePalettesAtThePageTop`.

At dd25da7 the whole suite passed 4289 of 4289 on Qt 6.4.2 and on
6.12.1. The monkey passed on 6.12.1 with a fresh harvest: seeds 215–218,
about 2,960 steps each.

Round 213 had a fresh reader review round 212 (dd25da7). They confirmed
one new defect and one older one, each failing on Qt 6.4.2 and 6.12.1:
- **New: Cancel after a dismissed refusal lost Sign out on a turn.** On
  1620×2160, Sign out shares page 1896 with Premoves. The reader armed
  Sign out, a Premoves save was refused, and they tapped Dismiss and then
  Cancel. Premoves stayed as the control kept in view, so a turn showed
  Premoves (1400) and left Sign out, which the reader had just tapped, on
  page 2649.
- **Older: a piece set saved after paging went off the page.** On
  2160×1620 with a Premoves notice standing, the reader paged to Merida
  (1048) and picked it. The save cleared the notice, and the plan kept the
  palettes row at the top, which put the view at 0 and the piece sets on
  the next page. A switch changed and then turned away the same way
  (1404×1872, Extra resign confirmation).

The change:
- Any control the reader touches now becomes the control kept in view,
  until they move. That covers switches, tiles, and Sign out with its
  Cancel.
- The holds still win while they stand, so an armed Sign out stays in
  view whatever the reader changes beside it.
- Dismiss after paging, with nothing tapped, still keeps the row at the
  top of the page. On 2160×1620, no full-height page shows both the
  palettes and the piece sets, so the palettes stay on page 0. This is
  recorded and not changed.

Three new tests keep the cases, and all three fail on dd25da7:
- `test_aPieceSetSavedAfterPagingStaysInView`;
- `test_aChangedSwitchStaysInViewThroughATurn`;
- `test_cancelAfterADismissedRefusalKeepsSignOutThroughATurn`.

The reviewer's files pass at 9eb6289 on Qt 6.4.2 and 6.12.1: 194 hold
rows, 38 Sign out rows, the notice, sweep and save-after-paging files,
and every earlier reviewer file. Two cases still fail, both left as they
are: the refusal after returning, and Dismiss after paging on
2160×1620. The reviewer's random walks (100 walks of 45 steps over the
six canvases) expected a turn after a saved tap to keep the top row,
which was the round 211 rule. With that check changed to the round 213
rule, all 100 pass on Qt 6.4.2: the control touched is kept, and an
armed Sign out's hold wins while it stands.

Full suite at 9eb6289: 4292 of 4292 on Qt 6.4.2. On Qt 6.12.1, 4291 passed
and one failed: `test_runsAtTheEdgesArePaintedWhole`, the known QR grab
flake (its fix waits as `docs/proposed-test-changes/qr-code-retry-grabs.patch`).
Run alone ten times on 6.12.1, that file failed once in the same way.
Monkey on Qt 6.12.1: seeds 219–222 at 3000 steps found nothing. Its harvest
run of the suite passed 4292 of 4292.

Round 214 looked at Home's cards moving under a finger. Home keeps its
cards by ID, so a card keeps its place in the item tree through a re-read,
but a change above it moves it on screen, and the e-ink panel shows that
only after its refresh. A scratch test made each case with a tap 20 ms
after the change: an invitation arriving above Ann's took a tap aimed at
Ann's Accept and accepted Cat's challenge; Ann's challenger cancelling
handed a tap aimed at her Decline to Bob's, moved up into its place; and a
reordered game list opened the other game. Cards that moved, and cards new
in a layout that moved one, now take no finger or pen press for
`Theme.liveDecisionArmDelay` (see the note beside the board's `TapGuard`
under "UI rules that matter"). Two things on the way: a first version ran its look
straight from each card's position change, before the section had laid
the new cards out, so a first fill looked like a move; it now runs from
each section's `positioningComplete` (HomeScreen.qml's import went from
QtQuick 2.5 to 2.9 for it, as 14 other files have). And on Qt 6.12.1 a
section can report a layout before it has placed a card it has just made,
so a card still at its section's top (where the heading stands) is skipped
until placed. A mouse is not guarded: five Home tests (judge files) click
a card straight after a list change and expect it to answer, and the
tablet has no mouse. The new `tst_home_moved_cards.qml` (9 tests, touch
taps) covers the cases above, a moved Withdraw, a notice appearing above,
first fills, cards added below, page turns and the mouse; six of them fail
before the change. The Home, double-tap, swipe and touch-bounds files pass
on both Qt versions.

Round 215 had round 214 reviewed and carried it to Settings. The review
found two gaps, each reproduced on both Qt versions: a card new to the list
on the exact place a card had just left (Ann's invitation replaced by Cat's
in one read, a game ending as another starts) moved nothing and so was not
guarded, and Cat's Accept took the tap aimed at Ann's; and the look at what
moved ran queued after the layout, so a press Qt handles first slipped
through. A small probe showed the order depends on the event loop: with
glib the queued look runs first, with Qt's own loop (`QT_NO_GLIB=1`) a
press queued while the moving frame is drawn is handed on before it, and
which one xochitl's Qt uses is unknown. Home now guards a new card on a
place left in the same change, and each press on a card runs the look
first. Kept across reads, the left places also guarded the first fill of a
just-emptied list, which `tst_home_moved_cards.qml`'s own init makes before
each test, so the rule covers one change of the list only. Settings had the
same fault: on the 954 px canvas, refusing Premoves, Live clock or Confirm
resign on the second page turns the page (the notice shortens it and the
plan keeps the restored switch in view), and a finger aimed at Captured
pieces or Last move toggled Premoves or Live clock instead (a sweep of six
pairs on each of two canvases; none on the third). The same happened after
Dismiss. Settings now guards its moved rows and the new notice
(see the note beside the board's `TapGuard`). A first version counted the
first look after the screen opened, taken before its first layout, as a
move and guarded the first page; looks with overlapping rows are now
skipped. `tst_home_moved_cards.qml` gained five tests (a replacement in
place, one long after, a game replaced, a sent challenge on an invitation's
place, presses in the frame of a move) and the new
`tst_settings_moved_rows.qml` has nine (moved switch, new notice, Dismiss,
unmoved rows, opening and page turns, the mouse, a press in the frame of
the move); five of those fail on the code before, and the frame case fails
without the look at the press.

Round 216 had round 215 reviewed again, and put a probe in a scratch copy
of `main.qml`: on each frame drawn after a backend message it asks, of the
centre of every control in the frame before, whether another control now
takes it and whether a guard covers it, running the screen's look as each
message arrives and again where a press would, as the tablet does. Both
found the page bar. The notice shortens the pages, so it lifts Previous and
Next onto the page's bottom row: on the three portrait canvases a finger
aimed at a piece set turned the page back. Dismiss drops the bar again, and
the tiles come back where Next stood: a finger aimed at Next picked a board
or a piece set and saved it. The review also found arming Sign out guarding
its own row for a second. The look, queued with `Qt.callLater` from the
plan's change, read the row before the column had laid out Cancel, saw it
shorter than the room the plan keeps for Cancel, and so voided a finger's
Cancel or "Tap again" made within the second. A sweep of six canvases and
eight switches through a refusal, a second refusal in other words and
Dismiss counted 103 unguarded spots where the control under a point had
changed; besides the bar, rows new to the screen went unguarded where
nothing moved. A second refusal turned to a page sharing no row with the
one before, and a new plan let rows in below where the page had been cut,
which the look counted as shown already because it measured the page
height and not the cut. The look now runs after the frame's layout, counts
the page bar, measures to the cut and guards every row new to the screen;
the sweep then finds no spot, and the probe no unguarded move over the
Settings tests. Opening Settings on the six canvases with AppInfo
early or late, Dark mode, the choice dialogs and screen turns arm no guard.
`tst_settings_moved_rows.qml` gained four tests (the bar lifted onto a
tile, Next after Dismiss, Cancel and the confirming tap just after arming,
rows let in below the cut); all four fail on the code before. Both full
suites at round 215 (428e27f) passed, 4315 tests on each Qt version.

Round 217 ran that probe over every test that loads `main.qml`, keeping only
controls a finger could aim at (on top at their centre) and frames of the
same screen, and checked each lead with finger taps on drawn frames. Game
actions was the one that acted: with it open, the opponent's takeback
request puts Accept takeback and Decline takeback at its top, so a finger
aimed at Offer takeback accepted the takeback and one aimed at Flip board or
Draw on board declined it; the opponent's draw offer turned a tap at Offer
takeback into declining the draw and one at Flip board into offering a
takeback. Each takes a single tap. Every dialog now guards its moved and new
rows as Settings does (see the design notes, beside `TapGuard`). The other
leads choose or move only: New game's time-control and mode tiles shifting
under a notice (a tile only selects), Review's score sheet under an
evaluation (a cell only steps), History's rows under a failure notice (a row
opens Review), a dialog closing as its answer lands (an export's Close
falling on Review's Previous), and Game actions closing as the stream fails
(the board then takes no moves). Home's one was the documented two-read case
after the reader's own Decline. Run again with the fix, the probe's dialog
leads were the opening explorer's and the variation dialog's rows, where
those tests answer with no frame drawn after the dialog opened (its first
look only takes note; with a frame between, the explorer's new rows and the
Close they push down are guarded), and a failed chat line growing Game
actions just after the reader's own preset tap, which counts with the tap
(at worst a tap aimed at the backdrop arms Resign). The new
`tst_dialog_moved_rows.qml` has nine tests (a takeback request, a draw
offer, a row that stayed, the reader's own arming, a page the reader turns,
the mouse, a new dialog, an answer landing while a finger is held down, and
one landing just after a tap that changed nothing). On the code before, the
takeback and draw tests fail on the wrong answer sent and the stayed-row and
mouse tests on the guard they look for; with `tracksOwnTaps` off, the arming
and page-turn tests fail. A first version counted a held press, and a
release until whatever frame came next, as the reader's: the last two tests
caught a takeback accepted after each, and the rule was narrowed as above.
The full suite at round 216 (89958b2) passed on Qt 6.4.2, 4319 tests.

Round 218 had the round 217 change reviewed afresh and fixed what the review
showed. A press can come before the frame that lays out an answer: the
opponent's second takeback request, after a withdrawal, put Accept takeback
back where it had last stood, over Offer takeback, until the column was laid
out, and a finger aimed at Offer takeback accepted it (the look skipped the
stacked rows as a layout under way). `AppDialog.noteRowMoves(true)` now lays
the column out at the press before it looks. A row can keep its place while
its buttons move: the opponent's rematch puts Accept rematch between Review
game and New game on the result card, and a finger aimed at New game
accepted it (the card's own `TapGuard` re-arms only when the card moves).
Each row's look now carries where the controls inside it stand, and the
dialog looks after every frame drawn while it is shown
(`MovedPressGuard.looksEveryFrame`), as such a change lays out no row of the
column. A thumb or palm resting on the screen held the guard's one watch,
and a second finger's press went by unjudged; the guard now judges up to
three points at once. Qt makes mouse presses of the first touch point only,
so this reached buttons and `TapHandler`s, which take touch themselves (the
dialogs' buttons), not Settings' rows or Home's cards (whose controls each
watch their own press). A dialog shown again with `visible` (the variation
recovery dialog) compared its first look with the last showing and guarded
rows that differed; it now forgets them when hidden. Left as limits: the
reader's own change and a foreign one in the same moment are guarded
together, rects from a foreign change stay through the reader's own page
turn, a docked dialog moved as a whole is not seen (no harmful case found),
and a fourth point down at once is not judged. Settings' press before the
frame was checked and is not misdirected: a press before the refusal's page
turn goes to the row under the finger then, which is the row aimed at, and
the notice shown again took no press; Settings changes only by the shared
guard. Tests: three more in `tst_dialog_moved_rows.qml` (a request pressed
before its frame, a second finger, the rematch on the result card) and the
new `tst_dialog_moved_controls.qml`, six on a bare dialog (a button coming
into a row, a press before the layout, a second finger, a third point with
two resting, a press after the first finger lifted, a dialog shown again).
On the code before, all fail but the lifted-first one, which the one watch
already handled (it checks that the watches hand on); the bare press before
the layout reached A, which the layout then moved away, and now takes a
second tap. A probe logging each look where only the controls inside a row
had moved, over the 58 test files that open dialogs, found only changes an
answer makes (the moves dialog's page bar gaining page buttons and its
footer a second button at the game's end, the unsaved-variations footer, a
busy cover over a Game actions button), none from a timer; a look costs
about 0.13 ms on Game actions' seven rows here, and runs only on frames
drawn. The full suite at round 217 (e82cfbc) passed on Qt 6.4.2 and 6.12.1,
4330 tests each. The monkey there (seeds 227–230, 3000 steps, Qt 6.12.1,
fresh harvest) took every step but failed on 625 warnings "attempted to
evaluate a function in an invalid context", which no earlier monkey run
logged. Seed 227 at 1000 steps on each commit since round 213 had none
before round 214 and 20, 42 and 43 at rounds 214–216: Home queued its look
at the cards with `Qt.callLater` as its lists were laid out, and a Home left
in the moment it opened (the monkey goes Home and opens a board at once) ran
the look after it was let go, which Qt 6.12 warns about and 6.4 runs
quietly. The look now returns once Home is let go (`HomeScreen.discarded`,
as on New game), and the guard's swallowers are let go by timers of their
own, not `Qt.callLater`. A new test in `tst_home_return.qml` leaves Home
three times as it opens and fails on that warning: it fails on the code
before under Qt 6.12 and passes on both; seeds 227 and 228 at 1000 steps
log none.

Round 219 checked the guard's three watches with points lifting out of
order. With three down, the first two lifting turned off the third's watch
(each slot's watch is on only while the slots below it hold a point), which
dropped its point mid-press: the guard counted none held while a finger was
still down, and the tap that finger then made was not counted as the
reader's own, so what it changed was held back as if Lichess had moved it.
A watch holding a point now stays on until that point lifts. The new test in
`tst_dialog_moved_controls.qml` (two resting fingers lift, then the third,
pressed on a button that adds a row, lets go: nothing is held back) fails on
the code before on both Qt versions. Both full suites at round 218 (345f5bb)
passed, 4342 tests each on Qt 6.4.2 and 6.12.1, and the monkey there
(seeds 231–234, 3000 steps, Qt 6.12.1, fresh harvest of 90 message types)
passed with no warning, the invalid-context ones of round 217 among them.
The every-frame look was timed on the Moves dialog of a 300-ply game: about
0.5 ms here (0.13 ms on Game actions), most of it the walk of each shown
row's controls; it grows with the rows on the page, not with the game, and
still frames guarded nothing.
Both full suites at round 219 (7529109): 4343 of 4343 on Qt 6.4.2; on
6.12.1, 4342 passed and `tst_qr_code`'s `test_nothingIsDrawnWithoutAWholeMatrix`
failed with every dark module of a fresh code unpainted in the grab, the
known stale-grab flake that `qr-code-retry-grabs.patch` handles (counts
under Highest-value remaining work).

Round 220 ran the touch monkey (a scratch copy of `tst_monkey.qml` that taps
by finger at real speed; see Round 144) at 239177f with each tap a moved-row
guard swallowed logged beside what changed the screen just before: 12
seeds (9801–9812, 1500 steps, Qt 6.12.1 and 6.4.2), 21,617 steps and 8,892
finger taps. The guards swallowed one tap, a Home card's, 46 ms after an
injected game start had moved the cards: a change from Lichess, as it
should be. The double-tap guard swallowed all 274 quick re-taps on a
changed control and none of 239 slow ones; every tap Qt 6.4 lost was its
lost quick re-tap (Round 144). One seed on 6.12.1 stopped on a tap whose
target, the screen refresh's tap blocker, went as the refresh ended
mid-tap; a probe pressed on the blocker, ended the refresh and released,
and nothing beneath (a button, a `TapHandler`, a `MouseArea`) took it on
either Qt, by finger or mouse, while the next tap went through.
An independent review of rounds 218–219 then found four faults in the
dialog guard's handling of several points, each failing on both Qt
versions before the fix. A swallowed press let go of by Qt's `TapHandler`
when a second finger landed inside it left its swallower on, which then
swallowed every later press anywhere on the dialog until the first finger
lifted. With only the third slot holding a point, both free watches below
it took the next finger (two `PointHandler`s in sibling items both take a
new point), so the guard counted three points with two down and a later
finger went unjudged. A finger lifting in the same touch event as another
landed lost the mark of the reader's own tap, as the new press, judged
first, cleared it before the button's click ran. And another device's press
(a mouse's in the test; on the tablet perhaps the pen's while a palm rests)
turned a resting finger's `PointHandler` inactive, so the finger went
uncounted and its own change was held back. A slot now holds from its
watch's passive grab to the end of that grab, not by `active`; only the
lowest free watch waits for a new point; a swallower lets go when its press
ends; and the own-tap mark is set at the end of the grab, after the click.
Five new tests in `tst_dialog_moved_controls.qml` fail on the code before
on both versions. The review also timed the every-frame look on a dialog of
14 shown rows: 0.3–0.4 ms, up to 0.6–0.7 ms with 600 rows in the column, as
the look steps over every row, shown or not (Round 219's "not with the
game" holds only for the walk of controls, which is of shown rows alone).
The full suites at e6067d4 passed 4,348 of 4,348 on Qt 6.4.2 and 6.12.1.
A second review of e6067d4, with real tablet events (a C++ probe as in
Round 143) besides QtTest's, and a probe of two fingers landing at once
found two more faults, each failing on both versions. Of points landing in
one touch event only the first was judged: with a finger on B listed first
and one on the pair row Accept had just entered listed second, the second
took Right; and a palm and a finger landing together took New. Only the
lowest free watch was on, and a `PointHandler` takes one point. And a
swallowed finger left resting made the pen's next press anywhere on the
dialog be swallowed: Qt numbers each device's points from 0, the finger's
watch took the pen's point 0 as its own, and its swallower, kept on for
it, took the press. The three watches now share one item and declare
nothing of their own, so Qt gives each new point to one of them, two in
one event included (a `PointHandler` passes over a press a sibling of its
own type has taken; Round 220's first fix found watches in one item all
taking the same point only because each declared a property, which makes
each a type of its own). Each press judged arms a swallower shrunk to a
box around it, so it takes that press alone and keeps it as the finger
slides (`ReleaseWithinBounds`); a second finger landing beside it is not
its own, so Qt's `TapHandler` no longer lets go of the first. A press of
another device numbered like a held point is judged where it lands, by
the watch that takes it. Four new tests in `tst_dialog_moved_controls.qml`;
three fail on e6067d4 on both versions, and the fourth (a swallowed press
slid onto B takes nothing) passes on both. The pen probe on the new guard,
both versions: after a palm's swallowed press, pen taps on B count 1, 2
and 3 (e6067d4: 0, 1, 2), and a pen tap where New came is swallowed once
(e6067d4 judged it twice). With the platform making its own mouse events
from the pen (Round 143's mode, in which pen taps click nothing in any
version) the pen's passive grab never ends, so a point stays counted; on
the realistic path counts return to 0.
The 24 suite files nearest the guards (the dialog, Settings and Home
guards, double taps, touch bounds, swipes, live board prompts, chat and
layout, Review, Rematch, message routing: 2,448 tests) pass on both versions
with the new guard, as do the reviews' scratch probes (teardown with a
press held, swipes, swallowed presses dragged off and back, hide and show).
A third review, of the rebuilt guard, found that a swallower stayed armed
until a 0 ms timer ran after its press ended. Qt delivers input queued while
the screen is busy (as when an answer has just moved the rows) one event
after another, before any timer runs, so in such a run the swallowers were
all still taken and a press judged there went to what had moved: with real
touch events delivered back to back (the C++ probe; QtTest's touch commit
always runs the event loop between events, so the suite cannot show it),
four quick taps where A had moved, or a palm and thumb resting and two
taps, gave A one tap on both versions, and none on e6067d4. A swallower
now lets go as its press ends; both runs give A none, and the pen,
platform-cancel and review probes pass on both versions. The review found
the rest sound: three fingers in one event, a swallowed finger lifting as
another press lands, a second finger slid into a swallower's box, touch
cancel, a swipe begun on a swallowed press in a paged dialog (the page
turns, nothing is tapped), Settings, teardown with a press held, and the
cost of the three swallowers (300 taps took the same time as on e6067d4).
At 0389cef the full suites pass 4,352 of 4,352 on Qt 6.4.2 and 6.12.1 (as
they did at d2fc3b9), and the touch monkey passes four seeds on each
(9821–9824, 1500 steps): 14,300 steps and 5,932 finger taps, every quick
re-tap the double-tap guard must swallow swallowed (113 of 113 on 6.12.1,
93 of 93 on 6.4.2), no tap lost on 6.12.1, and on 6.4.2 18 lost taps, each
Qt 6.4's lost quick re-tap with the retry going through.

Round 221 checked the guard on the Qt versions between those two, the ones
the tablet can run (its SDK needs 6.5 or later and AppLoad calls a 6.7
function). The guard's sibling rule, three watches in one item with no
property of their own, was confirmed on 6.4.2 and 6.12.1 only. Its 15 probe
files (the dialog, Settings and Home guard tests and the three reviews'
scratch probes, 155 tests) pass with no warning on 6.5.3, 6.7.3, 6.8.3,
6.9.3 and 6.11.0 too. A scratch copy of the touch monkey then aimed taps at
what the last frame showed: it picks a control, a backend message arrives,
and after 0 to 400 ms a finger lands where the control stood; whatever fires
that did not stand under the finger in that frame is a miss. In 1,273 such
taps over eleven runs of seeds 9831–9836 on 6.4.2 and 6.12.1, nothing
that sends anything to Lichess fired. The misses were screens a message
replaces or builds anew (the same button again, on a new Home): a sign-out
puts the sign-in page under the finger (its Sign in, with the token field
empty, only asks for a token), and an account switch puts Home's top bar
where Review's was (it opens History). Across a screen change a single tap
only selects, opens a menu or navigates: Berserk, resign and the like ask
to be confirmed, and a new board takes a move only as two taps. A probe of
Home's own controls found the one gap. The challenge list's failure card
offers Retry; when the list answers with a challenge the account sent, the
failure card goes and the sent challenge's Withdraw stands where Retry did,
on all six canvases, and a finger aimed at Retry withdrew the challenge.
Home's look counted only places that cards left. It now also counts the
place of one of Home's own controls that went (the failure card, the
action-error card, the seek notices, Retry ratings, Refresh all), so a card
new to the list standing there is guarded. One that only moved does not
count: "Your games" moves down under a first invitation, which the tests
expect to answer at once. Home's read hides Retry while it runs, but its
card stays until the answer, so the realistic order (Retry hidden, then
the answer) is caught as well. `tst_home_moved_cards.qml` gained two tests
(Retry hidden by the read, then a sent challenge; Retry still shown as an
invitation lands); both fail on the code before. The probe then finds no
unguarded card control under any control's place on the six canvases, over
twelve list changes (first invitations and games, failure cards, the
action-error card, a loading list, an invitation leaving as a sent challenge
arrives). The new monkey's two "tap not delivered" warnings were its own
doing: its extra tap a few milliseconds before changed the screen, and the
next control it picked was hidden or disabled when the finger landed.
At 3726253 the full suites pass 4,354 of 4,354 on Qt 6.4.2 and 6.12.1, and
the touch monkey passes seeds 9841–9844 (1500 steps) on each: 5,917 finger
taps, every quick re-tap the double-tap guard must swallow swallowed (103
of 103 on 6.12.1, 102 of 102 on 6.4.2). On 6.4.2 31 taps were lost, each
Qt 6.4's lost quick re-tap with the retry going through; on 6.12.1 one,
whose target the tap 5 ms before had hidden (the sign-in page's Previous,
gone with its page bar), the retry swallowed as a quick re-tap on a changed
spot.

Round 222 fuzzed Home's list changes at random, as no test sequence does:
on each of the six canvases, 120 to 200 steps of invitation and sent lists,
game lists, failure cards, a loading list, a retry, the action-error card,
answered invitations, New game's posted and failed seek notices, ratings
retry, going offline and an answer pending, a frame drawn between steps.
After each step it looked under the centre of every control the frame
before showed, and counted a card's control now standing there unguarded
(scratch probe, guard cut to 300 ms). It found two cases, both a finger
aimed at a Dismiss withdrawing a sent challenge. In the first, the list's
answer after a failed read clears the failure card, the action-error card
moves up, and the challenge listed in the same answer comes to where its
Dismiss was (every canvas, with or without invitations). In the second, two
or three sent challenges listed above a posted seek's notice and a failed
seek's notice push them down, and one's Withdraw lands on the failed seek's
Dismiss (five canvases; not 1404×1872, where Withdraw stops short of it).
Home's look now counts the place of each of its own controls that moved, as
of one that went. A first version counted a moved control only when
something left in the same change, which covered the first case but not
the second; the measured places showed the portrait first-invitation test
needs no such exception. `tst_home_moved_cards.qml` gained a test of the
first case and a cleanup that clears the action-error note after each test;
the new `tst_home_moved_controls.qml` (landscape canvas) has the second
case and the first invitation reaching into Refresh all's upper edge. All
three fail on the code before. The six Home test files pass on Qt 6.4.2
and 6.12.1, and the probe over 216 pushed-down layouts finds every case
guarded. At 054a57a the widened fuzz finds nothing (550 checks on 6.4.2 with
the seeds that found the second case, 472 on 6.12.1 with new ones), and the
full suites pass 4,359 of 4,359 on Qt 6.4.2 and 6.12.1. The backend's tests
pass too (658 with the transport feature, the 128 router scenarios, clippy
clean), and every UI file is in the resource list and lints clean.

Round 223 fuzzed a finished game's result card the same way: on each of the
six canvases, three runs of 40 random changes (the opponent's rematch offer
coming, going or unsupported; the game's state with and without rematch
terms; opponent chat lines of every length; a refused rematch; the final
position lost; a chat preset refused), a frame drawn between them. After
each change it looked under fifteen points of every control the frame
before showed, a 5×3 grid, and counted a Rematch, Accept rematch, New
opponent or end preset now standing there unguarded (scratch probe, guard
cut to 300 ms). Aiming at centres alone found nothing to check: a third
button coming into a row moves its neighbours, but never off their own
centres. On the grid, 1,162 checks found every rematch case guarded and one
case that was not, on four canvases: a refused preset turns the band's
"Say" into the wider "Not sent", the preset grid hung off its right edge
moves right, and a finger on its way to Well played sends Good game.
"Paused" does the same. The label now keeps the room of its widest word,
so the presets never move. Measuring that room showed a second fault: on
the three landscape canvases, and beside "Not sent" on portrait 954, a
sent preset's words and its 48 px check do not fit one line, and the band
showed "Well pl…" with the check. Compact presets may now take two lines,
in thinner padding inside the same 96 px button; one line stays where it
was. `tst_live_chat.qml` gained a test that the presets stay put through
"Paused", "Say" and "Not sent" and one that sent presets stay whole beside
"Not sent"; both fail on the code before. With the fix the fuzz finds
nothing in 1,129 checks, and the live chat (73), live layout (149) and
touch-bounds (290) tests pass on Qt 6.4.2, the live chat ones on 6.12.1
too. At 03b7ff1 the full suites pass 4,361 of 4,361 on Qt 6.4.2 and
6.12.1, and the touch monkey passes seeds 9851–9854 on each (about 3,600
steps a seed; 6,047 finger taps on 6.4.2 and 6,115 on 6.12.1), every quick
re-tap the double-tap guard must swallow swallowed (210 of 210 and 209 of
209), with no warning but the backend errors the monkey injects.

Round 224 fuzzed the board for texts cut short. A scratch test played
random board states, live and finished, on the six canvases: offers,
claims, a gone opponent, correspondence clocks, long names and titles,
long descriptions, chat lines in several scripts, sent and refused
presets, the opponent's rematch, Game actions and the final position
missing. After each change it listed every shown text whose layout said
it was cut. In 720 states it found 25 distinct cuts. Most were known
choices: the opponent's chat line is one elided line in the status band
and on the card, the widest names beside the landscape board (Round 196),
and a finished game's longest variant descriptions in the 954 px title
(Round 193). Two were not. A measurement of the result card's labels in
seven button combinations on every canvas found "Accept rematch" cut on
the three landscape canvases: it needs 225 px at the caption size, and a
three-up cell there leaves 215–217. The card's buttons now take up to two
lines with no padding above and below, as Review's cooldown labels beside
them already did, so a one-line label stays where it was and "Accept /
rematch" fits the same 96 px button. The final-position notice in the
status band ("Final position unavailable · showing last loaded position")
needs about 420 px for two lines. Round 195 gave it 432 px beside "You won
· Resignation", but a longer status leaves less ("Draw · Threefold
repetition" 337 px in portrait; a landscape panel 243–372, nothing beside
"You won · Opponent left the game"), and it lost its end after "showing"
in 14 of 30 ending and canvas pairs. It now takes three lines, drawn a few
percent closer as the status's are (three caption-size lines are 111 px
and the band 108), which it can from about 308 px. `PlayerBar` gained
`statusAccessoryMinimumWidth`: the status keeps the line first, but where
it still shows whole on two caption-size lines beside that much room, it
wraps to leave it. The board asks for the width at which the whole notice
takes three lines (`captionWidthForLines`, FontMetrics and the same word
wrap Text does). A first try that showed "Final position unavailable"
wherever two lines weren't enough failed
`test_unavailableFinalPositionKeepsKnownResultAndReview`, which pins the
card's whole sentence in the band beside "You lost · Checkmate · −5
rating" (248 px there); and before that, a slot that asked for the words
shown looped, which
`test_aSecondUnavailableFinishLaysOutTheStatusInOnePass` caught. The slot
asks for the whole notice's width, measured apart. The first full suite
after the commit found one more loop, in
`test_finalPositionNoticeOutranksTheLine` (the suite passed, but
`scripts/qml-tests.sh` fails on loop warnings): the chat line read the
notice's shown text to know it was up, and the slot still read the notice
Text's width. Both read the notice's source now; the measured width is
the Text's own to the 1/64 px on Qt 6.4.2 and 6.12.1. A probe of eight
endings on the six canvases now shows the whole sentence in every one, in
one, two or three lines, with the status whole on one or two lines beside
it. Only where the status can't make room and the notice would need more
than three lines does it say "Final position unavailable", which fits two
lines in the slot's narrowest room ("Final position" is 188 px of 192);
the result card and its Show last position button said the rest. New tests in
`tst_live_layout.qml`: `test_theThreeUpCardsLabelsFitOnEveryCanvas` (six
canvases; Rematch, Accept rematch, Last position and Accepting…) and
`test_theUnavailableFinishNoticeIsNeverCut` (six canvases × five endings,
through the backend's `FinalPositionUnavailable` and Show last position).
On the code before they fail 3 and 14 rows. At 9e78850 the full suites
pass 4,397 of 4,397 on Qt 6.4.2 and 6.12.1, with no binding loop or script
warning.

Round 225 fuzzed Review the same way: random finished games from History
(long names, titles, provisional ratings, variants, long openings,
accuracies, clocks, evaluations and judgments, 0 to 121 plies), stepped
through on the six canvases, found nothing cut in 468 states. A second pass
opened the opening explorer, cloud evaluations and Explore mode on each
step, with Lichess's longest values and its lookup failures. Its only cut
was the explorer's move column: a move is bold, shrinks to the caption size
at most, and its column left 130 px, while a promotion with check
("gxh8=Q+") or a queen named by its square ("Qh4xh4+") needs up to 139.
The column now takes the widest move listed (the dialog measures them),
and the White / Draw / Black bar beside it gives way, still at least a
finger wide. New test in `tst_opening_explorer.qml`:
`test_everyListedMoveShowsWhole` (five long moves on the six canvases),
which fails 18 rows on the code before. With it the explorer pass finds
nothing cut in 499 states. A History pass (lists of 14 random games: every
speed, clock and correspondence day, variant, termination, title, rating
change and analysis, with and without a next page) found nothing cut on
83 pages across the six canvases. At c2cc922 the full suites pass 4,427 of
4,427 on Qt 6.4.2 and 6.12.1, with no binding loop or script warning. The
touch monkey at 37e9e57 passes seeds 9855-9858 on both, every quick re-tap
that had to be swallowed swallowed (199 of 199 and 197 of 197).

Round 226 fuzzed Home: random games (every speed, clock and correspondence
time left, variant, rating, unplayable reasons), invitations and sent
challenges (titles, provisional ratings, every clock, side, variant, rule
and rematch, open links) and ratings, paper and dark, on the six canvases.
It found one realistic name cut: on the 954 px portrait canvas a game row
leaves its name 516 px beside a four-digit rating, and a 20-character name
in bold on your move ("MagnusCarlsenFan2024") is 533 px, so it lost its
last characters exactly when the game wanted attention. Round 196 had
measured the row at regular weight, where it is 511 px. The name now steps
down to the caption size before it elides, as a sent challenge's does; a
value longer than Lichess's 20-character names still elides at full size,
as `test_longOpponentNamesElideBeforeTheRating` pins. What stays cut is
the widest possible name (20 W's), 542-559 px even at 30 px. New test in
`tst_text_bounds.qml`, `test_aLongNameStepsDownOnAGameRow`, on all six
canvases; on the code before it fails the 954 px row. At ff5e35b the full
suites pass 4,433 of 4,433 on Qt 6.4.2 and 6.12.1, with no binding loop or
script warning.

Round 227 fuzzed New game the same way: 240 random states (mode, preset or
custom clock, days, variant, side, start position, rating range and
ratings, rated, opponent name, form errors, every cooldown, waiting, ended
seek and the open link's share page) on the six canvases. It found one
cut: a custom clock under 30 s names its speed on the Custom tile,
"UltraBullet", 154 px in bold at the caption size, and five-column tiles on
the 954 px portrait canvas and the 169 px tiles on 1696x954 left it
142-145 px inside their 12 px margins, so the tile read "UltraBull…" on
seven of the 24 mode and canvas pairs. A tile's caption now takes the room
inside its 5 px selected border (centred, so the captions that fitted do
not move), and gives up its weight only where it still would not fit,
which is the 954 px five-column grid: the border still marks the
selection. New test in `tst_text_bounds.qml`,
`test_theCustomClocksSpeedShowsWhole`, over the six canvases and four
modes; on the code before it fails those seven rows. With the change the
pass finds nothing cut. At 9d5e163 the full suites pass 4,457 of 4,457 on
Qt 6.4.2 and 6.12.1, with no binding loop or script warning.

The same fuzz over Settings (272 states and pages: every option, the open
choice lists, account names, version strings, save and sign-out failures
in the backend's words, sign-out pending, paper and dark) finds only the
artificial 20-W account name cut, as Round 196 accepted. Over the sign-in
screen (99 states: QR and token entry, every phase, the shown link,
cooldowns, saved sign-in errors, the sign-out note, failures in the
backend's words) it finds nothing cut.

Round 228 fuzzed the board's Game actions menu: 118 states and pages on
the six canvases, paper and dark, each a random mix of draw and takeback
offers both ways, a claimable draw, a gone opponent's claim, gifts with
and without their wait, berserk, abort, the action cooldown, Resign or
Abort armed, a lost stream, finished games with each rematch, every speed.
Nothing in the menu was cut. Behind it, the 954 px bar cut the board's
title: Lichess plays From Position games casual only, so the longest title
a live game has is "Casual Classical • From Position • 180 min + 180
sec/move", 851 px in bold at the caption size, and the bar leaves it 841
(Round 193 measured the rated wording, which fits at 836). The title now
gives up its weight only where bold would still be cut, as a time-control
tile does; every other title keeps its weight and size. New test in
`tst_live_layout.qml`, `test_theLongestCasualTitleShowsWhole`, on all six
canvases; on the code before it fails the 954 px row. The fuzz's other
cut is Round 196's: a 20-character name beside a title and a rating on a
landscape player card has 283-350 px, less than it needs at the caption
size, and elides there, as `test_aLongNameStepsDownOnAPlayerCard` pins.

An independent review of the UI changes since 0389cef (Rounds 221-227)
found one fault in Round 227: the tile's caption had grown wider than its
clock, and a column lays its lines out from its left edge, so every
clock sat 6 px left of its tile's centre. Both lines are now centred. New
test in `tst_text_bounds.qml`, `test_aTilesLinesShareItsCentre`, over the
six canvases in two modes; on 9d5e163 it fails all 12 rows. The review's
other point, that a first fill of the games list, a first game or one
added at the end is guarded where it reaches into Refresh all's old place,
is Round 222's rule (a finger on the place's edge lands on the card;
`test_aFirstInvitationOverRefreshAllTakesNoTapAtOnce` pins it), so it
stays; the comment that said a first fill is never guarded now says when
it is. It found nothing else in the game rows' names, the result card's
labels and notice, the end presets or the explorer's moves. Rerun on the
change, the Game actions fuzz finds only the two cuts already accepted: a
20-character name on a landscape player card and, once a game ends and
Back shows, a From Position description beside it at 954 px (757 px of
room; Round 193 left those elided, the menu shows them whole). At a1cbf81
the full suites pass 4,475 of 4,475 on Qt 6.4.2 and 6.12.1, with no
binding loop or script warning, and the three tests of Rounds 227-228 pass
on 6.5.3, 6.7.3, 6.8.3, 6.9.3 and 6.11 too.

Round 229 fuzzed the board's overlays: the Moves list of long legal games
made with python-chess (40 to 401 plies, Chess960, and a From Position
game with three queens a side for the widest moves, "cxd8=Q+"), live and
finished, viewing an earlier move or not, paged through; move
confirmation of the widest moves; the promotion picker; and the lost
connection with the backend's longest messages, on the six canvases,
paper and dark (three passes, 1,055 states and pages on Qt 6.4.2, the
second pass on 6.12.1 too). Nothing in the overlays was cut. (The connection details dialog
only opens on a board too short for the notice, which none of the six
canvases is; the suite opens it at 620x900.) Every pass found the one cut
Round 193 had left: once a game ends, or its stream is lost, Back shares
the 954 px bar with the title, and six variant descriptions need 763-835
px at the caption size where the bar leaves 757, so "Casual Classical •
From Position • 30 min + 20 sec/move" lost its clock's end. Such a title
now takes two lines, broken after its last " • " that leaves both lines
whole ("Casual Classical • From Position •" over "30 min + 20
sec/move"); two caption lines are 73 px in the 96 px bar. It stays bold,
and on two lines it fits beside Back's label, so Back keeps "Home"
(`backChevronOnly` asks for the two-line break before it gives up the
label). A title with no such break, or one that fits on one line, is laid
out as before: `test_longTitleElidesBeforeTheAccount` still elides, and
Round 194's chip titles still take Back's label. New test in
`tst_live_layout.qml`, `test_aFinishedVariantsTitleShowsWholeBesideBack`,
seven finished descriptions on the six canvases; on the code before it
fails the 954 px row. With the change the overlays fuzz finds nothing cut,
and the Game actions fuzz only Round 196's 20-character names on the
landscape player cards. At 73be1b8 the full suites pass 4,481 of 4,481 on
Qt 6.4.2 and 6.12.1 with no binding loop, and the new test passes on Qt
6.5.3, 6.7.3, 6.8.3, 6.9.3 and 6.11 too.

Round 230: an independent review of the top bar and tile changes since
9d5e163 found that Round 229's two-line title could break inside a part.
The plan gave the title the wider of its two lines, and where the clock
was the wider, word wrap filled the first line with the clock's first
words: on the 1404 px bar beside the "Unsaved variations · Reopen" chip a
finished "Casual Classical • 30 min + 20 sec/move" read "Casual Classical
• 30" / "min + 20 sec/move", where 9d5e163 had shown it whole on one line
beside Back's chevron (32 such breaks in 797 two-line layouts of its
scan). Both lines must now fit in a width narrower than the first line
plus the next word, and the width falls midway between the wider line and
that, 2 px or more from each (the review measured a laid-out line up to 1
px wider than its metrics), as `ChessDisplay.partLineWidths` sets the Game
actions description's. A clock wider than that keeps the title on one
line, beside the chevron where it needs the room, as before Round 229; a
clock wider than the first line but narrower than it plus the next word
still takes two ("Blitz • Antichess •" / "3 min + 2 sec/move" beside
"Opening draft…" on 954 px, which a first cut of this round, 623b743,
showed cut short). Word wrap also breaks after a hyphen, so the next word
of "Three-check" is "Three-": counted whole, a finished "Rated
Correspondence • Three-check • 14 days/move" beside Back on the 954 px bar
broke as "… • Three-" / "check • 14 days/move". The review's scan now
finds 765 two-line titles, every one broken at a mark. Checked on fresh
bars, each of the 14 titles it still finds cut (all beside a chip) was cut
at 9d5e163 too, and 73be1b8 had broken each inside a part.

`partLineWidths` had the same two gaps. It now takes the next word up to a
hyphen, keeps each width within the text's, and takes a slack that the
Game actions description sets to 2 px: at 455 px, "Casual Unlimited •
Three-check" fitted by its font's measure but not as laid out, and wrapped
as "Casual Unlimited • Three-" / "check". Across 4,672 widths where every
part fits, the description now always breaks at a mark (one break inside
a part before), on Qt 6.4.2 and 6.12.1.

New tests, all additive: in `tst_top_bar.qml`,
`test_aTwoLineTitleBreaksOnlyAfterAMark` (seven descriptions beside four
chips and none, six bar widths, every two-line title's width between its
first line and that line plus the next word) and
`test_aTwoLineTitleBreaksAtAMarkAsLaidOut` (the break read off a hidden
copy's laid-out line widths, hyphenated titles included; it fails on
73be1b8's mid-clock break, on 623b743's cut "Blitz • Antichess" title and
on this round's rule without the hyphen); in `tst_chess_display.qml`,
`test_partLineWidthsBreakAfterAHyphenAndKeepSlack`, which fails on the
previous `partLineWidths`. The review found nothing else in the title's
weight, its re-layout when the bar changes, Back's label or the tiles'
centring. A chip whose text changes on a live bar re-lays the title out
as a fresh bar does.
With the change, 13 files (`tst_top_bar` 48, `tst_chess_display` 62,
`tst_top_corner_layout` 38, `tst_live_layout` 197, `tst_text_bounds` 548,
`tst_board_prompts` 221, `tst_touch_bounds` 290, `tst_game_history_screen`
122, `tst_game_review_layout` 87, `tst_review_explore` 45,
`tst_startup_screen` 13, `tst_design_system` 11, `tst_app_message_routing`
934) pass on Qt 6.4.2 and 6.12.1 with no binding loop; the overlays fuzz
finds nothing cut, and the Game actions fuzz only Round 196's four
landscape names.
At 76b3eff the full suites pass 4,494 of 4,494 on Qt 6.4.2 and 6.12.1
with no binding loop, and `tst_top_bar`, `tst_chess_display` and the
title tests of `tst_live_layout` pass on Qt 6.5.3, 6.7.3, 6.8.3, 6.9.3 and
6.11 too.

Round 231: Text lays some lines out a little wider than their font's
measure. Across 240 game descriptions at the caption size, a Text exactly
its measure rounded up wide ended 3 in Qt's own "…" ("Unlimited •
Three-check" needs 1.23 px more), and none with a pixel more; across
Lichess's 3,177 opening names and their word cuts (7,108 strings, from
lichess-org/chess-openings) at the small size, 272 ("Alekhine Defense:
Buckley Attack") elided with exactly their measured width and none with a
pixel more, on Qt 6.4.2 and 6.12.1 alike. History's details and
`partLineWidths` already kept 2 px; the other fits that compared a measure
with the room did not. The top bar's one-line test, its bold test and the
test that drops Back's label now keep `layoutSlack` (2 px), as its
two-line plan does; Review's opening line and judgment line, the opening
explorer's "White · Draw · Black" caption (elided at its measure and half
a pixel more), the page header's step down from the heading size and a
selected tile's bold caption keep 2 px too. At the edge a title now takes
two lines (or gives up its weight) where it ended in "…" by a pixel, and
the opening line is cut between words where Qt cut it inside one.
New tests, both additive: `tst_top_bar.qml`
`test_aTitleAtTheEdgeOfItsRoomShowsWhole` (four descriptions, rooms from
their regular and bold measures rounded up to 3 px more) and
`tst_game_review_layout.qml`
`test_anOpeningAtTheEdgeOfItsLineIsNeverElidedByQt` (three names, lines
from their measure to 3 px more); each fails on 300e102 on both Qt
versions. The review's chip scan now finds 773 two-line titles (765
before), every one broken at a mark, and the same 1,023 elided, on both.
With the change the full suites pass 4,496 of 4,496 on Qt 6.4.2 and
6.12.1 with no binding loop, and both new tests pass on Qt 6.5.3, 6.7.3,
6.8.3, 6.9.3 and 6.11 too.
The overhang depends on the size: across every third of those names, a
Text its measure rounded up wide elides about 100 of 2,370 at 30 px
(regular or bold) and at 56 px bold, none at 36 or 44 px, and none at any
of these sizes with 2 px more (where it shows, a laid-out line is its
measure plus exactly 1 px: "Amazon Attack" measures 213.63 px and lays
out 214.63 at 30 px). So the widths set to a measure at 36 px
stay as they are: the player bar's status (which wraps or steps down
rather than eliding; none of 479 statuses and names did either at its
measure), the pager's counter (none of 120 page counts cut), a choice
tile's label and Withdraw's.

Round 232: an independent review of Round 231 found its 2 px margin cut
what fits. Two regressions:
- Back gave up its label beside "Casual Blitz • Chess960 • 3 min + 2
  sec/move" on the 954 px bar where the board names the account. The
  title is 658 px in regular and 666 in bold, with 666.16 px beside
  "Home". The drop-label test used the bold measure plus 2 px, while the
  title itself falls back to regular.
- Review's opening line showed "Sicilian Defense: Najdorf…" with room for
  the whole name ("Queen's Gambit…" likewise).

The overhang is not a margin. Text lays a line out at its advance, plus 1
px where the last glyph reaches past it ("k", "ł", "_", and in bold "&"
and "#", depending on the size). That comes out of the glyph's rounded
bounds, and no metric QML offers predicts it: rounding the tight bounding
rect missed about 70 of 6,354 cases. A hidden Text holding the string
gives it exactly: 0 mismatches over 5,200 strings at 30, 36, 44 and 56 px,
regular and bold, on Qt 6.4.2 and 6.12.1. Such a Text is whole at that
width and elides 0.05 px short of it.

So each fit now reads a hidden copy of its whole string:
- The top bar's regular and bold title at the caption size. Back gives up
  its label only where the title fits neither in regular nor on two
  lines. The bold test is exact. The two-line plan takes the title's
  overhang on its last line, and keeps half a pixel, not 2, either side
  of the break.
- Review's judged-move row and opening name. A cut ends in "…", and a
  suggested line's first move ends in a square, piece or mark, all laid
  out at their advance; a new test holds that.
- The explorer caption, the page header and a selected tile's bold
  caption. The tile's copy is held in a property, as an id inside a
  button's content would defeat its deferral.

History's two-line details and `partLineWidths` keep their margin: there
it only moves a wrap and never cuts.

The review's third point, which this round leaves:
- A two-line title's lines share one width, so beside a chip on 954 px
  "Rated Blitz • 3 min + 2 sec/move" still ends in "…" though each line
  would fit at its own width.
- A wider second line laid out by `onLineLaidOut` works on both Qt
  versions. But `test_aTwoLineTitleBreaksOnlyAfterAMark` asks every line
  to fit the title's width, and `tst_live_layout`'s finished-variant test
  asks the first line plus the clock's first word to exceed it.
- That is an owner's call on those tests.

New tests, all additive:
- `tst_top_bar.qml`: `test_backKeepsItsLabelWhereTheTitleFitsInRegular`
  and `test_aTitleIsBoldWhereverBoldFits` (bold at exactly its laid-out
  width, regular 0.25 px short).
- `tst_game_review_layout.qml`: `test_anOpeningThatFitsShowsWhole` (four
  names at their laid-out width to 1.5 px more, and cut between words
  0.25 px short) and `test_aCutRowEndsInAGlyphLaidOutAtItsAdvance`.
- `tst_opening_explorer.qml`:
  `test_theResultsCaptionNamesTheSidesWhereverTheyFit`.

Every one but the glyph check fails on c2ddb0e on both Qt versions.

Results:
- Every opening name and word cut (7,108) shows whole on the Review
  screen at exactly its laid-out width, and is cut between words 0.25 px
  short. Qt never elides one.
- The chip scan finds 764 two-line titles, none broken inside a part, and
  the same 1,023 elided, on both versions. Of the 11 titles that changed,
  9 now fit on one line and 2 stay on two lines, now in bold.
- The eight cut fuzzes match their Round 231 counts.
- The full suites pass 4,501 of 4,501 on Qt 6.4.2 and 6.12.1, with no
  binding loop.
- The new tests and Round 231's edge tests pass on Qt 6.5.3, 6.7.3,
  6.8.3, 6.9.3 and 6.11 too.

An independent review of b2a9bd4 found no defects. It ran these probes on
Qt 6.4.2 and 6.12.1, and both versions gave the same results.
- TopBar scan: 23,760 bars (396 titles × six bar widths × five chip
  states × account shown or hidden).
  - None broke inside a part, cut a two-line title, or cut a title while
    Back kept its label.
  - The 2,552 titles cut short are the same set as at c2ddb0e: titles too
    wide even beside the chevron alone, beside chips at 954 px.
- Dense room sweeps, about 369,000 bars per mode, found the same, and so
  did 118,520 bars at each threshold ±1/64 px.
- `<=` against the laid-out width is exact for HorizontalFit (44→30 and
  30→30) and for word-wrapped text, at fractional x positions.
- Review's judged-move rows, 22 opening names in 0.41 px steps, and the
  New game tiles across grid widths 700–1100 px showed no cut where the
  whole text fits.
- No binding loop. A title change now re-runs the two-line plan about
  2.3 times, against about 1.2 before. This happens within one event and
  only on navigation.
- The app's tree walkers skip `visible: false` items, and no hidden copy
  sits in a positioner.

A tip from the review for probes like these: Back's Row and the chip row
are positioners, so they update their width only when polished. A probe
that changes the label or chip without rendering must call
`forceLayout()` on them first.

Four seeds of the stock monkey on b2a9bd4, two on Qt 6.12.1 (2321, 2322)
and two on 6.4.2 (2323, 2324), took about 2,960 steps each. They used the
Round 219 harvest; the protocol is unchanged since 17 December. All pass,
with no warning and no binding loop.

Round 233 looked for cut text in the dialogs no fuzz had covered: the
variation chooser, PGN export, the open-challenge share card, promotion,
and Home's posted-seeks note. PGN export, the share card and the
posted-seeks note wrap their long texts. Promotion shows only piece
buttons and Cancel. The variation chooser had a real fault:
- Its rows give a line 740 px on every canvas, about eight plies.
- Lines from one position share their first moves. Qt cut each row at its
  end, partway through a move, so three Closed Ruy Lopez lines that part
  at move 9 all read "1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O…".
- Now a line that fits still shows whole. A longer line shows from the
  move where it leaves the others, with as many earlier moves as fit, and
  reaches its end: "… 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7".
- If even that is too long, the line is cut after a whole move (" …").
  A line that differs from the start is cut the same way.
- `VariationTree.fittedLine` decides this. `tipRows` and `savedRows`
  give the chooser each line's moves, and `tips` and `savedLines` keep
  their shape. "Elsewhere in the game" rows work the same way, for each
  position.

New tests, both additive:
- `tst_variation_tree.qml`: `test_chooserRowsCarryEachLinesMoves` and
  `test_aLongLineShowsFromWhereItLeavesTheOthers`.
- `tst_review_explore.qml`:
  `test_longLinesFromOnePositionReadApartInTheChooser`. It loads three
  Ruy Lopez lines and a Queen's Gambit as saved lines and checks them
  through the Review screen, in regular and bold. It fails on c63e63a on
  both Qt versions.

A fuzz of 400 random variation trees, 1,562 chooser rows with a random
current line in bold:
- At c63e63a, Qt cut 826 rows, and 194 read the same as another row in
  the same chooser.
- Now no row is cut and every line that fits shows unchanged, on Qt
  6.4.2, 6.5.3, 6.7.3, 6.8.3, 6.9.3, 6.11 and 6.12.1. This fuzz also found
  no row reading like another, but that claim was wrong: its trees never
  had lines meeting again, and its random numbers varied little. The
  review below found rows that read alike, fixed in Round 233b.

The new tests pass on the same seven Qt versions. The full suites pass
4,504 of 4,504 on Qt 6.4.2 and 6.12.1, with no binding loop.

An independent review of e82db2f found one defect and two risks.
- Defect: rows could still read alike when lines meet again after other
  moves. Each row's start was pushed past where it leaves such a line by
  a closer line of its own. Three repros:
  - The Closed Ruy Lopez played with 5. O-O b5 6. Bb3 Be7 7. Re1: both
    move orders read "… 7… d6 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7".
  - 1. d4 Nf6 2. c4 and 1. c4 Nf6 2. d4, each to the same two ends: both
    read "… 4… O-O 5. Bd3 d5 6. Nf3 c5 7. O-O Nc6". These read apart at
    c63e63a, so this was a regression.
  - Lines saved from the start and after 2… Nf6 that go on alike, as
    "Elsewhere in the game" rows: both read "… 5. Bg5 O-O 6. e3 h6
    7. Bh4 b6 8. cxd5".
- Risk: what fit was measured with `FontMetrics.advanceWidth`, but a row
  lays its title out with the font's hinting. Under full hinting the two
  differed by −5 to +3 px, so Qt could still cut a fitted title: one with
  an advance of 739 px laid out at 742 px in a 740 px row.
- Risk: opening the chooser took 3–4 times as long, since every row
  searched for its start one move at a time. With 200 rows of 36 plies it
  went from 78 ms to 322 ms.
- The rest held: move numbers over 4,000 random trees, row matching, no
  binding loop, and the shapes of the other users of the tree.

Round 233b fixes all three.
- The rule: every title shows at least one move that no other row plays at
  that ply. Rows from different positions are compared by game ply; the
  dialog's new `linesPly` gives the ply its current lines start from.
  Move numbers fix the ply of every move shown, so two titles that follow
  the rule can never match.
- `VariationTree.fittedLine` tries these forms in order:
  1. The whole line.
  2. The end, from where it leaves the lines of its own position, or from
     before a row that ends the same way parts from it.
  3. Either the line's first moves, " … " and its end ("1. d4 … 5. Bd3 d5
     6. Nf3 c5 7. O-O Nc6"), or the cut after a whole move from where it
     parts. Whichever shows more moves wins.
  4. Last, single moves apart with as much around them as fits
     ("1. Bb5 O-O … 7. bxa4 …"). This said the form never appeared in a
     740 px row; the review of 98c7e47 showed it can (Round 233c).
- The dialog fits every title in one pass over both lists (`refitTitles`).
  The pass runs on a change to the lines, the saved lines, `linesPly`,
  the current line, the room or the font.
- It measures on a hidden Text in the rows' font and weight (`lineProbe`),
  so a title fits exactly when its row lays it out whole, whatever the
  hinting. A binding cannot set a Text's text and read its width without
  a loop, so the pass runs from handlers.
- A new current line refits only the two rows whose weight changes.
- Each measured fit is kept, by weight, room, font and text, up to 4,000
  of them.
- Start and end moves are found by binary search.
- Cost with 200 rows of 36 plies: opening takes 150 ms the first time and
  128 ms after (79 ms at c63e63a, 380 ms at e82db2f, on this machine), and
  a new current line takes 6 ms. With 12 rows, opening takes 6–9 ms.
- Left as it was: `deleteVariationFrom` stores the trimmed lines before it
  closes the chooser, so the rows refit once just before it closes. With
  the kept fits, that pass lays out few texts.

New tests, all additive:
- `tst_variation_tree.qml`:
  - `test_linesThatMeetAgainStillReadApart`: the three repros, in a room
    counted in characters.
  - `test_fittedLinesReadApartAndShowOnlyTheirOwnMoves`: 80 random trees
    with move orders swapped and lines saved later that go on alike, in
    rooms of 12 to 48 characters. Every title reads apart and shows only
    its own moves at their plies. A title that fits is whole exactly
    where its line fits. From 32 characters up, every title fits.
- `tst_variation_rows.qml`, a new file for the dialog:
  - Every row is fitted to the room each row's title has, on all six
    canvases, with and without the start row.
  - Lines that meet again read apart at either weight, each as a Text at
    its weight lays it out.
  - A new current line refits only the rows that change weight.
  - Less room refits every title.
- `tst_review_explore.qml`:
  - `test_linesSavedAtTwoMovesReadApartInTheChooser`: from the start and
    from after 2… Nf6, the chooser shows the same four titles, apart and
    whole.
  - It fails if the screen's `linesPly` binding is removed.
- All of them fail on e82db2f:
  - Both new tree tests.
  - 15 of the 17 in the new file.
  - The Review test, which reads four rows alike.
- They pass on Qt 6.4.2, 6.5.3, 6.7.3, 6.8.3, 6.9.3, 6.11 and 6.12.1.

A new fuzz of the chooser: 300 trees per seed, with a fixed random-number
generator. It covers move orders swapped, lines saved elsewhere that go on
as the current ones, and a random current line in bold.
- Seeds 233, 7, 99 and 4242 give 12,409 rows. They ran on Qt 6.4.2 and
  6.12.1, plain and under full hinting. Not one row is cut by Qt. None is
  whole without fitting or cut where its line fits. None reads like
  another, and none shows a move that is not its line's at that ply.
- The same fuzz on e82db2f finds 39 rows alike (seed 233), and 6 cut
  under full hinting.
- At a 600 px canvas, which no reMarkable has, 43 of 3,051 rows overflow.
  All of them are in the last, single-move form, and none reads alike.
- For full hinting, point `FONTCONFIG_FILE` at a fonts.conf that includes
  `/etc/fonts/fonts.conf` and assigns `hinting` true, `hintstyle`
  `hintfull` and `autohint` false in a `<match target="font">`.

The full suites pass 4,524 of 4,524 on Qt 6.4.2 and 6.12.1, with no script
error and no binding loop.

An independent review of 98c7e47 found one defect, one risk and three
nits.
- Defect: form 3's search for where the end starts assumed the text gets
  shorter the later it starts. But the first moves in front grow where the
  end passes a move at which another row parts from it, or the move at
  which this row leaves its own lines. So a row that leaves its siblings
  a few moves before its end skipped the form that shows most of its end.
  Three repros, in a 740 px row (about 40 characters):
  - 1. d4 Nf6 2. c4 and 1. c4 Nf6 2. d4, each going on two ways for two
    moves: "1. d4 Nf6 2. c4 … 7… Nc6 8. a3", where "1. d4 … 5… d5 6. Nf3
    c5 7. O-O Nc6 8. a3" fits.
  - The Queen's Gambit Declined going on two ways after 8… Nxd5, one end
    also reached from 1. c4: "1. d4 Nf6 2. c4 … 9. Bxe7 Qxe7", where
    "1. d4 … 7… b6 8. cxd5 Nxd5 9. Bxe7 Qxe7" fits.
  - The Closed Ruy Lopez saved from the start beside lines from 6. Re1
    that go on alike: "… 5… Be7 … 9… Nb8 10. d4 Nbd7 11. Nbd2 …", where
    "1. e4 … 9… Nb8 10. d4 Nbd7 11. Nbd2 Bb7" fits.
- Risk: form 4 does appear in a 740 px row, which this handoff denied.
  Five move orders, each swapping one pair of the Queen's Gambit
  Declined's moves, give the main line a form-4 title too long for its
  row, and Qt cuts it.
- Nits: runs a move apart were joined by " … "; only the last run reached
  on; the cost differs by Qt version; titles were kept by ply and node,
  which assumed one saved position per ply.
- The rest held: no row reading like another and none showing a move its
  line doesn't play, over 188,000 rows in a Node fuzz, and the dialog's
  refit fuzz on Qt 6.4.2, 6.5.3, 6.8.3 and 6.12.1, plain and under full
  hinting.

Round 233c fixes the defect and the nits.
- Form 3 searches the start in stretches between those points, each one
  from its first move, and takes the earliest start that fits (since
  round 234b, of the stretches' fitting starts, the one that shows the
  most moves). Over
  3,000 random trees in rooms of 30, 42 and 60 characters, and two more
  seeds at 42, it gives the same title as trying every start in turn:
  0 differences in about 150,000 rows. The three repros now read as the
  review expected.
- In form 4, runs that meet read as one. Each run reaches on as far as
  fits: the last toward the end, then each earlier one toward the next,
  joining it where the moves between fit ("… 2. c4 e6 3. Nc3 … 4… Be7 …",
  not "… 2. c4 … 3. Nc3 … 4… Be7 …").
- The dialog keeps each title by ply, position and node
  (`VariationDialog.lineKey`), as the tree keys its roots, so lines saved
  at one ply from two positions keep their own titles. The app saves one
  position per ply, so this was not reachable.
- Left as it was: between the first moves with the end (form 3) and the
  cut after a whole move, the one that shows more moves still wins. So in
  the second repro the 1. c4 row reads "1. c4 Nf6 2. d4 e6 3. Nc3 d5
  4. Bg5 …", seven moves, against six with its end.
- Still a limit: with five or more move orders reaching one position, a
  row can need more moves than its room holds. Reading apart comes first,
  so Qt cuts the end of such a title. The property test holds every title
  within 32 characters or more for its trees; a 740 px row holds about 40.
- Cost is unchanged. Opening the chooser with 200 rows of 36 plies takes
  245–268 ms on Qt 6.4.2 (235–278 ms at 98c7e47) and 123–143 ms on 6.12.1
  (135–157 ms). A new current line takes 21 ms and 12 ms. Almost all of
  it is JavaScript, and it grows with the rows squared times the plies.
  With 12 rows, opening takes 4–10 ms.

New tests, all additive:
- `tst_variation_tree.qml`:
  - `test_aLineThatPartsBeforeItsEndShowsAsMuchOfItAsFits`: the three
    repros, and lines saved from the start and after 2… Nf6 with two-move
    ends ("1. c4 … 6. e3 h6 7. Bh4 b6 8. cxd5 exd5", which read "1. c4 e6
    2. Nf3 Nf6 … 8. cxd5 exd5"), in rooms counted in characters, with and
    without the shared moves index.
  - `test_runsOfMovesReachOnAndJoin`: four move orders of the Queen's
    Gambit Declined, whose main line needs runs: they stay apart in 24
    characters, the first reaches on and meets the next in 28, and they
    read as one in 36.
- `tst_variation_rows.qml`:
  - `test_rowsFromTwoPositionsAtOnePlyKeepTheirOwnTitles`: two positions
    saved at one ply, their tips numbered alike, each row fitted and whole
    in its own moves.
- All three fail on 98c7e47 and pass on Qt 6.4.2, 6.5.3, 6.7.3, 6.8.3,
  6.9.3, 6.11 and 6.12.1, with the chooser's other tests (tree, rows,
  dialog, Review explore) and, on 6.4.2 and 6.12.1, the Review layout.

Checks:
- The review's Node fuzz, seeds 4, 5 and 6 of 3,000 trees and its small
  trees: no row alike and none unfaithful. Titles longer than their room:
  1,328, 1,461 and 1,421, against 1,331, 1,467 and 1,429 at 98c7e47. Rows
  shown whole though they don't fit, because nothing shorter reads apart,
  are the same as at 98c7e47.
- The chooser fuzz (seeds 233, 7, 99 and 4242; 12,409 rows) on Qt 6.4.2
  and 6.12.1, plain and under full hinting: no row cut by Qt, none whole
  without fitting, none alike and none unfaithful.
- The full suites pass 4,527 of 4,527 on Qt 6.4.2 and 6.12.1, with no
  script error and no binding loop. They ran before the Closed Ruy Lopez
  case joined the first new tree test; that file then passed on all seven
  Qt versions.

Round 234 ran the checks under full hinting. The app sets no hinting of
its own, so Qt follows the tablet's fontconfig, which nobody here has
seen. The container's default lays out a line at its
`FontMetrics.advanceWidth`, but a few final glyphs add a pixel ("#" in
bold at 30 px). Under full hinting (`hintfull`) a line's laid width differs
from its hinted advance: by −6 to +3 px on long strings, and at 30 px "c",
"d", "e", "g", "+" and "-" end a line 1–2 px past their advance. An
unhinted `FontMetrics` predicts neither. Only a hidden Text, set
imperatively, measures exactly. Set in a handler it binds nothing, and one
with a string on each line reports its widest line, plain and hinted.

At 98c7e47 under full hinting the full suite on Qt 6.12.1 passed 4,515 of
4,524, with no binding loop. Before that, the eight cut fuzzes cut the same
texts plain and hinted. No status was cut, and 61 of 304 measured strings
laid out wider than their advance rounded up, by up to 3 px.
- The opening explorer cut "exd8=Q#" in its 135 px move column on all six
  canvases (6 failures). The column was the widest move's advance plus a
  pixel, and that move lays out 2 px past its advance. A real cut, fixed:
  the column is now measured by a hidden Text holding every listed move,
  one per line.
- The Game actions description at 1404 px: the advance-based fit, with its
  2 px slack, broke "Rated Classical • Chess960 • 172.5 min + 180
  sec/move" between its parts. That is 790 px laid out in the 792 px menu,
  so the test's one line by advance failed. Nothing was cut. But with a
  line laid out more than 2 px past its advance, Qt would have wrapped
  inside the clock. Fixed: each candidate line is measured by a hidden
  Text set in `onLineLaidOut`. Under full hinting this description now sits
  on one line, whole. The test's data still expects two lines, as at plain
  hinting.
- `test_aCutRowEndsInAGlyphLaidOutAtItsAdvance` (Review layout) pins that
  every glyph that can end a cut row lays out at its advance. Under full
  hinting "c" lays out 1 px past it. Review's fits run in bindings, which
  cannot measure with a hidden Text without a binding loop. So a candidate
  within a pixel or two of its room can still be cut under full hinting.
  Left as a limit: the cut fuzzes under full hinting cut no Review row.
  If a tablet does hint fully, there is an exact way. Put every candidate
  (`judgmentText` with a `fits` that records each and returns false; each
  word-boundary cut of the opening) in one hidden Text, one per line. Its
  `onLineLaidOut` reports each line's laid width (`line.implicitWidth`,
  `line.isLast` at the end). Collect them into a property the fits read:
  the candidates do not depend on the widths, so there is no loop. This
  gave each candidate's exact width on Qt 6.4.2 and 6.12.1, plain and
  hinted.
- Settings at 620x980, which no reMarkable has: under full hinting
  Gameplay ends 2 px short of a page, so the last page starts at 2958,
  inside the 24 px gap above About (2980). With the save notice the reader
  goes to About, as the plan rule says ("a page that began inside the gap
  above a section anchors to that section"). The top row they had is still
  on top. The test's "the page never moves down" check doesn't allow for a
  page that starts in a gap. Not a defect.
- With these fixes the full suite under full hinting on Qt 6.12.1
  passes 4,524 of 4,527, with no binding loop and no script error. The
  three failures are the Review glyph test, the 1404 px description's
  two-line data and the Settings 620x980 gap page above.
- Other widths are still sized by a font's advance rounded up: page bar
  labels, clock and status chips, History card columns, Settings tiles,
  Sign-in steps, the top bar's back label and two-line title. None was cut
  in the cut fuzzes under full hinting. If a tablet shows a text a pixel
  or two short, look there first.
- Run the suite under full hinting with
  `FONTCONFIG_FILE=<fonts.conf> scripts/qml-tests.sh` (the fonts.conf as
  in Round 233b). Full hinting is not fontconfig's default; whether the
  tablet uses it is not known.

Round 234b: an independent review of 55cf03c and Round 234 found one minor
defect and two nits.
- Defect: form 3 took the earliest start that fits in any stretch, and
  only then weighed it against the cut after a whole move. A later
  stretch's longer head can show more moves in fewer characters. So a
  fuller title lost, and in one case a cut with no end won: "1. e4 a3
  2. h6 Nf3 3. Nc6 exd8=Q+ 4. Kxd8 Bc4 5. Bc5 d3 …" (57 characters, ten
  moves), where "1. e4 a3 2. h6 Nf3 3. Nc6 … 4… Bc4 5. Bc5 d3 6. d6 Be3"
  (54 characters, eleven moves) fits. Those moves are made up, and no
  opening's move orders were found to show it. In the reviewer's fuzz it
  hit 2 to 12 rows in 29,000, all of them headed.
- Fix: every stretch is searched, and of the starts that fit, the one
  that shows the most moves wins (the earliest of those that tie). Five
  seeds of 2,000 trees, measured in characters and in uneven widths, give
  the same titles as trying every start and taking the most moves: no
  difference in about 98,000 rows each way. The property fuzz, seeds 1 to
  6, counts the same as at 55cf03c, with no row alike and none showing a
  move its line doesn't play. Opening the chooser with 200 rows of 36
  plies takes 230–261 ms on Qt 6.4.2 and 125–146 ms on 6.12.1, as before.
- Nit, not reachable: titles are now kept by position, but a row's name
  and its open signal still carry only ply and node
  (`openedLine(ply, nodeIndex)`). With two positions saved at one ply,
  both rows would open the game's line. The app saves one position per
  ply.
- Nit, not reachable: when the Game actions description's font changes,
  Qt lays the Text out before the hidden measuring Text takes the new
  font. So its line widths lag one font behind until the next layout. The
  FontMetrics before it had the same order. Theme sizes are constants, so
  the app never changes this font.
- Held:
  - The explorer column follows its moves when the lookup changes while
    the dialog is open.
  - Ten descriptions at every width from 300 to 1000 px, 7,010 layouts on
    both Qt versions, plain and hinted, break exactly as packing whole
    parts by laid width would.
- New test (additive): `test_aLaterStartThatShowsMoreMovesWins` in
  `tst_variation_tree.qml`. It fails on 55cf03c and passes on Qt 6.4.2,
  6.5.3, 6.7.3, 6.8.3, 6.9.3, 6.11 and 6.12.1, with the chooser's other
  tests.
- The chooser fuzz (four seeds) on Qt 6.4.2 and 6.12.1, plain and under
  full hinting: no row cut by Qt, none whole without fitting, none alike
  and none unfaithful.
- The full suites pass 4,528 of 4,528 on Qt 6.4.2 and 6.12.1, with no
  script error and no binding loop; at 732dcde also on 6.5.3, 6.8.3, 6.9.3
  and 6.11.

Round 235 ran the stock monkey (`scripts/monkey.sh`) at 9bfa649 with a fresh
harvest of 1,585 replies of 90 types. Four seeds on Qt 6.12.1 and four on
6.4.2 each took about 2,950 steps and passed. They logged no binding loop
and no script error, and every warning was the app's own log of a backend
error the run injected. The variation tree's property fuzz ran six more
seeds (7–12, 2,000 trees each). It found no rows alike, none unfaithful and
no wrong marks; its other counts are where rooms of 10–69 characters are
too narrow to keep lines apart, as in earlier rounds.

Round 236 ran the touch monkey (Round 220's scratch copy) at 43e5aa2,
with Round 235's harvest. On Qt 6.4.2 seeds 9865–9868 passed (about
3,600 steps each). On Qt 6.12.1 seeds 9861 and 9863 passed, while 9862
and 9864 stopped on a tap that was not delivered. In both, the target
hid as the finger landed: the sign-in page bar's Next, 3 ms after "Sign
in without a token" showed a page that needs no bar, and Home's "1
challenge" shortcut, after a Home read with no challenge. Its stale place
in the hidden top-bar row is what the culling probe named. The stock
monkey has the same gap, which the owner patch
`monkey-hidden-and-deleted-targets.patch` closes. With the copy logging a
target that hid under the tap, 9862, 9864, 9869 and 9870 passed on
6.12.1. Over the ten whole seeds the double-tap guard swallowed every
quick re-tap that had to be swallowed (343 of 343 on 6.12.1, 191 of 191
on 6.4.2) and no slow one (0 of 294, 0 of 182). There was no binding
loop and no script error.

Round 237 soaked Review's saved-lines chooser (`VariationDialog`): rounds
of random saved lines, the rows made anew and every title fitted again.
With its fit cache made to empty itself every 50 entries, it crashed Qt
6.4.2, 6.7.3, 6.8.3 and 6.9.3 (not 6.12.1) within 1,600 rounds. The crash
was in the garbage collector (on 6.7.3, in its sweep while the Repeater
made rows). The cache was emptied by deleting each key from an object that
a property held. Deleting keys one by one from such an object, as it keeps
taking new ones, crashed the same way. Copying the object, deleting from the
copy and assigning it back did not crash, and neither did deleting from new
objects or measuring with no cache. The app's cache of 4,000 entries
empties itself less often, and the soak never crashed it, but each emptying
is the same risk. Now:
- A full cache is replaced by a new `Map`, never emptied key by key.
- The two other places that deleted from an object a property holds (an
  account's waits kept over a switch, and the route a game-creation
  request holds) work on a copy, as the rest of the app already did.

What the round checked:
- With the cache made to empty every 50 entries, the new code passed 1,600
  rounds on Qt 6.4.2, 6.7.3, 6.8.3 and 6.9.3.
- As committed, it passed 4,800 rounds on 6.4.2 and 1,600 on 6.7.3, 6.8.3,
  6.9.3 and 6.12.1.
- Its memory is no higher than the old cache's: on 6.8.3 the new code
  peaked at 74–83 MB and the old one at 91 MB.
- What memory still rises with comes from making the rows. On 6.7.3, with
  the cache emptied every 50 entries, it went 61→65 MB over 1,600 rounds,
  but held at 53–55 with the rows left unmade. On 6.4.2 it went 66→82 MB
  over 4,800 rounds, slowing all the way. On 6.12.1 it rose 1 MB over
  1,600 rounds.
- Opening the chooser costs the same: 300 rows open in 448–449 ms on 6.4.2,
  against 436–443 ms before.
- The variation, routing, rematch, New game and chat tests pass on all
  seven Qt versions with no binding loop or script error.
- Leaving out either assignment back in `main.qml` fails routing tests
  (two for the routes, five for the waits).
- The full suites pass 4,528 of 4,528 at b273583 on Qt 6.4.2 and 6.12.1,
  with no script error and no binding loop.

The soak is now `scripts/chooser-soak.sh` (below). Against the old cache
emptied every 50 entries, it stops on Qt 6.8.3's crash. A planted leak of
200 KB a refit fails it within 200 rounds. Don't delete keys from an
object that a property holds: replace the object.

Round 238 ran test files under Qt's aggressive garbage collector
(`QV4_MM_AGGRESSIVE_GC=1`: a collection on every allocation, 30 to 60
times slower), to catch an object freed while something still used it.
Run that way, the screen warm-up test logged nine TypeErrors as the board
closed. The chat preset grid's `Theme` was gone while its buttons still
laid out, and their `compact`, turning false as they left the grid, read
sizes from it. Each preset button now reads its sizes from a `Theme` of
its own. They are fixed sizes, so nothing changes on screen.

What the round checked, all under the collector:
- The warm-up file passes with no script error on Qt 6.4.2 and 6.12.1
  (nine before).
- These pass in full on both versions with no script error or binding
  loop: variation rows, the variation dialog, Home boards, Home last
  games, Home moved controls, the review sheet, promotion, confirm
  action, board preview, the start screen and move list rows.
- On 6.4.2, Settings moved rows, Home moved cards, the cooldown, Back to
  Home and the opening explorer pass in full. On 6.12.1, the shared
  components, dialog moved controls, live chat and rematch do.
- Files that build the whole app for each test take an hour and more.
  On 6.12.1, board prompts reached every test before its limit. Text
  bounds on both versions, and board prompts, chat and rematch on 6.4.2,
  ran in part. Every test reached passed, with no script error.
- Three checks fail, none from the app. Two in the moved-row dialog file
  check that the one-second moment after a move is still running, and 11
  and 19 seconds had passed (402 and 108 ms without the collector). Their
  checks that the guarded taps answered nothing pass. On 6.12.1, the
  cooldown test whose change handler extends the wait never ends: the
  handler clears its `action` only after `extend()` returns, so the change
  that call makes runs the handler again. Each nested call reads a later
  millisecond under the collector and moves the wait once more. Clearing
  `action` before the call makes it pass in 3,043 ms. No handler in the
  app changes a wait from a change of it. The test is left as it is.
- Nothing the app makes from JavaScript is left without a parent: the
  e-ink flash areas, their timers, the cooldown counts and the warmed
  screens all have one, so the collector cannot take them early.
- Without the collector, the full suites pass 4,528 of 4,528 at e28c09a
  on Qt 6.4.2 and 6.12.1, with no script error and no binding loop.

Round 239 finished the collector pass on Qt 6.8.3, nearer the tablet's
Qt than the two versions before. The 36 test files round 238 left, and
the message routing file, ran under `QV4_MM_AGGRESSIVE_GC=1`. Files that
reached their time limit ran again from the first test not reached. All
61 test files have now run under the collector, some in part. On 6.8.3,
1,436 test results passed and eight failed, none from the app. No log
held a script error, a binding loop or any other warning. Nothing in
the app changed.
- These pass in full: board square refresh and marks, the move request
  gate, the steady clock, theme contrast and tokens, dark mode edges,
  board style, QR encoding, small controls, the variation tree, history
  format, chess display, the paged flickable, Home screen and layout,
  the design system, sign-in layout and screen, board interaction, top
  corner layout, the top bar and swipe gestures.
- These ran in part, up to 40 minutes a file, each test reached passing:
  live layout, Review layout and explore, judgments, New game, History,
  Settings, premove, live confirm and Explore, touch bounds, the real
  game replay, message routing and the rest of double tap.
- `tst_qr_code` failed once, in `test_runsAtTheEdgesArePaintedWhole`: the
  known grab of a half-drawn frame (rounds 142 and 148). With
  `docs/proposed-test-changes/qr-code-retry-grabs.patch` applied, the
  file passed three runs of three under the collector.
- Seven double-tap cases failed at the guard's wall-clock cap. By the
  test's event times each press came 39 to 700 ms after the first tap,
  but under the collector the screen that tap opened took so long to
  build that the press reached the guard 9.6 to 18 s later by its wall
  clock (a probe logged each gap). Past 1.5 s, plus the answer's delay of
  up to 1.5 s more, the guard takes no press as a double tap's second, by
  design, for platforms that leave event times at zero. Without the
  collector the file passes 71 of 71 on 6.8.3. Screens open in tens of
  milliseconds here (round 156), so the tablet's slower cores stay well
  inside the cap.
- Without the collector, the full suites pass 4,528 of 4,528 at c2a4075
  on Qt 6.8.3 and 6.9.3, with no script error and no binding loop.

Round 240 ran the stress tools under the collector, to reach screen
changes and timings the suite does not. Nothing failed, no log held a
script error or a crash, and nothing in the app changed.
- The monkey (`scripts/monkey.sh`, round 235's harvest) ran seeds
  24001–24004 at 400 steps, two on Qt 6.8.3 and two on 6.12.1, 42 to 56
  minutes each. All four passed with no warning, over 1,562 steps: 593
  taps, 348 injected backend messages, 262 answered requests, 156 fired
  timers, 50 clock jumps, 41 turns across the six canvases, 29 boards
  opened, 33 reviews and 33 screen changes. The scratch copy had the
  proposed monkey patch applied, and it never came into play: no target
  hid under a tap.
- The chooser soak ran 150 rounds a test. On 6.12.1 both tests passed:
  the kept chooser read 66, 101, 101 and 101 MB, the one made each round
  100 MB throughout. On 6.8.3 the kept chooser passed (62, 82, 82, 83
  MB) and the other test reached the 90-minute limit unfinished.
- The screen soak ran 90 minutes on each version, but a cycle takes over
  100 seconds under the collector, so neither reached its first reading
  at cycle 50.
- Without the collector, the full suites pass 4,528 of 4,528 at f969a67
  on Qt 6.5.3 and 6.7.3 too, with no script error and no binding loop.
  With rounds 238 and 239, the same suite now passes at the current app
  on 6.4.2, 6.5.3, 6.7.3, 6.8.3, 6.9.3 and 6.12.1.

Round 241 had the two app changes since round 234b's review reviewed
afresh: 732dcde (the start form 3 takes) and b273583 (the chooser's fit
cache and the two copies in `main.qml`). The review found nothing wrong.
- A brute-force search over every start agreed with form 2's search in
  all of 242,014 calls on random trees with shared tails, with widths
  both fixed and proportional.
- 12,000 fits across the cache's replacement matched fresh measurements,
  and the cache never held more than 4,000 entries. Its key holds every
  input of the measure: weight, width, font and text.
- The copies in `main.qml` keep the old results. The routes object now
  signals a change on each write, which nothing listens to. Every other
  `delete` in the app also works on a copy.
- The double-tap guard pushes and shifts its carried answers in place.
  That is an array, not an object losing keys, and the guard's file ran
  under the collector in round 239 with no crash. A small probe of both
  shapes crashed neither, so it settles nothing either way.

Round 242 ran the UI audit again, its first run since round 199, with
rounds 200 to 238 changed since. At d55631a (`scripts/ui-audit.sh`, Qt
6.4.2) it visits 51 states with 0 findings, and its self-test sees all
13 checks fire on planted defects. All 69 files in `frontend/ui` pass
qmllint with the suite's settings.

Round 243 looked for dead code in `frontend/ui`: every function, property
and signal declared there, counted against every code file in the repo.
Two Theme tokens were used nowhere, `pillRadius` and `sectionRailGap` (the
cards' rails sit at their padding plus `sectionRailWidth`), and are gone.
- Nothing else is unused. 21 names the app itself never reads are read
  by tests or the design capture: test views such as `logOutArmed` and
  `resultActionsArmed`, the cooldowns' `*RetryAt` aliases, and tokens
  `tst_theme_tokens` pins. They stay.
- qmllint finds no unused import, and every function in the `.js` files
  is called.
- The theme, contrast, design-system, component and small-control tests
  pass on Qt 6.4.2 and 6.12.1 with no binding loop or script error.
- The full suite passes 4,528 of 4,528 on Qt 6.4.2 without them, with
  no binding loop or script error.

Round 244 checked the README's twenty images against the screens at
b05178c, captured with `scripts/ui-screenshots.sh` and scaled as in round
198 (600 px wide, 256 colours). Seventeen match their capture to the pixel.
- `game-over.png` is replaced: since round 238 the chat presets above the
  board size themselves from their own tokens, so they sit narrower.
- `game-history.png` is kept. Its dates differ only because the capture
  sets its games' times from the moment it runs: a game two hours old
  reads "Yesterday" just after midnight.
- `home.png` is kept: a few pixels of the clock differ, the
  capture's time again.

Round 245 ran the backend battery at 697701f (Rust 1.97), unchanged since
its last merge:
- With `transport,test-endpoint`: 658 library tests pass (6 ignored) and
  all 128 AppLoad router scenarios pass.
- Plain `cargo test`: 532 pass (5 ignored).
- clippy with `-D warnings` is clean with and without the features, and the
  `production` build checks.
- Docs: `docs/ui-audit.md`'s critique and backlog now say they were written
  before wave 2. The orphaned `ChessGlyphs.ttf` it says to delete is gone.

Round 246 ran the randomized backtests with seeds no round had used.
- Backend at 697701f: protocol fuzz seeds 201 and 202 (20,000 messages
  each) were answered with no failure; Lichess was asked about 3,000 times
  at 32–34 routes. The scenario backtest played 50,000 random games from
  game 200,001 in 276 s with the session and client in step throughout.
- Touch monkey (round 220's scratch copy, round 235's harvest) at
  5588329: seeds 24501–24502 on Qt 6.12.1 and 24503–24504 on 6.4.2 all
  passed, 4,261–4,371 steps each. It is the first touch run since rounds
  237 and 238 changed the chooser's cache and the chat presets.
- The guard swallowed every quick re-tap it had to (108 of 108 on
  6.12.1, 120 of 120 on 6.4.2) and none of the 221 slow ones.
- The only warnings were the app's logs of the backend errors the
  monkey injects. No binding loop, no script error.

Round 247 ran the UI audit on the five other canvases, in scratch copies of
`tst_audit.qml` with only its size changed, at a4a4d1e. Every canvas had 0
findings, and each self-test saw all 13 checks fire:
- Portrait: 1404×1872 (48 states) and 1620×2160 (44).
- Landscape: 1696×954 (64), 1872×1404 (43) and 2160×1620 (47).
- The counts differ only in pages: paged content splits differently on each
  canvas.
- No state was skipped. There was no warning, binding loop or script error.
- A look at the landscape captures (game over, Home, Review, New game) found
  nothing the checks miss.

Round 248 timed compiling each screen at a9d4f1c against 3857da4, the commit
that added the warm-up after round 156. It used a scratch test per screen:
`Qt.createComponent` with Qt's disk cache off, median of 5 runs. On Qt 6.4.2
(6.12.1 in brackets):
- BoardScreen 245 to 266 ms (173 to 183).
- GameReviewScreen 130 to 144 (97 to 103).
- HomeScreen 60 to 67 (45 to 50).
- SettingsScreen 51 to 61 (38 to 45).
- SeekScreen, GameHistoryScreen and LoginScreen grew by 1 to 3 ms.
Each grew about in step with its code. Settings grew most: rounds 209–216
added 28% more lines to it (holds, the reader's place, the moved-row guard).
The board, New game, Review and Home still compile ahead on Qt's loader
thread, so a tap waits on this only for Settings, History and sign-in.

Round 249 swept `VariationTree.fittedLine`, the chooser's row fit, with 373
mutants: operators, constants, `…` strings and deleted statements. Each ran
against `tst_variation_tree`, `tst_variation_rows` and `tst_review_explore`.
- 255 failed a test (25 of them by hanging in a binary search).
- 118 passed. A scratch harness ran each of those beside the original on the
  fuzz's trees: 12 seeds, one in three from six moves only, at rooms of 10
  to 48 characters (64,143 titles).
- 77 gave the same titles everywhere.
- 34 showed fewer moves, or a title that no longer fit, where the original
  fitted more. The fuzz checks only that titles differ as text and show the
  row's own moves, so it let them pass.
- Three broke a promise in the code's comment: a title holds, for every other
  row, a move that row does not play there. Two titles that differ as text
  can still both fit one line. The original keeps this on all 64,143 titles.
- Seven showed more moves on some rows. Two of them dropped the `… ` before
  a cut that leaves out the first move ("1… Rxe8+ …"), which hides the
  left-out move. Two only broke ties the other way. One (`reach = start +
  2`) shows "1. d6 d6 …" where the original shows "… 1… d6 …": form 3
  wins whenever it fits, and is not weighed against form 4. That happens
  only at 20 characters or fewer, and the chooser's rows hold about 40 on
  every canvas, so the app is left as it is.
`tst_variation_tree.qml` (a judge file) gains two tests, additive only:
- `test_fittedLinesShowWhatTheyHaveRoomFor` pins the exact titles of 13
  small choosers (43 lines, rooms 24 to 48). They were picked from the
  harness's cases, then shrunk line by line while each mutant still failed.
- `test_eachTitleHoldsAMoveNoOtherRowPlaysThere` checks that promise over 6
  other seeds at rooms of 10 to 48 characters. A line wholly inside another
  (a saved line at a later move) is excused from that one.
Together they fail 38 of the 41 survivors whose titles differ. The three left
differ only at 20 characters or fewer. The file takes about 5 s instead of
0.7, passing 40 of 40 on Qt 6.4.2 and 6.12.1, with no binding loop.

Round 250 ran the full suite at 980386d on Qt 6.4.2: 4542 passed, 0 failed,
no binding loop or script error. It then swept the title layout in
`TopBar.qml` (lines 20 to 225: the edges, Back's label, `twoLinePlan` and
the title's bindings), which rounds 229 to 232 changed after round 135's
component sweep. 121 mutants ran against `tst_top_bar`; the 31 that passed
ran against `tst_design_system`, `tst_live_layout` and `tst_text_bounds`.
- 90 failed `tst_top_bar`, and two more (the measuring copies made visible)
  failed `tst_live_layout`.
- Nine changed how the title fits and nothing failed: a plan from the bold
  font's measures with regular widths, a lost overhang, a regular width
  read for the bold, only one weight tried, two lines where one fits.
  The tests checked the title at a few fixed widths, and the changes show
  only in between.
- One kept Back's label with a quarter pixel too little room for the title.
- One loosened the half-pixel margin that keeps a font's rounding from
  moving the break.
- The rest are left as they are. Six change the guard that waits for the
  measuring fonts; once those fonts load, the title comes out the same. The
  other twelve change only a title or Back label of one character, an empty
  title, a room of 1 px where there is none, exact ties of measures, a near
  tie, an overhang of at least a pixel, or a pass of the loop that can never
  return or repeats the regular one.
`tst_top_bar.qml` (a judge file) gains three tests, additive only:
- `test_aTwoLineTitleIsWholeInEveryRoom` sweeps five titles from 120 px to
  their bold width in quarter pixels. A title on two lines is never cut and
  takes two lines only where one would not hold it. Each title takes two
  bold lines somewhere and two regular lines somewhere. With room for
  exactly its regular width, it shows whole on one line.
- `test_backKeepsItsLabelWhereTheTitleFitsExactly` checks that Back keeps
  its label with exactly room for "Settings", and drops it a quarter pixel
  short of that.
- `test_aTwoLineTitleKeepsHalfAPixelEitherSide` lays each two-line title out
  again: each line sits half a pixel or more inside the width, and the
  first line plus the next word is half a pixel or more too wide.
They fail 11 of the 29 survivors. The file takes about 20 s instead of 14,
passing 54 of 54 on Qt 6.4.2, 6.8.3 and 6.12.1, with no binding loop.

Round 251 swept `MovedPressGuard.qml`, the guard from rounds 214 to 221 that
voids a finger's press on a control that has just moved under it. 103
mutants ran against `tst_dialog_moved_controls`, `tst_settings_moved_rows`
and `tst_dialog_moved_rows`: 51 failed a test and 52 passed.
- Nine of those passed where the guard does go wrong:
  - its one-second timer set the mark of the reader's own tap again, so an
    answer from Lichess long after a tap counted as the reader's;
  - every guarded press beside what moved raised a `TypeError`, which no
    test reads;
  - a second or third finger held on a moved control found no swallower,
    or one already holding a press, or the search for one never ended;
  - a swallower holding its press let go of it, or let go as it took it.
- The rest are left as they are:
  - On Qt 6.4.2, 6.8.3 and 6.12.1 Qt hands the watches only a passive grab
    and its end, so the branches for a cancelled or overridden grab never
    run (3). Nor does the check for an end without a grab, which the
    per-watch counts serve (9).
  - `pressHeld` only gates a return that no release reaches (3).
  - Starting values that the owners set or the first frame clears (5), and
    changes that only add looks (3).
  - A press on the exact edge of a rect, or a swallower a pixel off (8).
  - The disarm timer and its loop (7). Logged, it never found an armed
    swallower without its press on those three Qt versions; it stays for a
    press its swallower does not take.
  - The own-tap timer's restart, which matters only where no frame comes.
  - Four changed only `voiding` and `voidedCount` (one by leaving `guards`
    returning `undefined`), which nothing reads. Both are now gone.
`tst_dialog_moved_controls.qml` (a judge file) gains three tests, additive
only:
- `test_anAnswerLongAfterATapIsNotTheReaders`: a tap that changes nothing,
  1.3 s, then an answer brings New where A stood. The mark is gone, the
  guard is on, and a finger aimed at A takes nothing.
- `test_threeFingersHeldOnWhatMovedTakeNothing`: three fingers land one
  after another as New, A and Right come where A, the pair and B stood,
  and stay down. None taps, and B answers once the moment is over.
- `test_aTapBesideWhatMovedIsJudgedCleanly`: with `failOnWarning`, taps on A
  and B while Accept comes into the pair's row go through with no script
  error.
They fail all nine. The file passes 21 of 21 on Qt 6.4.2, 6.8.3 and 6.12.1,
and the other two guard files pass there too, with no binding loop or
script error.
The full suite with these changes passes 4548 of 4548 on Qt 6.4.2, with no
binding loop or script error.

Round 252 swept the dialog's half of that guard in `AppDialog.qml` (lines
120 to 250: `takesTaps`, `controlLayout`, `noteRowMoves`, the reset on
hiding and the overlay hooks), added in rounds 217 and 218 after round 134's
component sweep. 145 mutants ran against `tst_variation_rows`,
`tst_variation_dialog` and the two dialog guard files: 71 failed and 74
passed. Of those, `tst_components` failed six (the first page on showing
again, the overlay flash on opening and on a size change).
- Nine of the 68 left were real gaps:
  - a control that is a MouseArea inside a row (a choice tile, a Moves
    list cell) went unseen as it moved sideways, or one nested in a frame,
    or every visible one, or the first;
  - the page bar coming in as rows outgrow a page went unguarded;
  - a turn of the screen held back every row it moved;
  - a card placed by x flashed on closing where it had opened.
- The rest are left as they are:
  - Five see controls made of a TapHandler; no dialog has one.
  - 20 loosen the filters that keep hidden, empty or barely shown rows and
    controls out. They only look at more, and nothing moves a hidden
    control.
  - 14 shift an offset or a threshold by a pixel or less.
  - Five change how deep controls are looked for; they differ only five
    levels down.
  - Four drop the check for rows stacked mid-layout, which no look ever
    sees: a press lays the column out first, and looks come after layout.
  - Five change the starting or reset width, or the empty first look,
    which returns anyway as the width is new.
  - Two more: any item with `down` or `autoRepeat` alone counts as a
    control, and a row that is a control has its inner controls listed.
    No such item or row exists.
  - Two only skip a scheduled look or a stopped timer: dialogs look every
    frame, and a hidden card's rects are cleared.
  - Two drop the width or the height handler; a Loader sets both at once,
    so either alone covers the other.
Two judge files gain tests, additive only:
- `tst_dialog_moved_controls.qml`:
  `test_aTouchAreaMovedSidewaysInARowIsHeldBack` (a MouseArea cell widens
  and moves a nested one sideways),
  `test_aTurnOfTheScreenHoldsNothingBack` (portrait to landscape, Right
  answers at once) and `test_aPageBarComingInTakesNoFingerTap` (30 rows
  arrive; a finger on the page bar's Next does not turn the page until the
  moment is over).
- `tst_components.qml`: `test_aCardMovedWhileOpenFlashesWhereItStands`.
They fail all nine. Both files pass, 24 of 24 each, on Qt 6.4.2, 6.8.3 and
6.12.1, with no binding loop or script error.

Round 253 swept the Settings half (`SettingsScreen.qml` lines 120 to 215:
`readerMoved` and `noteRowMoves`, rounds 214 to 216) against
`tst_settings_moved_rows` and `tst_settings_screen`. Of 76 mutants, 51
failed. One of those, without the check for rows stacked mid-layout, grew
past 6 GB and was stopped. 25 passed.
- Four were real gaps, all in rows no test aimed at:
  - a card's first row left out;
  - the page's top row left out, by the page top read a pixel low or by the
    comparison starting at the second row;
  - the first row that moved given no rect: Auto-queen at the top of the
    page the refusal turns to.
- The other 21 are left as they are:
  - Ten shift a threshold or a rect by a pixel or less, or turn a strict
    comparison into one that includes exact ties.
  - Three change only the x of a point whose y alone is read.
  - Three loosen the stacking check, which no look sees after a press's
    layout.
  - Two always list the notice or the page bar, hidden or not. Each
    changes place as it is shown, so it still counts as moved.
  - Two only leave the moment's flag set with no rects after a page turn,
    or skip a first look that returns anyway.
  - One drops the early return on a discarded screen.
`tst_settings_moved_rows.qml` (a judge file) gains one test, additive
only: `test_everyControlARefusalOrDismissMovesIsHeldBack`. It runs on all
six canvases, over the first three pages of each. On each page it refuses
the lowest switch, then dismisses the notice. Each time a finger taps
every control that moved on the shown page or came onto it, and nothing
answers: no save, and no choices for Auto-queen or Confirm moves. Controls
move on the 954 x 1696 and 2160 x 1620 canvases. On the other four the
notice only covers the page's last rows, so the check there is that
nothing moves unguarded. It fails all four gaps. The file passes 19 of 19
on Qt 6.4.2, 6.8.3 and 6.12.1, with no binding loop or script error.

Round 254 swept Home's half (`HomeScreen.qml` lines 537 to 633:
`controlBlocks` and `noteCardMoves`, rounds 214 to 222) against
`tst_home_moved_cards` and `tst_home_moved_controls`. Of 82 mutants, 50
failed and 32 passed. `tst_home_screen`, `tst_home_layout` and
`tst_home_return` failed none of the 32.
- Four were real gaps:
  - Places cards left were dropped when a look came before a new card was
    placed, so the card on one went unguarded.
  - A card seen before it was placed counted as placed at its section's
    top, so it was guarded as having moved once placed.
  - Either half of the height check was dropped, so a card that grew where
    it stood went unguarded.
  - None of this shows on Qt 6.4.2, 6.8.3 or 6.12.1 without a look made
    before the layout. That is what newer Qt can do, and what a press
    does.
- The other 28 are left as they are:
  - Eleven change how a control of Home's own counts as moved. One
    always counts it, some compare a top with a height, and some drop the
    height check. A control that stays put still covers its place, so no
    new card can stand there. One that only grows or shrinks moves the
    cards or the control below it, which are judged on their own.
  - Ten shift a threshold or an offset by a pixel or less, or count
    touching edges as overlapping.
  - Four change the filter on a section's children: one starts after its
    heading, one has an equal top count as unplaced. Every child is a
    heading, a Repeater or a listed card, and no listed card is hidden.
  - Two count a control of no height, or not one 1 px tall; no control
    has such a height.
  - One drops the early return on a discarded screen.
`tst_home_moved_cards.qml` (a judge file) gains three tests, additive
only:
- `test_aReplacementLookedAtBeforeItIsPlacedTakesNoTap`: Home looks before
  Cat's card is placed on Ann's place.
- `test_aCardAddedBelowAndSeenBeforeItIsPlacedAnswersAtOnce`.
- `test_anInvitationWhoseTermsGrowTakesNoTap`: a later read adds the side,
  "Rated" and five rules. Ann's card grows where it stands, and Accept
  moves down but is still under the finger. Accepting would agree to terms
  the panel has yet to show.
They fail all four gaps. The file passes 20 of 20 on Qt 6.4.2, 6.8.3 and
6.12.1, with no binding loop or script error. The full suite at the round
253 head passes 4558 of 4558 on Qt 6.4.2, with no binding loop or script
error.

Round 255 swept the press side of Home's guard: `CardAction.qml` (Accept,
Decline, Withdraw), `FingerPressWatch.qml` and the game row's press in
`HomeGameRow.qml` (lines 215 to 260). They ran against the Home guard
files, `tst_home_screen` and `tst_small_controls`. Of 35 mutants, 25 failed
and 10 passed.
- Four were real gaps:
  - Either press stopped running Home's look first, on a card button or on
    a game row. In the suite the queued look always ran before a press
    arrived. On the tablet, Qt's own event loop can hand a press on first,
    which round 215 met.
  - A game row no longer checked that the press was made on it: with the
    row moved mid-press, a release on it opened its game. Two mutants.
- The other six only change a starting value that a binding or each press
  sets: a card button's index and guard, the press watch's answer, the
  game row's void flag. Or they read every grab of the press's point, which
  is from the same device.
`tst_home_moved_cards.qml` (a judge file) gains three tests, additive
only:
- `test_aPressBeforeTheQueuedLookOnAMovedInvitationIsVoid` and
  `test_aPressBeforeTheQueuedLookOnAReorderedGameOpensNothing` lay the
  section out with `forceLayout` and tap before any queued call runs.
- `test_aGameMovedAwayMidPressOpensNothing`: an invitation above moves the
  game mid-press.
They fail all four. The file passes 23 of 23 on Qt 6.4.2, 6.8.3 and 6.12.1,
with no binding loop or script error.

Round 256 swept the Settings reader's place and its reveals in
`SettingsScreen.qml` (rounds 209 to 213). Lines 212 to 400 hold `anchorAt`,
`anchoredTop`, the notice's handler, `showControl`, `revealLastChange`,
`stopShowing` and `revealAccount`; lines 446 to 520 hold `settingsPageStops`
and `replanAnchor`. They ran against `tst_settings_screen` and
`tst_settings_moved_rows`. Of 184 mutants, 100 failed and 84 passed. A
second run of the 84 found three that raise a script error yet pass.
- Nine were real gaps:
  - An armed Sign out no longer stayed in view through a screen turn once
    a switch beside it had changed. Three mutants: the hold left unset,
    its guard turned round, the plan's Sign out step removed.
  - A switch refused beside an armed Sign out lost to Sign out at the next
    turn, though it was the latest reveal. Two mutants.
  - A refusal's turn back to its switch counted as the reader's own turn,
    so the rows it brought took a finger tap at once.
  - Settings opened again while an earlier visit's notice still stood
    raised a script error, with no switch yet changed there. Two mutants.
    A third ran past the last page group when the plan's place lay below
    every row.
- The other 75 change nothing a reader can reach:
  - 30 in the anchor: 1-pixel changes, loop ends no layout reaches, and
    the section fallback. On all six canvases and in five states, every
    page starts at a named row that stays in the next layout.
  - 21 in the page planner and the plan: tolerance and boundary changes;
    a group's first row skipped, which always fits once its group opens a
    page; a step skipped at page 0, which the next step answers the same.
  - 9 in `stopShowing`: its not-found value and its loop ends.
  - 15 others: x offsets, loop starts past the end, hold flags set or
    cleared where only a standing notice or a speaking Sign out reads
    them, the reveal's own move (the plan after each reveal makes it),
    and two guards for a screen already let go. A test that leaves
    Settings with a reveal queued does not reach those guards.
Two judge files gain tests, additive only. `tst_settings_screen.qml` gains
three:
- `test_anArmedSignOutOutlastsASwitchChangedBesideIt`;
- `test_aSwitchRefusedBesideAnArmedSignOutIsTheOneShown`, through a turn;
- `test_aNoticeFromAnEarlierVisitShowsNoSwitch`, which fails on any script
  error.
`tst_settings_moved_rows.qml` gains
`test_aRefusalThatTurnsBackToItsSwitchHoldsThatPage`. Together they fail
all nine. On Qt 6.4.2, 6.8.3 and 6.12.1 the two files pass 92 of 92 and
20 of 20, with no binding loop or script error.

Round 257 ran the full suite at the round 256 head on Qt 6.4.2: 4568 of
4568 pass in 1143 s, with no binding loop or script error. It then swept
the live board's `TapGuard` (`BoardScreen.qml`), which holds the offer's
Accept and Decline, Next game, the result card and the end presets beside
it for a moment as each appears. The sweep tool leaves property bindings
alone, so 12 mutants were written by hand: each guard's key emptied or its
area shrunk, the result guard no longer re-armed when its dock moves, the
arm delay set to 0, the result actions always armed. Eight more came from
the component's own lines. They ran against `tst_board_prompts`,
`tst_live_chat`, `tst_dialog_moved_rows`, `tst_rematch`,
`tst_app_message_routing` and `tst_live_layout`. Of 20, 16 failed and 4
passed:
- Two raise the key-length test from 0 to 1; every key is longer.
- Two, one by hand and one generated, drop the arm a guard takes when it
  is made with its key already set. The app never reaches it: main.qml
  loads the board by its source alone, and every state arrives after the
  guards exist, as a change their handler sees.
No test changed.

Round 258 re-swept the page view's lines changed since round 128
(`EinkPagedFlickable.qml`): the replan hooks, the clamp on a shrinking
list, the rule above the page bar and the counter sized by the font's
widest digit. Of 39 mutants against `tst_eink_paged_flickable`,
`tst_settings_moved_rows`, `tst_components` and `tst_settings_screen`, 20
failed and 19 passed. Four tests were added to `tst_eink_paged_flickable`
(a judge file; additive only, no line changed or removed):
- The counter is as wide as its count written in the widest digit, no
  wider, in a dialog-width bar and across the Paper Pro Move's 954 px
  canvas inside the side margins. A counter that also measured "10" as a
  digit took 111 px for 6 pages instead of 80.
- The rule above the bar sits midway in the gap between the last row and
  the bar, touching neither (paging, and beside a footer action).
- The footer action has the label size, corners and height of Previous
  and Next.
They fail 7 of the 19: five moves of the rule and the two above. The 12
left behave the same as the original:
- Seven in the widest-digit loop: Inter's "4" is the one widest digit, so
  starting from 0, 1 or 2, comparing with >=, or keeping "0" ends at "4".
  With `return` deleted, the binding still ends on the last assignment.
- One sets the rule margin's floor to 1; the margin is 5.
- Two start the replan origin at 1 or the replanning flag on: the first
  page plan, made as the page loads, resets both.
- Two change the clamp on a shrinking list: >= where contentY equals the
  end moves nowhere, and a kept-rows pager turning to its target there
  meets the same page from the page-stops handler. They also passed
  `tst_game_history_screen`, `tst_home_layout`, `tst_game_review_layout`
  and `tst_home_moved_cards`.
The file passes 69 of 69 on Qt 6.4.2, 6.8.3 and 6.12.1, with no binding
loop or script error.

Round 259 swept the variation chooser's row fitting
(`VariationDialog.qml`, rounds 233 to 237): the measuring cache, the refit
and its triggers, and each row's title. Of 36 mutants against
`tst_variation_dialog`, `tst_variation_rows` and `tst_review_explore`, 13
failed and 23 passed, one of them with a script error. Four tests were
added to `tst_variation_rows` (a judge file; additive only, no line changed
or removed):
- In a 720 px dialog, where a current line needs a shorter form bold than
  regular (none of the six canvases has one with the test's lines),
  choosing it refits it bold, and choosing another line, or none, gives
  back its regular form.
- Lines that change while the chooser is shown are fitted, and so are
  lines given before the ply they start from.
- Choosing lines already chosen measures no text again, while new room
  does.
- The measured texts are kept to 4000.
They fail 11 of the 23: the cache's lookup, store and limit, the refit
of the line that was bold, and the refits on new lines, a new ply and a
new current line. The 12 left behave the same as the original:
- Three refit more rows than needed; the cache gives them the same titles.
- Six touch only the state before the first layout (the starting ply,
  the hidden measuring text, a room of 0 or 1 px) or a text exactly as
  wide as the room.
- One drops the refit on a new font, which never comes: the bundled font
  loads synchronously, before the dialog is made.
- One fits bold a saved row whose node number matches the current line's:
  no data in the suite has one, and the title is only shorter, not cut.
- One drops the refit at creation, which the first layout's width change
  also makes.
The file passes 23 of 23 on Qt 6.4.2, 6.8.3 and 6.12.1, with no binding
loop or script error, and the new tests pass under the aggressive
collector on 6.4.2 and 6.8.3.

Round 260 ran the whole suite at a2fc244 on Qt 6.4.2: 4578 of 4578 passed
in 1156 s, with no binding loop or script error. It then swept the lines
changed since round 201 in three files: the explorer's move column and
results caption (`OpeningExplorerDialog.qml`), the time-control tiles'
outline and caption (`TimeControlGrid.qml`), and the slot where the status
yields room to a detail (`PlayerBar.qml`, round 224). Of 70 mutants, 24
failed and 46 passed, one of them with a script error. Four tests were
added to judge files (additive only, no line changed or removed):
- `tst_seek_screen`: the Custom tile set to UltraBullet is bold where the
  caption fits bold (four columns in portrait, landscape) and regular in
  portrait's five columns, inside the selected outline. Every clock is
  bold, the chosen tile alone has the thick outline, and the others keep
  a thinner one and a regular caption.
- `tst_live_layout`: on the six canvases, after each of five endings, the
  final-position notice gets its room and shows whole. A status too long
  to leave that room on one line wraps to two.
- `tst_live_layout`: a detail keeps its width while it fits after the
  status, shrinks with the room down to two touch targets, then steps
  aside. This holds on one line and in the two-line band, and the status
  shows once all the way down.
- `tst_opening_explorer`: the column header draws each caption once.
They fail 19 of the 46: eight in the tiles (the rest outline, the
clock's weight, the caption's width, its bold rule and the bold copy it
measures with), ten in the slot (the minimum, the room beside it, the
yield rule's conditions, the shrunk width, two touch targets, the hidden
measuring text) and the explorer's hidden caption copy shown. The 27
left behave the same as the original or differ by a few pixels at most:
- Two show measuring texts held as properties, which have no parent and
  are never drawn.
- Two pick a preset for the Custom and day tiles, which don't use one.
- Eleven change a gap or margin by a few pixels; no test measures those.
- Ten move an edge by 1 px or less (`>` for `>=`, a 0.5 px allowance, a
  1 px floor), which no width in the suite lands on.
- One draws the rest outline 2 px wide, the open design question: tiles
  rest at 1 px, buttons at 2.
- One sizes the slot while the decision buttons hide it.
The three files pass all their rows (345, 229 and 73) on Qt 6.4.2, 6.8.3
and 6.12.1, with no binding loop or script error. The new tests pass under
the aggressive collector on 6.4.2.

Round 261 swept the lines changed since round 201 in four more files: the
chat presets (`ChatPresetGrid.qml`), the per-line widths for two-line
titles (`ChessDisplay.partLineWidths`), Review's judged-move row and
opening name with the hidden copies that measure them
(`GameReviewScreen.qml`), and the invitation card's press guard and
actions (`HomeChallengeRow.qml`). Of 87 mutants, 66 failed and 21 passed.
Five tests were added to judge files (additive only, no line changed or
removed):
- `tst_chess_display`: a part wider than the line ends the list of widths
  even where parts follow it, and a part exactly as wide fits.
- `tst_game_review_layout`: the judged-move row and the opening name are
  each drawn once, so their measuring copies stay hidden.
- `tst_home_moved_cards`: a press before Home's queued look on an Accept
  or a Withdraw moved under the finger is void, as on Decline (two tests).
They fail 6 of the 21. The 15 left behave the same as the original:
- Both preset grids set the dark mode, so the grid's default is unused.
- Two give a preset button that is no longer compact one more or one less
  line. A preset stops being compact only while the board closes.
- Two change the presets' spacing and padding, one the card's spacing,
  and one moves the Withdraw button down a pixel.
- Review's judgment copy set from the second position numbers moves
  differently, but the copy decides only where a row's last glyph
  reaches past its advance. Rows with a suggested line end in a move,
  which lays out at its advance; rows without one number nothing.
- One reads the opening of a missing game; the screen always has its
  game when it is made, and no run logs an error.
- Two test a text's length against 1, which no text has.
- Two set the judged row's line count, which a row that never wraps
  ignores.
- Withdraw's floor of two touch targets is never reached ("Withdrawing…"
  is wider), and on a card without a board the actions' floor of 0 px
  becomes 1 px, which the text above them always passes.
The three files pass all their rows (63, 91 and 25) on Qt 6.4.2, 6.8.3
and 6.12.1, with no binding loop or script error. The new tests pass
under the aggressive collector on 6.4.2 and 6.8.3.

Round 262 swept the lines changed since round 201 in the last four files:
the page header's title (`AppPageHeader.qml`), a Home game row's name
(`HomeGameRow.qml`), the live board's status slot, result card and
Actions description (`BoardScreen.qml`), and `main.qml`'s settings
refusals, per-account waits and creation routes. Of 137 mutants, 72
failed and 65 passed; three of the 65 fail a `tst_text_bounds` test the
sweep did not run. Ten tests were added to judge files (additive only,
no line changed or removed):
- `tst_design_system`: a header's title is drawn once, and only a title
  too wide for one line at the heading size steps down to the title
  size, the one size at which it may wrap.
- `tst_text_bounds`: a 20-character name that fits a game row only below
  the label size steps down to fit rather than lose its end.
- `tst_live_layout`: the status notice's minimum width is the narrowest
  at which it shows whole in its lines; the final-position notice is
  drawn once; and the Actions description lays out on every canvas
  without an error (three tests).
- `tst_live_chat`: the end presets' label shows each word it reads
  ("Say", "Paused", "Not sent") within its room.
- `tst_settings_screen`: a refusal in the same words after the page
  turned shows its switch, from a current and from an older backend (two
  tests).
- `tst_app_message_routing`: the same account verified again keeps its
  chat and action waits counting, even right after the clock went back,
  and an answered open challenge or computer game forgets its routes
  (two tests).
They fail 23 of the 65. The 39 left behave the same as the original:
- The header's step compares a laid width with a whole-pixel column; `<`
  differs from `<=` only at exact equality.
- Two move a game row's name floors by a pixel at widths no row reaches.
- In the notice's minimum width, a wrap before the first word and a
  search floor of 1 px cannot happen (every width tried holds the widest
  word), a word past the last measures 0, and three change the result
  by a pixel inside its 2 px spare.
- Five test a notice's or a chat failure's length against 1, which none
  has.
- Three give the status slot a 1 or 2 px minimum while no notice shows,
  which anything in the slot passes, and two read the slot's parent,
  which it always has.
- Four change the notice's line height within its 1.5 px margin, and
  two set the line count of the chat line, which never wraps.
- Four change a result-card button's padding or the chat label's margin
  by a pixel or a spacing step, inside the room each has.
- The description's measuring copy has no parent item, so shown or not
  it draws nothing; measuring again on every line gives the same widths;
  and a 1 px slack moves only a part within a pixel of the edge.
- A refusal count that starts at 1 or steps by 2 changes nothing
  Settings reads (three), and Settings, the one screen with a save
  error, always has the count to bind.
- The resolved-invitation filter over an empty list changes nothing.
- The backend reads every message but its two system ones whatever its
  type number (two).
The six files pass all their rows (12, 549, 243, 94, 74 and 938) on Qt
6.4.2, 6.8.3 and 6.12.1, with no binding loop or script error. The new
tests pass under the aggressive collector on 6.4.2 and 6.8.3.

Round 263 ran the whole suite at 3953902 through `scripts/qml-tests.sh`
on Qt 6.4.2 and 6.12.1: 4641 of 4641 passed on each, with no script
error or binding loop. qmllint, with the settings under "Run locally",
reports nothing in `frontend/ui`, `frontend/tests` or `frontend/stress`.
One note on round 262: the sweep counts a mutant as passing when its
run prints a script error but fails no test. The Actions description
mutant that reads one width past the list logs "Cannot assign
[undefined] to double", which `scripts/qml-tests.sh` already fails: the
gate caught it without the new `tst_live_layout` test, which makes
qmltestrunner fail it as well.

Round 264 finished the backtest at 3953902.
- Whole suite through `scripts/qml-tests.sh` on Qt 6.8.3 and 6.9.3: 4641
  of 4641 on each, as on 6.4.2 and 6.12.1 in round 263.
- A fresh harvest (90 types, 1,589 replies) ran the suite once more in
  one process on 6.12.1: 4641 of 4641.
- Stock monkey: seeds 26401–26402 on 6.12.1 and 26403–26404 on 6.4.2
  passed, 2,954–2,975 steps each.
- Touch monkey (round 220's scratch copy) with that harvest: seeds
  26411–26412 on 6.12.1 and 26413–26414 on 6.4.2 passed, 3,580–3,618
  steps each. It is the first touch run since round 251 changed
  `MovedPressGuard`. No target hid under a tap.
- The guard swallowed every quick re-tap it had to (86 of 86 on each Qt)
  and none of the 174 slow ones.
- The only warnings were the app's logs of the backend errors the monkeys
  inject. No binding loop, no script error.

Round 265 put the real-device pass in `docs/TABLET_CHECKLIST.md`: the
checks under "Highest-value remaining work" as 20 numbered steps, each
with what should happen and the round that explains it, after the build,
smoke test and deploy commands and AppLoad's reload. The README's status
line and documentation table point to it. Both patches in
`docs/proposed-test-changes/` still apply at d57a023 (`git apply --check`).

Round 266 ran the backend's checks at 6f20dd0 (the backend has not changed
since round 246's run).
- `cargo test`: 532 passed. With `transport,test-endpoint`: 658 passed and
  the router harness's 128 scenarios passed in 224 s. Clippy with
  `-D warnings` is clean both ways.
- `cargo audit` against the RustSec database as of 2026-12-24 (1,691
  advisories): nothing found in the 194 crates of `Cargo.lock`.
- The scenario backtest played 50,000 random games from game 250,001 in
  376 s with no failure.
- Protocol fuzz seeds 203 and 204 (20,000 messages each) were answered
  with no failure; Lichess was asked 2,881 and 2,986 times at 30 routes.
- `scripts/arm-smoke.py --build` passed all seven checks on the aarch64
  build under qemu-user.

Round 267 ran `scripts/qml-block-coverage.py` over the 69 files in
`frontend/ui` against the suite's test files: 53 of 3,936 code regions
never ran.
- 30 are property defaults that every user of the component overrides
  (`TimeControlGrid`'s five, `BoardPreview`'s three, and so on). Two more
  are `main.qml`'s empty `unloading()` and `EinkRefreshArea`'s branch for
  AppLoad's platform, which runs only on the tablet.
- Ten new tests run 12 of the others. Each fails when its line is broken
  (14 mutants, all caught):
  - the live board lets go of a piece tapped again, and with premoves off
    a drag on the opponent's turn chooses nothing (`tst_board_interaction`);
  - Explore lets go of a piece tapped again, and a press and release on one
    square is a tap (`tst_live_confirm_explore`);
  - Claim victory sends the claim once Lichess allows it, and nothing while
    its countdown runs (`tst_app_message_routing`);
  - a final-position notice for a game whose board already shows its end
    keeps that board and takes only its rated flag (same file);
  - in drawing mode the board's own taps ring a square and its drags draw
    arrows (`tst_live_layout`), and a ring is painted as a ring
    (`tst_review_judgments`);
  - Review's Explore names stalemate and insufficient material
    (`tst_review_explore`);
  - a games wait replayed at a restart keeps each saved game's time left
    (`tst_home_screen`);
  - on a canvas too short for a stacked picker, Settings breaks it between
    its tiles (`tst_settings_screen`).
- `SettingsScreen.leafRows` loses the branch that joined a `keepWithNext`
  caption to the row after it: no Settings row has set it since bea711e.
- Eight cannot be reached or seen:
  - BoardScreen's restore when a confirmed move cannot be sent: whatever
    stops moves clears the parked move first;
  - `GameChat.handleMessage`'s `false` for other messages: the board
    ignores the answer;
  - `cloudEvaluationLabel`'s loading and not-cached texts: its one caller,
    `cloudNoticeText`, returns nothing in those phases, because the eval
    slot and the cloud button already say so;
  - the page plan's merge of stops less than 0.01 px apart;
  - `DoubleTapGuard`'s release with no press (`tst_double_tap.qml` is left
    as it is);
  - the touch-cancel branches of `EinkPagedFlickable` and `RefreshSwipe`:
    QtTest cannot send a touch cancel.
- The suite passed with these changes on Qt 6.4.2, 6.12.1 and 6.8.3:
  4,652 tests each, no failure, binding loop or script error. qmllint,
  with the settings under "Run locally", reports nothing in `frontend/ui`,
  `frontend/tests` or `frontend/stress`.

Round 268 took the Round 267 coverage further with a scratch copy of
`scripts/qml-block-coverage.py`; the script itself is unchanged.
- The nine `.js` modules in `frontend/ui` hold 233 code regions. One never
  ran: `EinkFlash.js`'s warning when `EinkRefreshArea.qml` fails to load,
  which only a broken install reaches.
- Block marks skip the body of a one-line `if (test) statement`. The copy
  marked 1,048 of the 1,157 such bodies in `frontend/ui`; 101 never ran.
- Ten new tests (23 runs) reach 19 of them. Each fails when its line is
  broken; 18 of 20 mutants were caught, and the other two change nothing
  (`variantLabel`'s Racing Kings line gives what its fallback gives, and
  sign-in's manual entry is never in the "starting" phase):
  - every status in lila's `GameStatus` reads as the backend's
    `termination_label` words it, and variants read as Lichess names them
    (`tst_chess_display`);
  - an abort told only by the final-position notice offers no end presets
    (`tst_live_chat`);
  - a move parked for Confirm takes no other tap on the board, and Explore
    takes no tap while a tried move waits for its answer
    (`tst_live_confirm_explore`), nor does Review's Explore
    (`tst_review_explore`);
  - Home drops a games list, ratings or failure answering a read that a
    newer read replaced, and names a seek told twice only once
    (`tst_home_screen`);
  - New game refuses an increment that is not a number
    (`tst_seek_screen`);
  - sign-in steps only go forward: a notice that the code was scanned
    before any code shows, an approval before that notice, a code sent
    again once scanned and a code for a typed token's sign-in change
    nothing (`tst_login_screen`).
- The other 82 cannot be reached or seen:
  - empty or missing values (no game, an empty list, an absent field) in
    `AppDialog`, `BoardArrows`, `BoardScreen`, `GameChat`,
    `GameReviewScreen`, `HistoryFormat` and `main.qml`;
  - checks a caller makes first: the board's `PlayerStatuses` and
    final-position notices for another game (`main.qml` passes on only the
    shown game's), `SwipeGesture.js`'s blocked swipe (its one caller checks
    `blocksSwipes`), `ClockStepper`'s step past a limit (its buttons are
    disabled there), a board tap while history shows, and three in
    `PlayerBar`;
  - `LoginScreen.statusText()`'s "Preparing a sign-in code…": the code's
    slot calls it only while Lichess asks to wait or after a failure. Like
    `HomeScreen.connectivityLabel()`, which the top bar does not use, it is
    kept because tests call it;
  - the tablet-only branches of `EinkFlash`, `EinkPagedFlickable` and
    `EinkRefreshArea`, `DoubleTapGuard`'s and `RequestCooldown`'s defensive
    returns, and the Swiss first-move timer's restart.
- The suite passed with these changes on Qt 6.4.2, 6.12.1 and 6.8.3:
  4,675 tests each, no failure, binding loop or script error;
  `tst_login_screen` also passed on 6.9.3. qmllint, with the settings
  under "Run locally", reports nothing in `frontend/ui`, `frontend/tests`
  or `frontend/stress`.

Round 269 marked the bodies Round 268's copy still skipped: the line after
an `if (test)` or a lone `else` that opens no brace, and one-line
`else statement` bodies. Of the 148 such bodies in `frontend/ui`, the suite
reached all but nine; the coverage script itself is still unchanged.
- Four new tests reach five of them, and each fails when its line is
  broken (5 of 5 mutants caught):
  - Claim draw, once confirmed, sends the draw claim for the game
    (`tst_app_message_routing`);
  - a piece choice open in Explore closes when Explore steps to another of
    its positions or ends (`tst_live_confirm_explore`);
  - a saved draft takes the positions it saved out of the game's other
    drafts, and a draft left with other positions keeps them
    (`tst_app_message_routing`);
  - a paged view reveals a row above its page by moving up to it
    (`tst_eink_paged_flickable`).
- The other four are left:
  - `main.qml`'s refusal when a rematch accept is not sent: past the wait
    checks before it, only a missing token or an offer without an id
    fails, and signing out clears the offers, which always carry an id;
  - Settings' fallback to an anchor's card when the anchor's row leaves
    the layout: an About fact goes only on sign-out, which leaves
    Settings, and the sign-out reason goes only on a confirmed retry,
    while the sign-out hold normally places the page;
  - two `DoubleTapGuard` lines: a touch cancel, which QtTest cannot send,
    and a third finger held while two carried taps wait on one frame.
    Both belong with `tst_double_tap`, which stays as it is.
- The suite passed with these changes on Qt 6.4.2, 6.12.1 and 6.8.3:
  4,679 tests each, no failure, binding loop or script error. qmllint,
  with the settings under "Run locally", reports nothing.

Round 270 marked both arms of every `?:` in `frontend/ui`: 1,443
ternaries, 2,886 arms. The suite took all but 110 of them.
- Most of the 110 are defensive and stay: a missing parent, item or game;
  bindings a screen sets over wherever it uses the component; titles of
  loaders that load only while their dialog is pending; reasons the
  backend always sends; and `ReviewNavIcon`'s bar and right-pointing
  kinds, which its one user, the top bar's back button, never asks for
  (its header says `Icon.qml` supersedes it).
- One was dead code: `LoginStep`'s `detailIsLiteral` option lost its last
  user in e89f5c2 and is removed. Every step's detail stays plain text.
- Seven new tests reach the real ones, and each fails when its arm is
  broken (8 of 8 mutants caught):
  - after a gap in the history, Moves says "Earlier moves unavailable",
    not "No moves yet" (`tst_app_message_routing`);
  - beside the unsaved-variations chip, the top bar's offline status takes
    its short form, and the long one again once the chip goes
    (`tst_app_message_routing`);
  - saved lines Review cannot read say new lines are kept until the app
    closes or the account signs out (`tst_app_message_routing`);
  - Home's turn order ages only a running real-time clock
    (`tst_home_screen`);
  - a maintenance wait on rematch replies says they are unavailable, not
    limited (`tst_rematch`);
  - with more lines than it holds, the board's move strip in Explore shows
    the line of the step shown, numbered from where Explore began
    (`tst_live_confirm_explore`);
  - after the clock went back, a post that stopped holding New game adds
    nothing to a newer post's hold (`tst_seek_screen`).
- The suite passed with these changes on Qt 6.4.2, 6.12.1 and 6.8.3:
  4,686 tests each, no failure, binding loop or script error. qmllint,
  with the settings under "Run locally", reports nothing.

Round 271 marked the right-hand side of every `&&` and `||` in
`frontend/ui` (2,555 of them) to see which the suite never evaluates,
because the left side always decided or the line never ran. 94 are never
evaluated, and none needs a test:
- 87 are fallbacks such as `msg.message || "..."` or `msg.games || []`
  for fields the backend always sends, `requestedGameId || gameId` where
  the requested id is always set, and lookups that always find a row;
- two are `BoardToolButton`'s own icon colour, which no tool button
  sets, so its icon always takes the label's colour;
- five are cases a desktop test cannot make: a touch cancel or a
  passive grab taken over (`MovedPressGuard`), the tablet's refresh
  plugin (`EinkRefreshArea`), a carried press in `DoubleTapGuard` (which
  belongs with `tst_double_tap`), and History's place kept on a page
  showing only "Load older games", which no visit to Review can start
  from.
The marked copy passed all 61 test files on Qt 6.12.1. No app or test
file changed.

Round 272 ran the monkeys at 2b60e58 (the app as of c4c9638).
- Stock monkey with a fresh harvest (90 types, 1,593 replies): seeds
  27201–27202 on 6.12.1 and 27203–27204 on 6.4.2 passed, 2,938–2,967
  steps each.
- Touch monkey (round 220's scratch copy) with that harvest: seeds
  27211–27212 on 6.12.1 and 27213–27214 on 6.4.2 passed, 3,517–3,625
  steps each. No target hid under a tap.
- The guard swallowed every quick re-tap it had to (101 of 101 on 6.12.1,
  97 of 97 on 6.4.2) and none of the 201 slow ones.
- The only warnings were the app's logs of the backend errors the monkeys
  inject. No binding loop, no script error.

Round 273 backtested 3d6bddf (the app as of c4c9638).
- Whole suite through `scripts/qml-tests.sh` on Qt 6.9.3: 4686 of 4686,
  as on 6.4.2, 6.12.1 and 6.8.3 in round 270. No binding loop, no script
  error.
- UI audit on all six canvases, the five others in scratch copies of
  `tst_audit.qml` with only its size changed: 0 findings at 954×1696 (51
  states), 1404×1872 (48), 1620×2160 (44), 1696×954 (64), 1872×1404 (43)
  and 2160×1620 (47), each self-test seeing all 13 checks fire. No state
  was skipped and there was no warning. A copy must leave the self-test's
  own `canvasW`/`canvasH` at 954×1696: its planted off-canvas box sits
  inside a wider canvas, so changing them fails the self-test.
- `cargo audit` with the RustSec database fetched again: no advisory
  since round 266's run (1,691), and nothing found in `Cargo.lock`.
- Both patches in `docs/proposed-test-changes/` still apply.

Round 274 ran the app in the AppLoad emulator: the packaged rcc built at
5b49b36 (the app as of c4c9638), the real backend (built after its last
change, 87b378c) and the stand-in Lichess, in a 405×540 window.
- Home showed the game and ratings. The board opened from its row; e4 and
  d4 went to the stand-in, its answers came back, and Game actions read as
  before.
- Resign asked again, sent one `resign`, and the result card read "You
  lost · White resigned" with the end presets above it.
- Review game opened the export: "Loss vs Opp (1580)", the moves with
  their clocks, and stepping to 2. d4 marked it on the sheet and board.
  Back led to History with the game, and Home said "No games in
  progress".
- Settings showed both pages, and a switch saved both ways in
  `settings.json`. Sign out asked again, revoked the token once
  (`DELETE /api/token`), removed the sign-in file and opened "Scan to
  sign in" with all three steps and their details.
- The app log had no warning or QML error.

Round 275 played New game's three routes, chat, offers and a checkmate in
the AppLoad emulator (head rcc, real backend, stand-in, 405×540), and
fixed the one defect it found.
- Quick pairing 10+0 waited for an opponent, then opened the board. Before
  a move Game actions offered Abort and the chat presets; Hello was sent
  and marked sent. Abort asked again and showed "Aborted" with New
  opponent.
- Play the computer, level 3, as Black: the takeback went back over e5,
  Game actions then offered Abort, not Resign, and the card left out New
  opponent.
- Challenge a friend as Black (the side was remembered) waited for a
  reply and opened once accepted. A draw offer showed "Draw pending" until
  the opponent's move declined it; Offer draw then stayed hidden, as
  lila's 20-ply rule has it. Resign read "You lost · Black resigned".
- History listed the three games; Home said "No games in progress".
- Defect: a line the opponent sent with a takeback proposal ("Good luck")
  was never seen. It sat behind Accept and Decline, which take the chat
  line's place, and accepting cleared it: the board went back to the
  opponent's turn, which BoardScreen read as your move landing. It now
  keeps the line when the new position has fewer plies than the shown
  one, so the line shows after the accept and goes when your next move
  lands, as README says. Built into the rcc, the emulator showed "Opp:
  Good luck" after the accept and after the opponent's replayed e5, and
  cleared it on Bc4; Qh5 and Qxf7# then read "You won · Checkmate" with
  the end presets.
- Tests, additive, in tst_live_chat.qml:
  test_lineOutlastsAnAcceptedTakeback (one ply back on your turn, two on
  theirs) and test_lineOutlastsATakebackToTheStart (as Black, back to the
  first position). Both fail at head; the second also fails with `> 0`
  in place of `>= 0` in the new check.
- Full suite with the fix and the first test: 4687/4687 on Qt 6.4.2 and
  6.12.1, no binding loop or script error; tst_live_chat with both tests
  77/77 on both. The app log had no warning in any of the three runs.

Round 276 looked for other boards that clear the opponent's chat line
unseen, after round 275's takeback.
- The line sits in the top status band, and two things leave it out of
  view: an offer's Accept and Decline take its place, and a status too
  long beside it (a two-line notice, about 60 characters at 954 px, such
  as a move failure) leaves it no room. A line sent with a draw or
  takeback offer, or arriving under such a notice, was cleared by your
  next move without ever showing: the move ends the offer or the notice
  and the line together.
- BoardScreen now clears the line on your move only when it was in view
  (`chatLineInView`: text, visible, a width); the offer and notice still
  read the board before the move when this is checked. A hidden line
  shows from that board on and goes at your next move. A line that
  showed before an offer covered it also stays one move longer.
- Other things a board changes (premove, move prompts, notices, Explore's
  "You played", start presets) were read for the same mistake; none
  reads a takeback or a covered state as your move.
- Tests, additive, in tst_live_chat.qml:
  test_lineOutlastsAnOfferItCameWith (draw and takeback rows) and
  test_lineOutlastsANoticeThatHidIt; all three fail at head, and the
  notice test also fails without the width check.
- Emulator, rcc from this tree: the opponent offered a draw with "Shall
  we?". The band showed only "Draw offered" with Accept and Decline; Nf3,
  played without answering, showed "Opp: Shall we?", which stayed
  through Nc6 and went on Bc4. The app log had no warning.
- Full suite: 4691/4691 on Qt 6.4.2 and 6.12.1, no binding loop or
  script error.

Round 277 removed two unused paths. Round 243 counted names, and these
are values no caller passes; round 270's ternary count found the first.
- `ReviewNavIcon` drew first, previous, next and last chevrons; its one
  user, the top bar's Back, only ever asks for previous, and Review's
  strip uses `Icon.qml`. The `kind` property, the bar and the flip for
  right-pointing kinds are gone; it draws Back's chevron alone, at the
  same size, which TopBar's `labelledBackWidth` still repeats.
- `BoardToolButton` took an `icon.color`, but no board button sets one
  (`AppButton`'s, which a test sets, stays). Its icon now takes the
  label's ink, as it always did in use.
- No test, stress file or script names either path. The UI audit's 51
  captures (every screen, paper and dark) are byte for byte the same
  before and after. qmllint, with the settings under "Run locally",
  reports nothing in `frontend/ui`.
- Still kept because tests call them: `HomeScreen.connectivityLabel()`
  and `LoginScreen.statusText()`'s "Preparing a sign-in code…" (round
  270). Removing them means changing those tests, which stay as they are.
- Full suite: 4691/4691 on Qt 6.4.2 and 6.12.1, no binding loop or
  script error.

Round 278 took an independent review of rounds 275-277. It found nothing
in 5588580: no caller passed the removed options, and `T.Button`'s
`icon.color` is transparent unless set, so the old colour always fell
through to the label's. In the chat line it found three things.
- Round 276's notice case held only for moves made elsewhere. Sending a
  move from the tablet takes the notice away at once (`submitMove`), so
  the line got room, read as in view when the move's board landed, and
  went after showing for one round trip. The board now records, as you
  send a move, the line and whether it was in view (`chatLineAtMove`),
  and that move's board judges by the record. A move made elsewhere is
  still judged by the band as it stands.
- The record also mends a reconnection: such a board sets the stream
  state before the offer flags, so a line shown beside "Reconnecting…",
  where the offer's buttons had stepped aside, read as covered and stayed
  a move longer. And a line that arrives while your move travels is no
  longer taken by that move's board; it stays until your next move.
- Kept as it is: a line sent with an offer and never shown, when you end
  the game without answering it, is on the result card ("Rival: draw?"
  after a mate). Before round 276 it went unseen; the card is the first
  place it can be read.
- Tests, additive, in tst_live_chat.qml: helpers `sendNf3` and `landNf3`
  (a move made on this board, and Lichess's board for it), and
  test_lineGoesWithTheMoveYouSendHere,
  test_lineOutlastsANoticeThatHidItWhenYouMoveHere,
  test_lineThatCameWhileYourMoveTravelledOutlastsIt and
  test_lineSeenWhileReconnectingGoesWithYourMove. The last three fail at
  head; the file passes 84/84 with the fix. Dropping the record, or its
  line comparison, fails them. Dropping either the record's reset at a
  new position or its check that it was taken at the shown position
  passes: each covers the other.
- Emulator, rcc from this tree: at 405 px the rejection notice leaves the
  line room, so the hidden case shows only on the suite's 954 px canvas.
  e4 retried after "Move rejected" cleared the "Opp: Good luck" it was
  played beside, and the app log had no warning.
- Full suite: 4695/4695 on Qt 6.4.2 and 6.12.1, no binding loop or
  script error. qmllint, with the settings under "Run locally", reports
  nothing in `frontend/ui`.

Round 279 ran the monkeys at 28a0eac, the first run since rounds 275-278
changed when the board drops the opponent's chat line.
- Stock monkey with a fresh harvest (90 types, 1,603 replies, 27 of the
  opponent's chat lines among them): seeds 27801-27802 on 6.12.1 and
  27803-27804 on 6.4.2 passed, 2,950-2,974 steps each.
- Touch monkey (round 220's scratch copy) with that harvest: seeds
  27811-27812 on 6.12.1 and 27813-27814 on 6.4.2 passed, 3,520-3,655
  steps and 1,403-1,549 finger taps each.
- The guard swallowed every quick re-tap it had to (103 of 103 on 6.12.1,
  98 of 98 on 6.4.2) and none of the 191 slow ones.
- The only warnings were the app's logs of the backend errors the monkeys
  inject. No binding loop, no script error.

Round 280 followed round 278's chat-line record to premoves, the one way a
move of yours is sent from inside a board handler. The opponent's board
sets its offers, its reconnection state and its notices, then plays the
premove, all before a frame: the record read the band as that board left
it, which you never saw. A line in view as you waited, then covered by a
draw offer arriving with the opponent's move, outlived your premove. A
line an offer had hidden, shown by that board (a reconnecting one sets
the offer aside), went with your premove's board after showing only
while the premove travelled. The board now notes, before it changes
anything, whether the line was in view, and hands that to the premove;
so do the waits that let a held premove go as they end (a takeback's
landing wait, a lost move's wait, a takeback request's answer), each
noting it before its own changes. A premove whose piece you choose in
the picker is judged by the band as it stands, as a move is.
- Tests, additive, in tst_live_chat.qml: helpers `openWithNf3Premoved`
  and `replyE5`, and test_aPremoveTakesALineSeenBeforeTheirMoveBroughtAnOffer
  and test_aPremoveLeavesALineTheirMoveUncovered, both failing at head;
  86/86 with the fix. Handing the premove nothing from the board fails
  both. The waits' readings have no test: what each changes before its
  premove is the status line and the notice, which hide the chat line
  only when they leave it no room, and no test builds that state there.
- Full suite: 4697/4697 on Qt 6.4.2 and 6.12.1, no binding loop or
  script error; qmllint reports nothing in `frontend/ui`.

Round 281 played round 280's premove cases in the AppLoad emulator: the
packaged app at 2b7c327 against the stand-in, the player as Black
(PLAYER_COLOR=black, REPLY_AFTER=30), so a premove waits on Opp's first
move.
- "0:Good luck" showed beside "Premove queued · e7-e5"; Opp's e4 came
  with a draw offer (OPPONENT_OFFERS=1:draw), the premove went, and the
  band was left with neither the line nor the offer. The package built
  from feee40e, before round 280, kept "Opp: Good luck" there once the
  premove declined the offer.
- "1:Have fun", arriving with Opp's e4, stayed through the premove e5 it
  came with, and went with the next move, Nc6.
- Both runs logged no warning. A line uncovered by a reconnecting board
  has no emulator run: Opp's move would have to reach a board read while
  the stream is down, which the stand-in's one timed cut
  (DROP_STREAM_AFTER) does not arrange; the suite's test covers it.

Round 282 swept the chat-line code of rounds 275-280 in BoardScreen.qml
with 23 hand-made mutants against tst_live_chat.qml (Qt 6.4.2). Twelve
failed tests at once. Of the eleven that passed:
- Dropping `!tookBack` passed: every takeback test answered an offer,
  whose Accept and Decline hid the line as the board landed, so the band
  alone kept it. A takeback whose proposal the board never showed
  (answered on another device, or lost in a reconnect) found the line in
  view and would have taken it. New test, additive, in tst_live_chat.qml:
  test_lineOutlastsATakebackNoOfferShowedFor, which passes at head and
  fails with `!tookBack` dropped.
- The record's two guards stand for each other: its position check and
  its reset on a new position each passed alone, and dropping both fails
  three tests.
- Equivalent for what the app is sent: chatLineInView's text and
  visibility checks (the slot is 0 wide whenever the text is empty or
  an offer's buttons show, except under the final-position notice,
  which only a finished game has), the takeback check's `>= 0` and its
  `<` made `<=` (only a FEN without a move number has no ply, and a
  same-ply position change falls on your turn), and a premove whose
  sending fails (only once their move ended the game).
- The three waits' readings pass, as round 280 said.
- tst_live_chat.qml: 87/87 on Qt 6.4.2 and 6.12.1 through qml-tests.sh,
  no binding loop or script error.

Round 283 brought the README and the tablet checklist up to rounds
275-282. The README said the opponent's line shows "until your next
move"; it now says until your next move after it showed, and that a
line behind an offer's Accept and Decline, or one that came while your
move was on its way, waits for the move after. The checklist's chat
section adds step 23: a premove that goes as the opponent's move brings
a draw offer leaves neither the offer nor the line on the panel, the
e-ink half of round 281's emulator run.

Round 284 ran the full suite at 9445335 (round 282's test included) on
Qt 6.8.3 and 6.9.3, the first runs there since rounds 275-282 changed
the chat line: 4698/4698 on each, no binding loop or script error.

Round 285 found that Moves and Game actions, which cover the whole board
screen and its status band, did not count as hiding the opponent's chat
line. A premove still goes while either is open, so a line that came
behind them went with the premove unseen; the band's layout still read
it as visible and wide. 211a359 counted the band out of view while
either was open. That kept too much: a line seen before you opened
Moves then outlasted a premove behind it, though it had shown. The
board now notes the line, and whether it was in view, as either opens
(chatLineAtCover). Behind them chatLineInView() reads that note while
the line is unchanged, and goes back to the band when both close.
tst_live_chat gains three data-driven tests, two rows each (Moves, Game
actions), additive only (judge file, so reported). A line that came
behind an overlay outlasts the premove and goes with your next move
after the band shows it. A line seen before the overlay opened goes
with the premove. A line that replaced a seen one behind the overlay
stays. Each mutant of the note (dropped reading, no line check, either
hook gone, never reset, one overlay only) fails at least one row. One
mutant survives: noting again while already covered reads the note
itself, so it is equivalent. File: 93/93 on Qt 6.4.2 and 6.12.1;
qmllint clean. The other covers were checked and need nothing. The lost
connection's details close when a board message clears the failure,
before the chat decision runs. The promotion picker and move
confirmation dock below the opponent's card on all six canvases: the
card ends at y 272 and the docks start at 284 or lower, so a line in
view behind them is really on screen. README and tablet checklist step
24 now cover the case. Monkeys ran at c97b9fc, the round before these
changes. Stock monkey with a fresh harvest (90 types, 1606 messages):
seeds 28401-28402 on Qt 6.12.1 (2959, 2939 steps) and 28403-28404 on
6.4.2 (2961, 2955), all passing, no warnings. Touch monkey: seeds
28411-28414 (3589, 3601, 3585, 3627 steps) all passing, no warnings.
Quick re-taps swallowed 70/70, 59/59, 53/53 and 46/46 of those that had
to be.

Round 286 ran the full suite at 7fab8fa: 4704/4704 on Qt 6.12.1 and
6.4.2 (round 285's six rows included), no binding loop or script error.
In the AppLoad emulator, with the package built at 7fab8fa, the stand-in
played White and its line came on the move it named. With "0:Good luck"
showing, a premove e7-e5 was queued and Moves opened. Opp's b3 set the
premove off behind Moves, and once Moves closed the band showed neither
the line nor a trace of it: the line was seen before Moves opened, so it
went with that move. With "1:Have fun", which the stand-in sends just
after b3's board, the line came behind Moves after the premove had gone.
Once Moves closed it was on the band, stayed through Opp's Nc3, and went
when d7-d6 landed. Neither run logged a warning. The stand-in cannot send
a line mid-turn, before the opponent's move, so the case of a line that
came behind Moves and then saw a premove go stays with the suite.

Round 287 ran the full suite at 7fab8fa on Qt 6.8.3 and 6.9.3: 4704/4704
on each (round 285's six rows included), no binding loop or script
error. The cover record now passes on all four Qt versions the suite
runs under.

Round 288 put the case round 286 left to the suite in the emulator. The
stand-in's new `OPPONENT_SAYS_DURING` (SECONDS:text) has Opp type a line
that long after the board stream opens, between moves; one stand-in test
was added for it (scripts/tests, additive). With `PLAYER_COLOR=black
REPLY_AFTER=45 "OPPONENT_SAYS_DURING=15:Good luck"`, a premove e7-e5 was
queued and Moves opened; "Good luck" came behind Moves, then Opp's b3 set
the premove off. On the package built at c97b9fc, before round 285, the
band showed no line once Moves closed: the defect, in the packaged app.
On the package built at 7fab8fa, "Opp: Good luck" was on the band once
Moves closed, stayed through Opp's Nc3, and went when d7-d6 landed.
Neither run logged a warning. The stock monkey at 7fab8fa (seeds
28501-28504: 2956, 2946, 2956 and 2962 steps, 6.12.1 then 6.4.2, a fresh
harvest of 90 types and 1607 messages) and the touch monkey (seeds
28511-28514: 3598, 3614, 3629 and 3591 steps) all passed with no
warning; quick re-taps were swallowed 45/45, 42/42, 50/50 and 39/39.
The same run with Game actions open in place of Moves, at 7fab8fa, kept
"Opp: Good luck" on the band once the menu closed. While it was open,
both sides' first moves turned its Abort into Offer draw and Offer
takeback, moving Close from y 254 to 311 on the 405x540 window; Close
was tapped where it then stood. No warning was logged.

Round 289 took stock of app code that only tests reach, and put what it
found into `docs/proposed-test-changes/test-only-app-code.patch` rather
than the tree, since taking it out means changing test files. Home kept a
connection state of its own (`online`, `wifiConnected`,
`connectivityKnown`, `connectionMessage`, a `ConnectivityState` branch in
`handleMessage` and `connectivityLabel()`), but `main.qml` passes Home no
`ConnectivityState` (it keeps the message for its own top bar, and before
sign-in only), so nothing in the app sets or reads it. In
`LoginScreen.statusText()`, the code's slot asks only while Lichess asks
to wait or after a failure: with its "starting" arm changed to a marker,
`tst_login_screen` (49) and `tst_app_message_routing` (945) still passed,
so neither the app nor a test reaches that arm, and the "verifying" and
"Scan to sign in" arms are reached only by tests. The patch takes all of
that out (44 lines, 4 added), drops the test lines that set or read
Home's connection state, and has the one test that read `statusText()`
mid sign-in check the slot's heading, "Signing you in…", which is what
the screen shows. Applied to d3e7b95 in a scratch copy, the full suite
passed 4704 of 4704 on Qt 6.12.1 (1290 s) and on Qt 6.4.2 (1451 s) with
no warnings, and qmllint reported nothing. It is not applied here.

Round 290 swept `frontend/ui` again for functions, properties and
signals the app names only where it defines them (round 243's sweep came
45 rounds earlier). One more holds logic only tests run: History's
`filterSummary()`, the old full summary ("All games · All speeds · Both
sides"); the screen shows `activeFilterSummary()`, which names only the
filters that narrow the list. It joins the owner-ready patch, whose
History checks now read `activeFilterSummary()`: with all three filters
set the two read the same, and the shown form still tells every filter
setting apart. Applied to 61ce730, the patch removes 63 lines and adds 14;
`tst_game_history_screen` (122) and `tst_app_message_routing` (945)
passed on Qt 6.4.2 and 6.12.1, then the full suite passed 4704 of 4704
on Qt 6.12.1 (1296 s) and 6.4.2 (1351 s), and qmllint reported nothing.
The other names only tests read hold no behaviour of their own: they show
state the app keeps, for the tests to read (the board's
`resultActionsArmed`, Settings' `logOutArmed`, six of `main.qml`'s
`*RetryAt` aliases, the pager's `pageBoundaries`, `scrollProgress` and
`continuousScrollingEnabled`, `AppDialog.flashesOnToggle`,
`BoardScreen.hasGameDescription`, `SeekMemory.hasQueuedGame`), or are
steps on the theme's scale that `tst_theme_tokens` checks (`spacingLarge`,
`boardPageSideMargin`, `textFieldWidthNarrow`, `iconSizeSmall`). Theme's
`boardLightSquare` and `boardDarkSquare` looked unused but colour the
design capture's board (`frontend/screenshots/tst_capture_design.qml`).
All of these stay.

Round 291 put the owner-ready `test-only-app-code.patch` through the
stress tools and the UI audit, applied to c9fb52f in a scratch copy. The
stock monkey, harvesting the patched suite afresh (90 message types, 1607
messages, as without it), passed seeds 29501-29502 on Qt 6.12.1 (2969 and
2928 steps) and 29503-29504 on Qt 6.4.2 (2948 and 2957). The touch monkey
passed seeds 29511-29512 on 6.12.1 (3557 and 3643 steps) and 29513-29514
on 6.4.2 (3566 and 3674), with quick re-taps swallowed 54 of 54, 43 of
43, 59 of 59 and 57 of 57. Neither printed a warning. `scripts/ui-audit.sh`
reported 0 findings over 51 states with and without the patch, and its 51
captures were byte for byte the same, so nothing the patch removes shows
on any audited screen. The three patches in `docs/proposed-test-changes/`
touch no file in common; applied one after another to c9fb52f, all three
went in cleanly, and its README now says they can go in in any order.

Round 292 timed screen compiles again, at 2551a2f against a9d4f1c (round
248's newer tree), with round 248's method: a scratch test per screen,
`Qt.createComponent` with Qt's disk cache off, one per process, median of
5, the two trees taking turns. Only seven UI files differ between them
(BoardScreen +64 lines net, SettingsScreen -8, five small components);
the other six screens are the same files. On Qt 6.4.2 (6.12.1 in
brackets), a9d4f1c to 2551a2f: BoardScreen 395 to 405 ms (265 to 258),
GameReviewScreen 212 to 203 (140 to 146), HomeScreen 98 to 90 (73 to 73),
SettingsScreen 85 to 85 (63 to 69), SeekScreen 115 to 117 (82 to 84),
GameHistoryScreen 84 to 78 (60 to 58), LoginScreen 68 to 68 (54 to 52),
`main.qml` 115 to 106 (85 to 89). The unchanged screens moved by up to
9 ms either way, which is this host's noise, and the changed ones moved
no more, so nothing compiles measurably slower. This host's core (2.1
GHz) gives about 1.5 times round 248's figures for the same files, so
compare times only within one run.

Round 293 checked the chat line's cover record (round 285) for a game
that ends while Moves or Game actions is open. The finish closes both
(`showGameActions`, then `showMoves`), and each close takes the record
again, so the second leaves it null: the result card starts with no
record. Nothing reads it after the end anyway: no premove goes, a game
action's reply is dropped once the game is over, and the takeback and
lost-move waits stop. A scratch copy of `tst_live_chat` (not committed)
ended the game behind each overlay with a premove queued, the line arriving
before the overlay opened or behind it: in all four cases, on Qt 6.4.2 and
6.12.1, both overlays closed, the record and the premove were gone and the
result card showed "Rival: Good luck". With the finish's `showMoves =
false` taken out, `tst_board_prompts` failed ("the page closes as the game
ends"), so the suite already holds the close the record relies on, and no
test was added.

Round 294 checked two more things rounds 285 and 293 rest on. The cover
record assumes Moves and Game actions hide the status band. Both loaders
fill the whole board screen in every layout, landscape included, so the
assumption holds there too. Second, the stand-in's `OPPONENT_SAYS_DURING`
when `GAMES` plays more than one game: `fresh()` reads it again for each
game, and each game times its lines from its own board stream's first
opening. A scratch stand-in test (not committed) used `GAMES=2` with lines
at 0.2 s and 2 s, and the first game ended before its 2 s line. Reopening
the first board did not time the lines again. The second game said both
lines on its own schedule, and the first game's late line went to neither
room. Nothing changed.

Round 295 ran the takeback races at head (a8f5359). They had last run at
round 146, and the board has changed many times since (rounds 147 to 285,
the takeback audit of round 276 among them). Every batch passed with no
warnings. Seeds 1 to 60 at the default settings passed on Qt 6.12.1 and
6.4.2, about 11 minutes each, with 450 moves sent and 208 takeback offers
and identical per-seed counts on both. Seeds 61 to 120 with `OFFER=0.55
BOOST=4` also passed on both, 703 s and 702 s. Two seeds' counts differed
between the two versions. The race tool is unchanged since round 146, so
seeds 1 to 60 were run again on that round's tree (31ae007) under 6.12.1.
59 seeds gave the same counts as head. Seed 54 gave fewer offers there,
but run alone three times on each tree it gave the same counts on both
(7 moves, no offer). The difference is timing under a long batch, not the
app.

Round 296 ran the soaks at head (97bc18f). The screen soak passed on Qt
6.12.1 in 280 s (readings 123, 136, then 137 MB to the end) and on 6.4.2
in 320 s (123 to 131 MB), with no warnings. The chooser soak's 800 rounds
passed on both. From its round-50 reading the kept chooser grew 7 MB on
6.12.1 (87 s) and 9 MB on 6.4.2 (224 s); a chooser made each round grew
4 MB and none. On 6.4.2 alone a kept chooser gets slower every round: a
3,200-round run took 3 s for its first 50 rounds and 47 s for the 50 up
to round 950, while its memory rose only from 70 to 81 MB. Scratch tests
traced it to the default mode of `EinkPagedFlickable`, which every dialog
uses. Its `pageBlocks` binding reads each row's `visible`, `height` and
`y`, so it runs again as each row is added, removed or laid out: about
158 times for a change of 30 to 49 rows, on every Qt version. On 6.4.2
each run gets slower over the pager's life. Switching off the dialog's
moved-row check, its every-frame look or its page stops changes nothing,
and taking the block scan out of a bare pager keeps it level. A pager
made anew, the row mode (Home, History, Settings, Review), lists that fit
one page, and Qt 6.8.3, 6.9.3 and 6.12.1 all stay level. The tablet's Qt
is 6.7 or later, so only the emulator image (6.4) shows it. On 6.12.1 the
scans add 10 to 25 ms to a change of 30 to 49 rows; with 8 to 15 rows a
change takes 13 ms with or without them. The dialogs in this mode show
short lists (the explorer at most 12 moves), so the pager is unchanged:
scanning once a frame instead would let its page plan lag the layout.

Round 297 ran the backend battery at head, unchanged since round 245
(Rust 1.97). With `transport,test-endpoint` 658 library tests pass (6
ignored) and the router harness's 128 scenarios pass in 227 s; plain
`cargo test` passes 532 (5 ignored); clippy with `-D warnings` is clean
both ways, and the device build's `transport,production` checks. With
seeds no round had used, the scenario backtest played 50,000 random games
from game 300,001 in 499 s, and protocol fuzz seeds 205 and 206 (20,000
messages each) were answered with no failure; Lichess was asked 2,895 and
2,939 times at 30 and 32 routes. The full suite had last run on Qt 6.7.3,
the oldest Qt the tablet can have, at 3,478 tests. At head it passes
4,704 of 4,704 there in 1,245 s, with no binding loop or script error.
`scripts/newer-qt-tests.sh` could not fetch 6.7.3 itself: on Python 3.13
pip refuses a wheel whose Requires-Python stops below it. It now asks for
a 3.12, 3.11 or 3.10 wheel in turn, and from fresh work folders it
fetched and ran 6.5.3, 6.7.3 and 6.9.3. The three patches in
`docs/proposed-test-changes/` still apply to head.

Round 298 ran the stress tools at head on Qt 6.7.3, the tablet's oldest
possible Qt, which round 296 had not measured. The kept chooser that slows
on 6.4.2 stays level there: over 1,600 rounds every 50 took 2.5 to 2.7 s,
the first as the last, and memory went from 65 MB at round 50 to 73 MB,
flat after round 850; the fresh chooser held at 65 to 66 MB. So that
slowdown is 6.4's alone and the tablet does not meet it. The screen soak
held at 118 to 125 MB over 800 cycles, the stock monkey passed seeds
32101 to 32104 (about 2,950 steps each) and the takeback race passed
seeds 7001 to 7120: 867 moves sent, 412 takeback offers, 111 moves seen
before the answer, 48 held back, one accept crossed with a withdrawal; no
run warned. Qt 6.12.1's qmllint, with its default checks rather than the
handoff's narrowed list, gives 1,563 warnings in `frontend/ui`: 812
unqualified reads and 497 block-scoped `var`s, both style, and 252
missing members and 2 incompatible types, read one by one. None is a
defect: each reads through a type the linter cannot see, a `Loader`'s
item, an `Item` or `Timer` property holding a richer object, a button's
`contentItem` held as `Text`, or `parent` inside a Repeater's delegate,
which at run time is the item that holds the Repeater. The suite runs all
of those paths without a warning.

Round 299 ran the UI audit at head on Qt 6.7.3, where text may lay out
otherwise than on Ubuntu's 6.4.2. At the Paper Pro Move's 954×1696 it
finds 0 in 51 states, as 6.4.2 does at head; in scratch copies of
`tst_audit.qml` with only the size changed, as in round 247, it finds 0
at 1404×1872 (48 states), 1620×2160 (44), 1696×954 (64), 1872×1404 (43)
and 2160×1620 (47). The state counts are round 247's, so paged content
splits the same way on 6.7.3, and no run warned. The stock monkey then
passed eight longer seeds on 6.7.3, 32105 to 32112 at 12,000 steps
(94,718 steps taken, about 290 s each), with no warning.

Round 300 ran the packaged app in AppLoad's emulator on a host built
against Qt 6.7.3, the oldest Qt the tablet can have; rounds 274 and 275
used the image's 6.4. aqtinstall fetched the 6.7.3 SDK (qtbase,
qtdeclarative, qtsvg, icu) from download.qt.io, the host was built with
its qmake and links only its libraries, and the xcb plugin's
libxcb-cursor came from Ubuntu's package unpacked in scratch. The
emulator's `resources.rcc` matches a rebuild at head byte for byte but
for rcc's file times. Round 274's flow passed: the Home row opened the
board, e4 and d4 reached the stand-in, Resign asked again and sent one
resign, "You lost · White resigned"; Review game read the export and
stepped to 2. d4; History, then Home with "No games in progress";
Settings drew Dark mode and saved it true, then false; Sign out asked
again, sent one `DELETE /api/token`, removed the sign-in file and showed
"Scan to sign in", whose code then expired with its card saying so. A
computer game against Stockfish level 3 offered Take back move and
Resign, no draw or chat; one takeback took the board to the start, where
Abort asked again and sent one abort, "Aborted". The stand-in's
one-game refusal showed whole above New game's button. New game in
computer mode differs from round 274's 6.4 capture in 86 of 218,700
pixels. Its strength row draws two of the five dividers it should; a
full-size scratch render of the control draws all five, and the 6.4
capture lacks the same three, so the emulator's quarter-size view drops
them.

The 6.7.3 log, unlike every 6.4 one, had two warnings at start:
"distance-field glyph is not available with index 1531" and "1519".
They come from AppLoad's own window title, "<AppLoad Window>", not drawn
here, in the default font, which on this host is Debian's full Inter
(2,926 glyphs): 1531 is its `less.case`, which Inter's `calt` puts
before a capital, and 1519 its `greater`. The bundled faces are a
1,040-glyph subset of the same build, with the same names. Text shaped
with one face was drawn from the other's glyph cache. Hiding the system
Inter with a fontconfig `rejectfont` rule, or renaming the bundled
family in a scratch package, removed both warnings, and a plain restart
brought them back. Standalone 6.7.3 probes never warned, with the fonts
loaded from a file or from a registered rcc and the default-font text
drawn before or after them, so it takes AppLoad's own setup. The app's
own text drew right on every screen. A renamed family would rule it out
on firmware that has an Inter, but `tst_theme_tokens.qml` pins the name
"Inter" and the subset recipe rebuilds the files byte for byte, so it is
a tablet check instead (step 20 of `TABLET_CHECKLIST.md`).

Round 301 ran the 6.7.3 emulator against a stand-in that talks and
offers a draw (OPPONENT_SAYS "0:Hi there;2:Good luck", OPPONENT_OFFERS
4:draw, ANALYSIS). "Opp: Hi there" was on the board's band as it
opened and gave way to "Opp: Good luck" with Opp's reply to e4. Game
actions' "You too!" sent one chat line and showed as sent. Opp's fourth
ply came with "Draw offered", Accept and Decline on the band, and the
Actions button read "Draw offer"; Accept sent one `draw/true`, the card
read "Draw by agreement", and "Good game" sent one line. Review game
showed the clocks and the analysis summary; at 2... Nc6 the cloud eval
read "Cloud +0.2 · best 3. d5" with its arrow, Explore played 3. d5,
the opening explorer asked Masters and then Lichess for the moves after
e4 b6 d4 Nc6 d5 (ten moves, then twelve, the dialog grown to fit them),
and Try played Nd4. Lines held "3. d5 Nd4", still there once Review was
reopened from History. From History the subtitle has no "Draw by
agreement": lila exports every agreed, repeated or fifty-move draw as
status "draw", so only the live board's last frame, which keeps the
accepted offer's flag, can name it, and the archive leaves the reason
out rather than guess. The log had only round 300's two glyph warnings.

Round 302 ran the UI audit and the full suite at ad38037 on Qt 6.7.3 with
the renderer the emulator uses: OpenGL (Mesa llvmpipe) on Xvfb through
xcb, a threaded render loop and distance-field text, where every earlier
audit and suite used the software renderer. The audit found nothing in
its 51 states, as did a software rerun of the same copy. Every text and
target measure matched between the two; only ink differed, by at most
0.4% of a state's pixels, from antialiasing and the board's colours. The
suite passed 4,703 of 4,704 in 1,239 s, with no binding loop or script
error. The one failure, `test_aGameMovedAwayMidPressOpensNothing`, came
back in about half of whole-file runs there. A frame log showed why. The
wait that timed out was `settle()` in `init()`, which QtTest reports under
the next test's name, and no item asked for a frame in that test at all.
The test before ends with `home.ongoingGames = []`, drawn in the
`wait(0)` QML TestCase runs between tests, and `init()`'s resets change
nothing on screen. On the basic render loop, with OpenGL as with the
software renderer, a second frame followed that change in every run
traced and `init()`'s wait got it. On the threaded loop none did: the
wait passed only when the render thread swapped the first frame after the
wait began, and timed out after 5 s when the swap came while `init()` ran.
(An idle wait for a frame gets none on any of the three.) Asking the
window for a frame first (`home.Window.window.update()`) passed 10 of 10
whole-file runs on the threaded loop, and with it the full suite passed
4,704 of 4,704 there (1,342 s); the file also passed on 6.4.2 and 6.12.1
with the software renderer. The helper judges the work, so the
change waits as `docs/proposed-test-changes/home-moved-cards-frame.patch`.
It applies to head and alongside `test-only-app-code.patch`, which also
changes this file, in either order. No other test file asserts a
rendering wait in `init()`. The app is not at fault: Home asked for a
frame after every change that altered the screen, and the threaded loop
drew each one.

Round 303 ran the stock and touch monkeys on the same threaded OpenGL
loop (Qt 6.7.3, Mesa llvmpipe on Xvfb) at head, with a harvest taken that
day after the last app change. The stock monkey passed seeds 32201-32204
(2,944 to 2,971 steps each) and the touch monkey seeds 32211-32214 (3,592
to 3,638 steps), with no warning in any log. The touch seeds made 4,648
finger taps, 206 of them swallowed by a guard, and 587 quick re-taps, 217
of them swallowed. So the guards that wait for frames (the double-tap
guard and the moved-card and moved-row guards) passed on a render thread
as they do on the software renderer.

Round 304 ran the rest of the stress tools and the suite on threaded
OpenGL loops. On Qt 6.7.3 the screen soak (800 cycles, 229 s) held at 225
MB from its round-50 reading to the end; the software renderer's runs sit
near 125 to 137 MB, and the gap is there from the first reading and does
not grow. The chooser soak (800 rounds, 81 s) passed: from round 50 a kept
chooser grew 7 MB and one made each round none, as on software in round
296. Takeback races 3301-3360 passed all 60 seeds (621 s). The full suite
at head passed 4,704 of 4,704 on Qt 6.12.1 with OpenGL (1,332 s), where
the moved-cards test happened to pass. Whole-file reruns showed it flakes
on every threaded loop tried: it failed 4 of 6 runs on 6.12.1, 4 of 5 on
6.9.3 and 4 of 5 on 6.8.3, each failure taking the 5 s rendering wait's
timeout. With `home-moved-cards-frame.patch` applied in a scratch copy, 20
of 20 such runs passed, and the full suite passed 4,704 of 4,704 on 6.9.3
(1,443 s) and 6.8.3 (1,409 s), the versions nearest the tablet's, with no
binding loop or script error. No app change.

Round 305 ran the UI audit on Qt 6.9.3 and 6.8.3 with OpenGL's threaded
loop, at a copy matching head's code. Each found nothing in 51 states,
with the same text and target counts in every state and the same lists
of font sizes and target heights as the 6.7.3 OpenGL run of round 302;
the share of dark or coloured pixels in a state differed by at most
0.012 percentage points.

Round 306 killed the backend (SIGKILL) mid-game in the AppLoad emulator on
Qt 6.7.3, to check the note under "Read these files first", taken from
AppLoad's source, that the app closes when its backend dies. After 1. e4
b6 the emulator logged the failed send, unloaded the app's frontend and
showed AppLoad's launcher; the app logged no QML error, and no warning but
round 300's two missing title glyphs. Opened again from the launcher, it
started a new backend, signed in and listed the game as "Your move · Rapid
· 9:22 left"; the board showed e4 b6 with b6 marked as the last move, the
clock ran on at its 10 s e-ink cadence (9:06, then 8:36), and 2. d4 went
out and Nc6 came back. With `MOVE_FAILS=lost`, the backend was killed 0.2
s after e2-e4 was played, when Lichess had hung up on it but not yet
played it. The stand-in played the move a second later and replied b6, and
the app, opened again, showed e4 b6 on Home ("9:41 left") and on the
board, with the clock running. Rate-limit waits are held in the backend's
memory, so a crash forgets them as any close does; a restart inside a
429's wait was covered in an earlier round. No app change.

Round 307 looked into a black screen after a backend kill: AppLoad itself
had died ("malloc(): unaligned fastbin chunk detected") right after
"Unloading frontends of remarkable-lichess". On stock rm-appload df974a6
(Qt 6.7.3), the backend was killed 25 s after New game's friend challenge
went out (stand-in holding it, `PAIR_AFTER=300`) or a game board opened.
AppLoad died in 5 of 30 runs: 4 of 20 with the challenge held, 1 of 10 on
the board, twice with a glibc heap abort (that one and "double free or
corruption (fasttop)") and three times with a general protection fault in
libstdc++. The cause is in AppLoad: its socket thread (`_listeningThread`)
calls `management::terminate()` when the socket's read ends, and for a
crash the GUI thread does too, from `QProcess::errorOccurred`; the logs
show both, interleaved. Both erase from the same unguarded `std::map`, and
the socket thread's call unloads the app's QML off the GUI thread: under
gdb, `AppLoadCoordinator::unload()` and
`LoadedApplication::unloadFrontend()` ran on the socket thread while the
GUI thread ran. Run on the GUI thread instead
(`docs/upstream/rm-appload-terminate-on-gui-thread.patch`), AppLoad
survived all 40 runs, 30 with the challenge held and 10 on the board, and
after one of them the app opened again from the launcher on Home. The app
cannot steer clear of this from its side, as AppLoad unloads it whatever
QML it runs; its backend exits only once AppLoad ends the socket, which a
normal close does after unloading the frontend on the GUI thread, so only
a crash, an OOM kill or a SIGKILL reaches the race. The patch is for
rm-appload, and the item under "Highest-value remaining work" says so,
with a backend gap found while reading the same path: a real-time
challenge held when the backend dies leaves no `lost-challenges.json`
record. No app change.

Round 308 froze the backend (SIGSTOP) instead of killing it, since
AppLoad's `sendMessageTo` sends on the GUI thread with a blocking `send`:
a backend that stops reading would, once the socket's send buffer filled,
freeze AppLoad, and on a tablet xochitl with it. With the default 208 KiB
buffer, 70 to 139 unread messages fill it (bodies of 1000 down to 60
bytes, measured on a socket pair). In the emulator, e4 played on a board
with the backend stopped read "Submitting e4" for the two minutes it
stayed stopped, with the pawn still on e2 and nothing else sent: the board
sends nothing on a timer, and Home only its 25 s challenge sweep while a
real-time invitation is listed. Resumed, the backend read the queued move
and played it, and the board showed e4 and the stand-in's reply. The
backend's read loop awaits only task aborts and local work
(`appload-client` runs `handle_message` inline before its next `recv`):
each Lichess request runs in a spawned task, and of the four places a task
takes the backend lock, none waits on the network while holding it. No app
change.

Round 309 checked that an offer the player made outlives the app. In the
AppLoad emulator, after 1. e4 b6, Game actions' Offer draw, confirmed,
sent `draw/true` and the Actions button read "Draw pending". The backend
was then killed (SIGKILL; AppLoad survived it) and the app opened again
from the launcher: Home read "Your move · Rapid · 9:06 left", and the
board, opened, read "Draw pending" again, from the player's flag on
Lichess's game stream, with the clock running. 2. d4 went out, the
stand-in's Nc6 declined the offer as lila's move does, and the button went
back to "Actions". No app change.

Round 310 closed the app each way AppLoad offers, in the emulator. A tap
on the window's X closed the frontend and left the backend running, as
rm-appload means it to (`AppLoadCoordinator::close` unloads the QML; only
`terminate` ends the backend), though this file had said the backend exits
with its frontend; the note on the two halves now says what happens.
Opened again, the app showed Home at once from the same backend, and a
computer game closed on the player's move read "Your move · Rapid · 9:19
left" on Home twenty seconds later. A tap on X while New game waited
withdrew the seek (DELETE `/api/board/seek`) and, in a second try, the
real-time challenge (its cancel), and no game started. A press and hold on
X terminated the app: stock AppLoad survived 18 of 18 (on Home, on a board
and with a challenge waiting, six each), and the AppLoad with round 307's
patch 9 of 9; each time the backend exited with code 0, and it withdrew
every waiting challenge on the way out. The backend reads AppLoad's
lost-coordinator notice (its body is the number of windows left, "0") as a
malformed frontend message and answers an error that reaches no window,
since the manifest allows one frontend. Lichess names a computer opponent
"Stockfish level N" in nowPlaying (lila `Namer.playerTextUser`); the
stand-in said "A.I. level N", so Home in the emulator named the opponent
differently from its board. The stand-in's test pins the old name, so the
fix waits in `docs/proposed-test-changes/standin-stockfish-name.patch`;
all 60 stand-in tests pass with it. No app change.

Round 311 checked what happens at Lichess while the frontend is closed
with a tap on X and only the backend runs (emulator, round 310's set-up).
With a game open after 1. e4 and OPPONENT_RESIGNS=1, Opp resigned 15 s
after that move, the app already closed; the backend read the end on its
stream, and on reopening Home read "No games in progress" and History
listed "Win · Black resigned". With REPLY_AFTER=10, Opp's 1… b6 came in
while closed; reopened Home read "Your move · Rapid · 9:37 left" and the
board showed b6 with the player's clock running. A move closed in flight
lands as Lichess decides: with MOVE_FAILS=lost (Lichess hangs up, then
plays the move a second later) the reopened board showed 1. e4 b6 and
"Your move"; with MOVE_FAILS=500 it showed the start position, "Your move"
and no stale error, since the new frontend starts from the backend's
state. Then Review's saved lines when the backend is killed (patched
AppLoad): a line 1. d4 e5 whose second move was drawn 0.15 s before `kill
-9` was on disk (the store writes a temporary file and renames it) and
came back whole in Lines after reopening; a move drawn in the same instant
as the kill never reached the backend and was not kept (unsaved lines live
only for the session; see round 203), and the file it would have joined
was left intact. No app, backend or test change was needed.

Round 312 took takeback proposals across the same tap-close (patched
AppLoad, emulator). With OPPONENT_OFFERS=2:takeback and REPLY_AFTER=8, Opp
played 1… b6 and proposed a takeback while the frontend was closed; on
reopening, Home read "Your move" and the board showed "Takeback offered"
with Accept and Decline, and Accept took the board back to 1. e4 with
"Waiting for opponent". The player's own proposal: after 1. e4 b6, Offer
takeback, then a tap on X. With ANSWER_AFTER=12 and TAKEBACK_ANSWERS=yes,
Opp agreed while closed and the reopened board showed the start position
and "Your move". With ANSWER_AFTER=30 and TAKEBACK_ANSWERS=no, reopening
before the answer showed "Takeback pending" in the bar, and when Opp
declined the status read "Your move · Takeback declined" and the bar went
back to Actions. No change was needed.

Round 313 went on with the tap-close (patched AppLoad, emulator). An
incoming challenge (`NO_GAME=1 INCOMING=35`) showed on Home with Accept
and Decline; the frontend was closed, Opp withdrew it 35 s after the
start, and the reopened Home listed no challenge. A chat line did not come
through: with `REPLY_AFTER=8 "OPPONENT_SAYS=2:Good luck, have fun"`, Opp
played 1… b6 and said the line while closed, and the reopened board showed
b6 and "Your move" but no line, though the backend read the chat as the
board opened. With the board left open the strip read "Opp: Good luck,
have fun". A board opened mid-game takes its first read as already shown
(bd3bf15), so as not to show lines from before a restart as new; after a
tap-close that read holds a line the player never saw. The backend has the
line and the frontend never hears of it, so the fix is the backend's
(under "Highest-value remaining work"). The section's count of patches
waiting for the owner now names round 310's stand-in patch too.

Round 314 went on with the tap-close (patched AppLoad, emulator). A draw
offer made while the frontend was closed (`OPPONENT_OFFERS=2:draw
REPLY_AFTER=8`: Opp played 1… b6 and offered a draw 8 s after e4, the app
already closed) was on the reopened board as "Draw offered" with Accept
and Decline. A game lost on time while closed (`CLOCK=180+0
REPLY_AFTER=1`: e4, b6, then the frontend closed with 2:49 on the player's
clock) came back as Lichess had it: the reopened Home read "No games in
progress" and History listed "Loss" with "White ran out of time". A Bullet
clock (30+0) cannot be tried this way: the app does not open Bullet games
("This Bullet game is too fast for tablet play"), so no move is played.

Round 315 took New game's waits across the tap-close (patched AppLoad,
emulator, `NO_GAME=1`). Closing withdraws a real-time seek: New game's
teardown sends CancelMatch, and the stand-in logged the DELETE, so the
reopened Home was empty. With `PAIR_AFTER=3.5` and the close begun 2.6,
3.0 and 3.4 s after Find an opponent, the first was withdrawn and the
other two paired just before the close; Home then listed "Your move ·
Rapid" and the game opened. A real-time challenge was withdrawn the same
way (POST …/cancel). A correspondence challenge, which the app leaves
open, was missing from the reopened Home: the stand-in dropped a challenge
once the app hung up on its keepAliveStream, where lila only stops pinging
it and keeps it (two weeks for correspondence). The stand-in now keeps it
listed and answers it at its time unless it is withdrawn, with two added
tests in `scripts/tests/test_standin_lichess.py` (additive). Then the
challenge was under "Sent challenges" with Withdraw after a close and
after Stop waiting, and one accepted while closed was on Home as "Your
move".

Round 316 closed the app straight after a saved choice (patched AppLoad,
emulator). Blue board squares and Merida pieces picked 0.3 s before a
tap-close were there on reopening; Green squares and Dark mode picked just
before a press and hold on X held too, though the hold ended the backend
and the reopen started a new one. Sign out confirmed 0.2 s before a
tap-close began: the stand-in logged DELETE /api/token, the saved sign-in
was gone and the app reopened on "Scan to sign in". A token typed and Sign
in tapped 0.15 s before a tap-close was tested and kept (POST
/api/token/test), and the app reopened on Home.

Round 317 backtested head (1c1a0a0; the app's code is as round 285 left
it). The QML suite passed 4,704 of 4,704 on Qt 6.4.2 (1,441 s) and on
6.12.1 offscreen (1,296 s), with no script errors or binding loops, and
qmllint was clean. `cargo test --features transport,test-endpoint` passed
658 library tests (6 ignored) and the router harness's 128 scenarios
(224 s); clippy with `-D warnings` was clean.
`python3 -m unittest discover -s scripts/tests` ran 69 tests, all passing.
The takeback race passed seeds 1 to 60 (62 of 62, 653 s), the UI audit
found nothing in 51 states (its self-test fired 13 of 13), and the stock
monkey, with a fresh harvest of 1,607 messages of 90 types, passed seeds 1
to 4 at about 2,960 steps each without a warning. All five patches in
`docs/proposed-test-changes/` still apply at head, and with the
Stockfish-name patch all 62 stand-in tests pass. The tablet checklist
gained steps 25 to 28 for closing the app with AppLoad's X, and the README
now says what such a close does.

Round 318 ran more closes and outages in the AppLoad emulator and made the
start-up screen check a failed saved sign-in again by itself. A seek
answered 429 held Find an opponent with "Lichess is limiting seeks and
computer games. Try again shortly."; reopened after a tap on X, New game
kept that hold, a tap during it sent nothing, and after about a minute
Find posted the seek and a board opened (two seek requests in all). A move
answered 429 read "Lichess is limiting moves"; the reopened board kept it
and sent nothing for a move tried meanwhile, and once the minute was over
e4 went through and Opp replied. With Lichess gone quiet (the stand-in
stopped with `kill -STOP`) across a tap on X, the reopened Home read
"Offline — Lichess unreachable", "Can't reach Lichess. Check your
connection and retry." and "Couldn't load challenges. Retry when
connected.", keeping the last games and ratings; resumed, it read
everything again by itself and the bar read Online.

A start after a press and hold on X, with Lichess quiet, read "Checking
your saved sign-in…" and, at the 20 s deadline, "Could not verify your
saved Lichess sign-in. Check your connection and try again." with Try
again and Sign in again; with Lichess refusing connections, as a tablet
whose Wi-Fi is not back yet does, the same reason showed within 2 s. The
screen then stayed so after Lichess came back: only Try again reached
Home, and the backend checks the saved sign-in once per request.
`StartupScreen` now sends `RetryAuthentication` by itself while a failure
that named no wait shows: after 5 s, then 10, 20 and 40 s, then every
minute, the gaps starting over with each new check. It does so quietly, as
a line saying so would move Try again under a finger (and
`test_identityAndActionsLook` pins the gap above it): a check that fails
again for the same reason changes nothing on screen. A failure that named
a wait is left to Try again, as before, and nothing is sent while a wait
runs. "Sign in again" opens the sign-in screen, whose first QR request
stops a check still on its way (`stop_sign_in`), so a quiet check cannot
sign the player in behind it on the tablet; the emulator's token-only
screen sends no such request, and a saved sign-in that answered then would
open Home. Four tests were added to `tst_startup_screen.qml` (only added);
all four fail against the screen without the change. In the emulator, with
the rebuilt package, Home opened with no tap when Lichess refused
connections for 3 s and for 25 s after the open, and when it stayed quiet
past the deadline and came back at 30 s.

The QML suite passed 4,708 of 4,708 on Qt 6.4.2 (1,372 s) and on 6.12.1
offscreen (1,222 s), with no script errors or binding loops, and qmllint
was clean. The UI audit found nothing in 51 states (its self-test fired 13
of 13), and the stock monkey, with a fresh harvest of 1,607 messages of 90
types, passed seeds 1 to 4 at about 2,960 steps each without a warning; it
sends a failed check only while another screen shows, so it did not reach
the new retry. The README says what the start-up screen now does, and the
tablet checklist gained step 29: open the app with Wi-Fi off, then turn
Wi-Fi on and tap nothing.

Round 319 looked at what round 318's quiet retry does to a finger. When a
quiet check succeeds, Home replaces the start-up screen while the reader
may be reaching for Try again or Sign in again, and a tap made while Home
is built, or before its refresh is on the panel, goes to Home. A probe on
all six canvases with round 318's code found nothing tappable there on
Home's first frame, and rows that come in later are held by their own
moved-card guard. But when Lichess's answer to Home's first read comes in
before that frame, as it can on a tablet slow to draw it, the rows are
there from the start with no guard of their own, and a finger tap where
Try again stood opened a game on five canvases (not on 1696×954, where the
spot falls below the list). The backend's cached list is no help or harm
here: it comes from the account's own list in memory, which a failed
start-up check never filled.

So main.qml now holds back a finger's or the pen's press for a second
(`theme.liveDecisionArmDelay`) after Home takes over from a start-up
screen that was offering its two buttons, with the `MovedPressGuard` that
Home's cards and Settings use. A press held past the second stays void,
and a mouse's press goes through. Home after Try again, which shows
"Checking…" with nothing to tap, and Home after the first check are not
held. `tst_unasked_home.qml` (new, seven tests) pins this; five of its
tests fail against round 318's code. A quiet check that Lichess refuses
outright (the token revoked) opens the sign-in page by itself instead;
that is left unguarded, since a stray tap there can only open the keyboard
or switch between the QR code and the token page.

The suite passed 4,717 of 4,717 on Qt 6.4.2 (1,414 s) and on 6.12.1
(1,232 s), qmllint is clean, the UI audit found nothing in 51 states
(self-test 13 of 13), and the monkey with a fresh harvest (1,609 messages,
90 types) passed seeds 1–4 at about 2,960 steps each. The touch monkey,
counting this guard's voids with the others, passed seeds 31901–31904 on
6.12.1 and 6.4.2 at about 4,090 steps each, with no tap voided or missed.
Both monkeys sign in before their first step, so neither met the guard; a
copy of the touch monkey that starts on a failed check armed it in 6 of 32
short seeds (250 steps), counted the window as covered while it ran, and
passed them all.

Round 320 swept the code of rounds 318 and 319 with 31 mutants against
`tst_startup_screen.qml` and `tst_unasked_home.qml`, and 25 were caught.
Three were real gaps, now pinned: a quiet retry that stopped after its
first try (`repeat: false`), so a tablet whose Wi-Fi took longer than 5 s
would never reach Home by itself; gaps that started over whenever the
check failed for another reason, which would ask Lichess every 5 s while
it failed two ways by turns; and a guard over only the top half of the
window. The other three change nothing the app can do: a gap count let
reach 5 (the minute cap already holds), no check that the screen has a
sender (main.qml always gives it one), and `start()` for `restart()` (the
guard cannot still be running when Home opens by itself, since the
start-up check comes once a start). The three new tests, two in
`tst_startup_screen.qml` and one in `tst_unasked_home.qml`, pass on Qt
6.4.2 and 6.12.1, five times each two at a time, and each fails against
its mutant.

Round 321 looked for other screens that open by themselves under a finger,
as Home did in round 319. Besides that start-up check, main.qml changes
screen on a backend message in these places: a correspondence seek posted
(New game to Home); a game's start (a seek paired or a shared link joined
on New game, a closed seek's late match over Home, History, Settings or
Review, an arena's, Swiss's or simul's next pairing from a finished board,
or one held until the finish shows); a challenge's resolution (a friend's
accept on New game); a refused token (to the sign-in page); and replies to
the reader's own taps (Accept, Play the computer). A probe tapped as a
finger, right after the switch, the centre of every control the old screen
showed, on all six canvases. New game's "Posting seek…" lands on Home's
page bar or list and sends nothing. A board takes one tap without harm as
well, with two exceptions: on 1404×1872 and 1620×2160 the result card's
View final board stands over the next game's Game actions button, so a tap
meant for it opened the new arena game's menu (Abort and Berserk are two
taps further), and a tap anywhere over the board picks up a piece, which a
second tap can then move.

So a board opened by a game's start or a challenge's resolution, or by a
pairing held for the finish, now holds a finger's and the pen's press for
theme.liveDecisionArmDelay (a second). It uses round 319's guard over the
whole window, renamed `unaskedScreenGuard`, with a second timer,
`unaskedBoardTimer`. main.qml arms it when the screen loader shows a board
it did not show before the message. A board the reader's own tap opened
(Resume, Next game, Accept, Play the computer) is not held, nor is a start
that opens nothing; a mouse's press passes. An arena's or Swiss's first
move has many seconds (lila's Game.timeForFirstMove), so the second costs
nothing there.

tst_unasked_board.qml (new, 9 tests) taps as a finger where View final
board stood when the next arena game's board opens, and on e2 after a seek
paired, a friend's accept, a closed seek's late match and a pairing held
for the finish; a declined challenge, a start that opens nothing, a
computer game opened from Play and a mouse click are not held. Against the
old main.qml, with the timer checks stubbed, the arena tap opens Game
actions and the other three pick up the pawn. Nine mutants of the new code
ran against the file: eight fail it, and the one that lives drops the
check that the new screen is a board, which only matters if one of these
messages opened another screen, and none does. Full suite: 4,731 passed on
Qt 6.4.2 and on 6.12.1; qmllint is clean; the touch monkey ran four seeds
(two on each Qt) of about 4,070 steps with no failure or warning.

Round 322 looked for boards that round 321's guard still missed. New game
opens one on Lichess's SeekCreated when the account stream announced the
pairing before the seek's acknowledgement (seekMatchBeforeAckId), and that
reply opened the board unheld: a finger's tap on e2 picked up the pawn.
main.qml now holds after SeekCreated as it does after ChallengeResolved,
and tst_unasked_board.qml has a tenth test for it, which fails on the old
code.

A probe then sent every harvested backend message (90 types, up to 14
samples of each, also with request and game ids rewritten to the screen's
own) to nine screens: Home, History, Settings, New game idle, posting a
seek, waiting for an opponent and waiting for a friend, a live board and a
finished arena board. It ran once with each message alone and once after a
priming message (a game's start, a seek's end, a challenge answer lost to
the connection, a created link). Every board that opened ran the guard.
The other switches go to the sign-in page (a refused token or a sign-out)
or to Home on TokenVerified; the backend sends that without a request only
when the app starts or reloads (NEW_COORDINATOR, check_saved_sign_in), so
no live board meets it. Review opens on the reply to the reader's own tap
(History's cards and Load older wait meanwhile), so it is not held. Full
suite: 4,732 passed on Qt 6.4.2 and on 6.12.1; qmllint is clean.

Round 323 checked the docs against the repo. Every relative link in
README.md and docs/ resolves, and every path they name under scripts/,
frontend/, backend/ or docs/ exists. Of the 882 code names they quote,
those missing from the code belong to other software (Qt, JavaScript,
fontconfig, rm-appload, lila and the apps the UI audit compares), or are
names that later rounds took out of the code (`GameOver`, `pillRadius`,
`sectionRailGap`, `voidedCount`, `visibleFraction`, `pageOverlayOpen`,
`detailIsLiteral`, `layoutSlack`, `accountRevealedTop`, `revealedTop`).
One tool the handoff describes was not in the repo: the LD_PRELOAD shim
that made the backend's saves fail in rounds 202 to 205 lived only in a
scratch folder. It is now scripts/write-fault-shim.c, with how to build it
and how to put it in front of the backend in the emulator in its header.
Built with -Wall -Wextra it compiles clean, and a check under it refused a
`.remarkable-lichess-*.tmp` file with EROFS while the switch file existed
(ENOSPC with `EROFS_ERRNO=28`), took it again once the switch was gone,
and left other files alone.

Round 324 checked the one-second hold of rounds 321 and 322 against the
double-tap guard above it. That guard judges each press before the hold
takes it, so it counts a held tap as a tap on the square under the finger,
and as that square has not changed, a quick tap there afterwards is not
swallowed. A probe made a held tap 700, 850 and 930 ms after a board
opened by itself, each followed by a tap on the same square as soon as the
hold ended (77 to 281 ms later): the double-tap guard swallowed none, and
each second tap picked up the pawn on Qt 6.4.2 and 6.12.1, also when the
game's first BoardState landed between the two taps. A finger already down
on Cancel as the seek paired, lifted on the board, sent nothing (the
pairing's own CancelMatch and ResumeGame go with or without it) and picked
up nothing; a press made during the hold and lifted after it did nothing;
one slid from e2 to e4 after the hold sent no move.

On Qt 6.4.2 a tap made soon after a held tap was sometimes lost (20 ms
after it in one run, 200 ms in another, never at 0 or 450 ms) with the
double-tap guard swallowing nothing: Qt 6.4's own loss of a second finger
tap within its double-click time (round 144), which the tablet's newer Qt
does not have. tst_unasked_board.qml has three more tests: a finger down
on Cancel as the seek pairs, a press held past the moment, and a held tap
followed at once by a real one, which checks the double-tap guard's count
and, where Qt 6.4 lost the tap, lets a later tap pick up the pawn. A hold
whose swallower stays armed after its press and a hold that never ends
both fail them on both Qt versions. Moving the double-tap guard below the
hold changes nothing here: it then never sees the held press, which is
also right. The file passes twice each on Qt 6.5.3, 6.8.3 and 6.9.3 as
well. TABLET_CHECKLIST.md step 32 repeats step 31 with a finger held
across the board's opening.

Round 325 put the pen through the hold. QtTest makes no tablet events, so
round 143's scratch probe, which feeds them in through Qt's tablet-driver
path, is now scripts/pen-probe.cpp, with its build line and scenarios in
its header. On Qt 6.4.2, with Qt making the mouse event from the pen as on
the tablet: a pen tap 0.6 s after a board opened by itself did nothing, a
pen put down during the hold and lifted 0.1 s after it ended did nothing,
and a pen tap after that picked up the pawn; with the hold stopped, the
same first tap picked the pawn up. The double-tap guard swallowed none of
them. Its other scenario repeats round 143: a pen double tap on Home's
Settings opens Settings once, one tap swallowed, and a pen tap 0.8 s later
turns on Dark mode. The probe builds against the system Qt only, as the
6.12.1 here has no headers.

Round 326 looked at what a board opened by itself leaves behind. A closed
seek's late match opens the board from any screen but a busy New game or
another board, Review included; Review writes its unsaved lines to a draft
after each move added or deleted, even while its saved lines are still
loading, so leaving it this way loses none. Of the two dialogs that
outlive a screen change, PGN export closes once another game is selected
(a probe from History: the dialog went, the board opened and the hold
ran), and Unsaved variations closes once a playable real-time board shows.

Full suite with rounds 324 to 326: 4,735 passed on Qt 6.4.2 and on 6.12.1;
qmllint, with the settings under "Run locally", reports nothing.

Round 327 put the unasked-board hold through the AppLoad emulator, with
the packaged app, the real backend and the stand-in Lichess, in a scratch
build that logs the board's opening and the hold's start and end. A quick
pairing opened its board 2.17 s after Find an opponent and a friend's
accept 2.16 s after Send challenge; the hold started 43 and 44 ms after
the board opened and ran 1,008 and 1,010 ms. A game opened from Home's row
and a computer game ran no hold. The emulator's taps reach the app as
mouse input, which the hold lets through, so it shows the hold's timing,
not a held finger.

Round 327 also found a defect, with the stand-in's CREATE_FAILS=lost: the
seek's POST hangs up before an answer and the stand-in pairs the seek a
second later, as lila can before it sees the hang-up. New game said "The
connection to Lichess failed. Try again." and the game, waiting on the
player's first move, never opened. New game remembered a real-time seek as
closed after Cancel, Back or an ended search, but not after a failure. Now
a failure that names no wait does too, so a matching lobby game that
starts within 20 s opens, as after a cancel; in the emulator it opened
1.15 s after Find an opponent, with the hold, and a seek answered 504 by
the gateway (CREATE_FAILS=gateway), which names no wait either, opened its
game in 1.16 s. A failure that names a wait was refused before it was sent
and remembers nothing, and a game announced before the failure is still
not taken for the seek's (test_seekMatchBeforeTheAckWaitsForSuccess); Home
lists it. tst_app_message_routing.qml gains
test_aSeekWhoseAnswerWasLostOpensItsMatch, whose row for a match after the
failure fails before the fix; dropping the wait check, or remembering the
seek after New game clears it, each fails a row. The backend withdraws a
seek with DELETE /api/board/seek only once Lichess has answered it, so one
whose answer was lost stays in lila's pool until lila sees the hang-up;
withdrawing that one too is a backend change.

Round 328 put a friend challenge whose answer was lost through the
emulator. With CREATE_FAILS=lost the stand-in hangs up the challenge's
POST before an answer and the friend accepts it after PAIR_AFTER, as one
can on Lichess, which keeps a real-time challenge about 20 s after its
request's stream stops. New game said "The connection to Lichess failed.
Try again." and the game, waiting on the player's first move, never
opened: the backend learns no challenge id before the answer, so it
reports a plain ChallengeCreateFailed and keeps nothing on Home. New game
now remembers a real-time challenge whose failure names no wait, as it
remembers a seek whose answer was lost (round 327): a start within 20 s
against the player typed (Lichess names are case-blind), on the
challenge's speed, rating and colour where Lichess gives them, and not a
lobby or event pairing, opens once through main.qml, with the hold. An
accept announced before the failure opens on the failure itself, and the
hold after a reply covers it. A new challenge or another account forgets
it; a correspondence challenge is not remembered and its game waits on
Home as any other. In the emulator the game opened 2.16 s after Send
challenge, and for a challenge answered 504 by the gateway
(CREATE_FAILS=gateway) 2.17 s after; the holds ran 1,010 and 1,042 ms.

tst_app_message_routing.qml gains
test_aChallengeWhoseAnswerWasLostOpensTheFriendsAccept, with rows for an
accept after the failure, before it and once the player went Home, and for
another player, other terms, a lobby pairing, a start past the window, a
refusal naming a wait and a correspondence challenge, and
test_aNewChallengeForgetsTheLostOne; tst_unasked_board.qml gains
test_aLostChallengesAcceptHoldsTheTap for both orders. Before the fix the
three opening rows, the window row and the new-challenge test fail.
Dropping the hold after a reply, matching the name case for case, letting
a lobby pairing match or dropping the wait check each fails a row. An open
link whose answer is lost needs nothing: nobody has its link, so no game
can start from it. The stand-in has no open links, so the emulator did not
run one.

Round 329 put round 328's fix through two more paths in the emulator, with
no code change. Rematch sends its challenge through New game: with GAMES=2
and CREATE_FAILS=lost the player resigned the first game and pressed
Rematch, the challenge's answer was lost, Opp accepted, and the second
game, with the sides swapped, opened 2.25 s after Rematch, with a 1,027 ms
hold. A player who goes Home after the failure finds the challenge under
Sent challenges, with Withdraw, as the backend reads it from Lichess's
list of challenges; with PAIR_AFTER=18 the friend's accept, 18.2 s after
Send challenge, opened its board over Home with a 1,008 ms hold.

Round 330 found a stand-in gap that hid three backend paths from the
emulator. The backend reads a sent challenge's status (GET
/api/challenge/ID/show) before Withdraw on Home, before its own withdrawal
of a challenge whose connection dropped, and every 60 s while New game
waits, since a cancel would abort the game of a challenge just accepted.
The stand-in had no such route, and its 404 reads as a challenge Lichess
no longer holds. So after a lost challenge (CREATE_FAILS=lost) Withdraw on
Home dropped the row and sent no cancel, and the friend's accept 18 s
later still started the game; a challenge waiting over 60 s would have
been called canceled. The app was right: lila shows an open challenge as
"created". The stand-in now answers the route with each challenge's status
(created, then accepted, declined or canceled), and Withdraw read it and
sent POST …/cancel; nothing opened when the friend's answer came due.

Round 330 also added CHALLENGE_CUT_AFTER, which cuts a challenge's
connection after Lichess sent its JSON, as a dropped Wi-Fi ends the wait;
lila keeps the challenge. Cut 3 s in, New game showed "Checking if the
game started…" and the backend read the status and withdrew it at once;
Home showed no sent challenge, and no game started at the friend's 12 s.
With the stand-in frozen 3 s after Send challenge and resumed at 110 s,
New game gave up at the backend's 75 s idle limit and said "Lost the
challenge connection. It is withdrawn once Lichess can be reached, unless
the game started." Home listed the challenge with Withdraw while Lichess
was silent; within 8 s of the resume the backend's retry read the status
and cancelled it, and the friend's answer due at 150 s never came. No app
code changed. scripts/tests/test_standin_lichess.py gains
test_a_challenges_status_is_shown_as_lila_shows_it and
test_a_challenge_cut_off_stays_and_is_answered_unless_withdrawn
(additive); the first fails on the old stand-in with the 404, and the 71
script tests pass.

Round 331 put the player's answers to an invitation through faults in the
emulator. The stand-in gains ANSWER_FAILS, MOVE_FAILS-style entries for
the first accepts and declines of Opp's challenge (INCOMING); a "lost" or
"gateway" answer is carried out a second later, if the challenge still
waits. A lost accept showed "Accepting…" and opened the board about 2 s
after the tap, once Lichess announced the game; a 504 from the gateway did
the same. A dropped accept, which Lichess never took, showed "Accepting…"
through the backend's 5 s wait for the game; its status read then said
"created", Home said "The connection to Lichess failed. Try again." and
kept the invitation, and a second Accept opened the board. A lost decline
gave that message too and kept the invitation on Home, but only because
the stand-in sent the player no challengeDeclined; round 332 corrects
that. No app code changed. scripts/tests/test_standin_lichess.py gains
test_an_incoming_challenges_answer_fails_as_actions_do (additive); the 72
script tests pass.

Round 332 put Withdraw on Home through faults. A correspondence challenge
sent to the stand-in was listed with Withdraw, which read its status,
cancelled it and cleared the row. The stand-in gains CANCEL_FAILS,
ANSWER_FAILS-style entries for the player's first cancels. A lost cancel
showed "The connection to Lichess failed. Try again." and Lichess withdrew
the challenge a second later; its challengeCanceled took the row, but the
card stayed with nothing left to try. lila's EventStream tells both
players of a decline (isMyChallenge takes the challenged player too),
which the stand-in did not do for the player's own decline. With that
fixed, round 331's lost decline went the same way: the invitation left
Home and the card stayed. The backend change round 331 proposed is not
needed, and its item is dropped.

Home now ties the card of a failed answer or withdrawal to its challenge
(actionErrorChallengeId, and main.qml's invitationFailureId for one named
when Home opens again): a list that leaves the challenge out takes the
card, and a failure for a row Home listed when it was answered, and has
since left out, shows none. A failure Lichess calls gone keeps its
message, and a refusal for a challenge still listed keeps its card. In the
emulator a lost withdrawal or decline showed the card for about a second,
then the row and the card went together; a cancel answered 500 kept both,
and a second Withdraw cleared them. tst_app_message_routing.qml gains
test_aFailedAnswerLichessCarriedOutLeavesNoCard and
test_aFailureNamedOnReturnGoesWhenItsChallengeLeaves; their four
carried-out rows fail on the code before.
scripts/tests/test_standin_lichess.py gains
test_a_sent_challenges_cancel_fails_as_actions_do and
test_an_incoming_challenge_declined_is_told_to_the_decliner_as_lila_does,
which fail on the stand-in before. All are additive; the 74 script tests
pass.

Round 333 put Cancel challenge on New game through CANCEL_FAILS, for a
real-time challenge sent to the stand-in. With the cancel answered 500
twice, the form came back at once; the backend's withdrawal from its
dropped wait was refused too, and it read the status and withdrew the
challenge within seconds. With six refusals, Home listed the challenge
under Sent challenges, with Withdraw, from the first seconds while the
backend tried again after 2, 4, 8 and 16 s; the friend accepted at 60 s,
before the next try, and Home showed the game as Your move without opening
the board. A lost cancel reply left Home clean: Lichess had withdrawn it,
and the late try found nothing. New game says nothing of a refused
withdrawal: no field tells a row the backend is still withdrawing from one
the account sent, so a backend item under "Highest-value remaining work"
proposes one. No app code changed.

Round 334 closed two gaps between the stand-in and lila's event stream.
The stand-in now sends gameFinish at every game's end, as lila's
FinishGame does, and OPPONENT_REMATCH has Opp offer a rematch as lila's
RematchOffer does: a challenge on the next game's ID, naming the game
over, with the sides swapped, on the event stream only. GET /api/challenge
never lists it, a decline or Opp's withdrawal sends no event, and an
accept after either answers 404. Two new tests in
scripts/tests/test_standin_lichess.py pin this; they fail on the stand-in
before the change. In the emulator, the offer turned the result card's
Rematch into Accept rematch, and accepting it opened the next game on the
offer's ID with the sides swapped. After Opp withdrew, Accept rematch said
"This rematch offer is no longer available." and the button went back to
Rematch, and Home was clean. Home also listed an offer withdrawn before
the player looked, as the handoff says it would, until Accept was tapped;
then the row left and the card said the same. Decline took the row away
with no card. With the player's own Rematch waiting on New game, Opp's
offer arrived, Opp accepted the challenge, and the board opened. The
stand-in drops Opp's offer when any other game begins, so a later seek
cannot take its ID. Before this change, a correspondence game Opp resigned
while Home showed kept its row as Their move for 25 s; with gameFinish the
row left within seconds, as it does against Lichess. No app code changed.

Round 335 gave the stand-in rated games, so the app's rating paths can be
tried without Lichess. As on lila, a seek or challenge that asks for a
rated game gets one. RATED makes the first game, Opp's invitations and
Opp's rematch offers rated too; a computer game never is. A rated game
that ends unaborted moves the player's rating in its speed by a step for
the result: 8, -8 or 0 by default, or the steps RATED names, such as
"12,-9,-1". gameFinish carries the rating and ratingDiff as lila's
ownerPreview does. The export, History and the game list carry the change,
and GET /api/account then has the new rating, one game more. History's
rated filter now tells rated games from casual ones. Two new tests in
scripts/tests/test_standin_lichess.py pin this. The rated-game test fails
on the stand-in before the change. The computer-game test passes on both,
guarding the new code. In the emulator, a rated game Opp resigned showed
"Rated Rapid" and the card said "You won · Black resigned · +8 rating".
Home's Rapid rating went from 1605 to 1613, History showed Win +8 on a
Rated row, and Review said Win +8. History's Casual filter found no games,
and Rated found this one. Rematch asked for a rated game and the next
board showed the player at 1613. Aborting that game showed Aborted with no
change, and Home kept 1613. Resigning a rated game said −8 rating (Home
1597). Accepting Opp's draw offer said −1 under RATED="12,-9,-1" and ±0
under RATED=1. Opp's rated invitation read "You play White · 10+0 · Rated
· Standard" on Home and opened a Rated Rapid board. No app code changed.

Round 336 put the stand-in's rated games on lila's perfs. As lila's
PerfKey does, a Chess960 game is rated on the Chess960 perf at any speed,
and a perf the account lacks starts as lila's new one: 1500, provisional,
no games. A Chess960 game now reports perf chess960 (name Chess960) in
gameFull, the export, the game list and gameFinish. A challenge carries
the player's rating in its perf when it was made, as lila's
Challenger.Registered keeps it, and a sent challenge names the variant
asked for. Two new tests in scripts/tests/test_standin_lichess.py pin
this; both fail on the stand-in before the change. In the emulator, a
rated Chess960 game showed the player at 1500, and the card said +8 when
Opp resigned. Home then listed Chess960 1508? beside an unchanged Rapid
1605, and History said Win +8 on a Chess960, Rated row. No app code
changed.

Round 337 put the stand-in's departing opponent on lila's round
(RoundAsyncActor, RoundGame, BotPlayer). The countdown is the whole
seconds left of the wait, cut down, so a notice of 0 comes up to a second
before lila takes the claim (isLongGone wants the wait over). Notices and
claims come only in a game with a clock, against no computer and without
noClaimWin; before the claim, a notice is sent only while the gone side's
clock outlasts the wait by over 3 s. Claims are refused with BotPlayer's
texts: on the player's turn, "This is not the time to claim victory";
before the wait runs out, "You cannot claim victory in this game". A
victory claimed without mating material ends the game with no winner and
is refused. OPPONENT_BACK brings Opp back with opponentGone gone false,
and Opp plays on. Before, the stand-in sent 0 only once a claim could
succeed and took claims anywhere. Five new tests in
scripts/tests/test_standin_lichess.py pin this; all five fail on the
stand-in before the change, and the suite passes 85 of 85. In the emulator
the board counted down ("Opponent left · claim in ~8s", Opp marked
Disconnected), Game actions showed "Claim victory (~5s)" greyed with no
Claim draw, and the claim ended "You won · Black left the game"; a draw
claim ended "Draw · Black left the game". Claims tapped 0.02, 0.3 and
0.5 s after an early 0 all reached the stand-in 1.004 s after it and won,
never refused: the backend's claim_wait (session.rs) holds them out that
second, which the old stand-in could not show. Opp coming back cleared the
notice and played on; a noClaimWin game showed no departure. No app code
changed.

Round 338 gave the stand-in lila's first-move deadline (Game.expirable,
timeForFirstMove, Env.scheduleExpiration, Finisher.noStart). A game paired
by a seek or a pool (SOURCE=lobby or pool for the run's first game; New
game's seeks were already lobby) carries expiration on each gameState
until each side has moved: idleMillis since the last move or the start,
millisToMove 15 to 35 s by speed, half again for Chess960, or FIRST_MOVE
seconds. A second after the deadline, with the side to move still not
moved, the game is aborted with lila's "Game aborted by server" in the
player room; under noAbort, standing in for a tournament game, it ends
noStart with the other side the winner. Friend, computer and
correspondence games have none, as on lila. History also leaves aborted
games out now, as lila's user export lists only finished games
(Query.finished, from mate on). Before, the stand-in sent no expiration,
so the app's first-move countdown had never run against the real backend.
Four new tests in scripts/tests/test_standin_lichess.py pin this; all fail
on the stand-in before the change, and the suite passes 89 of 89. In the
emulator the board counted "Move in ~21s" down to the abort and an
"Aborted" card; as Black, "Opponent to move in ~14s" ended "You won ·
White didn't move" under noAbort; after the player's first move a slow Opp
got "Opponent to move in ~13s", counted from that move, then "Aborted".
Review opened the aborted game at the starting position, Home listed no
game and History stayed empty. lila's system line is not relayed (only the
opponent's lines are), so the card says "Aborted" as Lichess's own status
does. No app code changed.

Round 339 lets the stand-in Lichess play a Swiss tournament's game
(SOURCE=swiss), so round 38's first-move clock runs end to end. As lila
pairs it, the game is listed with source swiss and a swissId, and keeps
lila's rules for a mandatory game: its first-move time is a seek game's
(only an arena's game is Game.isTournament); at the deadline the side to
move's clock starts, a second late as lila's check runs, with nothing on
the stream; abort is refused ("This game can no longer be aborted", also
under noAbort), so resigning before each side has moved loses; takeback
requests and draw offers before ply 60 get 200 and are ignored, as lila's
setTakeback and setDraw ignore them; claims and giving time are refused
with lila's texts; Opp's departure is never told; and Opp offers no
rematch. Two tests were added to scripts/tests/test_standin_lichess.py
(additive, no line changed); both fail on the round 338 stand-in, and a
copy that told Opp's departure in a Swiss game fails the second. Full
stand-in suite: 91 passed, 11 subtests. In the AppLoad emulator (round-332
rcc, real backend): as White with a 15 s deadline the board read "Move in
~5s", then "Your move" with the clock running from the deadline and no
frame; Game actions offered only Resign; after e2e4 Opp's clock ran from
the move; resigning gave "You lost · White resigned" with Review game, New
game, Show board and Home, and no Rematch. As Black with Opp silent for
30 s, Opp's clock ran from its 12 s deadline ("Waiting for opponent"), and
its late move left 9:32, as the stand-in charged it. The clock's 10 s
steps over a minute are the board's e-ink cadence. The backend starts a
Swiss clock at the deadline itself, a second before lila does; the next
frame puts that right, so it is left as it is. No app change.

Round 340 added an arena tournament's game to the stand-in (SOURCE=arena),
so the app's arena path runs end to end against lila's rules: source arena
and tournamentId StandAr1 in the lists and gameFull; GET
/api/tournament/StandAr1 with berserkable unless ARENA_NO_BERSERK; an
arena's first-move time (Game.isTournament: rapid 25 s); a missed first
move lost by that side (noStart, no aborted line); abort, takeback
requests, giving time and rematch as in a Swiss game; draws, claims and
departure notices as in any game. POST .../berserk answers by
Game.berserkable alone (fewer than two plies, a clock with time to halve;
"Cannot berserk" otherwise, a finished game included), takes
Clock.Config.berserkPenalty once, withholds the side's increment and
streams nothing; OPPONENT_BERSERKS has Opp berserk before its first move.
Four stand-in tests were added (additive only; all four fail on round
339's stand-in); the stand-in suite passes 95 tests and 16 subtests. In
the emulator a missed first move showed "You lost · White didn't move"
with no Rematch; Game actions offered Berserk and no Abort; Confirm
Berserk showed "Berserk activated" with my clock at 5:00 (the backend's
min(own, initial − penalty), which is lila's value since nothing elapses
before ply 2; the stand-in's start is ten seconds down, so its next frame
read 4:50), Berserk then left the menu, and after my second move my clock
had no increment while Opp's had its 5 s. ARENA_NO_BERSERK left Berserk
out of the menu; as Black Opp's berserk showed as 4:50 on its clock and my
own berserk at ply 1 worked the same way. No app change was needed.

Round 341 had the stand-in pair an event's next game (NEXT_PAIRING: that
many seconds after an arena or Swiss game ends, while GAMES leaves one,
the next game of the same event starts with the colours swapped; its
gameStart names the event and abort is refused). One stand-in test was
added (additive only; two of its subtests fail on round 340's stand-in);
the stand-in suite passes 96 tests and 18 subtests. In the emulator the
finished arena board followed the pairing to StandIn2 as Black with "Move
in ~120s", after four seconds and at once. With Review of the finished
game open when the pairing came, the app showed nothing of the new game,
though lila pairs a Board API player while the event stream is open
wherever the app is, and a missed first move loses an arena or Swiss game.
main.qml now notes a GameStarted of an arena or Swiss game the tablet can
play, other than the open board's own, and the top bar offers "Arena game
started · Play" (or "Swiss game started · Play") on Review, History,
Settings, New game and boards of other games (a correspondence game looked
at between the event's games, or another game's finished board). Home
lists the game itself; the event's last board follows it, at once or once
its finish shows, and is not offered it meanwhile; a real-time board still
in play keeps the player, as it does for a draft. A tap opens a fresh
board, as Next game does. Opening its board, its GameFinished, a games
read requested since the pairing that leaves it out, or the account going
ends the offer. The unsaved-variations chip steps aside while the offer
shows: beside both, the 954 px bar put the chip left of the screen over
Back with "History" 0 px wide, and the 1404 px bar cut "Settings" and "New
game" short. Screen titles stay whole beside the offer on all six
canvases; a correspondence board's longest descriptions are cut on one
line on the 954 px bar, as beside a draft's chip, and are whole on the
other five. New test file frontend/tests/tst_event_pairing_shortcut.qml
(28 tests, additive): 26 fail on round 340's main.qml, and removing any
one of the 15 new guards fails a test. In the emulator, on an rcc built
from this frontend, Review showed the highlighted offer in the bar, a tap
on it opened a fresh StandIn2 board as Black with "Move in ~113s", and my
first move there was played. Full suite on Qt 6.4.2: 4,787 of 4,787
passed. The first 6.12.1 run failed 8 of the new tests, all at the tap:
the bar lays its actions row out at the next frame, and Qt 6.11+ drops a
press outside the row, so a click sent before that frame was lost. A
finger taps what is drawn, so the test now taps after a frame (the app is
unchanged); the file then passed 28/28 on both versions, and the other
4,759 tests had passed in that 6.12.1 run. qmllint is clean.

Round 342 ran the monkeys at 661323f with a fresh harvest (90 types, 1,633
replies, arena and Swiss starts among them), so random play meets round
341's offer. Stock monkey: seeds 34201-34202 on 6.12.1 and 34203-34206 on
6.4.2 passed, 2,951-2,973 steps each; two seeds tapped the offer (on
Settings and on History), and each tap opened the paired game's board.
Touch monkey (round 220's scratch copy): seeds 34211-34212 on 6.12.1 and
34213-34214 on 6.4.2 passed, 4,032-4,132 steps each; the offer was tapped
four times, each opening a board, and no tap went undelivered (round 344:
that check could not fire then; round 344's seeds, with it working, found
none). The only
warnings were the app's logs of the backend errors the monkeys inject. The
challenge shortcut never shares the bar with the offer (it shows on Home
only, where the offer is hidden), and a held pairing ends with its board,
so it cannot hide the offer elsewhere. The README's list of board features
now names the offer.

Round 343 looked at invitations that come while another screen shows. An
account-stream challenge makes the backend send PendingChallenges on any
screen, but only Home lists them, so a friend's challenge sent from the
website while Review, History, Settings, New game or another board showed
went unseen until the player went Home; Lichess shows a challenge on every
page, and a friend's waits only while its sender does. main.qml now notes,
from each incoming list, the invitations Home has not shown since they
came: one listed while Home shows, or in the list before, is not new, and
one that leaves the list is dropped. The top bar offers them as "New
challenge · View" ("2 new challenges · View" for more), and a tap opens
Home, which lists invitations first; opening Home ends the offer, as does
the account going. A real-time board still in play and New game waiting on
its own seek, challenge or link keep the player, as for an event's game;
the open board's own rematch offer shows on that board and is not offered;
an event's game, whose first move is timed, takes the bar first; the
unsaved-variations chip steps aside. New test file
frontend/tests/tst_away_challenge_shortcut.qml (25 tests, additive): 23
fail on round 342's main.qml, and removing any one of the 18 new guards
but one fails a test. That one, the bar's own "not on Home" check, could
not fail, as Home always empties the list, so it was taken out. The
stand-in gained INCOMING_AFTER, which holds Opp's challenge back that many
seconds and then sends it on the open event stream, as lila sends a
challenge made while the stream is open; one stand-in test was added
(additive). The stand-in suite passes 97 tests and 18 subtests. In the
emulator, on an rcc built from this frontend with the stand-in holding
Opp's challenge back 45 seconds, Settings showed the highlighted "New
challenge · View" in the bar once the challenge came on the event stream
and the backend read the list again; a tap opened Home with Opp's
invitation first and the offer gone; Settings then offered nothing; and
Accept opened Opp's game as White. Full suite: 4,812 of 4,812 passed on Qt
6.4.2 and on 6.12.1; qmllint is clean. The README's line on incoming
challenges names the offer. A stand-in run made beside the 6.12.1 suite
failed the berserk test once (White's clock read 79,999 for 80,000); it
fails so on round 342's stand-in too, as the side to move's clock is read
as the line is made, as lila's is, so the fix is to the test's exact
check, which waits for the owner as
docs/proposed-test-changes/standin-berserk-running-clock.patch.

Round 344 backtested the top bar's offers (rounds 341 and 343) with the
monkeys at 0438ce5 and a fresh harvest (90 types, 1,633 messages). The
stock monkey passed seeds 34401-34402 on Qt 6.12.1 and 34403-34406 on
6.4.2, 2,947-2,971 steps each; it tapped the offer 30 times, each opening
Home, and warned of nothing but the backend errors it injects. One tap
came just after Cancel on New game: New game's teardown withdraws an open
seek anyway, and the offer is hidden while New game waits, so it skips
nothing.

The touch monkey (the scratch copy that taps by finger; see Round 144)
then turned out to have been blind since round 321. Its model of where a
press lands counted any enabled pointer handler as taking the press, and
main.qml's `unaskedScreenGuard`, a `MovedPressGuard` over the whole
window, watches with three `PointHandler`s, which take only a passive grab
and let the press go on. So every control read as covered: in four seeds
all 421 Back taps and all 28 offer taps did, the taps went unchecked, and
no probe of a shown text reached its check. Round 342's touch run was as
blind, so its "no tap went undelivered" was unchecked. The stock monkey
has the same model and so the same blind spot; with a Back button that
takes no press (an empty `containmentMask`) it tapped it 59 times in 1,481
steps and passed. `docs/proposed-test-changes/monkey-point-handlers.patch`
leaves `PointHandler`s out of the model; patched, the monkey stopped on
that Back button's first tap, and on the unchanged app passed the same six
seeds (2,945-2,966 steps, 501 turns) with no warning. With round 148's
monkey patch as well, seeds 34401-34402 passed, and the two give the same
file in either order.

With the same change, the touch copy also had to count the moved-row
guards' voids, which drop a finger's press by design, and leave out the
screen refresh's tap blocker, which goes as the refresh ends (Round 220).
Seeds 34411-34412 on 6.12.1 and 34413-34414 on 6.4.2 then passed,
3,419-3,582 steps and 5,051 finger taps in all; 827 taps were truly
covered (a dialog's scrim, the result card's guard, the refresh blocker),
and all 27 taps not delivered were Qt 6.4's lost quick re-tap, each taken
on the retry. The guards voided 137 taps and 105 probes. Each voided tap
came within six steps of a change the reader did not make (a backend
message, a timer, a screen turn or a clock step), most on Settings after
an injected save failure had brought the notice and moved rows and the
page bar, and one run of six in the second after a screen turn, as rounds
214-216 meant. Round 220 counted one void in 8,892 taps; its copy is not
kept, so the difference cannot be traced.

A sent correspondence challenge that is declined simply leaves Home's Sent
list, with no reason shown. Lila sends no notice of a decline either: the
challenge drops from the challenger's list, so nothing changes.
TABLET_CHECKLIST.md has steps 33-35 for the offers.

Round 345 ran the touch copy wider at 3347e13, on seeds 34501-34504 (Qt
6.12.1) and 34505-34508 (6.4.2). Seven ran 4,588-4,722 steps and passed.
Seed 34502 stopped at step 815 with Review's Previous "shown but not
drawn" just after a turn to 1404x1872, and that was the monkey's fault. A
turn makes Review's move list restart its reveal, a Timer of interval 0
that takes the list back to the current move's page; the probe laid its
tap before that ran, and the reveal, running under the tap, put the list
on its first page, where Previous is disabled. A finger cannot land before
the event loop's next pass. A scratch test showed it on Qt 6.12.1 and
6.4.2 (the probe's tap found Previous disabled), and that one `wait(0)`
after the turn lets the reveal run first, while a current move deep in the
game leaves Previous enabled and the probe's tap takes it.
`monkey-point-handlers.patch` now has `turn()` wait so before it probes.
With both monkey patches the stock monkey passed seeds 34511-34512 on
6.12.1 and 34513-34516 on 6.4.2, 2,941-2,968 steps and 442 turns, with no
warning, and the Back button that takes no press still stopped it on its
first tap, at step 18.

With the wait, seeds 34521-34524 (6.12.1) and 34525-34528 (6.4.2)
followed. Seven ran 4,621-4,707 steps and 2,076-2,256 finger taps each and
passed; 34522 stopped at step 413 on Home's Previous, "tap not delivered"
at 2160x1620. The reply at step 412 had cut the list to one page, and the
page bar hid between the monkey choosing Previous and its tap. The stock
monkey's hidden-target patch (round 148) logs such a tap; the touch copy
lacked that branch and now has it. Seed 34508's one lost tap outside Qt
6.4's quick re-tap rule was the same, First page hiding as the tap landed.
Whether a card then stands under the finger was checked in a scratch test:
from the last page of 30 games, cut to 1-16 games on all six canvases, no
card lay where Previous had been and nothing opened, in 96 rows on each Qt
version; where two pages were left, Previous stayed in place and turned
the page. On 6.4.2 the 92 taps lost were all Qt 6.4's lost quick re-tap;
91 retries clicked, and the double-tap guard swallowed one. With the
branch, seed 34522 and 34531-34533 on 6.12.1 passed, 4,604-4,671 steps,
2,074-2,245 taps and 103-118 turns each, with no warning.

The suite's `test_aTapOnAControlReachesIt` in `tst_touch_bounds.qml` has
the same model of where a touch lands, and so has checked nothing since
round 321: every tap's first taker was the window-wide watch, which it
leaves out as a backdrop, being a quarter of the screen or more. A touch
area 40 px square laid over the Back button's middle passed all 74 rows on
Qt 6.12.1 and 6.4.2.
`docs/proposed-test-changes/touch-bounds-point-handlers.patch` leaves
`PointHandler`s out; patched, the 39 rows that show a Back button fail,
each naming that touch area, and the whole file passes 290 of 290 on both
versions against the app as it is, so no control lost its taps while the
check was blind. The patch waits for the owner, as the file judges the
work.

Round 346 backtested 35def4f and looked for other checks with round 345's
blind spot. Only the stock monkey's `takesPresses` and
`tst_touch_bounds.qml`'s tap check model where a touch lands, and both
have patches; `tst_unasked_home.qml` asks `childAt` only of Home's rows,
and `UiAudit.js` counts as touch targets only tap handlers, mouse areas,
buttons and text inputs, so the window-wide watch blinds neither. The UI
audit, run for the first time since the window-wide watch came in round
321, found nothing in its 51 states on Qt 6.4.2 and passed its 13
self-tests. Takeback races 1-60 passed 62 of 62 (663 s), with no warning
but the backend's own errors. The screen soak passed its 800 cycles on
6.4.2 (405 s, 123 to 132 MB) and on 6.12.1 (319 s, 123, then 137 to 138
MB). The chooser soak's 800 rounds passed on 6.4.2 in 276 s: from its
round-50 reading a kept chooser grew 11 MB (9 in round 296), and one made
each round none.

A scenario review of round 343's offer found an invitation it never made.
The opponent's rematch offer that comes while its board shows is that
board's to show, so the bar skipped it and counted it as known; once the
player left that board for Review or New game, or the board moved on to
another game, only Home showed it, though Lichess keeps it open on every
page and its sender waits. main.qml now keeps the ids the board took, and
as the selected game changes it offers in the bar those still listed and
neither being answered nor answered (an accepted one's game is the board
that follows). One Home listed meanwhile, or one gone from the list, is
not offered; a list replayed after one that left it out does not count it
twice; and a board that opens on the game of an offer that came away takes
that offer back from the bar. Eleven rows in
`tst_away_challenge_shortcut.qml` (additive) pin it: five fail on round
345's main.qml, and taking out any one of the ten new guards fails at
least one. The file passes 36 of 36 on Qt 6.4.2 and 6.12.1.

Round 347 ran both monkeys at 0674b30. The touch copy, with a fresh
harvest that round 346's new rows join (90 message types, 1,635 messages),
passed seeds 34601-34604 on Qt 6.12.1 and 34605-34608 on 6.4.2,
3,463-3,575 steps and 1,558-1,724 finger taps each. The stock monkey, with
both of its patches applied to a copy of the head and the harvest round
345 used, passed seeds 34611-34612 on 6.12.1 and 34613-34616 on 6.4.2,
2,935-2,969 steps each. The only warnings in the 14 runs were the app's
log lines for harvested backend errors ("Backend error: ..."), as in round
345. With the same STEPS, round 345's touch runs on the older harvest took
4,588-4,722 steps; besides round 346's change to main.qml, the harvest is
what changed.

Round 348 put round 346's change through the AppLoad emulator, with an rcc
built from the head's frontend, the real backend and the stand-in Lichess
(FEN with a mate in one, OPPONENT_REMATCH and GAMES=2). After the mate,
Opp's offer turned the card's Rematch into Accept rematch and the top bar
stayed clear. Review game then showed "New challenge · View", and View
opened Home with the offer listed ("Rematch · You play Black · 10+0 ·
Casual · From Position") and the bar gone; Settings then offered nothing,
and Accept on Home opened the next game as Black. An offer that came 10 s
after the end, with Review already open, showed in the bar there and on
History. With OPPONENT_REMATCH=3:6 Opp withdraws the offer with no event,
as on lila, so leaving the board still offered it, Home listed it, and
Accept said "This rematch offer is no longer available.", as Home did in
round 334. The app logged no warnings in the three runs.

Round 349 checked the owner patches and AppLoad upstream. Two patches no
longer applied, `standin-stockfish-name.patch` and
`test-only-app-code.patch`, as later changes had moved their context; both
were made again from a fuzzed apply at the head, with the same changed
lines. All eight now apply in sequence, and with all eight applied the 90
stand-in tests pass, the six test files the test-only patch touches pass
on Qt 6.4.2, and qmllint reports nothing. Upstream rm-appload's master is
still df974a6, but an open pull request there
(https://github.com/asivery/rm-appload/pull/84, "Run the listener's
teardown on the GUI thread (fixes #82)", 2026-11-06) makes the change
`docs/upstream/rm-appload-terminate-on-gui-thread.patch` makes: the socket
thread hands `terminate` to the GUI thread. It queues the call rather than
waiting on it, closes the pipe's read end in that call, and skips
`terminate` when the GUI thread has already ended the backend. It builds
against df974a6 with Qt 6.7.3; round 307's kill test was not run on it
here. With the app code still round 346's, the full suite passed 4,823 of
4,823 on Qt 6.8.3 (at 1c950b8) and on 6.9.3 (at e946868).

Round 350 ran the UI audit (`scripts/ui-audit.sh`) at 68108c9, its first
run since round 319, over the screens rounds 321 to 346 changed: no
findings in 51 states on Qt 6.4.2 or on 6.12.1, with its self-test firing
13 of 13 checks on planted defects both times.

Round 351 read lila's commits from 2026-11-21 to 2026-12-26 (e24fdcc) that
touch the routes the backend calls; none needs a change. The rate limit
rework of December 20 to 24 lets an account export its own games (History)
three at a time, eight if verified, where it allowed two; the 429 bodies
are worded as before, the public game stream keeps eight per address, and
the seek limit (one per account, "Please only run 1 request(s) at a time")
and the five-a-minute game creation limit are unchanged. Since b23a58e,
Board API moves against the computer no longer wait 500 ms, so the
computer's reply can reach the stream before the move's answer; the
backend's test
`stream_releases_only_the_pending_move_after_a_valid_board_change` plays
that order. A new challenge now takes a game ID no game holds (d7b4145),
still the challenge's own; `/api/stream/game` carries chat lines only when
asked with `withChat` (f5e4ae0), which the backend doesn't; `abortedBy` in
exported games is a field the backend's parsers pass over. `cargo audit`
found nothing in `Cargo.lock` with the RustSec database at its head,
unchanged since 2026-12-24 (1,691 advisories). AppLoad upstream is as
round 349 found it: master df974a6, newest tag v0.6.0 (older than master),
and no pull request after 89.

Round 352 played the order lila's b23a58e allows in the AppLoad emulator
(Qt 6.7.3 with our AppLoad patch, the real backend, and an rcc built at
de0a33a, byte for byte round 348's). With `REPLY_AFTER=0` and
`OPPONENT_MOVES=e7e5,b8c6,g8f6,f8c5,e8g8`, the stand-in pushed each reply
as soon as it had answered the move: 1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3
Bc5 5. O-O O-O all reached the board, with Black's castling marked as the
last move, "Your move" shown and no notice left. Run again with
`MOVE_FAILS=lost,gateway`, the first move's answer was lost and the second
was answered 504; each was played a second later with the reply right
behind it on the stream, and the game ended in the same position with
nothing left waiting. The app logged only the two distance-field glyph
warnings noted above.

Round 353 made the same order a computer game's, as b23a58e has it on
lila: with `NO_GAME=1 REPLY_AFTER=0`, New game's Play the computer at
strength 3, Black, started a game whose Stockfish answered each move at
once (its moves scripted with `OPPONENT_MOVES`). The board opened on 1. e4
already played and marked, with "Your move"; 1... e5 2. Nf3 Nc6 3. Bc4 Nf6
4. d3 Bc5 5. O-O O-O 6. Be3 all reached it, the flipped board marking each
last move, and nothing was left waiting. (The game ran on the stand-in's
CLOCK, 10+0, though 3+0 was asked: its notes say it plays every game on
CLOCK.)

Round 354 ran the backend battery at head, its code unchanged since
87b378c (Rust 1.97): with `transport,test-endpoint` 658 library tests pass
(6 ignored) and so does the router harness; plain `cargo test` passes 532
(5 ignored); clippy with `-D warnings` is clean both ways, and the device
build's `transport,production` checks. lila has no commit after e24fdcc.
Reading its limiter rework again (199482d8, 6b1f17e) found one backend
text that is now wrong: when every game download the account may run is in
use, History says "Lichess runs two game downloads at a time per account,
and two are running. Try again shortly.", but lila now runs three for an
account, eight if verified, counted by the account alone (before, an
address was counted too). The backend knows the refusal by its start,
"Please only run ", so it still catches it at any count; only the words
are wrong. Only History's read gets this refusal: round 197 tried the text
in the board's review error as the longest the backend sends, but no
review request can return it.
`docs/proposed-backend-changes/download-limit-wording.patch` words it
"This account runs as many game downloads as Lichess allows. Try again
shortly.", true at any count, brings the backend comments on lila's old
limits up to date, and has the router scenario that pinned the old text's
start read the new one; with it the battery passes as above. The backend
is the owner's, so the patch waits for them.

Round 355 held the account event stream against lila's limit on it:
`Limiters.eventStream` lets one account open `/api/stream/event` 30 times
in 10 minutes from an app (`api.stream.event.api`), across every app it
signs in to, and refuses the next with 429 "Please don't poll this
endpoint, it is intended to be streamed" and no Retry-After. lila's
`RateLimit` counts from the window's first request and charges no refusal,
so an account over it is shut out until 10 minutes after that first
request. A scratch copy of the stand-in with that limiter, and with the
event stream ended by Lichess, ran the packaged app (real backend, AppLoad
emulator) on Home for 11 minutes each way. With every stream ended as soon
as it opened, the backend opened it at 0, 1, 3, 7, 15 and 31 s and every
30 s after: 24 in lila's first window, none refused. With every stream
ended 31 s in, its quiet lines making the backoff start over, it opened
one every 32 s: 19 in the window, none refused. So the backend alone stays
under the limit whatever Lichess does to the stream; only another app
opening the same account's stream, or a tablet woken again and again while
Lichess ends each stream at once (a wake starts the backoff over), can use
it up. With the limit cut to 3 in 120 s, the backend waited its minute
after each 429 (refused at 7 and 67 s, uncharged), opened the stream again
at 127 s once the window was over, and a challenge Opp sent after that
came to Home (Accept and Decline). The top bar kept its filled dot
throughout, rightly: Lichess answered every other read. The app logs held
only the two known glyph warnings.

Round 356 counted the app's reads of the account profile against lila's
limit on them: `Limiters.apiMe` lets an account read `GET /api/account` 30
times in 5 minutes and refuses the next with 429 "Please don't poll this
endpoint" and no Retry-After, counted from the window's first read. The
backend's sign-in check reads it, and so did every full Home read, for the
ratings. In the packaged app (real backend, AppLoad emulator, a scratch
stand-in with that limiter), start-up made 2 reads and each return to Home
one more: 10 round trips to History made 10, 5 to Settings made 5. 32
quick round trips to History (1.5 s each way) used the 30 by 102 s. The
31st was refused; Home kept its last ratings under "Lichess is limiting
rating requests. Trying again shortly. Showing the last loaded ratings."
and the backend held further reads for its minute. An app restart inside
the window then stopped at "Lichess limited sign-in requests." until
lila's window was over; Try again then signed in. Home's openings now read
the ratings at most 10 times in 5 minutes
(`HomeReadState.openingRatingsReads`); past that an opening reads the
games alone and keeps the ratings last read, unless none are shown, their
read failed or a rated finish is due. Refresh all still reads them. The
games list (`Account.apiNowPlaying`) and the challenge list
(`Challenge.apiList`) an opening still reads have no limiter in lila. With
the fix the same 32 round trips made 11 reads, none refused, a restart
inside the window signed in straight to Home (13), and Refresh all made
the 14th. tst_home_return.qml gains
`test_quickReturnsKeepWithinLilasProfileReads` (an added test; it fails on
the round 355 Home). The full suite passes on Qt 6.4.2 and 6.12.1 (4,824
tests), qmllint is clean, and the app logs held only the two known glyph
warnings.

Round 357 read lila's other limits on starting a game. `setupPost` lets an
IP post 5 real-time seeks or computer games (`/api/board/seek`,
`/api/challenge/ai`) a minute; `setupBotAi`'s 20 a day charges BOT
accounts only, and correspondence seeks are outside both. lila also
refuses a board seek whose chosen side (New game offers one only for
real-time seeks) goes against the account's colour balance
(`BoardApiHookStream.mustPlayAsColor`: `colorIt` past 2 either way, about
three games more as one side) with 400 "You must also play some games as
Black" (the side as scalachess's `Color` enum prints it, capitalised;
round 359). New game showed that sentence as it came, with no way on, and
keeps the chosen side for the next try. It now says "Lichess asks you to
play some games as Black too. Choose Black or Random.", and the notice
goes once Black or Random is chosen. A scratch copy of the stand-in that
refuses a seek against `MUST_PLAY_AS` ran it in the emulator (packaged
app, real backend): White was refused with that line, Random cleared it,
and Find an opponent then posted the seek and the board opened.
tst_seek_screen.qml gains `test_colorBalanceRefusalNamesTheWayOn` (an
added test; it fails on the round 356 New game). The full suite passes on
Qt 6.4.2 (4,825 tests), qmllint is clean, and the app log held only the
two known glyph warnings.

Round 358 traced the one failure in round 357's full suite on Qt 6.12.1,
`tst_double_tap.qml`'s `test_aLostSyncIsDroppedWhileTapsComeQuickly`,
which passed 5 of 5 runs alone and three whole-file runs. The test taps
Settings on Home, then presses on History's spot 150 ms of event time
after the release. The guard swallows a press made before the first tap's
answer was drawn, on the screen that answer opened, so the test holds only
while Settings draws within 150 ms of the tap. Run alone with the QML disk
cache off (`QML_DISABLE_DISK_CACHE=1`), Settings drew 219 ms after the
tap, and the test failed 4 of 4 runs on 6.12.1 and 6.4.2. The guard does
what it should there: the press really came before the answer. The test is
the owner's, so the change waits as
`docs/proposed-test-changes/double-tap-drawn-gap.patch`: it dates the
second press 150 ms after the measured draw. Patched, the same 4 runs
passed, the whole file passed on both versions, and a guard that counts
presses up to a second after the draw as made before it still fails the
patched test, on "not swallowed". Each of the file's 46 test functions,
run alone with the cache off on 6.12.1, passed but this one, and no other
test file drives the guard with set event times.

Round 359 checked lila's recent commits and Board API routes against the
app. Every Board API command is already called by the backend, and the new
commits are internal (logging, user API limits, `abortedBy` in the export
JSON, which the backend's parser ignores). Two refusals needed work. lila
writes round 357's side as scalachess's `Color` enum prints it,
capitalised ("You must also play some games as Black"); the app's match is
case-blind, and tst_seek_screen.qml's
`test_colorBalanceRefusalNamesTheWayOn` now sends that text too (a mutant
without the case-blind flag fails it; the test as it stood passed against
it). lila also refuses a correspondence seek while the account plays as
many games as it allows (`Processor.createSeekIfAllowed`, `maxPlaying`,
200 today) with 400 "Already playing too many games". New game and Home's
"Seek not posted" notice showed those bare words; both now say "This
account is playing as many games as Lichess allows. Finish one first."
(`SeekMemory.seekRefusalText`, no count named). And the colour notice now
also goes once the seek is by days, where Lichess picks the side, and does
not come back with a real-time clock. Added tests (each fails on the round
358 UI): tst_seek_screen.qml's `test_aSeekRefusedForTooManyGamesSaysWhy`
and `test_colorRefusalGoesWithADaysSeek`, and
tst_app_message_routing.qml's
`test_aSeekRefusedForTooManyGamesAfterLeavingNewGameSaysWhyOnHome`. A
scratch stand-in that refuses with lila's texts (`MUST_PLAY_AS`,
`TOO_MANY_GAMES`) ran it in the emulator (packaged app, real backend):
White was refused with the new line, Days cleared it, and the days seek
was refused with the too-many-games line. The app log held only the two
known glyph warnings.

Round 360 read the rest of lila's refusals of a challenge to a player
(`Challenge.apiCreate`, `ChallengeGranter`, `ChallengeApi.accept`). All
but one are sentences the player can act on ("NAME does not accept
challenges.", "Your Rapid rating is too far from NAME.", "You cannot
challenge yourself"), and New game shows them as they come. The one in
bare words is a name with no enabled account behind it, none or a closed
one: 400 "No such user: NAME", which the backend passes on as it does any
4xx reason. New game now says "Lichess has no active account named NAME.
Check the username." (`SeekMemory.challengeRefusalText`) and keeps the
name in its field to correct; a challenge's failure shows only on New
game, so Home has no copy of it. tst_seek_screen.qml gains
`test_aChallengeToAnUnknownNameSaysWhy` (an added test, which also checks
that another refusal stays Lichess's own; it fails on the round 359 New
game). A scratch stand-in that refuses a challenge to a name in
`UNKNOWN_USERS` as lila does ran it in the emulator (packaged app, real
backend): the challenge to that name was refused with the new line and the
name stayed in the field. The app log held only the two known glyph
warnings.

Round 361 read lila's Board API refusals of a game action (`PlayApi`,
`BotPlayer`). All are sentences the board can show as they come ("This
game can no longer be aborted", "This is not the time to claim draw")
except Berserk's: 400 "Cannot berserk", whatever the cause. The backend
already offers Berserk only where lila's `Game.berserkable` and the
arena's own rule would allow it, so the usual cause is an opponent's reply
that crossed the request, after which both players have moved. The board
now says "Too late to Berserk: both players have moved." when its moves
show that, and "Lichess didn't allow Berserk in this game." otherwise
(`gameActionRefusalText`); any other refusal keeps Lichess's words.
tst_app_message_routing.qml gains `test_aBerserkRefusedSaysWhy` (two rows)
and `test_anotherRefusedActionKeepsLichessWords` (added tests; the first
fails on the round 360 board). A scratch stand-in that holds a Berserk
request in flight for `BERSERK_IN_FLIGHT` seconds before lila's check ran
it in the emulator (packaged app, real backend, an arena game, Opp
replying after 6 s): Confirm Berserk showed "Working…", Opp's reply
landed, the stand-in answered "Cannot berserk" and the board said it was
too late. A first try in which the stand-in dropped the request showed
"The connection to Lichess failed. Try again.", gone with the next
position as a notice bound to it is. The app log held only the two known
glyph warnings.

Round 362 read lila's other refusal of a Board API seek:
`Setup.boardApiHook` runs inside `NoPlaybanOrCurrent`, whose
`NoCurrentGame` answers 403 "You are already playing NAME" while the
account has a game with a clock against a person that is on its move or
was moved in the last 15 s (`isMyTurnOrJustMoved`), NAME being `Namer`'s
(a title before the name, "Anon." for no account). The backend passes it
through with the sign-in kept (appload_router's
`a_playban_refuses_the_seek_and_keeps_the_sign_in`), and New game and Home
showed it bare. `SeekMemory.seekRefusalText` now says "Lichess won't pair
you while your game against NAME is going on. Finish it first." ("an
anonymous player" for "Anon."). tst_seek_screen.qml gains
`test_aSeekRefusedForAGameInProgressSaysWhy` (a titled real-time row and
an anonymous Days row, each fitting the three-line error) and
tst_app_message_routing.qml
`test_aSeekRefusedForAGameInProgressAfterLeavingNewGameSaysWhyOnHome`
(added tests; both fail on the round 361 UI). A scratch stand-in that
answers seeks with lila's 403 (`ALREADY_PLAYING`) ran it in the emulator
(packaged app, real backend, a Rapid game on the account's move): Find an
opponent showed the sentence under the action, naming "GM Opp". The app
log held only its usual start lines.

Round 363 read how lila answers a Board API move. `BotPlayer` refuses one
out of turn in a sentence ("Not your turn, or game already over"), but a
move that passes that check and then loses a race in the round actor (the
game ended, or the turn passed, as it went) is refused in its log's words,
naming the game: `GameIsFinishedError`'s "game abcd1234 is finished" and
`MovePlayer`'s "abcd1234/white game is aborted", "abcd1234/white not your
turn" and "abcd1234/white move refused for some reason" (`Pov` prints as
`gameId/colour`). The backend passes them through, and the board showed
them after "Move rejected: " until the next position.
`BoardScreen.moveRefusalText` now says "The game is over.", "The game was
aborted.", "Not your turn." and "Lichess gave no reason."; any other
reason keeps Lichess's words. tst_app_message_routing.qml gains
`test_aMoveRefusedInLichessLogWordsSaysWhatTheyMean` (five rows, the last
a Lichess sentence kept as it came; an added test whose four other rows
fail on the round 362 board). A scratch stand-in that refuses the first
move with chosen words (`MOVE_REFUSED_WITH`) ran it in the emulator: e4
came back with "Move rejected: Not your turn.", e4 again was played and
answered, and the notice went with the next position; a second run showed
"Move rejected: The game is over.". The app logs held only the two known
glyph warnings.

Round 364 followed lila's `RoundGame.cannotLose`: a player whose opponent
cannot mate them (scalachess `InsufficientMatingMaterial` on the
opponent's colour, whoever is to move) who resigns, or asks for a draw
lila would let them offer, ends the game as `insufficientMaterialClaim`, a
draw (`RoundAsyncActor`'s Resign, `Drawer.yes` after the threefold and
accepted-offer cases). The board offered "Offer draw" and "Resign" there
as usual, and the game ended as a draw either way.
`BoardScreen.lacksMatingMaterial` reads the rule off the last position
Lichess confirmed (`liveFen`): a lone king, king and one knight against
king and queens only, or king and bishops while the board has no bishops
on both colours and the other side no knight or pawn. It agreed with
python-chess's `has_insufficient_material`, the same rule, on all 40,000
colour checks of 20,000 random sparse positions. Where
`opponentCannotMate` holds, the draw action reads "Claim a draw"
(critical, confirmed as a claim, the same request), and a note under
Resign says "Your opponent can't checkmate you, so claiming a draw or
resigning ends the game in a draw." ("... so resigning ends ..." where
Lichess takes no draw request). tst_board_prompts.qml gains
`test_drawAndResignSayLichessDrawsWhenTheOpponentCannotMate` (eight
positions, four of each kind, the claim's request and the resign-only
note; an added test, failing in every row on the round 363 board). The
backend needs no change: it takes the result from the stream. A scratch
stand-in that draws as lila does here ran it in the emulator from king and
queen against king: Game actions showed the claim and the note, and both
the claim and Resign ended the game with "Draw claimed: insufficient
material". The app logs held only the two known glyph warnings.

Round 365 backtested round 364 and read lila's changes that touch play
since 2026-11-21. The stock monkey (`scripts/monkey.sh`) ran at 8cef099
with a fresh harvest of 1,645 replies of 90 types, round 364's positions
among them. Seeds 3651–3654 on Qt 6.12.1 and 3655–3658 on 6.4.2 each took
about 2,960 steps and passed, with no binding loop and no script error.
None of lila's changes needs a change in the app: `abortedBy` in game JSON
(History never lists an aborted game, as lila's user export keeps finished
games only, status Mate or later), spectator chat in `/api/stream/game`
(unused), request limits by account or address for user APIs (the app
reads only `/api/users/status`, unchanged), a Board API move against
Stockfish no longer held 500 ms, and the concurrency limiters' refactor,
whose refusal still reads "Please only run N request(s) at a time".
`cannotLose` is used only by `Drawer.yes` and Resign, and the backend
refuses variant games, so the standard rule of round 364 is the only one
the board meets. The README's backtest list now says that an account
already running as many downloads as Lichess allows is no rate limit,
where it said two downloads, which lila 199482d8 raised to three (eight if
verified).

Round 366 took round 364 the other way round: a claim on an opponent who
left, made by a player who can't checkmate. lila's ResignForce then
finishes the game with no winner when the claimer's own material is
insufficient (`rageQuit` with the winner dropped by
`opponentHasInsufficientMaterial`, the claimer being the position's
opponent, since `mightClaimWin` needs the other side on move), and
`BotPlayer.claimVictory` answers 400 "You cannot claim victory in this
game" though the game has ended. The board said "Claim victory" and
"Opponent left · you can claim victory" regardless. With
`cannotMateOpponent` (the same rule as round 364, for the player's own
side) the button reads "Claim a draw", the status line "Opponent left ·
you can claim a draw", the actions button "Claim draw", and a note under
the button says Lichess scores the claim as a draw. The button then sends
the draw claim, which ends the game the same way (`DrawForce`, also
`rageQuit` with no winner) and is answered as done, and the separate Claim
draw confirmation goes. Where the game takes no draw claim (noEarlyDraw
before ply 60) it sends the win claim as before, and Lichess's refusal,
which the backend reads as the opponent being back, reads "Lichess gives
no win here: you can't checkmate with the pieces you have left.", true
whether the opponent came back or the game ended; a drawn end then
replaces it, as an end clears any notice. Two tests in
`tst_board_prompts.qml` (additions only) cover 7 positions and both
refusal cases; 8 of the 9 rows fail on round 365's board (the ninth keeps
Lichess's words for a player who can mate), and the positions agree with
python-chess. In the AppLoad emulator, with the stand-in leaving after a
lone king's first move, the board showed the draw wording and note; the
claim went as `claim-draw` and the board showed "Draw · Black left the
game". With noEarlyDraw it went as `claim-victory`, the stand-in finished
the game drawn and refused the claim, and the board showed the same
result. The stand-in sends a departure while the game can still be aborted
(its `claimable` leaves the abort window aside), which lila does not: its
round tick sends one only while `forceResignableNow` holds.

Round 367 backtested round 366. The stock monkey (`scripts/monkey.sh`) ran
at a04f09e with a fresh harvest of 1,646 replies of 90 types, among them
round 366's departures and its noEarlyDraw position. Seeds 3671–3674 on Qt
6.12.1 and 3675–3678 on 6.4.2 each took about 2,960 steps and passed, with
no binding loop and no script error. History already words the game round
366 ends, a `timeout` with no winner, as a draw that says who left (the
backend's history rows and their tests), and a flag that falls on a player
without mating material is worded from Lichess's result, not by the board.

Round 368 read lila's other drawn endings against the board. The backend
names a draw's cause in `Game.drawReason`'s order (insufficient material,
fifty moves, threefold, agreement), as lila's game page does; it knows
`insufficientMaterialClaim`; it keeps lila's twenty plies between a
player's draw offers (`playerHasOfferedDrawRecently`) and forces past
noGiveTime as `Round.apiAddTime` does; and a drawn `timeout` reads "Draw ·
Black left the game", lila's "Black left the game • Draw". lila ends a
threefold position by itself for a player with "auto threefold" on, its
default, so the board's "Claim threefold repetition" shows only where
neither player has it. None of that needed a change. No layout probe
opened Game actions with an opponent who left: `tst_text_bounds.qml` and
`tst_touch_bounds.qml` open it with the opponent present, so the claim
button, the "Claim draw" row and round 366's note were never measured. A
scratch copy of both files with three such states (a claim the player can
win, one that draws, and one still counting down) passed every row on all
six canvases, on paper and in dark mode. A note set not to wrap, 479 px
past its width, failed them and passed every current test, round 366's own
included, which checks only that the note is not elided; a claim button 60
px high failed the finger-width rows alone. Adding those states to the two
files was refused here, so they wait as
`docs/proposed-test-changes/departure-claim-layout.patch`. It only adds
lines and applies with `touch-bounds-point-handlers.patch` in either order
to the same file, and the patched files pass whole on Qt 6.4.2 and 6.12.1
(597 and 314 rows).

Round 369 opened Game actions in the states no layout probe reached: the
opponent's offers, your own offers, Abort and Berserk before the first
move, a threefold claim, an opponent who can't checkmate, a challenge with
no abort, everything offered at once, a finished game with Rematch and New
opponent, and a correspondence game. On all six canvases, on paper and in
dark mode, no text was cut, drawn over another, too pale or under the
caption size, and no control was outlined too faintly, reached past its
ancestor, missed a tap or was narrower than a finger, so the app needed no
change. The gap was in the tests: the whole suite still passed, 4,857 of
4,857 on Qt 6.4.2, with round 364's note and the no-abort note set not to
wrap, "Draw offer sent" in a grey that reads 1.92:1, and the
decline-takeback, cancel-takeback, Rematch and Explore position buttons 60
px high. A run with round 368's two changes in (its note unwrapped, its
claim button 60 px high) passed whole too, as that round's patch notes
say. The nine states wait as
`docs/proposed-test-changes/game-actions-layout.patch`, whose rows fail
each of the seven changes, naming it, and pass on the app as it is. It
applies with the two other patches to the probe files in every order, to
the same files, which pass whole on Qt 6.4.2 and 6.12.1 (741 and 422
rows).

Full suite with round 366: 4,857 passed on Qt 6.4.2 and on 6.12.1;
qmllint, with the settings under "Run locally", reports nothing.

## Run locally

The AppLoad backend requires Linux `AF_UNIX SOCK_SEQPACKET`, so macOS development
uses the Docker PC emulator.

Prerequisites:

- Docker;
- `rm-appload` and `xovi` clones beside this repository, or `APPLOAD_HOST` and
  `XOVI_HOST` pointing to them;
- a Lichess personal access token with the scopes printed by
  `scripts/connect-lichess.sh`.

```bash
./scripts/connect-lichess.sh lip_your_token
```

That validates the token, writes the gitignored `.lichess-token`, and runs the
emulator. Later runs can use:

```bash
./scripts/run-local.sh
```

Open `http://localhost:6080/vnc.html`. The default container name is
`remarkable-lichess-local`. Its persistent volume is
`remarkable-lichess-local-config`, with app data at
`/var/lib/remarkable-lichess/config` inside the container. A custom `NAME`
has a separate config volume. The launcher copies data from the old
`/tmp/remarkable-lichess-config` before replacing a legacy container.
A copy failure or conflicting saved configuration keeps the old container
available for recovery.

The `.lichess-token` file seeds a new configuration. Run
`./scripts/connect-lichess.sh` or pass `LICHESS_TOKEN` explicitly to the launcher
to replace the token in an existing configuration. A short-lived container reads
the token from standard input and writes it to the private config volume.
The main emulator mounts the app's `backend/` and `frontend/` directories
read-only. The checkout root stays on the host. Cargo and RCC output go to the
emulator's build volume. [README instructions](../README.md#run-locally)
AppLoad itself is built by `docker/local-pc/build-appload.sh` from an
update-only copy in that volume, so the clone is never edited. The copy
makes two of AppLoad's lines safe for the image's Qt 6.4:
`QQuickItem::setFocusPolicy` (Qt 6.7) is guarded by a version check, and the
launcher's `for…of` over `library.applications` becomes an index loop.
Without the second change, launching the app by name stops on a `TypeError`.
Each change applies only while the original line is there, and a rebuild
with nothing new compiles nothing.
One input difference from the tablet: on Qt 6.4 a second finger tap within
the double-tap time (400 ms) on a MouseArea that took the first is lost
(Round 144), so a quick double tap on a stepper or Next counts once in
the emulator. Qt 6.5 and later click both, as the tablet will.

For a quick frontend-only redeploy into an already running emulator:

```bash
docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess/frontend &&
   /usr/lib/qt6/libexec/rcc --binary -o /tmp/remarkable-lichess-resources.rcc application.qrc &&
   install -m 0644 /tmp/remarkable-lichess-resources.rcc /workspace/rm-appload/applications_root/remarkable-lichess/resources.rcc &&
   pkill -x appload'
```

AppLoad restarts automatically. Loose QML edits are not loaded; rebuild the RCC.

## Validate changes

Backend:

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
- Playing: a game to mate and its rematch, moves refused on the tablet, a move
  posted just before a sleep (its outcome unknown at the wake, then settled by
  the board), castling, a correspondence promotion and a gift that restarts
  the opponent's day (the board says how long until it is offered, and a board
  asked for once that wait passes offers it), a game against Stockfish (a lost
  answer to its creation, a reply cut off mid-body included, settled by the
  account stream's announcement of a game the player has not moved in, never
  by a second game, and a game found once the request is left aborted, and a
  lost correspondence seek is not posted again; a move and a takeback never
  post together, and a move waits until the board shows an answered takeback,
  or one whose answer was lost), draw offers (one made after a move whose own
  game-stream line Lichess dropped still shows), takebacks that follow the
  account's preference (read again after a failed read, at once if the account
  stream comes back meanwhile, so one failure does not cost a rated board its
  takebacks for the whole sign-in, and whenever the account stream is back
  after an outage, as after every wake, so a preference changed on Lichess
  reaches a sign-in kept for weeks; settings are seeded from the first read
  only, and a first sign-in whose read got no answer before the tablet stopped
  is seeded at the next start from the saved token), abort, time gifts (one
  refused for want of the token's challenge:write scope) and a second action
  while one posts, resigning, an arena berserk and an arena without one (read
  once per arena, also when the board opens, as the account stream may never
  announce the game), a Swiss game's mandatory rules and the clock Lichess
  starts at its missed first-move deadline, a clock started with no frame by a
  bulk pairing or an organizer (read from the playing list on the account's
  turn, against the clock Lichess holds, so a 0+N clock and time added before
  the start count), a board opened before the account stream announces its
  game taking the event or seek that paired it from Home's read of the playing
  list too, as lila keeps only the last 32 announcements of the connect burst,
  a challenge's own rules (read from Lichess's game stream for a board no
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
  read takes the first read after the end as already shown), so a line
  said as it closed or while it was down still shows, and a failed read is
  tried again at the next, and after a 429 every preset is held on the tablet
  for the wait, which the refusal names, then posts again) and a claimed win
  (sent a second after a countdown of 0, which Lichess rounds down, and a
  claim refused once the opponent is back), leaving a board (a rested draw
  offer stays rested on return), switching between two games, a Chess960 game
  that offers and posts castling as king-takes-rook, even from e1, and whose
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
  drops (withdrawn, as lila may not notice for 10 s), a rate-limited move, a
  move whose answer is lost to a timeout or to a gateway 504 (the next waits
  for the game stream to show the board, its next line even a keepalive,
  however long that takes), a move while the account's own takeback stands and
  the game stream is down (it waits until the board shows whether the takeback
  was accepted), replies that overtake a slow move or resignation, garbled
  stream lines, a move in a board frame not read (the stream is opened again),
  a move or offer still on its way when the board is left, the screen reloads,
  the app closes, or the account signs out or switches (it still reaches
  Lichess, with the token revoked at sign-out only once it is answered, holds
  the next move or takeback on that game until Lichess shows it, and a board
  opened again learns its answer, even one that landed with no board open: a
  declined draw (only while the board shows the offer it answered, so a later
  offer still shows), a berserk, a gift Lichess refused), an unknown ending,
  Home (a full list of Lichess's 50 games says more may be on Lichess, and how
  many on the player's move it left out) and game-stream outages that are
  waited out, an account-stream outage, a limit on that stream that holds only
  its own account, and a token revoked while it reconnects or before a move or
  any other request, an aborted game Lichess has since removed, a game or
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
  withdrawn says so), a token without challenge permission (rematch offers
  still listed from the stream, after a reload too, and dropped after Lichess
  forgets them), real-time and correspondence seeks (a real-time one
  cancelled, or left unended, is withdrawn at once with DELETE
  /api/board/seek, which a pool could otherwise still pair until lila noticed
  the hang-up, and the next waits for that cancel, which withdraws any seek of
  the account, and is not posted if left while it waits; a sign-out or switch
  revokes the old token once its own withdrawals are answered, not held by a
  seek the next sign-in opens), and game creation that waits out maintenance
  and rate limits (counting the time the tablet slept), even across a reload
  or answered after a sign-out (a challenge's limit is its account's own, and
  a correspondence seek is outside the real-time seek limit), and a seek
  refused for a playban, shown in Lichess's words, or for a game on (New game
  names the opponent and says to finish that game first), both with the
  sign-in kept, or for a seek still open from another app, or the tablet's own
  just cancelled one Lichess is still closing (lila's one seek per account, a
  429 that holds neither the next seek nor a computer game).
- History and review: history paging and filters (a filtered page lila cut a
  row short goes on to older games), a game drawn on time named from its final
  position and one drawn by repetition from its moves, a provisional opponent
  rating, a game Lichess no longer has, a page or a game too large to send,
  PGN export, failed and rate-limited loads (two downloads already running for
  the account is no rate limit), cancelled loads, review with Lichess's
  suggested lines and both players' summaries, cloud evaluations, a full
  evaluation queue and one dropped when another review replaces it, a
  set-position review proven by the board or kept for it, the opening explorer
  (a Chess960 review looks its positions up in the Lichess database, as
  Masters has no Chess960 games) and saved variations (a damaged file, or
  other replays' branches that leave no room, kept aside under another name,
  and lines larger than the tablet's AppLoad socket can send, neither saved
  nor sent).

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

A scenario that times out prints the backend's log and the mock's requests.
Races in the HTTP stack show up only under load, so after touching the client
or the router, run several copies of the scenario binary at once (from
`backend/`, after the `cargo test` above); none should fail:

```bash
bin=$(ls -t target/debug/deps/appload_router-* | grep -v '\.d$' | head -1)
for copy in 1 2 3 4 5; do (for run in $(seq 30); do "$bin" >/dev/null 2>&1 || echo "copy $copy run $run failed"; done) & done; wait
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

If the host toolchain has no Clippy component, run the same Clippy command
inside `remarkable-lichess-local`.

QML, using the running emulator's Qt installation:

```bash
docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess &&
   /usr/lib/qt6/bin/qmllint --import disable --type disable --property disable \
   --unqualified disable --unused-imports disable --deprecated disable \
   --signal disable --required disable --alias disable frontend/ui/*.qml'
```

Shared QML interaction tests:

```bash
docker exec remarkable-lichess-local sh -lc \
  'cd /workspace/remarkable-lichess &&
   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner \
   -input frontend/tests -import frontend/ui -import frontend/tests/imports'
```

Prefer `scripts/qml-tests.sh`: it runs the same suite and also fails on a
script error (ReferenceError, TypeError, ...), a binding loop or a failed
assignment. qmltestrunner only prints those, and a handler that reads a
variable that was removed leaves every test passing (it happened while
the dead `GameOver` handling was taken out). Arguments go to qmltestrunner;
`QMLTESTRUNNER` picks another runner, such as the `run` that
`scripts/newer-qt-tests.sh` leaves in its work folder
(`QMLTESTRUNNER=/tmp/qt-wheel-6.12.1/run scripts/qml-tests.sh`).

`tst_real_game_replay.qml` replays seven real Lichess games from
`frontend/tests/RealGames.js` through the live board, its history view and
Review, and compares each position's marks with python-chess's reading of it.
Four games Lichess analysed check that Review counts each player's
inaccuracies, mistakes and blunders as Lichess did, and jumps to each one.
The expected values are stored in the file, so running it needs no
python-chess. If it is ever regenerated, take the values from python-chess,
never from the app's own output.

Random play, outside the suite (slow, and seeded rather than fixed):

```bash
STEPS=3000 ./scripts/monkey.sh 1 2 3 4
```

`frontend/stress/tst_monkey.qml` taps visible controls, answers the app's
requests with replies harvested from the QML suite's own backend messages,
injects messages, navigates, turns the screen between the Move, Paper Pro and
reMarkable 2 canvases (upright or on a folio), and lets time pass (timers
fire, the wall clock moves on or back). The script harvests once into its scratch directory
(`FRESH=1` again after protocol changes). Of each message type it keeps one of
each shape (the fields filled, and the paired event), then others at random up
to 40, so rare boards such as a Swiss deadline stay in. It runs the seeds in
parallel and fails on any exception or warning other than the app's log of an
injected backend error. Each tap on a control that nothing covers must reach
it, after the layouts a frame would run first; one that does not names the
row a positioner left culled and ends the run. After each turn it also lays a
throwaway touch area over up to six shown, uncovered texts and QR codes, since
a culled row is drawn nowhere and passes touches by; one the tap misses ends
the run the same way. The touch area covers only the part of the text inside
every ancestor, where Qt 6.11 and later deliver touches (see Newer Qt below).
After each step, once their layouts have run, no shown, enabled touch area
may reach past an ancestor where it shows; one that does ends the run with
the ancestor and the overhang. Only Qt 6.9 and later cull, and only 6.11 and
later drop touches past an ancestor, so run a few seeds with a newer Qt as the
next section describes. A failing seed replays exactly with the same seed,
`STEPS` and harvest; turn what it finds into a test in `frontend/tests`.

Move and takeback races, also outside the suite:

```bash
./scripts/takeback-race.sh 1 60
OFFER=0.55 BOOST=4 ./scripts/takeback-race.sh 61 120
```

`frontend/stress/tst_takeback_race.qml` plays the real board against a model
of Lichess (plies, both players' offers, stream frames, a computer or a human
opponent) and of the backend's hold rules: one move and one board action at a
time, the takeback echo wait, the lost-move wait, and `position_id`, renewed
only when the moves change. Random steps interleave your moves, premoves and
takeback taps with Lichess's answers (some refused, some lost), the
opponent's moves and offers, stream drops and time. Waits are a tenth of the
app's on both sides. A seed fails when:
- the app sends anything the backend would refuse by a hold rule;
- it answers an offer Lichess already took;
- it sends a move while holding moves;
- once all is answered, the board is out of step, held, or cannot move or
  offer;
- it accepts a proposal our move declined once the board had that move.

Its Lichess follows lila: a move's frame keeps both flags, then the mover's
opponent's proposal goes in a decline frame of its own (`MovePlayer`,
`Takebacker.no`), and an accept goes back to where the proposal named
(`Takebacker.acceptedPlies`), more than two plies when moves came after it.

It found the backend holding a move after a takeback that the board had
shown before its answer arrived (fixed in `takeback_ask`), and a takeback the
board never showed holding moves again at every later stream drop (now its
record goes once its wait has passed with the stream up). With lila's move
rule it also catches the backend showing the opponent's proposal our move had
declined (fixed by `lapsed_takeback_offer`) and takeback asks going while a
lost move might have been played (now held on both sides): with either fix
undone, seeds fail within the first dozen. An accept that crosses
the opponent's withdrawal, or a lost move's frame later than the backend
waits, makes Lichess propose your own takeback (lila Takebacker has one
"yes" endpoint). That is a protocol race, counted as
`race_acceptCrossedWithdrawal` and not failed. The board then shows your
offer with Cancel. When the backend's hold rules change, change the model
with them.

Memory over a long session, also outside the suite:

```bash
./scripts/screen-soak.sh
CYCLES=3000 ./scripts/screen-soak.sh
```

`frontend/stress/tst_screen_soak.qml` repeats a tablet session's round: a
live board from a snapshot whose last moves arrive one frame at a time, Home
with a dozen games, New game, Settings, and a reviewed game stepped through.
The event loop runs for `PAUSE` milliseconds (default 50) between rounds, as
on the tablet between taps, and no collection is forced. It reads the
process's resident memory every 50 rounds and fails if it grows more than
`GROWTH` megabytes (default 16) past round 50. On Qt 6.4.2 it holds at
118–127 MB over 800 rounds; a planted leak of 200 KB a round fails it within
300, on 6.12.1 too. On 6.12.1 it holds at 131–134 MB over 2400 rounds. With
the screens compiled ahead and held (rounds 156–157) it held at 125–131 MB
on 6.4.2 and 136–137 on 6.12.1 over 800 rounds. With Home's remembered
lists and boards built by page (rounds 159–160) it held at 123–128 MB on
6.4.2 and 135–136 on 6.12.1 from round 50 on; a scratch copy that sent
Home's lists through `main.qml` (so each new Home started from them) and
turned Home's page every other round held at 120–129 and 134–135. It used
to creep there (141 MB at round 50, 192 at 2400; 6.8.3 much the same), and a
soak of Review alone found why: 4000 openings went from 87 to 255 MB, about 40
KB each, with no sign of levelling off. The functions main.qml handed Review
in `setSource`'s property map (the cooldown bindings and the way back to
History) outlive the screen on Qt 6.8.3, 6.9.3 and 6.12.1 (not 6.4.2),
together with the scope they were made in, which was the GameMoves handler
with the reply's moves and positions and the History screen. Functions
assigned in the Loader's `onLoaded` go with the screen, so Review gets them
there now (`reviewReturnVisit` carries the visit across), and 2000 openings
hold at 100–101 MB from the 250th on. Give a screen functions in `onLoaded`,
never in `setSource`'s map. Driving screens with no event loop between them
(one long JavaScript loop) keeps every closed screen until the loop yields,
about 1.4 GB after 50 rounds: that is the test's doing, not the app's. The
backend's own soak is `ROUTER_SOAK` (backend/tests/appload_router.rs).

Review's saved-lines chooser over a long session, also outside the suite:

```bash
./scripts/chooser-soak.sh
CYCLES=1600 SEED=7 ./scripts/chooser-soak.sh
```

`frontend/stress/tst_chooser_soak.qml` gives a chooser one position's saved
lines and up to five other positions' lines each round, made at random from
`SEED`, then moves the current line four times. Each time, the rows are made
anew and every title is fitted again. One test keeps a single chooser
through every round; the other makes and drops one each round. Memory is
read every 50 rounds, and a test fails past `GROWTH` megabytes (default 16)
over its round-50 reading. `PAUSE` (default 20 ms) lets the event loop run
between rounds. Over the default 800 rounds the kept chooser grew 10 MB on
6.4.2 and 6 MB on 6.12.1. A chooser made each round held level on 6.4.2
and grew 6 MB on 6.12.1. A run
that crashes prints "Totals: none" and exits non-zero (round 237).

How much of a file its tests pin down, also outside the suite:

```bash
scripts/mutation-sweep.py frontend/ui/Premove.js frontend/tests/tst_premove.qml
```

It makes one small change at a time (a comparison flipped or loosened, `&&`
and `||` swapped, a number moved by one), runs the named test files on each
copy, and lists the changes no test noticed. A copy that prints what
`scripts/qml-tests.sh` fails on (a script error, a binding loop) counts as
noticed, as it would in the suite; before that, a change whose only effect
was a handler throwing read as a survivor. Read each survivor before acting:
many change nothing (a branch no input reaches, a check repeated elsewhere, a
shortcut that only saves time); the rest are gaps.

A screen that most of the suite loads (main.qml, BoardScreen,
GameReviewScreen) is too slow to sweep whole: every change would run every
test file. It goes in slices instead:

```bash
scripts/qml-block-coverage.py /tmp/cov frontend/ui/BoardScreen.qml frontend/tests/tst_*.qml
scripts/sliced-sweep.py /tmp/cov-BoardScreen.json frontend/ui/BoardScreen.qml /tmp/board
```

The first marks each JavaScript block (functions, branches, loops,
`onSignal: {` handlers) and each binding and one-line handler a change
falls on, and runs every test file once, to learn which test functions
enter which block or evaluate which binding. The second sweeps each region against only
those functions, about six changes a slice and two slices per CPU (the
runs mostly wait on timers), with `FAILFAST=1` stopping each test file at
its first failure. The files that hold the most of a region's functions
for the time they take go first, so a caught change mostly stops early
and only an unnoticed one runs them all. Ordered by whole-file time
instead, main.qml's message handling ran about 250 s of other files
before the routing file, which holds most of its tests. A stopped sweep started again carries on from
`/tmp/board.progress`. Regions with changes that no test enters are listed
in `/tmp/board.unreached`: code that is dead or that no test drives.
Lines it could not mark (declarations, the odd binding it cannot wrap) are
in `/tmp/cov-BoardScreen.unmapped`, for `LINES=` runs of
`scripts/mutation-sweep.py`. The coverage run fails if the marked copy
fails a test or prints a script error, so a bad mark cannot pass silently.

A slice runs only the test functions the coverage run saw enter it, so
a test written after that run takes no part in the sweep, and a change it
catches reads as unnoticed. Before reading a sweep's survivors, run their
lines again with `LINES=` against the tests written since, one
`path@Case::test_a Case::test_b` spec per argument (the sweep refuses a
function its file does not list). A data row whose tag holds brackets
("9… Nb8? (Black's mistake)") once dropped its whole test from the
coverage map; the marker pattern now reads such tags.

A sweep of the helper scripts and HistoryFormat added tests for:
- Explore reusing a move only from the same parent;
- roots keyed by ply and position;
- saved lines merged with their parents;
- premoves on Black's castling and Chess960 castling paths;
- recaptures onto squares a pawn, knight, king or far rook attacks;
- every QR mask pattern and mask choice, the version tables, levels L, Q
  and H, version 7's version information, the length field's width and
  UTF-8's length boundaries, against qrcodegen;
- correspondence seek retirement by clock;
- the post hold's lifetime;
- the swipe thresholds at their exact edges;
- which items the swipe target search looks into (disabled panels, items
  below their parent, wrappers with no size, clipped items);
- an overlay flash with no host or no area.

SwipeGesture's 15 survivors ran beside the original on every screen of
tst_touch_bounds.qml, portrait and landscape: on a 24 px grid, the press
target, each pager's `swipeMayStartAt` and the refresh swipe's decision
(both controls showed). 7 changed what the app decides, and the press
tests catch them now: the item a pager's search stops at (without it a
swipe from a list's blank space turns no page), a child above its parent
at the same z, z before declaration order, and text fields keeping their
drags. The 8 left gave the original's target at every point: item-kind
checks no item of the app tells apart (a text field has both properties,
a button all three, and the board's `blocksSwipes` is also checked before
them), and the page swipe's direction at `dx` 0 to 1, which only a
minimum distance under 1 px reaches (the app's is 160).

The QR encoder's 61 survivors (of 785) ran beside the original against
qrcodegen on 2,732 texts: random ASCII, URL-like and UTF-8 ones from 0 to
1,500 bytes, and the longest text of every version 1-40 at every level,
automatic and forced masks; both controls showed. 13 changed a symbol there, and a fourteenth on
4,000 more texts of 0-40 bytes; tests catch all 14 now:
- eleven penalty details (run and finder-like rules, the balance step and
  its weight, ties going to the lowest mask) that pick another mask on
  some texts (five more reference symbols);
- the alignment spacing at version 32 (every version's centres, which
  match ISO/IEC 18004 Annex E);
- the UTF-8 lead byte in planes 4-16 (every length boundary);
- version 0 for texts under 7 bytes, which throws.
The 47 left gave the original's symbol on all 6,732 texts. They are loops
one step past an end that read undefined as zero, bits no step reads (a
byte's ninth, codewords past capacity, the short block's placeholder),
drawing that is redrawn, penalty terms that move every mask's score
alike, and the version search's bounds (in byte mode the header and data
are always 4 bits short of a whole byte).

Premove's 15 survivors ran beside the original on 6,000 generated
positions (2,049 of them Chess960): every piece's targets, and
`canPremove` and `castlingDestination` for every pair of squares; a
control showed on 3,581. All 15 gave the original's answers. They need
input the board never gives: a pawn step of 0, a piece letter outside
pnbrqk, a rook on its king's file, and squares off the board (the target
loops' extra row or file, which the bounds check turns away, and that
check's own edges).

SteadyClock's 5 survivors ran in node on 3,000 runs of 60 readings with
set-backs, jumps and timer proofs, half without a reset as in the app; a
control showed on all of them. All 5 give the original's gaps between
readings, and every caller only subtracts one reading from another. A
starting offset of 1 moves every reading by 1 ms, three differ only while
the wall clock reads 0, and `<=` for `<` gives the same readings.
EinkFlash's 2 change nothing either: its one caller (AppDialog) passes
Theme's `overlayFlashMs`, 250, so the 1 ms floor never applies, and no
other item stands above z 1000, so a flash at 1,000,000 or 1,000,001
covers the same. LoginText against tst_login_screen.qml: 15 of 19
caught. The 4 left need input the app never gives: a status of one
letter (each is a sentence), a scope list of two (it is a constant four),
and an empty text, which `>= 0` leaves empty anyway.

SeekMemory's 17 survivors against tst_seek_screen.qml and tst_rematch.qml
ran beside the original in node on 20,000 runs of 40 calls: closed
seeks, lobby starts with other terms or fields missing, posts and their
answers, joins with and without a clock, and refused posts, with times
on each boundary and set back; both controls showed. 16 change a result,
and the routing tests catch all 16 (the lobby-start rules, a join without
a clock against a single seek, a closed seek's window, Home's note on a
refused post). Two of them they catch only because their replies come
in the same millisecond, so tst_seek_screen.qml now pins both: a closed
seek's window opens at the moment it stopped, and a post holds from the
moment it is sent. The one left, a 1 ms floor on the hold's time left,
never applies: a post still holding has at least 1 ms left, and New game
floors it itself.

HomeReadState against tst_home_screen.qml and the routing tests left 37
of 164 changes. Where it puts a game a start event adds ran beside the
backend's own code for it (`home_goes_before` and its helpers, copied
unchanged into a scratch crate) on 40,000 generated lists shaped as the
backend sends them. The two agree on every list, and three controls
showed (on 21, 1,830 and 9 lists). That run and the sweep found gaps,
tested now:
- a ½+0 game not yet moved in starts at exactly 30 s, which lila's
  `Pov.priority` counts as neither under nor over 30 s, so it goes
  before a moved game under 30 s;
- a deadline equal to a listed one's, aged, goes after it;
- a fresh or reset read state has nothing due and no wait running;
- a restart's games wait with no ratings key (the backend leaves it out),
  a 1 ms wait, a wait of no time, and another account's sign-in;
- a finish noted once per game, never under an empty id, and only the
  last 128 kept;
- the saved list is left as it was by a finish that only adds to one
  already heard, and by a board's turn with no position.
The 11 left change nothing the backend can reach:
- the 3-minute challenge linger 1 ms longer;
- a stopped real-time clock (a real-time time always comes with its
  clock running);
- speeds of no letters or one (only Lichess's keys come);
- rank numbers kept in the same order, and `<=` between ranks already
  known to differ;
- a one-character FEN;
- a wait of 0 ms, which starts nothing;
- the 30 s line moved 1 ms, which changed no order on the 40,000 lists.

ReviewMemory's default now lives where `reset()` reads it, so the tests
of `reset()` pin what a fresh session shows. BoardStyle's label helpers
had no caller left and are gone. A test pins the last-move outline's hue
on each palette.

The display components were swept on their logic lines only (layout
numbers left out). MiniBoard's FEN reading also ran against python-chess
on 15,783 placements from generated games, full FENs, pockets, `~`
marks and malformed text, with no difference but one it is laxer on
("44" read as eight squares). Of four controls, two showed, one crashed,
and one ("9" read as a digit) cannot change a result. Tests added from
the sweeps:
- MiniBoard (41 of 64, then 52): where the 32 dark squares sit, the
  last-move outline lower on the board, and a game with no move yet
  outlining nothing;
- PlayerBar (54 of 83, then 69): a one-word flair ("activity.lichess"),
  "Live" with no presence before it, a rook taken before the queen, 1 ms
  reading "<1s", 1:09 to 1:11 past the hour, bold digits for the side to
  move and for low time, the card's height with and without the status
  strip, and the hour face as the largest that fits the chip (53 px fits
  in 214.5 of 216 px, 54 px would not);
- TimeControlGrid (34 of 43, then 36): the grid as tall as its rows in
  each mode, and a second tap on the chosen tile keeping it checked;
- HomeGameRow (19 of 23, then 23 with the routing tests): a row that an
  invitation pushes away mid-press is not opened;
- HomeChallengeRow (29 of 38, then 31): a playable invitation, also one
  with no `board_supported`, shows no "cannot be played" note, and Accept
  and Decline share the row;
- BoardArrows (21 of 33, then 28): squares on every edge, flipped too,
  and none off the board; an arrow up the a-file; a promotion's disc
  after a plain arrow.
What is left changes nothing Lichess or the backend sends: sizes under
8 px, king or unknown piece codes, one-character names, flairs or
titles, ratings of 0 or 1, ranks 0 and 9, zero columns, a last row of
one tile (New game's grids have none), font guards that real metrics
never trip, strokes and centring under a pixel, and the buttons'
compact look.

EinkPagedFlickable left 175 of 337 changes against its own tests and
tst_components.qml. The screens that page (Home, History, Settings, Review,
New game, the variation dialog, swipes) catch 17 more. Reading the rest
turned up one defect: a page that starts in the spacing above a block
taller than a page hid that block as cut. The plan gives such a block
overlapping strides from that page, not a later page of its own, so the
page showed a few pixels of blank, and no page showed the block's top.
`visibleHeightAt()` now hides a cut block only when content comes before it
on the page, the rule the plan already used. No screen settles on such a
page today: their page starts are row tops, which are block tops. A
logging run of the suite met it once, mid-turn, in New game's pager.
`visibleFraction` had no reader and is gone. Tests added:
- a pager as it opens hides the block its first page would cut;
- content up to a pixel taller than its room (a rounding remainder) gets
  no page bar, beside a footer action too;
- `darkMode` from the nearest ancestor that has one, light otherwise;
- a supplied stop at the content's end adds no empty page;
- a `keepWithNext` heading starts the page of the row it heads;
- a card that fits a page stays whole though it stacks rows, and hidden
  content (with a stale y) takes no part in the plan or in row stops;
- keepRowsTogether's row stops from an oversized first row, past hidden
  and empty rows;
- a stop above a tall block strides from the stop, its page shows the
  block, and every part of the content shows on some page;
- one tall block alone pages by strides;
- an earlier page that already shows a row is the one turned to;
- a pager without pages leaves a swipe to the row under it;
- "‹ Previous" and "Next ›" sit at their buttons' outer edges, a chevron
  alone sits centred, and the bar's buttons are frameless around a bold
  count.
A sweep of the fixed file against its own tests and tst_components.qml now
catches 198 of 337 and leaves 139. Five changes the first sweep counted as
caught survived this one: the chevron test's flake (below) had failed
their runs, so a flaky test makes a sweep read high. One was a gap, and a
test now pins it: a kept row that ends exactly at the page's bottom edge
fits that page. What is left changes nothing a screen does: comparisons that differ only at exactly a pixel's hundredth, the
stride path (only content with no blocks takes it, and every pager holds
a Column), the `pageBoundaries` flags (read by tests only), keepRowsTogether's
walk back (its previous page always ends at the next row start), the
return values of `reveal()` and `finishSwipe()` (no caller reads them),
guards against heights under a pixel and nesting deeper than six, a
vertical drag released on the row it began on, and the bar's layout
numbers and compact look.

A test in the same file, `test_chevronLabelsShowOnlyWhenTheyFit`, waited
for a frame per button, and the second wait asked for a frame that nothing
needed. Run three at a time on a loaded machine it timed out 2 times in 60
(12 in 60 once the new tests ran before it). It now waits once, right
after creating the pagers, when a frame is certain; 60 of 60 pass under
the same load.

The other asserted frame waits got the same check. Each file with one ran
60 times, three at a time (16 files, `tst_app_message_routing.qml` aside),
and each test function with one ran alone: all 168 pass alone, and one run
in 960 failed, in `tst_review_judgments.qml`. Its `click()` waited for a
frame before every tap, often right after `openMenu()` had waited for the
menu's. Logged, none of those waits had layout pending: each lived on the
frame that removes the dialog flash 250 ms later (`EinkFlash.js`), and
under load that frame can come before the wait starts. `click()` in it and
in `tst_review_explore.qml` now waits only for layout pending above the
item (`waitForItemPolished()`, which asks for no frame). A probe that logs
every wait's length found one more: `tst_live_chat.qml` waited after
nothing had changed when the line was said before the end, up to a second
for a clock tick; it now waits only after the line it adds. Review itself
draws no frame while idle.

HomeScreen left 300 of 607 changes against tst_home_screen.qml and
tst_home_layout.qml. The 182 routing tests that open Home (run alone with
`path@Case::test …`) catch 140 more. Tests added from reading the rest:
- where Home's clock next wakes (on the hour past a day, on the minute
  below one; a clock that has run out never wakes it), and no wake with
  clocks off or Home out of sight;
- which reads start the invitation rereads: only one that leaves out an
  invitation it listed before and that was never answered here. A lagging
  read that lists an answered one again starts none, and one left out
  while its answer is under way waits on that answer through later reads;
- Home opened during a games wait restores what that read said of
  Lichess's full list and owes the read. Because a wait queues its read, a
  game that ends meanwhile stays off the list that read brings;
- a full refresh asks for the backend's saved copy only before any list,
  checks the connection again, and clears the last failure unless its card
  stands over games it keeps. A games read asked for during another waits
  for its answer;
- only the row being answered shows the answer under way, and the status
  line takes over once a read leaves that invitation out. A heading counts
  a single entry, and counts nothing while its section stays only for an
  answer;
- the details-wait notice shows only for invitations missing details, a
  failed seek reads "1 day", and the ratings card hides when empty. A
  ratings failure with no ratings kept says nothing about last loaded
  ratings, a single rating shows, and the columns span the card;
- a start while the list is fresh waits for the read, and ratings are read
  again after a rated finish (not an aborted one) and after a reconnect
  with one game listed;
- page rows keep each heading with its first entry, for invitations, sent
  challenges and ratings, and an invitation's clock missing half of itself
  reads "Real-time".
That leaves 103, none of which changes what Home shows or sends for what
the backend sends. They are:
- 1 ms windows in the clock cadence, and defaults written before anything
  reads them;
- guards against a missing sender;
- `> 1` on texts and ids that are never one character long, and
  `retry_after_ms` edges (the backend sends one only when it is at least
  1 ms);
- the offscreen-invitation search: its heading always tops page one, cards
  never hide while the list has entries, and the rest are exact-pixel
  edges;
- 1 px sizes, empty items a Column skips, and the buttons' compact look,
  error styling, bold and colours.

History left 190 of 288 changes to GameHistoryScreen and 88 of 148 to
HistoryGameCard against tst_game_history_screen.qml and
tst_real_game_replay.qml. The 43 routing tests that open History catch 88
and 2 more. Tests added from reading the rest:
- a draft whose game cannot be replayed offers Export PGN from the notice
  only when no listed card offers it, and the export, like a row Review
  cannot open, opens without saving;
- the header counts what loaded; the notice outline shows only with text,
  padded evenly; Retry shows only after a failed read and waits out a
  wait; a filter change during a wait names the most recent cause and
  cancels only a read that is out, request 1 included;
- Load older games waits while a read is out, a Review opens or a wait
  runs, says why an older page failed or added nothing, and reads nothing
  without a cursor. A failed older read that grows its footer past the
  page keeps the footer in view, and leaves the view alone when tapped
  from elsewhere;
- rows meet with no gap and only a footer under rows is set apart; each
  filter choice alone wakes Reset and counts as a filter; the filter
  dialog closes from its background, sets speeds two to a row and shares
  its footer between its actions; a new screen opens loading;
- a visit keeps its place as a row and an inset, moves it to the nearest
  row left when the reviewed game leaves the filtered list, and keeps a
  footer-only page as the first index past the games. Back from Review at
  the same size History shows the page left, even with the reviewed game
  elsewhere; at another size it shows the reviewed game's page;
- on the card: the heading takes a second line only for a rating or date
  moved to it (a rating pushed under a long name takes it even with no
  date, and a name with no rating keeps one line); the fallback actions
  show and wait as they should; results and rating changes keep their
  colours; only the first card rules its top; a card with no meta line or
  details leaves them out.
That leaves 45 and 64, none of which changes what History shows or sends
for what the backend sends. They are:
- defaults and resets written again before anything reads them (a read
  starts over every older-page flag, and its answer sets the rest);
- `> 1` on texts and on wall-clock wait times, which are never 1;
- branches after the one-game header, and a sync with an unchanged count;
- the footer reveal's own guards, which its one caller already checks, and
  a capture at the list's top, which restores the top either way;
- exact-fit edges in the heading layout and scroll tolerance, a date on a
  second line that adds no height, and a removed second game in a list
  that fits one page;
- 1 px sizes and insets, empty items a Column skips, and the outline,
  compact, bold, highlight and pressed looks.

New game left 330 of 768 changes to SeekScreen against
tst_seek_screen.qml. Tests added from reading them caught 204. The 59
routing tests that open New game, tst_rematch.qml and tst_top_bar.qml
caught 50 of the 126 left, and reading the 76 that nothing caught added
tests for 12 more, in tst_seek_screen.qml and tst_rematch.qml. The new
tests pin, against Lichess where it sets the rule:
- the steppers stop at lila's slider values (minutes, increments, days),
  both ways and no further; a remembered setup stops at 180 minutes,
  180 s and levels 1–8, and one day per move is remembered;
- each wait holds back only its own routes and says so on their tabs;
  creation being down reads as such only with a wait;
- a fresh screen cancels only what it sent, request 1 included, whether
  by Cancel or by closing; a one-day post is left to finish, and one
  answered goes Home like a longer one;
- speed bands at their edges and the speed a seek waits for; a range
  reaching exactly 2900 or centred on 4000;
- where a Rematch start applies, what Rated drops, and that going casual
  clears only the Chess960 refusal; a queued Rematch at one day per move
  or computer level 1 is sent, one at 4 days or level 0 is not, and the
  app's first request (number 1) holds Cancel back like any other;
- typed clocks, usernames and computer levels at their limits; nothing
  sent from behind a status or a link; Back opens a game already known to
  be ours; two columns from exactly sixteen touch targets across;
- refusals turn to what they are about on a canvas that pages, unless
  they carry only a wait or a page was turned first, and say Lichess's
  own reason or the request's fallback; a link made on another tab turns
  to its page;
- replies answer only their own request and kind; an unasked error shows
  only with nothing pending; a game start opens only what the screen
  awaits, and of two pairings announced before Lichess takes the seek the
  first opens;
- the docked action's labels, Lichess's eight levels, Custom kept open by
  the increment stepper, the status hiding the form, the portrait picker
  two by two, and where the error, steppers and notes sit.
Laying out the time section after the outer columns changes nothing on
Qt 6.4.2, but on 6.12.1 it leaves a New game opened turned with dead
clock tiles; the suite catches it there. That leaves 63, none of which
changes what New game shows or sends for what the backend sends. They
are:
- `> 1` on ids, texts and labels that are never one character, range
  steps that are 0 or at least 50, and `retry_after_ms` edges;
- guards for cases that cannot arise: a range of one rating, a closed
  seek remembered with no seek terms, Cancel with no request, a reveal of
  a missing or hidden item, a queued game on a screen not showing its form
  or with no sender, a Cancel guard armed when nothing was sent, a
  search one step past the ratings list, the busy check before a link's
  game (the other path opens it the same way), and refusal turns aimed
  at the docked actions, which are always in view;
- defaults written before anything reads them, the reorder holder's
  visibility, a first item never moved, and settling a layout already
  current;
- focus flags cleared before the screen takes focus anyway;
- 1 ms in the post hold's and settling timers, 1 px offsets and sizes,
  stepper maxima past lila's last value, and bold and line-count looks.

Settings left 127 of 213 changes to SettingsScreen against
tst_settings_screen.qml. Tests added from reading them caught 44; the tests
of other screens that open Settings (Home layout, top bar, the live board's
confirm and Explore tests, 38 routing tests, touch bounds) caught 5, all
among those. Reading them found two paging defects, both fixed:
- dismissing a save notice left the reader on another page on 5 of the 7
  canvases (on the reMarkable 2, 2857 came back as 1608; in Paper Pro
  landscape, 1212 as 0; on the Move turned, page 870 dropped to 180 while
  the notice still showed). A notice settles the page plan over several
  passes, and each pass anchored to wherever the one before had left the
  view, so the view drifted up a page at a time. `EinkPagedFlickable` now
  anchors every pass to the page top the reader last chose
  (`replanOrigin`). Its row-mode `maximumContentY` also reads the inputs of
  `viewport.contentHeight` instead of that property, which could still
  hold the old page height mid-pass (2857 clamped to 2652): the two agree
  once settled, and with the anchor fix no test can tell them apart, so
  that part only removes the stale read;
- on the compact canvas with a notice, the piece-set picker broke between
  its options although it fits a page; a picker now breaks between options
  only when it is taller than a page, as a section does. No supported
  canvas has one that tall (the shortest page, 497 px, against a 316 px
  picker), so that branch is a safety net.
The new tests pin, on all seven canvases, that a reader gets their page back
after a notice and keeps the section their page began with while it shows,
that pages stay whole with and without the notice and an armed sign-out
(arming moves no page; the account group pages with room for its Cancel
row, so a short page breaks it between the About card and the button), and
that each picker's tiles reach its edge and stand upright only in columns.
They also pin save failures read from system errors (a full disk, a refused
permission), each choice row naming every choice and nothing for a value
the list does not offer, the samples' checker and pieces, a new screen's
first state, the sign-out button's size and its pending state holding Home
back, and which About rows show values. That leaves 83, none of which
changes what Settings shows or saves on a supported canvas. They are:
- defaults that main.qml writes before anything reads them, and the guard
  that a let-go screen's reveal only moves a pager no one sees;
- `> 1` on texts that are never one character, and loop bounds that only
  read one past the end into nothing a check skips;
- exact-fit and tolerance edges in the page plan, re-plan anchor, column
  count and reveal, starting flags the first section never consults, and
  plan inputs (hidden items, captions, the first row) that are the same on
  every canvas and state the fingerprint probe covers;
- the board picker's upright tiles in one column, which it never has;
- 1 px offsets and sizes, dividers, flat and compact looks, padding,
  spacing, bold, line counts and z order.

Sign-in left 102 of 222 changes to LoginScreen against tst_login_screen.qml
and tst_login_layout.qml. Tests added from reading them caught 48, and the
top bar, touch-bounds and 24 routing tests that sign in caught 7 more. They
pin the code's lifetime as Lichess words it (about a minute, 2 minutes,
10 minutes); the steps in order; the code slot showing the code or a status
panel, never both, centred, with a heading only when it has one, through
preparing, ready, verifying and failed, and hidden under the link dialog;
a wait's hint, and Try again after it; a new code during a wait keeping what
shows; a failure keeping its reason when a wait begins; a wait with no words
saying Lichess is limiting sign-ins; a committing sign-in not started over;
switching to a token cancelling only a live code, the app's first request
included, and a late answer to it leaving the token page alone; an empty
token asking for one; a first code arriving with its link closed; a code
without its parts offering none of them; a reply to an earlier code
ignored; and a sign-in begun with request 1 being the one main.qml takes
the account from (a `> 1` there would have left it waiting). The notice
sits under the header in portrait and beside it turned, where the header
spans the width when there is none. That leaves 47, none of which changes
what sign-in shows or sends for what the backend sends: defaults written
before they are read; `> 1` on texts and lifetimes that are never 1; layout
constants, text metrics and the keyboard gap; a `&&` for `||` in guards
whose other half always holds then (the backend sends one challenge per
code, before it verifies); Try again and the other sign-in's spacer inside
a panel hidden whenever a code shows; 1 px and centring within 2 px; and
focus, columns, highlight and bold looks.

The shared pieces were swept whole, layout numbers included (the two Home
rows had been swept on their logic lines before), against their own tests,
then the survivors against the other files that use them: 368 changes, 178
caught at first.
Tests added from reading the rest caught 74 more and found no defect:
- AppDialog (91, 41 left): a dialog closed on a later page opens on its
  first; a resize while open, as a turn of the screen makes, is no flash
  and keeps the close flash; a dialog that pages by row (Moves, a line's
  variations) starts its last page on a row. The other files that open
  dialogs caught the rest of the 14. The row list the dialog hands the
  pager otherwise repeats the pager's own block plan, which already keeps
  a heading with its row and each row whole, so changes to that list alone
  leave the pages as they were;
- ListRow (31, 5 left): a plain row's title reaching its padding, the
  subtitle's gap, ink and elision, a value of one character;
- HomeGameRow and HomeChallengeRow (43 and 70, 12 and 18 left): a game row
  moved under a press opens nothing, then opens on a fresh tap; outlines;
  a challenger with an empty name, title or a zero rating; the gaps between
  name, terms and a note; a long name eliding at the card's padding;
  Withdraw level with the text's middle;
- BoardSquare (77, 17 left): a new square at rest, as Settings' samples and
  previews leave most states; capture wedges in all four corners; the
  premove frame's three dashes per edge on their paper backing; discs that
  are round; a piece centred and drawn without resampling;
- GameChat (56, 23 left): a one-character line shows, and the board drops
  another game's line itself, not only the app's router.
The 116 left change nothing the app can reach, or only a look: defaults
every user binds; return values no caller reads (all of GameChat's
`handleMessage`); `> 1` on names, titles, ids, ratings and icon names that
are never one character or 1; floors that only very small squares reach;
capture wedges and premove dashes swapped to the same four corners and
edges; a long dialog that does not page by row starting its last page on a
row instead of flush with the end; a Withdraw button 3 touch targets wide
instead of 2; coverage and size edges no dialog sits on; 1 px offsets,
rails, radii, rotation, bold and line counts.

The remaining components were swept whole the same way: ConfirmAction,
AppButton, SegmentedControl, AppTextField, TopBar, StartupScreen, QrCode,
MoveListRow, MoveListCell, VariationDialog, ChatPresetGrid, PromotionDialog,
CardAction, OpeningMoveRow, OpeningExplorerDialog, SeekModePicker,
OpenChallengeShare, SettingsToggle and SettingsChoiceTile. Of 480 changes
their own tests caught 153. PromotionDialog, OpeningMoveRow, the opening
explorer's counts and splits, QrCode's painting and the settings and New
game controls had no tests of their own, so tst_promotion_dialog.qml,
tst_opening_explorer.qml, tst_qr_code.qml and tst_small_controls.qml are
new. Those, cases added to the existing files, and the sign-in and New game
tests that use the text field and the code caught 277 more.
One defect turned up: the explorer's White / Draw / Black percentages sort
their remainders with the engine's sort, which need not keep equal items in
order, so a 42/42/41 split showed 33/34/33 on Qt 6.4. Equal remainders now
go White, Draw, Black. The pinned behaviour includes:
- a QR canvas painting every module and the quiet zone, module for module,
  with runs stopping at the edge of a row longer than the size, and nothing
  drawn (and nothing thrown) for a size that came without rows;
- each page of the line and explorer dialogs starting on a row;
- the move list's current-move outline and muting of later moves only;
- each judgment's ink and the clock beside or under the move;
- a promotion tile per piece, its image drawn without resampling, and a
  scrim tap that does not close the dialog;
- the confirm button arming, confirming on the second tap and disarming
  when hidden;
- a button's weight, outline, icon placement and label lines per variant;
- the sign-in hint showing only over an empty field, and Enter putting the
  keyboard away.
MoveListRow and VariationDialog gained objectNames (`moveRowRule`,
`variationStorageError`) for this. The 50 left (AppButton 2, AppTextField 3,
TopBar 6, StartupScreen 5, QrCode 7, MoveListRow 5, MoveListCell 4,
VariationDialog 3, ChatPresetGrid 1, PromotionDialog 2, CardAction 1,
OpeningMoveRow 3, OpeningExplorerDialog 4, and one each in SeekModePicker,
OpenChallengeShare, SettingsToggle and SettingsChoiceTile) change nothing
the app reaches:
- `> 1` on titles, labels, icon names, markers and summaries that are never
  one character;
- defaults every caller binds (the card index, colour modes, column count);
- 1 px floors and `Math.max` guards only a zero size or column count
  reaches;
- QR sizes of 1 module, which no symbol has;
- a 0-module size dividing to Infinity, which the int property reads as 0
  all the same;
- the first module of a run counted twice by a loop that starts at 0;
- clock-length checks on clocks that are always longer;
- AppDialog's row list for the two dialogs, which repeats the pager's own
  block plan (a probe showed the same page stops with it on and off).

main.qml, BoardScreen and GameReviewScreen were then swept in slices
(scripts/qml-block-coverage.py and scripts/sliced-sweep.py, above). The
sweep caught 1249 of main.qml's 1479 changes, 1920 of BoardScreen's 2517
and 648 of GameReviewScreen's 984. Tests written for the gaps (149 new
test functions, with rows and checks added to others, mostly in
tst_app_message_routing.qml, tst_board_prompts.qml and the three Review
files) catch 61 of main.qml's rest, 215 of BoardScreen's and 121 of
GameReviewScreen's, each counted by running those changes again against
the new tests. They pin, among others:
- the top bar's buttons, filled as well as compact, and the draft chooser
  over the bar, closing with its last game or when a live game starts;
- account events reaching older cached Home rows, a sign-in reply while
  signed in, settings replies against newer edits, and a save made before
  settings load;
- what a board's final packet, its rated flag and its rating change bring
  to an open Review, a board restored from a rejected Review, a kept PGN
  export and a bare draft's outcome;
- the game actions Lichess gates (draw, takeback, give time, abort,
  Berserk) offered only where it allows them;
- a takeback offered from Game actions: its decline said, Cancel live once
  its board shows, a lost cancel offered again; and Game actions closing
  once an action is sent;
- waits of one millisecond (a takeback's, a gift's, a held move's, a
  limited reconnect's) and of none (a takeback's, a held move's, a
  reconnect's);
- gestures with an end off the board or on an empty square, a drag while
  a move waits for Confirm, and a failed premove drag;
- Black's premoves promoting only on the first rank, and the promotion
  picker drawing the mover's pieces and every option, the first listed
  included;
- a premove landing with or after its move's reply, and a queued premove
  marking only its own squares;
- an open move list on its last page following new moves, and a line made
  whole asking again at its next gap;
- on Review: the judgment badge's disc, the squares under it and a
  diagonal arrow's halo, all redrawn on e-ink; taps on the corner squares
  and drags that end off the board in Explore; the promotion choice in the
  mover's colours; a stale position reply ignored; the best line's node
  counts (999k, 1.0M, 1.1B); a cached evaluation outlasting a cloud pause;
  and each Review option closing the options.
Three defects turned up and are fixed:
- the backend gives a takeback's wait in whole milliseconds, rounded
  down, so its last fraction of a millisecond comes as 0 with
  can_offer_takeback false; the board started no timer for 0 and kept
  Offer takeback hidden until the next board. A 0 wait now ends at once
  (the backend could round up instead: session.rs's
  takeback_available_in_ms);
- a game opened while exploring flashed the old game's live position
  against the next game's board, not the explored position the screen
  showed, so the squares Explore had changed were redrawn without a flash
  (e-ink ghosting); the appearance is now read before Explore is left;
- an account switch saved a chat or action wait's time left read a
  millisecond after the time saved beside it, so a tick between the two
  lost a millisecond per switch (a flake of
  test_theChatAndActionWaitsAreEachAccountsOwn under load);
  RequestCooldown.knownLeft takes the caller's time.
BoardScreen's unused `pageOverlayOpen` is gone.
A method note: several hand checks of new tests passed many specs as one
argument ("file@Case::a file@Case::b"). The sweep takes one spec per
argument, so qmltestrunner was asked for functions it could not find,
failed every copy, and with BASELINE=0 every change read as caught. The
sliced sweep itself was not affected. Run again one spec per file, three
claimed pins did not hold and got tests (a legacy board append past a
skipped position id; an older seek post failing while New game sends
another; a legacy save failure with no save on its way), and two turned out
to change nothing. scripts/mutation-sweep.py now refuses a function its
file does not list.
The 766 left (main.qml 169, BoardScreen 382, GameReviewScreen 215) were
read one by one. Most change nothing the app reaches:
- `> 1` on texts that are never one character (positions, moves, game
  ids, squares, stream errors, status parts, usernames);
- timer intervals of 0 or 1 ms, 1 ms boundaries and one-pixel edges;
- guards a caller has already checked (input allowed, no move pending, no
  request out, a piece on the square);
- promotion options, which are four or none, and move-number comparisons
  that keep their order;
- replies main.qml drops for any game but the shown one, with request ids
  unique for the app's run;
- defaults that every board or reply sets before they are read;
- the explorer's rows, which exist only for ready data and are disabled
  while a move is out.
The others change only looks no test fixes (margins, spacing, bold
weights, z order, label widths, a radius) and are left as they are.

Round 137 ran the 766 again against every test function written or
changed since each file's sweep (232 for main.qml, 108 for BoardScreen and
the three Review files at head), one spec per file. 27 of
main.qml's 169 and 3 of BoardScreen's 377 are caught by tests written
for other gaps, each failing again, by name, on a second run (five BoardScreen rows went with the fixes:
`pageOverlayOpen`'s two, and the takeback wait's `>= 0` and its cap, now
the fixed lines themselves). Review's survivors were then read for looks
a test can fix, and 25 got checks:
- the navigation strip runs edge to edge on four canvases, its eight
  arrows stay icon-only and Exit stands out in Explore;
- a height-bound portrait board (Paper Pro, reMarkable 2) leaves the move
  sheet only the room for its lines;
- a rule stands between the pairs of a line, never before a line's first
  pair, in the game's moves and in a candidate line;
- the menu offers PGN export only for a named game with an exporter, and
  the opening explorer only while the backend holds the review;
- an explorer answer is taken only when it matches its request in every
  field (review, request, database, position);
- the judgment badge is a disc.
More classes of equivalents turned up in the reading:
- `maximumLineCount: 0` for 1 on texts that do not wrap: Qt reads 0 as no
  limit, and a text that does not wrap is one line either way;
- z order raised by one where nothing sits between, and `preventStealing`
  on the Review board, whose only neighbour (RefreshSwipe) watches with its
  axes off;
- a muted rating change of 0, already muted by the falsy test before it;
- the cloud line's slot at the panel's minimum height (96 ≥ 80);
- the board Grid's `rows` of 9 for 8 squares a rank;
- next-judged-move searches past the last move, where analysis has no
  entry;
- saved-line and delete guards behind buttons disabled in the same state.
BoardScreen's rows were read again where a test could still bite, and two
gaps got tests:
- Review opened from a board whose result is settled waits for no later
  board (the Review call's `!finishedGameSelected` flipped);
- an opponent's takeback offer on the board after our own cancel takes an
  answer at once: only an answer to their offer arms the answered-offer
  watch (two of that line's three changes).
The rest of those rows change nothing the backend sends: Give time's days
are a whole number above 0 and its wait comes only above 0; a declined
takeback's wait comes near its full length, never in its last
millisecond; the game-over dialog flag is read only with the game over,
which sets it; game-action answers are matched by request ids unique for
the run; an outcome's result is never empty; and the promotion piece's
colour falls back to the turn only with no picker open.
That leaves 703 of the 766 (main.qml 142, BoardScreen 371, Review 190),
each read and of the kinds above.

Round 138 had the three fixes of round 136 read again by a reviewer given
only the commit. It found none wrong, and one place the takeback-wait fix
had missed: a board that drops our proposal reads it as declined only with
a wait to show for it, and that check still wanted a wait above 0. The
backend rounds the wait down, so 0 is a wait in its last millisecond; it
now counts as one (the declined-takeback test has that row). Rounding up
in the backend, as its retry waits do, would make both checks plain.
At head on Qt 6.12.1 the stress tools passed: takeback races on seeds 1
to 60 (before and after that change), the monkey on seeds 1 to 8 at 3000
steps over a fresh harvest (90 message types, 1520 messages), and the
screen soak, flat at 135 MB after its first readings. The full suite passed
on Qt 6.4.2 and 6.12.1 (3425). In the AppLoad emulator, with the packaged
`resources.rcc` built from head, the real backend and the stand-in
(`TAKEBACK_ANSWERS=no,no`): e4, a takeback offered and declined read "Your
move · Takeback declined", Game actions left Offer takeback out through
lila's 10 s wait and put it back once the wait ran out, with the panel
open; resigning showed "You lost · White resigned", and Review game opened
the game's line (1. e4 b6) with no warning in the app's log.

Round 139 tried the read-judged changes against the app itself rather
than its tests. Each change, made alone, played the same random monkey run
as the unchanged app (taps, harvested replies and injections, screen turns,
time passing), and a step whose screen differed flagged it. The rows were
the 731 left before round 137's last checks: the 703, and 28 that those
checks now catch. For runs to match step for step, the run's copy of the
frontend stands in for Qt's Timer with one that fires only when the monkey
lets time pass (a running timer fires as its interval would, in the seed's
order), reads a virtual wall clock the monkey moves, and settles every
layout before each step. A fingerprint of each step (canvas, screen, every
shown text and control label) then came out the same in 3 runs of each of
8 seeds over 800 steps. qmlprofiler runs of the 8 seeds showed which seeds
reach each change's function, binding or handler (for a value, the object
that holds it): 627 of the 731 are reached, 558 of them in all 8. Each
reached change ran on 3 seeds that reach it. 606 matched the original on
all three; 21 were flagged:
- 9 are among the 28 that round 137's tests catch: Review's eight arrow
  buttons drawn with their words, and the height Review's board keeps
  free for its strip;
- 1 was a bug in the app, now fixed: the status line's "Final position
  unavailable" never drew. Its slot's width came from the notice's
  implicitWidth, read only once the notice had text, and read so it
  stayed 0 on Qt 6.4 and 6.12, so the slot gave it no room. The slot now
  reads both of its texts' widths every time. A change that started the
  board with the notice set drew it, which is how the run found it. The
  band under the opponent's card stays blank while the result card is up,
  as its status does: the card carries the notice;
- 6 were gaps in the tests, now pinned: Next game's tap guard starts when
  the button first shows (a board slower than a second to load showed it
  already armed in the change); a reply filling the open Moves list's
  last row removes no row (the change only warned, "remove: indices out
  of range", so the test fails on that warning); a summaryless replay
  given only a rating change shows no card; no board opens once signed
  out; and two replies to nothing asked, an action answer on a live board
  and a cloud evaluation for a position never looked up, change nothing
  (both threw in the change);
- 4 are the same in practice: Home's reply check signed out (Home never
  shows then; sign-in takes the screen), and three checks of an id longer
  than one character, which differ only for the harvest's one-letter ids
  (Lichess's have eight);
- 1 was one Qt warning ("QBasicTimer::start: negative intervals") that a
  rerun of the change on that seed did not give, nor the original's: one
  of Qt's own timers under load, not the change.

The 104 never reached are move input (gestures, square taps, promotion,
previews), Give time, Explore and takeback answers, which taps alone do
not play. A second monkey also plays: on a live board, a random legal move
by drag or a tap on a square (mostly one a legal move starts or ends on);
on Review it starts Explore, answers the open analysis and saved-lines
requests with harvested positions (each with its own legal moves), plays
candidate moves, taps squares and picks promotion pieces. Its fingerprint
adds every square's piece and marks, the arrows drawn and the messages
sent, and it too came out the same in 3 runs of the 8 seeds. It reaches
47 of the 104: move and promotion input, move previews, premoves, game
actions, the board's ply count from a position, Review's promotion
picker, saved lines and their drafts, the opening explorer's reply check,
the check marks, the judgment line's fit and the score sheet's
separators. All 47 matched the original on the
seeds that reach them, while controls were flagged: a board that refuses
every move, a Review that refuses every candidate move, and the
final-position notice above. Three of the 47 are among the 28 round 137's
tests catch (answering a takeback offer), which the monkey did not tell
apart: reaching a line is not showing it. The 57 left are Give time, the
lost-move watch, the board's own Explore, rematch terms, judgment
stepping, the opening explorer's try-move and a few of Review's layout
values; they stay as read in rounds 136 and 137.

A second pass ran the move monkey, with its fuller fingerprint, over
601 of the 606 that matched in the first pass, those its seeds reach
(the other 5 only the tap monkey reaches). 4 were flagged: 3 were gaps in the tests, now pinned by two
tests, and 1 is the same in practice:
- the board's clock counts time passed, not repaint ticks: a clock that
  gained 1 ms per tick showed a correspondence clock's 1d 20h as 1d 19h
  when its hourly tick fired with the time left on an exact hour
  (`test_theClockCountsTimeNotTicks` in tst_app_message_routing.qml);
- Flip board and Draw on board (one change each) split their row edge to
  edge: at a third each, a tap over the right of Game actions hit
  nothing where it hit Draw on board (`test_pairedToolsSplitTheirRow` in
  tst_live_layout.qml, which checks Clear drawings and Refresh screen
  too);
- Review taking its lines as restored from a draft when it had none
  took a request id and wrote an empty draft, which drops nothing; only
  the ids of later messages differed.
The same gap stood in two pairs no run reached: Confirm and Cancel under
a parked move (`test_confirmAndCancelSplitTheirRow`) and the Moves
page's Return to live and Close while an earlier move shows
(`test_movesFooterSplitsEdgeToEdge`); the suite clicked each button's
middle, which a third-width button still has. Every other split row in
the app (History's filter footer, speed grid and card actions, New
game's steppers, Home's challenge actions, sign-in's code actions, the
score sheet's columns, the toolbar's thirds) already failed a test at a
third. The other layout rows of the 731 are a pixel's fallback, a score
sheet rule's thickness and the loading text's side margin, left as read.

On Qt 6.12.1 under load the QR pixel tests failed 1 run in 25
(`paintedMismatches` in tst_qr_code.qml). Those tests make a second code
where the first lies, and right after `waitForRendering` the window still
shows the first: the first grab after the second code showed a light
corner and no dark module, the next the new code. The helper's
light-corner wait can pass on the older code's painting. The app is not
at fault; the helper is a judge file and is left as it is. Making each
code where none lies, or waiting until the mismatches are none, would
close it. (Round 142 has the closer look.)
The full suite passed at the round's end on Qt 6.4.2 and 6.12.1 (3436);
an earlier 6.12.1 run, beside the monkey's load, had the QR failure above.

Round 140 judged again the 57 changes neither monkey reached, each read
against its callers and, where in doubt, run against a new test. Five
were gaps in the tests, now pinned:
- Confirm under a parked move is the drawn-out answer and Cancel stays
  plain (`test_confirmAndCancelSplitTheirRow` checks it too);
- settings that arrive while a screen without the board's choices shows
  (History, at sign-in) touch no property that screen lacks: pushing the
  auto-queen choice into it put an error in the log
  (`test_settingsOnAnotherScreenTouchOnlyItsOwnChoices` in
  tst_app_message_routing.qml);
- a tap on the board's move strip while a move tried in Explore is on
  its way stays put: stepping away dropped that move's answer, since it
  no longer matched the board (`test_theMoveStripWaitsForAnExploreAnswer`
  in tst_live_confirm_explore.qml);
- a Review draft keeps the game's summary, so it reopens from any screen
  with its opponent named, and a review opened without a summary still
  keeps its lines (`test_aDraftKeepsItsGamesSummary` in
  tst_review_explore.qml; one change dropped the summary, the other
  threw before the draft was written).
Confirm and Cancel's widths, two more of the 57, were pinned in round
139 (above). The other 50 are the same in practice or cannot be reached:
reopening a draft from History sets the Loader's source to the one it
has, which loads nothing; the board's Explore guards and Review's delete
and opening-move guards sit behind controls that are disabled or covered
(the promotion picker covers the board) in the states they refuse;
promotion choices are never one; a finished board returns before the
notice rule, so a rematch refusal's binding to the position is never
read; a finished clock shows its base time whatever its receipt time;
and the rest are a pixel's clamp, a one-character length or a value read
only where another term already decides.
The full suite passed at the round's end on Qt 6.4.2 and 6.12.1 (3439).

Round 141 tapped every shown control twice at the same spot, in 15
screen states (223 controls), 100 to 150 ms apart. Four double taps did
what nobody chose: on Home's Settings the second tap turned Dark mode
on; on Offer draw and Resign (real-time and correspondence) the first
tap armed the action and the second confirmed it, so a double tap
resigned; on Review's back ("History") the second tap went on to Home;
and a Settings toggle flipped twice. Rematch and New opponent looked
like a fifth but send at once by design: the deferred send landed in the
probe's second-tap window, and New game's Cancel already waits
(`queuedSendGuard`). main.qml's `DoubleTapGuard` now swallows a second
tap that lands where the first did, inside the double-tap time, when
the first changed the control under the finger (above, under the
confirm rules); a quick second tap on the same, unchanged control still
counts, and a double tap on the board's Actions now leaves the menu
open. Along the way: QtTest spaces mouse clicks 500 ms apart in event
time, so only touch sequences double tap in a test; Qt itself already
drops a MouseArea's second touch tap within 10 px, but not a button's;
and a first version's `DragHandler` watcher, on top of everything,
accepted mouse presses and starved every control (two swipe tests
caught it), so the watcher is a `PointHandler`. tst_double_tap.qml (13
tests) taps by touch; six of them fail without the guard.
The full suite passed at the round's end on Qt 6.4.2 and 6.12.1 (3452).

Round 142 took the two things Round 141 left. A re-tap later than the
double-tap time went through even when the first tap's screen was still
being built: on a slow tablet a screen can take most of a second, every
frame waits for it, and the second tap, queued meanwhile, landed on the
new screen. `DoubleTapGuard` now counts the double-tap time from the
first frame after the tap (above, under the confirm rules), for touch
and the pen once the window has reported a frame. Two probes set the
details: Qt hands a release to the watcher only after the control under
it has answered, so the release's time comes from the press's, and
QtTest's mouse clicks carry event times 501 ms apart whatever the clock,
so the wait can only be laid against touch times. Three new tests in
tst_double_tap.qml (a Settings tap held 600 ms by a slow load, then a
second tap 100 ms after Settings shows; and a press queued while the app
was busy, by touch, by mouse and with no frames reported); the two that
expect a swallow fail on Round 141's guard. Only tst_double_tap.qml taps
by touch, so every mouse-driven test is judged as before. Not checked on
a tablet: no tablet is reachable from here, and whether the tablet's
scene graph reports frames decides whether the longer window applies.

The QR pixel failure, looked at closely: a probe made a second code where
a first lay and grabbed it right after `waitForRendering`, 60 times a
run. On Qt 6.4.2 every grab was right. On 6.12.1, beside six busy loops,
1 to 6 grabs a run showed the new code's top rows over the old code's
bottom rows (the canvas was available; the next grab, 3 to 12 ms later,
was right). A code made where none lay (240 grabs) and a code whose rows
change in place, as the app's do (360 changes), never grabbed wrong. So
it is the software renderer under load showing part of the old frame,
and only where a test lays a new code over an old one; the app is not at
fault. The fix is in the helper (`paintedMismatches` in tst_qr_code.qml):
retry the whole comparison until it matches, as its light-corner wait
does now for the corner alone, or destroy each code before making the
next. That file is a judge file, so it is left for the owner to approve
(Round 148 put a checked patch in `docs/proposed-test-changes/`).
The full suite passed at the round's end on Qt 6.4.2 and 6.12.1 (3456),
and the monkey's seeds 9421 to 9424 ran about 1,470 steps each with no
failure.

Then the frame signal. libqsgepaper's symbol list (libremarkable's
reference material) shows its own `EPRenderLoop`, a `QSGRenderLoop`, and
no `frameSwapped`; Qt's source shows `frameSwapped` is sent only by
loops that call `fireFrameSwapped`, while `afterRendering` comes from the
window's own `renderSceneGraph`, which every loop calls to draw. So the
guard takes either signal as a frame, and the tablet is likelier to get
the longer window. A new test sends each signal alone; the
`afterRendering` row fails on the guard before it. The full suite
passed on Qt 6.4.2 and 6.12.1 (3458).

Round 143 put the pen through the guard. QtTest has no tablet events, so
a scratch C++ probe (Qt 6.4.2) fed tablet events in through
`QWindowSystemInterface::handleTabletEvent`, the path a tablet driver
takes, with `setPlatformSynthesizesMouse(false)` so Qt itself makes the
mouse event from an unaccepted pen event, as on an embedded evdev
platform. A pen tap reached the guard once and clicked the control; a
pen tap 1.8 s later clicked; a pen double tap's second was swallowed. In
the app, a pen double tap on Home's Settings opened Settings and left
Dark mode alone, and a pen tap 800 ms later flipped it. Two side
findings: with the platform left to make mouse events (Qt's default,
`platformSynthesizesMouse` true), a pen tap clicks nothing, guard or no
guard, before Round 141 too; and a platform's own mouse event beside the
tablet event is dropped by Qt, so a guard that saw each contact twice is
not a case Qt 6 delivers. The probe also showed that a tap that changes
the control under it without drawing anything (its text not shown) left
the window stretched to the 1.5 s cap, so the next pen tap 1.8 s later
was swallowed; `drawnWithin` closes that, and a new test (a tap that
changes nothing, then a screen that opens a second later) fails on the
guard before it. The full suite passed on Qt 6.4.2 and 6.12.1 (3459).

Two more checks that round changed nothing. The guard's look-up of the
control under a press cost 0.08 to 0.24 ms on the board, review and new
game screens, on both Qt versions. A palm held on the screen's lower left
while a finger tapped opened Settings, flipped its toggle and moved Review
on, the same in the guarded build and the one before Round 141. On the
board's Actions sheet the palm's own lift closes the sheet, as any tap
outside it does, in both builds; a palm rejection the app has never had
would be needed to keep it open.

Round 144 ran the monkey with fingers. A scratch copy of tst_monkey.qml
tapped by touch, at real speed, and after 40% of its taps tapped the
same point again: three in four soon (0 to 350 ms later), the rest after
1 to 1.6 s. It checked every swallow against the window the last tap's
release and its first drawn frame allow, that a quick re-tap on a control
that had changed was swallowed and one on an unchanged control was not,
and that a slow re-tap was never swallowed. Four seeds of 1,500 steps on
Qt 6.4.2 and on 6.12.1 (about 4,700 touch taps) found no fault in the
guard: all 333 quick re-taps on a changed control were swallowed, none of
the 254 slow ones, and no swallow came later than 350 ms after the last
release. It did find a Qt quirk. On 6.4.2, 53 touch taps clicked nothing,
each within 334 ms of an earlier touch, and a second touch 50 ms later
clicked; on 6.12.1 none did. Reduced to two touch taps on a bare
MouseArea, Qt 6.4.2 loses the second whenever it comes within the
double-tap time (400 ms) of the last touch a MouseArea took, near the
same point (a touch a TapHandler takes in between does not count, one
on another MouseArea does); 6.5.3, 6.7.3, 6.8.3, 6.9.3 and 6.12.1 click
both, and a TapHandler clicks both on every version. The
tablet's SDK needs Qt 6.5 or later and AppLoad already calls a Qt 6.7
function, so only the emulator image (Qt 6.4) shows it; nothing in the
app handles a double click, so on the tablet's Qt a quick second tap is
an ordinary tap. The touch copy is not part of the tree: tst_monkey.qml
is the stress suite's judge, and its mouse taps stay as they are.

Round 145 did the same for gestures. The suite drives every swipe and
drag with the mouse; scratch copies of tst_swipe_gestures,
tst_eink_paged_flickable, tst_components and tst_app_message_routing sent
each of their 38 presses, moves, releases and drags as a touch point
instead (page swipes, the refresh swipe, held rows, board drags and
square-to-square moves). All 1,032 tests passed with fingers on Qt 6.4.2
and on 6.12.1; with the finger's release left out, 21 of the first three
files' tests failed, so the touch path was the one tested.

Round 146 went to Qt 6.7.3, the oldest release AppLoad's calls allow and
so perhaps the tablet's. The full suite passed there (3459), as did the
monkey (four seeds of about 1,480 steps), the takeback races (seeds 1 to
60) and the screen soak (800 cycles, memory steady at about 123 MB from
the second reading on). The touch monkey on 6.7.3
flagged three taps, and all three came from the scratch copy, not the
guard. Two came from mixing in mouse events: covered controls, swipes and
the probes after a turn still used the mouse. QtTest dates a mouse click
by its own counter (1, 503, 1004 and so on) while a touch carries the
real time since start, so the two are on one scale by chance and the
guard's last tap could be a mouse tap the copy never saw. The tablet has
no mouse. The third was a release QtTest moved: it maps an item's point
afresh for the release, and a pending relayout of New game, run while the
press was being handled, moved the variant choice up 158 px, so the touch
lifted 158 px from where it pressed and the guard rightly kept no tap. A
finger lifts where it pressed. With every event a touch and the lift at
the press point, four seeds of about 1,720 steps on 6.4.2, 6.7.3 and
6.12.1 (9,562 touch taps) came out clean: all 445 quick re-taps on a
changed control swallowed, none of the 365 slow ones, no swallow later
than 352 ms. A relayout moved the pressed control from under the still
finger 17 times; in the 15 the copy checks (two were covered controls)
the control pressed still took the tap. The only taps
lost were Qt 6.4's quick second taps (32, none on 6.7.3 or 6.12.1).

Round 147 closed a gap in the guard: a tap far from the first, made
before the first tap's answer was drawn. Screens are built inside the
tap's click handler, so on a slow tablet a finger that taps elsewhere
during the build (a re-tap a hand's width along a wide button, or a
finger already on its way to the next choice) waits in the queue and is
then delivered onto the new screen's controls. The guard let it through
because it was more than `doubleTapRadius` (48 px) from the first. It can
be worse than an unseen control: right after Settings is built and before
its layout runs, the point where Dark mode's switch is going holds
Settings' Sign out. Such a press is now swallowed when it lands on a part
of the window that answer brought up (the design note above has the
rule). Four tests (six cases) were added to tst_double_tap.qml, a judge
file; only lines were added, none changed:
- a far tap made during an 800 ms build of Settings is swallowed, and so
  is the next one before any frame (touch), but not for a mouse or a
  window that reports no frames;
- one made after the frame counts;
- a quick g1–f3 move before any frame counts;
- a far tap on the board's Actions sheet before it was drawn is
  swallowed.

Against the old guard the two swallow checks fail. With Loaders not
counted as one level with what they load, or with the depth cut to 1, the
sheet test fails.

The all-touch monkey copy now allows a far swallow only before the last
tap's frame. It ran four seeds of about 1,730 steps on 6.4.2, 6.7.3 and
6.12.1 (9,744 touch taps) with nothing flagged:
- all 474 quick re-taps on a changed control were swallowed, and none of
  the 341 slow ones;
- the 185 far swallows all came before the last tap's frame (the copy
  flags any other). The 20 logged in one seed came 0–5 ms after a
  release, at machine speed, and landed on what the last tap had opened
  (Review's menu sheet, the PGN export dialog, a new screen's back
  button) or on the copy's own throwaway probe areas, made that moment.

The full suite passed on 6.4.2, 6.7.3 and 6.12.1 (3465), and the stock
mouse monkey (four seeds of about 1,480 steps on 6.12.1) passed too; a
mouse press takes no parts.

An independent review of the commit then found two ways round it, both
reproduced: a blind tap made during the build (on a blank spot of the
unlaid-out Settings, or on the top bar's title, where nothing takes a
press) counted, took the window's parts afresh with Settings in them,
and so let the next tap through to Sign out; and a slide the guard had
swallowed, or any drag or cancel, dropped the first tap altogether. Taps
that count while the answer is undrawn now carry the first tap's parts
on, and a drag or cancel then leaves the first tap standing. A frame
drawn while a finger is still down retakes that finger's parts, since it
has seen the answer by then. Two more tests (four cases) pin these: a
blind tap, a swallowed slide or a cancelled touch during the build, then
a tap on Settings, still swallowed; and a frame drawn under a held finger,
then a quick tap on Dark mode, counted. Each of the four changes, taken
back alone, fails its case. Two of the review's points were left then as
known limits, both shared with the longer window that came before: wall
times read from `Date.now()`, which a change of the tablet's clock moves,
and a threaded render loop's frame signal for a frame synced before the
tap, reaching the guard after the release. Round 149 measured the second
and closed both (below).

With the fixes, `tst_double_tap.qml`'s 30 tests and the full suite passed
on 6.4.2, 6.7.3, 6.8.3, 6.9.3 and 6.12.1 (3469; the 6.4.2 run made with
monkeys running beside it), and the stock mouse monkey passed four new
seeds of about 1,480 steps on 6.12.1. The all-touch monkey ran seeds
9561–9564 again on 6.4.2, 6.7.3 and 6.12.1 (about 1,740 steps each, 9,879
touch taps) with nothing flagged: all 472 quick re-taps on a changed
control were swallowed and none of the 365 slow ones, and the 161 far
swallows all came before the last tap's frame. Seeds 9581–9584 on 6.8.3
and 6.9.3 (6,520 touch taps) gave the same: 312 of 312 quick re-taps on a
changed control swallowed, none of 205 slow ones, and all 119 far swallows
before the frame. Two stops on the way were the copy's own. Its
far-swallow log named the last tap's control after the tap had replaced
it, and `String()` of a deleted control throws on every Qt tried here
(6.4.2 to 6.12.1), though its properties read as undefined; a 6.12.1 run
was the first to stop on it, and the copy now catches it. And one 6.7.3
run under load stopped on a "tap not delivered" at the board's Home back
button, with the guard's swallow count unmoved. On a live board that
button shows only while a wait such as the move-submission cooldown runs,
and a touch held across the wait's end loses the button under it; that was
reproduced alone, the guard swallowing nothing. The step is timing-bound:
most loaded reruns of the seed reached another control there. Of the eight
runs seen to reach the back button, the first included, two lost the tap
that way: two of the four with the fix, none of the four with the guard as
pushed. The loss does not pass through the guard, which takes a press only
by swallowing it, and a swallow always moves the count. The copy, like the
stock monkey, counts only a destroyed control as gone, not a hidden one,
so it reports such a tap as not delivered;
`frontend/stress/tst_monkey.qml` shares that and the unguarded control
name after a probe tap, and is left as it is (Round 148 put a checked
patch in `docs/proposed-test-changes/`).

The parts stop at three levels for cost. A snapshot taken at every finger
press of the visible items three levels deep costs 0.02–0.05 ms here,
less than the guard's look-up of the control under the press (0.09–0.34
ms). The whole window costs 1.7–3.4 ms (Settings has 975 visible items,
the board about 600), which would be tens of milliseconds on the tablet.
New game's mode sections sit at level 8, so a far tap made before a mode
switch is drawn is not covered. An in-screen switch draws within a frame
or so; a new screen is what can take most of a second.

Round 149 took up the two timing limits. A threaded render loop runs here
under Xvfb with Mesa's software OpenGL (`QT_QPA_PLATFORM=xcb
QSG_RENDER_LOOP=threaded`; the newer Qt wheels need `libxcb-cursor0`,
unpacked into scratch). There the window's afterAnimating,
afterSynchronizing, afterRendering and frameSwapped come in that order for
every frame, the last three queued from the render thread, so a release
handled between a sync and its frame's signal takes that frame. With the
app's Settings toggle tapped by touch 40 times, holds of 0 to 80 ms, and
2,500 faint rounded rectangles behind it so that a frame took about 170 ms
to draw, the first frame signal after the release belonged to a sync made
before it on 16 of 40 taps on 6.4.2 and 15 of 40 on 6.12.1, and the guard
dated the answer 0–7 ms after the lift instead of the 157–237 ms its frame
took: the longer window and the far-tap window were lost on those taps.
The guard now counts syncs: a sync's own signal always comes before its
frame's, so each frame signal belongs to the last sync reported before it,
and a frame whose sync was made before the release (reported by then, or
asked for and not yet reported, at most two) is passed over. The asked-for
count never drops below none: a guard made mid-frame, as each test's
`fresh()` makes one, heard a sync reported that it never heard asked for,
and with plain totals stayed one behind for good, which the first threaded
run of the new tests showed. A frame signal repeating a sync already
reported counts as before (the tests send bare frame signals; nothing in
the app animates on the render thread). With the change the same runs
dated every one of those taps at its own frame (12 of 40 stale first
frames on 6.12.1 and 15 on 6.4.2, each dated within 1 ms of its frame).
Wall times now come from SteadyClock: by the code, the clock set back
between the two taps of a double tap made the wall gap negative, which
both rules took for no double tap, so the second tap went through (a test
can only set back SteadyClock's stand-in, which the old guard never read).
A clock set forward is left as it was: with event times that stand still
in a sleep, as a monotonic clock's do, it cannot be told from one, and a
tap after a sleep is a choice. Set forward between a tap's lift and its
answer's frame, it reads as a slower answer (as it did with `Date.now()`):
the double-tap time grows by the step, up to `wallLimit` (1.5 s), and a
far tap on what the answer brought up, made within the step after the
frame, is swallowed as made before it. Only a step that leaves the wall
less than twice `wallLimit` past the lift does this, and it has to land in
the fraction of a second before an answer is drawn; the cost is one tap to
make again. The all-touch monkey on a threaded loop showed it (6.7.3,
seeds 9607–9611): a timer it fires moves the stand-in clock on, and when
that fell between a tap and its frame the next far tap was swallowed just
after the frame. Its copy had skipped such taps only when the clock's net
shift grew; it now skips them after any forward move.

Four tests (five cases) pin it in `tst_double_tap.qml`: a frame whose sync
was reported before the release, or asked for before it and reported
after, leaves the answer undrawn and a far tap on Settings swallowed,
while the next sync's frame marks it drawn; such a frame does not show the
answer to a finger held through it; the clock set back a minute between
two taps still has the second swallowed; and an hour's jump of the wall
clock with event times standing still lets the tap through. The guard as
pushed fails four of the five cases, and each of six changes to the new
code, taken alone (no stale check, `Date.now()` for SteadyClock, no
pending syncs, one seen-sync for both signals, the held finger's parts
retaken before the check, an unclamped pending count), fails at least one
on a threaded loop. The file passes (35) on 6.4.2, 6.5.3, 6.7.3, 6.8.3,
6.9.3 and 6.12.1, and on the threaded loop on 6.4.2, 6.7.3 and 6.12.1; the
full suite passes (3474) on 6.4.2, 6.7.3, 6.8.3, 6.9.3 and 6.12.1, and the
stock mouse monkey passed seeds 9595–9598 on 6.12.1. The all-touch
monkey's first runs with the change flagged far swallows made just after a
frame: its time monkey "fires" a timer by moving SteadyClock's stand-in
wall clock on by the timer's interval with no event time passing, a
forward clock step the guard now sees (it read the real clock before), so
the copy no longer judges a swallow across such a move and counts it
instead. Its seeds 9591–9594 then passed on 6.12.1 and 6.7.3 (6,655 touch
taps): all 294 quick re-taps on a changed control swallowed, none of 280
slow ones, all 108 far swallows before the frame, and 37 swallows across a
moved clock.

Round 150 had the change reviewed afresh and ran the all-touch monkey on a
threaded loop (Xvfb, `QSG_RENDER_LOOP=threaded`). The review found one
regression and two gaps, all fixed in `DoubleTapGuard.qml`. A tap counted
while the last tap's answer was undrawn (a blind tap, or one on a control
already there, which carries the last tap's parts) reset the syncs made
before the tap, so the answer's frame, synced between the two and reported
after the second, was passed over: until the settle time ran out, a tap on
the Settings the player could see was swallowed, which the guard before
round 149 let through. Such a tap now keeps the last tap's syncs. One
afterAnimating whose sync never comes (Qt's basic and threaded loops emit
it before `beginFrame` and give up the frame if that fails; not seen here
on any Qt) left a sync counted as pending for good, which passed over the
first frame of every later answer; the settle timer now drops any sync
still pending, since Qt hands on a queued sync report before a timer, so
it costs one answer at most. And on a threaded loop the GUI thread is free
while the render thread draws, so an answer frame slower than the settle
time (250 ms) was dated by the timer; the timer now waits for a frame
synced since the tap and still being drawn, up to `wallLimit`.

Three tests (four cases) pin these in `tst_double_tap.qml`, each firing
the settle timer by hand, as the time monkey does, so that the window
draws no frame of its own meanwhile: a blind tap between the answer's sync
and its frame keeps that frame; a slow answer frame dates the answer, and
one never reported waits no longer than `wallLimit`; and a sync never made
costs one answer at most. The guard as of round 149 fails all four cases,
and taking out each of the four parts of the fix (the kept syncs, the
dropped pending count, the wait for a frame being drawn, its `wallLimit`
bound) fails the case meant for it.

The review also left limits that need nothing the app does: a loop that
never sends afterAnimating is covered only for a sync reported before the
release, so the line in the tablet checklist below now says so; and a
redraw with no sync of its own (Qt's threaded loop redraws for Animators
while the GUI thread is busy, and a window grab syncs without
afterAnimating) would count again or count short. The app has no Animators
and takes no grabs.

The monkey on the threaded loop also needed two fixes of its own (in its
scratch copy). Its record of the last tap, rebuilt when a frame came,
dropped the count of forward clock moves its skip read, so after any frame
it judged swallows across such a move; and its word of a frame and the
guard's come as two queued calls, which Qt can hand on a pass apart with a
tap in between, so it now allows a far swallow within 30 ms of the frame
it saw (counted apart), well before e-ink could show the frame. A swallow
it flagged 8 ms after the frame, with the guard's frame matched to the
right sync, was that.

With the fixes, `tst_double_tap.qml` passes (39) on 6.4.2, 6.5.3, 6.7.3,
6.8.3, 6.9.3 and 6.12.1, and on the threaded loop on 6.4.2, 6.7.3 and
6.12.1; the full suite passes (3478) on 6.4.2, 6.7.3 and 6.12.1. On the
threaded loop the round 149 reproduction dated each of the 14 of 40 taps
that saw a stale frame first at its own frame (179–239 ms after the lift),
and the all-touch monkey passed seeds 9607 and 9609–9613 on 6.7.3 and
9601–9604, 9614 and 9615 on 6.12.1 (9,689 touch taps): all 382 quick
re-taps on a changed control swallowed, none of 320 slow ones, and all 637
far swallows before the frame, none of them inside the 30 ms allowance.
Offscreen on 6.12.1 it passed seeds 9616–9619 (3,327 taps; all 167 quick
re-taps on a changed control swallowed), and the stock mouse monkey seeds
9620–9623.

Round 151 had that change reviewed afresh and ran the all-touch monkey on
the threaded loop on 6.8.3 and 6.9.3 too, and both found something; all
three fixes are in `DoubleTapGuard.qml`. On 6.9.3 the monkey saw a
deliberate second tap made 1.6 s after the first swallowed. The threaded
loop of Qt's software scene graph draws no frame for a sync that changes
nothing (its render-loop log says "no changes, render aborted", for about
a quarter of the monkey's syncs), and the settle timer, waiting on a frame
synced since the tap and still being drawn, waited on such a sync until
`wallLimit`, so the double-tap time grew by 1.5 s. (The 6.8.3 and 6.9.3
runs got the software scene graph because their runner scripts force the
offscreen platform, which has no OpenGL; asked for `xcb`, those runs were
offscreen all the same. The software loop skips such syncs on 6.4.2 and
6.12.1 too; the GPU threaded loop draws every sync on all of them. A
second review found the version split first written here was really
this.) It now waits once (250 ms more), and only on the first sync since
the tap: a later sync shows that one was dropped. The review found that a
tap on a control made while the last tap's answer was undrawn, which keeps
that tap's syncs since round 150, had its own answer dated by the last
tap's frame, synced before its release: a tap on the game-actions sheet it
opened went through before the sheet was drawn, and a re-tap on the Resign
it armed could confirm it before Resign's frame where that frame took
longer than the double-click interval. Such a tap now leaves its answer
undated until a frame synced after its release; a frame synced before
shows what it saw at its press, which then counts as seen. A carried tap
that nothing takes brings nothing up and adds nothing. And a lost sync
(afterAnimating with no sync) was dropped only by the settle timer, which
each counted tap restarts, so while taps came closer than 250 ms it cost
every tap's first frame; a timer of its own, which frames start and taps
do not restart, drops it now.

The monkey's copy needed a fix of its own: it took the first frame
reported after a release for that tap's answer, which on a threaded loop
can be one synced before the release. It flagged a swallow 52 ms after such
a frame where the guard had the board screen undrawn, rightly: the board's
frame was synced about 1 ms before the press. It now counts only a frame
whose afterAnimating came after the release, since the GUI thread is held
through each sync.

Five tests (seven cases) pin these in `tst_double_tap.qml`: a dropped frame
stretches no double tap, with and without a later sync; a carried tap's
own sheet is not shown by the first tap's frame, with that frame's sync
reported before or pending at the second tap; a carried tap's double-tap
time runs from its own frame; a lost sync is dropped while taps come
quickly; and a carried tap on a control sees the first answer at its
frame. The guard as of round 150 fails six of the seven (the last guards
the new code), and taking out each part of the fix fails the case meant
for it: the single wait (the dropped frame with no later sync, and round
150's frame never reported), waiting only on the first sync (the dropped
frame with a later one), the carried answers (both sheet cases and the
Resign re-tap), leaving out taps that nothing takes (round 150's blind
tap), the parts a frame shows (the carried tap on a control), and the
sweep (the lost sync).

A second review of those changes, before they were committed, found that
the sweep itself kept threaded loops drawing. Every frame's afterAnimating
started it, a timer's end asks the window for one more frame, and that
frame started it again: about nine frames a second for ever, the window
never idle, on the GPU threaded loop (6.4.2, 6.8.3, 6.9.3, 6.12.1, all
drawn) and the software one (syncs only); the basic loop is not affected,
so the suite could not see it. On the tablet that would be a panel that
never rests. Frames now start the sweep only while the settle timer runs,
which only a tap starts (it then waits once more at most), and the window
is still again within half a second of the last tap (0 frames at rest,
measured on both threaded loops). It also found that a frame reported
again with no
sync of its own never dated a carried tap's answer, against the rule
that on a loop reporting no syncs every frame counts: the carried rule
now applies, like the one above it, only to a sync's first report, and an
answer dated leaves no carried tap waiting. And it found three older
gaps, which the round 150 guard has too. A tap made before the answer's
frame but taken in after it (an app busy drawing takes input after) kept
the answer unseen, so for up to half a second a tap on the screen already
drawn was swallowed: it now takes the window's parts afresh, as a tap
whose finger was down through the frame does. (So a second such tap, also
made before that frame and taken in after the first, is judged against
what the first was taken in on, not against what was on screen when it
was made: it needs two taps made blind before one frame, the second a
finger's lift after the first.) A blind re-tap on the control the first
tap changed counted wherever it landed past the re-tap radius: Resign is
792 px wide, so a second tap a hand's width along it, made before
"Confirm resign" was drawn, confirmed the resignation (the review had it
land on Keep playing, which the button's column puts below only once laid
out). It is now the first tap's, as a tap on a part that answer brought
up is, and a blind tap elsewhere in between does not let it through: taps
that carry the first's parts carry the controls the taps before them
pressed too. And a quick tap onto a button just after a tap beside it
that nothing took was swallowed as a changed control: a tap that nothing
takes changes nothing under the finger, so it is now a choice (but see
the third review below).

Five more tests (eight cases) pin these: a frame starts none of the
guard's timers once the answer is drawn; a frame with no sync of its own
dates a carried tap's answer; a blind tap taken in after the frame leaves
the answer seen; a far re-tap along the button it armed is the first
tap's before that frame, a blind tap in between or not, and a choice
after it; and a quick tap after a miss is a choice, from a finger or a
mouse. The version reviewed fails seven of the eight (all but the re-tap
made after the frame), and taking out each part of these fixes fails the
case meant for it and no other: the sweep's gate (the timers), the
sync's first report and the clearing of carried taps (the frame with no
sync of its own), fresh parts for a press taken in after the frame (the
blind tap taken in after it), the rule for the control the first tap
changed (both re-taps made before the frame, and the armed Resign of the
third review's test below), and the controls blind taps carry, or a check
of the last tap's alone (the blind tap in between).

A third review, of the guard with those fixes, found two more, both new
with them. The quick tap after a miss let a triple tap whose middle tap
missed confirm an armed action: Sign out tapped and drawn armed, a quick
tap 12 px above it where nothing takes a press, and a quick third tap on
the button near that miss sent LogOut, where the round 150 guard
swallowed the third tap as a change from the miss. (Board actions are not
exposed: inside the sheet a background takes every press, so no tap there
misses.) A miss made within the double-tap time of a tap now keeps what
that tap pressed, and what it kept, and a quick near re-tap after the
miss on a control one of those changed is swallowed. A miss made later,
the armed button seen, keeps nothing, so a re-tap onto the button after
it is a choice, as the second review meant, and so is one after a miss
with no tap before it. And a frame that showed a carried tap's press
moved the parts on but kept the controls the taps before it pressed: tap
1 arms Offer draw, tap 2, made before tap 1's frame, arms Resign, tap 1's
frame is drawn with "Confirm draw offer", and a confirm far along the
armed draw button, made while tap 2's frame was still being drawn (up to
half a second), was swallowed. Each carried answer now names the control
its tap pressed, and the frame that shows that press drops the controls
of the taps before it, so the list no longer grows through a run of
carried taps either. The review also noted that the control rule asks
whether a control changed since a tap pressed it, not whether that tap
changed it, so a change a later carried tap made counts too; that is
harmless, as the window closes at the next frame, and the guard's comment
now says what it checks.

Three tests (six cases) pin these: a triple tap whose middle tap missed
is one choice, as when the middle tap lands on the button, and the third
tap a choice when the miss came after the double-tap time; the same with
touch taps through the app sends no LogOut; and a far confirm on a
control an earlier frame showed armed is a choice, where one along Resign,
armed and undrawn, is still the second tap's. The guard reviewed fails
three of the six (both missed middle taps and the drawn draw offer), the
version reviewed second fails 9 of the file's 58 cases and the round 150
guard 15, and taking out each part fails the case meant for it and no
other: a miss that keeps nothing (both missed middle taps), one that
keeps it however late it comes (the late miss), a frame that keeps the
earlier taps' controls (the draw offer), and one that drops the shown
tap's own (Resign). Judged as at round 150, a tap after a miss as a
change from it, the guard fails the late miss and both of the second
review's quick taps after a miss.

With all three reviews' fixes, `tst_double_tap.qml` passes (58) on 6.4.2,
6.5.3, 6.7.3, 6.8.3, 6.9.3 and 6.12.1, on the GPU threaded loop on 6.4.2,
6.7.3, 6.8.3, 6.9.3 and 6.12.1, and on the software threaded loop on 6.4.2
and 6.12.1; the full suite passes (3499) on 6.4.2, 6.8.3 and 6.12.1; and
at rest the window draws no frame on either threaded loop. The all-touch
monkey ran on the GPU threaded loop of 6.4.2, 6.8.3 and 6.12.1 and the
software one of 6.9.3: 32 seeds on the guard as it stood before the third
review (9670–9701: 25,444 touch taps; all 1,056 quick re-taps on a changed
control swallowed, none of 848 slow ones, and all 1,781 far swallows
before the frame, none inside the 30 ms allowance), then 8 on the final
guard (9702–9709: 5,717 taps; all 240 quick re-taps on a changed control
swallowed, none of 204 slow ones, all 397 far swallows before the frame).
Three seeds stopped, none on the guard. Seed 9680 (software loop) flagged
a swallow "with no earlier touch tap": the monkey's copy forgot its last
touch tap when the guard swallowed a swipe; with it kept, the seed passes
all 1,782 steps. Seed 9701 (GPU loop, 6.4.2) saw a text shown but not
drawn just after a screen turn, and it did not happen again: replays on
this guard and on round 150's passed 1,782 and 1,801 steps. Seed 9709
(GPU loop, 6.4.2) stopped at step 66 on a tap "not delivered" to the
screen refresh's own MouseArea, the one that blocks taps during the
flash, made 8 ms after the monkey's last tap at the same point: Qt 6.4 makes
that press a double click, which a bare MouseArea leaves, so it never
clicks (the loss Round 144 found; 6.5.3, 6.7.3, 6.8.3 and 6.12.1 click
it), and the flash ended before the monkey's retry 50 ms later. (The
monkey's "went through to what was under it" is fixed wording, not
something it checks.) The seed stops the same way on round 150's guard
and passes all its steps with slightly different timing; the monkey's
copy now notes such a loss on Qt 6.4, rather than stopping, when the
target leaves before the retry. A scratch probe put a MouseArea, a TapHandler and a
DragHandler under the flash and tapped during it (8, 24 and 100 ms apart,
by touch and by mouse). No MouseArea beneath saw a press on any version
from 6.4.2 to 6.12.1. A TapHandler beneath saw some taps on 6.5.3 only (in
three runs of four), and a drag reached the DragHandler on every version,
since Qt hands each press on to the handlers beneath once an item has
taken it. The app's only TapHandler is the guard's, above the flash, and
its page and refresh swipes judge a press by the topmost item that takes
it, here the flash's MouseArea. So nothing turns a page under the flash,
and a diagonal swipe begun during the flash and lifted after it asks for
another refresh.

Round 152 ran 22 more seeds on the final guard (9710–9731, on the same
four loops: 17,582 touch taps; all 715 quick re-taps on a changed control
swallowed, none of 620 slow ones, and all 1,255 far swallows before the
frame, none inside the 30 ms allowance), and all passed. A tap that did
not click, which the monkey retries, came 53 times, all on 6.4.2 and none
on 6.8.3, 6.9.3 or 6.12.1, and every retry clicked. Many were far from the
monkey's last tap: Qt 6.4 judges a touch press a double click against the
last press a MouseArea took (within 400 ms and 10 px), not against the
last tap. So the monkey's copy now keeps its recent presses that nothing
swallowed and logs, for each miss, whether one of them explains it: all
23 misses in the last six seeds were so explained. On Qt 6.4 it now notes,
rather than stops on, such a miss whose target leaves before the retry,
seed 9709's case; a replay of 9709 passed all 1,798 steps, its retry
clicking this time.

Round 153 swept DoubleTapGuard.qml against tst_double_tap.qml (scripts/
mutation-sweep.py): 223 changes, 165 caught, 58 unnoticed. Most of the 58
change nothing a person could see or the tests could reach: boundaries
moved by 1 ms or turned into equality (lines 142, 169, 211–213, 259–261,
267, 275–280, 331, 475); start-up values reset before first use (136,
151–153, 443); extra window parts recorded (230, 234) and other spellings
of the Loader and new-part checks (217, 243–246); the reach and size
helpers (181, 490–491); swallowing left set after a release, which the
next press works out again (369, 377, 383); and narrow carried-tap paths
(299, 406, 409, 415, 426). Three need what the tests cannot send: a touch
cancel Qt itself makes (506), a mouse click right after a finger tap
(211, 257), and a sheet nested deeper than the app has (173, 245: sheets
and dialogs sit at depth 2 under the guard's scope, screens at 1, the
dialog panel at 3). Seven were real gaps, and six new tests (11 cases)
pin them, each mutant failing only its meant case: a guard that has heard
of no frame keeps the plain double-tap time (framesReported starting
true); a quick tap where a slide lifted is a choice, not a re-tap (the
drag check's `&&`); a press cancelled once the answer is drawn, whether it
counted or was swallowed (the cancel condition); a quick re-tap on a
control it made checked is swallowed and one on a control left as it was
is not (the checked comparison); event times standing still, just inside
and just past the wall limit and a far tap after the answer's frame (the
wall limit and the far-tap gap); and a mouse keeps the plain double-tap
time (a mouse taken as a finger on the steady clock). The guard's comments
were reworded where they ran together; no code changed. tst_double_tap.qml
now has 69 cases, and passes on offscreen 6.4.2, 6.5.3, 6.7.3, 6.8.3, 6.9.3
and 6.12.1, on the GPU threaded loop of 6.4.2, 6.7.3, 6.8.3, 6.9.3 and
6.12.1, and on the software threaded loop of 6.4.2 and 6.12.1; the full
suite passes (3510) on 6.4.2 and 6.12.1.

RequestCooldown against
tst_request_cooldown.qml left 38 of 77 changes. The routing tests of waits
past Qt's timer limit catch the cap and the `sampledAt` hook, and two gaps
got tests then: a wait of no time starts nothing, and a count read again by
its own tick after a set-back is not moved back at the next look. That left
32. They were then run beside the original with Qt's timers stood in for by
a scheduler that fires them on a set millisecond, on time and up to 1 s
late, over 400 random scripts of 40 steps each (waits, outside writes,
sleeps, set-backs). Controls showed: a wider sleep margin in 122 runs, a
higher watch floor in 388; a wider tick margin in none, as a count's tick
leaves time only on a count past Qt's limit. Of the 32, 12 changed what the
app reads, and 3 more act only on counts past that limit (24.8 days). The
tests now pin each boundary to the millisecond, catching all 15:
- a 1 ms wait starts and runs out (the change turned it down; Home restores
  a wait with nothing left as one, and its queued read would never have
  run);
- a count ends at its last tick, not a 1 ms tick later (399 of 400 runs);
- a look up to 1 s late is not sleep, nor up to 1 s early a set-back (an
  end moved by the sleep's or set-back's size, up to 2 s);
- a wait reported in the same millisecond as a look moves back with a
  set-back (an end 5 s late in one run);
- a sleep found at the very time a count was read leaves its timer running
  (2 s late in one run);
- a sleep to the deadline ends the wait, and one 1 ms short of it does not;
- a wait 1 ms shorter than the one running is turned down;
- the watch looks after a thirtieth of the time left, to the millisecond;
- a capped count's tick allows 1 s, and one with 1 ms left runs on.
The 17 left changed nothing in any run: starting values and floors that a
wall clock near 0 would reach, a count's `repeat` (its tick restarts or
drops it), `seen` in `slept` (the look that calls it sets it again), the
check that a count was there when the watch saw a sleep (the watch runs only
while one is), `live` on a dropped count (a tick before it is destroyed is
ignored), a hand-moved `sampledAt` with no count, and the order of counts
that end together (nothing outside the file reads which one is `primary`).

ChessDisplay against tst_chess_display.qml and the replay, judgment and
History files left 141 of 405 changes. Tests added from them catch 120:
- clocks of an hour and more, and the correspondence clock's two units;
- when a correspondence clock's label next changes;
- results read for the side played;
- an archived game's details and their caption;
- rating changes of one and of no number;
- move entries without analysis or clocks;
- the board history: when a history is full, which move extends the one
  held, the ids that must follow, and a start in check;
- several plies read at once marking no move;
- a summary with counts but no accuracy.

History's clock-limit test catches 6 of the other 21, and a test of the
analysis values' edges catches a limit of 2^32. The 12 left outside the
clock-limit shortcut also ran beside the original on the same inputs, and
none gave any other result. The inputs:
- 141,114 position pairs from generated standard and Chess960 games, one to
  six plies apart, 11,119 of them castles;
- 172,000 pairs with pieces shifted at random;
- 1.8 million correspondence clock values;
- 80,000 judgment lines and 333,470 move rows and labels.

Five changes that do alter results ran with them, and all five showed. The
14 left change nothing:
- the day boundary, where both units divide evenly;
- the whole-minute shortcut, which the general case repeats;
- a one-move line, which cannot shorten;
- reading one past the end of the clocks or analysis (nothing there
  reads as none);
- a ply's parity moved by two;
- castle checks that would need two pieces on one square (a king that
  moved is both an origin and a destination; a rook on its king's file
  would stand on the king, or on f or d beside a king on g or c).

That run also found plies read at once marked as a castle that leaves the
king and rook off any castle's squares: 10,160 of 10,849 such readings on
those games, such as a knight move and a rook move marked as a castle on
e8. No screen shows such a jump, since the board and Review step one ply.
`castleSquares` now asks for the castle squares. A geometric check in
python-chess agrees with it on all 506 castles over the played and
shifted pairs, and single moves mark the same squares as before. A sweep
of `moveEndpoints` and `castleSquares` after the change made 75 changes,
and the tests catch 70. The 5 left ran beside the code on those pairs and
on every first-rank arrangement of a king and two rooks against every
later one (455,224 pairs), with no other result; they are the castle
checks above. A sixth had read as harmless but showed on that run (a
castle and a captured knight read at once), and is tested now.

The same pass swept MoveRequestGate, ClockStepper, ClockTickTimer,
ScreenRefresh, PostedSeeksNotice and RefreshSwipe. It found five gaps,
now tested:
- a move with no game;
- a board frame with no move pending (the board would drop its premove);
- the clock fields taking typing, and an empty one's steps;
- a diagonal stroke left on its control;
- the diagonal watch never taking a drag.

What survives there is defaults every user sets, looks, and state the
next press resets. The logic among it also ran beside the original:
- ClockStepper's seven step-search changes give the same next values,
  button states and clicked text at every value the three New game
  steppers can hold (1,347 states). One differs only below the first
  step: a negative minute, or days off their list, neither of which any
  field can hold.
- RefreshSwipe's cancel lines: real strokes give the watch only a grab
  and an ungrab on Qt 6.4.2 and 6.12.1. That holds when a control or a
  scrolling list takes the touch, and when the watch is hidden or
  disabled mid-stroke, so the cancel path never runs and both changes
  match the original. Each test run gets `MEMORY_MB` (3072) of address
space, so a change that allocates without end stops there, and
`TIMEOUT_S` (180) per test file: tst_app_message_routing.qml takes
about 290 s alone and more beside other runs, so give it 600.

Newer Qt: the tablet's Qt is newer than Ubuntu's 6.4.2, so run the suite
under a current release as well:

```bash
scripts/newer-qt-tests.sh 6.12.1
```

It takes Qt from the PySide6-Essentials wheel for that release (downloaded
once into `WORK`, default `/tmp/qt-wheel-VERSION`) and builds a small
qmltestrunner against it. Arguments after the version go to the runner, such as
`-input frontend/tests/tst_seek_screen.qml`. The suite passes under 6.7.3,
6.8.3, 6.9.3, 6.11.0 and 6.12.1 as under 6.4.2. PyPI marks the wheels
before 6.8.0.2 for older Pythons only (6.6 to 6.8.0 below 3.13, 6.4 and
6.5 below 3.12); the script then asks for an older Python's wheel, whose
Qt is the same (round 297). What changed there:
- From 6.9, a Column, Row, Grid or Flow stops drawing a child that it laid
  out hidden or with no size, and lets touches pass through it. It undoes this
  only when the same positioner lays that child out shown again. A child moved
  to another positioner keeps the state, blank and untouchable. New game moves
  its form rows between the portrait column and the turned screen's two.
  Turning back also takes every row out of the portrait column and puts it
  back in order. So New game lays out all four of the form's columns before
  and after each move (`settleColumns`), inner columns first: an outer column
  that laid out the time section before the section had laid out its own
  rows saw it empty, and a New game opened turned carried every clock tile to
  the left column dead. A column with nothing changed since its last layout
  does nothing. `test_rowsShownAsTheScreenTurnsTakeTaps`,
  `test_rowsShownJustBeforeATurnTakeTaps` and `test_openedTurnedTakesEveryTap`
  fail on 6.9 or later without that (Custom's steppers, Edit game setup,
  Cancel and the clock tiles stayed blank and dead), and pass on 6.4 and 6.8
  either way. The sign-in page instead moves its code's actions and "Sign in
  without a token" between plain holder Items that never move, so no
  positioner ever has them to hide (`test_turnedSignInSwitchesTakeEveryTap`).
  Prefer holders for a new move between positioners, or lay out like New
  game, and run its test here. The monkey (`scripts/monkey.sh` with
  `QMLTESTRUNNER` set to a 6.9+ runner) turns the screen and checks that
  every tap on an uncovered control lands, naming the culled row if not.
- Positioners place children just before a frame, and a frame comes only
  after something on screen changes. Under 6.4 and 6.8 the New game screen
  kept drawing frames; under 6.12 it stops. So `verify(waitForRendering(x))`
  fails when nothing changed, and a click sent right after a row is shown or
  moved can land on stale geometry, or on a child not yet un-hidden. Tap
  through a helper that waits for a frame (`tap` in tst_seek_screen.qml), or
  lay the screen out first (its `init` calls `settleLayout`).
- A function queued with `Qt.callLater` still runs after main.qml's Loader
  lets its screen go. On 6.4 it runs to the end: New game, left as it opened,
  sent its replay as a challenge that no screen showed or would cancel. On
  6.12 it runs as far as its first method call and logs a TypeError. Queued
  screen work therefore returns first once the screen's `discarded` is set
  (in `Component.onDestruction`). Give any new queued call the same check.
- From 6.8 the JavaScript collector works in steps that the event loop drives
  (`QV4_GC_TIMELIMIT=0` turns that off). With no time between screens it
  falls behind: the screen soak grew past 600 MB in 800 rounds on 6.12 with
  `wait(0)` between them, and stayed flat with the collector working in one
  go. A forced `gc()` does not catch it up either. On the tablet, screens are
  seconds apart, so the soak now runs the event loop for `PAUSE` (50 ms)
  between rounds. 10 ms was not enough. The app runs inside xochitl's
  process and cannot set the collector's environment.
- In 6.8.3, 6.9.3 and 6.12.1 (not 6.4.2; releases between untried), a function
  given to a screen in Loader `setSource`'s property map, a `Qt.binding`
  included, outlives the screen together with the scope it was made in; one
  assigned in `onLoaded` goes with the screen. Review got its cooldown
  bindings and way back to History that way from the GameMoves handler and
  kept about 40 KB an opening without end (the screen soak section has the
  figures). Give screens functions in `onLoaded` only.
- From 6.11 (6.11.0 and 6.12.1; 6.10.1 and earlier deliver), a touch outside
  an item skips the item's children once Qt has seen them all inside it. Qt
  looks again only when a child itself moves or resizes, not when the item
  shrinks or a grandchild moves out. A touch area that reaches past any
  ancestor can then miss touches on that part, though it is drawn. Beside the
  cards the live board used to hang below its column, which was only as
  tall as the cards; it took every tap only because the board itself
  resized in each turn. The column now takes the board's height too, and
  the toolbar and the prompts docked under the cards start at the cards'
  end (`cardsBottom`). `tst_touch_bounds.qml` opens each screen and the
  states that add controls (sign-in code, link and token entry; Home with
  invitations; History; New game in each mode and with a custom clock;
  Settings; the live board with its Actions, Moves, offers, result and
  Explore; Review with its menu, Explore, opening explorer and PGN export)
  on all six canvases, turns the tablet, and checks that no shown touch
  area (mouse area, button, field, list or pointer handler) reaches past an
  ancestor; the old board column fails all 36 live-board rows.
  `test_aLandscapeSurfacePutsTheBoardBesideTheCards`
  checks the board beside the cards the same way, and the monkey checks it
  after every step of random play. Settings' board preview reaches past its
  card's column by design, but takes no touches. Keep touch areas inside
  every ancestor, padding included.

Always also run:

```bash
git diff --check
```

Minimum emulator smoke test:

1. Home → History → open a game → top bar ‹ History → top bar ‹ Home.
2. In review, tap moves in the score sheet and use previous/next plus first/last from Menu.
3. Request Cloud evaluation from Menu and verify the eval and best line.
   Open Opening explorer from an early position, compare the two databases,
   and select a continuation to verify it enters Explore from that position.
   Export a PGN and verify the saved file from the dialog path. Export a
   variant directly from Game History if its review is unavailable.
4. Enter Explore and make a tap move and a drag move. Use previous to back up,
   try another move, then select both lines. Reopen the review and verify the
   saved lines are listed under Lines from any move. Delete one line.
5. Start or resume a game and verify orientation, legal targets, promotion,
   premove behavior, fixed-width clock alignment, top status, and that the top
   bar's ‹ Home appears only after GameOver in a timed game. In a
   correspondence game it appears between moves, and Next game opens the next
   game awaiting your move.
6. Verify abort is shown only through the first ply; after both players move,
   verify draw/takeback availability and that resign replaces abort.
7. In a human clock game, rated or casual, verify Give opponent 15s; confirm it
   is absent for AI, tournament, and unlimited games and once the opponent has
   two hours. In a correspondence game, once the opponent has used an hour of
   their turn, verify it reads Reset opponent's clock to N days and ends with
   Opponent's clock reset to N days.
8. Verify incoming draw/takeback accept and decline, outgoing takeback cancel,
   and opponent-left claim actions. Against Stockfish, verify Take back move
   appears after two plies, rewinds the board without a pending offer, and that
   no draw offer appears.
9. Open Actions, Moves, move confirmation, and review Menu;
   verify each shared in-canvas dialog fits and scrolls.
10. In an eligible arena game, verify Berserk requires confirmation and
    disappears after success or the local player's first move.
11. Confirm a server-backed action; verify Actions briefly reads `Working…`,
    cannot be tapped twice, and returns to its authoritative state.
12. In a casual computer game, submit a move and immediately tap a second move.
    Verify `Submitting e2–e4` appears, only the first request reaches Lichess,
    and input unlocks when that exact move arrives in `BoardState`.
13. With Settings → Confirm moves on Correspondence, play a move in a
    correspondence game: the board shows it played (try a capture, castling
    and a promotion), Cancel restores the game, Confirm sends it without a
    second repaint. A real-time game sends at once; Always confirms there too,
    but not in bullet, and no choice confirms against the computer.
    In the same game, open Actions → Explore position, try moves for both
    sides, step back with previous, and return with Back to game. Nothing may
    reach Lichess while exploring.
14. Check both light and dark modes.
15. In Settings, select every board palette and piece set; verify the mini board,
    live board, review board, captured pieces, and promotion picker stay in sync.
16. In New game, choose Days and post a Quick pairing seek: the action reads
    `Posting seek…`, then Home shows `Seek posted: N days per move` until
    Dismiss. Post another and tap Back while it is posting: the notice still
    appears once Lichess answers (or `Seek not posted` if Lichess refuses it),
    and New game says the seek is still being posted until then. Challenge a
    friend by Days and verify the usual wait.
17. With an established rating at the chosen speed, choose Opponents ±200 and
    find an opponent: the waiting panel names the range (one reaching 2900
    reads `Opponents N+`). A provisional rating shows the note instead.
18. After a seek game, verify the result card's Rematch challenges the same
    opponent with the same terms and colors swapped, and New opponent seeks the
    same clock. Tap one during Lichess's game-creation cooldown: the terms wait
    in New game's form. Send a chat preset from Actions and from the result
    card, and verify the opponent's line shows on the status line.
19. In an analysed review, use Next inaccuracy/mistake/blunder in Review
    options and Next › in the judgment line; verify the best-move arrow and the
    judgment badge on the board, and Refresh screen in Review options.
20. On Home, New game, Settings, Game History and a paged dialog, swipe
    left/right (at least 160 px, away from the screen edges) to turn one page
    each way; a swipe on the board or a text field must not turn a page.

## UI rules that matter

- The board is the primary surface. Frequent review actions stay in one compact
  line directly below it: Menu, Explore, previous, next, Lines. Explore keeps
  the same slots with Exit in place of Explore. Its chevrons walk the
  candidate line: after Previous or Line start, Next walks back into the line
  stepped back over, even at a game position where Lichess's analysis board
  would take the game's move. Those stepped-over moves stay in the Candidate
  line in muted ink, so the screen shows where Next leads. The game's move is
  one tap away in Game moves (the outlined one too: it leaves the line for
  that position), and taking it keeps the line in Lines.
- Board palette and piece-set IDs are centralized in `BoardStyle.qml` and
  validated again in `backend/src/settings.rs`. The preview and gameplay boards
  use the same `BoardSquare` renderer; do not create a settings-only imitation.
- Result, termination, speed, variant, clock, annotation, and move-row display
  mappings live in `ChessDisplay.qml`. Live and review history both render the
  same `MoveListRow`; do not reintroduce screen-specific move tokens.
  The live Moves dialog keeps its rows in a `ListModel` that `syncRows()`
  changes in place: a move fills in or adds one row and a takeback removes
  only its own, so an open list neither rebuilds nor redraws the other rows.
  Binding the Repeater to `moveRows()` rebuilt every row on each move, which
  took 1.7 s per move at 600 plies on a desktop.
  Game History cards keep result and ratings in view, elide long opponent
  names, and omit the analysis line when the game has no analysis.
- `EinkPagedFlickable` uses the same page starts for navigation and numbering.
  It keeps supplied section starts, adds pages across gaps, and reaches the
  final content. A page never starts in the spacing above a block, and in the
  default mode a card taller than a page breaks between its own rows (also for
  `rowPageStops(items, true)`, which `pageByRow` dialogs use). Review can
  still reveal a particular row between starts. `showPageContaining()` keeps
  its row (`pageTarget`) until the reader turns a page or something else
  moves the view, and a page plan that changes meanwhile turns to the page
  that now holds it. A dialog's plan changes as it opens (its page bar takes
  room after the first layout), and Moves used to stay at a page start of the
  first plan: between pages, with the shown move cut by the bottom edge and
  the rows before it skipped (landscape, and portrait screens near 1100 px).
  With `keepRowsTogether` a changed plan keeps the page number, clamped by the
  new plan's own length: `pageCount` can still hold the old count when the
  plan changes, and a plan that lost the shown page (History's "Load older
  games" alone on the last page, gone once the archive ends) used to fall
  back to page 1, away from "No older games.".
- Live play keeps a fixed two-control strip below the board: Actions and Moves.
  Draw/takeback offers and disconnect claims change and highlight the Actions
  label. A correspondence or untimed game adds a third equal slot, Next game
  (N), while another ongoing game awaits your move (the next one after this
  in Home's order, wrapping round); never with a move on its way, an
  opponent's offer, or a past position shown. It opens through
  `openGame(gameId, true)`, which leaves this game and starts a new board, as
  Back to Home and Resume would, instead of switching the board in place.
  Rematches and event pairings open a new board the same way. A board handed
  another game in place anyway opens it as a new board would: its game-change
  path closes Game actions and Moves, stops drawing and drops a flip
  (`leaveGameView`), besides the game's own state.
- Turn, submission, check, premove, and connection status share one compact
  Fast-refresh line in the top player bar. A real-time game cannot navigate
  Home while playable; GameOver reveals the top bar's Back and the result
  card's Home. A game whose BoardState has `initial_clock_ms: null`
  (correspondence, untimed) shows Back between moves, but not while a move
  waits for Confirm, a promotion piece, or `MoveRequestGate`.
- Chat has no keyboard and no history (`GameChat.qml`, `backend/src/chat.rs`).
  The backend forwards a `chatLine` as `ChatLine` only when it is the player
  room's line from the opponent's own user ID in the attached game, flattened
  to one plain line; spectator, `lichess` system, your own echoed lines and AI
  games never arrive. The status line's right slot shows it, plain and elided
  at 30 px in its own UI refresh area, until your next move lands; the
  final-position notice outranks it. `SendChat` accepts only lila's presets
  (`START_PRESETS`, `END_PRESETS`) and keeps a sent log, for each account,
  of the 32 games used most recently, outside the game stream, so neither a
  reloaded frontend, a return from another game (each visit is a new board)
  nor a return to the account can send one twice; main.qml's `chatMemory`,
  also kept per account through sign-outs and switches, shows those presets
  sent on the new board. Start presets sit in Actions while fewer than five
  plies have been played since the game's start, lila's `steps.length < 6`
  (the strip slot holds the recent moves); end presets take the blank status
  band beside the result card, above the result dock and behind the same
  `TapGuard`, so the card keeps its rows. Their label ("Say", "Paused",
  "Not sent") keeps the room of its widest word, so the presets beside it
  stay where they are as it changes, and a sent preset whose cell is too
  narrow for its words and its check on one line takes two inside the same
  96 px button (Round 223). The opponent's line that band
  held moves onto the card under the result while the card shows
  (`gameOverChatLine`: one plain elided line, within the dock's room, kept
  blank on the card from the start wherever the opponent can write and the
  blank line leaves the dock where it is, so a line that comes neither grows
  nor moves the card; where it would move the dock up over the board, or
  beside it onto a card's place and so take the end presets' band, or
  where the card with it would no longer fit under its dock, the line is
  laid out only when one comes; a probe at nine canvases with no, one and
  two notices found the dock where it was before the blank line on all 27
  and the line kept on 19, none of them paged by it) and back to the band on
  Show board. lila's board
  stream ends with the game's final state (GameStateStream's `onGameOver`),
  so a line the opponent types before the end shows there, and one typed
  after it comes from the backend's reads of the game's chat
  (`GET /api/board/game/{id}/chat`) for two minutes while the finished board
  stays open. A surface too short for the card
  below that band (beside the board, a dock over both cards) shows none
  there, as they would cover the card; Actions still has them. A preset
  that failed frees itself, and Actions' caption says why on up to two
  lines; when the POST's answer was lost but Lichess took the line, the
  backend's `ChatFailed` is followed by a `ChatSent` from the stream's echo,
  which marks it sent and takes back the failure if it was that preset's.
  After a 429, or a 503 naming a wait, the backend holds the account's chat
  and its `ChatFailed` carries `retry_after_ms`. main.qml's `chatCooldown`
  then holds every preset on every board, while moves and game actions go
  on. A board with no failure of its own says "Chat paused · Lichess is
  limiting chat. Try again shortly.", and the result's band says "Paused".
  A failure the wait named goes when the wait runs; any other stays.
  That wait and the game-action wait (`gameActionCooldown`) are each
  account's own, as the backend keeps them (Lichess limits each user):
  main.qml's `followGameWaits` sets them aside on `TokenVerified` when
  another account signs in, with or without a sign-out, and an account back
  again finds its own with the time it had left, less the time since on the
  clock (`RequestCooldown.knownLeft`), time asleep included. A clock set
  back while the account was away, or so lately that the wait's watch has
  not looked since, leaves that time unknown, and the wait is dropped
  rather than kept too long. The backend still holds it: since
  bd3bf15 it sends the action wait (`GameActionCooldown`) again right after
  `TokenVerified` while it runs, which `followGameWaits` has already
  handled, so it lands on the account that signed in, and a later or
  longer figure than the screen's wins. The chat wait has no message of its
  own; the refusal at the next try names its time left. A 429 that lands
  after the switch is kept for the account that met it, not shown to the
  other. The screen keeps the waits as long as it runs; a reloaded screen
  learns them again from the backend, which on a reload replays the action
  wait only while signed in. The screen takes a replayed one as the wait of
  the account that signs in, unless a sign-in is asked for first, as the
  account that met it is gone (`dropUnownedGameWaits`). The move wait stays,
  as the backend keeps one for the tablet.
- Player title/provisional data comes from the existing `gameFull` snapshot.
  History rows and Review mark a provisional opponent rating "(1555?)" from
  `opponent_provisional` (History) and `archive_opponent.provisional` (Review),
  and a finished board hands its own mark to Review; an absent flag shows the
  plain rating. Home's game rows have none: `account/playing` omits it.
  Presence, streaming, patron, and flair use one asynchronous `/api/users/status`
  request after that snapshot; never block or poll the authoritative game stream.
  `opponentGone` remains the live source for disconnect and claim state.
- Game-over result logic keeps Lichess's raw status internally, but the backend
  sends a human-readable termination label such as `Time forfeit` for display.
  As on Lichess, a draw is named from its final position (threefold, fifty
  moves, insufficient material, agreement) and a disconnection names who left.
  History reads the final position (`lastFen`) and, for a draw, the moves,
  which the backend replays and does not send on, so it names a threefold
  repetition as the live board and Review do; a draw nothing in the position
  or the moves explains, an agreement, stays a plain draw. The backend's
  real-game backtest holds History to the live ending for every draw but an
  agreement (79 repetitions across 5,816 arena and Swiss games).
- Live clocks and first-move deadlines refresh every 10 seconds above 60 seconds,
  every 5 seconds above 15 seconds through 60 seconds, and every second at 15
  seconds or less.
  A refresh is aligned with each transition into a faster cadence.
- Page actions use the 128 px `AppButton`; the board strip uses the visually
  smaller 96 px `BoardToolButton`, still about a 9 mm touch target.
- Every screen declares the top bar instead of drawing its own header or a
  bottom Back button: `readonly property string navigationTitle`,
  `readonly property string navigationBackLabel` (the destination in sentence
  case, empty for no Back) and `function navigateBack()`, which runs the
  screen's own exit (Seek cancels its search, Review closes its session).
  `main.qml` reads them from the loaded screen. TopBar objectNames:
  `connectivityBar`, `topBarBackButton`, `topBarTitle`, `topBarStatusDot`,
  `topBarAccount`, `connectivityLabel`.
- Icons come from the bundled `AppIconGlyphs.ttf` (a Material Symbols subset,
  rebuilt with `scripts/build-icon-font.py`). Use `Icon { name }` or a button's
  `icon.name` with `iconOnly`; do not draw glyphs from the device font.
- List rows use `ListRow` (whole row is the target, pressed inverts with Fast,
  96 px minimum); group two or more inside a `SectionCard`, or use
  `SectionCard { framed: false }` with `ListRow { flat: true }`.
- `AppDialog` asks `EinkFlash.js` for one Content refresh of the covered area
  when an overlay larger than a third of the screen opens or closes. A full
  manual refresh goes through `main.qml`'s `refreshWindow()` (a
  `ScreenRefresh` over the whole window, top bar included); screens receive it
  the way they receive `navigateTo` and fall back to their own area when
  created standalone in tests.
- Account-wide data that several screens show lives on the `main.qml` root and
  is bound into screens that declare the property, e.g. `speedRatings`
  (filled only from the newest ratings request, cleared on sign-out) for
  New game's "Your Rapid rating" line, and `accountOngoingGames` (game_id,
  is_my_turn and board_supported in Home's order, from the newest RequestHome;
  finishes remove a row and BoardState keeps its game's turn) for the live
  board's Next game. A turn seen between reads outranks a fresh read only if
  seen after that read was sent, and a cached list only if seen after the
  newest read the backend answered was sent (`accountGamesCachedThrough`),
  since the backend caches a read's list even when Home had replaced it.
  When such a turn differs from the cached row, or a board showed it change
  after that read was sent even if it came back (`changedAt`, the read out
  then; an account event starts it over, since its row joins the backend's
  cached list), or a board shows a newer position than the row's (moves
  made elsewhere), the cached row also loses its time left and takes the
  newest position seen as its thumbnail if it shows one
  (`HomeReadState.rowAfterTurn`). Home's list saved for a games wait does
  the same on a board turn or a newer board position. A blindfold player's
  rows come with a blank board (lila `JsonView.maybeFen`) but their real
  last move, so `positionMovedOn` compares last moves there (castling
  written king to rook or king to its square alike), and the update takes
  the last move while the board stays blank.
- The live board's recent-moves strip under Actions/Moves takes no part in
  board sizing: it hides when the canvas leaves no room, and docked prompts
  (confirmation, promotion, result) cover it.
- Landscape. AppLoad binds the app to xochitl's view size, and that view
  turns landscape with a Type Folio attached (see the platform notes). The
  stacked board would be a strip there (34 px squares on the Move's
  1696×954, 15 px in Review), so the live board and Review switch to a side
  layout, `sideLayout`, whenever it gives the larger board
  (`sideBoardRoom > stackedBoardRoom`; a short portrait screen keeps the
  stack). The board takes the full height at the left, as far as the panel's
  minimum width allows (`theme.liveSidePanelMinWidth`, and
  `theme.reviewSidePanelMinWidth`, which keeps two move pairs to a
  score-sheet line and every navigation slot a touch target). The panel
  beside it holds what stacks under the board in portrait:
  - live: the opponent's card with its status band, your card, the toolbar,
    the stopped-updates notice, the recent-moves strip and the waiting
    Review;
  - Review: the header, navigation, position panel and score sheet.
  Docked prompts take the panel under the cards (`dockX`, `dockWidth`), or
  your card's place as well when they need more room, or both cards' on a
  short surface, never part of a card (`sideDockTop`). Beside the board the stopped-updates notice goes to a
  dialog only when it overflows the panel (`panelRoomBelowToolbar`), and
  the board keeps its size. In Review the board is a sibling of the panel
  column, with `boardSlot` holding its place in the portrait stack. Beside
  the panel both boards set `BoardSquare.coordinateMinimumSize` to
  Theme.fontSmall, so their labels stay at 30 px on the smaller squares; the
  stack keeps 22 px. Portrait layouts are unchanged: the portrait audit's
  captures are pixel-identical before and after.
  `panelX` comes from the rooms (`sideBoardSize`), never from `grid.width`:
  the stacked grid follows the column the panel places (Review's
  `boardArea`, the live toolbar), so reading it left the panel over the board
  after a portrait-to-landscape turn (a dropped binding-loop update). For
  the same reason `panelRoomBelowToolbar` adds up margins and heights
  instead of reading `boardToolbar.y`. The stacked room counts the
  opponent's card with its full status band, so a stopped-updates notice,
  which narrows that band, never turns the layout.
- Sign-in in landscape (`LoginScreen.sideBySide`, width over height).
  Stacked, the scan page put its code on page 2 of 2 on the Move, and the
  token page's page 1 of 3 held the title alone. Now:
  - the scan code sits beside its steps, with the code's actions and "Enter
    a token instead" (compact) under the steps, level with the code's
    bottom, where they stay as the slot changes state (7 px modules on the
    Move, 8 px at 2160×1620 and 1872×1404);
  - on the token page the field and Sign in sit beside the steps and code,
    under the link (or the problem with the token) that shares the code's
    slot in portrait, and "Sign in without a token" sits under the steps,
    level with the code's bottom. The steps keep one line each and the code
    grows to 7 px modules on the Move, an error included;
  - a saved sign-in's rejection or the sign-out note sits beside the title
    (`noticeBesideHeader`), in the half of the header row the title leaves
    empty, instead of taking the code's height.
  The actions move with `parent` bindings into the lead column under the
  steps; `qrActions` wraps the scan page's actions so turning back puts
  them in their portrait order (`test_turningPutsTheSignInPagesBack`).
  `tokenFormWidth` leaves room for the code at its largest and never
  follows the code's size: the code follows the height the form shares, so
  a form that followed the code's laid-out width fed back into itself
  (binding loops on `tokenQrRoom` and the form's width). Portrait sign-in
  captures are pixel-identical.
- New game in landscape (`SeekScreen.sideBySide`: width over height, and at
  least sixteen touch targets across, so a narrower wide area keeps one column
  and pages). Stacked, the Move at 1696×954 showed only the mode picker on
  page 1 of 3, or of 4 with a custom clock. Now each mode is one page:
  - the mode picker runs four across (`SeekModePicker.columns`);
  - under it, `seekFormColumns` holds two panes. The time control tiles go on
    the left, four across with Days filling the rest of the last row
    (`TimeControlGrid.daysInline`, `daysWidth`), as tall as five across with
    Days on a row of its own. Everything else goes on the right: the
    opponent or strength, the custom or days steppers, Opponents, Casual or
    Rated and color, and the notes. The right pane takes 55% of the width,
    about the portrait form's width on the Move, so its rows keep their
    portrait proportions and no label is cut short ("Random" was at half
    width).
  `placeFormSections` moves the sections in landscape. Moving an item back
  appends it to its old parent, so turning back to portrait re-appends every
  child of the form and of the time section in the order recorded at
  completion, through a holder item rather than null, whose missing width
  the children's bindings would read (`test_turningPutsTheFormBack`).
  Portrait New game captures are pixel-identical.
- Home lists games in Lichess's order (`/api/account/playing`, `nb=50`, the
  most lila allows; a full list's count reads "50+", and `HomeState`'s
  `more_on_lichess` and `unlisted_my_turn` put `unlistedGamesNotice` above
  the rows, naming the games on your move left out; a games wait saves both
  with its rows, while a cached list carries neither, so only its "50+"
  shows until the read lands). A game a
  start event adds before the next read goes where lila's `Pov.priority`
  would put it: real-time before correspondence, your turn first. Among your
  turns a game with under 30 seconds left (aged to now) stays ahead of it,
  then it leads the games you have not moved in, then moved ones by time
  left; on the opponent's turn it is the freshest and leads
  (`home_goes_before` in `backend_app.rs`, `HomeReadState.goesBefore` in
  QML). Before your first move a summary carries the time its clock starts
  from (`unstarted_seconds_left`, which Lichess sends as `secondsLeft`) for
  this order only: it is never shown. A real-time clock stands still there,
  but a deadline ages (lila's `CorrespondenceClock` runs from the game's
  start), so QML keeps it in Home's clocks marked `unmoved`, which no label
  reads. A game with no clock counts as endless time, and `unmoved` on the
  summary says whether you have moved in it.
  A real-time row shows your clock only on your turn after your first move,
  as lila's lobby does; before it, "Your turn". An invitation from someone
  not signed in is from "Anonymous", and a list row that does not parse is
  skipped rather than losing the list.
- An invitation row shows what Lichess's challenge menu does: the
  challenger's title and rating ("FM EndgameStudy 2214", "?" when
  provisional), then the side accepting gives you, the terms and any rules
  the challenger set ("You play Black · 3 days per move · Rated · Standard ·
  No abort"). The side follows lila's `ui/challenge` view: the opposite of
  `finalColor`, or "Random side" when the challenger chose random, except
  from a position, where the side is already fixed (`challenge_your_color`
  in `backend_app.rs`). A From Position invitation also draws its start
  (`initial_placement`) beside the text, turned to that side, as lila's
  challenge menu does.
- Lichess marks a real-time invitation Offline once its challenger has been
  away 20 s (`ChallengeApi.sweep`) and leaves it out of `/api/challenge`
  until they are back (`setSeenAgain`, for up to 3 hours), with nothing on
  the event stream either way; its `accept` still takes it, into a game
  they may never see. So while a real-time invitation is listed, and for
  3 minutes after a list read from Lichess leaves one out unanswered
  (`HomeReadState.challengeSweepLinger`, kept for a Home opened again and
  cleared on sign-out, to catch a challenger who comes back), Home reads
  the list again every 25 s (`challengeSweepTimer`) unless something is
  wrong; a read shows nothing while it runs. A cached list leaving one out
  replays the backend's own removal after an event (a cancel, a start, the
  event of an answer from here, which can come before its reply), and an
  invitation answered from here does not come back, so neither starts the
  linger. One a read leaves out while its answer is under way starts it if
  that answer then fails (`HomeReadState.leftWhileAnsweringId`, settled in
  main.qml's `handleChallengeResponse` whichever screen shows by then) and
  no read listed it again meanwhile. An opponent's rematch offer does not count: lila makes it
  up for the event stream from its rematch cache, so the list never has it.
  Nor does lila say reliably when one goes: `Rematcher.no` drops the offer
  as it publishes `RematchCancel`, and `EventStream` looks the offer up only
  afterwards, so `challengeCanceled` seldom follows, and a decline from
  another device tells this account nothing. With no read for it, a
  withdrawn offer stays on Home and the finished board until tapped (it then
  goes as no longer available) or until its hour is up (lila's `Rematches`
  keeps an offer an hour; the backend's `REMATCH_OFFER_LIFETIME` matches).
  An accept Lichess answers "not found" comes back with `gone: true`: that
  invitation (or rematch offer) is no longer Lichess's, so it leaves Home's
  list and the board's card at once, joins `resolvedChallengeIds` so that a
  read already on its way cannot bring it back, and starts no linger.
- Home reads challenges the account sent from `PendingChallenges.outgoing`
  (lila's `out`; omitted when empty, and the section with it). lila lists
  status Created only (`ChallengeRepo.selectCreated`): a real-time challenge
  whose sender stopped pinging for 20 s turns Offline, leaves the list, and
  stays acceptable, and withdrawable, for three hours. The backend keeps one
  whose own connection dropped in `outgoing` itself (`ChallengeList.remembered`,
  as Home's read listed it, or else from the request's terms, so with no
  rating or title) and withdraws it (`withdraw_lost_challenge`: status read,
  then cancel, retried with backoff), sending a cached `PendingChallenges`
  without it once done. The row goes then, or when it is answered, starts,
  is withdrawn from Home or the three hours pass. It is also kept in the
  config folder's `lost-challenges.json` (`lost_challenges.rs`: account, row
  and the wall-clock time it was lost), so the same account's next sign-in
  lists it again and resumes the withdrawal; another account's sign-in
  leaves it on disk. A record lasts two days by the wall clock
  (`LOST_CHALLENGE_DISK_LIFETIME`), not three hours, since a tablet's clock
  can be wrong until it syncs: one older than three hours is listed and asked
  about once more, counted from the sign-in, and Lichess's answer (it no
  longer has an expired one) settles it. A token without `challenge:read`
  gets the withdrawal too: lila's `/show` refuses it, so the backend reads
  the account's games in progress (`/api/account/playing`) instead and
  cancels unless the challenge's game is among them. Home shows no sent
  challenges for such a token, only the refused read. lila lists by
  `challenger.id`, so a link from New game (`/api/challenge/open`, made with
  no challenger) never shows; a link made on the website does, as `open`.
  They show
  under the invitations as "Sent challenges": the opponent, or "Open
  challenge" for a link one (`open`), then the terms in an invitation's words
  (`HomeChallengeRow` with `sent`), with Withdraw beside the text rather than
  under it and no position board, so a correspondence challenge waiting for
  days keeps the games on the first page. New game's hint for a
  correspondence challenge points there. Withdraw goes through main.qml's
  `respondToChallenge("withdraw", id)` (`CancelChallenge`, lila's cancel),
  one answer at a time with accepts and declines and under the same
  response wait. Only `ChallengeCancelled` with that request id ends it
  (`challengeActionRequests` pairs each action with its reply). Cancelled,
  or failed `gone: true`, it joins `resolvedChallengeIds`, which filters
  both lists until a read omits it. A failed read keeps the sent rows with
  "Showing the last loaded challenges."; a refused one (no challenge
  permission) clears them with the invitations.
  The backend reads the challenge's status before any cancel, as lila's
  cancel aborts the game of a challenge just accepted. It answers
  `ChallengeCancelled` for one Lichess no longer has, or already declined or
  cancelled, and `gone: true` with "This challenge was accepted, and its
  game has started." for one whose game began: Home shows that message, and
  the game comes in from the account stream.
- Accepting an invitation whose board support is unknown first reads its
  details (`/api/challenge/{id}/show`). While that read waits
  (`challengeDetailsCooldown`, from `details_retry_after_ms` or a replayed
  `ChallengeDetailsCooldown`), only those accepts are held. Declines and
  accepts of invitations already known still go. The wait names its cause
  without a countdown, which would stand still: "Lichess is limiting
  challenge details" when it carries `wait_reason: "rate_limited"` (a 429),
  otherwise "Lichess challenge details are temporarily unavailable". This is
  the reverse of a response wait, whose default is the rate limit. When waits
  overlap, the one that ends last gives the cause.
- A sign-in wait (`signInCooldown`, from a waiting `LoginFailed` for the
  current try, a replayed `SignInCooldown` or a waiting
  `AuthenticationCheckFailed`) holds the code request and token entry for
  every account, through a change of sign-in method, and says why. One that
  carries `account_only` holds only the account that met it, which the
  backend refuses with what remains: the sign-in screen shows that refusal
  and stays open to another account.
- New game holds its actions for Lichess's game-creation waits. An outage
  holds every route (`matchCreationCooldown`), as does a wait whose route is
  not known. Lichess rate-limits the rest per address in two groups, and a
  limit holds only its group: seeks and computer games share setupPost
  (`seeksAndComputerCooldown`), challenges and open links
  challenge.create.ip (`challengesAndLinksCooldown`). A `SeekFailed` is a
  seek's; open links and computer games both answer with
  `MatchCreationFailed`, so main.qml notes each request's group as it is
  sent (`creationRoutesByRequest`); a replayed `MatchCreationCooldown`
  names its group in `held_routes`, or holds every route without it. A
  failure refused for a group's wait names it the same way (`SeekFailed`,
  `MatchCreationFailed` and `ChallengeCreateFailed` carry `held_routes`),
  which a `ChallengeCreateFailed` needs: without it a challenge's rate
  limit is the account's own. Each
  button and its notice go by its own group (`canSubmitSeek`,
  `canSubmitComputer`, `canSubmitOpen`, `canSubmitChallenge`), and a queued
  game by its kind. Only a real-time seek shares the computer games' limit:
  lila posts a correspondence seek without setupPost (`Setup.boardApiHook`),
  so the seeks' wait leaves it free, and a `SeekFailed` for a correspondence
  post with no `held_routes` holds every route, as the backend records it.
  A rate limit on a challenge to a player holds only that action, as
  Lichess limits those per account (`challengeCreationCooldown`, from a
  rate-limited `ChallengeCreateFailed` or a replayed
  `MatchCreationCooldown` with `challenges_only`). The tablet
  keeps that wait through a sign-out and drops it when another account signs
  in. The backend keeps it with the account that met it, and sends it again
  right after that account's next `TokenVerified`, so a wait that follows a
  sign-in is the account that sign-in named.
- Buttons on Home's list cards are `CardAction`s: a press only fires for the
  card it started on, even if the list reorders under the pen. Result and
  offer buttons sit behind BoardScreen's inline `TapGuard` for a second after
  they appear.
- Type and spacing come from `Theme.qml`: five sizes (caption 30, body 36,
  title 44, heading 56, display 72) with weight, not a few pixels, carrying
  emphasis, and gaps on a 12 px unit. Text uses the bundled Inter through
  `font.family: theme.fontFamily`, with `font.bold` as the only weight switch.
  The bundle is a subset: Latin with Vietnamese, Greek and Cyrillic, and the
  symbols the app draws. A character outside it draws from the tablet's own
  fonts, or as a box if they lack it, and a host with Inter installed hides
  that, as Qt falls back to the system Inter. So a new symbol in the app's
  words goes into the subset (`LICENSE-Inter.txt` has the command, which
  rebuilds the files byte for byte from Debian's `fonts-inter` 4.0), and
  `scripts/tests/test_bundled_fonts.py` checks the faces against every
  string literal in the frontend. Until round 155 the subset was Latin only,
  and an opponent's Russian or Greek chat line drew from the firmware's fonts.
  Widening it added about 85 KB to each face and changed no Latin text:
  HarfBuzz shaped 24,518 strings (the frontend's and backend's string
  literals and 20,000 random ones from the old subset's characters) with
  both builds, and all 17,063 with no combining mark came out the same,
  glyph, advance and offset. The 58 that differed paired a letter with a
  mark that now composes into one of Inter's Vietnamese letters. With
  only DejaVu installed, as on a tablet without Inter, the old build drew
  Cyrillic А, о, е, р, с and Greek Α, Ο, ο from DejaVu, in other shapes
  (each run a pixel wider than its Latin twin at 36 px), and the new one
  draws them exactly as Inter's Latin twins.
  `tst_theme_contrast.qml` holds every text color to at least 4.5:1 on the
  surfaces it sits on.
- The words are English, so dates and numbers are too, whatever language the
  tablet runs in (Lichess formats numbers by the language of its words):
  dates go through `Qt.formatDate` with a fixed pattern ("3 Dec 2026"), and
  grouped counts through `Qt.locale("en_US")` ("1,234,567"), never
  `Qt.locale()`, `toLocaleDateString()` or `toLocaleString()` without one.
  `Qt.locale("C")` drops the group separators. Running the suite with
  `LANG=de_DE.UTF-8 LC_ALL=de_DE.UTF-8` checks this.
- Dates are the tablet's own calendar days in its time zone. History's ages
  ("Yesterday", "3 days ago") count local midnights between the game and now,
  rounded, so a day of 23 or 25 hours across a clock change still counts as
  one. Keep both ends in local time (`new Date(y, m, d)`), never UTC fields,
  and write tests in local times too, so they hold in any zone. Round 154
  compared `HistoryFormat.dateLabel` with a Python `zoneinfo` reference on
  19,160 random pairs of times around every clock change of 2025–2027 and
  through 2026, in 12 zones on Qt 6.4.2 and in three of them again on 6.8.3
  and 6.12.1, and Review's full date ("Sunday, 3 May 2026") in four zones:
  no difference. The zones included ones whose midnight does not exist on
  change day (Santiago, Havana, Gaza), Lord Howe's half-hour change,
  Kiritimati at UTC+14 and St John's at UTC−3:30. The five test files that
  build dates pass in six zones, and the full suite passes (3510) with
  `TZ=Pacific/Kiritimati`, where the local date differs from UTC's for 14
  hours of each day. Running it with that zone checks this.
- Overlays use `AppDialog`, promotion uses `PromotionDialog`, and live/review
  notation uses `MoveListRow`. Extend these components instead of creating
  screen-local popup or button styles.
  Promotion Cancel discards the draft in live play and Explore. A premove's
  picker replaces the queued premove as it opens (chessground sets a premove
  before lila's picker shows), so Cancel leaves none queued; the picker stays
  open through the opponent's move, and the piece then chosen plays the
  premove if it is still legal. One opened on your move's preview records it
  (`previewFen`, `previewRequestId`) and goes as a queued premove does: it
  closes when the preview is rolled back (a rejected or unlanded move, in
  `rollbackMovePreview`) and stays through the preview and reply landing in
  one snapshot (`confirmsPreviewAndReply`).
- Abort, draw offer, resignation, and Berserk use `ConfirmAction`; keep their
  confirmation and cancel behavior shared instead of duplicating armed-state
  button pairs.
  Keep an armed action through clock-only snapshots while it remains
  eligible. A changed board or a hidden control requires a new confirmation.
- Accepting or claiming a draw and gifting clock time also use
  `ConfirmAction`. Critical confirmations use the shared dark full-fill state;
  do not add screen-local warning colors.
  The exception is the opponent's open draw or takeback offer, which is also
  answered on the top card's status line: Accept and Decline take one tap each.
  Those buttons and the result card's ignore taps for
  `Theme.liveDecisionArmDelay` after they appear (`TapGuard` in `BoardScreen`);
  the result card's do so again whenever the card's dock moves while it
  shows (a turn, or a line or notice it has no room for), so a tap aimed at
  one button cannot land on another that moved under it.
- Home's cards do the same when the list moves them (Round 214). After each
  layout, `HomeScreen.noteCardMoves` compares each invitation's and game
  row's top and height with the last layout's; a card that moved or changed
  height is guarded for `Theme.liveDecisionArmDelay`, and so is a card new
  to the list in a layout that moved one or on a place a card left in the
  same change (Ann's invitation replaced by Cat's, a game ending as another
  starts). A finger's or the pen's press on a guarded card's Accept, Decline
  or Withdraw (`CardAction`), or on a guarded game row, is void;
  `FingerPressWatch` (a lurking `PointHandler`) tells those from a mouse,
  which is not guarded: the tablet has none, and the Home tests click with
  the mouse straight after a list change. A first fill, a card added below
  the others, and page turns move nothing. The look is queued after the
  layout, so each press on a card runs it first (`pressStarting`): Qt's own
  event loop (without glib) hands on a press made while the move is drawn
  before queued calls. A card that left in one read and another arriving on
  its place in a later read are not guarded: the panel shows the empty
  place in between unless the reads come within its refresh, and the Home
  tests fill a just-emptied list and expect it to answer at once. A look
  queued as Home is let go returns (`HomeScreen.discarded`, Round 218).
  The place of one of Home's own controls outside the cards that went (the
  challenge list's failure card with its Retry, the action-error card, the
  seek notices, Retry ratings, Refresh all: `controlBlocks`) counts as a
  place a card left, so a sent challenge's Withdraw standing where Retry
  stood is guarded (Round 221). So does the place of one that moved (Round
  222): the failure card going moves the action-error card up, and sent
  challenges listed above New game's notices push them down, each putting a
  Withdraw where a Dismiss was. Only a card standing on such a place is
  guarded; on the portrait canvases a first invitation on an empty Home
  stands just above where Refresh all was and answers at once, while on the
  landscape one it reaches into Refresh all's upper edge and is guarded.
- Settings does the same for its rows (Rounds 215–216). A refused save
  turns the page to the switch it put back and its notice, and Dismiss,
  plan the pages anew. `SettingsScreen.noteRowMoves` compares the rows shown
  whole on the page, down to where the page is cut at the next one's start
  (`visiblePageHeight`), with the last look. Rows that moved without the
  reader turning a page (`readerMoved`), every row new to the screen (the
  notice among them), and the page bar when the notice's coming or going
  moves it (`EinkPagedFlickable.pageControls`) are guarded for
  `Theme.liveDecisionArmDelay`. `MovedPressGuard`, over the pages and the
  notice and under the choice dialogs, voids a finger's or the pen's press
  there (built like `DoubleTapGuard`'s swallower) and runs the look first.
  The look itself runs once the next frame's layout has run
  (`MovedPressGuard.lookDue`, on the window's `afterAnimating`): queued with
  `Qt.callLater` it ran before the column had laid out what a change added,
  and read the Sign out row short of the Cancel its arming had just put in
  the room the plan keeps for it. A look taken while rows overlap is a
  layout under way (the screen just made) and is skipped. A failed sign-out
  guards its row for a moment, as its reason grows the row below the button.
- Every dialog does the same for its rows (Round 217): an answer from
  Lichess puts the opponent's takeback or draw answers at the top of Game
  actions, a list fills in above Close. `AppDialog.noteRowMoves` runs after
  each layout of the card (its rows, scroll, size), compares the rows shown,
  the page bar and the footer with the last look, and guards rows that moved
  or are new for `Theme.liveDecisionArmDelay` with a `MovedPressGuard` over
  the dialog. The reader's own changes are left alone: arming a
  `ConfirmAction` adds its Cancel and moves the rows under it, and a page
  turn moves them all. A dialog's controls and its page swipe act when the
  finger is let go, so `MovedPressGuard.tracksOwnTaps` counts a look as the
  reader's only from the release to the end of the next frame (where that
  tap's change is laid out); the release asks for that frame, so a tap that
  changed nothing leaves no mark, and what moves while a finger is held down
  is never the reader's. An answer from the backend that lands before that
  frame counts with the tap. The first look after the card opens, and one
  after it is turned to a new width, only take note; a card hidden with
  `visible` forgets its rows, so its next showing is a first look again
  (Round 218). Each row's look also records where the controls inside it
  stand (`AppDialog.controlLayout`: buttons, tap handlers and touch areas,
  down to the first that takes taps), so a button let into a row that keeps
  its place (Accept rematch between Review game and New game) guards that
  row; as such a change lays out no row, a dialog looks after every frame
  drawn while it is shown (`MovedPressGuard.looksEveryFrame`). A press lays
  the column out before its look (`noteRowMoves(true)`), so an answer that
  has not yet had its frame is judged by where it will stand. The guard
  keeps three watches in one item and three swallowers, so a second or
  third finger down while a thumb rests, or landing in the same touch event,
  is judged as the first. A point is held from its watch's passive grab to
  that grab's end (not by `active`, which another device's event turns
  off), each swallower is shrunk around the press it was armed for, and the
  reader's own tap is marked once the click has run (Rounds 219–220); the
  watches declare no property, or Qt no longer tells them apart as siblings
  and all take the same point. Qt makes mouse presses of the
  first touch point only, so this matters for buttons and `TapHandler`s,
  which take touch themselves.
- What the finger's own first tap puts under it is main.qml's
  `DoubleTapGuard`: a press sooner than the platform's double-tap time
  (`Qt.styleHints.mouseDoubleClickInterval`, by the events' own timestamps,
  with a 1.5 s wall-clock ceiling should a platform leave them at zero)
  after a tap, within `Theme.doubleTapRadius` of it, is swallowed when the
  control under it is no longer the one that tap pressed as it was then
  (another control, or the same one reading or set otherwise: "Resign" now
  "Confirm resign", a toggle now on). Touch areas that stand for a control
  with a state (Settings' toggles and choice tiles) show it as `shownState`.
  The guard is a zero-size item whose handlers reach the window through
  their margin: the watcher is a `PointHandler`, which leaves presses
  unaccepted (a `DragHandler` up there accepts mouse presses and starves
  every control), and the swallowing `TapHandler` is enabled only for a
  press it takes, so neither the swipes' nor the monkey's search for the
  topmost press-taker finds it. QtTest spaces its mouse clicks 500 ms apart
  in event time, so only touch sequences, whose times are real, can double
  tap in a test (tst_double_tap.qml).
  The double-tap time counts from the window's first frame after the tap
  (its `frameSwapped`), up to the 1.5 s ceiling: a slow tablet holds every
  frame while it builds the screen a tap opened, and a tap made meanwhile
  waits in the queue, then lands on a control nobody has seen. Qt tells
  the watcher of a release only after the control under it has answered
  (a screen it opened built and all), so the release's own time is taken
  as the press's wall time plus the hold by the events' times. This needs
  event times that run with the wall clock: a mouse (QtTest's made-up
  times) and a window that has never reported a frame keep the plain
  double-tap time. A frame is `afterRendering` or `frameSwapped`:
  Qt's `QQuickWindowPrivate::renderSceneGraph` emits `afterRendering`
  whatever the render loop, while `frameSwapped` comes only from loops
  that call `fireFrameSwapped`, and the tablet's (libqsgepaper's
  `EPRenderLoop`, by its symbol list) is its own. A tap that changes
  nothing on screen brings no frame; `drawnWithin` (250 ms) after the app
  has answered it, its answer counts as drawn, so a later, unrelated
  frame cannot stretch the window. A pen tap reaches the watcher once:
  the mouse event Qt makes from an unaccepted tablet event carries the
  same device and point, and a swallowed pen press is accepted, so no
  mouse event follows it. A frame counts only if its sync came after the
  tap's release: a threaded loop's frame signals arrive queued, after the
  sync's own `afterSynchronizing`, so each belongs to the last sync
  reported before it, and syncs asked for (`afterAnimating`) before the
  release but not yet reported (at most two) are the tap's too. Wall times
  come from SteadyClock, so a clock set back cannot make a second tap look
  older than the first.
  A press made before the last tap's answer was drawn (by its event time,
  or by when it arrived while no frame had come) is swallowed wherever it
  lands when it lands on a part of the window that answer brought up: the
  screen it opened, a sheet or dialog it showed. The parts are the visible
  items down to `partDepth` (3) levels below the root, a Loader counting
  as one level with what it loaded (the board's Actions sheet is
  `gameActionsLoader`'s item), taken at each finger or pen press that
  counts, before its control has it. While the last tap's answer is still
  undrawn, a press that counts (a blind tap on a blank spot or the top
  bar's title) carries the earlier parts on instead, and a drag or a
  cancel leaves the last tap standing, so a run of blind taps cannot make
  the unseen screen seen; a frame drawn while a finger is down retakes
  that finger's parts, as it has then seen them. Right after a screen is
  built, before its layout runs, a press is picked against the unlaid-out
  screen: where Dark mode's switch is going, Settings' Sign out stood.
  Like the longer window, this needs a finger's or the pen's times and a
  window that reports frames; quick taps on parts that were already there
  (a piece's square, then where it goes) count as before.
- Confirmation and promotion prompts name the move in SAN from
  `LegalMove.san`, and fall back to squares ("g1–f3") when a snapshot omits it.
- `BoardScreen.requestGameAction` assigns a request ID. The backend runs one
  action per board at a time and returns a matching `GameActionCompleted` or
  `GameActionFailed` while the board remains active. A resumed snapshot carries
  the pending action, and the app does not automatically retry the POST.
  Scoped draw and takeback commands identify the selected intent and position.
  The backend checks the offer state at admission and dispatch. While the game
  stream reconnects, wait for a fresh snapshot before showing these actions.
  Position-scoped feedback stays visible through same-position clock and offer
  updates. A new move or action, board advance, stream failure, or outcome clears it.
- Every move request passes through `MoveRequestGate`. The gate releases on a
  scoped rejection or a `BoardState` that settles the request, from either HTTP
  acceptance or an authoritative game stream update.
  `MakeMove.expected_position_id` echoes the displayed live board's ID. The
  backend checks it under the session lock before emitting a preview or starting
  the POST. Clock and offer updates and unchanged reconnects preserve this ID.
  A move, takeback, rewritten line, or new attachment gets a new ID.
  While a move preview is visible, keep its clocks and receipt time together.
  Same-position frames update the live snapshot used for rollback, including its
  receipt time and first-move deadline.
  A new position or rewritten line cancels unsent move and promotion prompts.
  A queued premove can execute after the opponent adds one ply to the same line,
  including through a full reconnect snapshot. Takebacks cancel the queue, and
  so does viewing an earlier move (lila's `jump` cancels the move in
  progress). A premove that fires is sent as it stands, never parked for
  Confirm, as lila's `sendMove` skips confirmation for premoves.
  A premove can be queued once the preview of your own move shows; a rejected
  move cancels it.
- A move and a takeback request are never sent together. Lichess's move and
  takeback endpoints name no ply, and the backend refuses either one while the
  other is being sent ("Wait for the takeback to be sent.", "Wait for your move
  to be sent."), so the board never asks. While a takeback offer, accept,
  decline or cancel is on its way (`takebackPosting`), taps and drags on your
  turn do nothing, as while your own move is sent. A parked move's Confirm and
  a move's piece picker wait, and the picker's pieces show it with a light
  outline. A premove that comes due waits too. A refusal, decline or cancel
  moves nothing, so the premove plays at the answer if it is still legal, and
  a refusal's notice stays. An offer or accept goes on holding after its
  answer, because Lichess answers once its round is told, not once the game
  has gone back (`BotPlayer.setTakeback` returns at once, unlike a move). The
  hold lasts until a board shows the takeback: fewer plies than when it was
  sent (`takebackWatchPly`, from the FEN: a computer's takeback, an accept) or
  the offer standing. An offer Lichess drops shows nothing, so
  `takebackLandingWait` ends the hold after 2.5 s, unless the game stream is
  reconnecting: the board shown may already be gone at Lichess (a computer's
  takeback leaves your turn two plies back), so the hold lasts until the
  reconnect's snapshot, and the reconnect's line adds "Waiting for the
  takeback…". The snapshot decides: a takeback in it drops a queued premove
  and its piece picker, as any takeback does; a standing offer or the same
  board lets the premove play on its line. While an answered offer or
  accept waits (`takebackAwaitingBoard`), the takeback's own controls wait
  too (Offer, Accept, Decline and Cancel, in Game actions and on the status
  line): a second request would take the first one's board for its own, and
  a decline would end the hold with the move not yet back. An accept or a
  decline answered while the board still shows the opponent's offer holds
  that offer's Accept and Decline past the hold (`answeredOfferWatch`, with
  the ply it was answered at), until a board without it, a board with fewer
  plies or a reconnect's snapshot (an offer there is a new one: the board
  that dropped it may be lost in the reconnect, and lila lets the opponent
  offer again after a decline), or a game change: the offer is gone
  at Lichess, and a second accept would propose a takeback of your own (lila
  `takebackYes` with none standing). A resumed request over the opponent's
  offer is held the same way, as it can only answer it. A refused answer
  holds nothing. The status line reads "Waiting for the takeback…" from the
  ask until the hold ends (a standing offer's line takes it). A refusal that
  names a wait leaves a notice raised meanwhile (a premove canceled as it
  came due).
  An offer or accept whose answer was lost (`GameActionFailed.outcome_unknown`:
  a timeout or a connection lost once sent, so it may have reached Lichess)
  holds as an answered one does, its line reading "Waiting for the
  takeback…". Its message ("…Try again.") is told only if the wait ends
  with no board showing the takeback (`takebackLostMessage`), never once one
  has. The offer an accept or decline was lost to keeps its answers, as it
  may still stand. A resumed request says whether it asks
  (`pending_game_action.accept`): an offer or accept is watched and named,
  a decline or a cancel holds nothing past its answer, and an offer of ours
  the resumed board shows is already the one waited for. One from a backend
  that names no intent is watched as an offer would be, and its line reads
  "Waiting for Lichess…", as it may be a decline or a cancel.
  A move whose answer was lost (`MoveRejected.outcome_unknown`) may have
  been played: it is rolled back, as the backend rolls it back, and your
  moves wait (`lostMoveWatch`, part of `ownMovesHeld` with the takeback
  hold) until a board of this game from Lichess's game stream comes
  (`from_game_stream`: a frame, or a reconnect's snapshot), or the connected
  stream stays silent for `moveOutcomeWait` (5 s, restarted while it
  reconnects), as the backend waits before it takes a move again. The
  boards the backend sends for other reasons (a game action's result, a
  resume, a pairing update) end neither wait. The status line reads
  "Checking whether e4 was played…" (after "Reconnecting ·" through a
  reconnect); a board with a later ply showed the move, and one without it,
  or the silent wait's end, tells "e4 wasn't played." with the reason. A
  lost answer after a board already showed the move (the turn passed) holds
  nothing. A plain refusal still reads "Move rejected: …", and one the
  backend made itself before anything went to Lichess (`held`: its own
  holds and checks, or a wait already running) reads "Move not sent: …".
  A draw offer or decline whose answer was lost tells its message ("…Try
  again.") until a board shows it went (`lostDrawAction`, `lostDrawWent`):
  our offer standing, or the opponent's gone. That board takes the notice
  back, and one that already showed it leaves none. An accept, a
  resignation or an abort that went ends the game, whose ending takes the
  line. A lost gift of time keeps its notice: no flag shows a real-time
  gift went, only the opponent's clock, so trying again can give twice.
  A takeback offer
  or accept waits with your moves (`takebackAsksHeld`), and the backend
  refuses one too: if the move was played it declined the opponent's
  proposal, and an accept with none standing proposes a takeback of yours
  (lila `Takebacker.yes`). A decline or a cancel goes.
  Either wait can end with the stream up and no board since. The backend's
  ends then too, but only a board shows the stream was up after it, so a
  stream drop before one comes holds moves there again until the
  reconnect's snapshot. The board does the same (`takebackUnconfirmed`,
  `lostMoveUnconfirmed`, part of `ownMovesHeld` while it reconnects): its
  line reads "Reconnecting · … · Waiting for the takeback…" (or "Waiting for
  the board…"), and a stream board, or one with your move played, ends it.
  While your move is sent
  (`moveSending`), Offer takeback and Accept takeback are off, in Game actions
  and on the status line; Decline, Cancel and a draw's answer are not held.
  Offering or accepting a takeback drops a queued premove and the game's piece
  picker, as lila's `takebackYes` (which does both) cancels the premove and
  the promotion choice. Explore's own picker stays.
- Confirm moves is a choice persisted as `confirm_moves` (`never`,
  `correspondence`, `correspondence_unlimited`, `always`; lichess mobile's
  choices for lila's `submitMove`) and validated in `settings.rs`. It reads
  the game's speed from `BoardState.speed` (`GameSession`'s `board_speed`:
  Lichess's speed key, or scalachess's estimate of limit + 40 × increment,
  with no-clock games `unlimited` unless they have days per move):
  `correspondence` (the default) confirms correspondence games,
  `correspondence_unlimited` adds unlimited ones, and `always` confirms every
  speed but bullet and ultrabullet, as lila has no bullet bit. Like lila,
  nothing confirms against the computer (`opponentAiLevel`). A snapshot
  without `speed` reads no real-time clock as correspondence. An older
  settings file keeps its `move_confirmation` switch: true loads as `always`,
  false as `never`; the next save writes only `confirm_moves`.
- Auto-queen is lila's `autoQueen` choice, persisted as `auto_queen`
  (`never`, `premove`, `always`; default `premove`): a premove promotion
  becomes a queen unless the choice is `never`, a move on your turn or in
  Explore only under `always`. The old `auto_queen_promotion` switch loads as
  `always` or `never` and is dropped on the next save. A save keeps any key
  this version does not know, so a later version's choices outlive a
  downgrade. Premoves are on by default, as lila's `premove` preference is.
  Settings shows both choices as a `ListRow` that opens a chooser
  (`SettingsScreen`'s `ChoiceDialog`).
- A QR or pasted-token sign-in with no `settings.json` yet reads
  `GET /api/account/preferences` and seeds the settings from it
  (`settings_from_account_preferences` in `backend_app.rs`): `autoQueen` 1/2/3,
  `premove`, `submitMove` bits read as lila's `SubmitMove.lichobile.serverToApp`
  (`ConfirmMoves::from_lichess`), `coords` (0 hides), `highlight`, `captured`,
  `destination` (off sets minimal highlights), and `theme`/`pieceSet` when the
  tablet has them. Dark mode, the live clock and the resign guard keep their
  defaults. The seed is written with `storage::create` (a hard link, so a file
  saved meanwhile is never replaced) under the backend lock, then sent as an
  untagged `SettingsState` with `from_lichess: true`. `main.qml` applies that
  only while no save is pending (the save replaces it on disk and its own
  reply stands) and never counts it as an older backend's ordered reply. The
  saved sign-in at start-up never seeds, and a failed read leaves the
  defaults.
- A move parked for Confirm is shown played. `BoardScreen.requestMove` sends
  the stateless `MakeAnalysisMove` from the live FEN, and its `AnalysisMove`
  reply (`fen`, `in_check`) becomes `confirmationPreview`: the board shows
  that FEN and marks from and to whatever the highlight setting. Only the
  changed squares clear. Confirm
  keeps it on screen until the backend's `MovePreview` or a rollback, so
  confirming repaints nothing. Cancel, a new position, a history tap or a
  rejection restores the live position. If the reply fails or is stale, the
  prompt still works without the preview. Nothing reaches `MoveRequestGate`
  before Confirm.
- Explore in a live game is BoardScreen-local, for `noRealtimeClock` games
  only, offered as Actions → Explore position. Moves for either side go
  through `RequestAnalysisPosition`/`MakeAnalysisMove` (no engine, cloud eval
  or opening explorer, no review session) and never through
  `MoveRequestGate`. The strip becomes Back to game plus previous/next, and
  the recent-moves row shows the explored line. Entering cancels a premove,
  move prompts and annotations. If a `BoardState` arrives while exploring,
  the board stays on the explored position; the live snapshot, player bars
  and clocks keep updating, and the status line names the change ("Opponent
  played 15… Qe7"). A line that ends the game says how ("Exploring ·
  checkmate, line ends") from the reply's `status`. Back to game shows the
  real position. Game over, a stream failure or another game ends Explore.
- The captured-piece trays come from the board on screen
  (`materialDiffPiecesFor` over `pieceMap`), as Lichess's `getMaterialDiff`
  does: each card lists the roles its side has more of, so a promoted queen
  counts as a queen and a piece a custom start leaves out counts as missing.
  They follow history, previews and Explore with the board and always agree
  with the "+N" beside them. The backend's capture lists are not read.
- Review writes evaluations as Lichess's `renderEval` does: pawns to one
  decimal, capped at 99 ("+0.9"), and mates as "#3" or "#-2".
- `Premove.js` follows chessground's premove geometry, ignoring other pieces.
  An own piece is a premove target only when the opponent attacks it now (a
  recapture), so tapping it still selects it. Castling premoves need the FEN
  right and no own piece between king and rook. Putting the king on its own
  rook castles, in live moves and premoves. As chessground's press, tapping
  one of your pieces selects it and keeps the queued premove (a move from it
  replaces the premove); a tap that sets no premove anywhere else cancels it.
  A piece selected during the opponent's turn stays selected through their
  move.
- One-shot Lichess requests have a 20-second total deadline so move and action
  gates cannot remain pending forever after a dropped response. Held-open event,
  game, seek, and challenge streams use the separate unbounded stream path.
  Event and game consumers reconnect after 30 seconds without a line or
  keepalive so a half-open TCP connection cannot freeze authoritative updates.
  Those 30 seconds, the reconnect backoff and the 20-second wait for a
  request's answer count the tablet's sleep (`wake_timer`, a CLOCK_BOOTTIME
  timer beside tokio's): a stream Lichess dropped overnight reconnects on
  waking, and a move sent just before a sleep is settled on waking (as a
  move whose answer was lost), not 30 or 20 seconds awake later. A stream's
  idle time runs from its request until the first line, so a sleep before
  Lichess answered counts too. Those waits run to a deadline on the boot
  clock (`wake_timer::sleep_until` and `timeout_at`), so a sleep between
  working out the time left and arming the timer is not lost; in router
  scenarios a simulated sleep counts toward the deadline wherever it falls.
- The screen's own waits (`RequestCooldown`, which hold a button for the
  time a Lichess refusal named) count the sleep too, as the backend's do.
  Qt's timers stand still in suspend, so while a wait runs a watch
  compares the wall clock with the time its own ticks took; when the clock
  has run ahead, each count ends at its deadline on the wall clock. The
  watch looks after a thirtieth of the time the wait still has, every 2 s
  at most and 15 s at least, so a long wait does not wake the app every
  2 s, and starts over at each look, so a look made late by a busy screen
  does not bring the next one early. A button held for a 429's minute when
  the tablet went to sleep is free within two seconds of waking, as the
  backend's wait is, not a minute awake later; one held for an hour, within
  15 s. A clock set forward reads the same and ends a wait early by as
  much: the backend still holds its own and answers a tap meanwhile with
  the time it has left, which the screen then shows. A clock set back
  alone does not stretch a wait: the counts keep their time awake, and
  once the watch sees the clock behind, it moves their deadlines back with
  it, so a sleep later still ends the wait when the backend's ends. A
  count read since the watch last looked may have been read on either side
  of the set-back; it moves back too, so it can only end early, by no more
  than the time between looks. A set-back and a sleep within the same look
  (an NTP step just after waking, say) show only as their difference, and
  the wait can then end late by the smaller of the two: a clock that
  counts suspend, which QML does not have, would be needed to tell them
  apart. In the emulator, with
  libfaketime moving only the app's wall clock (its monotonic and boot
  clocks untouched), ten minutes forward during a cloud evaluation's 120 s
  maintenance wait turned "Cloud eval paused" into "try again" within four
  seconds; the tap then sent nothing to Lichess, since the backend's wait
  still ran, and the button read "paused" again. With the clock set back
  20 s at 30 s into that wait and then 50 s ahead at 40 s (a set-back, then
  a sleep), the button read "try again" at 71 s, where a sleep that long
  ends the backend's wait (70 s), not 20 s later. On Home, a game-list
  read's 120 s maintenance wait with the clock ten minutes ahead stayed on
  "Retrying automatically" with Retry held, and Lichess was asked nothing
  more while the backend's wait ran.
- Move notation is directly tappable and automatically reveals the current move.
- Clock chips use a fixed shared width so both player bars remain aligned when
  a clock changes from two-digit to one-digit minutes; a clock of an hour or
  more reads "1:30:00", as Lichess shows hours, in a smaller size that fits
  the same chip (`PlayerBar.hourClockPixelSize`, as lila's `.time.hour` is
  smaller); only ten hours or more, or a label, widens it. Low time is Lichess's `emergMs` (ui/lib `clockCtrl.ts`): 1/8 of the
  starting clock in [10 s, 60 s], or for a start under a minute a fifth of it,
  at least 2 s. The first-move deadline counts down for whichever side must
  move ("Opponent to move in ~Ns" on theirs), as `view/expiration.ts` does.
  An unmade first move aborts the game, except in a Swiss: there Lichess
  starts the mover's clock at the deadline (lila `RoundAsyncActor` NoStart)
  and the Board API stream says nothing, so `swissFirstMoveLapsed` asks the
  backend for a board once (with the live clock off, which leaves nothing to
  count the deadline down, `swissDeadlineTimer` asks at the deadline), and its
  answer carries the running clock: the backend
  (`swiss_clock_started_at_deadline` in `game/session.rs`) charges the mover
  from the deadline, and a move then pays for that time and gets its
  increment, as scalachess `Clock.step` does on a running clock. A Swiss frame
  without `expiration` before the second ply, such as a reconnect after the
  deadline, also has a running clock: Lichess names the deadline only while
  the clock waits (`Game.expirable`).
- Use tap and drag. `Theme.boardDragThreshold` prevents pen jitter from becoming
  an accidental drag.
- Action visibility comes from backend-derived `BoardState` flags. Do not infer
  abort, Berserk, draw, takeback, or time-gift eligibility independently in QML.
  The timed exceptions: after a declined takeback, `can_offer_takeback` is
  false for `takeback_available_in_ms` (lila `TakebackState`) and no board
  comes when that lapses, so `BoardScreen`'s `takebackWait` turns the action
  back on then, unless a newer board or the game's end came first. A board
  that drops our proposal and starts that wait is the opponent's decline, so
  the status line says "Takeback declined" beside the live line until the
  position changes, as lila tells the proposer (`Takebacker.no`); the
  backend forwards no system chat lines, which is where Lichess says it.
  A move of ours would take it away before it is seen, so told while one
  is out, or before a premove fires on the declining move's board, it stays
  through that move's own board until the opponent's next move
  (`throughOwnMove`): the premove can go on the declining move's frame
  before Lichess's decline frame, or as a refused cancel settles. Only a
  board with our side known counts, and a move made by hand after it was
  told ends it.
  The opponent's move declines it too (lila `MovePlayer.postHumanOrBotPlay`
  says no to the mover's opponent's proposal and draw offer); our own move
  leaves it standing. The move's frame still carries the declined proposal
  and Lichess streams the decline in a frame of its own, so after our move
  the backend hides the opponent's proposal until then
  (`lapsed_takeback_offer`, as `lapsed_draw_offer` for a draw, whose decline
  Lichess never streams): an Accept on it would propose ours. That holds
  when the frame that first showed their proposal came after our move's
  answer too: the prediction drops it (it has the moves before ours), so
  our move's own frame, the first after the prediction, lapses what it
  shows of theirs. Lichess starts the same wait when we cancel it
  (`takebackWithdrawnByYou`, also set by a decline while ours stands, which
  Lichess applies to ours first), so that board says nothing. If the
  backend then refuses the cancel (nothing left to cancel, "Offer
  changed."), Lichess never had it and the opponent's no came first: the
  line says "Takeback declined" then, while the position is the one that
  board showed (`takebackGoneBeforeCancel`), set only while that cancel
  was still waiting for its answer. Once a withdrawal's answer says done
  (`takebackWithdrawalAnswered`), Lichess has withdrawn ours: the board
  that shows it gone is its own, and Cancel waits for that board, since a
  second cancel has nothing to cancel. A cancel resumed on a board opened
  while it was out (`accept: false`, no intent told) counts as ours too,
  for its board and for its refusal. A cancel whose answer was lost
  says nothing either way. The
  correspondence gift waits on `give_time_available_in_ms` (the opponent's
  first hour, lila Moretimer) in `giveTimeWait`, but the board does not turn
  the action on itself: the hour runs through the tablet's sleep and the
  wall clock can be set, so the lapsed wait sends `RequestBoardSnapshot`, and
  the backend's board, from its clock that counts sleep, brings the action
  back or the rest of the wait. That board also carries
  `give_time_resets_days` for the label. A gift completing on a
  board reopened after the opponent moved has no days left to name, so its
  notice reads "Opponent's clock reset", never seconds.
- Cached `GameSession::board_state` advances the active clock from the last
  stream snapshot. As on Lichess, main clocks start with the second ply. Keep that correction when changing Resume behavior; stream
  clocks update on game events, not once per second.
- Live rules currently support the Standard, From Position and Chess960
  variant keys. Adding another variant requires matching `shakmaty` rules and
  castling/UCI handling before loosening the explicit guard.
- Castles reach the board in two forms. Outside Chess960, a castle from e1/e8
  with an a/h rook is listed as the king's two-square move (Lichess's
  UciDump), and any other castle as king onto rook. In Chess960 every castle
  is king onto rook, even from e1. A tap or drag of the king onto its own rook
  (`BoardScreen.moveDestination`) sends the rook square when the legal list
  holds it, and otherwise translates to the two-square move. Explore's list,
  which the backend builds from the FEN alone, is read the same way. A
  premove has no list for your next turn, so it reads the BoardState's
  `variant` (`BoardScreen.chess960`) and keeps king onto rook only in
  Chess960. Its castling right comes from the FEN's castling field: a file
  letter, or K/Q for the outermost rook on that side (X-FEN, as shakmaty
  writes it). An own piece on any square the king or rook crosses or lands
  on rules the premove out.
- A castle is marked by the squares of that same UCI wherever it is shown:
  live from the backend's `last_move`, and from the positions when the
  board steps back or Review or its variation arrows show it
  (`ChessDisplay.moveEndpoints`, given the game's Chess960 flag). There a
  castle leaves the king on g1 and the h-side rook on f1, or the king on c1
  and the a-side rook on d1. It changes both, or, in Chess960, only the rook
  crossing its own king (the king already on g1 or c1) or only the king
  moving toward its rook (the rook already on f1 or d1). Plies read at once
  that leave them anywhere else are no castle. Outside Chess960 one off e1/e8 with the a/h rook marks the king's
  two squares; any other marks the king's square and its rook's (g1 and h1
  for O-O with the king staying on g1), as lila marks it.
- A Chess960 review's opening explorer asks the Lichess database and hides
  the Masters choice (`GameReviewScreen.explorerDatabase`), from the game's
  `variant` (History's summary or the archive's details). The backend
  refuses Masters for a Chess960 replay as a fallback when neither names it.
  An explorer castle comes back king onto rook and plays in Explore, as
  `MakeAnalysisMove` resolves both castle forms.
- New game's Standard/Chess960 choice (`SeekScreen.variant`) adds
  `variant: "chess960"` to every creation message. Standard sends none, so
  Standard messages keep their old shape. A rated Chess960 challenge by days
  is refused before sending, in the backend's words (lila
  ApiConfig.validRated). The rating line and the Opponents range read the
  `chess960` entry of the account's ratings (`SeekScreen.ratingKey`); without
  one the form says "no Chess960 rating yet". A Rematch passes the terms'
  `variant` and `fen` through `playAgain`, and New opponent passes `variant`.
  Against Stockfish Lichess deals a new Chess960 start (lila starts a
  computer game from a position only in From Position, `Config.fenGame`),
  so a Chess960 start never applies in computer mode (`startFenApplies`);
  the backend sends none in such a rematch's terms and refuses one.
  New opponent keeps a rated Chess960 game by days rated (the board's
  `resultRated`), although the terms say casual: lila's challenge rule does
  not bind a seek (`HookConfig.updateFrom`, `Seek.make`).
  While a Rematch's start applies, its note ("Same Chess960 start as the
  last game.") takes the variant control's place, since the game is either
  From Position or keeps its Chess960 start. In landscape every mode's time
  tiles run four across, and the Opponents range sits in the left column
  under the rating line it is centred on. The right column's rows sit
  `spacingXs` apart. With those, the fullest setup of each mode fits one page
  on the Move. The docked action keeps the right column's width there, and
  an error sits beside it under the time tiles (`errorBesideAction`), so an
  error costs the form no height; above the action, a one-line error once
  pushed the fullest challenge or computer setup onto three pages. In
  portrait Quick pairing's six tiles run four across too, Days filling the
  second row beside Custom (`daysInline`), which saves a row, so every
  mode's fullest portrait setup also fits one page with a three-line error
  above the action (`test_theFullestSetupsFitOnePageWithAnError`).
- Keep cosmetic animation out. Explicitly trigger network-heavy analysis panels.
- Use `DisplayMethodArea.Fast` only for frequently changing regions such as
  clocks; the PC emulator does not reproduce real e-ink waveform behavior.
- Use `EinkRefreshArea` instead of importing AppLoad's refresh component in
  individual controls. Board interaction and clearing states use `Fast`, while
  the settled colored position returns to `Content`. Shared buttons use `Fast`
  only while pressed and `UI` at rest.
- Import AppLoad's `DisplayMethodArea` through its embedded
  `qrc:/qt/qml/net/asivery/ApploadUtils` directory. The URI-style module import
  can pass lint yet fail when the PC emulator has not registered that import
  path.
- Piece changes briefly clear only the affected squares. Do not restore the
  former full-board black flash without real-device evidence that localized
  clearing is insufficient.
- Avoid Qt `Popup` for app overlays. AppLoad's host scaling can place it outside
  the scaled canvas. Use an in-canvas, high-`z` `Item` overlay instead.
- Keep navigation centralized through `main.qml`. Background game-stream events
  must not force a user who returned Home back onto the board.
- Correspondence games send `days` (1, 2, 3, 5, 7, 10, 14) and no clock
  (`GameClock` in `client.rs`); the backend rejects a request with both. A
  correspondence seek is a one-shot POST: the app goes Home and shows
  `PostedSeeksNotice` until dismissed, never "Waiting for an opponent…",
  because the API documents no cancel. Back or closing New game while it is
  posted sends no `CancelMatch` (that would abort a POST Lichess may already
  have): `SeekMemory` keeps the posts in flight and `main.qml` records a late
  `CorrespondenceSeekPosted` for Home's notice, or a late `SeekFailed` for
  Home's "Seek not posted" note. That note names only the cause of a
  rate-limit or outage wait, never its "Try again in Ns", which would stand
  still on a note kept until dismissed. Lichess takes no other game while a
  post is sent, so New game refuses to submit meanwhile and says why, and
  drops that message once the post is answered. An entry older than 45 s
  (the POST times out after 20 s) stops holding New game back but is kept
  (up to `SeekMemory.postingLimit`) to record a late answer, since the age
  is wall-clock time; one dated after now (the clock went back) stops
  holding too, as its age is unknown, and an expired one never holds again. A
  sign-in as another account, with or without a sign-out, clears `SeekMemory`
  (sent presets are kept per account) and rebuilds an open Home, so the old
  account's invitations are neither shown nor counted as having left a read.
  The open screen is closed before those resets, so New game's teardown cannot
  leave the old account's closed seek to open a game for the new one. Link or
  QR code mode stays real-time.
- A direct challenge's leave button follows what the backend does with it
  (`SeekScreen.leavingWithdrawsChallenge`). A real-time one left before
  Lichess settles it is withdrawn (lila would keep it acceptable as Offline
  for three hours), so the button says "Cancel challenge" and the hint says
  so, from "Sending challenge…" on. A correspondence one (captured at
  submission in `waitingChallengeByCorrespondence`, as the hidden form can
  change) stays open for Lichess's two weeks: it says "Stop waiting", and
  that the challenge stays on Home, where Withdraw takes it back. One whose
  connection was lost is not withdrawn on leaving either, as its game may
  have started: the hint says a real-time one is withdrawn once Lichess can
  be reached (the backend does it, reading its status first), and a
  correspondence one that the friend may still accept and Home lists it.
  For a token Lichess refuses challenge reads (lila's apiList and apiShow
  take only `challenge:read`; create and cancel also take `board:play`)
  Home lists nothing the account sent, so the correspondence hints send the
  player to lichess.org instead (`challengeListUnreadable`, which main.qml
  sets on a `ChallengesLoadFailed` with `retryable: false`, clears on a read
  `PendingChallenges` (not one marked `cached`) and resets for a sign-out or
  another account). For the same reason Home offers Retry again only after
  a read: after a refusal the backend still replays the stream's rematch
  offers, marked `cached`. Once the account stream
  has announced the challenge's game (`directGameStartIds`), leaving opens
  it instead and sends no `CancelMatch`: a cancel would abort it, or leave
  it unopened once the backend had read the accept.
- Rematch and New opponent (on the result card, and in Actions after a finish)
  read the terminal `BoardState.rematch` (`RematchTerms` in `protocol.rs`,
  built by `GameSession::rematch_terms`). Personal tokens have no rematch
  endpoint, so Rematch is a `CreateChallenge`, or `ChallengeAi` at the same
  level, with the same clock or days, mode and From Position `fen`, colors
  swapped. New opponent is a `CreateSeek` with the same clock and mode, only for
  `lobby`/`pool` games at Rapid or slower; `gameFull` has no `source`, so
  `HomeGameList` records it from the playing list and `gameStart`, and a board
  opened before either takes it from that `gameStart`. No terms are
  sent for arena, Swiss or simul games (`paired_event`), unlimited clocks,
  a part-minute start other than 15, 30, 45 or 90 s, or an unverified side.
  Those four starts come as `limit_seconds` in place of `minutes`. New game
  sends them the same way, as
  `limit_seconds` with `minutes` 0. Its minute steps take ¼, ½, ¾ and 1.5
  below two minutes, as lila's custom setup does, and its summaries write
  them as Lichess does ("1.5+3 Blitz"). History and Home's invitations use
  the same notation (`ChessDisplay.clockLimitLabel`).
- `paired_event` ("arena", "swiss", "simul") on `GameStarted` and `BoardState`
  marks an event game. `gameFull` names an arena (`tournamentId`) but never a
  Swiss, so the backend takes the event from the playing list and `gameStart`;
  a board opened before either (from Home's cache just after start-up) takes
  it from the next of them: the `gameStart` that Lichess sends for every
  ongoing game when the account stream connects, or Home's read of the
  playing list. lila queues that burst (a `gameStart` per game in
  `Pov.priority` order, clock games first, then a `challenge` per incoming
  challenge) in 32 slots and silently drops the oldest past them
  (`EventStream`: `Source.queue(32, OverflowStrategy.dropHead)`), so an
  account with more games and challenges than that loses its most urgent
  games' announcements, on every reconnect too. Nothing hangs on the burst
  alone: Home's games and both challenge lists come from reads, the playing
  list always carries `source` (so the event and New opponent, which its
  read also tells an open board), and a board asks for its arena's Berserk
  rule from its own `gameFull` (`tournamentId`; lila's board `gameFull`
  names no Swiss).
  The board offers no chat presets there (lila
  `RoundGame.hasChat`; the backend refuses them too), and a board showing a
  finished event game opens a new start of the same kind of event
  (`main.qml` `followEventPairing`), as Lichess redirects its players: the
  next pairing is lost if not moved in time (`Game.timeForFirstMove`). An
  arena or Swiss pairing that arrives before the board shows its game over
  (`heldEventPairing`) is followed once it does, unless the board moved to
  another game or screen first, or the paired game finished first (aborted
  for no first move, say); a simul host's other boards are not held.
- A challenge's rules reach the board from the backend: `can_abort` is false
  under noAbort, and `resign_unavailable` hides Resign too until both
  players have moved (Lichess refuses both then); the actions card says why.
- A draw offer needs the game drawable, which lila's Board API checks: past
  absolute ply 2 (so a later set position passes at once) and, outside
  events, two plies played, while the game is still abortable.
- A set position's FEN with castling rights its king and rooks cannot have,
  or an en passant square no pawn passed, is repaired as scalachess does
  (`rules::starting_position`), not refused.
  BoardScreen queues the request in `SeekMemory.js` and opens New game, which
  takes it once (after `main.qml` connects the screen) and submits it through
  its own form; during Lichess's game-creation cooldown it only fills the
  form, which waits for the player's tap. Waiting, cancelling, a decline and
  a retry then work as for
  Challenge a friend. A kept position start shows as a note, and another mode
  or Rated drops it. The card's two rows go three-up at `fontSmall` instead of
  gaining a third row, which would push the card over the board. A label
  too wide for a three-up cell ("Accept rematch" in a landscape card) takes
  two lines inside the same button (Round 224).
- Quick pairing's Opponents row (Near, ±200, ±400) sits under the rating line
  and sends `CreateSeek.rating_range: {min, max}`: your rating at the chosen
  speed (correspondence for Days) ± the choice, clamped to lila's Glicko
  bounds 400–4000. "Near" leaves the field out, and so does a provisional or
  missing rating, as in Lichess mobile; a muted note then holds the row's
  place. Without a range lila still pairs a real-time seek near your rating
  (`RatingRange.defaultFor`, the fifth of players around it, or a pool's own
  gap), hence "Near"; a correspondence seek is open to anyone, so Days says
  "Any". A real-time seek that chose a side skips the pools, and lila's
  automatic matching pairs it only with the opposite choice
  (`TriColor.compatibleWith`), though a lobby player can still pick it
  (`Biter.canJoin` ignores the side); a muted note under the side says
  the wait is often longer. The backend sends `ratingRange=min-max` for real-time and
  correspondence seeks alike (the spec puts it in their shared part) and
  answers min ≥ max or a bound outside 400–4000 with `SeekFailed`, never
  posting it. lila reads a high end of 2900 or more (`RatingRange.max`) as no
  upper limit, so the summary names such a range `Opponents N+`. The choice
  is kept in `SeekMemory` as `ratingRangeDelta`.
- Swipes are judged once, on release (`SwipeGesture.js`): west/east turns one
  pager page (≥ 160 px across, more than twice the vertical travel), a short
  diagonal anywhere off the board refreshes the window (`RefreshSwipe.qml`).
  Neither starts within 100 px of a screen edge, on a `BoardSquare`
  (`blocksSwipes`), the board input, a text field, or under a dialog. A pager
  with more than one page takes presses on its blank space.
- Pagers of five or more pages add « / » page jumps (`firstPage`/`lastPage`
  icons), never the |< >| `first`/`last` glyphs, which mean first and last
  move on the board strip. Rebuild the icon font with
  `scripts/build-icon-font.py` after adding a glyph.
- Review's overlay follows Lichess's analysis board (ui/analyse
  `autoShape.ts`): the judged move's badge; an arrow for the better move
  Lichess found instead of the move just played, whenever the analysis has
  one, judged or not; and, in the second ink (`theme.reviewNextBestArrow`),
  the best move from the shown position: a cloud evaluation's first move,
  else, on the game line only, the analysis's better move for the game's
  next move. Where the shown position goes on more than one way (the game's
  move and saved lines, or a line's continuations), each gets a grey arrow
  under the others (lila's `hiliteVariations`; `theme.reviewVariationArrow`),
  read from `currentIndex` rather than the `activeVariation` binding, which
  lags a step inside the index handler. A promotion's arrow carries
  `promotion`, and `BoardArrows.qml` draws the piece's letter in a disc on
  the destination, as lila draws the piece there. It reuses the live
  board's `BoardArrows.qml`. Every ink is opaque: alpha brushes dither
  on the colour panel. Only a board step pulses the overlay squares; a cloud
  reply or the Show arrows toggle redraws without one. Judged-move jumps count
  only the mover's own moves, read from each position's side to move.
- A judged move's row gives Lichess's comment with its closing "Nxg6 was
  best." replaced by Lichess's suggested line from that move (`best_line`,
  at most 20 plies replayed legal by `review_best_line`), numbered as the
  score sheet numbers it (`ChessDisplay.judgmentText`); the row stays one
  line, dropping whole moves from the line's tail, marked " …", until it
  fits its width (a `FontMetrics` measure). Where only the mark is too
  wide, the first move stands alone unmarked, and the row elides only if
  that move alone is too wide. Review options lists the opponent's accuracy
  and counts under your own (`opponent_analysis`, a caption), as Lichess's
  summary lists both players; a seat correction drops it with yours.
- When the backend moves a game's variation file aside (renamed beside it,
  never deleted), `ReviewVariations` or `ReviewVariationsSaved` carries
  `set_aside: true`, and the position panel says so in plain ink
  (`variationSetAsideNotice`) until the review closes: a damaged file read
  on load, or other replays' lines that left this one no room on save.
  Replies to another review say nothing; a save's reply says so even when
  a later save has superseded it, as only the save that moved the file
  carries the flag. The replay whose lines went aside learns it too: a
  small record beside the ledger (`<hash>.kept-aside`, at most 16 KiB, the
  oldest dropped first) keeps those roots' keys (`ply` and `fen`, no
  lines), and `ReviewVariations` for a replay matching one carries
  `kept_aside: true`, worded on the same notice. Another replay's save
  carries the keys forward and the replay's own save clears its own. Being
  its own file, the record never takes a line's room, the ledger keeps the
  format an older build reads, and a damaged record costs only its notice.
  The record is written after the ledger, so a failure between the two
  costs a notice rather than showing one for lines still in the ledger, and
  a save leaves a record it could not read untouched.
  A key belongs to its root position, as the lines do: any replay through
  that position shows those lines and is told, and its save answers the
  key for every such replay.

## Build and deploy to a tablet

```bash
./scripts/build-rm.sh
TABLET_HOST=10.11.99.1 ./scripts/deploy.sh
```

Build and deployment use Python 3 on the host. The build publishes a complete
bundle at `dist/remarkable-lichess`. A local lock protects publication and the
deployment snapshot, so a rebuild during upload can publish independently.
Deployment stages the snapshot outside AppLoad's scan root and serializes tablet
installation with a separate lock. The previous installed version is retained
under `/home/root/xovi/exthome/appload-backups`.
If the connection drops during installation, inspect the staging path printed by
the script before retrying. Recheck XOVI/AppLoad compatibility with the tablet's
current firmware before deployment.

After deploying, close the app and tap reload in AppLoad's app list (AppLoad
refuses while the app is open), or restart xochitl, before opening it
again. A reopen alone starts the new backend, but AppLoad registers the new
rcc under the app's old prefix, and xochitl's engine keeps the screens it
compiled from the old one (`main.qml` always). Round 156 reproduced this
with a scratch host on Qt 6.4.2 and 6.12.1: after the rcc was swapped at
the same path, a screen opened before it came back old, even after
`trimComponentCache()`. Only `clearComponentCache()` or a new prefix loaded
the new file.

Before copying a build to the tablet, check the cross-built backend on the
host:

```bash
./scripts/arm-smoke.py --build
```

It builds the backend for aarch64 with the shipped features, using the plain
`aarch64-linux-gnu-gcc` linker instead of `cross`. On an x86_64 machine it runs
the result under qemu-user with the cross toolchain's loader. Then it speaks
AppLoad's socket protocol to the binary. It checks that the binary starts
signed out and makes its settings folder. It checks that the binary reports
the `Cargo.toml` version, opens a local port and draws the sign-in QR code. It
checks that a saved setting comes back after a restart, and that the binary
logs through the production logger. It checks that the binary exits 0 when the
frontend closes and 1 without a socket. `--online` also sends a random token
to lichess.org and expects Lichess to reject it, which tests TLS and
certificate roots in the target build, and checks that the token stays out of
the log. The script lists the packages it needs. It does not run the QML
frontend, the e-ink screen, AppLoad, Wi-Fi or sleep, so it does not replace
the pass on the tablet below.

The backend's own tests also run as aarch64 under qemu-user, with no
binfmt set up, through cargo's runner (the wake timer's `CLOCK_BOOTTIME`
tests included):

```bash
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUNNER="qemu-aarch64-static -L /usr/aarch64-linux-gnu" \
  cargo test --target aarch64-unknown-linux-gnu --features transport --lib
```

The AppLoad PC emulator runs the rest: the packaged `resources.rcc` loaded
by AppLoad itself, with the backend on AppLoad's socket. To reach the
signed-in screens without a real account, build the backend with
`--features transport,test-endpoint` (never shipped: it refuses
`production`) and point `REMARKABLE_LICHESS_TEST_BASE_URL` at a local
stand-in for Lichess. The routes Home and a board need are the ones the
router harness's `signed_in` fixture serves (`backend/tests/appload_router.rs`):

- `GET /api/account`
- `POST /api/token/test`
- `GET /api/account/playing`
- `GET /api/challenge`
- `GET /api/users/status`
- `GET /api/account/preferences`
- the event stream, and the game's board stream with a `POST` per move

`scripts/standin-lichess.py PORT` serves them: one made-up account, which
signs in with any token, and one game whose opponent answers each move. It
also serves the game's JSON export, so Review opens on it. Its header lists
what else it plays as lila does: draw offers, takeback answers,
resigning and aborting, an opponent who leaves (`OPPONENT_LEAVES`) so a win
or draw can be claimed, an opponent who offers a draw or a takeback at given
plies (`OPPONENT_OFFERS`), game rules such as `noEarlyDraw` (`RULES`),
time given to the opponent (lila's `apiAddTime`, held to 5 to 60 s, with
its "Black + 15 seconds" notice on the stream but in no chat read), and
player chat: the player's lines echoed on the board stream as lila echoes
them, and lines the opponent says at given plies (`OPPONENT_SAYS`; one at
the ply whose move ends the game comes just before that move, as one said
after it would never arrive), lines it types a set time into the game,
between moves (`OPPONENT_SAYS_DURING`), and the player room's lines as lila
keeps them for the backend's chat reads after the end, lines the opponent types
then included (`OPPONENT_SAYS_AFTER`), and lila's persistent system lines
from `lichess` (a draw offered, declined or accepted, a takeback accepted:
`Messenger.system`) on the stream and in those reads. As
lila's does, the board stream ends with the game's final state, and one
opened on a finished game sends its `gameFull` and ends. A chat line lila's
flood rule drops (security.Flood, per account across every chat: a sixth
line within 10 s of the fifth before it, or one near either of the last two
taken, lila's preset texts aside) is answered ok and never echoed, as lila
answers it and never publishes it.
With `NO_GAME` it starts with no game, and New game makes one:
- A real-time seek is held open and paired after `PAIR_AFTER` seconds (2 by
  default) unless withdrawn.
- A correspondence seek is only posted.
- A game against the computer starts at once, and a takeback there goes
  back at once, as lila's does.
- A challenge is listed with the terms asked (its `timeControl` and
  `show`, such as "1.5+3", and speed), then accepted or declined as
  `CHALLENGE_ANSWER` says; the accepted game takes the challenge's ID, as
  on lila. A challenge asked for when its one game is already made, such
  as a Rematch, is refused with its terms logged ("90+3").
- With `GAMES=N` it plays N games in a run, one at a time. Once a game is
  over, the next request, a Rematch say, starts the next game an hour
  after the last began, as the settings say from its start. It takes the
  challenge's ID, or StandIn and its number in the run. The game over
  keeps its routes under its ID, as lila keeps any game over: its chat,
  read and written (a line Opp types after its end, with
  `OPPONENT_SAYS_AFTER`, stays in its room), its export, its board stream
  (its `gameFull`, then the end), its public stream and its History row,
  newest first.
- Each game puts the player on the side the seek, challenge or computer
  game asked for: White when the side was left to Lichess, so a Rematch,
  which asks for the other side, swaps. lila pairs a seek or challenge
  only on the side asked, and the app takes a lobby start on the other
  side for someone else's game. Against Black, Opp moves first, and
  `gameFull`, the export, the playing list, History's colour filter, the
  offer flags and lila's chat lines ("Black offers draw") follow the
  player's side. `PLAYER_COLOR=black` gives Black the game a run starts
  with.
Its game runs on `CLOCK` (`600+0` by default, `90+3` for 1.5+3, `3d` for
three days a move), which sets
the clock, speed and perf that `gameFull`, the stream and the playing list
report. As on lila the clocks run once each side has moved: each move is
charged to its side with the increment added, and a side whose time runs
out loses on time. `OPPONENT_MOVES` scripts Opp's moves (so a mate can be
set up either way) and `OPPONENT_RESIGNS` has Opp resign at a given ply.
`FEN` (a position with White to move: Opp's move when the player has
Black) starts the game there as lila's
fromPosition: `gameFull`'s `initialFen`, From Position wherever the game is
listed, and the export's `initialFen`, with stalemate, bare kings and
fifty moves ending it as on lila. `VARIANT=chess960` plays Chess960 from
`FEN`'s starting position instead (the standard one by default), every
castle going king onto rook, as lila takes and sends it. A New game or
Rematch request's position is logged with its terms.
Once its game is over it is the account's history (`/api/games/user`,
ndjson, with the rated, color and until filters), so History and Review
can be opened on it. A game on a clock is exported with each move's time
left (`clocks`, in centiseconds, as lila's clocks=true export gives them,
a takeback taking its plies' times back), and with `ANALYSIS` as analysed:
lila's per-ply `analysis`, each position scored by its material once the
side to move has made its biggest capture (a stand-in, not an engine), and
a move that costs its side a tenth, a fifth or three tenths of its winning
chances judged an Inaccuracy, Mistake or Blunder, as lila's Advice does,
the first ranked move named best, and each player's summary (judgments
counted and average centipawn loss, but no accuracy, lila's own formula).
The history lists clocks and analysis only when asked (`clocks=true`,
`evals=true`) and the summaries with `evals` or `accuracy`, as lila's
does. Review's lookups answer too, under the backend's
test base URL: cloud evaluations (`/api/cloud-eval`, a made-up six-ply
line scored by the position's material, or mate, with the FEN echoed as
lila echoes it; `CLOUD_EVAL=none` finds none, a number N none past move
N) and both explorer databases (`/explorer/masters`, `/explorer/lichess`,
with `play` and `variant`: up to twelve moves with made-up counts that
shrink with each ply, castles king onto rook, and the opening named for a
few well-known positions; `EXPLORER=none` has no games anywhere).
With `INCOMING`, Opp challenges the player on that clock, taking Black: the
challenge is listed and sent as the event stream opens, as lila does, and
stays (`stay`) or is withdrawn that many seconds after the start. Accepting
it starts the game on its ID; declining logs the reason sent.
It also fakes faults: moves Lichess refuses with a given status, or hangs
up on unanswered and plays or not (`MOVE_FAILS`, such as `429,500,drop,lost`),
game actions, chat lines, New game's requests, Review's lookups and chat
reads treated the same way (`ACTION_FAILS`, `CHAT_FAILS`, `CREATE_FAILS`,
`LOOKUP_FAILS`, `CHAT_READ_FAILS`, Home's list, History's reads and game
exports with `PLAYING_FAILS`, `HISTORY_FAILS` and `EXPORT_FAILS`;
`gateway` answers 504 as the
proxy in front of lila does, then carries the request out all the same, and
a status with seconds, such as `503:5`, names that wait in Retry-After),
a board stream cut
once a few seconds after it opens (`DROP_STREAM_AFTER`), and a sign-in check
held as long as a round trip to lichess.org (`SIGN_IN_AFTER`, which holds the
ratings read too), as is Home's list (`PLAYING_AFTER`). It needs python-chess;
`python3 -m unittest discover -s scripts/tests` tests it along with the
tablet packaging.

A pass on 2026-12-16 (Qt 6.4.2, current upstream AppLoad through
`build-appload.sh`) found no warning from the app's QML:

- Signed out, it opened on the QR sign-in, and on the token form when asked.
- A made-up token typed in was refused by lichess.org, and the board said so.
- Signed in against a stand-in, Home listed the game and every rating.
- The game opened, and moves tapped on the board went out, with the
  opponent's reply arriving on the stream.
- Game actions and the in-place resign confirmation fit the window, and
  backing out sent nothing.
- Stopping AppLoad ended the backend.

A pass on 2026-12-17 against that stand-in, with `OPPONENT_LEAVES=2`, found
no QML warning either:

- The opponent's departure showed once it was their turn, which is when lila
  takes a claim: "Opponent left · claim in ~3s", then "you can claim victory".
- Claim victory ended the game as "You won · Black left the game". Claim
  draw, once confirmed, ended it as "Draw · Black left the game". Home then
  listed no game.
- With `RULES=noEarlyDraw`, Game actions offered neither a draw offer nor a
  draw claim, only Claim victory.
- Before any move, Game actions offered Abort, with no Resign. Once
  confirmed, the game ended as "Aborted".
- Review game opened the aborted game on its starting position, and the won
  game with its moves and "Black left the game".

A later pass that day, with the opponent's offers and the faults, found no
QML warning:

- With `OPPONENT_OFFERS=2:draw,4:takeback`, the board showed "Draw offered"
  with Accept and Decline. Decline sent one decline and the board went back
  to "Your move". The takeback offer came at its ply; Accept took back the
  opponent's move, which then played another.
- A takeback of the player's own showed "Takeback pending" on Game actions.
  Cancel takeback offer sent one withdrawal, and the opponent's answer, due
  later, never came, as on lila, whose `takeback/no` withdraws one's own
  proposal as well as declining the opponent's.
- Accepting a draw ended the game as "Draw by agreement", and Review said the
  same. The final frame keeps the accepted offer's flag, as lila's does,
  which is how the backend tells an agreed draw from any other.
- With `MOVE_FAILS=429,500`, the first move came back to its square under
  "Lichess is limiting moves", and a move tried during the minute's wait
  was not sent. The next was refused as "Move rejected: Lichess is having
  trouble. Try again shortly.", with no wait, and the one after was played.
- With `MOVE_FAILS=503:8`, maintenance naming an 8 s wait in Retry-After,
  e4 came back to its square under "Lichess move submission is temporarily
  unavailable". d4, tried 2 s later, was not sent and the board stayed as
  it was. Tried again after the wait, d4 went out and was played. With
  `503:5`, e4 itself went out and was played once the 5 s had passed, and
  Opp replied. No QML warning.
- With `MOVE_FAILS=drop,lost`, the board said "Checking whether e4 was
  played…" after each hang-up. The dropped move, never streamed, came back
  after the board's 5 s wait as "e4 wasn't played. The connection to Lichess
  failed. Try again." The lost one, streamed a second after the hang-up,
  stayed played with no error, and the opponent's reply followed.
- With `ACTION_FAILS`, a draw offer answered 500 read "Lichess is having
  trouble. Try again shortly.", and one answered 429 paused every game
  action ("Actions paused", the panel saying Lichess is limiting game
  actions) while chat and Flip board stayed. A draw offer hung up on read
  "The connection to Lichess failed. Try again." That line stayed after a
  lost one went and the board showed "Draw pending"; the board now takes it
  back once the offer shows. A lost decline of the opponent's offer read
  "Draw offered · The connection to Lichess failed. Try again." beside
  Accept and Decline, and both went once the decline landed. A takeback
  offer hung up on read "Waiting for the takeback…" and then, at its
  wait's end, the connection failure; a lost one that landed showed
  "Takeback pending" with no failure, and the opponent's yes took the game
  back. A lost resignation ended the game as "You lost · White resigned",
  with no failure left behind it.
- With `ACTION_FAILS=503:8 CHAT_FAILS=503:8` (maintenance, Retry-After
  8 s), a confirmed draw offer left the button reading "Actions paused".
  The panel read "Lichess game actions are temporarily unavailable. Try
  again shortly." with the offers, Give opponent 15s and Resign greyed,
  while the chat presets, Flip board, Draw on board and Refresh screen
  stayed. With the panel left open, the line went and every action came
  back once the 8 s had passed. Hello, then answered 503 on its own route,
  read "Not sent · Lichess chat is temporarily unavailable. Wait before
  trying again." with only the presets greyed. No QML warning.
- A token Lichess refuses (401) wherever it is met signs the account out.
  With `MOVE_FAILS=401`, e4 was answered 401 and the app went straight to
  the sign-in screen, which read "Lichess rejected the current sign-in.
  Sign in again." above the QR code. With `HISTORY_FAILS=401`, History's
  first page did the same, and with `PLAYING_FAILS=401` Home's first read
  at start-up did too. The saved token is kept: restarted, the app checked
  it again (the stand-in still took it) and showed Home. With
  `MOVE_FAILS=403`, the move came back under "Move rejected: " and the
  answer's own text, which is the stand-in's "Server error"; lila answers
  a move 403 only for a token without board:play, which sign-in already
  refuses. No QML warning in any run.
- With `DROP_STREAM_AFTER`, the backend opened the board stream again at
  once, whether the cut came before any move, just after the opponent's
  reply, or while its draw offer stood. The board kept its moves and
  last-move marks and the standing offer, and later moves went out and were
  answered; a move over the offer declined it, as on lila.

A pass on 2026-12-17 at chat, with `OPPONENT_SAYS=0:Hi there;2:Good luck`,
found no QML warning:

- The opponent's greeting showed on the status line as the board opened,
  "Opp: Hi there", and went when the player's move landed; its line for
  ply 2 came with its reply.
- Game actions offered the four start presets. Hello showed a check once
  Lichess took it, and the stream's echo of it showed nothing more.
- After the player resigned, the result's band offered Good game, Well
  played and Thank you. Good game, sent after the end, showed its check.
- With `CHAT_FAILS=lost,drop,429`, a dropped Hello read "Not sent · The
  connection to Lichess failed. Try again." and could be tapped again. A
  lost one read the same at first, and Lichess's echo then marked it sent
  under that same failure; the board now takes the failure back when the
  echo names the preset that failed. One answered 429 cut its reason to
  "Lichess is limiting requests. Wait before tryi…" on every canvas; the
  caption now takes a second line. A Hello tapped again just after that
  429 went to Lichess, as the backend then held moves and game actions for
  Lichess's minute after a 429 but not chat.
- Once the backend held chat too (93468c5), a Hello answered 429 read "Not
  sent · Lichess is limiting chat. Wait before trying again." and every
  preset dimmed. Good luck tapped during the minute sent nothing. When the
  minute ran, the caption went back to "Say to Opp", and Good luck then went
  with one POST.

A pass on 2026-12-17 at the end of a game, with `OPPONENT_SAYS=3:gg
OPPONENT_RESIGNS=3` and the stand-in ending the board stream with the final
state as lila does, found no QML warning:

- Before the card change, Opp's "gg" just before it resigned went to the
  status band, which the end presets then covered: it showed nowhere. The
  card now reads "You won · Black resigned" over "Opp: gg".
- The backend opened the board stream once and did not reconnect after it
  ended with the game; the board stayed as it was for 45 s.
- Good game, sent after the end, was taken and showed its check, with no
  echo on the ended stream. Show board put "You won · Black resigned" and
  "Opp: gg" back on the status band.
- An e2 tap sent in the same instant as the tap on Home's game row reached
  the board before its first BoardState, while it read "Loading game…"
  over an empty board, and did nothing; the e4 tap after it then had no
  piece picked. This was an earlier pass's lost tap: the board takes no
  move until it has a position.

A pass on 2026-12-17 at chat flood, with `OPPONENT_RESIGNS=1` and the
stand-in dropping lines as lila's flood rule does, found no QML warning:

- Hello, Good luck, Have fun! and You too! from Actions, then e4, Opp's
  resignation and the end presets, all within ten seconds: Well played was
  taken, the fifth line, and Thank you, the sixth, was dropped. The tablet
  showed Thank you's check all the same, as the POST was answered ok, and
  the opponent never saw it. Every preset is on lila's pass list, so only
  the count can drop one; four start presets and three end presets reach it
  only in a game this short, or in quick games one after another. Good game,
  tapped as the card appeared, was held by its `TapGuard`, as designed.
- With the backend's chat pace (720a72d), the same taps had Good game taken
  as the fifth line and Well played refused before it was sent: its button
  read "Not sent" with no check, and the stand-in never saw it. About eight seconds later Well played was
  taken and showed its check.
- With backend 428a48f, a `CLOCK=90+3` game opened as "Casual Blitz •
  1.5 min + 3 sec/move", as Lichess writes it; the earlier passes below that
  read "90 sec" were before it.

A pass on 2026-12-17 at chat after the end, with backend 87ff820's chat
reads, `OPPONENT_RESIGNS=1` and the stand-in's `OPPONENT_SAYS_AFTER`, found
no QML warning:

- With "gg" typed 1 s after the end and "Thanks for the game" at 6 s, the
  result card read "Opp: gg" after the backend's read at 3 s, then "Opp:
  Thanks for the game" after its next. The card kept its place throughout,
  as its line was held blank from the start.
- A "gg" typed 50 ms after the end still showed, as the backend's first read
  came before it. A line Lichess holds before that first read counts as one
  the stream showed, so one typed in that instant would be missed; no human
  types that fast.
- With `CHAT_FAILS=lost`, Good game tapped after the end read "Not sent"
  while its answer was lost. Lichess took it a second later, and the next
  read found it, so it showed its check. "bye" typed at 9 s showed too.
- With "gg" at 5 s, Show board put "You won · Black resigned" and "Opp: gg"
  on the status band. Home, tapped about 12 s after the end, stopped the
  reads: none came after the one at 7 s, and "still there?", typed at 20 s,
  was never read.
- With `OPPONENT_OFFERS=2:draw` and `OPPONENT_SAYS=2:Draw?`, the band read
  "Draw offered" with Accept and Decline and no `lichess` line. Accepted,
  the card read "Draw by agreement" and "Opp: Draw?", then "Opp: gg" after
  the read; lila's "Black offers draw" and "Draw offer accepted" never
  showed, from the stream or from the reads.
- With the board stream cut 0.3 s before Opp resigned
  (`REPLY_AFTER=8 DROP_STREAM_AFTER=12.3`), the backend learned the end
  from its reconnect a second later. Before e4719f2, "gg", typed 0.4 s
  after the end, was already in the first read and counted as shown, so it
  never appeared. Since the reads start after the stream's own last lines,
  the card read "Opp: gg" when looked at 15 and 19 s after the move, and
  "Opp: anyone?" at 35 s, with no QML warning.
- A board opened mid-game, after the app restarted while the game went on
  (`REPLY_AFTER=2 OPPONENT_RESIGNS=3 "OPPONENT_SAYS=2:hello there"`),
  showed no line until the end, as its fresh stream had none. Before
  bd3bf15 the card then read "Opp: hello there", said before the restart:
  with no line from the stream to start after, the first read counted
  every line as new. Since bd3bf15 a board first opened past ply 1 takes
  its first read as already shown. The card had no line 10 s after the
  end, after reads at 0, 3 and 7 s. A line said within one read's
  round-trip of the end was then missed. Since 89255d7 such a board reads
  the chat as it opens and takes what follows that read as new: with
  `"OPPONENT_SAYS_AFTER=0:gg"` added, "gg" was in the first read after the
  end, and the card read "Opp: gg" and never "hello there". With the board
  open throughout, the stream's own "hello there" was not shown again.
- Give opponent 15s, with `REPLY_AFTER=2 OPPONENT_RESIGNS=3
  "OPPONENT_SAYS_AFTER=0:gg"`: Game actions asked "Confirm 15s gift",
  which sent `add-time/15`; the board read "Your move · 15 seconds added
  to opponent" and Opp's clock rose by 15 s. The stream's only chat line
  was then lila's notice, which no read keeps: the case 498477b's
  message names, where such a board took no line of the first read
  after the end as new. With 498477b "gg", in that first read, showed as
  "Opp: gg" on the card. No QML warning.
- A limited chat read, with backend 740797c and `CHAT_READ_FAILS=429
  REPLY_AFTER=2 OPPONENT_RESIGNS=3 "OPPONENT_SAYS_AFTER=0:gg"` (lila's 429
  names no wait, so the backend waits its minute). On a board there from
  the start, the first read after the end was answered 429 and the next
  came 60.1 s later. The card had no line 12 s after the end and read "Opp:
  gg" after that read; before 740797c the reads gave up at the 429. On a
  board opened mid-game after a restart, the read as it opened was answered
  429. The game ended 6 s later, and the next read came 60.1 s after the
  429, then reads went on at 3 s and 4 s gaps. That card never showed
  "gg": with no read as the board opened, the first read after the end is
  taken as already shown, by design, since it cannot tell a line said at
  the end from older ones. Since 87b378c the read as the board opened is
  made again after the wait. With `"OPPONENT_SAYS=2:hello there"` added
  (said before the restart), the read went out again 60.1 s after the 429,
  the game ended 8.6 s after that, and the card read "Opp: gg", never
  "hello there". Ended 16.7 s after the 429, inside the wait, the card
  still showed no line, and no "hello there" either, once the reads after
  the end came 60.1 s after the 429. A correspondence board (`CLOCK=3d`), where Home
  is offered mid-game, had its read limited as it opened after a restart.
  Reopened from Home twice within the wait, it opened its stream each time
  and read no chat; reopened after the wait, it read the chat again. No QML
  warning in any run. With `CHAT_READ_FAILS=503:5`, a maintenance answer
  naming a 5 s wait, the read after the end's 503 came 5.0 s later rather
  than at the usual 3 s, and the card read "Opp: gg" from it.
- With backend 00e13fa, which waits for the reads to stop when the board
  is left, Home tapped on the card during the reads showed Home within
  1.5 s. No read came after it, and "still there?", typed at 9 s, was never
  read.
- Rematch during the reads, with `GAMES=2 OPPONENT_RESIGNS=1 REPLY_AFTER=3
  "OPPONENT_SAYS_AFTER=1:gg;9:still there?"`. The card read "You won ·
  Black resigned" and "Opp: gg". Rematch, tapped about 10 s after the end,
  sent "Opp · 10+0 Rapid · Casual · Black". The stand-in then started every
  game with the player White (it plays the side asked since 3ce6025, as
  below), so the board opened as White on Chal0001. The
  first game's reads stopped there: "still there?" was never read. The new
  board showed no line from the first game. Its own end showed none at
  first, then "Opp: gg" from its own read. History read "2 games loaded",
  both "vs Opp · Win · Black resigned", and the top row opened 1. d4, the
  newer game. While the new board waited for its first move, the backend
  read `account/playing` every 2 s: the silent-clock-start probe, every
  20 s outside test-endpoint builds. No QML warning.
- Rematch declined, with `CHALLENGE_ANSWER=decline`: New game opened on
  Challenge a friend with the Rematch's terms filled in (Opp, 10+0,
  Casual, Black) and "Declined: "I'm not accepting challenges at the
  moment."". A Quick pairing from there for another side than Black opened
  the board on StandIn2.
- A Quick pairing for Black, the side the Rematch had asked for, never
  opened its board, though the stand-in started the game. The stand-in
  had given the player White, and the
  app's seek matching (`SeekMemory.seekMatches`) takes a lobby start only
  on the side the seek asked for, so it rightly took the game for someone
  else's: lila pairs a seek only on its side. The fault was the
  stand-in's, which now plays the side asked (3ce6025). Since then a Quick
  pairing for Black, with `NO_GAME=1`, showed "Lichess matches a chosen
  side only with the opposite choice or from its lobby, so the wait is
  often longer." under the side, then "Waiting for an opponent… 10+0
  Rapid · Casual · Black", and the board opened turned with Opp's first
  move highlighted and "Your move". Once, under load from an aarch64
  build, the first tap on Find an opponent left the button drawn pressed
  and sent nothing until a second tap: the release never reached it. Eight
  more runs, five of them under four busy loops, sent the seek on the
  first tap. So did 40 rounds of Find an opponent then Cancel under four
  busy loops, in half of them with Black tapped 0.2 s before, as in the
  run that stuck; every Cancel withdrew its seek. The button's only silent
  refusal is the state that also disables it, so the lost release reads
  as the emulator's synthetic input under load, not the app's.
- The player as Black, with `GAMES=2 OPPONENT_RESIGNS=1 REPLY_AFTER=2
  OPPONENT_MOVES=e2e4`. The first game, as White, ended "You won · Black
  resigned", and its Rematch went as Black. The new board turned over:
  Black at the bottom, rank 1 at the top, files h to a. It read "Waiting
  for opponent" until Opp's 1. e4 came in, highlighted on e2 and e4, then
  "Your move". After 1… e5 Opp resigned, and the card read "You won ·
  White resigned". History read "2 games loaded": the top row "Black ·
  Rapid 10+0 · Casual · White resigned" with the black marker, then the
  White game. No QML warning.
- A promotion as Black, with `PLAYER_COLOR=black "FEN=k7/8/8/8/8/8/p7/7K
  w - - 0 1" OPPONENT_MOVES=h1g2`. The board read "Casual Rapid • From
  Position • 10 min + 0 sec/move", turned, with Opp's Kg2 highlighted and "+1" under the
  player. The pawn tapped onto a1 (top right on the turned board) asked
  "Promote a1" with queen, rook, bishop, knight and Cancel; the queen sent
  `a2a1q`, and the black queen stood on a1 with "+9" and Opp's next move
  highlighted. No QML warning.
- Offers as Black, with `PLAYER_COLOR=black OPPONENT_MOVES=e2e4,g1f3,f1c4
  OPPONENT_OFFERS=3:draw TAKEBACK_ANSWERS=yes`. Opp's 2. Nf3 came with
  "Draw offered", Accept and Decline; Decline sent `draw/false` and the
  board read "Your move". After 2… Nc6 3. Bc4, Offer takeback in Game
  actions showed "Takeback pending" on the Actions button. Opp's yes took
  back both half-moves, to 2. Nf3 highlighted with the knight back on b8,
  and the player's clock read again what it read at 3. Bc4, as on lila,
  where a takeback switches the clock and restarts its timer, charging
  the thinking time to no one (scalachess `Clock.takeback`). No QML
  warning.
- Review of a game as Black (`PLAYER_COLOR=black OPPONENT_MOVES=e2e4,g1f3
  OPPONENT_RESIGNS=3`), opened from the card's Review game: "Win vs Opp
  (1580)", "Casual Rapid · White resigned", the board turned as on the
  live board, at the starting position with 1. e4 e5 2. Nf3 Nc6 listed.
  The last-move button showed "2… Nc6" with b8 and c6 marked, and one
  step back "2. Nf3" with g1 and f3. No QML warning.
- The computer as White: Play the computer at level 3 with Black sent the
  side, and the board opened turned against "Stockfish level 3" with its
  1. b3 marked and "Your move". Before the player's first move Game
  actions offered Abort and no takeback, as lila's abortable and
  takebackable say. After 1… e5 2. Nc3 it offered Take back move and
  Resign, no Abort and no draw; Take back move went back to 1. b3 at
  once, as lila's computer takeback does. No QML warning.
- A correspondence game as Black (`CLOCK=3d PLAYER_COLOR=black`): Home's
  row read "Opp 1580 · Your move · 2d 23h left" once Opp's 1. b3 came,
  its thumbnail turned with b3 marked, and the board opened as "Casual
  Correspondence • 3 days/move", turned, with "2d 23h" on the player's
  clock. No QML warning.
- Chess960 castling as Black, from "rbbqnnkr" (`VARIANT=chess960
  PLAYER_COLOR=black OPPONENT_MOVES=a2a3,b2b3,c2c3`), where the king's
  castle leaves it on g8. The board read "Casual Rapid • Chess960 • 10 min
  + 0 sec/move", turned. After 1… Ng6 the king on g8, tapped, marked h8's
  rook as its castle and f8 as a plain king move; h8 sent `g8h8`, as lila
  takes a Chess960 castle, and the rook stood on f8 with the king still on
  g8. No QML warning.

A pass on 2026-12-17 at New game, with `NO_GAME=1`, found no QML warning:

- Find an opponent showed "Waiting for an opponent… 10+0 Rapid · Casual ·
  Random color", and the board opened on the pairing. Cancel sent the
  seek's withdrawal, the form came back, and no game started.
- A computer game at level 5 opened against "Stockfish level 5". Game
  actions offered Take back move with no draw offer, and the takeback went
  straight back to the start.
- A challenge showed "Challenge sent, waiting for a reply…", then opened the
  board on the challenge's ID once accepted. A declined one brought the form
  back with Lichess's reason. A withdrawn one sent its cancel, and nothing
  started.
- A correspondence seek left Home saying it was posted for 3 days a move,
  with Dismiss.
- With `CREATE_FAILS`, a seek answered 429 read "Lichess is limiting seeks
  and computer games. Try again shortly." A challenge hung up on read "The
  connection to Lichess failed. Try again." A computer game hung up on but
  started once read the same, and New game stayed on its form while Lichess
  started the game a second later, so trying again would start a second one.
  With the backend's lost-answer search (5afd4da), a level-5 game hung up on
  but started a second later (`CREATE_FAILS=lost`) opened its board against
  "Stockfish level 5" with no failure shown. One hung up on with no game
  (`drop`) read "Lichess didn't answer. If the game started, it is on Home."
  after 5 s, with Start offered again.
- With `CREATE_FAILS=503:6` (maintenance, Retry-After 6 s), Find an
  opponent read "Lichess game creation is temporarily unavailable. Try
  again shortly." and went grey; a tap during the wait sent nothing. After
  the 6 s the line cleared and the button came back, and the next tap
  posted the seek; the board opened on the pairing. No QML warning.
- Starts in seconds: a challenge set to 1.5 minutes + 3 showed "1.5" and "3"
  as a Custom Blitz with the Blitz rating, and went as `clock.limit` 90 with
  increment 3. Declined, its form came back still at 1.5 + 3. A computer game
  at ½ + 5 went as 30 + 5. A seek at 1.5 + 10 was posted as `time=1.5`,
  waited as "1.5+10 Rapid · Casual · Random color", and Cancel withdrew it.
  A 1.5 + 3 challenge whose answer was lost stayed listed on Home as "You
  play White · 1.5+3 · Casual · Standard", with Withdraw.
- A 1.5 + 3 game (`CLOCK=90+3`) opened as "Casual Blitz • 90 sec + 3
  sec/move" with 1:21 on each clock. Resigned through Game actions (Confirm
  resignation), it read "You lost · White resigned", and Rematch sent the
  same terms back (`clock.limit` 90, increment 3; the stand-in logged
  "90+3"). The stand-in's refusal opened Challenge a friend at Custom
  1.5 + 3, Casual, Black, with its reason under the form.
- New opponent and a computer Rematch kept such starts too. A 1.5 + 10
  seek (`CLOCK=90+10`) paired as "Casual Rapid • 90 sec + 10 sec/move";
  resigned, its result card offered New opponent, which posted the seek
  again as `time=1.5`, increment 10, and on the refusal opened Quick
  pairing at Custom 1.5 + 10. A computer game at ½ + 5 (`CLOCK=30+5`,
  level 3) read "Casual Blitz • 30 sec + 5 sec/move"; its Rematch went as
  `clock.limit` 30, increment 5, and the refusal opened Play the computer
  at level 3, ½ + 5, Black.
- An incoming challenge (`INCOMING`, `CLOCK=180+2`) showed under Challenges
  as "Opp 1580 · You play White · 3+2 · Casual · Standard" with Accept and
  Decline. Decline sent one decline (reason `generic`: the backend names a
  reason only for a challenge the board cannot play) and the row went.
  Accept opened its board on the challenge's ID as "Casual Blitz • 3 min +
  2 sec/move", White to move. Withdrawn by Opp while shown, the row went
  once the cancel arrived and Home read the list again.
- Endings from the other side of the board: mated by Opp (`OPPONENT_MOVES=
  e7e5,d8h4` after f3 and g4) read "You lost · Checkmate" with the king
  marked; Opp resigning at ply 3 read "You won · Black resigned", Opp's
  clock charged for its turn. At ¼ + 5 (Blitz, so the board takes it) the
  player's clock ran down from 0:13 once each side had moved, and lila's
  `outoftime` read "You lost · White ran out of time". At 15 + 0
  (UltraBullet) Home listed the game as too fast for tablet play.
- History and Review: after Opp resigned a 3 + 2 game, History listed "Win
  · vs Opp (1580) · White · Blitz 3+2 · Casual · Black resigned", and the
  card opened Review on the exported game ("Casual Blitz · Black resigned",
  1. e4 b6 2. d4).
- Backend 6ad47da's abort for a game nobody claims: a computer game whose
  answer was lost, with New game left at once, was found once the stand-in
  started it and aborted (`POST .../abort`); Home listed no game.
- A correspondence game (`CLOCK=3d`): Home listed "Opp 1580 · Your move"
  before the first move, as lila's lobby does, and "Your move · 2d 23h
  left" after it. The board read "Casual Correspondence • 3 days/move",
  showed only the side to move's clock (2d 23h, then Opp's 3d 0h), asked
  "Confirm e4" (the tablet's default; a saved token seeds no preferences),
  and offered Explore position but no time gift in Game actions. Resigned,
  History listed "Loss · White · Correspondence · 3 days · Casual · White
  resigned".
- A board stream cut (`DROP_STREAM_AFTER=8`) while the player's 3 + 2 clock
  ran: the board reopened its stream and the clock kept counting from
  lila's live time (2:45, then 2:25 some twenty seconds later; above a
  minute it redraws every 10 s, as `clockRefreshIntervalMs` sets).
- Settings round trip: Confirm moves set to Never wrote `"confirm_moves":
  "never"` to `settings.json`, and the next correspondence move went
  straight out (`POST .../move/e2e4`, no Confirm). After an app restart
  Settings still read Never. Board coordinates off took the files and ranks
  off the board. With Extra resign confirmation on, resign took three taps:
  Resign, Confirm resignation, then "Tap again to resign" (the second tap
  sent nothing), and abort the same with "Tap again to abort". Before this
  pass the last step kept the "Confirm …" label, so its tap changed nothing
  on screen. With Opp slow to answer (`REPLY_AFTER=6`), d2–d4 played on
  Opp's turn read "Premove queued · d2–d4" and went out as soon as Opp
  moved; with Premoves off the same taps queued nothing and sent nothing.
  With Live clock off, the player's running 3 + 2 clock stayed at 2:50,
  marked as running, for the 25 s until the next move.
- From Position (`FEN=7k/P7/8/8/8/8/8/K7 w - - 0 1`): Home listed "Your
  move · Blitz · From Position" and the board "Casual Blitz • From Position
  • 3 min + 2 sec/move". a7–a8 offered "Promote a8" with all four pieces;
  the knight sent `a7a8n`, and king and knight against a bare king read
  "Draw · Insufficient material". Review opened on the starting position
  with "1. a8=N". With Auto-queen on Always the same move went out as
  `a7a8q` with no picker, the player's material line reading +9. Qf7
  against the lone king (`7k/8/6Q1/8/8/8/8/K7 w - - 0 1`) read "Draw ·
  Stalemate", listed in History as "Draw · vs Opp (1580) · White · Blitz
  3+2 · From Position · Casual · Stalemate"; its Rematch asked for the same
  position (`180+2 from 7k/8/6Q1/…`) and, refused by the one-game stand-in,
  opened Challenge a friend at 3+2, Black, "Starts from the last game's
  position."
- Threefold repetition (`OPPONENT_MOVES=g8f6,f6g8,g8f6,f6g8` against
  Nf3, Ng1 twice): at ply 8 Game actions offered "Claim threefold
  repetition" in place of Offer draw; Confirm draw claim sent `draw/true`,
  which the stand-in, as lila's Drawer.yes, takes as the claim, and the
  board read "Draw · Threefold repetition". The start-of-game greetings
  were gone from Game actions by then, as lila offers them only in the
  first five plies.
- Fifty moves (`FEN=7k/8/8/8/8/8/8/KR6 w - - 99 60`): Rb1–b2, the hundredth
  half-move without a capture or pawn move, read "Draw · Fifty moves
  without progress"; the stand-in draws there as lila's autoDraw does, not
  at FIDE's seventy-five. Review opened on the starting position with
  "60. Rb2".
- Chess960 (`VARIANT=chess960`, start qnrbbnkr): Home listed "Your move ·
  Blitz · Chess960" and the board "Casual Blitz • Chess960 • 3 min + 2
  sec/move" on that start. After Ng3, the king on g1 offered f1 and its own
  h1 rook; the tap on h1 sent `g1h1`, leaving the king on g1 and the rook on
  f1, and Opp's `g8h8` did the same for Black, marked g8 and h8. Moves read
  "1. Ng3 Ng6 2. O-O O-O", and Starting position showed the Chess960 start.
  Review ("Casual Blitz · Chess960 · White resigned") started there and
  ended with both kings on g and both rooks on f. Before this pass,
  stepping back to a castle, and Review, marked the rook's own move (h1
  and f1) where the live board had marked the king and its rook; both now
  mark g1 and h1, as lila's UCI names the castle.
- Review's lookups against the stand-in's: Cloud eval on the start read
  "Cloud +0.2 · best 1. d4" with its arrow; stepping on cleared it, and the
  next tap read "Cloud −0.2 · best 1… d5". Opening explorer (Masters) on
  1. e4 read "B00 · King's Pawn Game", 499,876 games, twelve moves with
  their bars (a share's label only where it fits), and Lichess rated
  asked again with `recentGames=0`; Try on d5 opened Explore with "1… d5"
  as the candidate line. A cloud evaluation answered 429 read "Lichess is
  limiting cloud evaluations. Try again shortly." with the button held as
  "Cloud eval paused" for lila's minute (a tap then sent nothing), then
  "try again"; a 500 read "Could not load cloud evaluation. Try again.",
  and past the cloud's moves the button read "Cloud eval not cached". In a
  Chess960 review the explorer asked the Lichess database only
  (`variant=chess960`, no Masters choice); answered 429 it read "Lichess
  limited opening statistics requests." with "Retry available shortly",
  and the retry a minute later listed O-O first, whose Try played the
  castle (king on g1, rook to f1). With no games anywhere it read "No
  games found at this position."
- With `LOOKUP_FAILS=503:30,503:30` (maintenance, Retry-After 30 s on the
  first cloud evaluation and the first explorer read), Review read "Lichess
  cloud evaluations are temporarily unavailable." with the button held as
  "Cloud eval paused", and the Masters explorer read "Lichess opening
  statistics are temporarily unavailable." over "Retry available shortly".
  The two waits ran apart, as the backend keeps them. Within them a tap on
  Retry, on Lichess rated (which showed the wait in muted text over
  "Statistics available shortly", as nothing had been asked of that
  database) and on Cloud eval sent nothing. Without a tap, the cloud
  button read "try again" once its 30 s had passed, and the tap read
  "Cloud +0.2 · best 1. d4" with its arrow. Reopened, the explorer kept
  the Lichess rated tab and loaded it at once. With `503:8,503:5` the
  retries after the waits loaded both. No QML warning in either run.
- With `EXPORT_FAILS=503:20,503:20 HISTORY_FAILS=503:20` (maintenance,
  Retry-After 20 s): after a resignation, Review game on the result card
  read "Lichess game exports are temporarily unavailable. Try again
  shortly." in the card's review column over "Retry available shortly",
  and a second tap sent nothing; once the 20 s had passed the button read
  "Retry review". History's first read showed "Lichess game history is
  temporarily unavailable." over "Retry available shortly", then "Retry",
  which listed the game. Opening it took the second export fault: History
  said so in its banner with "Game exports available shortly" above the
  filter, a tap on the row within the wait sent nothing, and the tap after
  it opened Review. No QML warning.
- With `PLAYING_FAILS=503:20`, Home's first read of the games in progress
  after sign-in read "Lichess game-list updates are temporarily
  unavailable. Retrying automatically." with Retry games and Refresh all
  of Home held and the header's dot hollow; a tap on Retry games sent
  nothing. When the 20 s had passed Home read the list again by itself and
  showed the game on the player's move, with the dot filled. No QML
  warning.
- A gateway 504 (backend a8e1bb7; the stand-in's `gateway` fault answers
  504 in HTML and carries the request out a second later): e4 read
  "Checking whether e4 was played…", then showed once the stream had it,
  and Opp answered. A plain 504 that nothing followed read "e4 wasn't
  played. Lichess didn't answer in time. Try again." once the stream showed
  the board without it, and e4 played again went through. A computer game
  answered 504 showed "Starting game…" and opened on the game Lichess made.
- Sign out took two taps ("Tap again to sign out"), revoked the token
  (`DELETE /api/token`, answered 204 as lila does) and opened the QR
  sign-in with the token file gone. Before the stand-in answered that
  route, its 404 drew "Signed out. Lichess did not confirm the token was
  revoked — revoke it at lichess.org/account/oauth/token.", which is the
  app's word for any refused revoke.
- A correspondence seek whose answer was lost (37df71c) read "Lichess didn't
  answer. The seek may be posted; a game it pairs shows on Home." on one
  line, with Find an opponent offered again.
- Lichess gone quiet (the stand-in stopped with `kill -STOP`, as a lost
  Wi-Fi link leaves connections open with nothing answering, then resumed
  with `kill -CONT`): d4 played into the silence read "Submitting d4",
  then "Reconnecting · d4 wasn't played. Lichess didn't answer in time.
  Try again. · Waiting for the board…", with the pawn back on d2 and the
  player's clock charged for the wait; the board took no move while it
  waited for its stream. Resumed, the stand-in read the move the app had
  given up on and played it, as lila would, and the board followed the
  reopened stream to d4. Stopped while Opp thought, the board read
  "Reconnecting…" and, resumed, showed Opp's reply. A computer game started
  into the silence read "Lichess didn't answer. If the game started, it is
  on Home."; Home, opened then, read "Offline — Lichess unreachable" and
  "Can't reach Lichess. Check your connection and retry.", keeping the
  last ratings. Resumed, Home listed the game Lichess had made from that
  request and the bar read Online again. A real-time seek posted into the
  silence read "Connecting to matchmaking…", then "Lichess didn't answer
  in time. Try again."; resumed, the stand-in found the seek's connection
  closed and, as lila drops such a seek, paired nothing. Before this pass
  the ratings kept "Couldn't refresh ratings." until Retry was tapped;
  Home now reads them again with the games once the account's stream is
  back. The stand-in as first written played a move the app had hung up
  on but never answered it; its opponent now plays on either way.
- Fifteen queens (`INCOMING=stay` with `FEN=Q5Q1/2QKQ3/Q6Q/Q4Q1Q/3k4/1Q4Q1/Q3Q3/2Q4Q
  w - - 0 1`, 223 legal moves, after backend 6bdb2a0 gave move generation
  room for any start Lichess takes): Home listed Opp's challenge as "You
  play White · 10+0 · Casual · From Position", and Accept opened the board
  on it, the material tray overlapping the fifteen queens with "+135" as
  lila's does. The a8 queen offered the twelve squares python-chess lists;
  a8–d5 read "You won · Checkmate", and Review started on the fifteen
  queens with "1. Qa8d5#", disambiguated by the full square as standard
  SAN needs there.
- The board's own tools mid-game (`REPLY_AFTER=1
  OPPONENT_MOVES=e7e5,b8c6,g8f6,f8c5`). Moves listed "1. e4 e5 2. d3 Nc6
  3. Be2 Nf6" with the last marked. Tapping 2. d3 showed that position,
  read "Viewing 2. d3" and offered Return to live, while the player's clock
  kept running. Moves shrank to its 96 px target there, and its label
  still fit. A tap on Resign showed the in-place "Confirm resignation"
  and sent nothing; reopened, Game actions read plain Resign again. Flip
  board turned the ranks, files and clocks. Draw on board read "Drawing ·
  tap or drag"; a drag drew the g1–f3 arrow and a tap ringed e5, where
  they were made on the turned board, and sent no move. Game actions then
  offered Stop drawing and Clear drawings. After Stop drawing, b1–c3
  tapped on the turned board went out as `b1c3`, and the shapes were gone
  once it and Opp's reply had landed. No QML warning.

The small box over the account name at the top right of every emulator
shot belongs to the emulator, not the app: it stays with the app's top bar
hidden, and the bar drawn alone shows only the dot and the name.

A test-endpoint backend drops a departure notice that is not refreshed
within 4 s. A stand-in that resends at lila's 5 s tick therefore shows each
notice only when it is resent, so this stand-in resends every 3 s by default.

On 2026-12-16, `docker/local-pc`'s image built unchanged on Ubuntu 24.04. Its
entrypoint built AppLoad through `build-appload.sh`, built the backend and
`resources.rcc`, staged the app and started AppLoad under Xvfb. The app
launched on AppLoad's socket, the sign-in screen drew, and noVNC answered
on port 6080.

This does not cover e-ink, xochitl's input or the tablet's own AppLoad
build.

## Highest-value remaining work

`docs/TABLET_CHECKLIST.md` lists the steps below as a checklist, each with
what should happen.

A final real-device pass for ghosting, latency, physical touch size, and
Paper Pro Move orientation: check that the app opens portrait on the Move
and, with a keyboard folio on a Paper Pro, that the landscape side layout
fills the surface xochitl hands AppLoad. On the same pass, put the tablet
to sleep while a button is held for a Lichess wait (a 429's minute, say)
and wake it after the wait: the screen's waits rely on the wall clock
running on through suspend, as Linux keeps it, so the button should be
free within two seconds of waking.

On the same pass, check the double-tap guard with a finger, since only a
tablet shows whether its scene graph reports frames, and that decides how
long the guard waits (libqsgepaper's `EPRenderLoop` has no `frameSwapped`
in its symbol list; `afterRendering` should still come, as every loop
draws through the window's own `renderSceneGraph`). Double-tap
Settings on Home: Settings opens and nothing on it takes the second tap
(Sign out stays shut). Tap History and, before it has drawn, tap where a
card will be: no game opens. A second tap after the screen has drawn
works as usual. Tap Sign out, then quickly tap just above it and on it
again: it stays armed, and nobody is signed out. If the tap on History's
card does open a game, the tablet reports no frames, and the guard keeps
only the plain double-tap time and radius (the Settings double tap is
still caught then). Since round 149 the
guard matches each frame to its sync, so a loop that draws on a render
thread of its own is covered as one on the GUI thread is, provided it
sends afterAnimating; one that reports no syncs has every frame count, as
before. If `EPRenderLoop` draws on its own thread without afterAnimating,
a frame synced before a tap and reported after it can still be taken for
the answer. A sync it does not draw (as the threaded loop of Qt's
software scene graph skips one that changes nothing) holds the answer
undated for 250 ms more at most. Left alone after a tap, the window should
go still within half a second: no frames at rest. If it keeps drawing
(the panel keeps refreshing, or the battery drains on an idle screen), a
timer is being restarted by the frames it causes, as the guard's sweep was
before round 151's second review.

On the same pass, have a second account send chat lines in Russian, Greek
and Vietnamese, and one with an emoji ("gg 👍"): the first three should read
in the app's own typeface, as on the emulator. Emoji are not in the bundle
(no Inter has them); they draw from the firmware's fonts if it has an emoji
face, and otherwise as boxes or nothing. So do other scripts (Arabic, Hebrew,
Hindi, CJK). If they show as boxes, widening the subset for them is not an
option, as Inter does not draw them; that would need a second bundled font.
What is known of the firmware's fonts without a tablet: 3.x ships Noto (13
files in `/usr/share/fonts/ttf/noto`, used "for most text") and EB Garamond
(https://remarkable.jms1.info/info/fonts.html), and its fonts have no CJK
glyphs, so Chinese, Japanese and Korean show as boxes unless the owner adds
a font under `/home/root/.local/share/fonts`
(https://github.com/chenhunghan/remarkable-cjk-fonts). The same page shows
Hebrew drawn on stock firmware, and a report it quotes saw emoji drawn in
grey. So before round 155 an opponent's Russian or Greek line most likely
drew in Noto Sans beside Inter's Latin, not as boxes; the bundle now keeps
it in one face. `fc-list` on the tablet would settle the rest.

On the same pass, time the first screens after an install. Open the app:
Home should come up as soon as the saved sign-in is checked, as on later
opens, because it compiled during the check. Wait about three seconds on
Home, then open a game: the board should come up about as fast as on a
second visit, because it was compiled while Home was up. Then count xochitl's cache files
(`find /home/root/.cache -name '*.qmlc' | wc -l`) after a reboot and an app
open, and again after a reload of AppLoad's list and an app open. No files
at all means xochitl keeps no cache, so every boot compiles (and the
warm-up matters most). A count that holds across the reboot means boots
reuse it. About 77 more after the reload is the 2 MB set each reload
leaves behind, which only AppLoad could stop.

On the same pass, go back to Home from a game: the panel should change once
to Home with its games, ratings and any challenge, marked "Showing the last
loaded games.", and once more when the read lands (the mark goes), never
to "Loading your games…" first. With many games, note how long Back takes
to show Home: the rows are now built before its first frame, their mini
boards only for the first page (some 50 ms for 50 games here, before the
tablet's own factor). Then turn the page: its boards should be drawn in
the same refresh as the page, not a moment after it.

Then open Review on the longest analysed game in History: note the time
from the tap to the board and score sheet, which took about 0.25 ms a ply
here (plus 35 ms) once the sheet was built only once (round 162). The
sheet should appear with its clocks and judgment marks in the same
refresh as the board.

On the same pass, find out how the tablet hints fonts, which decides
whether texts fitted to a pixel can be cut there (round 234). Run
`fc-match -v Inter | grep -E 'hint|antialias'` if the firmware has
fontconfig's tools, or read the hinting files under `/etc/fonts/conf.d`.
The epaper platform plugin may also set its own hinting. `hintfull` is the
case that matters: there, look at Review's judged-move row and opening
line, the first to be cut by a pixel or two, and at the widths listed
under round 234. Round 234 also says how to measure Review's fits exactly.

On the same pass, close the app with AppLoad's X (rounds 306–316). In the
emulator a tap unloads only the app's screens and leaves the backend
following the games, and a press and hold ends both. Check that the
tablet's AppLoad does the same: a move and a draw offer made while the app
is closed should be on the board when it reopens, a seek should be
withdrawn as the app closes, a correspondence challenge should stay on
Home under "Sent challenges", and after a press and hold the backend
should be gone while the sign-in and settings stay.

Then open the app with Wi-Fi off (step 29, round 318): the start-up check
fails at once, and once Wi-Fi is back Home should open by itself within
about a minute, with no tap. A tap made as it opens should do nothing, and
one a second later should work (step 30, round 319). Then challenge the
second account and, as it accepts, tap where Cancel challenge stood: that
tap should do nothing, and a tap on a pawn a second later should pick it
up (step 31, round 321).

Last, the top bar's offers (steps 33-37, rounds 341, 343 and 346): an
invitation that comes while Settings shows should be offered as "New
challenge · View" beside the whole title and open Home; none should show
while New game waits for an opponent; an arena game paired while Review
shows should be offered as "Arena game started · Play" and open its board;
and an opponent's rematch offer should stay on its board's card and come
to the bar once Review opens. Note there whether Lichess announces the
offer's withdrawal, which lila seldom does (round 348).

Eleven changes to files that judge the work wait for the owner, as patches
in `docs/proposed-test-changes/` (see its README for how to apply them).
All were checked here; none is applied:
- `qr-code-retry-grabs.patch`, for the one known suite flake: the QR pixel
  helper grabs again until a grab is right. Under load on Qt 6.12.1 the
  current helper failed 5 of 80 runs, the patched one 0 of 120, and it
  still fails a canvas that drops a span or leaves an edge unpainted.
  Run alone on Qt 6.12.1 in round 219, the current helper failed 1 of 10
  runs at 7529109 and 4 of 20 at aa91ab6 (the QR files are the same in
  both); with the patch applied at 7529109, 30 of 30 passed. Under Qt's
  aggressive collector on 6.8.3 (round 239), the current helper failed
  its one run and the patched one passed three of three.
- `monkey-hidden-and-deleted-targets.patch`, for the stock monkey: a
  target that hid as the tap landed (the board's Home button, when its
  wait ends mid-tap; round 236 met it twice more in the touch monkey) is
  logged rather than failed, and `label()` stops
  throwing on a deleted or missing control. The current `label()` throws
  on both on every Qt tried (6.4.2, 6.7.3, 6.8.3, 6.9.3, 6.12.1): `String()`
  of a deleted control throws, and a missing one has no name to read.
- `test-only-app-code.patch`, for the app code only tests reach (rounds
  289 and 290): Home's own connection state, which `main.qml` never
  feeds, the arms of `LoginScreen.statusText()` its one caller never asks
  for, and History's `filterSummary()`, which the screen no longer shows.
  The tests lose only lines that set or read Home's state, and read what
  the screen shows in place of the other two.
- `home-moved-cards-frame.patch`, for a flake on threaded render loops
  (round 302): `settle()` in `tst_home_moved_cards.qml` asks the window
  for a frame before it waits, so `init()`'s wait no longer times out
  when the previous test's last change was drawn between tests. With
  OpenGL's threaded loop, 17 of 27 whole-file runs on Qt 6.7.3, 6.8.3,
  6.9.3 and 6.12.1 failed without it (round 304); with it, all 30 runs
  passed, and so did the full suite on 6.7.3, 6.8.3 and 6.9.3.
- `standin-stockfish-name.patch`, for the stand-in (round 310): it names a
  computer opponent "Stockfish level N", as lila's `Namer.playerTextUser`
  does, in place of "A.I. level N", so Home and the board read the same
  name in the emulator. One stand-in test pins the old name; with the
  patch all 90 stand-in tests pass (rechecked in round 349).
- `standin-berserk-running-clock.patch`, for a stand-in test flake
  (round 343): the berserk test reads White's clock after Opp's reply as
  at most the penalised time and less than a second under it. That clock
  runs from the reply and is read as the line is made, as lila reads it,
  so under load it read 79,999 for 80,000 in 2 of 8 runs; patched, 20 of
  20 passed, and a stand-in that takes the penalty twice still fails.
- `monkey-point-handlers.patch`, for the stock monkey (round 344): its
  model of where a press lands stops counting a `PointHandler` as taking
  it. Since round 321 put a window-wide guard of three `PointHandler`s in
  `main.qml`, the model read every control as covered and clicked it
  unchecked, so neither "tap not delivered" nor "shown but not drawn"
  could fire; a Back button that takes no press passed 59 taps, and
  patched, the monkey stops on the first. It also lets a turn's queued
  work run before probing (round 345), which kept Review's move list from
  disabling Previous under a probe.
- `touch-bounds-point-handlers.patch`, for the suite (round 345):
  `tst_touch_bounds.qml` has the same model, and since round 321 every tap
  in `test_aTapOnAControlReachesIt` reached the window-wide watch, which
  it leaves out as a backdrop. A touch area laid over the Back button
  passed all 74 rows; patched, the 39 with a Back button fail, and the
  file passes 290 of 290 on Qt 6.4.2 and 6.12.1.
- `double-tap-drawn-gap.patch`, for a suite flake (round 358):
  `test_aLostSyncIsDroppedWhileTapsComeQuickly` dates its second press
  150 ms after the first tap's answer was drawn, not 150 ms after the
  first tap's release. The guard rightly swallows a press made before that
  answer was drawn, so the current test fails whenever Settings takes more
  than 150 ms to draw: once in round 357's full suite on Qt 6.12.1, and 4
  of 4 runs alone with the QML disk cache off on 6.12.1 and 6.4.2.
  Patched, those 4 passed, the file passes on both, and a guard that
  counts presses up to a second after the draw as before it still fails.
- `departure-claim-layout.patch`, for the suite (round 368): the cut,
  overlap, contrast, outline, caption, touch-bounds and finger-width
  probes also open Game actions with an opponent who left, so they reach
  the claim button, the separate "Claim draw" row and round 366's note. It
  only adds lines. A note that does not wrap, and a claim button 60 px
  high, passed every current test; patched, both fail, and the app as it
  is passes, alone and with `touch-bounds-point-handlers.patch`.
- `game-actions-layout.patch`, for the suite (round 369): the same probes
  also open Game actions with offers either way, Abort and Berserk, a
  threefold claim, an opponent who can't checkmate, a challenge with no
  abort, everything offered at once, a finished game and a correspondence
  game. It only adds lines. Seven changes to those rows (two notes that do
  not wrap, a pale "Draw offer sent", four buttons 60 px high) passed
  every current test; patched, each fails, and the app as it is passes,
  with or without the other two patches to the same files.

Three fixes found here belong outside this app's frontend (rounds 307
and 313).
AppLoad's: when a backend dies, rm-appload df974a6 unloads the app's QML
from its socket thread while the GUI thread may run the same `terminate`,
which took AppLoad down in 5 of 30 backend kills in the emulator, and on a
tablet would take xochitl with it.
`docs/upstream/rm-appload-terminate-on-gui-thread.patch` (0 of 40 with it)
is ready to offer to asivery/rm-appload; AppLoad is installed apart from
this app, so only an AppLoad release fixes it on a tablet. An open pull
request there, https://github.com/asivery/rm-appload/pull/84, makes the
same change with a queued call (round 349, read and built, not run), so
backing it would serve as well as offering the patch.

The backend's: `lost-challenges.json` is written only once a real-time
challenge's connection has dropped while the backend runs (or a withdrawal
meets a refused token). A backend killed while one is held (power lost, an
OOM kill) leaves no record, and Lichess keeps such a challenge Offline,
unlisted and acceptable for three hours, so a friend can still start a
game the next sign-in neither lists nor withdraws; it then shows on Home
only as a game in progress. Writing the row when the challenge is sent,
and removing it once it is answered, withdrawn or started, would let the
next sign-in withdraw it as a lost one is now.

The backend's, too: a chat line the opponent says while the frontend is
closed with a tap on X is never shown (round 313). The backend still holds
the game's stream and gets the line, but sends it to no frontend; the
board opened again mid-game then takes its first chat read as already
shown (bd3bf15), so the line never reaches the status strip. The backend
outlives the frontend here, so it could keep, per game, the last line a
frontend was there to receive, and count a reopened board's lines after
that one as new.

The backend's, too: when Lichess refuses the withdrawal of a real-time
challenge whose wait the player cancelled, the backend keeps it on Home
and tries again, but its row looks like any challenge the account sent
(round 333). A field on such a row (withdrawing, say) would let New game
say the challenge is still being withdrawn and may yet be accepted, and
let Home show Withdrawing… in place of Withdraw.

The backend's, too: History's refusal when every game download the account
may run is in use still says Lichess runs two at a time, where lila now
runs three, eight for a verified account (round 354).
`docs/proposed-backend-changes/download-limit-wording.patch` words it with
no count.

Do not add a continuously updating engine or dense desktop analysis panel by
default; both are poor fits for e-ink.

## Supporting research

- `docs/remarkable-appload-platform-notes.md` — AppLoad, XOVI, e-ink refresh,
  build, and deployment constraints.

Never commit `.lichess-token` or print its contents in logs.
