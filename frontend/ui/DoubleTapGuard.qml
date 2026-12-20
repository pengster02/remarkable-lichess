import QtQuick 2.15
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
// It takes no space and no press of its own: its handlers reach the whole
// window through their margin, the watcher only watches,
// and the swallower is enabled only for a press it takes. main.qml puts it
// above everything so it judges each press before any control has it.
Item {
    id: doubleTapGuard
    // What presses are judged against: the app's root.
    property Item scope: parent
    // The last tap, as {x, y, released (event time), wall (Date.now() when
    // the finger lifted), item, text, checked, state, realClock (event
    // times run with the wall clock)}; null after a drag or a cancel.
    property var lastTap: null
    // When the window first drew a frame after the last tap, 0 until then.
    property real tapShownAt: 0
    // A tap that changes nothing on screen brings no frame. Once the app
    // has been free this long after answering it, its answer counts as
    // drawn, so a later, unrelated frame cannot stretch the window.
    readonly property int drawnWithin: 250
    // Whether the window reports its drawn frames at all.
    property bool framesReported: false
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
        var shown = doubleTapGuard.tapShownAt > 0 ? doubleTapGuard.tapShownAt : Date.now()
        return Math.min(Math.max(0, shown - last.wall), doubleTapGuard.wallLimit)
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
        var wallGap = last ? Date.now() - last.wall : -1
        var delay = last ? doubleTapGuard.answerDelay(last, realClock === true) : 0
        doubleTapGuard.swallowing = last !== null && now.item !== null &&
            gap >= 0 && gap < doubleTapGuard.interval + delay &&
            wallGap >= 0 && wallGap < doubleTapGuard.wallLimit + delay &&
            doubleTapGuard.near(x, y, last.x, last.y) && doubleTapGuard.changed(last, now)
        doubleTapGuard.pressed = {x: x, y: y, control: now, time: time, wall: Date.now(),
            realClock: realClock === true}
        if (doubleTapGuard.swallowing) doubleTapGuard.swallowedCount += 1
    }

    function release(x, y, time) {
        var pressed = doubleTapGuard.pressed
        doubleTapGuard.pressed = null
        if (!pressed || !doubleTapGuard.near(x, y, pressed.x, pressed.y)) {
            doubleTapGuard.lastTap = null
            return
        }
        // Qt tells the watcher of a release only once the control under it
        // has answered it, a screen it opened built and all. So the lift is
        // dated from the press: its wall time plus the hold the events'
        // times show.
        var lifted = Math.min(Date.now(), pressed.wall + Math.max(0, time - pressed.time))
        if (doubleTapGuard.swallowing && doubleTapGuard.lastTap) {
            // Still the first tap's choice: only the window moves on, from
            // this release or from when the first tap's answer is drawn.
            var last = doubleTapGuard.lastTap
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: lifted,
                item: last.item, text: last.text, checked: last.checked, state: last.state,
                realClock: pressed.realClock}
        } else {
            var c = pressed.control
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: lifted,
                item: c.item, text: c.text, checked: c.checked, state: c.state,
                realClock: pressed.realClock}
            doubleTapGuard.tapShownAt = 0
            answerSettle.restart()
        }
        doubleTapGuard.swallowing = false
    }

    function cancel() {
        doubleTapGuard.pressed = null
        doubleTapGuard.lastTap = null
        doubleTapGuard.swallowing = false
    }

    // The first frame after a tap holds whatever the tap changed.
    function frameDrawn() {
        doubleTapGuard.framesReported = true
        if (doubleTapGuard.lastTap !== null && doubleTapGuard.tapShownAt === 0)
            doubleTapGuard.tapShownAt = Date.now()
    }

    Connections {
        target: doubleTapGuard.Window.window
        function onAfterRendering() { doubleTapGuard.frameDrawn() }
        function onFrameSwapped() { doubleTapGuard.frameDrawn() }
    }

    Timer {
        id: answerSettle
        interval: doubleTapGuard.drawnWithin
        onTriggered: {
            if (doubleTapGuard.lastTap !== null && doubleTapGuard.tapShownAt === 0)
                doubleTapGuard.tapShownAt = Date.now()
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
