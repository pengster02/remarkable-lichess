import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "GameHistoryScreen"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var sentMessages: []
    property int requestSequence: 0
    property var selectedGame: null

    GameHistoryScreen {
        id: history
        backendSender: function(message) { testCase.sentMessages.push(message) }
        nextRequestId: function() { return ++testCase.requestSequence }
        navigateTo: function() {}
        selectGameForReview: function(game) { testCase.selectedGame = game }
    }

    function init() {
        sentMessages = []
        selectedGame = null
        width = 954
        height = 1696
        history.filterRated = "all"
        history.filterSpeed = "all"
        history.filterColor = "all"
        history.showFilters = false
        history.loading = false
        history.errorMessage = ""
        history.loadError = ""
        history.hasUnavailableGames = false
        history.games = []
    }

    function test_draftFiltersDoNotRequestUntilApplied() {
        history.openFilters()
        history.draftRated = "rated"
        history.draftSpeed = "rapid"
        history.draftColor = "white"
        compare(sentMessages.length, 0)

        history.applyFilters()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "RequestGameHistory")
        compare(sentMessages[0].rated, true)
        compare(sentMessages[0].speed, "rapid")
        compare(sentMessages[0].color, "white")
        compare(history.showFilters, false)
        compare(history.loading, true)
    }

    function test_unchangedFiltersCloseWithoutNetworkChatter() {
        history.openFilters()
        history.applyFilters()
        compare(sentMessages.length, 0)
        compare(history.showFilters, false)
    }

    function test_filterSummaryUsesReadableLabels() {
        history.filterRated = "casual"
        history.filterSpeed = "blitz"
        history.filterColor = "black"
        compare(history.filterSummary(), "Casual · Blitz · Played Black")
    }

    function test_ultraBulletIsSelectableAtCompactWidth() {
        width = 620
        history.openFilters()
        var ultraBullet = findChild(history, "historySpeed_ultraBullet")
        verify(ultraBullet && waitForRendering(ultraBullet))
        compare(ultraBullet.text, "UltraBullet")
        mouseClick(ultraBullet)
        compare(history.draftSpeed, "ultraBullet")
        compare(sentMessages.length, 0)
        history.applyFilters()
        compare(sentMessages[0].speed, "ultraBullet")
        compare(history.filterSummary(), "All games · UltraBullet · Both sides")
    }

    function test_loadErrorStopsProgressAndRemainsVisible() {
        history.requestFiltered()
        history.handleMessage({type: "GameHistoryFailed", request_id: sentMessages[0].request_id,
                               message: "History unavailable"})
        compare(history.loading, false)
        compare(history.loadError, "History unavailable")
    }

    function test_unavailableGameNoticeFollowsTheArchiveVisit() {
        history.requestFiltered()
        var request = sentMessages[0].request_id
        history.handleMessage({type: "GameHistory", request_id: request,
                               games: [{game_id: "valid_01"}], has_unavailable_games: true})
        compare(history.games.length, 1)
        verify(findChild(history, "historyUnavailableGamesNotice").visible)
        verify(history.captureHistoryVisit("valid_01").hasUnavailableGames)
        history.requestFiltered()
        verify(!findChild(history, "historyUnavailableGamesNotice").visible)
    }

    function test_filterChangeClearsOldRowsAndRejectsOlderReplies() {
        history.requestFiltered()
        var first = sentMessages[0].request_id
        verify(first > 0)
        history.handleMessage({type: "GameHistory", request_id: first,
                               games: [{game_id: "old"}]})
        compare(history.games[0].game_id, "old")

        history.filterRated = "rated"
        history.requestFiltered()
        var second = sentMessages[1].request_id
        verify(second > first)
        compare(history.games.length, 0)
        history.handleMessage({type: "GameHistory", request_id: first,
                               games: [{game_id: "old"}]})
        history.handleMessage({type: "GameHistoryFailed", request_id: first, message: "old failure"})
        verify(history.loading)
        compare(history.games.length, 0)
        compare(history.loadError, "")
        history.handleMessage({type: "GameHistory", request_id: second,
                               games: [{game_id: "selected", rated: true}]})
        verify(!history.loading)
        compare(history.games[0].game_id, "selected")
    }

    function test_historyKeepsOneCardPerGameFromTheFirstPage() {
        var first = {game_id: "first", opponent_name: "First opponent"}
        var second = {game_id: "second", opponent_name: "Second opponent"}
        var cursor = {until_ms: 1765526400001, seen_at_cutoff: ["first"]}
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[0].request_id,
                               games: [first, {game_id: "first", opponent_name: "Repeated row"}],
                               next_cursor: cursor})
        compare(history.games, [first])
        var row = findChild(history, "historyGameRow")
        verify(row && waitForRendering(row))

        history.loadOlderGames()
        compare(sentMessages[1].cursor, cursor)
        history.handleMessage({type: "GameHistory", request_id: sentMessages[1].request_id,
                               games: [{game_id: "first"}, second, {game_id: "second"}]})
        compare(history.games, [first, second])
        compare(findChild(history, "historyGameRow"), row)
        compare(history.nextHistoryCursor, null)
    }

    function loadGames(games) {
        history.requestFiltered()
        var request = sentMessages[sentMessages.length - 1].request_id
        history.handleMessage({type: "GameHistory", request_id: request,
                               games: games})
    }

    function showGame(fields) {
        var game = {game_id: "selected", opponent_name: "Opponent", rated: true,
                    speed: "rapid", result: "win", termination: "Resignation"}
        loadGames([Object.assign(game, fields)])
        var row = findChild(history, "historyGameRow")
        verify(row && waitForRendering(row))
        return row
    }

    function test_historyHeadingFitsItsCard_data() {
        return [
            {tag: "natural name", viewport: 954, name: "Opponent", result: "win",
                truncated: false, resultWrapped: false},
            {tag: "stored name is plain text", viewport: 954, name: "<b>Guest</b>", result: "win",
                truncated: false, resultWrapped: false},
            {tag: "long name", viewport: 954, name: "WWWWWWWWWWWWWWWWWWWW", result: "win",
                truncated: true, resultWrapped: false},
            {tag: "narrow card with long result and name", viewport: 620,
                name: "WWWWWWWWWWWWWWWWWWWW", result: "noStart", truncated: true, resultWrapped: true}
        ]
    }

    function test_historyHeadingFitsItsCard(data) {
        width = data.viewport
        tryCompare(history, "width", data.viewport)
        var row = showGame({opponent_name: data.name, opponent_rating: 2345, result: data.result,
                            rating_diff: 0, your_analysis: null, created_at_ms: Date.now() - 3 * 86400000})
        var name = findChild(row, "historyOpponentName")
        var rating = findChild(row, "historyOpponentRating")
        var date = findChild(row, "historyGameDate")
        var delta = findChild(row, "historyRatingChange")
        var result = findChild(row, "historyResult")
        var resultColumn = findChild(row, "historyResultColumn")
        var heading = findChild(row, "historyGameHeading")
        compare(name.text, "vs " + data.name)
        compare(name.textFormat, Text.PlainText)
        compare(name.truncated, data.truncated)
        verify(rating.visible && !rating.truncated)
        compare(rating.text, "(2345)")
        verify(date.visible && !date.truncated)
        compare(date.text, "3 days ago")
        // One line: the name gives way so the rating and date stay whole.
        compare(name.lineCount, 1)
        verify(rating.mapToItem(heading, rating.width, 0).x <= date.mapToItem(heading, 0, 0).x)
        verify(date.mapToItem(heading, date.width, 0).x <= heading.width)
        verify(heading.mapToItem(row, heading.width, 0).x <= row.width)
        verify(delta.visible && !delta.truncated)
        compare(delta.text, "0")
        // The result keeps its own column, wrapping a long label inside it.
        compare(result.lineCount > 1, data.resultWrapped)
        for (var label of [result, delta]) {
            verify(label.mapToItem(resultColumn, 0, 0).x >= 0)
            verify(label.mapToItem(resultColumn, label.width, 0).x <= resultColumn.width)
        }
        verify(resultColumn.width < heading.mapToItem(row, 0, 0).x)

        mouseClick(row, row.width / 2, row.height / 2)
        verify(selectedGame)
        compare(selectedGame.game_id, "selected")
        compare(selectedGame.opponent_name, data.name)
        compare(selectedGame.opponent_rating, 2345)
    }

    function test_analysisUsesOptionalData_data() {
        return [
            {tag: "omitted", fields: {}, text: ""},
            {tag: "explicit null", fields: {your_analysis: null}, text: ""},
            {tag: "accuracy zero", fields: {your_analysis: {accuracy: 0, blunders: 0, mistakes: 2}},
                text: "Accuracy 0% · 0 blunders, 2 mistakes"},
            {tag: "partial counter", fields: {your_analysis: {accuracy: 100, blunders: null, mistakes: 0}},
                text: "Accuracy 100% · 0 mistakes"},
            {tag: "percent only", fields: {your_analysis: {accuracy: 90}}, text: "Accuracy 90%"},
            {tag: "no displayable data", fields: {your_analysis: {accuracy: 101, acpl: 12}}, text: ""},
            {tag: "accuracy unknown", fields: {your_analysis: {accuracy: null, blunders: 1, mistakes: 0}},
                text: "Accuracy n/a · 1 blunders, 0 mistakes"}
        ]
    }

    function test_analysisUsesOptionalData(data) {
        var row = showGame(data.fields)
        var analysis = findChild(row, "historyAnalysis")
        compare(analysis.visible, data.text.length > 0)
        compare(analysis.text, data.text)
        verify(!findChild(row, "historyRatingChange").visible)
        verify(!findChild(row, "historyOpponentRating").visible)
    }

    function test_variantLabelAndReviewAvailability_data() {
        return [
            {tag: "standard", fields: {variant: "standard", review_supported: true},
                label: "", canReview: true},
            {tag: "custom starting position", fields: {variant: "fromPosition", review_supported: true},
                label: "Custom position", canReview: true},
            {tag: "no variant metadata", fields: {variant: null, review_supported: null},
                label: "", canReview: true},
            {tag: "older backend", fields: {}, label: "", canReview: true},
            {tag: "known unsupported variant", fields: {variant: "crazyhouse", review_supported: false},
                label: "Crazyhouse", canReview: false},
            {tag: "unknown variant", fields: {variant: "futureVariant", review_supported: false},
                label: "Future Variant", canReview: false}
        ]
    }

    function test_variantLabelAndReviewAvailability(data) {
        width = 620
        var row = showGame(data.fields)
        var meta = findChild(row, "historyGameMeta")
        var details = findChild(row, "historyGameDetails")
        var unavailable = findChild(row, "historyReviewUnavailable")
        compare(meta.text, "Rapid" + (data.label ? " · " + data.label : "") + " · Rated")
        compare(details.text, "Resignation")
        compare(unavailable.visible, !data.canReview)
        if (!data.canReview) compare(unavailable.text, "Review unavailable")

        mouseClick(row, row.width / 2, row.height / 2)
        if (data.canReview) compare(selectedGame.game_id, "selected")
        else compare(selectedGame, null)
    }

    function gamesForPaging(count, mixed, oversized) {
        var games = []
        for (var i = 0; i < count; i++) {
            var game = {game_id: "archive-" + i, opponent_name: "Opponent " + i,
                        opponent_rating: 1800, result: "win", termination: "Checkmate",
                        speed: "rapid", rated: true}
            if (mixed && i % 2 === 1) {
                game.opponent_name = "WWWWWWWWWWWWWWWWWWWW"
                game.result = "noStart"
                game.variant = "crazyhouse"
                game.review_supported = false
                game.your_analysis = {accuracy: 91, blunders: 0, mistakes: 3}
            }
            if (oversized && (i === 4 || i === count - 1)) {
                // Rows stay single-line per field, so extra lines make the tall rows.
                game.opening_name = "A long opening description with several words ".repeat(35)
                game.variant = "fromPosition"
                game.your_analysis = {accuracy: 77, blunders: 2, mistakes: 1}
            }
            games.push(game)
        }
        return games
    }

    // Rows are bounded, so only a short viewport makes a row taller than a page.
    function shrinkPageBetween(pager, shorter, taller) {
        height += Math.floor((shorter + taller) / 2 - pager.pageHeight)
        tryVerify(function() { return pager.pageHeight >= shorter && pager.pageHeight < taller })
    }

    function test_cardsFitOnReachablePages_data() {
        return [
            {tag: "ordinary tablet and uniform rows", width: 954, height: 1696,
                mixed: false, oversized: false},
            {tag: "compact viewport and wrapped details", width: 620, height: 1380,
                mixed: true, oversized: false},
            {tag: "oversized cards between and after shorter cards", width: 620, height: 1380,
                mixed: true, oversized: true}
        ]
    }

    function test_cardsFitOnReachablePages(data) {
        width = data.width
        height = data.height
        loadGames(gamesForPaging(20, data.mixed, data.oversized))
        var first = findChild(history, "historyGameRow")
        verify(first && waitForRendering(first))
        var rows = Array.prototype.filter.call(first.parent.children, function(child) {
            return child.objectName === "historyGameRow"
        })
        compare(rows.length, 20)
        var pager = findChild(history, "historyList")
        var viewport = findChild(pager, "pagedViewport")
        var next = findChild(pager, "pageDownButton")
        var previous = findChild(pager, "pageUpButton")
        var number = findChild(pager, "pageNumber")
        if (data.oversized) {
            var details = findChild(rows[4], "historyGameDetails")
            compare(details.lineCount, 1)
            verify(details.truncated)
            verify(rows[4].height > rows[0].height)
            shrinkPageBetween(pager, rows[0].height, rows[4].height)
        }
        pager.moveTo(0)
        verify(next.visible && next.enabled)
        if (data.mixed) verify(rows[1].height > rows[0].height)
        compare(rows.some(function(row) { return row.height > pager.pageHeight }), data.oversized)

        var stops = [0]
        var ends = [viewport.height]
        for (var page = 1; page < pager.pageCount; page++) {
            verify(next.enabled)
            next.clicked()
            verify(pager.contentY > stops[page - 1])
            stops.push(pager.contentY)
            ends.push(pager.contentY + viewport.height)
            compare(number.text, (page + 1) + " / " + pager.pageCount)
        }
        verify(!next.enabled)
        fuzzyCompare(pager.contentY, pager.maximumContentY, 0.01)
        for (var row of rows) {
            var visiblePages = []
            var bottom = row.y + row.height
            for (var index = 0; index < stops.length; ++index) {
                if (row.y < ends[index] - 0.01 && bottom > stops[index] + 0.01) visiblePages.push(index)
            }
            verify(visiblePages.length > 0)
            if (row.height <= pager.pageHeight) {
                compare(visiblePages.length, 1, row.modelData.game_id + " is split across pages")
                verify(row.y >= stops[visiblePages[0]] - 0.01 && bottom <= ends[visiblePages[0]] + 0.01)
            } else {
                verify(row.y >= stops[visiblePages[0]] - 0.01 && bottom <= ends[visiblePages[visiblePages.length - 1]] + 0.01)
                for (var fragment = 1; fragment < visiblePages.length; ++fragment) {
                    var before = visiblePages[fragment - 1]
                    fuzzyCompare(ends[before], stops[visiblePages[fragment]], 0.01)
                }
            }
        }
        for (var index = stops.length - 2; index >= 0; index--) {
            previous.clicked()
            fuzzyCompare(pager.contentY, stops[index], 0.01)
        }
        verify(!previous.enabled)
    }

    function test_oversizedCardOnlyOpensFromThePageWithItsHeading() {
        width = 620
        height = 1380
        loadGames(gamesForPaging(20, true, true))
        var pager = findChild(history, "historyList")
        var first = findChild(history, "historyGameRow")
        verify(first && waitForRendering(pager))
        var rows = Array.prototype.filter.call(first.parent.children, function(child) {
            return child.objectName === "historyGameRow"
        })
        var oversized = rows[4]
        var heading = findChild(oversized, "historyOpponentName")
        // A page that shows the heading but splits the rest of the row.
        shrinkPageBetween(pager, heading.mapToItem(oversized, 0, heading.height).y + 10, oversized.height - 60)
        pager.showPageContaining(oversized.y, oversized.height)
        mouseClick(heading, heading.width / 2, heading.height / 2)
        compare(selectedGame.game_id, "archive-4")
        selectedGame = null

        pager.pageDown()
        var top = pager.contentY - oversized.y
        verify(top > heading.mapToItem(oversized, 0, heading.height).y)
        verify(top + 50 < oversized.height)
        mouseClick(oversized, oversized.width / 2, top + 50)
        compare(selectedGame, null)
    }

    function test_cardUsesOnlyAnExplicitRatingMode_data() {
        return [
            {tag: "rated", rated: true, meta: "Rapid · Rated"},
            {tag: "casual", rated: false, meta: "Rapid · Casual"},
            {tag: "unknown", rated: null, meta: "Rapid"},
            {tag: "legacy omitted", meta: "Rapid"},
            {tag: "legacy malformed", rated: "false", meta: "Rapid"}
        ]
    }

    function test_cardUsesOnlyAnExplicitRatingMode(data) {
        var game = {game_id: "rate0001", speed: "rapid", termination: "Resignation"}
        if (data.rated !== undefined) game.rated = data.rated
        loadGames([game])
        compare(findChild(history, "historyGameMeta").text, data.meta)
        compare(findChild(history, "historyGameDetails").text, "Resignation")
    }

    function test_cardShowsAnExplicitEpochDate() {
        loadGames([{game_id: "epoch001", speed: "rapid", created_at_ms: 0}])
        compare(findChild(history, "historyGameMeta").text, "Rapid")
        compare(findChild(history, "historyGameDate").text, Qt.formatDate(new Date(0), "d MMM yyyy"))
    }

    function test_shorterResultsRemoveOldPageStops() {
        var pager = findChild(history, "historyList")
        var next = findChild(pager, "pageDownButton")
        loadGames(gamesForPaging(20, false, false))
        tryVerify(function() { return next.enabled && pager.pageStops.length > 0 })
        next.clicked()
        verify(pager.contentY > 0)

        loadGames(gamesForPaging(2, false, false))
        tryCompare(pager, "pageCount", 1)
        tryCompare(pager, "pageStops", [])
        verify(!next.visible)
        compare(pager.contentY, 0)
    }
}
