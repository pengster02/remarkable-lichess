# Proposed test changes awaiting the owner

These patches change files that judge the work, so they wait for the
owner's approval rather than going in directly. Each applies to the branch
as it stands, and they touch no file in common, so any or all of them can
go in, in any order:

```bash
git apply docs/proposed-test-changes/qr-code-retry-grabs.patch
```

```bash
git apply docs/proposed-test-changes/monkey-hidden-and-deleted-targets.patch
```

```bash
git apply docs/proposed-test-changes/test-only-app-code.patch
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

`docs/DEVELOPER_HANDOFF.md` (Highest-value remaining work) has the detail.
