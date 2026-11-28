import QtQuick 2.9

Rectangle {
    id: gameHistoryScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: gameHistoryScreen.darkMode }
    ChessDisplay { id: chessDisplay }
    property var backendSender
    property var nextRequestId
    property var navigateTo
    property bool darkMode: false
    // Pushed in by main.qml (see its own selectGameForReview) -- sends
    // RequestGameMoves *and* remembers the tapped row's own summary so
    // GameReviewScreen's header can show who was played, not just moves/fens.
    property var selectGameForReview
    property var cancelGameReview
    property var openPgnExport
    property var games: []
    // "all"/"rated"/"casual" -- "all" sends rated: null, matching GET
    // /api/games/user's own default of no rated/casual filter at all.
    property string filterRated: "all"
    property string filterSpeed: "all"
    // "all"/"white"/"black" -- that endpoint's own `color` query param.
    property string filterColor: "all"
    property string errorMessage: ""
    property string draftPgnGameId: ""
    readonly property bool showDraftPgnFallback: !!draftPgnGameId && !!errorMessage && !!openPgnExport &&
        !games.some(function(game) {
            return game.game_id === draftPgnGameId && (game.review_supported === false || game.pgn_fallback === true)
        })
    property string loadError: ""
    property string olderLoadError: ""
    property bool hasUnavailableGames: false
    property bool olderPageEmpty: false
    readonly property string olderPageNotice: olderLoadError ||
        (olderPageEmpty && !historyCoolingDown ? "No new games on that page." : "")
    property var nextHistoryCursor: null
    property double historyRetryAt: 0
    property string historyCooldownMessage: ""
    readonly property bool historyCoolingDown: historyRetryAt > 0
    property int pendingHistoryRequest: 0
    property bool loading: true
    readonly property bool loadingOlder: pendingHistoryRequest > 0 && !loading
    property bool openingReview: false
    property bool gameExportCoolingDown: false
    property bool showFilters: false
    property string draftRated: "all"
    property string draftSpeed: "all"
    property string draftColor: "all"
    property var restoredPosition: null
    property bool revealOlderFooterPending: false

    // Indices preserve existing cards on append and keep nested analysis in games.
    // An array model rebuilds cards, while a full ListModel mirrors game data.
    ListModel { id: historyCardIndices }

    onGamesChanged: syncHistoryCardIndices()
    onBackendSenderChanged: if (loading) requestFiltered()
    onNextRequestIdChanged: if (loading) requestFiltered()
    Component.onDestruction: {
        if (gameHistoryScreen.pendingHistoryRequest > 0 && gameHistoryScreen.backendSender) {
            gameHistoryScreen.backendSender({type: "CancelGameHistory",
                                             request_id: gameHistoryScreen.pendingHistoryRequest})
        }
    }

    function captureHistoryPosition(reviewedGameId) {
        var reviewedIndex = reviewedGameId ? games.findIndex(function(game) {
            return game.game_id === reviewedGameId
        }) : -1
        if (historyList.contentY > 0 || reviewedIndex >= 0) {
            historyColumn.forceLayout()
            var index = 0
            for (; index < historyRows.count; index++) {
                var row = historyRows.itemAt(index)
                if (row && row.y + row.height > historyList.contentY) break
            }
            var anchor = historyRows.itemAt(index) || olderGamesButton
            if (anchor.visible) {
                return {index: index, inset: Math.max(0, historyList.contentY - anchor.y),
                        reviewedIndex: reviewedIndex, width: historyList.width,
                        pageHeight: historyList.pageHeight}
            }
        }
        return null
    }

    function captureHistoryVisit(reviewedGameId, archiveFields) {
        // Keep the loaded visit and a row-relative position. Refetching can reorder
        // the list, and keeping the whole screen alive leaves its UI mounted.
        var position = captureHistoryPosition(reviewedGameId)
        var updatedGames = games.map(function(game) {
            if (game.game_id !== reviewedGameId || (!archiveFields && game.pgn_fallback !== true))
                return game
            var updated = Object.assign({}, game, archiveFields)
            if (updated.pgn_fallback === true) updated.pgn_fallback = false
            return updated
        })
        if (archiveFields &&
                ((archiveFields.your_color && filterColor !== "all" && filterColor !== archiveFields.your_color) ||
                 (archiveFields.speed && filterSpeed !== "all" && filterSpeed !== archiveFields.speed) ||
                 (typeof archiveFields.rated === "boolean" && filterRated !== "all" &&
                  archiveFields.rated !== (filterRated === "rated")))) {
            var removed = updatedGames.findIndex(function(game) { return game.game_id === reviewedGameId })
            if (removed >= 0) {
                // Keep the closest surviving anchor when corrected metadata excludes the row.
                updatedGames.splice(removed, 1)
                if (position) {
                    if (removed < position.index) position.index -= 1
                    else if (removed === position.index) {
                        if (removed === updatedGames.length && !nextHistoryCursor)
                            position.index = Math.max(0, removed - 1)
                        position.inset = 0
                    }
                    position.reviewedIndex = -1
                }
            }
        }
        return {
            filterRated: filterRated,
            filterSpeed: filterSpeed,
            filterColor: filterColor,
            games: updatedGames,
            loading: loading,
            loadError: loadError,
            olderLoadError: olderLoadError,
            hasUnavailableGames: hasUnavailableGames,
            olderPageEmpty: olderPageEmpty,
            nextHistoryCursor: nextHistoryCursor,
            restoredPosition: position
        }
    }

    function anchorReviewCard(gameId) {
        var position = captureHistoryPosition(gameId)
        if (position) {
            var card = historyRows.itemAt(position.reviewedIndex)
            // A page number can lose its last card after reflow. Revealing an
            // off-page card would undo paging while the request was pending.
            if (card && card.headingOnPage) {
                position.index = position.reviewedIndex
                position.inset = 0
            } else {
                position.reviewedIndex = -1
            }
        }
        restoredPosition = position
    }

    function restorePosition() {
        var position = restoredPosition
        if (!position) return
        // On resize, the reviewed game can move off the old page. Retaining the
        // old pixel offset or page number would both lose the selected card.
        if (position.reviewedIndex >= 0 &&
                (position.width !== historyList.width || position.pageHeight !== historyList.pageHeight)) {
            var reviewed = historyRows.itemAt(position.reviewedIndex)
            if (reviewed) {
                historyList.moveTo(reviewed.y)
                return
            }
        }
        // A footer-only page uses the first index past the games. After append,
        // that index is the first older game, which belongs at this position.
        var row = historyRows.itemAt(position.index) || olderGamesButton
        if (row.visible) historyList.moveTo(row.y + Math.min(position.inset, row.height - 1))
    }

    function updateHistoryPageStops() {
        if (!historyColumn) return
        historyList.pageStops = historyList.rowPageStops(historyColumn.children)
        restorePosition()
    }

    function requestFiltered() {
        if (!gameHistoryScreen.backendSender || !gameHistoryScreen.nextRequestId) return
        if (gameHistoryScreen.cancelGameReview) gameHistoryScreen.cancelGameReview()
        gameHistoryScreen.loading = !gameHistoryScreen.historyCoolingDown
        gameHistoryScreen.errorMessage = ""
        gameHistoryScreen.loadError = gameHistoryScreen.historyCoolingDown
            ? gameHistoryScreen.historyCooldownMessage || gameHistoryScreen.olderLoadError || gameHistoryScreen.loadError ||
              "Lichess limited game history requests."
            : ""
        gameHistoryScreen.olderLoadError = ""
        gameHistoryScreen.hasUnavailableGames = false
        gameHistoryScreen.olderPageEmpty = false
        gameHistoryScreen.revealOlderFooterPending = false
        gameHistoryScreen.nextHistoryCursor = null
        gameHistoryScreen.restoredPosition = null
        gameHistoryScreen.games = []
        if (!gameHistoryScreen.historyCoolingDown) sendHistoryRequest(null)
    }

    function loadOlderGames() {
        if (!nextHistoryCursor || pendingHistoryRequest || openingReview || historyCoolingDown) return
        revealOlderFooterPending = false
        olderLoadError = ""
        olderPageEmpty = false
        sendHistoryRequest(nextHistoryCursor)
    }

    function olderButtonInView() {
        return olderGamesButton.visible &&
            olderGamesButton.y >= historyList.contentY - historyList.positionTolerance &&
            olderGamesButton.y + olderGamesButton.height <=
                historyList.contentY + historyList.pageHeight + historyList.positionTolerance
    }

    function showOlderLoadError(message) {
        // Measure before the wrapping row grows. A fixed height clips the
        // error, and revealing the footer unconditionally interrupts paging.
        revealOlderFooterPending = olderButtonInView()
        olderLoadError = message
    }

    function revealOlderFooter() {
        if (!revealOlderFooterPending) return
        revealOlderFooterPending = false
        if (!olderPageNotice || !olderGamesButton.visible || olderButtonInView()) return
        restoredPosition = null
        historyList.showPageContaining(olderGamesButton.y, olderGamesButton.height)
    }

    function sendHistoryRequest(cursor) {
        gameHistoryScreen.pendingHistoryRequest = gameHistoryScreen.nextRequestId()
        var request = {
            type: "RequestGameHistory",
            request_id: gameHistoryScreen.pendingHistoryRequest,
            rated: gameHistoryScreen.filterRated === "all" ? null : gameHistoryScreen.filterRated === "rated",
            speed: gameHistoryScreen.filterSpeed === "all" ? null : gameHistoryScreen.filterSpeed,
            color: gameHistoryScreen.filterColor === "all" ? null : gameHistoryScreen.filterColor
        }
        if (cursor) request.cursor = cursor
        gameHistoryScreen.backendSender(request)
    }

    function applyHistoryPage(newGames, older) {
        var seen = new Set(older ? games.map(function(game) { return game.game_id }) : [])
        var unique = newGames.filter(function(game) {
            if (seen.has(game.game_id)) return false
            seen.add(game.game_id)
            return true
        })
        if (older) {
            if (!unique.length) return
            restoredPosition = captureHistoryPosition()
            games = games.concat(unique)
        } else {
            games = unique
        }
    }

    function syncHistoryCardIndices() {
        var previousCount = historyCardIndices.count
        var currentCount = games.length
        if (currentCount < previousCount) {
            historyCardIndices.remove(currentCount, previousCount - currentCount)
        } else if (currentCount > previousCount) {
            var addedIndices = []
            for (var index = previousCount; index < currentCount; index++) {
                addedIndices.push({gameIndex: index})
            }
            historyCardIndices.append(addedIndices)
        }
    }

    function capitalized(value) {
        return value.charAt(0).toUpperCase() + value.slice(1)
    }

    function filterSummary() {
        var gameType = filterRated === "all" ? "All games" : capitalized(filterRated)
        var speed = filterSpeed === "all" ? "All speeds" : chessDisplay.speedLabel(filterSpeed)
        var side = filterColor === "all" ? "Both sides" : "Played " + capitalized(filterColor)
        return gameType + " · " + speed + " · " + side
    }

    function openFilters() {
        // The draft takes focus immediately. Waiting for Apply leaves a
        // window for Review to replace the dialog, and disabling Filters traps the user in the wait.
        if (cancelGameReview) cancelGameReview()
        draftRated = filterRated
        draftSpeed = filterSpeed
        draftColor = filterColor
        showFilters = true
    }

    function applyFilters() {
        var changed = filterRated !== draftRated ||
            filterSpeed !== draftSpeed || filterColor !== draftColor
        filterRated = draftRated
        filterSpeed = draftSpeed
        filterColor = draftColor
        showFilters = false
        if (changed) requestFiltered()
    }

    function resultColor(result) {
        if (result === "win") return theme.winText
        if (result === "loss") return theme.lossText
        return theme.drawText
    }

    Column {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        spacing: theme.spacingSmall

        AppPageHeader {
            objectName: "historyHeader"
            width: parent.width
            darkMode: gameHistoryScreen.darkMode
            eyebrow: "Archive"
            title: "Game history"
            detail: gameHistoryScreen.openingReview ? "Opening game…"
                : gameHistoryScreen.loading ? "Loading your games"
                : gameHistoryScreen.gameExportCoolingDown ? "Game exports available shortly"
                : gameHistoryScreen.games.length === 1 ? "1 game loaded"
                : gameHistoryScreen.games.length > 1 ? gameHistoryScreen.games.length + " games loaded" : ""
        }

        // Drafting in a dialog avoids a network request on every tap; instant
        // filters chatter, while a separate filter screen loses archive context.
        MenuRow {
            width: parent.width
            darkMode: gameHistoryScreen.darkMode
            title: "Filters"
            subtitle: gameHistoryScreen.filterSummary()
            marker: "Change"
            onClicked: gameHistoryScreen.openFilters()
        }

        Text {
            visible: gameHistoryScreen.loading ||
                (gameHistoryScreen.games.length === 0 && !gameHistoryScreen.loadError &&
                 !gameHistoryScreen.olderPageEmpty && !gameHistoryScreen.hasUnavailableGames)
            text: gameHistoryScreen.loading ? "Loading games..."
                : gameHistoryScreen.nextHistoryCursor ? "No games to show on this page."
                : "No games match these filters."
            font.pixelSize: theme.fontBody
            color: theme.text
        }

        Text {
            objectName: "historyUnavailableGamesNotice"
            visible: gameHistoryScreen.hasUnavailableGames
            text: "Some games have an invalid Lichess ID and cannot be opened."
            width: parent.width
            wrapMode: Text.Wrap
            color: theme.textMuted
            font.pixelSize: theme.fontBody
        }

        Text {
            objectName: "historyErrorNotice"
            visible: text.length > 0
            text: gameHistoryScreen.showDraftPgnFallback ? gameHistoryScreen.errorMessage
                : gameHistoryScreen.loadError || gameHistoryScreen.errorMessage
            font.pixelSize: theme.fontBody
            color: theme.errorText
            wrapMode: Text.Wrap
            width: parent.width
            textFormat: Text.PlainText
        }
        AppButton {
            objectName: "historyDraftExportPgn"
            width: parent.width
            compact: true
            visible: gameHistoryScreen.showDraftPgnFallback
            enabled: !gameHistoryScreen.gameExportCoolingDown && !gameHistoryScreen.openingReview
            text: gameHistoryScreen.gameExportCoolingDown ? "Retry available shortly" : "Export PGN"
            onClicked: gameHistoryScreen.openPgnExport(gameHistoryScreen.draftPgnGameId, false)
        }
        AppButton {
            objectName: "retryGameHistoryButton"
            width: parent.width
            compact: true
            visible: gameHistoryScreen.loadError.length > 0
            enabled: !gameHistoryScreen.historyCoolingDown
            text: gameHistoryScreen.historyCoolingDown ? "Retry available shortly" : "Retry"
            onClicked: gameHistoryScreen.requestFiltered()
        }
    }

    AppButton {
        id: backButton
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottomMargin: theme.pageSideMargin
        width: Math.min(parent.width - theme.pageSideMargin * 2,
                        Math.max(theme.textFieldWidthMedium, naturalWidth))
        compact: true
        text: "Back to Home"
        onClicked: gameHistoryScreen.navigateTo("HomeScreen.qml")
    }

    EinkPagedFlickable {
        id: historyList
        objectName: "historyList"
        // Anchored between the filter header and the Back button instead of a
        // fixed "parent.height - N" offset -- the filter Flows above can wrap to
        // an extra line depending on content width, which a magic-number height
        // wouldn't account for.
        anchors.top: header.bottom
        anchors.topMargin: theme.spacingSmall
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: backButton.top
        anchors.margins: theme.pageSideMargin
        anchors.bottomMargin: theme.spacingSmall
        contentHeight: historyColumn.height
        keepRowsTogether: true
        onPageHeightChanged: gameHistoryScreen.updateHistoryPageStops()
        onPageNavigationRequested: {
            gameHistoryScreen.restoredPosition = null
            gameHistoryScreen.revealOlderFooterPending = false
        }

        Column {
            id: historyColumn
            width: parent.width
            spacing: theme.spacingSmall
            // Nested rows can reflow after their first layout at the Loader's width.
            onPositioningComplete: {
                gameHistoryScreen.updateHistoryPageStops()
                if (gameHistoryScreen.revealOlderFooterPending)
                    Qt.callLater(gameHistoryScreen.revealOlderFooter)
            }

            Repeater {
                id: historyRows
                model: historyCardIndices

                Rectangle {
                id: gameCard
                objectName: "historyGameRow"
                required property int gameIndex
                readonly property var modelData: gameHistoryScreen.games[gameIndex] || ({})
                readonly property var analysis: modelData.your_analysis || null
                readonly property bool canReview: modelData.review_supported !== false
                readonly property bool canExport: !!gameHistoryScreen.openPgnExport && !!modelData.game_id
                readonly property bool showReviewActions: modelData.pgn_fallback === true && canReview && canExport
                readonly property real headingTop: y + rowContent.y + gameHeading.y - historyList.contentY
                readonly property bool headingOnPage: headingTop >= -historyList.positionTolerance &&
                    headingTop + gameHeading.height <= historyList.visiblePageHeight + historyList.positionTolerance
                width: parent.width
                // Never thinner than the shared list-row touch floor, however
                // little text a row happens to have.
                height: Math.max(rowContent.height + theme.spacingMedium, theme.listRowHeight)
                color: theme.cardBackground
                border.width: 1
                border.color: theme.cardBorder
                radius: theme.cardRadius
                clip: true

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: theme.sectionRailWidth
                    color: gameHistoryScreen.resultColor(modelData.result)
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: gameCard.headingOnPage && !gameCard.showReviewActions &&
                        (gameCard.canReview ? !gameHistoryScreen.gameExportCoolingDown : gameCard.canExport)
                    onClicked: {
                        if (gameHistoryScreen.errorMessage) gameHistoryScreen.anchorReviewCard(modelData.game_id)
                        gameHistoryScreen.errorMessage = ""
                        if (gameCard.canReview) gameHistoryScreen.selectGameForReview(modelData)
                        else gameHistoryScreen.openPgnExport(modelData.game_id, false)
                    }
                }

                Column {
                    id: rowContent
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: theme.spacingSmall + theme.sectionRailWidth
                    anchors.rightMargin: theme.spacingXs
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: theme.spacingXs

                    Flow {
                        id: gameHeading
                        width: parent.width
                        spacing: theme.spacingXs
                        Row {
                            id: resultRow
                            spacing: theme.spacingXs

                            Text {
                                objectName: "historyResult"
                                width: Math.min(Math.ceil(implicitWidth), Math.max(0, gameHeading.width -
                                    (ratingChange.visible ? ratingChange.width + resultRow.spacing : 0)))
                                text: chessDisplay.resultLabel(modelData.result)
                                font.pixelSize: theme.fontBody
                                font.bold: true
                                elide: Text.ElideRight
                                color: gameHistoryScreen.resultColor(modelData.result)
                            }

                            Text {
                                id: ratingChange
                                objectName: "historyRatingChange"
                                width: Math.ceil(implicitWidth)
                                visible: modelData.result !== "aborted" && modelData.rated !== false &&
                                    modelData.rating_diff !== null && modelData.rating_diff !== undefined
                                text: visible ? (modelData.rating_diff > 0 ? "+" : "") + modelData.rating_diff : ""
                                font.pixelSize: theme.fontBody
                                color: modelData.rating_diff > 0 ? theme.winText
                                    : (modelData.rating_diff < 0 ? theme.lossText : theme.textMuted)
                            }
                        }

                        Row {
                            id: opponentRow
                            spacing: theme.spacingXs
                            readonly property real inlineWidth: gameHeading.width - resultRow.width - gameHeading.spacing
                            readonly property real ratingSpace: opponentRating.visible ? opponentRating.width + spacing : 0
                            // Let the identity wrap as a unit on narrow rows. Smaller text
                            // hurts legibility and a permanent second line wastes space.
                            readonly property real availableWidth: inlineWidth >= ratingSpace + theme.fontBody * 3
                                ? inlineWidth : gameHeading.width

                            Text {
                                objectName: "historyOpponentName"
                                // Cap only the name after rounding up. A shared label can
                                // hide the rating, and rounding down clips fitting names.
                                width: Math.min(Math.ceil(implicitWidth), Math.max(0, opponentRow.availableWidth -
                                    opponentRow.ratingSpace))
                                text: chessDisplay.opponentLabel(modelData)
                                textFormat: Text.PlainText
                                maximumLineCount: 1
                                font.pixelSize: theme.fontBody
                                elide: Text.ElideRight
                                color: theme.text
                            }

                            Text {
                                id: opponentRating
                                objectName: "historyOpponentRating"
                                width: Math.ceil(implicitWidth)
                                text: modelData.opponent_rating ? "(" + modelData.opponent_rating + ")" : ""
                                visible: text.length > 0
                                font.pixelSize: theme.fontBody
                                color: theme.text
                            }
                        }
                    }

                    Text {
                        objectName: "historyGameDetails"
                        text: chessDisplay.archiveDetailsLabel(modelData)
                        visible: text.length > 0
                        textFormat: Text.PlainText
                        font.pixelSize: theme.fontSmall
                        wrapMode: Text.WordWrap
                        width: rowContent.width
                        color: theme.textMuted
                    }

                    Text {
                        objectName: "historyAnalysis"
                        visible: text.length > 0
                        text: chessDisplay.playerAnalysisLabel(gameCard.analysis, false)
                        font.pixelSize: theme.fontSmall
                        wrapMode: Text.WordWrap
                        width: rowContent.width
                        color: theme.textMuted
                    }

                    Text {
                        objectName: "historyReviewUnavailable"
                        visible: !gameCard.canReview
                        text: gameCard.canExport ? "Review unavailable · Export PGN" : "Review unavailable"
                        font.pixelSize: theme.fontSmall
                        width: rowContent.width
                        wrapMode: Text.WordWrap
                        color: theme.textMuted
                    }

                    // Keep both choices with the failed game. A shared banner
                    // can outlive its card, and switching the card loses retry.
                    Flow {
                        width: parent.width
                        spacing: theme.spacingXs
                        visible: gameCard.showReviewActions

                        AppButton {
                            objectName: "historyRetryReview"
                            text: "Retry Review"
                            compact: true
                            enabled: !gameHistoryScreen.openingReview && !gameHistoryScreen.gameExportCoolingDown
                            onClicked: {
                                gameHistoryScreen.anchorReviewCard(gameCard.modelData.game_id)
                                gameHistoryScreen.errorMessage = ""
                                gameHistoryScreen.selectGameForReview(gameCard.modelData)
                            }
                        }

                        AppButton {
                            objectName: "historyFallbackExportPgn"
                            text: "Export PGN"
                            compact: true
                            enabled: !gameHistoryScreen.openingReview
                            onClicked: gameHistoryScreen.openPgnExport(gameCard.modelData.game_id, false)
                        }
                    }
                }
                }
            }

            // Load on demand at the end of the list. Automatic loads fetch
            // unrequested games, and a pinned footer takes space on every page.
            MenuRow {
                id: olderGamesButton
                objectName: "loadOlderGamesButton"
                width: historyColumn.width
                minimumHeight: theme.buttonMinHeight + theme.spacingSmall
                visible: gameHistoryScreen.nextHistoryCursor !== null
                darkMode: gameHistoryScreen.darkMode
                enabled: !gameHistoryScreen.loadingOlder && !gameHistoryScreen.openingReview &&
                         !gameHistoryScreen.historyCoolingDown
                title: gameHistoryScreen.loadingOlder ? "Loading older games…"
                    : gameHistoryScreen.historyCoolingDown ? "Retry available shortly"
                    : gameHistoryScreen.olderLoadError ? "Retry loading older games" : "Load older games"
                subtitle: gameHistoryScreen.olderPageNotice
                wrapSubtitle: true
                onClicked: gameHistoryScreen.loadOlderGames()
            }
        }
    }

    AppDialog {
        anchors.fill: parent
        visible: gameHistoryScreen.showFilters
        darkMode: gameHistoryScreen.darkMode
        title: "Filter games"
        onDismissed: gameHistoryScreen.showFilters = false

        Text { text: "Game type"; font.pixelSize: theme.fontLabel; color: theme.textMuted }
        Flow {
            width: parent.width
            spacing: theme.spacingXs
            Repeater {
                model: ["all", "rated", "casual"]
                AppButton {
                    required property string modelData
                    text: gameHistoryScreen.capitalized(modelData)
                    highlighted: gameHistoryScreen.draftRated === modelData
                    onClicked: gameHistoryScreen.draftRated = modelData
                }
            }
        }

        Text { text: "Speed"; font.pixelSize: theme.fontLabel; color: theme.textMuted }
        Flow {
            width: parent.width
            spacing: theme.spacingXs
            Repeater {
                model: ["all", "ultraBullet", "bullet", "blitz", "rapid", "classical", "correspondence"]
                AppButton {
                    required property string modelData
                    objectName: "historySpeed_" + modelData
                    text: modelData === "all" ? "All" : chessDisplay.speedLabel(modelData)
                    highlighted: gameHistoryScreen.draftSpeed === modelData
                    onClicked: gameHistoryScreen.draftSpeed = modelData
                }
            }
        }

        Text { text: "Side"; font.pixelSize: theme.fontLabel; color: theme.textMuted }
        Flow {
            width: parent.width
            spacing: theme.spacingXs
            Repeater {
                model: ["all", "white", "black"]
                AppButton {
                    required property string modelData
                    text: gameHistoryScreen.capitalized(modelData)
                    highlighted: gameHistoryScreen.draftColor === modelData
                    onClicked: gameHistoryScreen.draftColor = modelData
                }
            }
        }

        AppButton {
            width: parent.width
            text: "Reset filters"
            onClicked: {
                gameHistoryScreen.draftRated = "all"
                gameHistoryScreen.draftSpeed = "all"
                gameHistoryScreen.draftColor = "all"
            }
        }

        AppButton {
            width: parent.width
            text: "Show games"
            highlighted: true
            onClicked: gameHistoryScreen.applyFilters()
        }
    }

    function handleMessage(msg) {
        if (msg.type === "GameHistory" || msg.type === "GameHistoryFailed") {
            if (msg.request_id !== gameHistoryScreen.pendingHistoryRequest) return
            var older = gameHistoryScreen.loadingOlder
            gameHistoryScreen.pendingHistoryRequest = 0
            gameHistoryScreen.loading = false
            if (msg.type === "GameHistory") {
                var previousCount = gameHistoryScreen.games.length
                if (msg.has_unavailable_games === true) gameHistoryScreen.hasUnavailableGames = true
                gameHistoryScreen.applyHistoryPage(msg.games || [], older)
                gameHistoryScreen.nextHistoryCursor = msg.next_cursor || null
                if (older && gameHistoryScreen.nextHistoryCursor && gameHistoryScreen.games.length === previousCount) {
                    // Keep the result with the next action. A header notice is
                    // separate from the footer, and auto-paging adds unrequested reads.
                    gameHistoryScreen.revealOlderFooterPending = olderButtonInView()
                    gameHistoryScreen.olderPageEmpty = true
                }
            } else {
                if (older) gameHistoryScreen.showOlderLoadError(msg.message || "Lichess could not load older games.")
                else gameHistoryScreen.loadError = msg.message || "Lichess could not load game history."
            }
        } else if (msg.type === "GameMovesFailed") {
            gameHistoryScreen.anchorReviewCard(msg.game_id)
            gameHistoryScreen.draftPgnGameId = msg.draft_recovery &&
                (msg.review_supported === false || msg.pgn_fallback === true) ? msg.game_id : ""
            if (msg.review_supported === false || msg.pgn_fallback === true) {
                var updates = msg.review_supported === false ? {review_supported: false} : {pgn_fallback: true}
                gameHistoryScreen.games = gameHistoryScreen.games.map(function(game) {
                    return game.game_id === msg.game_id
                        ? Object.assign({}, game, updates) : game
                })
            }
            gameHistoryScreen.errorMessage = msg.message
        }
    }
}
