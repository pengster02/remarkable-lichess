# Proposed test changes awaiting the owner

These patches change files that judge the work, so they wait for the
owner's approval rather than going in directly. Each applies to the branch
as it stands, and any or all of them can go in, in any order. Two of them
change `tst_home_moved_cards.qml`, and two `tst_monkey.qml`, each pair in
different places. `touch-bounds-point-handlers.patch`,
`departure-claim-layout.patch` and `game-actions-layout.patch` all change
`tst_touch_bounds.qml`, and the last two also `tst_text_bounds.qml`, each
in different places. Each pair was applied both ways round, and those three
in every order, and gives the same files:

```bash
git apply docs/proposed-test-changes/qr-code-retry-grabs.patch
```

```bash
git apply docs/proposed-test-changes/monkey-hidden-and-deleted-targets.patch
```

```bash
git apply docs/proposed-test-changes/test-only-app-code.patch
```

```bash
git apply docs/proposed-test-changes/home-moved-cards-frame.patch
```

```bash
git apply docs/proposed-test-changes/standin-stockfish-name.patch
```

```bash
git apply docs/proposed-test-changes/standin-berserk-running-clock.patch
```

```bash
git apply docs/proposed-test-changes/monkey-point-handlers.patch
```

```bash
git apply docs/proposed-test-changes/touch-bounds-point-handlers.patch
```

```bash
git apply docs/proposed-test-changes/double-tap-drawn-gap.patch
```

```bash
git apply docs/proposed-test-changes/departure-claim-layout.patch
```

```bash
git apply docs/proposed-test-changes/game-actions-layout.patch
```

- `qr-code-retry-grabs.patch` (`frontend/tests/tst_qr_code.qml`): the
  pixel helper grabs the code again until a grab is right, for up to two
  seconds, and reports the last grab's mismatches if none is. Qt 6.12's
  software renderer under load can show, for a grab or two, part of an old
  code under a new one laid where it lay. On Qt 6.12.1 beside six busy
  loops, the current helper failed 5 of 80 runs and the patched one 0 of
  120. It still fails a canvas that drops a span or leaves an edge
  unpainted. It passes all seven tests on 6.4.2, 6.7.3 and 6.12.1.
- `monkey-hidden-and-deleted-targets.patch` (`frontend/stress/tst_monkey.qml`):
  a target that hid as the tap landed is logged, not reported as a tap
  not delivered. The board's Home button shows only while a wait runs, and
  the wait can end between the press and the release. `label()` also
  stops throwing on a deleted or missing control. `String()` of a deleted
  control throws on every Qt tried (6.4.2 to 6.12.1), though its
  properties read as undefined, and a missing one has no name to read; the
  current `label()` throws on both. `gone()` is unchanged: a deleted
  control's `clicked` reads as undefined, so it already counts as gone.
  The same four seeds (9571–9574, Qt 6.12.1) pass with it, their step
  counts within two of the current run's.
- `test-only-app-code.patch` (`frontend/ui/HomeScreen.qml`,
  `frontend/ui/LoginScreen.qml`, `frontend/ui/GameHistoryScreen.qml` and six
  test files): takes out app code only tests reach. Home kept its own
  connection state (`online`, `wifiConnected`, `connectivityKnown`,
  `connectionMessage`, its `ConnectivityState` branch and
  `connectivityLabel()`), but `main.qml` never passes Home a
  `ConnectivityState`, and the top bar shows the connection from
  `main.qml`'s own state. `LoginScreen.statusText()` had arms for a code
  being prepared, a sign-in on its way and a code shown, but its one caller,
  the code's slot, asks it only while Lichess asks to wait or after a
  failure. History's `filterSummary()` spelled out every filter ("All games
  · All speeds · Both sides"), but the screen shows `activeFilterSummary()`,
  which names only the filters that narrow the list. The tests lose only
  lines that set or read Home's state; the one that read `statusText()` mid
  sign-in reads the slot's heading instead, and the History checks read
  `activeFilterSummary()`, which is what shows and still tells every filter
  setting apart. The full suite passes with it on Qt 6.12.1 and 6.4.2, and
  qmllint reports nothing.
