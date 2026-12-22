import QtQuick 2.15

// Whether the press its control is taking came from a finger or the pen,
// rather than a mouse. A PointHandler only lurks: it takes a passive grab
// and leaves the press to the control, and Qt hands an item's handlers each
// press before the item itself, so the control's onPressed reads this
// press's answer. The pen's press reaches it as the pen even where Qt makes
// a mouse event of it (see DoubleTapGuard).
PointHandler {
    property bool byFingerOrPen: false
    onGrabChanged: (transition, point) => {
        if (transition === PointerDevice.GrabPassive)
            byFingerOrPen = !!point.device && point.device.type !== PointerDevice.Mouse
    }
}
