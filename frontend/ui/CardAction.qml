import QtQuick 2.5

// A button on a list card that only fires for the card it was pressed on.
// Qt can keep the grab after a layout move. Rebuilding the button would lose
// valid presses, while trusting the grab can activate a displaced card.
AppButton {
    // The card's position in its list; a change mid-press voids the press.
    property int cardIndex: -1
    // The card moved under where a finger may have been aiming (see
    // HomeChallengeRow.moveGuarded): a finger's or the pen's press now is
    // void too. A mouse's is not: the tablet has none, and a desktop's
    // screen shows the move at once.
    property bool moveGuarded: false
    property bool pressMoved: false
    property var pressPoint: null
    signal activated()
    // At each press, before it is judged: Home looks first at what its last
    // layout moved, as its own look waits its turn behind the press
    // (HomeScreen.noteCardMoves).
    signal pressStarting()

    FingerPressWatch { id: pressWatch }

    onCardIndexChanged: if (pressed) pressMoved = true
    onPressed: {
        pressStarting()
        pressMoved = moveGuarded && pressWatch.byFingerOrPen
        pressPoint = mapToItem(null, pressX, pressY)
    }
    onCanceled: pressPoint = null
    onClicked: {
        var point = pressPoint
        pressPoint = null
        if (enabled && !pressMoved && (point === null || contains(mapFromItem(null, point.x, point.y)))) activated()
    }
}
