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

    // One watch per finger or pen down at once, and a swallower for each
    // press judged: a palm or thumb resting on the screen held a single
    // watch, and a second finger's press went by unjudged (round 218).
    // The watches share one item and declare nothing of their own, so Qt
    // gives each new point to one of them, two landing in one touch event
    // included: a PointHandler passes over a press that a sibling of its own
    // type has taken. Watches in items of their own all took the same point,
    // and of two landing at once the second went by unjudged; so did they
    // in one item while each declared a property, which makes a type of its
    // own (round 220).
    // A point is held from its watch's passive grab to the end of that
    // grab, not by the watch's `active`: an event from another device (a
    // mouse's here, perhaps the pen's while a palm rests) turns a
    // PointHandler inactive with its finger still down. Such a point,
    // numbered like a held one (Qt numbers each device's points from 0), is
    // taken by the watch holding that number or by a free one, never both,
    // and judged where it lands.
    property int heldPoints: 0
    property var watchGrabs: [0, 0, 0]
    function watchGrab(i, transition, point) {
        if (transition === PointerDevice.GrabPassive) {
            ++guard.watchGrabs[i]
            ++guard.heldPoints
            guard.pressStarting()
            var at = guard.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
            var voids = guard.guarded && !!point.device &&
                point.device.type !== PointerDevice.Mouse && guard.guards(at.x, at.y)
            guard.voiding = voids
            if (voids) {
                ++guard.voidedCount
                guard.swallowAt(at)
            }
            if (guard.tracksOwnTaps) {
                guard.pressHeld = true
                guard.ownTapPending = false
            }
        } else if (transition === PointerDevice.UngrabPassive ||
                   transition === PointerDevice.CancelGrabPassive ||
                   transition === PointerDevice.OverrideGrabPassive) {
            if (guard.watchGrabs[i] <= 0) return
            --guard.watchGrabs[i]
            --guard.heldPoints
            // The grab ends once the release has been delivered, the
            // control's click included: a press landing in the same touch
            // event, judged before it, no longer clears the mark of the
            // reader's own tap (round 220).
            if (!guard.pressHeld) return
            guard.pressHeld = guard.heldPoints > 0
            guard.ownTapPending = true
            ownTapTimer.restart()
            if (guard.Window.window) guard.Window.window.update()
        }
    }

    // A swallower takes the first press it finds in its bounds, so one is
    // armed for each press judged and shrunk around that press, as its
    // watch decides (it fills the guard until then, so the press reaches
    // it): it takes that press alone, and keeps it wherever the finger
    // goes. A finger landing beside it at once, or later, is not its own:
    // one filling the guard took the next press anywhere, unjudged, once Qt
    // had made it let go of a press as a second finger landed (round 220).
    function swallowAt(at) {
        for (var i = 0; i < swallowers.count; ++i) {
            var s = swallowers.itemAt(i)
            if (s && !s.armed) {
                s.box = Qt.rect(at.x - 1, at.y - 1, 2, 2)
                s.armed = true
                disarmTimer.restart()
                return
            }
        }
    }
    // One armed for a press it did not take lets go once the touch event
    // has been delivered; a timer, not Qt.callLater, which on Qt 6.12
    // still runs once a dialog the tap closed is let go. One that took its
    // press lets go as that press ends (below).
    Timer {
        id: disarmTimer
        interval: 0
        onTriggered: {
            for (var i = 0; i < swallowers.count; ++i) {
                var s = swallowers.itemAt(i)
                if (s && s.armed && !s.holding) s.armed = false
            }
        }
    }
    Repeater {
        id: swallowers
        model: 3
        delegate: Item {
            id: swallower
            property bool armed: false
            property rect box
            readonly property bool holding: swallow.pressed
            x: armed ? box.x : 0
            y: armed ? box.y : 0
            width: armed ? box.width : guard.width
            height: armed ? box.height : guard.height
            TapHandler {
                id: swallow
                objectName: "movedPressGuardVoid"
                enabled: swallower.armed
                gesturePolicy: TapHandler.ReleaseWithinBounds
                grabPermissions: PointerHandler.TakeOverForbidden
                // Free again at once: Qt delivers taps queued while the
                // screen was busy one after another, before any timer
                // runs, and with each swallower still armed for a press
                // already over, a press judged in that run found none
                // free and went to what had moved there (round 220).
                onPressedChanged: if (!pressed) swallower.armed = false
            }
        }
    }

    // Above the swallowers, so each press is judged before one takes it.
    Item {
        anchors.fill: parent
        PointHandler {
            objectName: "movedPressGuardWatch"
            onGrabChanged: (transition, point) => guard.watchGrab(0, transition, point)
        }
        PointHandler {
            objectName: "movedPressGuardWatch"
            onGrabChanged: (transition, point) => guard.watchGrab(1, transition, point)
        }
        PointHandler {
            objectName: "movedPressGuardWatch"
            onGrabChanged: (transition, point) => guard.watchGrab(2, transition, point)
        }
    }
}
