# UI audit and wave-2 backlog

Baseline: `master` at 1abcb0d plus the screenshot harness (8d08ae2), audited
on Qt 6.4.2 offscreen at the Paper Pro Move canvas (954×1696, 1 QML px = 1
device px, ~229 PPI). Finding IDs (`F0xx`) refer to `ui-screenshots/audit.txt`
from that run. They are renumbered on every run.

## 1. Running the audit

```bash
./scripts/ui-audit.sh                  # all screens, light and dark (~25 s)
./scripts/ui-audit.sh live review      # only some screens
# screens: startup signin home newgame live history review settings

cp ui-screenshots/audit.json /tmp/audit-before.json      # keep a baseline
BASELINE=/tmp/audit-before.json ./scripts/ui-audit.sh   # print new / resolved
```

Outputs (all under the gitignored `ui-screenshots/`):

| File | Content |
| --- | --- |
| `audit.txt` | Readable report, also printed. It contains a summary matrix, findings grouped by screen, color-pair, font-size and target-height inventories, per-state metrics and skipped states |
| `audit.json` | Every finding with its occurrences (state + rect) and every state's metrics |
| `audit/<state>.png` | Raw capture of each audited state/page |
| `audit/annotated/<state>.png`, `sheet-*.png` | Captures with numbered boxes per finding (needs Pillow) |
| `audit/run.log` | Raw qmltestrunner output, for debugging the harness |

How it works: `frontend/screenshots/tst_audit.qml` boots the real `main.qml`
with the stub endpoint (like `tst_capture.qml`) and drives each state through
public screen functions, backend messages, and real taps on controls found by
their visible label, with property fallbacks. A state that can no longer be
reached is listed under "Skipped states" with the reason. It never fails the
run. The checks live in `frontend/screenshots/UiAudit.js` and are duck-typed
on properties (not objectNames), so they survive redesigns. For every visible
pager (`pageUp`/`pageDown`/`pageCount`) the audit visits each page (first and
last only when there are more than 4). A planted-defect self-test runs first,
and the report header says `Self-test: ok (13/13 …)` when every check fires.

| Check | Rule |
| --- | --- |
| `off-canvas` | A drawn item's visible part leaves the 954×1696 canvas |
| `text-collision` | Two visible texts paint over each other |
| `covered-target` / `overlap` | A touch target sits fully under, or partly overlaps, another target (nesting on a larger catcher is ignored) |
| `eink-rule` | Kinetic `Flickable`/`ListView`, Qt `Popup`-family overlays, or declared `Animation`/`Behavior`/`Transition` (handoff rules) |
| `small-target` | MouseArea / button / TapHandler / text input below `Theme.touchTarget` (96) in either dimension |
| `clipped-target` | A target cut by a page or viewport edge. The sliver stays tappable |
| `page-overlap` | Consecutive pages repeat more than one row (96 px) or skip content |
| `contrast` | WCAG AA, with fg/bg sampled from the rendered pixels: 4.5:1, or 3:1 for text ≥ 44 px or bold ≥ 34 px. Disabled controls are exempt but still listed in the pair inventory with their AAA status |
| `small-font` | Rendered size (`fontInfo`, so fitted text counts) below `Theme.fontSmall` (30) |
| `clipped-text`, `overflow`, `truncated` | Text cut by a clip, wider than its box, spilling out of its card/button, or elided |

Items under an opaque overlay, or behind a modal touch catcher, are skipped in
that state. They are audited in their own state.

Limits:

- Offscreen rendering uses the host's default sans font (Inter here).
- The real panel's contrast and waveform behaviour aren't modelled. The dark%
  and color% columns are only a proxy for refresh cost.
- Pickers living in a Qt `Popup` layer would not be walked. The `eink-rule`
  check flags them instead.

To cover a new state, add a `runState(...)` call to the matching `test_NN_*`
function.

## 2. Baseline results

The self-test passed (13/13). The run audited 45 states and pages, skipped
none, and found 30 unique findings: 13 clipped targets, 6 small fonts, 5
contrast, 3 page overlaps, 2 clipped texts and 1 truncation. It found no
off-canvas items, text collisions, overlaps, e-ink rule breaks or small targets.
Every target is already ≥ 96 px. The problems are structural (paging, layout
density) and tonal (dark accent, muted greens), not sizing.

Prioritized:

1. **Paging repeats and cuts content.**
   - Settings page 3 repeats 60% of page 2 (F028), Sign-in page 2 repeats 83%
     of page 1 (F002), and the live Moves overlay repeats 67% (F012).
   - Page edges slice controls: "Start over" (F001/F004), "Log out" (F026), a
     16 px toggle sliver (F027), and 6–72 px move-row slivers (F008–F011,
     F019–F024).
   - Root cause: `EinkPagedFlickable` bottom-aligns the last page and pages by
     pixel stride.
   - Fix: pages made of whole rows/sections (see pattern P1), with the last page
     top-aligned and allowed to be short.
2. **Dark-mode accent fails AA.**
   - `#fffaf0` on `#648ba0` is 3.51:1, used by 20 texts: "On" toggles (F029),
     "Draw offer" (F013), current-move clock (F025), and every primary button.
   - Fix: `accentBackground` dark → `#456d87` (5.33:1) or `#3f6a82` (5.61:1).
3. **Win green fails AA on cards.**
   - `#2e7d32` on `#ebe6d8` is 4.11:1 ("+7", "+6"; F014/F015).
   - Fix: `winText` light → `#256b2a` (5.24:1).
4. **26 px eyebrows are below the 30 px floor.** `Theme.fontEyebrow` is used by
   every page header and "CHANGE" (F003, F005, F006, F016, F017, F030). Drop the
   eyebrows (they repeat the title) or set them to 30 px.
5. **Elided opponent name pushes the rating away (F018).** History card. Keep
   the rating attached to the name or move it to the meta line.
6. **Muted text has little e-ink margin.**
   - `#5c564a` on cards is 5.84:1. It passes AA but misses AAA on 135+ texts
     (pair inventory).
   - The Gallery 3 panel's real contrast is far below sRGB numbers, so use
     `textMuted` light → `#4a453b` (7.64:1 on cards, 8.43:1 on page).

