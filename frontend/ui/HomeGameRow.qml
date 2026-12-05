import QtQuick 2.5
import QtQuick.Templates 2.5 as T

// One ongoing game on Home: the whole row is the tap target. Opponent and
// rating lead, the turn and deadline follow on a second line, and "your move"
// is carried by weight and an accent rail rather than a large color fill, which
// repeated down a list costs refresh time and ghosts on e-ink.
// Modeled on lichess-org/mobile's ongoing-game tiles (opponent + rating, turn,
// time left) and KOReader's list rows (full-width target, secondary text kept
// on its own line, bold for the item that needs attention).
Rectangle {
    id: gameRow
    // Keyed by game ID (see HomeScreen's CardIds) so a press stays with its
    // game while the list refreshes or reorders underneath it.
    required property string cardId
    required property int index
    property var modelData: ({})
    property bool darkMode: false
    // Remaining correspondence time for this game in ms, or null when Lichess
    // gave no deadline (opponent's turn, real-time game, older payload).
    property var correspondenceMs: null
    readonly property bool canResume: !!modelData.game_id && modelData.board_supported !== false
    readonly property bool myTurn: modelData.is_my_turn === true
    readonly property string variantLabel: chessDisplay.variantLabel(modelData.variant)
    readonly property string summary: {
        var parts = [gameRow.myTurn ? "Your move" : "Their move"]
        if (gameRow.variantLabel) parts.push(gameRow.variantLabel)
        // Non-breaking spaces keep "1d 1h left" together when the line wraps.
        return parts.join(" · ") + (gameRow.correspondenceMs === null ? "" :
            " · " + chessDisplay.formatCorrespondenceClock(gameRow.correspondenceMs)
                .replace(/ /g, " ") + " left")
    }
    readonly property bool pressed: resumeButton.pressed
    readonly property bool attention: gameRow.myTurn && gameRow.canResume
    readonly property real horizontalPadding: theme.spacingSmall
    readonly property real verticalPadding: theme.spacingXs + theme.spacingXs / 4
    signal resumeRequested(string gameId)

    Theme { id: theme; darkMode: gameRow.darkMode }
    ChessDisplay { id: chessDisplay }

    width: parent ? parent.width : implicitWidth
    height: Math.max(theme.buttonMinHeight,
        copy.height + gameRow.verticalPadding * 2 +
        (reason.visible ? reason.height + theme.spacingXs : 0))
    radius: theme.cardRadius
    // An unplayable game sits on the page color so it does not read as a button.
    color: gameRow.pressed ? theme.text
        : gameRow.canResume ? theme.buttonBackground : theme.background
    border.width: gameRow.attention ? 2 : 1
    border.color: gameRow.attention ? theme.accentBackground
        : gameRow.canResume ? theme.buttonBorder : theme.cardBorder

    Rectangle {
        id: rail
        visible: gameRow.attention
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs / 2
        anchors.top: parent.top
        anchors.topMargin: theme.spacingXs
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.spacingXs
        width: theme.sectionRailWidth
        radius: width / 2
        color: gameRow.pressed ? theme.background : theme.accentBackground
    }

    Column {
        id: copy
        anchors.left: parent.left
        anchors.leftMargin: gameRow.horizontalPadding + theme.sectionRailWidth
        anchors.right: chevron.visible ? chevron.left : parent.right
        anchors.rightMargin: chevron.visible ? theme.spacingXs : gameRow.horizontalPadding
        anchors.top: parent.top
        anchors.topMargin: gameRow.verticalPadding
        spacing: theme.spacingXs / 3

        Item {
            width: parent.width
            height: opponentText.height

            Text {
                id: opponentText
                objectName: "homeGameOpponent"
                width: Math.min(implicitWidth,
                    parent.width - (ratingText.visible ? ratingText.implicitWidth + theme.spacingXs : 0))
                text: gameRow.modelData.opponent_name || "Opponent"
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pixelSize: theme.fontLarge
                font.bold: gameRow.attention
                color: gameRow.pressed ? theme.background
                    : gameRow.canResume ? theme.text : theme.textMuted
            }

            Text {
                id: ratingText
                objectName: "homeGameRating"
                visible: !!gameRow.modelData.opponent_rating
                anchors.left: opponentText.right
                anchors.leftMargin: theme.spacingXs
                anchors.baseline: opponentText.baseline
                text: gameRow.modelData.opponent_rating || ""
                font.pixelSize: theme.fontLabel
                color: gameRow.pressed ? theme.background : theme.textMuted
            }
        }

        Text {
            id: summaryText
            objectName: "homeGameSummary"
            width: parent.width
            text: gameRow.summary
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.pixelSize: theme.fontLabel
            font.bold: gameRow.attention
            color: gameRow.pressed ? theme.background
                : gameRow.attention ? theme.text : theme.textMuted
        }
    }

    // Keep the turn and deadline visible. Dropping the row loses them, and a
    // disabled row alone would leave its cause unclear.
    Text {
        id: reason
        objectName: "homeUnsupportedGame"
        visible: !gameRow.canResume
        anchors.left: copy.left
        anchors.right: parent.right
        anchors.rightMargin: gameRow.horizontalPadding
        anchors.top: copy.bottom
        anchors.topMargin: theme.spacingXs
        text: gameRow.modelData.board_unavailable_reason || "This variant is unavailable on the tablet."
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        font.pixelSize: theme.fontSmall
        color: theme.textMuted
    }

    Text {
        id: chevron
        visible: gameRow.canResume
        anchors.right: parent.right
        anchors.rightMargin: gameRow.horizontalPadding
        anchors.verticalCenter: parent.verticalCenter
        text: "›"
        font.pixelSize: theme.fontHeading
        color: gameRow.pressed ? theme.background
            : gameRow.attention ? theme.text : theme.textMuted
    }

    // The whole row opens the game. A separate Resume button repeated a
    // second tall target per game and doubled the list's height.
    // Fires only for the game it was pressed on: a list change that moves this
    // row mid-press voids the press (as CardAction does for buttons).
    T.AbstractButton {
        id: resumeButton
        objectName: "homeResumeButton"
        anchors.fill: parent
        visible: gameRow.canResume
        enabled: gameRow.canResume
        property bool pressMoved: false
        property var pressPoint: null
        onPressed: {
            pressMoved = false
            pressPoint = mapToItem(null, pressX, pressY)
        }
        onCanceled: pressPoint = null
        onClicked: {
            var point = pressPoint
            pressPoint = null
            if (enabled && !pressMoved && (point === null || contains(mapFromItem(null, point.x, point.y))))
                gameRow.resumeRequested(gameRow.cardId)
        }
    }
    onIndexChanged: if (resumeButton.pressed) resumeButton.pressMoved = true

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: gameRow.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }
}
