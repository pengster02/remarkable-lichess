import QtQuick 2.15
import "SteadyClock.js" as SteadyClock
import "SwipeGesture.js" as SwipeGesture

// A double tap is one choice, not two. The second tap of a double tap, or a
// bounce, lands where the first did before the first's result is even on
// the e-ink panel; when that result changed the control under the finger,
// the second tap would choose something nobody saw. Unguarded, a double tap
// on Home's Settings turned dark mode on, one on Resign resigned (the first
// tap arms "Confirm resign", the second confirms it), and one on Rematch
// sent the prefilled challenge before New game was on screen.
//
// So a press is swallowed when it comes sooner than the platform's
// double-tap time (Qt.styleHints.mouseDoubleClickInterval) after a tap was
// released, within theme.doubleTapRadius of it, and the control under it is
// no longer the one the tap pressed as it was then: another control, or the
// same one now reading or set otherwise ("Resign" now "Confirm resign", a
// toggle now on). A quick second tap on the same, unchanged control (a step
// arrow, a clock stepper) still counts. A touch area that stands for a
// control with a state shows that state as `shownState`.
//
// BoardScreen's TapGuard is the other half: it covers what arrives under a
// finger unasked (an offer, the result card) for a second; this covers what
// the finger's own first tap put there.
//
// Times are the events' own timestamps, so a slow frame between the taps
// cannot pull them apart, and swallowed taps extend the window, so a burst
// of bounces never gets through.
//
// The double-tap time counts from when the tap's answer was first drawn.
// A slow tablet can take most of a second to build the screen a tap opens,
// and holds every frame meanwhile; a second tap made then, or just after,
// still lands before anything the first tap changed is on the panel. So
// the time the window took to draw its next frame after the release is
// added to the double-tap time (up to wallLimit). That needs event times
// that run with the wall clock, as a finger's and the pen's do; a mouse
// keeps the plain double-tap time (QtTest's clicks carry made-up times, a
// click 501 ms after the last whatever the clock says, and the tablet has
// no mouse). So does a window that has never reported a drawn frame: the
// tablet's e-ink scene graph is not Qt's own, and without frames every
// wait would look like a slow answer. A frame is either signal: Qt's own
// scene-graph rendering emits afterRendering whatever the render loop,
// while frameSwapped comes only from loops that send it, and the tablet's
// (libqsgepaper's EPRenderLoop) is its own.
//
// A frame is the answer's only if its sync came after the tap was
// answered. A threaded render loop syncs the window with the GUI thread
// held but renders on its own thread, and its frame signals reach the
// guard queued; a release handled between a sync and its frame's signal
// would take that frame, synced before the tap's control had answered,
// for the answer. On a threaded loop drawing 170 ms frames, 15 or 16 of
// 40 touch taps saw such a frame first and dated the answer within 7 ms of
// the lift, where its own frame came 157-237 ms after it.
// A sync's own signal (afterSynchronizing) always comes before its
// frame's, so each frame signal belongs to the last sync reported before
// it, and a frame whose sync was made before the release is passed over:
// one already reported, or one asked for (afterAnimating) and not yet
// reported, of which a loop has at most two (one drawing, one waiting).
// The count of those never drops below none, so a guard made mid-frame,
// which hears a sync reported that it never heard asked for, keeps in
// step, and the settle timer drops any still pending when it runs: Qt
// hands on a queued sync report before a timer, so that one was asked
// for and never made (a frame the loop gave up on after afterAnimating). A
// loop that reports no syncs has every frame count, as before; one that
// never sends afterAnimating is covered only for a sync reported before
// the release. A tap made while the last tap's answer was undrawn keeps
// that tap's syncs, so the answer's frame, still to come, counts. A
// redraw with no sync of its own (Animators, a window grab) would count
// again; the app has neither.
//
// Wall times come from SteadyClock, which never runs back: the tablet
// setting its clock back between two taps cannot make the second look
// earlier than the first and slip past. A clock set forward looks like a
// sleep, when the events' clock stands still and the wall's runs on, and
// is taken as the time it says went by. Set forward between a tap's lift
// and its answer's frame, it reads as a slower answer: the double-tap
// time grows by the step (up to wallLimit), and a far tap on what the
// answer brought up, made within the step after the frame, counts as made
// before it. QML has no steady clock to tell the step apart; a step that
// puts the wall more than twice wallLimit past the lift does nothing.
//
// A tap made before the first tap's answer was drawn can land anywhere:
// a re-tap a hand's width along a wide button the panel has not yet
// answered, or a finger already on its way to the next choice. Where it
// lands on a part of the window that answer brought up (the screen it
// opened, a sheet or dialog it showed), it aims at something nobody saw,
// near the first tap or not, and is swallowed too. The parts are the
// window's visible items down to partDepth levels, a Loader counting as
// one level with what it loaded, as they stood when the first tap was
// pressed, before its control had it. Taps that count while that answer is
// still undrawn (a blind tap on a blank spot, one on the top bar) carry
// those parts on rather than take the window's new ones, and a slide or a
// cancel then leaves the first tap standing, so a run of blind taps cannot
// make the unseen screen seen; a frame drawn while a finger is still down
// does, for that finger's tap. As with the longer window, only a finger's
// and the pen's event times date such a press, and only a window that
// reports its frames says when the answer was drawn.
//
// It takes no space and no press of its own: its handlers reach the whole
// window through their margin, the watcher only watches,
// and the swallower is enabled only for a press it takes. main.qml puts it
// above everything so it judges each press before any control has it.
Item {
    id: doubleTapGuard
    // What presses are judged against: the app's root.
    property Item scope: parent
    // The last tap, as {x, y, released (event time), wall (SteadyClock
    // time when the finger lifted), item, text, checked, state, realClock
    // (event times run with the wall clock), parts (the window's parts
    // when it was pressed)}; null after a drag or a cancel.
    property var lastTap: null
    // When the window first drew a frame after the last tap, 0 until then.
    property real tapShownAt: 0
    // A tap that changes nothing on screen brings no frame. Once the app
    // has been free this long after answering it, its answer counts as
    // drawn, so a later, unrelated frame cannot stretch the window; but a
    // frame synced since the tap and still being drawn dates it instead.
    readonly property int drawnWithin: 250
    // Whether the window reports its drawn frames at all.
    property bool framesReported: false
    // Syncs the window reported done (afterSynchronizing), syncs asked for
    // (afterAnimating) and not yet reported, the sync each kind of frame
    // signal last reported, and the last sync made before the last tap's
    // release.
    property int syncsReported: 0
    property int syncsPending: 0
    property int renderedSync: 0
    property int swappedSync: 0
    property int syncedBeforeTap: 0
    property var pressed: null
    property bool swallowing: false
    // Swallowed presses, for tests and logs.
    property int swallowedCount: 0
    // The double-tap time, in event milliseconds. Tests whose first tap
    // loads a screen widen it, so a slow machine cannot pull taps apart.
    property int interval: Qt.styleHints.mouseDoubleClickInterval
    // Should a platform leave event times at zero, every later tap would
    // look quick: past this much wall time a tap is never a double tap's
    // second. Generous, since the first tap's screen loads in between.
    readonly property int wallLimit: Math.max(1500, doubleTapGuard.interval * 3)
    // How deep under the scope a part of the window lies: the screen and
    // the top bar, what each holds, and what that holds. A screen's sheets
    // and dialogs sit there.
    readonly property int partDepth: 3

    width: 0
    height: 0

    Theme { id: theme }

    // Far past any canvas, so the handlers reach every point of the window.
    readonly property real reach: 100000

    function control(x, y) {
        var target = SwipeGesture.pressTarget(doubleTapGuard.scope, x, y)
        var item = target ? target.item : null
        return {
            item: item,
            text: item && typeof item.text === "string" ? item.text : undefined,
            checked: item && typeof item.checked === "boolean" ? item.checked : undefined,
            state: item && item.shownState !== undefined ? item.shownState : undefined
        }
    }

    function changed(before, now) {
        return now.item !== before.item || now.text !== before.text ||
            now.checked !== before.checked || now.state !== before.state
    }

    // How long the last tap's answer took to be drawn, as far as it adds
    // to the double-tap time: none for a mouse, or before the window has
    // reported a frame.
    function answerDelay(last, realClock) {
        if (!last.realClock || !realClock || !doubleTapGuard.framesReported) return 0
        var shown = doubleTapGuard.tapShownAt > 0 ? doubleTapGuard.tapShownAt : SteadyClock.now()
        return Math.min(Math.max(0, shown - last.wall), doubleTapGuard.wallLimit)
    }

    function isLoader(item) {
        return "sourceComponent" in item && "asynchronous" in item && "progress" in item
    }

    // The window's visible parts, down to partDepth levels below the scope.
    function parts() {
        var found = []
        var visit = function(item, depth) {
            var kids = item.children
            for (var i = 0; i < kids.length; ++i) {
                var kid = kids[i]
                if (!kid.visible) continue
                found.push(kid)
                // What a Loader loaded stands at the Loader's own level.
                var next = doubleTapGuard.isLoader(kid) ? depth : depth + 1
                if (next <= doubleTapGuard.partDepth) visit(kid, next)
            }
        }
        if (doubleTapGuard.scope) visit(doubleTapGuard.scope, 1)
        return found
    }

    // Whether `item` lies in a part of the window that is not one of
    // `before`: one brought up since those were taken.
    function inNewPart(item, before) {
        var chain = []
        for (var at = item; at && at !== doubleTapGuard.scope; at = at.parent) chain.unshift(at)
        if (!item || chain.length === 0 || chain[0].parent !== doubleTapGuard.scope) return false
        var depth = 1
        for (var i = 0; i < chain.length && depth <= doubleTapGuard.partDepth; ++i) {
            if (before.indexOf(chain[i]) < 0) return true
            if (!doubleTapGuard.isLoader(chain[i])) depth += 1
        }
        return false
    }

    // Whether a finger's or the pen's press was made before the last tap's
    // answer was drawn, with that tap's parts to judge it by. `gap` is the
    // event-time gap from the last tap's release; when it does not run (an
    // event clock left still), the press is dated by when it arrived.
    function beforeAnswerDrawn(last, gap, wallGap, realClock, delay) {
        if (!last || !last.realClock || !realClock || !doubleTapGuard.framesReported || !last.parts)
            return false
        if (wallGap < 0 || wallGap >= doubleTapGuard.wallLimit + delay) return false
        var madeAt = gap > 0 ? last.wall + gap : SteadyClock.now()
        return doubleTapGuard.tapShownAt === 0 || madeAt < doubleTapGuard.tapShownAt
    }

    function near(ax, ay, bx, by) {
        var dx = ax - bx
        var dy = ay - by
        return dx * dx + dy * dy <= theme.doubleTapRadius * theme.doubleTapRadius
    }

    // `realClock`: the press's event times run with the wall clock (a
    // finger or the pen, not a mouse).
    function press(x, y, time, realClock) {
        var now = doubleTapGuard.control(x, y)
        var last = doubleTapGuard.lastTap
        var gap = last ? time - last.released : -1
        var wallGap = last ? SteadyClock.now() - last.wall : -1
        var delay = last ? doubleTapGuard.answerDelay(last, realClock === true) : 0
        var undrawn = doubleTapGuard.beforeAnswerDrawn(last, gap, wallGap, realClock === true, delay)
        doubleTapGuard.swallowing = last !== null && now.item !== null && (
            (gap >= 0 && gap < doubleTapGuard.interval + delay &&
             wallGap >= 0 && wallGap < doubleTapGuard.wallLimit + delay &&
             doubleTapGuard.near(x, y, last.x, last.y) && doubleTapGuard.changed(last, now)) ||
            (undrawn && doubleTapGuard.inNewPart(now.item, last.parts)))
        // A swallowed press keeps the first tap's parts. A finger's or the
        // pen's press that counts carries them on while that tap's answer
        // is undrawn, and otherwise takes the window's parts afresh, before
        // its control has it.
        var counts = !doubleTapGuard.swallowing && realClock === true
        doubleTapGuard.pressed = {x: x, y: y, control: now, time: time, wall: SteadyClock.now(),
            realClock: realClock === true,
            parts: !counts ? null : undrawn ? last.parts : doubleTapGuard.parts(),
            carried: counts && undrawn}
        if (doubleTapGuard.swallowing) doubleTapGuard.swallowedCount += 1
    }

    function release(x, y, time) {
        var pressed = doubleTapGuard.pressed
        doubleTapGuard.pressed = null
        if (!pressed) {
            doubleTapGuard.lastTap = null
            return
        }
        if (!doubleTapGuard.near(x, y, pressed.x, pressed.y) &&
                !(doubleTapGuard.swallowing && doubleTapGuard.lastTap)) {
            // A drag is no tap. It leaves no tap behind, unless the last
            // tap's answer is still undrawn: that tap stands until it is.
            doubleTapGuard.keepLastTapOnlyIfUndrawn()
            return
        }
        // Qt tells the watcher of a release only once the control under it
        // has answered it, a screen it opened built and all. So the lift is
        // dated from the press: its wall time plus the hold the events'
        // times show.
        var lifted = Math.min(SteadyClock.now(), pressed.wall + Math.max(0, time - pressed.time))
        if (doubleTapGuard.swallowing && doubleTapGuard.lastTap) {
            // Still the first tap's choice: only the window moves on, from
            // this release or from when the first tap's answer is drawn.
            var last = doubleTapGuard.lastTap
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: lifted,
                item: last.item, text: last.text, checked: last.checked, state: last.state,
                realClock: pressed.realClock, parts: last.parts}
        } else {
            var c = pressed.control
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: lifted,
                item: c.item, text: c.text, checked: c.checked, state: c.state,
                realClock: pressed.realClock, parts: pressed.parts}
            doubleTapGuard.tapShownAt = 0
            // Every sync asked for by now was made before the answer, but a
            // tap made while the last one's answer was undrawn (it carried
            // that tap's parts) leaves that answer's frame to come, and it
            // still marks what was seen: it keeps that tap's syncs.
            if (!pressed.carried)
                doubleTapGuard.syncedBeforeTap = doubleTapGuard.syncsReported + doubleTapGuard.syncsPending
            answerSettle.restart()
        }
        doubleTapGuard.swallowing = false
    }

    function keepLastTapOnlyIfUndrawn() {
        if (doubleTapGuard.tapShownAt !== 0) doubleTapGuard.lastTap = null
        doubleTapGuard.swallowing = false
    }

    function cancel() {
        doubleTapGuard.pressed = null
        if (!doubleTapGuard.swallowing) doubleTapGuard.keepLastTapOnlyIfUndrawn()
        doubleTapGuard.swallowing = false
    }

    // The first frame synced after a tap holds whatever the tap changed.
    // `swapped`: the signal was frameSwapped rather than afterRendering.
    function frameDrawn(swapped) {
        doubleTapGuard.framesReported = true
        var sync = doubleTapGuard.syncsReported
        var seen = swapped ? doubleTapGuard.swappedSync : doubleTapGuard.renderedSync
        if (swapped) doubleTapGuard.swappedSync = sync
        else doubleTapGuard.renderedSync = sync
        // First word of a frame synced before the last tap was answered.
        if (sync > seen && sync <= doubleTapGuard.syncedBeforeTap) return
        // A finger still down now sees what it carried parts past.
        if (doubleTapGuard.pressed && doubleTapGuard.pressed.carried) {
            doubleTapGuard.pressed.parts = doubleTapGuard.parts()
            doubleTapGuard.pressed.carried = false
        }
        if (doubleTapGuard.lastTap !== null && doubleTapGuard.tapShownAt === 0)
            doubleTapGuard.tapShownAt = SteadyClock.now()
    }

    Connections {
        target: doubleTapGuard.Window.window
        function onAfterAnimating() {
            doubleTapGuard.syncsPending = Math.min(doubleTapGuard.syncsPending + 1, 2)
        }
        function onAfterSynchronizing() {
            doubleTapGuard.syncsReported += 1
            doubleTapGuard.syncsPending = Math.max(doubleTapGuard.syncsPending - 1, 0)
        }
        function onAfterRendering() { doubleTapGuard.frameDrawn(false) }
        function onFrameSwapped() { doubleTapGuard.frameDrawn(true) }
    }

    Timer {
        id: answerSettle
        interval: doubleTapGuard.drawnWithin
        onTriggered: {
            // Qt hands on a queued sync report before a timer, so one still
            // pending now was asked for and never made (a frame the loop
            // gave up on): left, it would pass over every later answer's
            // first frame.
            doubleTapGuard.syncsPending = 0
            if (doubleTapGuard.lastTap === null || doubleTapGuard.tapShownAt !== 0) return
            // A frame synced since the tap and still being drawn (by a
            // render thread) dates the answer, unless it takes past
            // wallLimit.
            var drawn = Math.max(doubleTapGuard.renderedSync, doubleTapGuard.swappedSync)
            var drawing = doubleTapGuard.framesReported &&
                doubleTapGuard.syncsReported > Math.max(doubleTapGuard.syncedBeforeTap, drawn)
            if (drawing && SteadyClock.now() - doubleTapGuard.lastTap.wall < doubleTapGuard.wallLimit) {
                answerSettle.restart()
                return
            }
            doubleTapGuard.tapShownAt = SteadyClock.now()
        }
    }

    // Takes the press it was enabled for, so nothing under it has it.
    TapHandler {
        objectName: "doubleTapGuardSwallow"
        enabled: doubleTapGuard.swallowing
        margin: doubleTapGuard.reach
        gesturePolicy: TapHandler.WithinBounds
        grabPermissions: PointerHandler.TakeOverForbidden
    }

    // A child, so Qt hands it each press before the swallower above.
    Item {
        width: 0
        height: 0

        // A PointHandler only lurks: it leaves every press unaccepted, where
        // a DragHandler up here would accept mouse presses and starve every
        // control under it.
        PointHandler {
            objectName: "doubleTapGuardWatch"
            margin: doubleTapGuard.reach
            onGrabChanged: (transition, point) => {
                var at = point.scenePosition
                if (transition === PointerDevice.GrabPassive)
                    doubleTapGuard.press(at.x, at.y, point.timestamp,
                                         !!point.device && point.device.type !== PointerDevice.Mouse)
                else if (transition === PointerDevice.UngrabPassive)
                    doubleTapGuard.release(at.x, at.y, point.timestamp)
                else if (transition === PointerDevice.CancelGrabPassive)
                    doubleTapGuard.cancel()
            }
        }
    }
}
