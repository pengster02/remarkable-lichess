# UI gap research (wave 3)

December 2026. Builds on the survey in [`ui-audit.md`](ui-audit.md) section 5
without repeating it. Compares the app as captured by the harness
(`ui-screenshots/`) with the source of popular open-source projects, read at
these commits:

| Repository | Commit |
| --- | --- |
| lichess-org/mobile (Flutter, official app) | `9fb3912` |
| lichess-org/lila (web) | `ccfcb37` |
| lichess-org/chessground (board) | `b4f6050` |
| lichess-org/api (OpenAPI spec) | `294bdb4` |
| koreader/koreader (e-ink reader) | `6f377a4` |
| Eeems-Org/oxide (reMarkable Qt/QML) | `ad74808` |

rmkit, chessmarkable and GCompris chess were also checked and produced no gap.
Every proposal keeps the e-ink rules: no animation, targets ≥ 96 px, text ≥
30 px, and refresh only what changed.

## Ranked gaps

| # | Gap | Main reference | Size | Status |
| --- | --- | --- | --- | --- |
| 1 | Correspondence games keep you on the board: no Back, no "Next game" | mobile [`game_screen.dart` L64-70, L164-165](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/game/game_screen.dart#L64-L70), [`game_body.dart` L706-711, L839-856](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/game/game_body.dart#L839-L856) | S–M | Done |
| 2 | Correspondence games (days per move) can be resumed but not created | API [`api-board-seek.yaml` L21-24, L70-86](https://github.com/lichess-org/api/blob/294bdb446c5a395edd0468cf55d94ed09b68423b/doc/specs/tags/board/api-board-seek.yaml#L70-L86), mobile [`create_challenge_bottom_sheet.dart` L200-235](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/play/create_challenge_bottom_sheet.dart#L200-L235) | M | Done |
| 3 | Review can't jump to your next inaccuracy, mistake or blunder | lila [`roundTraining.ts` L75-90](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/ui/analyse/src/view/roundTraining.ts#L75-L90), [`nodeFinder.ts` L9-17](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/ui/analyse/src/nodeFinder.ts#L9-L17) | S | Done |
| 4 | No Rematch or "New opponent" on the result card | mobile [`game_result_dialog.dart` L151-216](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/game/game_result_dialog.dart#L151-L157), lila [`ChallengeMaker.scala` L47-80](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/modules/challenge/src/main/ChallengeMaker.scala#L47-L80) | M | Done |
| 5 | Review board shows neither the judgment glyph nor the best move | lila [`autoShape.ts` L146-193](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/ui/analyse/src/autoShape.ts#L146-L153), chessground [`glyph.ts` L11-55](https://github.com/lichess-org/chessground/blob/b4f605018e1043640c917e82a74b214cb58e4a05/src/glyph.ts#L11-L55) | M | Done |
| 6 | No engine-free Explore inside an ongoing correspondence game | mobile [`game_body.dart` L788-799](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/game/game_body.dart#L788-L799), [`analysis_controller.dart` L250-255](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/model/analysis/analysis_controller.dart#L250-L255) | M | Done |
| 7 | Move confirmation doesn't show the move on the board; not settable per speed | mobile [`game_controller.dart` L1190-1196](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/model/game/game_controller.dart#L1190-L1196), lila [`Pref.scala` L484](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/modules/pref/src/main/Pref.scala#L484) | M | Done |
| 8 | No swipe to turn pages; manual refresh only in live Actions | KOReader [`menu.lua` L1505-1526](https://github.com/koreader/koreader/blob/6f377a4e8ae0fa39911042a937a4d06537c1bf0b/frontend/ui/widget/menu.lua#L1505-L1526), Oxide [`main.qml` L124-160](https://github.com/Eeems-Org/oxide/blob/ad748082a6c2e6715d2c23eaf56687dd80e1db0b/applications/system-service/main.qml#L124-L160) | S–M | Done |
| 9 | Chat is dropped: no presets, opponent messages never shown | lila [`preset.ts` L30-80](https://github.com/lichess-org/lila/blob/ccfcb37341bec890b48b00250f5959b247641084/ui/lib/src/chat/preset.ts#L30-L33), Board API chat | M | Done |
| 10 | No rating range for Quick pairing | mobile [`create_game_widget.dart` L176-218](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/view/play/create_game_widget.dart#L176-L218), [`game_seek.dart` L91-102](https://github.com/lichess-org/mobile/blob/9fb391283c8ecea3588d1c9d83efebef20a84d5e/lib/src/model/lobby/game_seek.dart#L91-L102) | S | Done |

Correspondence is the format best suited to e-ink (no clock pressure, refresh
latency doesn't matter); gaps 1, 2, 6 and 7 together make it work properly.
"Done" means merged on `claude/trusting-rubin-lroihp` with tests (gaps 1, 2, 3, 5 and 8 in wave 4; 4, 6, 7, 9 and 10 in wave 5).

## Details

### 1. Back and "Next game" in correspondence

Mobile blocks Back only in real-time games that are still playable, and in a
correspondence game its bottom bar offers "Go to the next game" (the next
ongoing game where it is your move, wrapping round). Here
(`live-29-black-correspondence`), `BoardScreen.canNavigateHome` is true only
after game over, so after moving in a three-day game the only way off the
board is to close the app. Proposal: allow Back when no real-time clock runs
(not while a move is pending or a prompt is open), share the ongoing-games
list on the `main.qml` root, and add a "Next game (N)" strip button.

### 2. Creating correspondence games

The Board API takes `days` ∈ {1, 2, 3, 5, 7, 10, 14} for seeks (a plain POST
that returns the seek ID; the seek stays open until someone joins) and for
user and AI challenges. The app always sends a clock
(`backend/src/lichess/client.rs`). Proposal: a "Days" tile in
`TimeControlGrid`, a days stepper, `days` sent instead of a clock, and for a
seek a lasting Home notice instead of "Waiting for an opponent…". The API
documents no cancel for a correspondence seek; say so.

### 3. Jump to your next judged move

lila's analysis summary makes each count clickable and jumps to the next
mainline move by that colour carrying the glyph, wrapping round. Here the
counts in Review options (`review-09-menu`) are plain text, and reaching a
move means stepping ply by ply (one board refresh each). Proposal: up to three
96 px rows ("Next inaccuracy ?! (1)", …) for your own moves, and a "Next ›"
in the judgment line while a judged move is shown.

### 4. Rematch and New opponent

Mobile's result dialog has Rematch and, for lobby/pool games, New opponent
(re-seek with the same settings). Personal tokens have no rematch endpoint,
so a rematch is an ordinary challenge built from the game (same clock or
days, rated flag, variant or FEN, opposite colour). The result card here
(`live-19-game-over`) has New game, which opens the form.

### 5. Best-move arrow and judgment badge in Review

lila and mobile draw the best move as an arrow on a judged move and put a
`?!`/`?`/`??` badge on its destination square. Here the judgment is text only
(`review-02-mid-judgment`), and the backend drops the analysis `best` move.
Proposal: keep `best` (validated UCI), share the live board's two-ink arrow
Canvas as `BoardArrows.qml`, draw one solid arrow plus a paper-disc badge,
and draw the first cloud PV move when cloud eval is loaded. Never use
chessground's 0.4-opacity "pale" brushes: they dither on Gallery 3.

### 6. Engine-free Explore in correspondence

Mobile opens an analysis board on the live correspondence game with the
engine off. Proposal: "Explore position" in Actions for correspondence and
untimed games; local moves only, nothing reaches `MoveRequestGate`, cloud
eval off.

### 7. Confirmation shows the move; per-speed setting

Mobile draws the position after the parked move while waiting for Confirm,
and lichess defaults to confirming only correspondence moves. Here
`live-13-move-confirmation` shows "Confirm Rxe4" with the rook still on e1,
and one global switch is off by default.

### 8. Swipe paging and refresh everywhere

KOReader's menus turn pages on a west/east swipe and do a full refresh on a
short diagonal swipe; Oxide judges swipes only on release and leaves a 100 px
edge band to the system. Proposal: release-judged horizontal swipes in
`EinkPagedFlickable` (≥ 160 px, starting ≥ 100 px from screen edges, never on
the board or text fields), «/» for long lists, and a visible "Refresh screen"
in Review options.

### 9. Chat presets

lila offers one-tap presets (Hello, Good luck, Good game, Well played, …) and
the Board API streams `chatLine`. The backend drops chat
(`GameStreamMessage::Chat => None`). Proposal: show the opponent's last line
on the status line until the next move; end-of-game presets on the result
card. No keyboard, no history screen.

### 10. Rating range

The seek API takes `ratingRange`; mobile turns a ±delta into a range around
your rating and disables it for provisional ratings. Proposal: "Opponents: Any
· ±200 · ±400" under the New game rating line.

## Looked at and rejected for e-ink

- **Advantage chart with tap/drag to jump** (mobile `acpl_chart.dart`): at 80
  plies across 880 px each ply is ~11 px, far below 96 px, and drag-jumping
  redraws the board per ply crossed. Gap 3 reaches the same moments.
- **Hold-to-repeat on previous/next** (mobile `RepeatButton`, 200 → 40 ms):
  a Content board refresh is far slower, so repeats pile up and overshoot.
- **KOReader's automatic flash every six partial refreshes**
  (`uimanager.lua`): it would fire at an arbitrary moment, possibly with your
  clock running; gap 8 makes the manual clean-up reachable instead.

## Checked and already covered

chessground's in-square coordinates and dot/ring/premove/check/last-move
marks; mobile's 1 s result-button arming (`TapGuard`); mobile's emergency
clock (double border plus colour); KOReader's title bar, inverted press
feedback and overlay flash; mobile's quick-game grid (remembered setup).

## API limits

Personal Board API tokens have no rematch-offer endpoint; a correspondence
seek has no documented cancel; posting chat needs `board:play`, which the
app's token already requests.
