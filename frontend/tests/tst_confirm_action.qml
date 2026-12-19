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

    Component {
        id: plainActionComponent
        ConfirmAction { width: 600; actionText: "Offer draw"; confirmText: "Confirm draw offer" }
    }

    function init() {
        action.critical = true
        action.prominent = false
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

    // One made with nothing but its labels: plain at rest, the accent tab
    // once armed, one confirming tap, enabled.
    function test_aPlainActionConfirmsOnTheSecondTap() {
        var plain = createTemporaryObject(plainActionComponent, testCase)
        var confirmed = 0
        plain.confirmed.connect(function() { confirmed++ })
        var primary = findChild(plain, "confirmActionPrimary")
        verify(primary.enabled && !primary.highlighted && !primary.critical)
        compare(primary.text, "Offer draw")
        primary.clicked()
        verify(primary.highlighted && !primary.critical)
        compare(primary.text, "Confirm draw offer")
        primary.clicked()
        compare(confirmed, 1)
    }

    // A critical action (resign, abort, sign out) is plain at rest, or the
    // accent tab when prominent, and turns critical only once armed, never
    // highlighted then. A prominent one that is not critical stays the
    // accent tab throughout.
    function test_eachStateHasItsLook_data() {
        return [
            {tag: "critical", critical: true, prominent: false, rest: [false, false], armed: [false, true]},
            {tag: "critical and prominent", critical: true, prominent: true, rest: [true, false], armed: [false, true]},
            {tag: "prominent", critical: false, prominent: true, rest: [true, false], armed: [true, false]},
            {tag: "plain", critical: false, prominent: false, rest: [false, false], armed: [true, false]}
        ]
    }

    function test_eachStateHasItsLook(data) {
        action.critical = data.critical
        action.prominent = data.prominent
        var primary = findChild(action, "confirmActionPrimary")
        compare([primary.highlighted, primary.critical], data.rest)
        primary.clicked()
        verify(action.armed)
        compare([primary.highlighted, primary.critical], data.armed)
    }

    // Hidden, it forgets the arm at once: a sheet closed on "Confirm" is not
    // left one tap from acting.
    function test_hidingDisarms() {
        // No parent, so its own flag is what shows it (this case is not shown).
        var shown = createTemporaryObject(plainActionComponent, null)
        verify(shown.visible)
        findChild(shown, "confirmActionPrimary").clicked()
        verify(shown.armed)
        shown.visible = false
        verify(!shown.armed)
    }

    function test_busy() {
        action.busy = true
        var primary = findChild(action, "confirmActionPrimary")
        compare(primary.text, "Berserk requested")
        compare(primary.enabled, false)
    }
}
