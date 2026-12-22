import QtQuick 2.5

// An incoming challenge on Home: who, then the terms, then Accept / Decline.
// The challenger's name leads on its own line so a list of invitations scans
// like the game list below it; the sentence-with-parentheses form buried the
// time control mid-line. Lichess's mobile challenge tiles use the same order.
// A challenge the account sent (`sent`) names the opponent instead and offers
// Withdraw alone, beside the text, as Lichess's challenge menu offers Cancel.
Rectangle {
    id: challengeRow
    // Keyed by challenge ID (see HomeScreen's CardIds) so a press stays with
    // its invitation while the list changes underneath it.
    required property string cardId
    required property int index
    property var modelData: ({})
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property string details: ""
    property bool canRespond: true
    property bool canAccept: true
    property bool accepting: false
    property bool declining: false
    property bool sent: false
    property bool withdrawing: false
    readonly property bool boardSupported: sent || modelData.board_supported !== false
    // "IM Owl 1500?": the title, name and rating Lichess shows for a
    // challenger (or, sent, the opponent), with the rating written as Home's
    // game rows write theirs.
    readonly property string personKey: sent ? "opponent" : "challenger"
    readonly property var personTitle: modelData[personKey + "_title"]
    readonly property var personRating: modelData[personKey + "_rating"]
    // A sent link challenge (`open`) names no one: anyone with it can take it.
    readonly property string nameLabel: sent && modelData.open === true ? "Open challenge"
        : (typeof personTitle === "string" && personTitle.length > 0 ? personTitle + " " : "") +
        (typeof modelData[personKey] === "string" && modelData[personKey].length > 0 ? modelData[personKey] : "Opponent")
    readonly property string ratingLabel: !(sent && modelData.open === true) &&
        typeof personRating === "number" && personRating > 0
        ? personRating + (modelData[personKey + "_provisional"] === true ? "?" : "") : ""
    readonly property real horizontalPadding: theme.spacingSmall
    readonly property real verticalPadding: theme.spacingSmall
    // The text and any board, which a sent challenge's Withdraw sits beside.
    readonly property real contentHeight: Math.max(textLines.height,
        positionBoard.visible ? positionBoard.height : 0)
    signal acceptRequested(string challengeId)
    signal declineRequested(string challengeId)
    signal withdrawRequested(string challengeId)

    Theme { id: theme; darkMode: challengeRow.darkMode }

    // For a moment after the card moves in Home's list, or takes a place
    // another card had, a finger's or the pen's press on its actions is
    // void: a tap aimed at what was there (an invitation its challenger has
    // just cancelled, or one above that has just arrived) cannot answer
    // this one. The e-ink panel shows the move only after its refresh, so
    // a finger already on its way cannot see it. HomeScreen.noteCardMoves
    // arms it; CardAction applies it. BoardScreen's TapGuard does the same
    // for a decision that arrives under the finger.
    readonly property bool moveGuarded: moveGuardTimer.running
    function armMoveGuard() { moveGuardTimer.restart() }
    // A press on one of its actions, before it is judged (CardAction).
    signal pressStarting()
    Timer {
        id: moveGuardTimer
        interval: theme.liveDecisionArmDelay
    }

    width: parent ? parent.width : implicitWidth
    height: (sent ? verticalPadding + Math.max(contentHeight, withdrawButton.height)
                  : actions.y + actions.height) + verticalPadding
    radius: theme.cardRadius
    color: theme.cardBackground
    border.width: 1
    border.color: theme.cardBorder

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs / 2
        anchors.top: parent.top
        anchors.topMargin: theme.spacingXs
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.spacingXs
        width: theme.sectionRailWidth
        radius: width / 2
        color: challengeRow.boardSupported ? theme.accentEdge : theme.divider
    }

    // A From Position challenge's start, turned to the side you would play
    // (white when the side is random), as lila's challenge menu draws it.
    // Not on a challenge you sent: Withdraw takes that room beside the text,
    // and "From Position" in the terms names a start you chose.
    MiniBoard {
        id: positionBoard
        objectName: "homeChallengeBoard"
        visible: valid && !challengeRow.sent
        anchors.left: parent.left
        anchors.leftMargin: challengeRow.horizontalPadding + theme.sectionRailWidth
        anchors.top: parent.top
        anchors.topMargin: challengeRow.verticalPadding
        width: theme.homeMiniBoardSize
        height: theme.homeMiniBoardSize
        darkMode: challengeRow.darkMode
        boardTheme: challengeRow.boardTheme
        pieceSet: challengeRow.pieceSet
        highlightLastMove: false
        fen: challengeRow.modelData.initial_placement || ""
        orientation: challengeRow.modelData.your_color === "black" ? "black" : "white"
    }

    // A Column, not an anchor chain: the positioner lays the wrapped reason
    // line out once its width is known, so the row's height never feeds back
    // into itself while the delegate is created (Qt reported a binding loop
    // for a reason long enough to wrap).
    Column {
        id: textLines
        anchors.left: positionBoard.visible ? positionBoard.right : parent.left
        anchors.leftMargin: positionBoard.visible ? theme.spacingSmall
            : challengeRow.horizontalPadding + theme.sectionRailWidth
        anchors.right: parent.right
        anchors.rightMargin: challengeRow.horizontalPadding +
            (challengeRow.sent ? withdrawButton.width + theme.spacingSmall : 0)
        anchors.top: parent.top
        anchors.topMargin: challengeRow.verticalPadding

        // The rating keeps its place beside a long name, which elides.
        Row {
            id: nameRow
            width: parent.width
            spacing: theme.spacingXs

            Text {
                id: nameText
                objectName: "homeChallengeName"
                width: Math.min(Math.ceil(implicitWidth), Math.max(0, nameRow.width -
                    (ratingText.visible ? ratingText.width + nameRow.spacing : 0)))
                text: challengeRow.nameLabel
                textFormat: Text.PlainText
                elide: Text.ElideRight
                // Withdraw sits beside a sent challenge's text, which leaves
                // the name 406 px on the 954 px portrait canvas: "GM" and a
                // 20-character name are 520-620 px at this size. It steps
                // down to the caption size before it elides.
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: theme.fontCaption
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLarge
                font.bold: true
                color: theme.text
            }

            Text {
                id: ratingText
                objectName: "homeChallengeRating"
                visible: text.length > 0
                width: Math.ceil(implicitWidth)
                anchors.baseline: nameText.baseline
                text: challengeRow.ratingLabel
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: theme.textMuted
            }
        }

        Item { width: 1; height: theme.spacingXs / 3 }

        Text {
            id: detailsText
            objectName: "homeChallengeDetails"
            width: parent.width
            text: challengeRow.details
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            color: theme.text
        }

        Item { width: 1; height: theme.spacingXs; visible: reasonText.visible }

        Text {
            id: reasonText
            objectName: "homeUnsupportedChallenge"
            visible: !challengeRow.boardSupported
            width: parent.width
            text: challengeRow.modelData.board_unavailable_reason || "This variant cannot be played on the tablet."
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
    }

    // A sent challenge's one action sits beside its text, which keeps the row
    // short: one can wait on Home for days, above the games. It is as wide
    // as "Withdrawing…", so the text beside it does not move on a press.
    TextMetrics {
        id: withdrawingLabel
        font: withdrawButton.font
        text: "Withdrawing…"
    }
    CardAction {
        id: withdrawButton
        objectName: "homeWithdrawChallenge"
        visible: challengeRow.sent
        anchors.right: parent.right
        anchors.rightMargin: challengeRow.horizontalPadding
        y: challengeRow.verticalPadding + Math.max(0, (challengeRow.contentHeight - height) / 2)
        cardIndex: challengeRow.index
        moveGuarded: challengeRow.moveGuarded
        onPressStarting: challengeRow.pressStarting()
        compact: true
        width: Math.max(naturalWidth, Math.ceil(withdrawingLabel.advanceWidth) + leftPadding + rightPadding,
                        theme.touchTarget * 2)
        text: challengeRow.withdrawing ? "Withdrawing…" : "Withdraw"
        enabled: !!challengeRow.modelData.id && challengeRow.canRespond
        onActivated: challengeRow.withdrawRequested(challengeRow.cardId)
    }

    // Two half-width targets filling the row, under the text and any board;
    // Accept is the primary action.
    Row {
        id: actions
        visible: !challengeRow.sent
        anchors.left: parent.left
        anchors.leftMargin: challengeRow.horizontalPadding + theme.sectionRailWidth
        anchors.right: textLines.right
        y: Math.max(textLines.y + textLines.height,
                    positionBoard.visible ? positionBoard.y + positionBoard.height : 0) + theme.spacingSmall
        spacing: theme.spacingSmall

        CardAction {
            objectName: "homeAcceptChallenge"
            cardIndex: challengeRow.index
            moveGuarded: challengeRow.moveGuarded
            onPressStarting: challengeRow.pressStarting()
            width: (actions.width - actions.spacing) / 2
            compact: true
            text: challengeRow.accepting ? "Accepting…" : "Accept"
            highlighted: true
            enabled: !!challengeRow.modelData.id && challengeRow.canRespond && challengeRow.canAccept
            onActivated: challengeRow.acceptRequested(challengeRow.cardId)
        }
        CardAction {
            objectName: "homeDeclineChallenge"
            cardIndex: challengeRow.index
            moveGuarded: challengeRow.moveGuarded
            onPressStarting: challengeRow.pressStarting()
            width: (actions.width - actions.spacing) / 2
            compact: true
            text: challengeRow.declining ? "Declining…" : "Decline"
            enabled: !!challengeRow.modelData.id && challengeRow.canRespond
            onActivated: challengeRow.declineRequested(challengeRow.cardId)
        }
    }
}
