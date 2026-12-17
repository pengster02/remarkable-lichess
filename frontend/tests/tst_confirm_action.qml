import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "ConfirmAction"
    when: windowShown
    width: 600
    height: 500
    property int confirmationCount: 0

    ConfirmAction {
        id: action
        width: parent.width
        actionText: "Berserk (halve clock)"
        confirmText: "Confirm Berserk"
        cancelText: "Cancel Berserk"
        busyText: "Berserk requested"
        critical: true
        onConfirmed: testCase.confirmationCount += 1
    }

    function init() {
        confirmationCount = 0
        action.busy = false
        action.extraConfirm = false
        action.finalConfirmText = ""
        action.reset()
        action.visible = true
        wait(0)
    }

    function test_confirm() {
        var primary = findChild(action, "confirmActionPrimary")
        compare(primary.text, "Berserk (halve clock)")

        primary.clicked()
        wait(0)
        verify(action.armed)
        compare(primary.text, "Confirm Berserk")
        compare(primary.critical, true)

        primary.clicked()
        wait(0)
        compare(confirmationCount, 1)
        compare(action.armed, false)
    }

    // Settings' "Extra resign confirmation": a third tap is needed, and the
    // second one says so on the button, so it doesn't read as a missed tap.
    function test_extraConfirmShowsItsLastStep() {
        action.extraConfirm = true
        action.finalConfirmText = "Tap again to berserk"
        var primary = findChild(action, "confirmActionPrimary")
        var cancel = findChild(action, "confirmActionCancel")

        primary.clicked()
        wait(0)
        compare(primary.text, "Confirm Berserk")
        primary.clicked()
        wait(0)
        compare(confirmationCount, 0)
        verify(action.armed)
        compare(primary.text, "Tap again to berserk")
        compare(primary.critical, true)

        cancel.clicked()
        wait(0)
        compare(primary.text, "Berserk (halve clock)")
        primary.clicked()
        primary.clicked()
        primary.clicked()
        wait(0)
        compare(confirmationCount, 1)
        compare(action.armed, false)
        compare(primary.text, "Berserk (halve clock)")
    }

    function test_extraConfirmWithoutItsOwnLabelKeepsTheConfirmText() {
        action.extraConfirm = true
        var primary = findChild(action, "confirmActionPrimary")
        primary.clicked()
        primary.clicked()
        wait(0)
        compare(confirmationCount, 0)
        compare(primary.text, "Confirm Berserk")
        primary.clicked()
        wait(0)
        compare(confirmationCount, 1)
    }

    function test_cancel() {
        var primary = findChild(action, "confirmActionPrimary")
        var cancel = findChild(action, "confirmActionCancel")

        primary.clicked()
        compare(action.armed, true)
        cancel.clicked()
        wait(0)
        compare(action.armed, false)
        compare(confirmationCount, 0)
    }

    function test_busy() {
        action.busy = true
        var primary = findChild(action, "confirmActionPrimary")
        compare(primary.text, "Berserk requested")
        compare(primary.enabled, false)
    }
}
