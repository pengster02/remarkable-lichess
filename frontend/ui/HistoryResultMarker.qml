import QtQuick 2.5

// Shape-coded result, after the Lichess game list: up arrow for a win, down
// arrow for a loss, a level bar for a draw, a hollow ring for an aborted game.
// Drawn from rectangles: symbol glyphs are not guaranteed in the tablet's
// fonts, and a Canvas per row costs a software paint for a static mark.
Item {
    id: marker
    property string kind: ""
    property color color: "black"
    readonly property real size: 28
    width: size
    height: size
    visible: kind.length > 0

    // Triangle: the top (or bottom) half of a rotated square, stretched to a
    // near-equilateral height.
    Item {
        id: triangle
        visible: marker.kind === "win" || marker.kind === "loss"
        width: marker.size
        height: marker.size / 2
        anchors.horizontalCenter: parent.horizontalCenter
        y: (marker.size - height * 1.6) / 2
        clip: true
        transform: Scale { yScale: 1.6 }

        Rectangle {
            width: marker.size / Math.SQRT2
            height: width
            x: (marker.size - width) / 2
            y: (marker.kind === "win" ? triangle.height : 0) - height / 2
            rotation: 45
            antialiasing: true
            color: marker.color
        }
    }

    Rectangle {
        visible: marker.kind === "draw"
        anchors.centerIn: parent
        width: marker.size
        height: 7
        radius: 2
        color: marker.color
    }

    Rectangle {
        visible: marker.kind === "aborted"
        anchors.centerIn: parent
        width: marker.size * 0.8
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 4
        border.color: marker.color
    }
}
