import QtQuick 2.5

Column {
    id: confirmControl
    property string actionText: ""
    property string confirmText: ""
    property string cancelText: "Cancel"
    property string busyText: ""
    property bool busy: false
    property bool prominent: false
    property bool critical: false
    // When true, needs one extra confirmation tap (arm -> confirm -> confirm
    // again) -- resign/abort opt into this via BoardScreen.confirmResign / the
    // Settings "Confirm resign / abort" toggle. Off = the normal two-tap.
    property bool extraConfirm: false
    // The label of that extra last step ("Tap again to resign"), so the tap
    // that arms it changes what the button says: without it the second tap
    // would leave the screen as it was and read as a missed tap. Empty keeps
    // confirmText.
    property string finalConfirmText: ""
    // Optional Icon.qml name shown before the action's label in every state
    // (e.g. "resign", "draw", "takeback").
    property string icon: ""
    property int armLevel: 0
    readonly property bool armed: confirmControl.armLevel > 0
    signal confirmed()

    Theme { id: theme }

    spacing: theme.spacingXs

    function reset() {
        confirmControl.armLevel = 0
    }

    onVisibleChanged: {
        if (!visible) reset()
    }

    AppButton {
        objectName: "confirmActionPrimary"
        width: parent.width
        icon.name: confirmControl.icon
        text: confirmControl.busy
            ? confirmControl.busyText
            : (confirmControl.armLevel >= 2 && confirmControl.finalConfirmText !== ""
                ? confirmControl.finalConfirmText
                : (confirmControl.armed
                    ? confirmControl.confirmText
                    : confirmControl.actionText))
        highlighted: confirmControl.armed ? !confirmControl.critical : confirmControl.prominent
        critical: confirmControl.armed && confirmControl.critical
        enabled: !confirmControl.busy
        onClicked: {
            var needed = confirmControl.extraConfirm ? 2 : 1
            if (confirmControl.armLevel >= needed) {
                confirmControl.armLevel = 0
                confirmControl.confirmed()
            } else {
                confirmControl.armLevel += 1
            }
        }
    }

    AppButton {
        objectName: "confirmActionCancel"
        width: parent.width
        text: confirmControl.cancelText
        visible: confirmControl.armed
        onClicked: confirmControl.reset()
    }
}