## 2a. Status after wave 2 (December 2026)

All ten wave-2 branches (top bar, type scale and Inter, shared components and
icon font, board marks, Home, History, New game, live game, sign-in, Settings)
are merged on `claude/trusting-rubin-lroihp`. Rerunning the audit against the
baseline above (`BASELINE=… ./scripts/ui-audit.sh`):

- **All 30 baseline findings are resolved.** Paging now lands on whole rows
  and sections, the dark accent and win green pass AA, the 26 px eyebrows are
  gone with the page headers, and History keeps the rating with the name.
- **25 new findings, most by design:**
  - 16 × 22 px rank/file labels on the Settings board preview. They are the
    board's own coordinates at preview scale, not UI text.
  - 5 × result-card buttons "covered" by `TapGuard`. The guard only takes taps
    for the first second after the result appears, so a pen aimed at the
    board cannot land on Review or Home; the capture runs inside that window.
  - 1 × "Previous" elided to "Previo…" in dialog-width pagers. Fixed: the
    chevrons stand alone when the label does not fit.
  - 3 × Review score sheet: the last page repeats part of the one before, and
    two 5 px move-row slivers show at a page edge. Fixed: the sheet pages by
    whole lines, the last page starts on a line and may be short, and a
    section heading stays with its first line.
- **Wave 3 closed the remaining items:** the live screen names its time
  control once (top bar), uses the space under Actions and Moves for the
  latest score-sheet moves, and "Refresh screen" now covers the whole window
  including the top bar. New game shows your rating for the chosen speed, and
  the top bar stays hidden during the startup sign-in check.
- **Waves 4 and 5** closed all ten gaps in [`ui-gap-research.md`](ui-gap-research.md)
  (correspondence play, Review marks and jumps, swipe paging, Rematch, chat
  presets, the confirmation preview, correspondence Explore, rating range).
  The audit grew to 50 states to cover them and still reports 30 resolved,
  0 new.
- **Backtest after the waves** (scenario reviews of every new feature, then
  fixes with regression tests): Home invitation cards lay out without a
  binding loop; Review's Explore chevrons walk back into a line, and
  Lichess's long mate comments keep the judgment to one line; Next game's
  list keeps finishes and turns newer than a late or cached games read; an
  Explore failure leaves the status line with Explore; a Rematch tapped
  during the game-creation cooldown waits in New game's form; the pager no
  longer opens a page in the spacing above a block, nor hides rows of an
  oversized card in a paged dialog; a correspondence seek finishes posting
  when New game closes, and Home says whether it was posted; a rating range
  reaching 2900 reads `Opponents N+`;
  the takeback against Stockfish reads `Take back move`; and a chat preset
  stays sent across visits to other games. The audit still reports 50
  states, 0 findings.
