import QtQuick 2.9

// One finished game in Game History, laid out like a scoresheet row: a fixed
// result column (shape, word, rating change) the eye can run down, then the
// opponent and date, how the game was played, and how it ended.
// Long text gives way in a fixed order, so the opponent stays readable: the
// date moves down a line before the name elides, and the termination and
// opening wrap to a second line before they are cut between words.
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

    // --- Heading layout ---------------------------------------------------
    // The name, its rating, and the date share the first line when they fit.
    // Otherwise the date moves to the end of the meta line (or, if that line
    // is full, a second heading line); a name too long for the rating beside
    // it keeps the first line and the rating starts the second one. Only a
    // name wider than the whole line is elided.
    readonly property real headingGap: theme.spacingXs
    readonly property real nameNeed: Math.ceil(opponentName.implicitWidth)
    readonly property real ratingNeed: opponentRating.visible ? Math.ceil(opponentRating.implicitWidth) : 0
    // Sized for the wider of the date and "Opening…", so tapping a row never
    // moves its date to another line.
    readonly property real dateNeed: !dateLabel.visible ? 0
        : Math.ceil(Math.max(dateMetrics.advanceWidth, openingMetrics.advanceWidth))
    readonly property bool ratingOnFirstLine: ratingNeed === 0 ||
        nameNeed + headingGap + ratingNeed <= gameHeading.width
    readonly property real firstLineUsed: Math.min(nameNeed, gameHeading.width) +
        (ratingOnFirstLine && ratingNeed > 0 ? headingGap + ratingNeed : 0)
    readonly property bool dateOnFirstLine: dateNeed === 0 ||
        (ratingOnFirstLine && firstLineUsed + headingGap + dateNeed <= gameHeading.width)
    readonly property real metaNeed: Math.ceil(metaMetrics.advanceWidth) +
        (sideDisc.visible ? sideDisc.width + metaRow.spacing : 0)
    readonly property bool dateOnMetaLine: !dateOnFirstLine && ratingOnFirstLine && metaRow.visible &&
        metaNeed + headingGap + dateNeed <= metaRow.width
    readonly property bool dateOnSecondLine: !dateOnFirstLine && !dateOnMetaLine
    readonly property bool headingWraps: !ratingOnFirstLine || dateOnSecondLine
    readonly property string dateText: historyFormat.dateLabel(modelData.created_at_ms,
                                                               history ? history.referenceTimeMs : Date.now())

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
    // Natural single-line widths. The date is measured in its resting weight.
    TextMetrics { id: dateMetrics; font.family: theme.fontFamily; font.pixelSize: theme.fontSmall; text: gameCard.dateText }
    TextMetrics { id: openingMetrics; font.family: theme.fontFamily; font.pixelSize: theme.fontSmall; font.bold: true; text: "Opening…" }
    TextMetrics { id: metaMetrics; font: gameMeta.font; text: gameMeta.text }
    FontMetrics { id: detailsMetrics; font: gameDetails.font }

    function resultColor(result) {
        if (result === "win") return theme.historyWinText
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
        border.color: gameCard.opening && !tapArea.pressed ? theme.accentEdge : theme.text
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
            font.family: theme.fontFamily
            // A word wider than the column ("Unknown", 167 px at full size in
            // a 152 px column) steps down to fit, to the caption size at the
            // least, rather than losing its end.
            font.pixelSize: widestWord > width - 1
                ? Math.max(theme.fontCaption, Math.floor(theme.fontLabel * (width - 1) / widestWord)) : theme.fontLabel
            font.bold: true
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: theme.text
            // Reading the metrics' font ties this to it: the metrics take
            // their font after this is first worked out.
            readonly property real widestWord: {
                var metricsFont = resultWordMetrics.font
                var words = String(text).split(/\s+/)
                var widest = 0
                for (var i = 0; i < words.length; i++) widest = Math.max(widest, resultWordMetrics.advanceWidth(words[i]))
                return widest
            }
            FontMetrics { id: resultWordMetrics; font.family: theme.fontFamily; font.pixelSize: theme.fontLabel; font.bold: true }
        }

        // Bold, so the sign and digits hold up at reading distance; the sign,
        // not the color, says which way the rating moved.
        Text {
            id: ratingChange
            objectName: "historyRatingChange"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: historyFormat.ratingChangeLabel(gameCard.modelData)
            visible: text.length > 0
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: true
            color: gameCard.modelData.rating_diff > 0 ? theme.historyWinText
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

        // Opponent first, the thing a player scans for. The date normally
        // shares this line on the right (see the heading layout above).
        Item {
            id: gameHeading
            objectName: "historyGameHeading"
            width: parent.width
            readonly property real firstLineHeight: Math.max(opponentName.height,
                gameCard.dateOnFirstLine && dateLabel.visible ? dateLabel.height : 0)
            readonly property real secondLineHeight: Math.max(
                gameCard.ratingOnFirstLine ? 0 : opponentRating.height,
                gameCard.dateOnSecondLine && dateLabel.visible ? dateLabel.height : 0)
            height: firstLineHeight + (gameCard.headingWraps ? secondLineHeight : 0)

            Text {
                id: opponentName
                objectName: "historyOpponentName"
                x: 0
                y: 0
                width: Math.min(gameCard.nameNeed, Math.max(0, gameHeading.width -
                    (gameCard.ratingOnFirstLine && opponentRating.visible ? gameCard.ratingNeed + gameCard.headingGap : 0) -
                    (gameCard.dateOnFirstLine && dateLabel.visible ? gameCard.dateNeed + gameCard.headingGap : 0)))
                text: chessDisplay.opponentLabel(gameCard.modelData)
                textFormat: Text.PlainText
                maximumLineCount: 1
                font.family: theme.fontFamily
                font.pixelSize: theme.fontBody
                font.bold: true
                elide: Text.ElideRight
                color: theme.text
            }

            Text {
                id: opponentRating
                objectName: "historyOpponentRating"
                // Follows the painted name, so an elided name keeps its rating close.
                x: gameCard.ratingOnFirstLine
                    ? Math.min(opponentName.width, Math.ceil(opponentName.contentWidth)) + gameCard.headingGap : 0
                y: gameCard.ratingOnFirstLine
                    ? opponentName.y + opponentName.baselineOffset - baselineOffset : gameHeading.firstLineHeight
                width: Math.ceil(implicitWidth)
                // "?" marks a provisional rating, as Lichess's game list writes it.
                text: gameCard.modelData.opponent_rating ? "(" + gameCard.modelData.opponent_rating +
                    (gameCard.modelData.opponent_provisional === true ? "?" : "") + ")" : ""
                visible: text.length > 0
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: theme.fontBody
                color: theme.text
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
                y: Math.max(0, gameMeta.baselineOffset - gameMeta.font.pixelSize * 0.36 - height / 2)
                width: 26
                height: 26
                radius: 13
                border.width: 3
                color: side === "white" ? gameCard.whiteSideColor : gameCard.blackSideColor
                border.color: gameCard.darkMode ? gameCard.whiteSideColor : gameCard.blackSideColor
            }

            // Wraps rather than elides: "Rated" at the end matters as much as
            // the speed at the start. Lines break only between parts.
            Text {
                id: gameMeta
                objectName: "historyGameMeta"
                width: metaRow.width - (sideDisc.visible ? sideDisc.width + metaRow.spacing : 0) -
                    (gameCard.dateOnMetaLine ? gameCard.dateNeed + gameCard.headingGap : 0)
                text: historyFormat.wrapBetweenParts(historyFormat.metaLabel(gameCard.modelData))
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.text
            }
        }

        // Termination and opening. Long openings take a second line, and only
        // then are cut between words: "Orthodox Defense…", not "Orth…".
        Text {
            id: gameDetails
            objectName: "historyGameDetails"
            readonly property string fullText: historyFormat.detailsLabel(gameCard.modelData)
            readonly property int lineLimit: 2
            width: parent.width
            text: {
                // advanceWidth() is a call, so name the font to re-fit when it changes.
                var metricsFont = detailsMetrics.font
                return historyFormat.fitAtWordBoundary(fullText, function(candidate) {
                    // A pixel of slack for rounding between metrics and layout.
                    return historyFormat.fitsLines(candidate, gameDetails.width - 2, gameDetails.lineLimit,
                                                   function(line) { return detailsMetrics.advanceWidth(line) })
                })
            }
            visible: text.length > 0
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            maximumLineCount: lineLimit
            elide: Text.ElideRight
            font.family: theme.fontFamily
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
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        Text {
            objectName: "historyReviewUnavailable"
            width: parent.width
            visible: !gameCard.canReview
            text: gameCard.canExport ? "Review unavailable · Export PGN" : "Review unavailable"
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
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
                    text: "Retry review"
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

    // The date sits at the right edge of whichever line holds it, aligned to
    // that line's baseline. Outside the column so moving it adds no row.
    Text {
        id: dateLabel
        objectName: "historyGameDate"
        readonly property Item lineText: gameCard.dateOnMetaLine ? gameMeta
            : gameCard.dateOnFirstLine ? opponentName
            : (gameCard.ratingOnFirstLine ? null : opponentRating)
        readonly property real lineTop: rowContent.y + (gameCard.dateOnMetaLine ? metaRow.y
            : gameHeading.y + (gameCard.dateOnFirstLine ? 0 : gameHeading.firstLineHeight))
        x: rowContent.x + rowContent.width - width
        y: lineText ? lineTop + lineText.y - (lineText === opponentRating ? gameHeading.firstLineHeight : 0) +
                      lineText.baselineOffset - baselineOffset
                    : lineTop
        width: Math.min(Math.ceil(implicitWidth), rowContent.width)
        text: gameCard.opening ? "Opening…" : gameCard.dateText
        visible: text.length > 0
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        font.bold: gameCard.opening
        elide: Text.ElideRight
        color: gameCard.opening ? theme.text : theme.textMuted
    }
}