- `home-moved-cards-frame.patch` (`frontend/tests/tst_home_moved_cards.qml`):
  `settle()` asks the window for a frame before it waits for one.
  `init()` calls it after resetting lists that are often empty already,
  so it can wait when nothing changed on screen. The previous test's last
  change, `home.ongoingGames = []`, is drawn in the `wait(0)` QML TestCase
  runs between tests. The basic render loop then draws a second frame,
  which the wait gets; a threaded loop (Qt 6.7.3 with OpenGL on Xvfb,
  round 302) draws none, so the wait passes only when the render thread
  swaps the first frame after the wait began. About half of whole-file
  runs there failed so, in `test_aGameMovedAwayMidPressOpensNothing`, the
  name QtTest gives the next test's `init()`. With the patch, 10 of 10
  whole-file runs passed there, the full suite passed 4,704 of 4,704 on
  that loop, and the file passed on 6.4.2 and 6.12.1 with the software
  renderer. Round 304 found the same on the threaded loop of Qt 6.8.3,
  6.9.3 and 6.12.1: 4 of 5, 4 of 5 and 4 of 6 whole-file runs failed
  without the patch, and 20 of 20 passed with it; the full suite with it
  passed 4,704 of 4,704 on 6.8.3 and 6.9.3. A change that was waiting
  to be drawn is drawn in the same frame as before; only a wait with
  nothing to draw now gets a frame. No other test file asserts a
  rendering wait in `init()`.
- `standin-stockfish-name.patch` (`scripts/standin-lichess.py`,
  `scripts/tests/test_standin_lichess.py`): the stand-in names a computer
  opponent "Stockfish level N" in nowPlaying and gameStart, as lila does
  (`modules/game/src/main/Namer.scala`, `playerTextUser`), not "A.I. level
  N". The app shows the name Lichess sends, so in the emulator Home listed
  a computer game against "A.I. level 3" while its board, named by the
  backend from the game's `aiLevel`, said "Stockfish level 3" (round 310);
  on Lichess both say "Stockfish level 3". The stand-in's test asserts the
  old name, so the two change together. All 90 stand-in tests pass with
  it (rechecked in round 349, when its context was brought up to date).
- `standin-berserk-running-clock.patch`
  (`scripts/tests/test_standin_lichess.py`): the berserk test reads White's
  clock after Opp's reply as at most the penalised time and less than a
  second under it, not exactly that time. Both clocks run from that reply,
  and the stand-in reads the side to move's clock as the line is made, as
  lila's `Clock.remainingTime` does (less what is pending, in centiseconds),
  so under load the line can read a millisecond or more under. Beside the
  Qt 6.12.1 suite, the current check failed 2 of 8 runs with "79999 !=
  80000", on round 342's stand-in and on round 343's alike; the patched one
  passed 20 of 20, and still fails a stand-in that takes the penalty twice.
- `monkey-point-handlers.patch` (`frontend/stress/tst_monkey.qml`): the
  monkey's model of where a press lands no longer counts a `PointHandler`
  as taking it. A `PointHandler` only watches, with a passive grab, and
  the press goes on to what is under it. Round 321 put a guard over the
  whole window in `main.qml` (`unaskedScreenGuard`) whose watch is three
  `PointHandler`s, so since then the model read every control as covered
  and clicked it unchecked, and a probe over a shown text never reached
  the check: neither "tap not delivered" nor "shown but not drawn" could
  fire. With a mutant Back button that takes no press (an empty
  `containmentMask`), the current monkey tapped it 59 times in 1,481
  steps and passed; the patched one stopped on its first tap. On the
  unchanged app the patched monkey passed seeds 34401-34402 on Qt 6.12.1
  and 34403-34406 on 6.4.2 (2,945 to 2,966 steps, 501 turns, no warning).
  The patch also has `turn()` wait one pass of the event loop before it
  probes. What a turn queues for that pass runs before a finger could
  land, but a probe made first can find it undone: Review's move list goes
  back to the current move's page on a Timer of interval 0, so the page
  bar's Previous, enabled when the probe was laid, was disabled by the
  time it tapped, and the touch copy reported Previous "shown but not
  drawn" (round 345). With both monkey patches, seeds 34511-34512 on
  6.12.1 and 34513-34516 on 6.4.2 passed, 442 turns, and the Back button
  that takes no press still stopped the run on its first tap.
