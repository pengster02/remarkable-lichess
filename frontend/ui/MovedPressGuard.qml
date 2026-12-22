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
    Connections {
        target: guard.Window.window
        enabled: guard.lookDue
        function onAfterAnimating() {
            guard.lookDue = false
            guard.lookAfterLayout()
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
            }
        }
    }
}
