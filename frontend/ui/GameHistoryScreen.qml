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
    // An older read that ended the archive without a new game: the button
    // goes, so the list's end says why rather than the tap seeming lost.
    property bool olderPagesEnded: false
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
    // The row whose Review is downloading; cleared when the request settles.
    property string openingGameId: ""
    // Row dates are measured once per visit. A ticking clock would redraw
    // every visible row on the panel for a label that changes by minutes.
    property double referenceTimeMs: Date.now()
    readonly property bool filtersActive: filterRated !== "all" || filterSpeed !== "all" || filterColor !== "all"

    // Indices preserve existing cards on append and keep nested analysis in games.
    // An array model rebuilds cards, while a full ListModel mirrors game data.
    ListModel { id: historyCardIndices }

    onGamesChanged: syncHistoryCardIndices()
    onOpeningReviewChanged: if (!openingReview) openingGameId = ""
    onBackendSenderChanged: if (loading) requestFiltered()
    onNextRequestIdChanged: if (loading) requestFiltered()
    // A queued reveal returns once the screen is let go (SeekScreen.discarded).
    property bool discarded: false
    Component.onDestruction: {
        gameHistoryScreen.discarded = true
        cancelPendingHistory()
    }

    function cancelPendingHistory() {
        if (gameHistoryScreen.pendingHistoryRequest > 0 && gameHistoryScreen.backendSender) {
            gameHistoryScreen.backendSender({type: "CancelGameHistory",
                                             request_id: gameHistoryScreen.pendingHistoryRequest})
        }
        gameHistoryScreen.pendingHistoryRequest = 0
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
            olderPagesEnded: olderPagesEnded,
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
        gameHistoryScreen.olderPagesEnded = false
        gameHistoryScreen.revealOlderFooterPending = false
        gameHistoryScreen.nextHistoryCursor = null
        gameHistoryScreen.restoredPosition = null
        gameHistoryScreen.games = []
        // A read still out was for the old filters. A new read replaces it;
        // during a wait nothing replaces it, so its late page would land in
        // the new list as older games.
        if (gameHistoryScreen.historyCoolingDown) cancelPendingHistory()
        else sendHistoryRequest(null)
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
        if (gameHistoryScreen.discarded || !revealOlderFooterPending) return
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

    // Row tap: Review when supported, otherwise straight to PGN export.
    function activateGame(game) {
        if (errorMessage) anchorReviewCard(game.game_id)
        errorMessage = ""
        if (game.review_supported !== false) startReview(game)
        else openPgnExport(game.game_id, false)
    }

    function retryReview(game) {
        anchorReviewCard(game.game_id)
        errorMessage = ""
        startReview(game)
    }

    function startReview(game) {
        // Mark the tapped row while the replay downloads. A header-only
        // notice loses which game was chosen on a page of similar rows.
        openingGameId = game.game_id || ""
        selectGameForReview(game)
        if (!openingReview) openingGameId = ""
    }

    // Only the filters that narrow the list. Spelling out every default made
    // the unfiltered state read as busily as a filtered one.
    function activeFilterSummary() {
        var parts = []
        if (filterRated !== "all") parts.push(capitalized(filterRated))
        if (filterSpeed !== "all") parts.push(chessDisplay.speedLabel(filterSpeed))
        if (filterColor !== "all") parts.push("Played " + capitalized(filterColor))
        return parts.length ? parts.join(" · ") : "All games"
    }

    function resetDraftFilters() {
        draftRated = "all"
        draftSpeed = "all"
        draftColor = "all"
    }

    // One tap out of a filtered-empty list, without reopening the dialog.
    function clearFilters() {
        if (!filtersActive) return
        filterRated = "all"
        filterSpeed = "all"
        filterColor = "all"
        requestFiltered()
    }

    Column {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        spacing: theme.spacingSmall

        // The top bar names the screen; this line keeps only the archive's
        // state under it, so the list starts right below the bar.
        Text {
            objectName: "historyHeader"
            // While loading, the list area itself says so ("Loading your
            // games…"); repeating it here read twice on one screen.
            readonly property string detail: gameHistoryScreen.openingReview ? "Opening game…"
                : gameHistoryScreen.loading ? ""
                : gameHistoryScreen.gameExportCoolingDown ? "Game exports available shortly"
                : gameHistoryScreen.games.length === 1 ? "1 game loaded"
                : gameHistoryScreen.games.length > 1 ? gameHistoryScreen.games.length + " games loaded" : ""
            width: parent.width
            visible: detail.length > 0
            text: detail
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        // Drafting in a dialog avoids a network request on every tap; instant
        // filters chatter, while a separate filter screen loses archive context.
        // One touch-height bar keeps the current filter in view without the
        // two-line menu row it replaced.
        Rectangle {
            id: filterBar
            objectName: "historyFilterBar"
            width: parent.width
            height: theme.touchTarget
            radius: theme.compactControlRadius
            color: filterTap.pressed ? theme.text : theme.buttonBackground
            // Active filters thicken the outline rather than fill the bar: the
            // state stays obvious without a large tinted area on the panel.
            border.width: gameHistoryScreen.filtersActive ? 3 : 1
            border.color: gameHistoryScreen.filtersActive || filterTap.pressed ? theme.text : theme.buttonBorder

            Text {
                id: filterLabel
                anchors.left: parent.left
                anchors.leftMargin: theme.spacingSmall
                anchors.verticalCenter: parent.verticalCenter
                text: "Showing"
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: filterTap.pressed ? theme.background : theme.textMuted
            }

            Text {
                objectName: "historyFilterSummary"
                anchors.left: filterLabel.right
                anchors.leftMargin: theme.spacingXs
                anchors.right: filterAction.left
                anchors.rightMargin: theme.spacingSmall
                anchors.baseline: filterLabel.baseline
                text: gameHistoryScreen.activeFilterSummary()
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                font.bold: gameHistoryScreen.filtersActive
                elide: Text.ElideRight
                color: filterTap.pressed ? theme.background : theme.text
            }

            // Sentence case, with an ellipsis because a choice follows; the
            // whole bar is the target.
            Text {
                id: filterAction
                objectName: "historyFilterAction"
                anchors.right: parent.right
                anchors.rightMargin: theme.spacingSmall
                anchors.baseline: filterLabel.baseline
                text: "Filter…"
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                font.bold: true
                color: filterTap.pressed ? theme.background : theme.text
            }

            MouseArea {
                id: filterTap
                anchors.fill: parent
                onClicked: gameHistoryScreen.openFilters()
            }

            EinkRefreshArea {
                anchors.fill: parent
                displayMethod: filterTap.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
            }
        }

        // Load and Review failures stay above the list with their recovery
        // action. An outline marks the notice without a tinted fill.
        Rectangle {
            id: errorPanel
            objectName: "historyErrorPanel"
            width: parent.width
            visible: errorNotice.text.length > 0
            height: visible ? errorColumn.height + theme.spacingSmall * 2 : 0
            radius: theme.cardRadius
            color: "transparent"
            border.width: 2
            border.color: theme.errorText

            Column {
                id: errorColumn
                x: theme.spacingSmall
                y: theme.spacingSmall
                width: parent.width - theme.spacingSmall * 2
                spacing: theme.spacingXs

                Text {
                    id: errorNotice
                    objectName: "historyErrorNotice"
                    text: gameHistoryScreen.showDraftPgnFallback ? gameHistoryScreen.errorMessage
                        : gameHistoryScreen.loadError || gameHistoryScreen.errorMessage
                    width: parent.width
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontBody
                    color: theme.errorText
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }

                AppButton {
                    objectName: "historyDraftExportPgn"
                    width: parent.width
                    compact: true
                    visible: gameHistoryScreen.showDraftPgnFallback
                    enabled: !gameHistoryScreen.gameExportCoolingDown && !gameHistoryScreen.openingReview
                    text: gameHistoryScreen.gameExportCoolingDown ? "Export available shortly" : "Export PGN"
                    onClicked: gameHistoryScreen.openPgnExport(gameHistoryScreen.draftPgnGameId, false)
                }

                AppButton {
                    objectName: "retryGameHistoryButton"
                    width: parent.width
                    compact: true
                    visible: gameHistoryScreen.loadError.length > 0
                    enabled: !gameHistoryScreen.historyCoolingDown
                    highlighted: enabled
                    text: gameHistoryScreen.historyCoolingDown ? "Retry available shortly" : "Retry"
                    onClicked: gameHistoryScreen.requestFiltered()
                }
            }
        }

        Text {
            objectName: "historyUnavailableGamesNotice"
            visible: gameHistoryScreen.hasUnavailableGames
            text: "Some games have an invalid Lichess ID and cannot be opened."
            width: parent.width
            wrapMode: Text.Wrap
            color: theme.text
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
        }
    }

    // Top bar (main.qml): title and Back.
    readonly property string navigationTitle: "History"
    readonly property string navigationBackLabel: "Home"

    function navigateBack() {
        gameHistoryScreen.navigateTo("HomeScreen.qml")
    }

    EinkPagedFlickable {
        id: historyList
        objectName: "historyList"
        // Anchored under the header: notices above the list wrap to a
        // variable height that a fixed offset would not track.
        anchors.top: header.bottom
        anchors.topMargin: theme.spacingSmall
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: theme.pageSideMargin
        anchors.bottomMargin: theme.pageBottomMargin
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
            // Rows carry their own rules, so a page holds whole rows with no gaps.
            spacing: 0
            // Nested rows can reflow after their first layout at the Loader's width.
            onPositioningComplete: {
                gameHistoryScreen.updateHistoryPageStops()
                if (gameHistoryScreen.revealOlderFooterPending)
                    Qt.callLater(gameHistoryScreen.revealOlderFooter)
            }

            // Loading and empty states sit where the rows would, so the
            // filter bar and its state stay visible above them.
            Column {
                id: emptyState
                objectName: "historyEmptyState"
                width: parent.width
                topPadding: theme.spacingMedium
                bottomPadding: theme.spacingMedium
                spacing: theme.spacingXs
                readonly property string kind: gameHistoryScreen.loading ? "loading"
                    : gameHistoryScreen.games.length > 0 || gameHistoryScreen.loadError ||
                      gameHistoryScreen.olderPageEmpty || gameHistoryScreen.hasUnavailableGames ? ""
                    : gameHistoryScreen.nextHistoryCursor ? "page"
                    : gameHistoryScreen.filtersActive ? "filtered" : "empty"
                visible: kind.length > 0

                Text {
                    objectName: "historyEmptyTitle"
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: emptyState.kind === "loading" ? "Loading your games…"
                        : emptyState.kind === "page" ? "No games to show on this page."
                        : emptyState.kind === "filtered" ? "No games match these filters."
                        : "No finished games yet."
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLarge
                    font.bold: emptyState.kind !== "loading"
                    color: theme.text
                }

                Text {
                    objectName: "historyEmptyDetail"
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: emptyState.kind === "page" ? "Older games may still match. Load the next page below."
                        : emptyState.kind === "filtered" ? gameHistoryScreen.activeFilterSummary()
                        : emptyState.kind === "empty" ? "Games you finish on Lichess appear here."
                        : ""
                    visible: text.length > 0
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontBody
                    color: theme.textMuted
                }

                Item {
                    width: parent.width
                    height: clearFiltersButton.height + theme.spacingSmall
                    visible: emptyState.kind === "filtered"

                    AppButton {
                        id: clearFiltersButton
                        objectName: "historyClearFiltersButton"
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        compact: true
                        text: "Show all games"
                        onClicked: gameHistoryScreen.clearFilters()
                    }
                }
            }

            Repeater {
                id: historyRows
                model: historyCardIndices

                HistoryGameCard {
                    width: historyColumn.width
                    history: gameHistoryScreen
                    pager: historyList
                }
            }

            // Sets the footer apart from the last game's rule.
            Item {
                width: parent.width
                height: theme.spacingSmall
                visible: olderGamesButton.visible && historyRows.count > 0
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

            Text {
                objectName: "historyEndNotice"
                width: historyColumn.width
                visible: gameHistoryScreen.olderPagesEnded && historyRows.count > 0
                topPadding: theme.spacingSmall
                text: "No older games."
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: theme.textMuted
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
            }
        }
    }

    AppDialog {
        id: filterDialog
        objectName: "historyFilterDialog"
        anchors.fill: parent
        visible: gameHistoryScreen.showFilters
        darkMode: gameHistoryScreen.darkMode
        title: "Filter games"
        onDismissed: gameHistoryScreen.showFilters = false

        footer: Row {
            spacing: theme.spacingXs

            AppButton {
                objectName: "historyResetFilters"
                width: (parent.width - parent.spacing) / 2
                text: "Reset"
                enabled: gameHistoryScreen.draftRated !== "all" || gameHistoryScreen.draftSpeed !== "all" ||
                    gameHistoryScreen.draftColor !== "all"
                onClicked: gameHistoryScreen.resetDraftFilters()
            }

            AppButton {
                objectName: "historyApplyFilters"
                width: (parent.width - parent.spacing) / 2
                text: "Show games"
                highlighted: true
                onClicked: gameHistoryScreen.applyFilters()
            }
        }

        Text {
            topPadding: theme.spacingXs
            text: "Game type"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            font.bold: true
            color: theme.textMuted
        }
        SegmentedControl {
            objectName: "historyRatedControl"
            width: parent.width
            darkMode: gameHistoryScreen.darkMode
            options: [
                {id: "all", label: "All"},
                {id: "rated", label: "Rated"},
                {id: "casual", label: "Casual"}
            ]
            value: gameHistoryScreen.draftRated
            onSelected: function(value) { gameHistoryScreen.draftRated = value }
        }

        Text {
            topPadding: theme.spacingSmall
            text: "Speed"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            font.bold: true
            color: theme.textMuted
        }
        AppButton {
            objectName: "historySpeed_all"
            width: parent.width
            text: "All speeds"
            highlighted: gameHistoryScreen.draftSpeed === "all"
            onClicked: gameHistoryScreen.draftSpeed = "all"
        }
        // Equal columns read as one choice set; natural-width chips wrapped
        // raggedly and pushed Correspondence onto a row of its own.
        Grid {
            id: speedGrid
            width: parent.width
            columns: 2
            spacing: theme.spacingXs
            Repeater {
                model: ["ultraBullet", "bullet", "blitz", "rapid", "classical", "correspondence"]
                AppButton {
                    required property string modelData
                    objectName: "historySpeed_" + modelData
                    width: (speedGrid.width - speedGrid.spacing) / 2
                    text: chessDisplay.speedLabel(modelData)
                    highlighted: gameHistoryScreen.draftSpeed === modelData
                    onClicked: gameHistoryScreen.draftSpeed = modelData
                }
            }
        }

        Text {
            topPadding: theme.spacingSmall
            text: "Your side"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            font.bold: true
            color: theme.textMuted
        }
        SegmentedControl {
            objectName: "historyColorControl"
            width: parent.width
            darkMode: gameHistoryScreen.darkMode
            options: [
                {id: "all", label: "Both"},
                {id: "white", label: "White"},
                {id: "black", label: "Black"}
            ]
            value: gameHistoryScreen.draftColor
            onSelected: function(value) { gameHistoryScreen.draftColor = value }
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
                gameHistoryScreen.olderPagesEnded = older && !gameHistoryScreen.nextHistoryCursor &&
                    gameHistoryScreen.games.length === previousCount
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
