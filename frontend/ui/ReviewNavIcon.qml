import QtQuick 2.5

// Chevron icons for review navigation (first, previous, next, last), drawn from
// rounded bars rather than text: the single guillemet glyphs rendered at a
// fraction of the button height, and the firmware font may lack media-control
// symbols. Static shapes cost nothing on refresh.
// Superseded by Icon.qml (names first/previous/next/last), which the review
// navigation strip uses through BoardToolButton's icon.name. Kept only for
// the review header's back button until that moves to icon.name: "back".
Item {
    id: icon
    // "first", "previous", "next", or "last".
    property string kind: "previous"
    property color color: "black"
    property bool darkMode: false

    Theme { id: theme; darkMode: icon.darkMode }

    readonly property bool hasBar: kind === "first" || kind === "last"
    readonly property bool pointsRight: kind === "next" || kind === "last"
    readonly property real size: theme.navIconSize * 1.4
    readonly property real stroke: theme.navIconStroke
    readonly property real arm: size / 2
    readonly property real barGap: stroke * 1.2

    implicitWidth: arm + stroke + (hasBar ? stroke + barGap : 0)
    implicitHeight: size + stroke
    width: implicitWidth
    height: implicitHeight

    transform: Scale {
        origin.x: icon.width / 2
        xScale: icon.pointsRight ? -1 : 1
    }

    Rectangle {
        visible: icon.hasBar
        x: 0
        y: icon.stroke / 2
        width: icon.stroke
        height: icon.size
        radius: icon.stroke / 2
        color: icon.color
        antialiasing: true
    }

    Repeater {
        model: [-45, 45]
        Rectangle {
            required property var modelData
            // Rounded ends overlap at the apex so the joint stays solid.
            x: (icon.hasBar ? icon.stroke + icon.barGap : 0)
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