- **Later review rounds** (independent reviews of seek posting, Explore, the
  live board, Settings and sign-in, Home and History, Game Review, New game
  and chat, events that cross screens, and the backend, each fix with a
  regression test): Home's "Seek not posted" note names Lichess's cause
  without a countdown that froze; another account signing in forgets the
  old account's seeks and chat; a clock set back no longer holds New game;
  Next game's list trusts a replaced read's cache over older turns; Explore
  shows where Next leads, muted, and tapping the outlined game move leaves
  the line; a spent sign-in wait clears on the code page instead of
  staying red; Home names each posted seek length once ("1 and 3 days per
  move"); a History filter change during a wait drops the old read; the
  top bar's "Unsaved variations" no longer leaves a running real-time game
  where Back is hidden; a refused end-of-game preset says "Not sent" in the
  result band; a computer game or link that fails returns to its own tab;
  a jump to the judged move already shown turns the score sheet back to
  it; a reply Lichess could only send fresh clears a stale "Offline" on
  any screen, and settles "Connecting…" when Home's first read was put off
  by a wait; a dropped game stream reads "Connecting…" in the bar too, with
  the hollow ring, until that board's own stream answers or the board is
  left, even when it drops before the bar was settled; a rated finish reads
  the ratings again, so New game opened from the result card shows the new
  rating, also when Home closes before its read or a ratings wait was
  running (the read is made when it ends); a game started while on a board joins
  Next game; the draft chooser closes
  when a real-time game starts under it; an opponent's offer is named
  ahead of any notice beside its one-tap Accept ("Draw offered · Premove
  canceled…"); a game that ends under Game actions or Moves closes them, so
  the result card's Show board shows the board, and a premove that fires
  (sent at once, as on Lichess) closes Game actions and Moves, while a Review asked from Game
  actions survives the final position arriving; Home shows no "Refreshing
  challenges" card for an ordinary invitation read, so its rows no longer
  jump on every visit, and a retry keeps its card until the list answers;
  the fresh reply that opens Review from a dropped board settles the bar
  once the board is gone; the sign-out note about a token Lichess
  could not revoke outlasts a new code or token attempt and sits under the
  token form, clear of the keyboard; Settings offers no Back, and no draft
  Reopen, while signing out; and an invitation Lichess refused after the player left Home is
  named when Home opens again. On long content, New game's last page
  starts on a group like the others, not bottom-aligned on slivers of the
  tappable controls above; the score sheet gives each pair four and a half
  touch targets, so an eight-character move keeps its judgment mark
  ("Nbxd7+??", "exd8=Q+?!") on every canvas; the variations dialog's
  "Elsewhere in the game" heading pages with the first line it heads; and
  the opening explorer abbreviates counts from ten million ("419M",
  "1.8B", never rounded up), keeping the Games column at its font, and
  names its bar "Results" where "White · Draw · Black" would elide; the
  pager itself keeps a heading with the row it heads, so no page shows it
  alone or twice. A game that ends while Game actions opens its Review
  closes Game actions under the result card, so Show board shows the board,
  while that Review carries on; a challenge failure card stays through a
  "Refresh all of Home" read (the backend marks a replayed list `cached`),
  so the rows hold still. In correspondence, the player's own move reads
  the games list again (at most once a minute), since the account stream
  never reports an opponent's move in another game, so Next game offers a
  game that became theirs meanwhile; a reconnect with games listed reads
  the ratings again, for a rated finish missed while the tablet slept; and
  Back to Home shows the game just played as the opponent's, in the cached
  list and in the one saved for a games wait. Copy and refresh: Game
  actions and Variations sit at the top, so arming Resign or Delete grows
  the card downward instead of moving every row by half a row; a long
  notice wraps onto a second line of the player band, stepping down to
  fontSmall only when two lines at the label size will not hold it;
  Berserk and a time gift follow the live line ("Move in ~24s · Berserk
  activated") rather than replacing it; a wait names the action it holds
  back ("Review available soon", "Saving available shortly") and says
  Retry only after that action failed; a draw reason that already names
  the outcome stands alone ("Draw by agreement"); rating changes read
  "−5" and "±0"; Game actions reads "Claim victory" once the claim is
  open; and a seek's failure note never says "Try again" before "Post it
  again". Home's "Seek posted" note drops a seek once someone joins it: a
  lobby correspondence game this session has neither seen start nor
  listed retires the seek, posted or still being sent, whose days are the
  fewest that hold the new game's clock (Lichess's gameStart names no
  days), so a reconnect's replay of older games leaves the note alone.
  Without a clock (the poster got Black, and Home rows carry one only on
  the account's turn) a join retires a seek only when every seek offers
  the same days. A real-time seek cancelled, left or ended that Lichess
  paired first opens its game, as Lichess's site does: a matching lobby
  start within 20 s of the close, taken once, unless a board is showing
  or New game is busy with a request of its own (a seek, the computer, a
  challenge or a link to share); a match announced before Lichess
  acknowledged the seek opens on Cancel or Back. New game's "still being
  posted" message goes when that post's hold ends, not at the next tap.
  The opponent's Rematch, which Lichess sends to the account as an
  invitation to the next game naming the finished one (`rematch_of`),
  turns the board's Rematch into "Accept rematch" and accepts it rather
  than challenging back, which would leave each side waiting on the
  other; Home lists it as "Rematch · …". An accepted rematch opens its
  game afresh, so the old card and its replays go at once, and a board
  stream that refuses the game in the moment before Lichess creates it
  asks again when the game's start arrives, or once more when that
  refusal reaches the app after the start; that one retry is spent once
  used, once the stream answers, or once another game is opened, so a
  later refusal shows. A refused accept, or one held back while Lichess
  limits challenge replies or its challenge details, says so on the card
  or the status line of the board that asked, not later on Home. A wait
  names its cause without the countdown, which would stand still, and
  goes when the wait ends; a refusal in the status line goes at the next
  accept, when Game actions opens again or when a newer offer comes, and
  a refusal never shows beside a newer offer. An accept not sent because
  another invitation's answer is on its way says so until that answer
  comes. The
  offer being accepted holds the board until Lichess answers, even when
  the game's start drops it from the invitation list first, so the board
  shows "Accepting…" and never turns back into a challenge; a newer offer
  waits behind it, and after a refusal the list as Lichess sent it last
  stands. While Next game
  loads another game into the board, the card left behind offers no
  replays. A replay's request survives a double tap: New game's Cancel,
  which opens where the tap landed, takes taps a moment later.
  In the backend, a saved token is revoked through the router's
  host, the board after a draw offer or Berserk goes through the board
  path, a refused chat preset reads in words, not as a request error, and
  an error status or unreadable reply from Lichess names its reason on
  Home, the invitations and sign-in instead of sending the player to check
  the connection, with the top bar left online. Across time: a wait
  ends on real time after the tablet's clock is set back, and the board and
  Home clocks keep running (they read `SteadyClock.js`, a clock that never
  runs back and catches up on each tick's proven interval); the same wait
  reported twice runs from its second report. Each wait reported runs on a
  timer of its own (`RequestCooldown`), and the wait lasts until the last
  one ends; one is dropped only when a later report provably ends no
  earlier, so no set-back before or after a report cuts the wait short or
  stretches it. A deadline already past when it is set still ends, and a
  wait's `running` changes only when it starts or ends, so a later deadline
  no longer clears move prompts, premoves or errors. Waits count time awake,
  as the backend's do, so one running when the tablet sleeps finishes what
  was left after it wakes; a clock set forward reads like sleep and may end
  a wait early, never late. A Home wait saved for later keeps time on
  counts of its own (`HomeReadState`'s holds), so it ends on time whatever
  the clock did meanwhile: Home reopens without it once it has run, and
  Home's restored wait ends with it, not before, even after the tablet
  slept. A board's reread put off by such a wait stays due until a games
  read answers, through a refused read or a visit to Home, and is made once
  a board shows with no wait running. Startup drops a reason that only asked
  for a wait once the wait is over. A board reads the game list again when the account
  stream reconnects, or the next board does when it reconnected elsewhere,
  so Next game drops a game that finished while the tablet slept; and the backend ages cached Home games and board clocks by
  time slept too (`boot_clock`, from the kernel's uptime, whose first
  reading is taken again if the tablet sleeps in the middle of it). A
  reloaded app is told of a sign-in wait still running, so its sign-in page
  waits it out, and of a correspondence seek still being posted, so Home
  names it once Lichess answers. In Review, lines drawn while a game's saved
  variations are full, or past the size a save can carry, still follow the
  screen as a draft, so leaving keeps them for Reopen; when saved variations
  cannot be loaded, the status says new lines last until the app closes or
  the player signs out, and an unsaved line can be deleted from the draft,
  the last one clearing Reopen (a saved line stays, since the next load
  would bring it back). A line deleted or saved in a later replay of the
  game no longer returns from an earlier replay's draft, and a load that
  shows the restored lines saved writes nothing and clears their draft, so
  Reopen and any old save error go away. In New game, a friend who opens
  the link while a quick pairing or a challenge is pending gets their game:
  it opens and the pending request is called off. The audit still reports
  50 states, 0 findings.
- **Latest audit run** (after wave 3, same baseline): 30 resolved, 0 new.
  The Settings board preview now spans the content width, so its rank and
  file labels reach the 30 px floor like the live board's; the capture waits
  for the result card's one-second `TapGuard` to lift before checking its
  buttons.
- **At e81d884** (21 December, after the text-bounds rounds and the README
  refresh): 51 states, 0 findings, and all 13 self-test checks fire. The
  extra state against the 50 above is the Auto-queen chooser in dark mode.
- **Landscape canvas** (1696×954, for xochitl turned by a Type Folio; set
  `width`, `height`, `canvasW` and `canvasH` in a scratch copy of
  `tst_audit.qml`).
  - Before the side layout:
    - the live board had 34 px squares and Review 15 px;
    - Review reported 12 text collisions, 9 contrast findings and 16 clipped
      texts;
    - Moves opened between pages, cutting the shown move and skipping two
      rows.
  - Now:
    - the live board has 99 px squares and Review 90 px;
    - every screen reports 0 findings. Startup, Sign-in, Home, New game,
      History and Settings already did.
    - Both boards' rank and file labels keep the 30 px floor on the smaller
      squares. `BoardSquare.coordinateMinimumSize` is Theme.fontSmall there;
      before, the labels shrank to 25–28 px.
  - The portrait run's captures are pixel-identical before and after.
  - The same run in landscape at the Paper Pro's 2160×1620 and the
    reMarkable 2's 1872×1404 found 5 truncations, all on the live board.
    There the board grows until the panel reaches its minimum, and at
    640 px that cut a titled name, the result's chat presets and the
    rematch buttons. The minimum is now 784 px. That leaves the Move's
    full-height board and 796 px panel as they were, and gives 0 findings
    at both sizes.
  - Sign-in reported 0 findings in landscape while its pages split badly:
    the scan page's code was on page 2 of 2 on the Move, and the token
    page's page 1 of 3 held only the title. The audit checks each page, not
    whether the page's point is on the first one. Both pages now show at
    once at all three sizes, the code beside its steps
    (`test_landscapeScanCodeSitsBesideItsSteps`,
    `test_landscapeTokenEntryShowsAtOnce`).
  - New game also reported 0 findings while it took 3 pages on the Move,
    4 with a custom clock or days, page 1 holding only the mode picker. It
    is now one page in every mode at all three sizes: the mode picker runs
    four across, with the time tiles in a left column and the rest of the
    form in a right one (`test_landscapeFitsEachModeOnOnePage`).

## 3. Screen-by-screen critique

Written against the baseline above, before wave 2; section 2a says what
wave 2 changed. References like P3 are patterns from section 5.

### Startup

- Fine as a splash. The status line breaks "sign-/in" at the hyphen. Use "Checking
  your Lichess sign-in…", which fits on one line.
- Dark startup is 98% near-black ink, the most expensive full refresh in the
  app. Consider always showing the splash on paper, since it precedes settings.

### Sign-in

- The QR page needs two pages and page 2 repeats 83% (F002). "Start over" is cut
  at the fold (F001/F004). Fit it on one page:
  - QR (460 px).
  - One instruction line ("Scan with your phone, approve on lichess.org").
  - The URL.
  - Two buttons.
  Move the Wi-Fi/encryption paragraph behind a "Why same Wi-Fi?" row or into the
  token page.
- The URL text uses wrap-anywhere for the whole sentence, so "network" breaks as
  "ne / twork". Put the URL in its own `Text` (wrap anywhere) under a normal
  word-wrapped label.
- The header ("WELCOME / Lichess / Chess, made for paper", ~230 px) is the only
  place branding belongs. Keep it here and drop it from Home.

### Home

- Each game is a label and a separate 128 px "Resume" button, so 3 games take
  ~650 px.
  - Make each game one tappable row (≥ 120 px): opponent and rating, "Your
    move" or "Waiting", correspondence time left, and a chevron.
  - Sort "your move" first and bold it. Mobile's `games_carousel.dart` marks
    your-turn games and dims the rest.
  - A small static board thumbnail is affordable on e-ink and aids recognition.
- "Refresh games" and "Refresh all" are ambiguous side by side. Keep one
  "Refresh" control (top bar or section header) that refreshes everything.
- The page header (logo, "YOUR BOARD", 64 px "Lichess", username, rule) uses
  ~320 px.
  - Replace it with a compact greeting: username, plus the connection dot.
  - Put ratings in a 3-column grid of speed/rating cells: caption label above a
    44 px number.
- The top-row "New game / Game history / Settings" buttons work, but "New game"
  is the main task.
  - Make it a full-width primary button above the games list.
  - Demote History and Settings to the top bar or a bottom row.
- The empty state shows only "No games in progress". Use a placeholder: a short
  explanation and a "New game" action (Kirigami `PlaceholderMessage`, P10).

### New game (Seek)

- Time control is two numeric text fields, so every game start opens the
  keyboard, the slowest interaction on e-ink.
  - Use a preset grid of the Board-API-eligible Lichess pools: 10+0, 10+5,
    15+10, 30+0, 30+20, plus "Custom…", which opens the fields (P3).
  - The seek floor is Rapid; see `seekClockLimits`.
- "10 minutes + 0 seconds per move" restates the fields. With presets, the
  selected tile is the summary.
- The form spans 2 pages and page 1 ends in a cut "Challenge a player" card
  (F007). Split the screen into three equal entry points instead, as the mobile
  Play menu does: "Find opponent" (presets, rated, color), "Challenge a friend"
  (username or shareable link), "Play the computer".
- "Computer level (1-8)" is a text field. Use an 8-segment control (≈100 px per
  segment) or a 4×2 grid.
- "Create a shareable challenge" floats outside any card, unlike its siblings.
  Put it inside "Challenge a friend".
- Copy:
  - "Games with other players" → drop it; Casual/Rated is self-explanatory.
  - "Start casual computer game" → "Play computer".

### Live game

- **Board size.** Coordinates outside the board cost a ~76 px gutter, and ~270
  px below the action strip is unused.
  - Draw coordinates inside the edge squares (chessground, P7) at ≥ 30 px.
  - The board grows from 787 to ~906 px (98 → 113 px squares).
- **Turn status.**
  - "Your move" is printed in the opponent's (top) bar, which reads as the
    opponent's status.
  - Put status in a neutral one-line strip between the board and your bar, or
    next to the side to move. The inverted active clock already signals turn.
- **Captured pieces.** Both bars list captured pieces ("♙♙" vs "♟♟") even when
  material is equal. Show the material difference only ("+2", plus the extra
  pieces), as lichobile's `renderMaterial` and Lichess web do (P8).
- **Game description.** "Rated Rapid 10+5" floats between the bar and the board.
  Move it into the top bar title.
- **Inline moves.** Add a 1–2 line strip showing the last 3–4 moves below the
  board, with the last move bold (lichobile inline replay, P8). Tapping it opens
  Moves. Most of the time it removes the need for the Moves overlay.
- **Moves overlay.**
  - It has no title, covers the board, shows 12 rows per page, and repeats 67%
    between pages (F012) with sliver rows (F008–F011).
  - Use whole-row pages (P1) with the lila 3-column grid (P9), and open on the
    current move's page.
  - Consider a half-height sheet that leaves the top of the board visible.
- **Actions overlay.**
  - Order is good: offer responses first. "Close" duplicates the tap-outside
    dismiss; keep it, but make it a less prominent footer.
  - Separate "Resign" from benign items with a divider and the critical style.
  - "Annotate board" is a mode, not an action. Label it "Draw arrows/circles"
    or move it into the strip.
- **Game over.**
  - The result dialog hides the final (checkmate) position.
  - "Back to Home" appears twice (dialog primary and page bottom), plus a
    highlighted "Game over" strip button.
  - Show the result in the status strip, keep the board visible, and put
    `Review`, `New game` and `Home` in the strip.
  - Arm the buttons ~1 s after the result arrives, so a late board tap cannot
    hit them (mobile `GameResultDialog`, P6).
- **Promotion.** The picker covers the board and the target square. Show the
  four pieces in the promotion file over the board squares (chessground/web),
  or in the action strip.
- **Low-time clock.** It turns red (`#a03030`, 5.69:1). On Gallery 3, red is
  dithered and dull. Add a non-color cue such as bold weight, a heavier border,
  or tenths under 10 s like mobile's emergency style.

### Review

- The board is 672 px (84 px squares, below the 96 px target in Explore, where
  you move pieces) while the live board is 787 px. Use the same `GameLayout`-
  style geometry as live: one board size app-wide.
- The move list shows only 2 rows per page (1/14 pages) because per-move clocks
  double the row height (128 px).
  - Drop the clocks from rows: show the current move's clock in the header
    status line.
  - Or use the lila column grid at 96 px rows, which gives 4–5 rows per page.
- Two "previous" controls: the strip "‹ ›" steps moves and the pager
  "Previous/Next" turns list pages.
  - The strip glyphs are 30 px in 96 px buttons and hard to read.
  - Use one nav group "|◀ ◀ ▶ ▶|" (first/prev/next/last) with ≥ 44 px glyphs,
    as mobile `BottomBarGroup(navigation)` does (P4).
  - Give the list pager small "Page" chevrons at the list edge.
- First/Last position are buried in "Board options". Move them into the nav
  group. The menu keeps Flip, Cloud evaluation, Opening explorer, Export PGN.
- The meta line wraps "Saturday, 25 / July 2026". Use "25 Jul 2026", and drop the
  weekday and the opening name when space is short.
- "Back to Game History" at the bottom costs ~120 px; see navigation chrome
  below.
- Optional, from e-readers: when not in Explore, tapping the left quarter of the
  move-list area goes back one move and the right three quarters go forward
  (KOReader `DTAP_ZONE_BACKWARD/FORWARD`, P12).

### History

- Cards are the strongest component in the app: result rail, result word,
  rating delta. Keep them.
- "+7" in green fails AA (F014/F015). Use the darker win green, and bold the
  delta.
- The elided name leaves a gap before "(1988)" (F018). Render "vs name (rating)"
  as one elided string, or move the rating into the meta line.
- Use a relative or short date ("2 days ago", "25 Jul"), as mobile's
  `game_list_tile.dart` does, so the meta line stops wrapping.
- "Review unavailable · Export PGN" is plain text, yet tapping the card exports.
  Make the action explicit with a small "Export PGN" button on that card, and a
  "Review ›" chevron on reviewable ones.
- Filter row: "CHANGE" is 26 px caps (F017). Make it "Change ›" at 34 px. The
  whole row is already the target.
- Filter dialog: the chips wrap unevenly (3/3/1). Use a fixed 3-column grid per
  group, and drop "UltraBullet": the Board API cannot play it, but archives
  could contain it, so keep it in a "More speeds" row.
- "5 games loaded" is technical. Use "Last 5 games", or omit it.

### Settings

- Page 3 repeats 60% of page 2 (F028), and page 1 ends in a 16 px toggle sliver
  (F027) and a cut "Log out" (F026).
  - Use whole-row pages (P1).
  - Or split settings into three short sub-pages reached from a list with
    current values on the right: Board & pieces, Gameplay, Account (mobile
    `SettingsListTile`, P10).
- Toggles:
  - Only the pill is tappable; tap the whole row to toggle (mobile
    `SwitchSettingTile`, Kirigami/KOReader checkmark rows).
  - The "On/Off" text inside the pill duplicates the knob. Keep one cue: a
    checkbox ✓ or the pill alone.
  - Dark "On" fails AA (F029).
- "Minimal highlights", "Live clock", and "Confirm resign / abort" need one-line
  explanations under the label (30 px muted). The behaviour isn't guessable.
- The board preview is good. Show a last-move and a selected square in it, so
  the highlight colors are previewed too.
- "Log out" should use the critical style and a confirmation, since sign-in
  costs a QR round trip.

## 4. Cross-cutting recommendations

Written against the baseline, before wave 2 (see section 2a), so several of
these are done: the top bar, Inter, the icon font and the board marks.

**Navigation chrome.**

- The always-on 96 px "● Online" bar plus a bottom "Back to …" button take ~230
  px (about 14%) of every screen.
- Replace both with one top bar: `‹ Back` (or nothing on Home), the screen title
  (live: game description), and the connection state as a dot. Text appears only
  when not online.
- Like KOReader's TitleBar and lichess mobile's app bar, back lives at the top
  left. Live games keep "no Home while playing" by hiding Back.

**Type scale.**

- 12 rendered size/weight combinations are in use: 26b, 30, 30b, 34, 34b, 38,
  38b, 44, 44b, 58, 58b, 64b. Steps of 4 px (30/34/38) are indistinguishable on
  e-ink.
- Collapse to 5 sizes (~1.25 ratio) with weight carrying emphasis:

| Token | Size | Use |
| --- | --- | --- |
| caption | 30 | Meta lines, helper text, coordinates, page counter |
| body | 36 | Rows, labels, move tokens, secondary buttons |
| title | 44 | Primary buttons, card titles, dialog titles |
| heading | 56 | Screen title (one per screen) |
| display | 72 | Clocks, result headline |

- The clock grows from 58 to 72 px for glanceability.
- Remove `fontEyebrow`.

**Spacing rhythm.**

- Today's tokens (12 / 26 / 46 / 66, margins 46) don't share a base.
- Use multiples of 12: 12 / 24 / 36 / 48, page margin 24 on board screens and 36
  elsewhere.
- Board screens win 44 px of width for the board.

**Color tokens.** Numbers are sRGB contrast; aim for AAA on text since the panel
loses contrast.

| Token | Current | Proposed | Contrast |
| --- | --- | --- | --- |
| `accentBackground`, dark | `#648ba0` | `#456d87` | 5.33:1 with `accentText` |
| `winText`, light | `#2e7d32` | `#256b2a` | 5.24:1 on cards |
| `textMuted`, light | `#5c564a` | `#4a453b` | 7.64:1 on cards |
| `textMuted`, dark | `#c8c1b4` | `#d6d0c4` | 7.99:1 on dark cards |
| Dark board squares | 2.02:1 apart | ≥ 3:1 apart | |

- Last-move fill `#4f86ad` is only 2.07:1 against the dark square and 2.99:1
  against the light one. It depends on hue the panel renders weakly.
- Prefer a 6 px inset outline (or the existing corner ticks, enlarged) that
  keeps the square's own color. Keep fills for selection and check.
- That is chessground's approach (tint, not replace) adapted to e-ink. Use
  solid outlines, not alpha tints.

**Fonts.**

- No font family is set anywhere, so the device renders with xochitl's default
  and these captures with the host's Inter.
- Metrics (truncation, wraps, paging) and glyph coverage (‹ › ½ ✓ ♟) can differ
  on the tablet.
- Bundle one OFL sans (Inter or Noto Sans) via a relative-path `FontLoader`, as
  `ChessGlyphs.ttf` once was, and set it app-wide. Device, emulator and audit
  then agree.

**Iconography.**

- `frontend/assets/ChessGlyphs.ttf` (a DejaVu subset with only U+2654–265F) is
  orphaned: it is no longer in `application.qrc`, and pieces are PNGs. Delete
  it, or replace it with a small icon font.
  (Done: the font is gone, and the icons are `fonts/AppIconGlyphs.ttf`.)
- Add an e-ink-crisp glyph set (~15 glyphs: ‹ › « » |◀ ▶|, ≡ menu, ⇅ flip, ✓,
  ✕, ↶ takeback, ½ draw, ⚑ resign, ⟳ refresh, ● status). Build it as a font
  subset from a permissive set (Lucide ISC or Material Symbols Apache-2.0),
  rendered by `Text`: it's monochrome, hinted, any size and needs no image
  scaling.
- Use icon + label for actions, as mobile's bottom bar does. Icon-only is
  acceptable just for the move-navigation group.
- Stroke ≥ 3 px at 229 PPI; avoid hairlines and anti-aliased greys.

**Components.**

- One row primitive: a `ListRow` with title, optional subtitle, trailing value
  or chevron or check, whole-row tap, ≥ 96 px. It replaces MenuRow, the
  SettingsToggle row, Home game rows, the filter row, and dialog action lists.
- One paged list (P1) built on it.
- `SectionCard` + left rail + uppercase header is used for everything,
  including single buttons ("Account"). Reserve cards for groups of ≥ 2 related
  rows. A single action is just a button. Avoid frames within frames (Kirigami
  HIG).
- `AppButton` (128 px) and `BoardToolButton` (96 px) are fine. Dialogs mix 96
  and 128 px buttons, so pick 96 for list-style dialog actions.

**Copy tone.**

- Use sentence case for labels and title case nowhere: the current mix shows
  in "Back to Home" vs "Game history".
- Start actions with verbs ("Review game", "Export PGN").
- Use the ellipsis only when more input follows ("Custom…", "Filters…").
  A progress state ends with the ellipsis character, never three dots
  ("Resigning…", "Loading game…").
- A confirm's way back says what staying means: "Keep playing" for Resign,
  Abort and draw claims, "Cancel" for an offer.
- No "you"-heavy explanations in compact UI (KDE HIG, P13).
- Specific fixes:
  - "Back to Home" → "Home"
  - "Back to Game History" → "History"
  - "View final board" → "Show board"
  - "Board options" → "Review options"
  - "Annotate board" → "Draw on board"
  - "Games with other players" → remove

**Refresh discipline.**

- Shared buttons already follow KOReader's model: `Fast` invert on press, `UI`
  at rest.
- Add the remaining two rules:
  - Opening or closing an overlay that covers more than a third of the screen
    should request one `Content` (flashing) refresh, KOReader's `flashui` on
    show/close.
  - Page turns stay one `Content` refresh, which is already the case.
- Offer a manual "Refresh screen" item in Actions/Menu for ghost cleanup
  (chessmarkable's "Full Refresh" button, P11).

## 5. Research survey

### lichess-org/mobile (Flutter, the current official app)

- [`widgets/game_layout.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/widgets/game_layout.dart)
  centres the board between a top and a bottom "table" (player widgets) in
  portrait, with an optional move list above. One layout serves live, analysis
  and puzzles, so all boards share geometry.
- [`view/game/game_body.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/view/game/game_body.dart)
  bottom bar:
  - `Menu` (opens an action sheet) and contextual buttons that appear only when
    relevant, `highlighted: true`: "Your opponent offers a draw", takeback,
    threefold claim.
  - Analysis, resign, chat, "next game where it's your turn".
  - Move navigation in a `BottomBarGroup(navigation: true)` on the right.
- [`view/game/game_player.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/view/game/game_player.dart)
  keeps decisions inline in the player table, with no dialog to dismiss:
  - Move confirmation (`ConfirmMove`).
  - The opponent-left countdown, then claim choices (`OpponentLeftCountdown`).
  - The first-move expiration (`MoveExpiration`).
- [`view/game/game_result_dialog.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/view/game/game_result_dialog.dart)
  enables rematch / new opponent / analysis only after a 1000 ms timer, which
  prevents stray taps at game end.
- [`view/play/quick_game_matrix.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/view/play/quick_game_matrix.dart)
  is a one-tap grid of time-control presets, configurable on the home screen.
- [`widgets/settings.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/widgets/settings.dart):
  - `SettingsListTile` shows the current value on the right and opens a chooser.
  - `SwitchSettingTile` is a whole-row toggle.
  - Rows are grouped by `ListSection` headers. See
    [`board_settings_screen.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/view/settings/board_settings_screen.dart).
- [`widgets/clock.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/widgets/clock.dart)
  has active/inactive/emergency styles. Emergency shows tenths below a threshold.

Not for e-ink:

- 200 ms `ensureVisible` scroll animations in
  [`move_list.dart`](https://github.com/lichess-org/mobile/blob/main/lib/src/widgets/move_list.dart).
- Liquid-glass blur and translucent bars, shimmer loaders, carousels, sliding
  bottom sheets, pull-to-refresh.

### lichess-org/chessground (board marks)

- [`assets/chessground.brown.css`](https://github.com/lichess-org/chessground/blob/master/assets/chessground.brown.css):
  - Quiet destinations get a small centre dot (`radial-gradient … 22%`).
  - Capture destinations (`oc.move-dest`) get an outer ring, so moves and
    captures are distinct.
  - Premove destinations and the queued premove (`current-premove`) use a
    separate hue.
  - `last-move` and `selected` tint the square rather than replacing it.
  - `check` is a glow on the king's square.
- [`assets/chessground.base.css`](https://github.com/lichess-org/chessground/blob/master/assets/chessground.base.css)
  draws coordinates inside the edge squares, with colors alternating to
  contrast each square.

Copy the semantics (dot vs ring, tint-not-replace, coordinates inside), not the
rendering. Alpha tints and radial gradients dither into mud on Gallery 3, and 9
px coordinates are far too small. Use solid dots/rings, outlines, and 30 px
coordinates.

### lichess-org/lila (web)

- [`modules/pool/src/main/PoolList.scala`](https://github.com/lichess-org/lila/blob/master/modules/pool/src/main/PoolList.scala)
  defines the lobby pools: 1+0, 2+1, 3+0, 3+2, 5+0, 5+3, 10+0, 10+5, 15+10, 30+0,
  30+20.
  - Board-API seeks must be Rapid or slower: blitz is limited to direct
    challenges, AI and bulk pairing. See the
    [eBoards page](https://lichess.org/page/eboards) and
    [API docs](https://lichess.org/api#tag/board).
  - The app's presets are therefore 10+0, 10+5, 15+10, 30+0, 30+20.
- [`ui/analyse/src/treeView/columnView.ts`](https://github.com/lichess-org/lila/blob/master/ui/analyse/src/treeView/columnView.ts)
  is the column move list:
  - A fixed grid of index | white | black, with a `…` placeholder when black
    starts.
  - Variations and comments break out as full-width `interrupt` blocks below
    the row.
  - This is exactly the structure for Review with saved Explore lines.

### lichess-org/lichobile (previous app)

[`src/ui/shared/round/view/roundView.tsx`](https://github.com/lichess-org/lichobile/blob/master/src/ui/shared/round/view/roundView.tsx):

- In portrait, an inline one-line replay sits above the board when there is
  room, followed by the opponent table, board, player table and action bar.
- `renderMaterial` shows the material difference with a `+score`, not full
  capture lists.
- The menu button's icon changes to ½ or ↶ and glows when an offer needs an
  answer. The app's highlighted "Draw offer" label is the same idea; keep it.

### KOReader (the reference e-ink UI)

- [`frontend/ui/uimanager.lua`](https://github.com/koreader/koreader/blob/master/frontend/ui/uimanager.lua)
  refresh vocabulary:
  - `ui` by default ("when in doubt, use this").
  - `fast` for highlight inversion only, with the unhighlight back on `ui` so
    text stays crisp.
  - `flashui` when showing or closing a widget, to avoid ghosting.
  - `a2` only for the keyboard.
  - Overlapping dirty regions merge, and the stronger mode wins.
- [`frontend/ui/widget/button.lua`](https://github.com/koreader/koreader/blob/master/frontend/ui/widget/button.lua)
  shows feedback by inverting the button, forcing a repaint before the callback
  runs, and then un-inverting.
- [`frontend/ui/widget/menu.lua`](https://github.com/koreader/koreader/blob/master/frontend/ui/widget/menu.lua)
  pages by item count:
  - `items_per_page` (default 14), with row height = available height ÷
    per-page, so a row is never cut.
  - The footer has « ‹ "Page X of Y" › », and tapping the page text opens
    "go to page".
  - Swiping pages left and right.
- [`frontend/ui/widget/touchmenu.lua`](https://github.com/koreader/koreader/blob/master/frontend/ui/widget/touchmenu.lua):
  - A tabbed menu: a tab bar of icons, fixed-height items, and separators
    between groups.
  - The footer holds up-arrow, page chevrons (hold = first/last page) and the
    time.
  - Checkmark/radio items, and hold-for-help text on any item.
  - `flashui` on open and close.
- [`frontend/ui/size.lua`](https://github.com/koreader/koreader/blob/master/frontend/ui/size.lua)
  has one small token set (border 1–2, radius 2–7, padding 2–15, item heights),
  all scaled by DPI. Small radii and thin black borders read crisply on e-ink.
- [`defaults.lua`](https://github.com/koreader/koreader/blob/master/defaults.lua)
  defines tap zones as screen fractions: back = left ¼, forward = right ¾, menu =
  top ⅛, config = bottom ⅛.

Not for this app:

- Wrap-around paging (last → first), which is fine for menus and confusing for
  move lists.
- Swipe-down-to-close.
- Gesture-only affordances without visible controls.

### reMarkable apps

- [chessmarkable](https://github.com/LinusCDE/chessmarkable), Rust and
  libremarkable:
  - [`scene/game_scene.rs`](https://github.com/LinusCDE/chessmarkable/blob/master/src/bin/chessmarkable/scene/game_scene.rs)
    redraws only the changed squares (`redraw_squares`), then merges the updates
    into one board-rect partial refresh (GC16_FAST, see
    [`canvas.rs`](https://github.com/LinusCDE/chessmarkable/blob/master/src/bin/chessmarkable/canvas.rs)).
  - The game screen has an explicit "Full Refresh" button for ghost cleanup.
  - Last move is shown with "moved from/to" overlays and destinations with
    padded hint images on grey squares.
- [Oxide](https://github.com/Eeems-Org/oxide), a Qt/QML launcher and apps for
  reMarkable:
  - [`process-manager/main.qml`](https://github.com/Eeems-Org/oxide/blob/master/applications/process-manager/main.qml)
    uses `ListView { interactive: false }`, ▲/▼ buttons that
    `positionViewAtIndex(i, ListView.Beginning)` (row-aligned paging), and a
    `ScrollIndicator` as the page-position cue.
  - [`liboxide/OxideButton.qml`](https://github.com/Eeems-Org/oxide/blob/master/shared/liboxide/OxideButton.qml)
    is a black-on-white button with a 1 px border, radius 2, and 0.3 opacity
    when disabled.
  - It uses Qt `Popup`, which this app must not: AppLoad scaling issue, see the
    handoff.
- [rmkit](https://github.com/rmkit-dev/rmkit),
  [`ui/pager.cpy`](https://github.com/rmkit-dev/rmkit/blob/master/src/rmkit/ui/pager.cpy):
  the page size is rows that fit the dialog height, with PREV/NEXT buttons.
  There's no page indicator. The count-rows-that-fit idea is right; the missing
  "n / N" is a negative example.

### KDE Kirigami (Qt Quick idioms)

- HIG [layout](https://develop.kde.org/hig/layout_and_nav/):
  - Use `smallSpacing` within groups and `largeSpacing` between them.
  - Make grouping visible through spacing before frames.
  - Common tools go in a thumb-reachable bottom toolbar on mobile.
- HIG [status changes](https://develop.kde.org/hig/status_changes/):
  - Show success by changing the related UI, not with a message.
  - Use `InlineMessage` in the page header for attention without
    interruption.
  - Every error must be actionable and say whose fault it is (Lichess vs
    Wi-Fi vs app).
- HIG [text and labels](https://develop.kde.org/hig/text_and_labels/):
  - Use imperative verbs and short labels.
  - Use an ellipsis only when more input follows.
  - Phrase confirmations directly.
- [`PlaceholderMessage`](https://api.kde.org/qml-org-kde-kirigami-placeholdermessage.html)
  for empty states has text, an explanation and a `helpfulAction`.
  [`FormLayout`](https://develop.kde.org/docs/getting-started/kirigami/components-formlayouts/)
  puts labels left and controls right in wide mode, stacks them in narrow mode,
  and uses `FormData.isSection` headers.

### Borrowed-pattern list (wave 2)

| # | Pattern | Source | Use for |
| --- | --- | --- | --- |
| P1 | Whole-row pages: row height = page height ÷ rows. Never cut a row. "Page X of Y" with first/prev/next/last | KOReader `menu.lua`, Oxide `positionViewAtIndex` | `EinkPagedFlickable`, Moves, Settings, History |
| P2 | Refresh vocabulary: `UI` default, `Fast` invert on press, one flashing `Content` refresh on overlay open/close | KOReader `uimanager.lua`, `button.lua`, `touchmenu.lua` | `EinkRefreshArea` policy, `AppDialog` |
| P3 | One-tap time-control grid with "Custom…" | lila `PoolList.scala`, mobile `quick_game_matrix.dart` | New game |
| P4 | One board layout for every board screen. Bottom bar with contextual highlighted offer buttons and a grouped move-nav cluster | mobile `game_layout.dart`, `game_body.dart` | Live and Review |
| P5 | Inline decisions in the player table (confirm move, claim win, first-move countdown) | mobile `game_player.dart` | Live |
| P6 | Arm result actions only after ~1 s | mobile `game_result_dialog.dart` | Game over |
| P7 | Dot = move, ring = capture, distinct premove marks, check mark. Coordinates inside squares | chessground CSS | Board rendering |
| P8 | Inline last-moves strip and material difference "+N" | lichobile `roundView.tsx` | Live |
| P9 | Column move grid (no. / white / black) with full-width variation "interrupts" | lila `columnView.ts` | Review / Explore lines |
| P10 | List rows with value on the right and chooser, whole-row switches, section headers. Placeholder empty states | mobile `settings.dart`, Kirigami `PlaceholderMessage`/`FormLayout` | Settings, Home empty |
| P11 | Redraw changed squares only, merged into one board refresh. User-triggered full refresh | chessmarkable `game_scene.rs` | Board, Actions menu |
| P12 | Screen-fraction tap zones (back ¼ / forward ¾) | KOReader `defaults.lua` | Optional Review stepping |
| P13 | Verb-first sentence-case labels, actionable errors, no success toasts | KDE HIG | All copy |

Don't copy:

- Animations of any kind: piece slides, scroll-to animations, shimmer,
  carousels, sliding sheets, pull-to-refresh.
- Translucent or gradient marks (chessground alpha tints, radial check glow).
- Glass and blur bars.
- Hover tooltips as the only label.
- Qt `Popup` (Oxide).
- Auto-dismissing toasts, which cost two refreshes and are easy to miss on
  e-ink.
- Wrap-around paging.
- A live engine gauge.
