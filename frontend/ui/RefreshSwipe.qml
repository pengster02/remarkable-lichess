import QtQuick 2.15
import "SwipeGesture.js" as SwipeGesture

// KOReader's short_diagonal_swipe = full_refresh: a diagonal swipe asks for
// the window's manual refresh (main.qml's refreshWindow). Gesture-only, so
// the same refresh stays visible as "Refresh screen" in the live Actions and
// in Review options.
//
// Judged once, on release, like the pagers' page swipes (SwipeGesture.js):
// at least theme.swipeMinDistance on both axes and neither more than
// theme.swipeDirectionRatio times the other, so it never reads as a page
// swipe. It only watches: it never takes a press from a control, and a
// release on the control the press landed on stays that control's tap. A
// press on a board (a drag there is a move) or a text field never counts.
//
// main.qml places it under everything, inset by theme.swipeEdgeMargin, so it
// neither sees nor takes presses in the band AppLoad and the system keep
// along the screen's edges.
Item {
    id: refreshSwipe
    // What presses are judged against: the app's root.
    property Item scope: parent
    signal triggered()

    property bool armed: false
    property Item pressedControl: null

    Theme { id: theme }

    function begin(x, y) {
        var target = SwipeGesture.pressTarget(refreshSwipe.scope, x, y)
        refreshSwipe.armed = !(target && target.kind === "exempt") &&
            !SwipeGesture.inEdgeBand(SwipeGesture.sceneRoot(refreshSwipe), x, y, theme.swipeEdgeMargin)
        refreshSwipe.pressedControl = target && target.kind === "input" ? target.item : null
    }

    // Returns true when the release asked for a refresh.
    function finish(dx, dy, releaseX, releaseY) {
        var armed = refreshSwipe.armed
        var control = refreshSwipe.pressedControl
        refreshSwipe.armed = false
        refreshSwipe.pressedControl = null
        if (!armed || !SwipeGesture.isDiagonalSwipe(dx, dy, theme.swipeMinDistance, theme.swipeDirectionRatio))
            return false
        if (control && control.visible && control.enabled &&
                control.contains(control.mapFromItem(null, releaseX, releaseY))) return false
        refreshSwipe.triggered()
        return true
    }

    DragHandler {
        objectName: "refreshSwipeHandler"
        // Nothing follows the finger, and no axis can activate it: it only
        // watches each press to its release.
        target: null
        xAxis.enabled: false
        yAxis.enabled: false
        onGrabChanged: (transition, point) => {
            var press = point.scenePressPosition
            var at = point.scenePosition
            if (transition === PointerDevice.GrabPassive) {
                refreshSwipe.begin(press.x, press.y)
            } else if (transition === PointerDevice.UngrabPassive) {
                refreshSwipe.finish(at.x - press.x, at.y - press.y, at.x, at.y)
            } else if (transition === PointerDevice.CancelGrabPassive) {
                refreshSwipe.armed = false
                refreshSwipe.pressedControl = null
            }
        }
    }
}
