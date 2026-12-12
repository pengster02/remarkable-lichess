import QtQuick 2.5
import QtQuick.Templates as T

// The explicit app-specific type name prevents Qt from falling back to its
// desktop-sized TextField. The static cursor also avoids periodic e-ink redraws.
T.TextField {
    id: control
    property bool darkMode: nearestDarkMode(parent)

    // reMarkable's numeric keyboard does not always expose a dismiss key.
    // A page-wide tap catcher or trusting the OS affordance were the alternatives.
    function dismissKeyboard() {
        control.focus = false
        Qt.inputMethod.hide()
    }

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    Theme { id: theme; darkMode: control.darkMode }
    font.family: theme.fontFamily
    font.pixelSize: theme.fontLarge
    color: theme.text
    placeholderTextColor: theme.textMuted
    width: theme.textFieldWidthMedium
    implicitHeight: theme.touchTarget
    verticalAlignment: TextInput.AlignVCenter
    padding: theme.spacingSmall
    onAccepted: control.dismissKeyboard()

    background: Rectangle {
        radius: theme.controlRadius
        // Focus is a heavier outline, not a tint: weight survives e-ink's
        // muted color and reads at a glance while the keyboard is up.
        border.width: control.activeFocus ? theme.focusBorderWidth : theme.controlBorderWidth
        border.color: control.activeFocus ? theme.accentBackground : theme.buttonBorder
        color: theme.buttonBackground

        // Templates leave the hint to the style. Using a styled control adds
        // a style dependency, and per-screen hints duplicate editing rules.
        Text {
            objectName: "textFieldPlaceholder"
            x: control.leftPadding
            y: control.topPadding
            width: Math.max(0, control.width - control.leftPadding - control.rightPadding)
            height: Math.max(0, control.height - control.topPadding - control.bottomPadding)
            text: control.placeholderText
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font: control.font
            color: control.placeholderTextColor
            horizontalAlignment: control.horizontalAlignment
            verticalAlignment: control.verticalAlignment
            renderType: control.renderType
            visible: text.length > 0 && control.length === 0 && !control.preeditText &&
                (!control.activeFocus || control.horizontalAlignment !== TextInput.AlignHCenter)
        }
    }

    cursorDelegate: Rectangle {
        width: 2
        color: theme.text
        visible: control.activeFocus
    }
}
