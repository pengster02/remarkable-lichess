import QtQuick 2.5

// A button on a list card that only fires for the card it was pressed on.
// Qt can keep the grab after a layout move. Rebuilding the button would lose
// valid presses, while trusting the grab can activate a displaced card.
AppButton {
    // The card's position in its list; a change mid-press voids the press.
    property int cardIndex: -1
    property bool pressMoved: false
    property var pressPoint: null
    signal activated()

    onCardIndexChanged: if (pressed) pressMoved = true
    onPressed: {
        pressMoved = false
        pressPoint = mapToItem(null, pressX, pressY)
    }
    onCanceled: pressPoint = null
    onClicked: {
        var point = pressPoint
        pressPoint = null
        if (enabled && !pressMoved && (point === null || contains(mapFromItem(null, point.x, point.y)))) activated()
    }
}
