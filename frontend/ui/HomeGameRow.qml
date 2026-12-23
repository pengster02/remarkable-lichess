import QtQuick 2.5
import QtQuick.Templates 2.5 as T

// One ongoing game on Home: the whole row is the tap target. A small static
// board leads, then opponent and rating, then the turn, speed and time left,
// and "your move" is carried by weight and an accent rail rather than a large
// color fill, which repeated down a list costs refresh time and ghosts on e-ink.
// Modeled on lichess-org/mobile's ongoing-game tiles (board preview, opponent +
// rating, turn, time left) and KOReader's list rows (full-width target,
// secondary text kept on its own line, bold for the item that needs attention).
Rectangle {
    id: gameRow
    // Keyed by game ID (see HomeScreen's CardIds) so a press stays with its
    // game while the list refreshes or reorders underneath it.
    required property string cardId
    required property int index
    property var modelData: ({})
    property bool darkMode: false
    // Board appearance from Settings, so the thumbnail matches the live board.
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property bool highlightLastMove: true
    // Home's word that the thumbnail's squares and pieces are due (see
    // HomeScreen.boardsByPage). Once built they stay, even if the row moves
    // to a page not shown since.
    property bool boardDue: true
    property bool boardBuilt: false
    onBoardDueChanged: if (boardDue) boardBuilt = true
    Component.onCompleted: if (boardDue) boardBuilt = true
    // Remaining correspondence time for this game in ms, or null when Lichess
    // gave no deadline (opponent's turn, real-time game, older payload).
    property var correspondenceMs: null
    // The account's real-time clock in ms on its turn, or null (see
    // OngoingGameSummary.clock_seconds_left).
    property var clockMs: null
    readonly property bool canResume: !!modelData.game_id && modelData.board_supported !== false
    readonly property bool myTurn: modelData.is_my_turn === true
    readonly property string variantLabel: chessDisplay.variantLabel(modelData.variant)
    // Correspondence is Home's usual game and its deadline already says so;
    // naming a real-time speed flags the game whose clock runs in minutes.
    readonly property string speedLabel: ["ultraBullet", "bullet", "blitz", "rapid", "classical"]
        .indexOf(modelData.speed) !== -1 ? chessDisplay.speedLabel(modelData.speed) : ""
    readonly property string timeLeft: gameRow.correspondenceMs !== null
        ? chessDisplay.formatCorrespondenceClock(gameRow.correspondenceMs)
        : gameRow.clockMs !== null ? chessDisplay.formatClock(gameRow.clockMs) : ""
    readonly property string summary: {
        var parts = [gameRow.myTurn ? "Your move" : "Their move"]
        if (gameRow.speedLabel) parts.push(gameRow.speedLabel)
        if (gameRow.variantLabel) parts.push(gameRow.variantLabel)
        // Non-breaking spaces keep "1d 1h left" together when the line wraps.
        return parts.join(" · ") + (gameRow.timeLeft.length === 0 ? "" :
            " · " + gameRow.timeLeft.replace(/ /g, " ") + " left")
    }
    readonly property bool pressed: resumeButton.pressed
    readonly property bool attention: gameRow.myTurn && gameRow.canResume
    readonly property real horizontalPadding: theme.spacingSmall
    readonly property real verticalPadding: theme.spacingXs + theme.spacingXs / 4
    readonly property real textHeight: copy.height + (reason.visible ? theme.spacingXs + reason.height : 0)
    signal resumeRequested(string gameId)

    Theme { id: theme; darkMode: gameRow.darkMode }
    ChessDisplay { id: chessDisplay }

    width: parent ? parent.width : implicitWidth
    height: Math.max(theme.buttonMinHeight,
        gameRow.textHeight + gameRow.verticalPadding * 2,
        thumbnail.visible ? thumbnail.height + theme.spacingXs * 2 : 0)
    radius: theme.cardRadius
    // An unplayable game sits on the page color so it does not read as a button.
    color: gameRow.pressed ? theme.text
        : gameRow.canResume ? theme.buttonBackground : theme.background
    border.width: gameRow.attention ? 2 : 1
    border.color: gameRow.attention ? theme.accentEdge
        : gameRow.canResume ? theme.buttonBorder : theme.cardBorder

    // Declared first so the thumbnail's own Content area stacks above it: the
    // press inverts the row with Fast, while the colored board stays settled.
    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: gameRow.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }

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
        color: gameRow.pressed ? theme.background : theme.accentEdge
    }

    // The position as it stands, oriented to the account's side. A row without
    // a drawable position (older payload, unknown variant field) stays text-only.
    MiniBoard {
        id: thumbnail
        objectName: "homeGameBoard"
        visible: valid
        anchors.left: parent.left
        anchors.leftMargin: gameRow.horizontalPadding + theme.sectionRailWidth
        anchors.verticalCenter: parent.verticalCenter
        width: theme.homeMiniBoardSize
        height: theme.homeMiniBoardSize
        darkMode: gameRow.darkMode
        boardTheme: gameRow.boardTheme
        pieceSet: gameRow.pieceSet
        highlightLastMove: gameRow.highlightLastMove
        drawn: gameRow.boardDue || gameRow.boardBuilt
        fen: gameRow.modelData.fen || ""
        lastMove: gameRow.modelData.last_move || ""
        orientation: gameRow.modelData.color || "white"
    }

    Column {
        id: copy
        anchors.left: thumbnail.visible ? thumbnail.right : parent.left
        anchors.leftMargin: thumbnail.visible ? theme.homeMiniBoardGap
            : gameRow.horizontalPadding + theme.sectionRailWidth
        anchors.right: chevron.visible ? chevron.left : parent.right
        anchors.rightMargin: chevron.visible ? theme.spacingXs : gameRow.horizontalPadding
        // Center the text block on the row, so a short summary sits level
        // with the middle of the board instead of hanging from its top edge.
        y: Math.round((gameRow.height - gameRow.textHeight) / 2)
        spacing: theme.spacingXs / 3

        Item {
            width: parent.width
            height: opponentText.height

            Text {
                id: opponentText
                objectName: "homeGameOpponent"
                width: Math.min(Math.ceil(implicitWidth), Math.max(0,
                    parent.width - (ratingText.visible ? ratingText.implicitWidth + theme.spacingXs : 0)))
                text: gameRow.modelData.opponent_name || "Opponent"
                textFormat: Text.PlainText
                elide: Text.ElideRight
                // Beside a four-digit rating the 954 px portrait canvas leaves
                // the name 516 px, and a 20-character name in bold on your
                // move ("MagnusCarlsenFan2024") is 533 px. It steps down to
                // the caption size before it elides, as a sent challenge's
                // name does (round 226). A longer value than Lichess's
                // 20-character names elides at full size.
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: text.length <= 20 ? theme.fontCaption : theme.fontLarge
                font.family: theme.fontFamily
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
                font.family: theme.fontFamily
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
            font.family: theme.fontFamily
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
        font.family: theme.fontFamily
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
        font.family: theme.fontFamily
        font.pixelSize: theme.fontHeading
        color: gameRow.pressed ? theme.background
            : gameRow.attention ? theme.text : theme.textMuted
    }

    // For a moment after the row moves in Home's list, or takes a place
    // another card had, a finger's or the pen's press on it opens nothing:
    // a tap aimed at the game that was there cannot open this one (see
    // HomeChallengeRow's moveGuarded and HomeScreen.noteCardMoves).
    readonly property bool moveGuarded: moveGuardTimer.running
    function armMoveGuard() { moveGuardTimer.restart() }
    // A press on the row, before it is judged (as CardAction's).
    signal pressStarting()
    Timer {
        id: moveGuardTimer
        interval: theme.liveDecisionArmDelay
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
        // A finger's or the pen's press on a row that has just moved opens
        // nothing (see moveGuarded and CardAction).
        FingerPressWatch { id: pressWatch }
        onPressed: {
            gameRow.pressStarting()
            pressMoved = gameRow.moveGuarded && pressWatch.byFingerOrPen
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
}
