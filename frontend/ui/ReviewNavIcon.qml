import QtQuick 2.5

// The top bar's back chevron, drawn from two rounded bars rather than text:
// the single guillemet glyph rendered at a fraction of the button height, and
// the firmware font may lack the symbol. Static shapes cost nothing on
// refresh. The review strip's first, previous, next and last icons are
// Icon.qml's, through BoardToolButton's icon.name; this one stays until Back
// moves to icon.name: "back". TopBar's labelledBackWidth repeats its width.
Item {
    id: icon
    property color color: "black"
    property bool darkMode: false

    Theme { id: theme; darkMode: icon.darkMode }

    readonly property real size: theme.navIconSize * 1.4
    readonly property real stroke: theme.navIconStroke
    readonly property real arm: size / 2

    implicitWidth: arm + stroke
    implicitHeight: size + stroke
    width: implicitWidth
    height: implicitHeight

    Repeater {
        model: [-45, 45]
        Rectangle {
            required property var modelData
            // Rounded ends overlap at the apex so the joint stays solid.
            y: icon.height / 2 - icon.stroke / 2
            width: icon.arm * Math.SQRT2 + icon.stroke / 2
            height: icon.stroke
            radius: icon.stroke / 2
            color: icon.color
            antialiasing: true
            transformOrigin: Item.Left
            rotation: modelData
        }
    }
}
