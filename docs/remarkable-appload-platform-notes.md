# reMarkable / XOVI / AppLoad platform notes

Reusable findings from building `remarkable-lichess`, kept general on purpose so they carry over to
other AppLoad apps on reMarkable devices, not just this one. Two source classes: (A) things directly
verified by building/running code in a Linux sandbox during this project, and (B) things found via
web research and the actual `rm-appload` source (a local checkout was available at
`~/.cargo/git/checkouts/rm-appload-*/`, pulled in as this project's `appload-client` dependency —
worth re-cloning `github.com/asivery/rm-appload` directly for the full repo, including its `examples/`
and `xovi/` directories, rather than relying on the shallow single-commit checkout Cargo pulls).

Last verified: 2026-08-21. XOVI/AppLoad/reMarkable OS are all actively moving targets — re-check
version compatibility before trusting any specific version number below.

## 1. Can this actually install on reMarkable Paper Pro / Paper Pro Move?

Yes, in principle — confirmed from the framework's own source, not just secondhand docs:

- `rm-appload`'s README states directly: "AppLoad is a xovi extension for the RMPP which lets you
  write custom applications for the RMPP" (RMPP = reMarkable Paper Pro). External-app manifests
  support `aspectRatio: 'move'` specifically for **rMPPM** (Paper Pro Move) vs `'original'` (rM1/rM2/rMPP),
  so the Paper Pro Move is a first-class supported target, not an afterthought.
- Paper Pro Move's real screen spec (7.3", 1696×954, 16:9 color E Ink Gallery 3) matches exactly what
  this project's design doc assumed — confirmed via reMarkable's own support article.
- Standard install path: XOVI (universal Linux extension/patching framework) + the `qt-resource-rebuilder`
  extension (a dependency of AppLoad) + AppLoad itself, dropped into
  `/home/root/xovi/exthome/appload/<app>/`. Tooling exists for this: manual (`install-xovi-for-rm` +
  `extensions-aarch64.zip` over scp/ssh), or a one-command installer (`remagic`,
  github.com/maximerivest/remagic) that finds the tablet over USB/Wi-Fi automatically.
  `xovi-tripletap` adds a persistent triple-power-button-press toggle for XOVI so it survives reboots.

**The real risk isn't "does AppLoad support this device" — it's firmware-version drift.** XOVI's
per-feature patches (`.qmd` files) are pinned to specific reMarkable OS versions and published in
version-matched folders; reMarkable ships OTA updates frequently (confirmed releases through at least
June 2026 in this research), and XOVI/AppLoad support typically lags behind the newest official
firmware. This project's own design doc already flagged needing to downgrade from 3.28 to the
3.26.x–3.27.x range — treat that as a snapshot-in-time fact to re-verify against whatever OS version
is actually on the tablet being deployed to, not a permanent constant. Check the specific `.qmd`
extension files' listed supported-OS-versions immediately before any real device install.

Sources: [rm-appload GitHub](https://github.com/asivery/rm-appload), [Xovi — reMarkable Guide](https://remarkable.guide/guide/software/xovi.html), [remagic](https://github.com/maximerivest/remagic), [xovi-tripletap](https://github.com/rmitchellscott/xovi-tripletap), [About reMarkable Paper Pro Move](https://support.remarkable.com/s/article/About-reMarkable-Paper-Pro-Move), [xovi-qmd-extensions](https://github.com/rmitchellscott/xovi-qmd-extensions).

## 1a. Orientation: the app gets xochitl's view, portrait or landscape

AppLoad never rotates an app. It binds the app window to the size of
xochitl's own view (`win.globalWidth`/`globalHeight` bound to
`_appLoadView.width`/`height` in `rm-appload` `resources/qml/appload.qml`,
checked at commit 123c29e). It also works out the device aspect ratio the same
way in either orientation (`width < height ? width / height : height / width`).
So an app is portrait while xochitl is portrait and landscape while xochitl is
landscape, and it is resized, not rotated, when xochitl turns.

When xochitl turns:

- **Type Folio attached:** reviews of the folio report that the tablet turns to
  landscape once the keyboard clicks in and back to portrait when it is folded
  away.
- **Paper Pro Move:** Epaperia's review says it has no accelerometer, so
  turning the device changes nothing and landscape is a setting you choose
  ("Set as landscape"). A second-hand summary of a video review says the
  orientation follows the device. reMarkable's support pages describe the
  setting for reading, writing and sketching.

No source settles whether the Move turns by itself, or whether the setting also
turns the library, where AppLoad apps live. Check on a device.

A layout should therefore work at both 954×1696 and 1696×954 on the Move, and
at both orientations of the other canvases. This app switches its two board
screens to a side layout, with the board at full height beside a panel,
whenever that gives the larger board (`docs/DEVELOPER_HANDOFF.md`,
"Landscape"). To run the UI audit on a landscape canvas, change `width`,
`height`, `canvasW` and `canvasH` in a scratch copy of
`frontend/screenshots/tst_audit.qml`.

