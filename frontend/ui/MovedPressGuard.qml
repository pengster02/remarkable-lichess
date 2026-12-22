import QtQuick 2.15

// Voids a finger's or the pen's press that lands in one of `rects` (in this
// item's coordinates) while `guarded`: a place where a control has just moved
// to, or appeared, without the reader turning a page, so the panel may still
// show what stood there before. A mouse press is let through, as on Home's
// cards (FingerPressWatch): the tablet has none.
// Built like DoubleTapGuard's swallower: the child's PointHandler sees each
// press first and decides, and then this item's TapHandler takes the press, so
// nothing under it has it.
Item {
    id: guard
    property bool guarded: false
    property var rects: []
    property bool voiding: false
    property int voidedCount: 0
    // At each press, before it is judged: the screen looks first at what its
    // last layout moved, as its own look waits its turn behind the press.
    signal pressStarting()
    // Set by the screen when something may have moved: lookDue is signalled
    // once the next frame's layout has run (afterAnimating), so the screen
    // reads where rows settled, not a column still to be laid out. A look
    // queued with Qt.callLater ran first, read the Sign out row without the
    // Cancel its arming had just added, and guarded Cancel (round 216).
    property bool lookDue: false
    signal lookAfterLayout()
    // For a screen that tells the reader's own changes from others' (a
    // dialog: arming Resign adds Keep playing under it, an answer from
    // Lichess adds rows above it): whether what the next look sees may be
    // the reader's own doing. Its controls and page swipes act when the
    // finger is let go, and that change is laid out in the next frame, so
    // only a look from the release to the end of that frame counts; the
    // release asks for that frame, so a tap that changed nothing leaves no
    // mark. While the finger is down nothing the reader does moves a row
    // (round 217).
    property bool tracksOwnTaps: false
    property bool pressHeld: false
    property bool ownTapPending: false
    readonly property bool ownTap: guard.ownTapPending
    Timer {
        id: ownTapTimer
        // Only if no frame comes (a hidden window).
        interval: 1000
        onTriggered: guard.ownTapPending = false
    }
    Connections {
        target: guard.Window.window
        enabled: guard.lookDue || guard.ownTapPending
        function onAfterAnimating() {
            if (guard.lookDue) {
                guard.lookDue = false
                guard.lookAfterLayout()
            }
            guard.ownTapPending = false
        }
    }

    function guards(x, y) {
        for (var i = 0; i < guard.rects.length; ++i) {
            var r = guard.rects[i]
            if (x >= r.x && x <= r.x + r.width && y >= r.y && y <= r.y + r.height) return true
        }
        return false
    }

    TapHandler {
        objectName: "movedPressGuardVoid"
        enabled: guard.voiding
        gesturePolicy: TapHandler.WithinBounds
        grabPermissions: PointerHandler.TakeOverForbidden
    }

    Item {
        anchors.fill: parent

        PointHandler {
            objectName: "movedPressGuardWatch"
            onGrabChanged: (transition, point) => {
                if (transition !== PointerDevice.GrabPassive) return
                guard.pressStarting()
                var at = guard.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
                guard.voiding = guard.guarded && !!point.device &&
                    point.device.type !== PointerDevice.Mouse && guard.guards(at.x, at.y)
                if (guard.voiding) ++guard.voidedCount
                if (guard.tracksOwnTaps) {
                    guard.pressHeld = true
                    guard.ownTapPending = false
                }
            }
            onActiveChanged: {
                if (active || !guard.pressHeld) return
                guard.pressHeld = false
                guard.ownTapPending = true
                ownTapTimer.restart()
                if (guard.Window.window) guard.Window.window.update()
            }
        }
    }
}
