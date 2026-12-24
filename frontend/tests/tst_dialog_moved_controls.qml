import QtQuick 2.15
import QtTest 1.2
import "../ui"

// What AppDialog.noteRowMoves judges beside whole rows (round 218): a
// button coming into a row of buttons moves its neighbours sideways while
// the row keeps its place; a press can come before the frame that lays out
// the change; a thumb or palm resting on the screen holds one finger while
// another taps; and a dialog shown again with `visible` is a new card.
TestCase {
    id: host
    name: "DialogMovedControls"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property int tappedA: 0
    property int tappedB: 0
    property int tappedNew: 0
    property int tappedMid: 0
    property int tappedRight: 0
    property bool showNew: false
    property bool showMid: false
    property var dialog

    Component {
        id: dialogComponent
        AppDialog {
            anchors.fill: parent
            title: "Rows"
            visible: false
            // The panel's top stays put as rows come, as on Game actions.
            verticalAlignment: Qt.AlignTop
            AppButton { objectName: "newRow"; width: parent.width; text: "New"; visible: host.showNew; onClicked: host.tappedNew++ }
            AppButton { objectName: "rowA"; width: parent.width; text: "A"; onClicked: host.tappedA++ }
            Row {
                id: pair
                width: parent.width
                spacing: 8
                readonly property int columns: midButton.visible ? 3 : 2
                readonly property real cellWidth: (width - (columns - 1) * spacing) / columns
                AppButton { objectName: "left"; width: pair.cellWidth; text: "Left" }
                AppButton { id: midButton; objectName: "mid"; width: pair.cellWidth; text: "Accept"; visible: host.showMid; onClicked: host.tappedMid++ }
                AppButton { objectName: "right"; width: pair.cellWidth; text: "Right"; onClicked: host.tappedRight++ }
            }
            AppButton { objectName: "rowB"; width: parent.width; text: "B"; onClicked: host.tappedB++ }
        }
    }

    function init() {
        tappedA = 0; tappedB = 0; tappedNew = 0; tappedMid = 0; tappedRight = 0
        showNew = false; showMid = false
        dialog = createTemporaryObject(dialogComponent, host)
        verify(dialog)
        dialog.visible = true
        wait(200)
        verify(!dialog.moveGuarded, "showing the dialog moves nothing under the reader")
    }

    function item(name) {
        var found = findChild(dialog, name)
        verify(found && found.visible, name)
        return found
    }

    function centre(target) { return target.mapToItem(host, target.width / 2, target.height / 2) }

    function fingerTap(at) {
        var touch = touchEvent(host)
        touch.press(0, host, at.x, at.y).commit()
        touch.release(0, host, at.x, at.y).commit()
        wait(20)
    }

    function guardEnds() {
        tryVerify(function() { return !dialog.moveGuarded }, 3000)
    }

    function test_aButtonComingIntoARowHoldsBackWhatItMoved() {
        var right = item("right")
        var aimed = right.mapToItem(host, right.width * 0.2, right.height / 2)
        showMid = true
        wait(50)
        var mid = item("mid")
        verify(mid.contains(mid.mapFromItem(host, aimed.x, aimed.y)), "Accept came under the finger aimed at Right")
        verify(dialog.moveGuarded)
        fingerTap(aimed)
        compare(tappedMid, 0, "a finger aimed at Right took Accept")
        compare(tappedRight, 0)
        fingerTap(centre(item("rowA")))
        compare(tappedA, 1, "a row the change left alone answers at once")
        guardEnds()
        wait(400)
        fingerTap(centre(mid))
        compare(tappedMid, 1, "Accept answers once the moment is over")
    }

    function test_aPressBeforeTheChangeIsLaidOutIsHeldBack() {
        var aimedAtA = centre(item("rowA"))
        showNew = true
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        var newRow = item("newRow")
        verify(newRow.contains(newRow.mapFromItem(host, aimedAtA.x, aimedAtA.y)), "New came to where A stood")
        compare(tappedNew, 0, "a press before the layout took New")
        compare(tappedA, 0, "nor A, which had moved away")
        verify(dialog.moveGuarded)
    }

    function test_aSecondFingerOnWhatMovedIsJudged() {
        var aimedAtA = centre(item("rowA"))
        var rest = centre(findChild(dialog, "dialogTitle"))
        var touch = touchEvent(host)
        touch.press(0, host, rest.x, rest.y).commit()
        wait(30)
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        touch.stationary(0).press(1, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.stationary(0).release(1, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(0, host, rest.x, rest.y).commit()
        wait(30)
        compare(tappedNew, 0, "the second finger took New")
    }

    // A thumb and a palm down at once: the third point is judged too.
    function test_aThirdPointOnWhatMovedIsJudged() {
        var aimedAtA = centre(item("rowA"))
        var title = findChild(dialog, "dialogTitle")
        var thumb = title.mapToItem(host, 10, title.height / 2)
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var touch = touchEvent(host)
        touch.press(0, host, thumb.x, thumb.y).commit()
        wait(20)
        touch.stationary(0).press(1, host, palm.x, palm.y).commit()
        wait(20)
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        touch.stationary(0).stationary(1).press(2, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.stationary(0).stationary(1).release(2, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(0, host, thumb.x, thumb.y).release(1, host, palm.x, palm.y).commit()
        wait(30)
        compare(tappedNew, 0, "the third point took New")
        guardEnds()
        wait(400)
        fingerTap(centre(item("newRow")))
        compare(tappedNew, 1, "with every finger lifted, New answers once the moment is over")
    }

    // The first finger lifts while another stays down: the next press is
    // judged all the same.
    function test_aPressAfterTheFirstFingerLiftedIsJudged() {
        var aimedAtA = centre(item("rowA"))
        var title = findChild(dialog, "dialogTitle")
        var thumb = title.mapToItem(host, 10, title.height / 2)
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var touch = touchEvent(host)
        touch.press(0, host, thumb.x, thumb.y).commit()
        wait(20)
        touch.stationary(0).press(1, host, palm.x, palm.y).commit()
        wait(20)
        touch.release(0, host, thumb.x, thumb.y).stationary(1).commit()
        wait(20)
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        touch.stationary(1).press(2, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.stationary(1).release(2, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(1, host, palm.x, palm.y).commit()
        wait(30)
        compare(tappedNew, 0, "the press after the first finger lifted took New")
    }

    function test_aDialogShownAgainOnlyTakesNote() {
        dialog.visible = false
        wait(50)
        showNew = true
        wait(50)
        dialog.visible = true
        wait(100)
        verify(!dialog.moveGuarded, "a dialog shown again is a new card")
        fingerTap(centre(item("rowA")))
        compare(tappedA, 1)
    }

    // Two resting fingers lift before the third, pressed on B, lets go:
    // that is still the reader's tap, so what it changes is the reader's
    // own and holds nothing back. The third point's watch stays on as
    // those below it lift (round 218).
    function test_aTapEndingAfterTheRestingFingersLiftIsTheReaders() {
        var title = findChild(dialog, "dialogTitle")
        var thumb = title.mapToItem(host, 10, title.height / 2)
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var onB = centre(item("rowB"))
        var addNew = function() { host.showNew = true }
        item("rowB").clicked.connect(addNew)
        var touch = touchEvent(host)
        touch.press(0, host, thumb.x, thumb.y).commit()
        wait(20)
        touch.stationary(0).press(1, host, palm.x, palm.y).commit()
        wait(20)
        touch.stationary(0).stationary(1).press(2, host, onB.x, onB.y).commit()
        wait(20)
        touch.release(0, host, thumb.x, thumb.y).release(1, host, palm.x, palm.y).stationary(2).commit()
        wait(100)
        touch.release(2, host, onB.x, onB.y).commit()
        wait(100)
        item("rowB").clicked.disconnect(addNew)
        compare(tappedB, 1, "B took the third point's tap")
        verify(showNew)
        verify(!dialog.moveGuarded, "what the reader's own tap moved is not held back")
    }

    // A thumb lands where A stood as an answer brings New there, so its
    // press is swallowed, and it stays down. A second finger landing makes
    // Qt's TapHandler let go of the thumb's press; the swallower stayed on
    // and took every later press, wherever it landed, until the thumb
    // lifted (round 220).
    function test_aRestingSwallowedThumbLetsLaterTapsThrough() {
        var aimed = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var touch = touchEvent(host)
        touch.press(0, host, aimed.x, aimed.y).commit()
        wait(30)
        guardEnds()
        wait(100)
        var onB = centre(item("rowB"))
        for (var i = 1; i <= 3; ++i) {
            touch.stationary(0).press(1, host, onB.x, onB.y).commit()
            wait(30)
            touch.stationary(0).release(1, host, onB.x, onB.y).commit()
            wait(100)
            compare(tappedB, i, "tap " + i + " on B, with nothing held back")
        }
        touch.release(0, host, aimed.x, aimed.y).commit()
        wait(50)
        compare(tappedNew, 0, "the swallowed thumb took nothing")
        compare(tappedA, 0)
    }

    // The same swallowed thumb, then a palm resting on the title: the
    // first tap of a third finger on B goes through (round 220).
    function test_aSwallowedThumbAndARestingPalmLetATapThrough() {
        var aimed = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var title = findChild(dialog, "dialogTitle")
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var touch = touchEvent(host)
        touch.press(0, host, aimed.x, aimed.y).commit()
        wait(30)
        touch.stationary(0).press(1, host, palm.x, palm.y).commit()
        wait(30)
        guardEnds()
        wait(100)
        var onB = centre(item("rowB"))
        touch.stationary(0).stationary(1).press(2, host, onB.x, onB.y).commit()
        wait(30)
        touch.stationary(0).stationary(1).release(2, host, onB.x, onB.y).commit()
        wait(100)
        var tapped = tappedB
        touch.release(0, host, aimed.x, aimed.y).release(1, host, palm.x, palm.y).commit()
        wait(50)
        compare(tapped, 1, "the third finger's tap on B went through")
        compare(tappedNew, 0)
    }

    // Three fingers down and the first two lifted: with only the third
    // slot holding a point, both free watches below it took the next
    // finger, and a later finger aimed at A as an answer brought New there
    // went by unjudged (round 220). Only the lowest free watch waits.
    function test_aFingerAfterTheLowerOnesLiftedIsTakenOnce() {
        var guard = findChild(dialog, "dialogMovedPressGuard")
        var title = findChild(dialog, "dialogTitle")
        var p0 = title.mapToItem(host, 10, title.height / 2)
        var p1 = title.mapToItem(host, title.width - 10, title.height / 2)
        var p2 = title.mapToItem(host, title.width / 2, title.height / 2)
        var p3 = title.mapToItem(host, title.width / 4, title.height / 2)
        var aimedAtA = centre(item("rowA"))
        var touch = touchEvent(host)
        touch.press(0, host, p0.x, p0.y).commit()
        wait(20)
        touch.stationary(0).press(1, host, p1.x, p1.y).commit()
        wait(20)
        touch.stationary(0).stationary(1).press(2, host, p2.x, p2.y).commit()
        wait(20)
        touch.release(0, host, p0.x, p0.y).release(1, host, p1.x, p1.y).stationary(2).commit()
        wait(50)
        touch.stationary(2).press(3, host, p3.x, p3.y).commit()
        wait(50)
        compare(guard.heldPoints, 2, "points counted with two fingers down")
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        touch.stationary(2).stationary(3).press(4, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.stationary(2).stationary(3).release(4, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(2, host, p2.x, p2.y).release(3, host, p3.x, p3.y).commit()
        wait(30)
        compare(tappedNew, 0, "a finger aimed at A took nothing that moved there")
        compare(guard.heldPoints, 0)
    }

    // A thumb rests, a finger taps B (adding New), the thumb lifts, and
    // the finger lets go in the same touch event as a palm lands: the
    // palm's press, judged before B's click ran, cleared the mark of the
    // reader's own tap, and New was held back (round 220).
    function test_aTapLiftedAsAPalmLandsIsTheReaders() {
        var title = findChild(dialog, "dialogTitle")
        var thumb = title.mapToItem(host, 10, title.height / 2)
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var onB = centre(item("rowB"))
        var addNew = function() { host.showNew = true }
        item("rowB").clicked.connect(addNew)
        var touch = touchEvent(host)
        touch.press(0, host, thumb.x, thumb.y).commit()
        wait(20)
        touch.stationary(0).press(1, host, onB.x, onB.y).commit()
        wait(20)
        touch.release(0, host, thumb.x, thumb.y).stationary(1).commit()
        wait(50)
        touch.release(1, host, onB.x, onB.y).press(2, host, palm.x, palm.y).commit()
        wait(100)
        item("rowB").clicked.disconnect(addNew)
        compare(tappedB, 1)
        verify(showNew)
        verify(!dialog.moveGuarded, "what the reader's own tap moved is not held back")
        touch.release(2, host, palm.x, palm.y).commit()
        wait(30)
        fingerTap(centre(item("rowA")))
        compare(tappedA, 1, "A, moved by the reader's own tap, takes a finger tap")
    }

    // Another device's press and release while a finger is down on B (a
    // mouse here; on the tablet perhaps the pen while a palm rests) turned
    // the finger's watch inactive: the finger went uncounted, and when it
    // let go its own change to the dialog was held back (round 220).
    function test_anotherDevicesTapLeavesAFingerCounted() {
        var guard = findChild(dialog, "dialogMovedPressGuard")
        var title = findChild(dialog, "dialogTitle")
        var onB = centre(item("rowB"))
        var addNew = function() { host.showNew = true }
        item("rowB").clicked.connect(addNew)
        var touch = touchEvent(host)
        touch.press(0, host, onB.x, onB.y).commit()
        wait(30)
        var elsewhere = title.mapToItem(host, title.width - 10, title.height / 2)
        mousePress(host, elsewhere.x, elsewhere.y)
        wait(20)
        mouseRelease(host, elsewhere.x, elsewhere.y)
        wait(50)
        compare(guard.heldPoints, 1, "the finger still down is counted")
        touch.release(0, host, onB.x, onB.y).commit()
        wait(100)
        item("rowB").clicked.disconnect(addNew)
        compare(tappedB, 1)
        verify(showNew)
        verify(!dialog.moveGuarded, "the reader's own tap on B is not judged foreign")
        compare(guard.heldPoints, 0)
    }

    // Two fingers landing in one touch event, the one on B listed first:
    // only the first point of an event was judged, so the finger aimed at
    // Right as Accept came into its row went by unjudged and took Right
    // (round 220). Each is judged, and B's tap goes through.
    function test_twoFingersLandingAtOnceAreEachJudged() {
        var right = centre(item("right"))
        var onB = centre(item("rowB"))
        showMid = true
        wait(50)
        verify(dialog.moveGuarded)
        var touch = touchEvent(host)
        touch.press(0, host, onB.x, onB.y).press(1, host, right.x, right.y).commit()
        wait(30)
        touch.release(0, host, onB.x, onB.y).release(1, host, right.x, right.y).commit()
        wait(50)
        compare(tappedRight, 0, "the finger aimed at Right, listed second, took Right")
        compare(tappedMid, 0)
        compare(tappedB, 1, "the finger on B, which nothing moved, tapped B")
    }

    // A palm on the title and a finger aimed at A landing in the same
    // touch event as an answer brings New there: the finger, listed after
    // the palm, took New, and the guard counted one point down (round 220).
    function test_aPalmAndAFingerLandingAtOnceAreBothTaken() {
        var guard = findChild(dialog, "dialogMovedPressGuard")
        var title = findChild(dialog, "dialogTitle")
        var palm = title.mapToItem(host, title.width - 10, title.height / 2)
        var aimedAtA = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var touch = touchEvent(host)
        touch.press(0, host, palm.x, palm.y).press(1, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        compare(guard.heldPoints, 2, "both points counted")
        touch.stationary(0).release(1, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.release(0, host, palm.x, palm.y).commit()
        wait(30)
        compare(tappedNew, 0, "the finger aimed at A took New")
        compare(guard.heldPoints, 0)
    }

    // A finger whose press was swallowed rests where A stood, and once the
    // moment has passed another device presses B (a mouse here; on the
    // tablet the pen while a palm rests). Numbered like the finger, its
    // press was kept swallowed and B's first tap was lost (round 220).
    function test_anotherDevicesPressBesideASwallowedFingerGoesThrough() {
        var aimedAtA = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        guardEnds()
        wait(100)
        var onB = centre(item("rowB"))
        mouseClick(host, onB.x, onB.y)
        wait(50)
        compare(tappedB, 1, "the first click on B went through")
        touch.release(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(50)
        compare(tappedNew, 0, "the swallowed finger took nothing")
        mouseClick(host, onB.x, onB.y)
        compare(tappedB, 2)
    }

    // The swallower takes a press only around the finger now: the finger
    // sliding onto B and letting go there takes nothing, and B answers the
    // next tap.
    function test_aSwallowedPressSlidOntoAControlTakesNothing() {
        var aimedAtA = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var onB = centre(item("rowB"))
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(20)
        for (var i = 1; i <= 8; ++i) {
            var y = aimedAtA.y + (onB.y - aimedAtA.y) * i / 8
            touch.move(0, host, onB.x, y).commit()
            wait(20)
        }
        touch.release(0, host, onB.x, onB.y).commit()
        wait(50)
        compare(tappedNew, 0)
        compare(tappedB, 0, "a swallowed press let go over B took B")
        guardEnds()
        wait(100)
        fingerTap(centre(item("rowB")))
        compare(tappedB, 1, "B answers the next tap")
    }

    // The mark of the reader's own tap lasts to the end of the next frame,
    // or a second where no frame comes, and nothing sets it again: an answer
    // from Lichess landing well after a tap that changed nothing still holds
    // back what it moved (round 251).
    function test_anAnswerLongAfterATapIsNotTheReaders() {
        var guard = findChild(dialog, "dialogMovedPressGuard")
        fingerTap(centre(item("rowB")))
        compare(tappedB, 1)
        wait(1300)
        verify(!guard.ownTap, "the tap's mark came back after a second")
        var aimedAtA = centre(item("rowA"))
        showNew = true
        wait(50)
        verify(dialog.moveGuarded, "an answer after the tap moved nothing under the reader")
        fingerTap(aimedAtA)
        compare(tappedNew, 0, "a finger aimed at A took New")
        compare(tappedA, 0)
    }

    // Three fingers come down one after another, each where an answer has
    // just moved something (New where A stood, A where the pair stood, Right
    // where B stood), and stay down: each press is swallowed by a swallower
    // of its own, and none of them taps (round 251).
    function test_threeFingersHeldOnWhatMovedTakeNothing() {
        var aimedAtA = centre(item("rowA"))
        var right = item("right")
        var aimedAtPair = right.mapToItem(host, right.width / 2, right.height / 2)
        var rowB = item("rowB")
        var aimedAtB = rowB.mapToItem(host, rowB.width * 0.75, rowB.height / 2)
        showNew = true
        wait(50)
        verify(dialog.moveGuarded)
        var newRow = item("newRow")
        var rowA = item("rowA")
        verify(newRow.contains(newRow.mapFromItem(host, aimedAtA.x, aimedAtA.y)), "New came to where A stood")
        verify(rowA.contains(rowA.mapFromItem(host, aimedAtPair.x, aimedAtPair.y)), "A came to where the pair stood")
        verify(right.contains(right.mapFromItem(host, aimedAtB.x, aimedAtB.y)), "Right came to where B stood")
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtA.x, aimedAtA.y).commit()
        wait(30)
        touch.stationary(0).press(1, host, aimedAtPair.x, aimedAtPair.y).commit()
        wait(30)
        touch.stationary(0).stationary(1).press(2, host, aimedAtB.x, aimedAtB.y).commit()
        wait(30)
        touch.release(0, host, aimedAtA.x, aimedAtA.y).stationary(1).stationary(2).commit()
        wait(30)
        touch.release(1, host, aimedAtPair.x, aimedAtPair.y).stationary(2).commit()
        wait(30)
        touch.release(2, host, aimedAtB.x, aimedAtB.y).commit()
        wait(50)
        compare(tappedNew, 0, "the first finger took New")
        compare(tappedA, 0, "the second finger took A")
        compare(tappedRight, 0, "the third finger took Right")
        guardEnds()
        wait(100)
        fingerTap(centre(item("rowB")))
        compare(tappedB, 1, "B answers once the moment is over")
    }

    // A finger beside what moved, while the moment lasts, is judged without
    // a script error, and its tap goes through (round 251).
    function test_aTapBesideWhatMovedIsJudgedCleanly() {
        failOnWarning(/TypeError|ReferenceError/)
        showMid = true
        wait(50)
        verify(dialog.moveGuarded)
        fingerTap(centre(item("rowA")))
        compare(tappedA, 1, "A, which nothing moved, did not answer")
        fingerTap(centre(item("rowB")))
        compare(tappedB, 1, "B, which nothing moved, did not answer")
    }

    // Controls inside a row that are touch areas rather than buttons (a
    // tile's MouseArea in its frame, as in a choice grid or the Moves list)
    // count as the row's controls too: one widening moves the next sideways
    // while the row keeps its place, and a finger aimed at the next takes
    // nothing for a moment (round 252).
    property real firstCellWidth: 200
    property int tappedFirstCell: 0
    property int tappedSecondCell: 0
    Component {
        id: cellsDialogComponent
        AppDialog {
            anchors.fill: parent
            title: "Cells"
            visible: false
            verticalAlignment: Qt.AlignTop
            AppButton { width: parent.width; text: "Top" }
            Row {
                width: parent.width
                height: 120
                Item {
                    width: host.firstCellWidth
                    height: 120
                    MouseArea { objectName: "firstCell"; anchors.fill: parent; onClicked: host.tappedFirstCell++ }
                }
                Item {
                    width: 200
                    height: 120
                    Item {
                        anchors.fill: parent
                        MouseArea { objectName: "secondCell"; anchors.fill: parent; onClicked: host.tappedSecondCell++ }
                    }
                }
            }
        }
    }

    function test_aTouchAreaMovedSidewaysInARowIsHeldBack() {
        dialog.visible = false
        firstCellWidth = 200
        tappedFirstCell = 0
        tappedSecondCell = 0
        var cells = createTemporaryObject(cellsDialogComponent, host)
        verify(cells)
        cells.visible = true
        wait(200)
        verify(!cells.moveGuarded)
        var second = findChild(cells, "secondCell")
        var aimed = centre(second)
        firstCellWidth = 400
        wait(50)
        var first = findChild(cells, "firstCell")
        verify(first.contains(first.mapFromItem(host, aimed.x, aimed.y)), "the first cell came under the finger")
        verify(cells.moveGuarded, "a cell moving sideways was not seen")
        fingerTap(aimed)
        compare(tappedFirstCell, 0, "a finger aimed at the second cell took the first")
        compare(tappedSecondCell, 0)
        tryVerify(function() { return !cells.moveGuarded }, 3000)
        wait(400)
        fingerTap(centre(second))
        compare(tappedSecondCell, 1, "the second cell answers once the moment is over")
    }

    // A turn of the screen moves every row and control, and none of it is
    // held back: the card is laid out anew for the reader, who has not yet
    // aimed at anything on it (round 252).
    Component {
        id: turnHostComponent
        Item {
            width: 954
            height: 1696
            property alias dialog: turnDialog
            AppDialog {
                id: turnDialog
                anchors.fill: parent
                title: "Turn"
                visible: false
                AppButton { width: parent.width; text: "A"; onClicked: host.tappedA++ }
                Row {
                    width: parent.width
                    spacing: 8
                    AppButton { width: (parent.width - 8) / 2; text: "Left" }
                    AppButton { objectName: "turnRight"; width: (parent.width - 8) / 2; text: "Right"; onClicked: host.tappedRight++ }
                }
            }
        }
    }

    function test_aTurnOfTheScreenHoldsNothingBack() {
        dialog.visible = false
        var turnHost = createTemporaryObject(turnHostComponent, host)
        verify(turnHost)
        var turned = turnHost.dialog
        turned.visible = true
        wait(200)
        verify(!turned.moveGuarded)
        var right = findChild(turned, "turnRight")
        var before = centre(right)
        turnHost.width = 1696
        turnHost.height = 954
        wait(100)
        var after = centre(right)
        verify(Math.abs(after.x - before.x) > 1 || Math.abs(after.y - before.y) > 1, "the turn moved nothing")
        verify(!turned.moveGuarded, "a turn of the screen held back what it moved")
        fingerTap(after)
        compare(tappedRight, 1, "Right did not answer just after the turn")
    }

    // A page bar coming in as the card's rows outgrow one page is new under
    // the finger too: a finger aimed at the bottom of the card as it comes
    // does not turn the page (round 252).
    property bool showManyRows: false
    Component {
        id: pagedDialogComponent
        AppDialog {
            anchors.fill: parent
            title: "Pages"
            visible: false
            verticalAlignment: Qt.AlignTop
            AppButton { width: parent.width; text: "A" }
            Repeater {
                model: host.showManyRows ? 30 : 0
                AppButton { width: parent.width; text: "Row " + index }
            }
            AppButton { width: parent.width; text: "B" }
        }
    }

    function test_aPageBarComingInTakesNoFingerTap() {
        dialog.visible = false
        showManyRows = false
        var paged = createTemporaryObject(pagedDialogComponent, host)
        verify(paged)
        paged.visible = true
        wait(200)
        verify(!paged.moveGuarded)
        var pager = findChild(paged, "dialogPager")
        var bar = findChild(paged, "pageBar")
        verify(!bar.visible, "one page has no page bar")
        showManyRows = true
        wait(50)
        verify(bar.visible, "the rows outgrew one page")
        verify(paged.moveGuarded)
        var next = findChild(bar, "pageDownButton")
        verify(next && next.visible && next.enabled)
        fingerTap(centre(next))
        compare(pager.contentY, 0, "a finger aimed at the card's bottom turned the page")
        tryVerify(function() { return !paged.moveGuarded }, 3000)
        wait(400)
        fingerTap(centre(next))
        tryVerify(function() { return pager.contentY > 0 }, 1000, "the page bar answers once the moment is over")
        showManyRows = false
    }
}