Sources: [rm-appload](https://github.com/asivery/rm-appload) (`resources/qml/appload.qml`),
[Engadget, Type Folio hands-on](https://www.engadget.com/remarkable-2-type-folio-keyboard-hands-on-130057978.html),
[Epaperia, Paper Pro Move review](https://www.epaperia.org/News/604.html),
[reMarkable, Navigating on your reMarkable](https://support.remarkable.com/articles/Knowledge/Navigating-on-your-reMarkable).

## 2. E-ink refresh / performance

The app now uses AppLoad's refresh mechanism through a local adapter. Keep the
native API distinction below: `EPFrameBuffer` still does not apply to an
AppLoad-hosted QML frontend.

### Two different APIs, don't confuse them

1. **`EPFrameBuffer` (native Qt-on-reMarkable SDK level)** — used by *standalone* Qt apps that run as
   their own process via `QT_QUICK_BACKEND=epaper ./app -platform epaper` (per reMarkable's own
   `developer.remarkable.com/documentation/qt_epaper` doc). Exposes `WaveformMode` (`Initialize`,
   `Mono`/DU, `Grayscale`/GL16, `HighQualityGrayscale`/GC16, `Highlight`), `UpdateMode`
   (`PartialUpdate`, `FullUpdate`), a `sendUpdate(QRect, WaveformMode, UpdateMode, sync)` call, and
   `setForceFull(bool)`. **This is not directly reachable from an AppLoad QML app** — AppLoad apps
   are QML modules loaded into XOVI's already-running, already-epaper-configured Qt engine (hosted
   inside `xochitl`'s own process), not separate processes that set their own platform plugin.

2. **`DisplayMethodArea` (`import net.asivery.ApploadUtils`) — this is the one AppLoad apps actually use.**
   An invisible `Item` you wrap around a region, with a `displayMethod` property:

   ```qml
   enum Method { UFast, Fast, Animate, Content, UI }
   property int displayMethod: Content   // default
   ```

   Confirmed in the framework's own `resources/ApploadUtils/DisplayMethodArea.qml` and demoed in
   `examples/appload/frontend-only/ui/example.qml`, wrapping a `Text` element with
   `displayMethod: DisplayMethodArea.Fast`. In the checked-out QML source itself this component's
   handler is just `console.log(...)` — but XOVI's binary patch file (`xovi/template/appload.qmd`)
   contains explicit `REDEFINE`/`REPLACE` directives targeting this exact QML type, meaning the real
   effect is spliced in at the native layer on actual hardware (via XOVI's patching DSL) even though
   it looks like a no-op stub in the plain QML source — don't be fooled by the source looking inert,
   and don't expect the on-PC emulator to show real refresh timing since it only hits the stub.

### What this means concretely for a chess board (or any frequently-redrawing AppLoad UI)

`EinkRefreshArea.qml` dynamically loads AppLoad's resource-owned
`DisplayMethodArea.qml`, keeping shared controls testable without the AppLoad
host. AppLoad source has used both `[..., Content, UI]` and `[..., UI, Content]`
enum layouts; the adapter reads the platform component's default `Content`
value before forwarding a method, so installing a newer AppLoad cannot silently
swap clean content refreshes with UI refreshes. Current policy:

- board selection, legal targets, premoves, and the short changed-square clearing
  pulse use `Fast`; the clearing pulse must oppose the canvas polarity (light
  on dark mode, dark on paper mode) or it reinforces piece residue;
- the settled colored board returns to `Content`;
- clock chips and changing live status text use `Fast`;
- shared buttons use `Fast` while pressed and `UI` at rest.

Avoid interactive `Flickable` and `ListView` movement for long pages. A drag
produces a stream of large damaged regions even with overshoot disabled. Use
`EinkPagedFlickable`: non-interactive content, Prev/Next page controls, one
`contentY` jump per tap, and `EinkRefreshArea.Content` over the viewport so
each page turn gets a slow clean refresh instead of repeated fast ones.
`reveal()` is a no-op when the target row is already fully visible.

Live clocks: only the active chip uses `Fast`; refresh cadence is 10s above one
minute, 5s at or below one minute, and 1s in the last 15 seconds. Legal-move
hints default on: destination dots and capture wedges redraw about 0.3 squares
per tap on average. Minimal highlights (selection frame only) remain a setting.

Do not use `UFast` for the board by default. Its speed is not worth risking
reduced color/detail on the Paper Pro Move. The PC emulator proves loading and
layout but cannot reproduce physical waveform timing or ghosting.

### QML frame-preparation costs

The August performance pass also reduced the CPU work before a frame reaches
the e-ink pipeline:

- fully drawn buttons and text fields now derive from `QtQuick.Templates`
  instead of constructing a platform style and replacing its visuals;
- the board keeps a stable 64-row piece UI model and changes only the roles for
  moved squares, rather than re-running all 64 image-source bindings whenever
  the FEN map object changes;
- small rounded cards keep their inset accent rails without `clip`, preserving
  the visual design while avoiding per-control scene-graph clip nodes.

A repeatable `qmlprofiler` run of the incremental-move test on Qt 6.11 reduced
aggregate binding time from about 182 ms to 15 ms, binding events from 8,048 to
6,543, and the Qt Test body from 79 ms to 21 ms. These are host measurements,
not claims about panel waveform latency, but they directly measure how soon Qt
can hand the next frame to AppLoad.

Qt's current guidance supports these choices: use the QML Profiler, avoid
unnecessary clipping, keep bindings simple, and avoid carrying a style layer
when implementing a complete custom control. AppLoad's open QTFB partial-update
fixes ([#63](https://github.com/asivery/rm-appload/pull/63) and
[#66](https://github.com/asivery/rm-appload/pull/66)) target external framebuffer
clients, not this internal QML frontend, so they should be tracked upstream
rather than copied into this app.

Sources: [Writing Qt Quick Applications — developer.remarkable.com](https://developer.remarkable.com/documentation/qt_epaper), [Qt Quick performance guidance](https://doc.qt.io/qt-6/qtquick-performance.html), [Qt Quick scene-graph renderer](https://doc.qt.io/qt-6/qtquick-visualcanvas-scenegraph-renderer.html), [customizing Qt Quick Controls](https://doc.qt.io/qt-6/qtquickcontrols-customize.html), [libqsgepaper reference — canselcik/libremarkable](https://github.com/canselcik/libremarkable/blob/master/reference-material/libqsgepaper.md), [epframebuffer.h — Eeems-Org/remarkable-template-qt-app](https://github.com/Eeems-Org/remarkable-template-qt-app/blob/main/src/vendor/epaper/epframebuffer.h), [rm-appload GitHub](https://github.com/asivery/rm-appload) (`resources/ApploadUtils/DisplayMethodArea.qml`, `examples/appload/frontend-only/ui/example.qml`, `xovi/template/appload.qmd`), [Ghosting — reMarkable support](https://support.remarkable.com/s/article/Ghosting), [chessmarkable](https://github.com/LinusCDE/chessmarkable) (a non-Qt reference point — it manages partial e-ink updates manually via direct framebuffer/ioctl calls since it's Rust+SDL, not QML, so its approach doesn't transfer directly, but its release notes confirm per-field partial-update tuning was worth doing for a reMarkable chess board specifically).

## 3. Build/test findings from this session (general, not just this app)

- A stock Linux box (this included — no reMarkable-specific tooling needed) can `cargo build`/`cargo test`
  **including** any `appload-client`-dependent code, since `appload-client` is Linux-only, not
  device-only. Don't assume "needs the real device" for anything that's just "needs Linux" — a
  GitHub Actions `ubuntu-latest` runner covers most of this stack.
- `reqwest`'s default TLS backend (native-tls/openssl-sys) is a real cross-compile and system-dependency
  risk; switching to `default-features = false, features = ["rustls-tls", ...]` removes any system
  OpenSSL dependency at build time and at runtime on-device. Worth doing by default for any Rust
  AppLoad backend that talks HTTPS.
- AppLoad's wire protocol is `AF_UNIX SOCK_SEQPACKET`, framed as **two discrete datagrams per
  message** (an 8-byte `{msg_type: u32, length: u32}` header, then the payload) — and the receive
  loop unconditionally issues a second `recv()` even for zero-length payloads. Any IPC test harness
  must send that second (possibly empty) frame or the stream desyncs after the first zero-length
  message.
- A token that passes `GET /api/account` (identity check) can still lack the specific scope a Board
  API app needs (`board:play`, confirmed by hitting `"Missing scope: board:play"` against a real,
  live token during this session) — Lichess's account-verification response doesn't expose granted
  scopes, so this class of bug (verified-but-underscoped token) needs its own explicit handling in any
  Lichess Board API client, not just here.
- When an app's backend dies, rm-appload (at df974a6) unloads the app from
  two threads at once: its detached socket thread calls
  `management::terminate()` when the socket read ends, and for a crash the
  GUI thread does too, from `QProcess::errorOccurred`. Both erase from an
  unguarded `std::map` and tear the app's QML down, the first off the thread
  that owns it. In the emulator, killing a remarkable-lichess backend took
  AppLoad itself down (heap aborts, general protection faults) in 5 of 30
  runs; on a tablet AppLoad lives inside xochitl. A backend that stays up
  while its frontend is open never starts this. This app's backend leaves
  its run loop only when AppLoad ends the socket, which a normal close does
  after unloading the frontend on the GUI thread, so only a crash, an OOM
  kill or a SIGKILL reaches the race.
  `docs/upstream/rm-appload-terminate-on-gui-thread.patch` runs the socket
  thread's call on the GUI thread instead (0 of 40 runs crashed with it).

See `docs/DEVELOPER_HANDOFF.md` for this specific app's architecture and the
rules that changes are expected to respect.
