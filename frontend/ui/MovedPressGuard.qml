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
    // A look after every frame drawn while the guard is shown, not only
    // after the changes its owner asks about: a button coming into a row
    // moves its neighbours without moving the row (round 218).
    property bool looksEveryFrame: false
    Connections {
        target: guard.Window.window
        enabled: guard.lookDue || guard.ownTapPending || (guard.looksEveryFrame && guard.visible)
        function onAfterAnimating() {
            if (guard.lookDue || guard.looksEveryFrame) {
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

    // One watch and one swallower per finger or pen down at once: a palm
    // or thumb resting on the screen held the single watch, and a second
    // finger's press went by unjudged (round 218). A PointHandler keeps the
    // first point it took, so the next slot's watch waits until those
    // below it each hold one: it then takes the newly pressed point.
    property int heldPoints: 0
    Repeater {
        model: 3
        delegate: Item {
            id: slot
            anchors.fill: parent
            property bool voiding: false

            TapHandler {
                objectName: "movedPressGuardVoid"
                enabled: slot.voiding
                gesturePolicy: TapHandler.WithinBounds
                grabPermissions: PointerHandler.TakeOverForbidden
            }

            Item {
                anchors.fill: parent

                PointHandler {
                    id: watch
                    objectName: "movedPressGuardWatch"
                    // A watch holding a point stays on as those below it
                    // lift, or that point would go uncounted.
                    enabled: index <= guard.heldPoints || watch.active
                    onGrabChanged: (transition, point) => {
                        if (transition !== PointerDevice.GrabPassive) return
                        guard.pressStarting()
                        var at = guard.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
                        slot.voiding = guard.guarded && !!point.device &&
                            point.device.type !== PointerDevice.Mouse && guard.guards(at.x, at.y)
                        guard.voiding = slot.voiding
                        if (slot.voiding) ++guard.voidedCount
                        if (guard.tracksOwnTaps) {
                            guard.pressHeld = true
                            guard.ownTapPending = false
                        }
                    }
                    onActiveChanged: {
                        guard.heldPoints = Math.max(0, guard.heldPoints + (active ? 1 : -1))
                        if (active) return
                        slot.endPoint()
                        if (!guard.pressHeld) return
                        guard.pressHeld = guard.heldPoints > 0
                        guard.ownTapPending = true
                        ownTapTimer.restart()
                        if (guard.Window.window) guard.Window.window.update()
                    }
                }
            }

            // Its swallower lets go once this point's release has been
            // delivered: a slot above the first waits with its watch off,
            // and a swallower left on would take the next press unjudged.
            // A timer of the slot's own, not Qt.callLater, which on Qt 6.12
            // still runs once a dialog the tap closed is let go.
            Timer {
                id: endPointTimer
                interval: 0
                onTriggered: slot.voiding = false
            }
            function endPoint() { endPointTimer.restart() }
        }
    }
}
