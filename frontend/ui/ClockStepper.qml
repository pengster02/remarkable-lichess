import QtQuick 2.5

// One custom clock value. − and + step through Lichess's custom-game values,
// so a custom clock needs no keyboard; the field still accepts typing for
// anything in between. A slider was the mobile app's answer, but dragging
// redraws continuously on e-ink.
Column {
    id: stepper
    property bool darkMode: false
    property string label: ""
    property string fieldName: ""
    property var steps: []
    property int maximum: 180
    // Days per move are a few fixed values with nothing in between, so that
    // stepper only steps: typing would open the keyboard to offer values
    // Lichess rejects.
    property bool typingAllowed: true
    property alias text: input.text
    property alias field: input
    // How the field's text reads as a step and a step is written, for a
    // stepper whose steps are not all whole numbers (New game's ½ minute).
    property var parseValue: function(text) { return stepper.wholeNumber(text) }
    property var formatValue: function(value) { return String(value) }
    readonly property var value: stepper.parseValue(input.text)
    // Typing or stepping, as opposed to a preset writing the value.
    signal userEdited()

    function wholeNumber(text) {
        var trimmed = String(text).trim()
        return /^\d+$/.test(trimmed) ? Number(trimmed) : NaN
    }

    function nextValue(direction) {
        var current = isNaN(value) ? 0 : value
        var candidates = steps.filter(function(step) { return step <= maximum })
        if (direction > 0) {
            for (var i = 0; i < candidates.length; ++i) {
                if (candidates[i] > current) return candidates[i]
            }
            return NaN
        }
        for (var j = candidates.length - 1; j >= 0; --j) {
            if (candidates[j] < current) return candidates[j]
        }
        return NaN
    }

    function step(direction) {
        var next = nextValue(direction)
        if (isNaN(next)) return
        input.text = stepper.formatValue(next)
        stepper.userEdited()
    }

    width: parent ? parent.width : implicitWidth
    spacing: theme.spacingXs / 2

    Theme { id: theme; darkMode: stepper.darkMode }

    Text {
        width: parent.width
        text: stepper.label
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        color: theme.text
    }

    Row {
        id: controls
        width: parent.width
        spacing: theme.spacingXs

        AppButton {
            objectName: stepper.fieldName + "Decrease"
            darkMode: stepper.darkMode
            compact: true
            width: theme.touchTarget
            focusPolicy: Qt.NoFocus
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLarge
            font.bold: true
            text: "−"
            Accessible.name: "Decrease " + stepper.label
            enabled: !isNaN(stepper.nextValue(-1))
            onClicked: stepper.step(-1)
        }

        AppTextField {
            id: input
            objectName: stepper.fieldName
            darkMode: stepper.darkMode
            width: controls.width - theme.touchTarget * 2 - controls.spacing * 2
            horizontalAlignment: TextInput.AlignHCenter
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLarge
            font.bold: true
            inputMethodHints: Qt.ImhDigitsOnly
            readOnly: !stepper.typingAllowed
            activeFocusOnPress: stepper.typingAllowed
            onTextEdited: stepper.userEdited()
        }

        AppButton {
            objectName: stepper.fieldName + "Increase"
            darkMode: stepper.darkMode
            compact: true
            width: theme.touchTarget
            focusPolicy: Qt.NoFocus
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLarge
            font.bold: true
            text: "+"
            Accessible.name: "Increase " + stepper.label
            enabled: !isNaN(stepper.nextValue(1))
            onClicked: stepper.step(1)
        }
    }
}
