import QtQuick 2.9

// One finished game in Game History, laid out like a scoresheet row: a fixed
// result column (shape, word, rating change) the eye can run down, then the
// opponent and date, how the game was played, and how it ended.
// Each field keeps to one line so rows share a height and pages hold whole
// rows; Review shows the full opening name.
Item {
    id: gameCard
    objectName: "historyGameRow"
    required property int gameIndex
    property var history
    property Item pager
    property bool darkMode: history ? history.darkMode : false
    readonly property var modelData: history && history.games[gameIndex] || ({})
    readonly property var analysis: modelData.your_analysis || null
    readonly property bool canReview: modelData.review_supported !== false
    readonly property bool canExport: !!history && !!history.openPgnExport && !!modelData.game_id
    readonly property bool showReviewActions: modelData.pgn_fallback === true && canReview && canExport
    readonly property bool opening: !!history && history.openingReview && !!modelData.game_id &&
        history.openingGameId === modelData.game_id
    readonly property real headingTop: y + rowContent.y + gameHeading.y - (pager ? pager.contentY : 0)
    readonly property bool headingOnPage: !!pager && headingTop >= -pager.positionTolerance &&
        headingTop + gameHeading.height <= pager.visiblePageHeight + pager.positionTolerance
    // Wide enough for "Aborted" in bold on the tablet; neutral results
    // ("White won") wrap. Narrower windows give the name the space instead.
    readonly property real resultColumnWidth: Math.round(Math.max(120, Math.min(164, width * 0.19)))
    // Piece colors, not theme colors: White stays the light disc and Black the
    // dark one in both modes.
    readonly property color whiteSideColor: "#f8f4e9"
    readonly property color blackSideColor: "#1f1d19"

    width: parent ? parent.width : implicitWidth
    // Short rows keep the height of a typical three-line row, so pages break
    // at regular intervals; a wrapped result label can make the row taller.
    readonly property real verticalPadding: theme.spacingXs * 2
    readonly property real minimumRowHeight: theme.listRowHeight + verticalPadding
    height: Math.max(rowContent.height + verticalPadding, resultColumn.height + verticalPadding,
                     minimumRowHeight)

    Theme { id: theme; darkMode: gameCard.darkMode }
    HistoryFormat { id: historyFormat }
    readonly property ChessDisplay chessDisplay: historyFormat.chessDisplay

    function resultColor(result) {
        if (result === "win") return theme.winText
        if (result === "loss") return theme.lossText
        return theme.drawText
    }

    // Ruled rows instead of separate cards: one rule per game reads like a
    // score sheet and leaves no gaps, so a page holds a sixth game.
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 2
        color: theme.divider
    }

    Rectangle {
        visible: gameCard.gameIndex === 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 2
        color: theme.divider
    }

    // Press and pending-open state: an ink frame, not a fill, so the row's
    // text stays put and only the outline changes on the panel.
    Rectangle {
        objectName: "historyRowFrame"
        anchors.fill: parent
        anchors.topMargin: 4
        anchors.bottomMargin: 4
        visible: tapArea.pressed || gameCard.opening
        color: "transparent"
        radius: theme.compactControlRadius
        border.width: 4
        border.color: gameCard.opening && !tapArea.pressed ? theme.accentBackground : theme.text
    }

    Loader {
        anchors.fill: parent
        active: tapArea.pressed
        sourceComponent: Component {
            EinkRefreshArea { displayMethod: EinkRefreshArea.Fast }
        }
    }

    MouseArea {
        id: tapArea
        anchors.fill: parent
        enabled: !!gameCard.history && gameCard.headingOnPage && !gameCard.showReviewActions &&
            (gameCard.canReview ? !gameCard.history.gameExportCoolingDown : gameCard.canExport)
        onClicked: gameCard.history.activateGame(gameCard.modelData)
    }

    Column {
        id: resultColumn
        objectName: "historyResultColumn"
        x: 0
        width: gameCard.resultColumnWidth
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        HistoryResultMarker {
            objectName: "historyResultMarker"
            anchors.horizontalCenter: parent.horizontalCenter
            kind: historyFormat.resultMarker(gameCard.modelData.result)
            color: gameCard.resultColor(gameCard.modelData.result)
        }

        Text {
            objectName: "historyResult"
            width: parent.width - theme.spacingXs
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            text: chessDisplay.resultLabel(gameCard.modelData.result)
            font.pixelSize: theme.fontLabel
            font.bold: true
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: theme.text
        }

        Text {
            id: ratingChange
            objectName: "historyRatingChange"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: historyFormat.ratingChangeLabel(gameCard.modelData)
            visible: text.length > 0
            font.pixelSize: theme.fontLabel
            color: gameCard.modelData.rating_diff > 0 ? theme.winText
                : (gameCard.modelData.rating_diff < 0 ? theme.lossText : theme.textMuted)
        }
    }

    Rectangle {
        x: gameCard.resultColumnWidth
        width: 2
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: theme.spacingSmall
        anchors.bottomMargin: theme.spacingSmall
        color: theme.divider
    }

    Column {
        id: rowContent
        x: gameCard.resultColumnWidth + theme.spacingSmall
        // Clear of the press frame on the right, as the result column is on the left.
        width: gameCard.width - x - theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        // Line height already carries leading; extra spacing would cost the
        // sixth row on a tablet page.
        spacing: 0

        // Opponent on the left, date on the right: the two things a player
        // scans for, on one line that never wraps.
        Item {
            id: gameHeading
            objectName: "historyGameHeading"
            width: parent.width
            height: Math.max(opponentName.height, dateLabel.height)

            Text {
                id: opponentName
                objectName: "historyOpponentName"
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                // Cap only the name after rounding up, so the rating stays visible.
                width: Math.min(Math.ceil(implicitWidth), Math.max(0, gameHeading.width - dateSpace -
                    (opponentRating.visible ? opponentRating.width + theme.spacingXs : 0)))
                readonly property real dateSpace: dateLabel.visible ? dateLabel.width + theme.spacingXs : 0
                text: chessDisplay.opponentLabel(gameCard.modelData)
                textFormat: Text.PlainText
                maximumLineCount: 1
                font.pixelSize: theme.fontBody
                font.bold: true
                elide: Text.ElideRight
                color: theme.text
            }

            Text {
                id: opponentRating
                objectName: "historyOpponentRating"
                // Follow the painted name, so an elided name keeps its rating close.
                anchors.left: opponentName.left
                anchors.leftMargin: Math.min(opponentName.width, Math.ceil(opponentName.contentWidth)) + theme.spacingXs
                anchors.baseline: opponentName.baseline
                width: Math.ceil(implicitWidth)
                text: gameCard.modelData.opponent_rating ? "(" + gameCard.modelData.opponent_rating + ")" : ""
                visible: text.length > 0
                font.pixelSize: theme.fontBody
                color: theme.text
            }

            Text {
                id: dateLabel
                objectName: "historyGameDate"
                anchors.right: parent.right
                anchors.baseline: opponentName.baseline
                width: Math.min(Math.ceil(implicitWidth), gameHeading.width / 2)
                text: gameCard.opening ? "Opening…"
                    : historyFormat.dateLabel(gameCard.modelData.created_at_ms,
                                              gameCard.history ? gameCard.history.referenceTimeMs : Date.now())
                visible: text.length > 0
                font.pixelSize: theme.fontSmall
                font.bold: gameCard.opening
                elide: Text.ElideRight
                color: gameCard.opening ? theme.text : theme.textMuted
            }
        }

        Row {
            id: metaRow
            width: parent.width
            spacing: theme.spacingXs
            visible: gameMeta.text.length > 0

            // Lichess marks the side played with a hollow or solid disc.
            Rectangle {
                id: sideDisc
                objectName: "historySideMarker"
                readonly property string side: historyFormat.verifiedSide(gameCard.modelData) || ""
                visible: side.length > 0
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                height: 26
                radius: 13
                border.width: 3
                color: side === "white" ? gameCard.whiteSideColor : gameCard.blackSideColor
                border.color: gameCard.darkMode ? gameCard.whiteSideColor : gameCard.blackSideColor
            }

            Text {
                id: gameMeta
                objectName: "historyGameMeta"
                width: metaRow.width - (sideDisc.visible ? sideDisc.width + metaRow.spacing : 0)
                text: historyFormat.metaLabel(gameCard.modelData)
                textFormat: Text.PlainText
                maximumLineCount: 1
                elide: Text.ElideRight
                font.pixelSize: theme.fontSmall
                color: theme.text
            }
        }

        Text {
            objectName: "historyGameDetails"
            width: parent.width
            text: historyFormat.detailsLabel(gameCard.modelData)
            visible: text.length > 0
            textFormat: Text.PlainText
            maximumLineCount: 1
            elide: Text.ElideRight
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        Text {
            objectName: "historyAnalysis"
            width: parent.width
            text: chessDisplay.playerAnalysisLabel(gameCard.analysis, false)
            visible: text.length > 0
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        Text {
            objectName: "historyReviewUnavailable"
            width: parent.width
            visible: !gameCard.canReview
            text: gameCard.canExport ? "Review unavailable · Export PGN" : "Review unavailable"
            wrapMode: Text.WordWrap
            font.pixelSize: theme.fontSmall
            font.bold: true
            color: theme.text
        }

        // Keep both choices with the failed game. A shared banner can outlive
        // its row, and switching the row loses retry.
        Item {
            width: parent.width
            height: reviewActions.height + theme.spacingXs
            visible: gameCard.showReviewActions

            Row {
                id: reviewActions
                y: theme.spacingXs
                width: parent.width
                spacing: theme.spacingXs

                AppButton {
                    objectName: "historyRetryReview"
                    width: (reviewActions.width - reviewActions.spacing) / 2
                    darkMode: gameCard.darkMode
                    compact: true
                    text: "Retry Review"
                    enabled: !gameCard.history.openingReview && !gameCard.history.gameExportCoolingDown
                    onClicked: gameCard.history.retryReview(gameCard.modelData)
                }

                AppButton {
                    objectName: "historyFallbackExportPgn"
                    width: (reviewActions.width - reviewActions.spacing) / 2
                    darkMode: gameCard.darkMode
                    compact: true
                    text: "Export PGN"
                    enabled: !gameCard.history.openingReview
                    onClicked: gameCard.history.openPgnExport(gameCard.modelData.game_id, false)
                }
            }
        }
    }
}
