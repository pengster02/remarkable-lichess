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
// It takes no space and no press of its own: its handlers reach the whole
// window through their margin, the watcher only watches,
// and the swallower is enabled only for a press it takes. main.qml puts it
// above everything so it judges each press before any control has it.
Item {
    id: doubleTapGuard
    // What presses are judged against: the app's root.
    property Item scope: parent
    // The last tap, as {x, y, released (event time), wall (Date.now()),
    // item, text, checked, state}; null after a drag or a cancel.
    property var lastTap: null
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

    function near(ax, ay, bx, by) {
        var dx = ax - bx
        var dy = ay - by
        return dx * dx + dy * dy <= theme.doubleTapRadius * theme.doubleTapRadius
    }

    function press(x, y, time) {
        var now = doubleTapGuard.control(x, y)
        var last = doubleTapGuard.lastTap
        var gap = last ? time - last.released : -1
        var wallGap = last ? Date.now() - last.wall : -1
        doubleTapGuard.swallowing = last !== null && now.item !== null &&
            gap >= 0 && gap < doubleTapGuard.interval &&
            wallGap >= 0 && wallGap < doubleTapGuard.wallLimit &&
            doubleTapGuard.near(x, y, last.x, last.y) && doubleTapGuard.changed(last, now)
        doubleTapGuard.pressed = {x: x, y: y, control: now}
        if (doubleTapGuard.swallowing) doubleTapGuard.swallowedCount += 1
    }

    function release(x, y, time) {
        var pressed = doubleTapGuard.pressed
        doubleTapGuard.pressed = null
        if (!pressed || !doubleTapGuard.near(x, y, pressed.x, pressed.y)) {
            doubleTapGuard.lastTap = null
        } else if (doubleTapGuard.swallowing && doubleTapGuard.lastTap) {
            // Still the first tap's choice: only the window moves on.
            var last = doubleTapGuard.lastTap
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: Date.now(),
                item: last.item, text: last.text, checked: last.checked, state: last.state}
        } else {
            var c = pressed.control
            doubleTapGuard.lastTap = {x: x, y: y, released: time, wall: Date.now(),
                item: c.item, text: c.text, checked: c.checked, state: c.state}
        }
        doubleTapGuard.swallowing = false
    }

    function cancel() {
        doubleTapGuard.pressed = null
        doubleTapGuard.lastTap = null
        doubleTapGuard.swallowing = false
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
                    doubleTapGuard.press(at.x, at.y, point.timestamp)
                else if (transition === PointerDevice.UngrabPassive)
                    doubleTapGuard.release(at.x, at.y, point.timestamp)
                else if (transition === PointerDevice.CancelGrabPassive)
                    doubleTapGuard.cancel()
            }
        }
    }
}