- `touch-bounds-point-handlers.patch` (`frontend/tests/tst_touch_bounds.qml`):
  the same change for the suite's model of where a touch lands.
  `test_aTapOnAControlReachesIt` leaves out a touch area of a quarter of
  the screen or more, as a dialog's backdrop, and since round 321 every
  tap reached the window-wide guard's watch first, so no control was
  checked. With a touch area 40 px square laid over the Back button's
  middle, the current test passes all 74 rows on Qt 6.12.1 and 6.4.2; the
  patched one fails the 39 that show a Back button, naming it, and the
  patched file passes all 290 rows on both versions against the app as it
  is.
- `double-tap-drawn-gap.patch` (`frontend/tests/tst_double_tap.qml`):
  `test_aLostSyncIsDroppedWhileTapsComeQuickly` dates its second press 150
  ms after the first tap's answer was drawn, not 150 ms after the first
  tap's release. The guard swallows a press made before that answer was
  drawn on the screen it opened, as it should. So the current test passes
  only while the Settings screen draws within 150 ms of the tap, and fails
  when it draws later: it failed once in round 357's full suite on Qt
  6.12.1, and failed 4 of 4 runs alone with the QML disk cache off, on
  6.12.1 and 6.4.2, where Settings drew 219 ms after the tap. The patched
  test passed those 4 runs, and the whole file passed on both versions.
  A guard that counted presses up to a second after the draw as made
  before it still fails the patched test, on "not swallowed".

- `departure-claim-layout.patch` (`frontend/tests/tst_text_bounds.qml`,
  `frontend/tests/tst_touch_bounds.qml`): adds three states of Game actions
  with an opponent who left to the screens these probes open: a claim the
  player can win (the claim button and the separate "Claim draw" row), one
  where the player can't checkmate (round 366's "Claim a draw" and its
  note), and the same while the claim still counts down. It only adds lines.
  No probe reached those rows before: "live board, Actions" opens with the
  opponent present. Round 366's own test checks that the note is not elided,
  which a note that does not wrap also passes; with the note set not to wrap
  it passed, while the patched overflow rows failed it, 479 px past its
  width, on portrait and landscape. With the claim button 60 px high the
  patched finger-width rows failed it (5.8 mm at 264 PPI) and the existing
  rows passed. The new rows pass on the app as it is, alone and with
  `touch-bounds-point-handlers.patch`, whose tap rows then reach the claim
  button. The patched files pass whole on Qt 6.4.2 and 6.12.1: 597 rows in
  `tst_text_bounds.qml` and 314 in `tst_touch_bounds.qml`, with the
  point-handler patch or without it.

- `game-actions-layout.patch` (`frontend/tests/tst_text_bounds.qml`,
  `frontend/tests/tst_touch_bounds.qml`): adds nine more states of Game
  actions to the screens these probes open: the opponent's draw and takeback
  offers, your own offers, Abort and Berserk before the first move, a
  threefold claim, an opponent who can't checkmate (round 364's note), a
  challenge with no abort (its note in place of Resign), everything offered at
  once, the finished game's Rematch rows, and a correspondence game's Explore
  position. It only adds lines. "live board, Actions" opens a plain game, so
  none of those rows was measured before. Seven changes passed all 4,857 tests
  of the current suite on Qt 6.4.2: the two notes set not to wrap, "Draw offer
  sent" in a pale grey, and the decline-takeback, cancel-takeback, Rematch and
  Explore position buttons 60 px high. The patched rows fail each and name it:
  the notes run 544 px and 299 px past their width, the grey reads 1.92:1 on
  paper, and the buttons are 5.8 mm at 264 PPI. The two note states mark the
  draw row as what they opened: at 954x1696 turned onto landscape the notes
  fall past Game actions' first page, and the overlap rows measure only what
  is shown; the cut rows still measure the notes. The new rows pass on the app
  as it is. With all three patches applied the files pass whole on Qt 6.4.2
  and 6.12.1, 741 rows in `tst_text_bounds.qml` and 422 in
  `tst_touch_bounds.qml`; with this patch alone they pass 693 and 398 rows on
  6.4.2.

`docs/DEVELOPER_HANDOFF.md` (Highest-value remaining work) has the detail.
