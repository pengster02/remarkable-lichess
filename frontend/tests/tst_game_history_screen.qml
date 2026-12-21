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

    Theme { id: theme }

    Component {
        id: freshHistory
        GameHistoryScreen {}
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
        history.historyRetryAt = 0
        history.errorMessage = ""
        history.loadError = ""
        history.hasUnavailableGames = false
        history.games = []
        history.openingReview = false
        history.openPgnExport = undefined
        history.selectGameForReview = function(game) { testCase.selectedGame = game }
        history.draftPgnGameId = ""
        history.gameExportCoolingDown = false
        history.historyCooldownMessage = ""
        history.olderLoadError = ""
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

    function test_aFilterChangeDuringAWaitDropsTheOldRead() {
        history.requestFiltered()
        var first = sentMessages[0].request_id
        // A wait that began while that read was still out (main.qml shares it).
        history.historyRetryAt = Date.now() + 60000
        history.filterRated = "rated"
        history.requestFiltered()
        compare(sentMessages.length, 2)
        compare(sentMessages[1], {type: "CancelGameHistory", request_id: first})
        compare(history.pendingHistoryRequest, 0)
        verify(!history.loadingOlder)
        // Its page, if Lichess still sends it, is for the old filters.
        history.handleMessage({type: "GameHistory", request_id: first, games: [{game_id: "old"}]})
        compare(history.games.length, 0)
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

    // A filtered read lila cut a row short still offers older games, and
    // the next read may then come back empty with no cursor: the list
    // stays, the button goes, and the list's end says there are no more.
    // With nothing loaded at all, the empty state still names its cause.
    function test_anOlderPageThatEndsTheArchiveSaysSo() {
        var notice = findChild(history, "historyEndNotice")
        var state = findChild(history, "historyEmptyState")
        var button = findChild(history, "loadOlderGamesButton")
        var first = {game_id: "first", opponent_name: "First opponent"}
        var cursor = {until_ms: 1765526400001, seen_at_cutoff: ["first"]}
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[0].request_id,
                               games: [first], next_cursor: cursor})
        verify(button.visible)
        verify(!notice.visible)
        history.loadOlderGames()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[1].request_id, games: []})
        compare(history.games, [first])
        verify(!button.visible)
        verify(!state.visible)
        verify(notice.visible && waitForRendering(notice))
        compare(notice.text, "No older games.")
        compare(history.olderPageNotice, "")
        compare(history.captureHistoryVisit("").olderPagesEnded, true)

        // A new read starts the list over.
        history.requestFiltered()
        verify(!notice.visible)
        history.handleMessage({type: "GameHistory", request_id: sentMessages[2].request_id,
                               games: [first], next_cursor: cursor})
        // An older page with games that ends the archive needs no note.
        history.loadOlderGames()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[3].request_id,
                               games: [{game_id: "second"}]})
        compare(history.games.length, 2)
        verify(!button.visible)
        verify(!notice.visible)

        // Nothing loaded: an empty page, then an empty end.
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[4].request_id,
                               games: [], next_cursor: cursor})
        compare(findChild(state, "historyEmptyTitle").text, "No games to show on this page.")
        history.loadOlderGames()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[5].request_id, games: []})
        verify(!button.visible)
        verify(!notice.visible)
        verify(state.visible)
        compare(findChild(state, "historyEmptyTitle").text, "No finished games yet.")
    }

    // "Load older games" alone on the last page: the empty last reply takes
    // that page away, and the view shows the new last page with "No older
    // games." on it. The pager used to fall back to page 1 there.
    function test_theEndNoticeShowsAfterAFooterOnlyLastPage() {
        var pager = findChild(history, "historyList")
        var notice = findChild(history, "historyEndNotice")
        var button = findChild(history, "loadOlderGamesButton")
        var games = []
        for (var i = 0; i < 20; i++)
            games.push({game_id: "g" + i, opponent_name: "Opponent " + i, result: "draw"})
        var footerOnly = 0
        for (var h = 1100; h <= 1900; h += 23) {
            height = h
            history.requestFiltered()
            history.handleMessage({type: "GameHistory", request_id: sentMessages[sentMessages.length - 1].request_id,
                                   games: games, next_cursor: {until_ms: 1}})
            verify(waitForRendering(pager))
            pager.lastPage()
            var lastCardBottom = 0
            var column = button.parent
            for (var k = 0; k < column.children.length; k++) {
                var child = column.children[k]
                if (child !== button && child.visible && child.height > 50)
                    lastCardBottom = Math.max(lastCardBottom, child.y + child.height)
            }
            if (lastCardBottom > pager.contentY + 0.5) continue
            footerOnly++
            history.loadOlderGames()
            history.handleMessage({type: "GameHistory", request_id: sentMessages[sentMessages.length - 1].request_id,
                                   games: []})
            verify(waitForRendering(pager))
            verify(notice.visible)
            verify(pager.currentPage > 1, "height " + h)
            compare(pager.currentPage, pager.pageCount, "height " + h)
            verify(pager.shows(notice.y, notice.height), "height " + h)
        }
        verify(footerOnly > 0)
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

    // The meta line joins each part with no-break spaces so it wraps only
    // between parts; compare its words.
    function shownWords(label) {
        return label.text.split(String.fromCharCode(160)).join(" ")
    }

    // Wrapping keeps each part whole and never starts a line with the dot.
    function test_metaLineWrapsOnlyBetweenParts() {
        width = 954
        tryCompare(history, "width", 954)
        var row = showGame({your_color: "black", speed: "correspondence", days_per_turn: 14,
                            variant: "kingOfTheHill"})
        var meta = findChild(row, "historyGameMeta")
        compare(shownWords(meta), "Black · Correspondence · 14 days · King of the Hill · Rated")
        compare(meta.lineCount, 2)
        verify(!meta.truncated)
        var nbsp = String.fromCharCode(160)
        compare(meta.text.split(" ").map(function(part) { return part.split(nbsp).join(" ") }),
                ["Black ·", "Correspondence ·", "14 days ·", "King of the Hill ·", "Rated"])
    }

    // The name keeps priority: the date moves down a line first, then the
    // rating; only a name wider than the whole line is elided.
    function test_historyHeadingFitsItsCard_data() {
        return [
            {tag: "natural name", viewport: 954, name: "Opponent", result: "win",
                truncated: false, resultWrapped: false, ratingLine: "name", dateLine: "name"},
            {tag: "stored name is plain text", viewport: 954, name: "<b>Guest</b>", result: "win",
                truncated: false, resultWrapped: false, ratingLine: "name", dateLine: "name"},
            {tag: "longest Lichess username", viewport: 954, name: "a_very_long_username", result: "win",
                truncated: false, resultWrapped: false, ratingLine: "name", dateLine: "meta"},
            // A meta line with no room left for the date gives it a second
            // heading line, under the name and its rating.
            {tag: "longest Lichess username, full meta line", viewport: 954, name: "a_very_long_username",
                result: "win", truncated: false, resultWrapped: false, ratingLine: "name", dateLine: "second",
                fields: {your_color: "black", speed: "correspondence", days_per_turn: 14, variant: "kingOfTheHill"}},
            {tag: "name wider than its rating's room", viewport: 954, name: "a_very_long_username_indeed",
                result: "win", truncated: false, resultWrapped: false, ratingLine: "second", dateLine: "second"},
            {tag: "long name", viewport: 954, name: "WWWWWWWWWWWWWWWWWWWW", result: "win",
                truncated: true, resultWrapped: false, ratingLine: "second", dateLine: "second"},
            {tag: "narrow card with long result and name", viewport: 620,
                name: "WWWWWWWWWWWWWWWWWWWW", result: "noStart", truncated: true, resultWrapped: true,
                ratingLine: "second", dateLine: "second"}
        ]
    }

    function test_historyHeadingFitsItsCard(data) {
        width = data.viewport
        tryCompare(history, "width", data.viewport)
        var row = showGame(Object.assign({opponent_name: data.name, opponent_rating: 2345, result: data.result,
                                          rating_diff: 0, your_analysis: null,
                                          created_at_ms: history.referenceTimeMs - 3 * 86400000}, data.fields || {}))
        var name = findChild(row, "historyOpponentName")
        var rating = findChild(row, "historyOpponentRating")
        var date = findChild(row, "historyGameDate")
        var delta = findChild(row, "historyRatingChange")
        var result = findChild(row, "historyResult")
        var resultColumn = findChild(row, "historyResultColumn")
        var heading = findChild(row, "historyGameHeading")
        var meta = findChild(row, "historyGameMeta")
        compare(name.text, "vs " + data.name)
        compare(name.textFormat, Text.PlainText)
        compare(name.truncated, data.truncated)
        // An elided name still shows its start.
        verify(name.width >= 40)
        verify(rating.visible && !rating.truncated)
        compare(rating.text, "(2345)")
        verify(date.visible && !date.truncated)
        compare(date.text, "3 days ago")
        compare(name.lineCount, 1)

        function top(item) { return item.mapToItem(row, 0, 0).y }
        function left(item) { return item.mapToItem(row, 0, 0).x }
        function right(item) { return item.mapToItem(row, item.width, 0).x }
        function baseline(item) { return top(item) + item.baselineOffset }
        var secondLine = top(name) + name.height
        if (data.ratingLine === "name") {
            // Attached to the painted name, on its baseline.
            fuzzyCompare(left(rating) - (left(name) + Math.min(name.width, name.contentWidth)), 12, 1)
            fuzzyCompare(baseline(rating), baseline(name), 1)
        } else {
            // Starts the second heading line, under the name.
            fuzzyCompare(left(rating), left(name), 1)
            verify(top(rating) >= secondLine - 1)
        }
        if (data.dateLine === "name") {
            fuzzyCompare(baseline(date), baseline(name), 1)
            verify(right(rating) <= left(date))
        } else if (data.dateLine === "meta") {
            // At the end of the meta line, which keeps its words clear of it.
            fuzzyCompare(baseline(date), baseline(meta), 1)
            verify(right(meta) <= left(date))
            compare(meta.lineCount, 1)
        } else {
            verify(top(date) >= secondLine - 1)
            if (data.ratingLine === "second") {
                fuzzyCompare(baseline(date), baseline(rating), 1)
                verify(right(rating) <= left(date))
            }
            // The second heading line sits above the meta line.
            verify(top(meta) >= Math.max(top(date) + date.height, top(rating) + rating.height) - 1)
        }
        // The heading takes a second line only for what moved to it.
        compare(heading.height > name.height + 1, data.ratingLine === "second" || data.dateLine === "second")
        // Nothing leaves the row's text column.
        for (var item of [name, rating, date, meta])
            verify(right(item) <= right(heading) + 0.5, item.objectName + " overflows the row")
        verify(heading.mapToItem(row, heading.width, 0).x <= row.width)
        verify(delta.visible && !delta.truncated)
        compare(delta.text, "±0")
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

    // A one-word result wider than its column ("Unknown" is 167 px at full
    // size in a 152 px column) steps down to fit, to the caption size at the
    // least, rather than losing its end; a label that fits keeps full size.
    function test_aResultWiderThanItsColumnStepsDownWhole_data() {
        return [
            {tag: "no result", result: null, label: "Unknown", full: false},
            {tag: "aborted", result: "aborted", label: "Aborted", full: true},
            {tag: "win", result: "win", label: "Win", full: true},
            {tag: "white won", result: "white", label: "White won", full: true}
        ]
    }

    function test_aResultWiderThanItsColumnStepsDownWhole(data) {
        width = 954
        tryCompare(history, "width", 954)
        var row = showGame({result: data.result})
        var result = findChild(row, "historyResult")
        compare(result.text, data.label)
        verify(!result.truncated, data.label + " is cut short")
        verify(result.font.pixelSize >= theme.fontCaption)
        compare(result.font.pixelSize === theme.fontLabel, data.full)
        var resultColumn = findChild(row, "historyResultColumn")
        verify(result.mapToItem(resultColumn, 0, 0).x >= 0)
        verify(result.mapToItem(resultColumn, result.width, 0).x <= resultColumn.width)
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
                text: "Accuracy n/a · 1 blunder, 0 mistakes"}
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

    function test_aProvisionalOpponentRatingIsMarked_data() {
        return [
            {tag: "provisional", provisional: true, text: "(1555?)"},
            {tag: "established", provisional: false, text: "(1555)"},
            {tag: "older backend", provisional: undefined, text: "(1555)"}
        ]
    }

    // As Lichess's game list writes a provisional rating: "1555?".
    function test_aProvisionalOpponentRatingIsMarked(data) {
        var fields = {opponent_rating: 1555}
        if (data.provisional !== undefined) fields.opponent_provisional = data.provisional
        var rating = findChild(showGame(fields), "historyOpponentRating")
        verify(rating.visible)
        compare(rating.text, data.text)
    }

    function test_variantLabelAndReviewAvailability_data() {
        return [
            {tag: "standard", fields: {variant: "standard", review_supported: true},
                label: "", canReview: true},
            {tag: "custom starting position", fields: {variant: "fromPosition", review_supported: true},
                label: "From Position", canReview: true},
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
        compare(shownWords(meta), "Rapid" + (data.label ? " · " + data.label : "") + " · Rated")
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
                // Details stop at two lines, so a narrow card and extra lines make the tall rows.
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
            // Two lines, then cut between words rather than inside one.
            compare(details.lineCount, 2)
            verify(!details.truncated)
            verifyCutBetweenWords(details)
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
        compare(shownWords(findChild(history, "historyGameMeta")), data.meta)
        compare(findChild(history, "historyGameDetails").text, "Resignation")
    }

    function test_cardShowsAnExplicitEpochDate() {
        loadGames([{game_id: "epoch001", speed: "rapid", created_at_ms: 0}])
        compare(shownWords(findChild(history, "historyGameMeta")), "Rapid")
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

    function test_filterBarNamesOnlyActiveFilters() {
        var bar = findChild(history, "historyFilterBar")
        var summary = findChild(bar, "historyFilterSummary")
        compare(summary.text, "All games")
        verify(!summary.font.bold)
        compare(bar.border.width, 1)
        verify(bar.height >= 96)

        history.filterRated = "rated"
        history.filterSpeed = "blitz"
        history.filterColor = "white"
        compare(summary.text, "Rated · Blitz · Played White")
        verify(summary.font.bold)
        compare(bar.border.width, 3)
        // The full summary keeps its established wording for restored visits.
        compare(history.filterSummary(), "Rated · Blitz · Played White")

        history.filterRated = "all"
        history.filterColor = "all"
        compare(summary.text, "Blitz")

        verify(waitForRendering(bar))
        mouseClick(bar, bar.width / 2, bar.height / 2)
        verify(history.showFilters)
        compare(history.draftSpeed, "blitz")
        compare(sentMessages.length, 0)
    }

    function test_filterDialogEditsOnlyTheDraft() {
        history.openFilters()
        var dialog = findChild(history, "historyFilterDialog")
        var rated = findChild(dialog, "historyRatedControl")
        var side = findChild(dialog, "historyColorControl")
        var reset = findChild(dialog, "historyResetFilters")
        var apply = findChild(dialog, "historyApplyFilters")
        verify(dialog.visible)
        verify(!reset.enabled)

        rated.selected("casual")
        side.selected("black")
        findChild(dialog, "historySpeed_classical").clicked()
        compare(rated.value, "casual")
        compare(side.value, "black")
        verify(findChild(dialog, "historySpeed_classical").highlighted)
        verify(!findChild(dialog, "historySpeed_all").highlighted)
        compare(history.filterRated, "all")
        compare(sentMessages.length, 0)
        verify(reset.enabled)

        reset.clicked()
        compare([history.draftRated, history.draftSpeed, history.draftColor], ["all", "all", "all"])
        verify(!reset.enabled)
        verify(findChild(dialog, "historySpeed_all").highlighted)
        compare(sentMessages.length, 0)

        side.selected("white")
        apply.clicked()
        verify(!history.showFilters)
        compare(sentMessages.length, 1)
        compare(sentMessages[0].color, "white")
        compare(sentMessages[0].rated, null)
    }

    function test_emptyStatesNameTheirCause() {
        var state = findChild(history, "historyEmptyState")
        var title = findChild(state, "historyEmptyTitle")
        var detail = findChild(state, "historyEmptyDetail")
        var clear = findChild(state, "historyClearFiltersButton")

        history.requestFiltered()
        verify(state.visible)
        compare(title.text, "Loading your games…")
        verify(!detail.visible)

        history.handleMessage({type: "GameHistory", request_id: sentMessages[0].request_id, games: []})
        compare(title.text, "No finished games yet.")
        compare(detail.text, "Games you finish on Lichess appear here.")
        verify(!clear.visible)

        history.filterSpeed = "bullet"
        history.filterColor = "black"
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[1].request_id, games: []})
        compare(title.text, "No games match these filters.")
        compare(detail.text, "Bullet · Played Black")
        verify(clear.visible && waitForRendering(clear))
        mouseClick(clear)
        compare(sentMessages.length, 3)
        compare(sentMessages[2], {type: "RequestGameHistory", request_id: sentMessages[2].request_id,
                                  rated: null, speed: null, color: null})
        compare(history.filterSummary(), "All games · All speeds · Both sides")

        history.handleMessage({type: "GameHistory", request_id: sentMessages[2].request_id, games: [],
                               next_cursor: {until_ms: 1765526400001}})
        compare(title.text, "No games to show on this page.")
        verify(findChild(history, "loadOlderGamesButton").visible)

        history.requestFiltered()
        history.handleMessage({type: "GameHistoryFailed", request_id: sentMessages[3].request_id,
                               message: "History unavailable"})
        verify(!state.visible)
        verify(findChild(history, "historyErrorPanel").visible)
        verify(findChild(history, "retryGameHistoryButton").visible)

        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: sentMessages[4].request_id, games: [],
                               has_unavailable_games: true})
        verify(!state.visible)
        verify(findChild(history, "historyUnavailableGamesNotice").visible)

        loadGames([{game_id: "one"}])
        verify(!state.visible)
    }

    function test_resultAndSideMarkersDoNotNeedColor_data() {
        return [
            {tag: "win as White", fields: {result: "win", your_color: "white"}, marker: "win", side: "white",
                meta: "White · Rapid · Rated"},
            {tag: "loss as Black", fields: {result: "loss", your_color: "black"}, marker: "loss", side: "black",
                meta: "Black · Rapid · Rated"},
            {tag: "draw", fields: {result: "draw", your_color: "white"}, marker: "draw", side: "white",
                meta: "White · Rapid · Rated"},
            {tag: "aborted", fields: {result: "aborted", your_color: "black"}, marker: "aborted", side: "black",
                meta: "Black · Rapid · Rated"},
            {tag: "unknown side", fields: {result: "white", your_color: null}, marker: "", side: "",
                meta: "Rapid · Rated"}
        ]
    }

    function test_resultAndSideMarkersDoNotNeedColor(data) {
        var row = showGame(data.fields)
        var marker = findChild(row, "historyResultMarker")
        var disc = findChild(row, "historySideMarker")
        compare(marker.kind, data.marker)
        compare(marker.visible, data.marker.length > 0)
        compare(disc.side, data.side)
        compare(disc.visible, data.side.length > 0)
        compare(shownWords(findChild(row, "historyGameMeta")), data.meta)
        if (data.side.length > 0) {
            // A light disc for White and a dark one for Black, in either mode.
            verify(data.side === "white" ? disc.color.hslLightness > 0.5 : disc.color.hslLightness < 0.5)
        }
    }

    function test_cardNamesTheTimeControl_data() {
        return [
            {tag: "blitz clock", fields: {speed: "blitz", clock_initial_seconds: 180, clock_increment_seconds: 2},
                meta: "Blitz 3+2 · Rated"},
            {tag: "half-minute bullet", fields: {speed: "bullet", clock_initial_seconds: 30,
                clock_increment_seconds: 0}, meta: "Bullet ½+0 · Rated"},
            {tag: "correspondence", fields: {speed: "correspondence", days_per_turn: 3},
                meta: "Correspondence · 3 days · Rated"},
            {tag: "older backend", fields: {speed: "rapid"}, meta: "Rapid · Rated"}
        ]
    }

    function test_cardNamesTheTimeControl(data) {
        var row = showGame(data.fields)
        var meta = findChild(row, "historyGameMeta")
        compare(shownWords(meta), data.meta)
        compare(meta.lineCount, 1)
        verify(!meta.truncated)
    }

    // The shown text is the full label's start, ending where a word does (a
    // dangling separator may go with the cut), then an ellipsis.
    function verifyCutBetweenWords(details) {
        verify(details.text.endsWith("…"), details.text)
        var kept = details.text.slice(0, -1)
        verify(details.fullText.startsWith(kept), details.text)
        verify(/^[,;:·–—-]* /.test(details.fullText.slice(kept.length)), details.text)
    }

    // Long text wraps inside the text column and never reaches the result column.
    function test_longOpeningWrapsBeforeItIsCut_data() {
        return [
            {tag: "tablet wraps the whole opening", viewport: 954, cut: false},
            {tag: "narrow card cuts between words", viewport: 620, cut: true}
        ]
    }

    function test_longOpeningWrapsBeforeItIsCut(data) {
        width = data.viewport
        tryCompare(history, "width", data.viewport)
        var opening = "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation"
        var row = showGame({your_color: "white", speed: "correspondence", days_per_turn: 14,
                            variant: "kingOfTheHill", opening_name: opening,
                            opponent_name: "a_very_long_username_indeed", opponent_rating: 1988,
                            created_at_ms: history.referenceTimeMs - 2 * 3600000})
        var details = findChild(row, "historyGameDetails")
        var meta = findChild(row, "historyGameMeta")
        var resultColumn = findChild(row, "historyResultColumn")
        compare(details.fullText, "Resignation · " + opening)
        compare(details.lineCount, 2)
        verify(!details.truncated)
        if (data.cut) verifyCutBetweenWords(details)
        else compare(details.text, details.fullText)
        // The meta line wraps instead of eliding "Rated".
        verify(meta.text.endsWith("· Rated"))
        verify(meta.lineCount <= 2)
        if (data.viewport === 954) verify(!meta.truncated)
        var columnRight = resultColumn.mapToItem(row, resultColumn.width, 0).x
        for (var name of ["historyOpponentName", "historyOpponentRating", "historyGameDate",
                          "historyGameMeta", "historyGameDetails"]) {
            var item = findChild(row, name)
            verify(item.mapToItem(row, 0, 0).x > columnRight, name + " reaches the result column")
            verify(item.mapToItem(row, item.width, 0).x <= row.width, name + " overflows the row")
        }
    }

    function test_ratingLossKeepsAVisibleSign() {
        var row = showGame({rating_diff: -12})
        compare(findChild(row, "historyRatingChange").text, "−12")
    }

    function test_tappedRowShowsItsPendingReview() {
        var opened = []
        history.selectGameForReview = function(game) {
            opened.push(game.game_id)
            history.openingReview = true
        }
        var tenMinutesAgo = history.referenceTimeMs - 600000
        loadGames([{game_id: "first", opponent_name: "One", created_at_ms: tenMinutesAgo},
                   {game_id: "second", opponent_name: "Two", created_at_ms: tenMinutesAgo}])
        var rows = Array.prototype.filter.call(findChild(history, "historyGameRow").parent.children,
            function(child) { return child.objectName === "historyGameRow" })
        verify(waitForRendering(rows[1]))
        mouseClick(rows[1], rows[1].width / 2, rows[1].height / 2)
        compare(opened, ["second"])
        compare(history.openingGameId, "second")
        verify(findChild(rows[1], "historyRowFrame").visible)
        compare(findChild(rows[1], "historyGameDate").text, "Opening…")
        verify(!findChild(rows[0], "historyRowFrame").visible)
        compare(findChild(rows[0], "historyGameDate").text, "10 min ago")

        history.openingReview = false
        compare(history.openingGameId, "")
        verify(!findChild(rows[1], "historyRowFrame").visible)
        compare(findChild(rows[1], "historyGameDate").text, "10 min ago")

        // A Review that never starts leaves no row marked for a later one.
        history.selectGameForReview = function(game) { opened.push(game.game_id) }
        mouseClick(rows[0], rows[0].width / 2, rows[0].height / 2)
        compare(opened, ["second", "first"])
        compare(history.openingGameId, "")
        history.openingReview = true
        verify(!findChild(rows[0], "historyRowFrame").visible)
        verify(!findChild(rows[1], "historyRowFrame").visible)
    }

    // Both choices show only on a game whose Review fell back to its PGN
    // and that can still be reviewed and exported. Neither runs while a
    // Review opens, and Retry also waits out an export wait.
    function test_reviewFailureActionsShowAndWaitWhenTheyShould() {
        history.openPgnExport = function() {}
        var row = showGame({})
        verify(!findChild(row, "historyRetryReview").visible)
        row = showGame({pgn_fallback: true, review_supported: false})
        verify(!findChild(row, "historyRetryReview").visible)
        row = showGame({pgn_fallback: true})
        var retry = findChild(row, "historyRetryReview")
        var exportButton = findChild(row, "historyFallbackExportPgn")
        verify(retry.visible && retry.enabled && exportButton.enabled)
        history.gameExportCoolingDown = true
        verify(!retry.enabled)
        verify(exportButton.enabled)
        history.gameExportCoolingDown = false
        history.openingReview = true
        verify(!retry.enabled)
        verify(!exportButton.enabled)
        history.openingReview = false
    }

    // A win, a loss and a draw each mark the card in their own colour, and
    // a rating gained, lost or kept reads in the same three.
    function test_resultsAndRatingChangesKeepTheirColours_data() {
        return [
            {tag: "win", result: "win", diff: 8, resultColor: "#256b2a", diffColor: "#256b2a"},
            {tag: "loss", result: "loss", diff: -8, resultColor: "#a03030", diffColor: "#a03030"},
            {tag: "draw", result: "draw", diff: 0, resultColor: "#4a453b", diffColor: "#4a453b"},
            {tag: "one point", result: "win", diff: 1, resultColor: "#256b2a", diffColor: "#256b2a"},
            {tag: "one point lost", result: "loss", diff: -1, resultColor: "#a03030", diffColor: "#a03030"}
        ]
    }
    function test_resultsAndRatingChangesKeepTheirColours(data) {
        var row = showGame({result: data.result, rating_diff: data.diff})
        compare(String(findChild(row, "historyResultMarker").color), data.resultColor)
        compare(String(findChild(row, "historyRatingChange").color), data.diffColor)
    }

    function test_reviewFailureActionsShareTheRowWidth() {
        var exported = []
        history.openPgnExport = function(id, saveNow) { exported.push([id, saveNow]) }
        var row = showGame({pgn_fallback: true})
        var retry = findChild(row, "historyRetryReview")
        var exportButton = findChild(row, "historyFallbackExportPgn")
        verify(retry.visible && exportButton.visible)
        compare(retry.width, exportButton.width)
        verify(retry.height >= 96)
        verify(exportButton.mapToItem(row, exportButton.width, 0).x <= row.width)
        mouseClick(exportButton)
        compare(exported, [["selected", false]])
        mouseClick(retry)
        compare(selectedGame.game_id, "selected")
    }

    // A draft whose game cannot be replayed offers its PGN from the
    // notice, unless the game's own card already offers it.
    function test_aDraftsPgnExportShowsOnlyWhereNoCardOffersIt_data() {
        return [
            {tag: "game not listed, no replay", reply: {pgn_fallback: true}, shown: true},
            {tag: "game not listed, no Review", reply: {review_supported: false}, shown: true},
            {tag: "not a draft", reply: {pgn_fallback: true, draft_recovery: false}, shown: false},
            {tag: "a draft that can still be replayed", reply: {}, shown: false},
            {tag: "listed game, no replay", before: [{game_id: "draft1"}], reply: {pgn_fallback: true},
                shown: false, row: {pgn_fallback: true}},
            {tag: "listed game, no Review", before: [{game_id: "draft1"}], reply: {review_supported: false},
                shown: false, row: {review_supported: false}},
            {tag: "listed game that can still be replayed", before: [{game_id: "draft1"}], reply: {},
                shown: false, row: {}},
            {tag: "another game falls back", before: [{game_id: "other", pgn_fallback: true}],
                reply: {pgn_fallback: true}, shown: true},
            {tag: "listed afterwards, can be reviewed", after: [{game_id: "draft1", review_supported: true}],
                reply: {pgn_fallback: true}, shown: true},
            {tag: "listed afterwards, no replay", after: [{game_id: "draft1", pgn_fallback: true}],
                reply: {pgn_fallback: true}, shown: false},
            {tag: "no export here", reply: {pgn_fallback: true}, noExport: true, shown: false}
        ]
    }

    function test_aDraftsPgnExportShowsOnlyWhereNoCardOffersIt(data) {
        var exported = []
        if (!data.noExport) history.openPgnExport = function(id, saveNow) { exported.push([id, saveNow]) }
        if (data.before) loadGames(data.before)
        else history.requestFiltered()
        var pending = history.pendingHistoryRequest
        var message = "Could not replay this game. Try again or export its PGN."
        history.handleMessage(Object.assign({type: "GameMovesFailed", request_id: 7, game_id: "draft1",
                                             draft_recovery: true, message: message}, data.reply))
        if (data.after)
            history.handleMessage({type: "GameHistory", request_id: pending, games: data.after})
        var button = findChild(history, "historyDraftExportPgn")
        compare(button.visible, data.shown)
        compare(findChild(history, "historyErrorNotice").text, message)
        if (data.row) {
            compare(history.games[0].pgn_fallback, data.row.pgn_fallback)
            compare(history.games[0].review_supported, data.row.review_supported)
        }
        if (!data.shown) return
        verify(waitForRendering(button))
        verify(button.enabled)
        compare(button.text, "Export PGN")
        mouseClick(button)
        compare(exported, [["draft1", false]])
        history.gameExportCoolingDown = true
        verify(!button.enabled)
        compare(button.text, "Export available shortly")
        history.gameExportCoolingDown = false
        history.openingReview = true
        verify(!button.enabled)
        compare(button.text, "Export PGN")
    }

    // A row Review cannot open goes straight to its PGN, without saving.
    function test_aGameReviewCannotOpenGoesToItsPgn() {
        var exported = []
        history.openPgnExport = function(id, saveNow) { exported.push([id, saveNow]) }
        var row = showGame({review_supported: false})
        history.errorMessage = "Could not open this game."
        mouseClick(row, row.width / 2, row.height / 2)
        compare(exported, [["selected", false]])
        compare(selectedGame, null)
        compare(history.errorMessage, "")
    }

    // The line under the bar counts what loaded, and is gone while the
    // list area says it is loading.
    function test_theHeaderCountsWhatLoaded() {
        var header = findChild(history, "historyHeader")
        history.requestFiltered()
        verify(!header.visible)
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest, games: []})
        verify(!header.visible)
        loadGames([{game_id: "one"}])
        verify(header.visible)
        compare(header.text, "1 game loaded")
        loadGames([{game_id: "one"}, {game_id: "two"}])
        compare(header.text, "2 games loaded")
        history.gameExportCoolingDown = true
        compare(header.text, "Game exports available shortly")
        history.openingReview = true
        compare(header.text, "Opening game…")
    }

    // The outlined notice shows only with something to say, its text sits
    // evenly inside the outline, and Retry comes only with a failed read.
    function test_theErrorNoticeShowsOnlyWithSomethingToSay() {
        var panel = findChild(history, "historyErrorPanel")
        var notice = findChild(history, "historyErrorNotice")
        var retry = findChild(history, "retryGameHistoryButton")
        loadGames([{game_id: "one"}])
        verify(!panel.visible)
        history.errorMessage = "Could not open this game."
        verify(panel.visible && waitForRendering(panel))
        verify(!retry.visible)
        var column = notice.parent
        compare(column.x, theme.spacingSmall)
        compare(column.y, theme.spacingSmall)
        compare(column.x * 2 + column.width, panel.width)
        compare(column.y * 2 + column.height, panel.height)

        history.requestFiltered()
        history.handleMessage({type: "GameHistoryFailed", request_id: history.pendingHistoryRequest,
                               message: "History unavailable"})
        verify(retry.visible && retry.enabled)
        compare(retry.text, "Retry")
        history.historyRetryAt = Date.now() + 60000
        verify(!retry.enabled)
        compare(retry.text, "Retry available shortly")
        history.historyRetryAt = 0
        verify(waitForRendering(retry))
        var sent = sentMessages.length
        mouseClick(retry)
        compare(sentMessages.length, sent + 1)
        compare(sentMessages[sent].type, "RequestGameHistory")
    }

    // A filter change during a wait says why nothing loads, naming the
    // most recent cause it has, and cancels only a read that is out.
    function test_aFilterChangeDuringAWaitSaysWhy_data() {
        return [
            {tag: "the wait's own words", cooldown: "Lichess asked to wait 30 seconds.", older: "Older failed",
                load: "First failed", shown: "Lichess asked to wait 30 seconds."},
            {tag: "an older read's failure", older: "Older failed", load: "", shown: "Older failed"},
            {tag: "the list's failure", load: "First failed", shown: "First failed"},
            {tag: "nothing said", shown: "Lichess limited game history requests."}
        ]
    }

    function test_aFilterChangeDuringAWaitSaysWhy(data) {
        loadGames([{game_id: "one"}])
        history.historyCooldownMessage = data.cooldown || ""
        history.olderLoadError = data.older || ""
        history.loadError = data.load || ""
        history.historyRetryAt = Date.now() + 60000
        var sent = sentMessages.length
        history.filterRated = "rated"
        history.requestFiltered()
        compare(sentMessages.length, sent)
        compare(history.loadError, data.shown)
        verify(!history.loading)
    }

    // The footer waits while a read is out, a Review opens or Lichess asks
    // for a wait; a failed or empty older page says so under it.
    function test_loadOlderGamesWaitsForWhatHoldsItBack() {
        var button = findChild(history, "loadOlderGamesButton")
        var cursor = {until_ms: 1765526400001, seen_at_cutoff: ["one"]}
        history.requestFiltered()
        history.loadOlderGames()
        compare(sentMessages.length, 1)
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                               games: [{game_id: "one"}], next_cursor: cursor})
        verify(button.visible && button.enabled)
        compare(button.title, "Load older games")
        compare(button.subtitle, "")

        history.openingReview = true
        verify(!button.enabled)
        history.loadOlderGames()
        compare(sentMessages.length, 1)
        history.openingReview = false
        history.historyRetryAt = Date.now() + 60000
        verify(!button.enabled)
        compare(button.title, "Retry available shortly")
        history.loadOlderGames()
        compare(sentMessages.length, 1)
        history.historyRetryAt = 0

        // Request numbers start at 1 with the app.
        testCase.requestSequence = 0
        history.loadOlderGames()
        compare(sentMessages.length, 2)
        compare(sentMessages[1].request_id, 1)
        compare(sentMessages[1].cursor, cursor)
        verify(!button.enabled)
        compare(button.title, "Loading older games…")
        history.loadOlderGames()
        compare(sentMessages.length, 2)

        history.handleMessage({type: "GameHistoryFailed", request_id: 1, message: ""})
        verify(button.enabled)
        compare(button.title, "Retry loading older games")
        compare(button.subtitle, "Lichess could not load older games.")
        history.historyRetryAt = Date.now() + 60000
        compare(button.subtitle, "Lichess could not load older games.")
        history.historyRetryAt = 0

        history.loadOlderGames()
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                               games: [{game_id: "one"}], next_cursor: cursor})
        compare(history.games.length, 1)
        compare(button.title, "Load older games")
        compare(button.subtitle, "No new games on that page.")
        history.historyRetryAt = Date.now() + 60000
        compare(button.subtitle, "")
        history.historyRetryAt = 0
        history.loadOlderGames()
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                               games: [{game_id: "two"}], next_cursor: cursor})
        compare(history.games.length, 2)
        compare(button.subtitle, "")

        // With no older page to read, the footer reads nothing.
        history.handleMessage({type: "GameHistory", request_id: 0, games: []})
        history.nextHistoryCursor = null
        var sent = sentMessages.length
        history.loadOlderGames()
        compare(sentMessages.length, sent)
    }

    // A failed older read can grow its footer past the page it was tapped
    // on; the view follows it so its error is seen. Tapped from elsewhere,
    // the view stays where the reader is.
    function test_aFailedOlderReadKeepsItsFooterInView() {
        var pager = findChild(history, "historyList")
        var button = findChild(history, "loadOlderGamesButton")
        var games = []
        for (var i = 0; i < 20; i++)
            games.push({game_id: "g" + i, opponent_name: "Opponent " + i, result: "draw"})
        var error = "Lichess could not load older games. It may be busy or down for maintenance, " +
            "so wait a moment and then try loading them again from this button."
        var followed = 0
        for (var h = 1100; h <= 1900; h += 37) {
            height = h
            history.requestFiltered()
            history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                                   games: games, next_cursor: {until_ms: 1}})
            verify(waitForRendering(pager))
            pager.lastPage()
            verify(history.olderButtonInView(), "height " + h)
            var viewBottom = pager.contentY + pager.pageHeight
            history.loadOlderGames()
            history.handleMessage({type: "GameHistoryFailed", request_id: history.pendingHistoryRequest,
                                   message: error})
            verify(waitForRendering(pager))
            tryVerify(function() { return history.olderButtonInView() }, 1000, "height " + h)
            if (button.y + button.height > viewBottom + pager.positionTolerance) followed++
        }
        verify(followed > 0)

        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                               games: games, next_cursor: {until_ms: 1}})
        verify(waitForRendering(pager))
        pager.firstPage()
        compare(pager.contentY, 0)
        verify(!history.olderButtonInView())
        history.loadOlderGames()
        history.handleMessage({type: "GameHistoryFailed", request_id: history.pendingHistoryRequest,
                               message: error})
        verify(waitForRendering(pager))
        wait(50)
        compare(pager.contentY, 0)
    }

    // Rows carry their own rules: each starts where the last ends, and
    // only a footer under rows is set apart from them.
    function test_rowsMeetAndOnlyTheFooterIsSetApart_data() {
        return [
            {tag: "one row and older games", count: 1, older: true},
            {tag: "three rows and older games", count: 3, older: true},
            {tag: "three rows, the archive's end", count: 3, older: false},
            {tag: "an empty page and older games", count: 0, older: true}
        ]
    }

    function test_rowsMeetAndOnlyTheFooterIsSetApart(data) {
        var button = findChild(history, "loadOlderGamesButton")
        var state = findChild(history, "historyEmptyState")
        var column = button.parent
        var games = []
        for (var i = 0; i < data.count; i++) games.push({game_id: "g" + i, opponent_name: "Opponent " + i})
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest, games: games,
                               next_cursor: data.older ? {until_ms: 1} : null})
        verify(waitForRendering(column))
        var rows = Array.prototype.filter.call(column.children, function(child) {
            return child.objectName === "historyGameRow"
        })
        compare(rows.length, data.count)
        for (var r = 1; r < rows.length; r++) compare(rows[r].y, rows[r - 1].y + rows[r - 1].height)
        var last = rows.length ? rows[rows.length - 1] : state
        var end = last.y + last.height
        compare(button.visible, data.older)
        if (data.older) compare(button.y, end + (rows.length ? theme.spacingSmall : 0))
        else compare(column.height, end)
    }

    // Each choice alone makes a filter: Reset wakes for it in the draft,
    // and an empty list says the filters found nothing.
    function test_eachChoiceAloneIsAFilter_data() {
        return [
            {tag: "game type", field: "Rated", value: "rated"},
            {tag: "speed", field: "Speed", value: "blitz"},
            {tag: "side", field: "Color", value: "black"}
        ]
    }

    function test_eachChoiceAloneIsAFilter(data) {
        var reset = findChild(history, "historyResetFilters")
        history.openFilters()
        verify(!reset.enabled)
        history["draft" + data.field] = data.value
        verify(reset.enabled)
        history.applyFilters()
        verify(history.filtersActive)
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest, games: []})
        compare(findChild(history, "historyEmptyTitle").text, "No games match these filters.")
    }

    // The dialog closes from its background; its choices sit two to a row
    // and its two actions share the footer.
    function test_theFilterDialogLaysOutAndCloses() {
        var dialog = findChild(history, "historyFilterDialog")
        history.openFilters()
        verify(dialog.visible && waitForRendering(dialog))
        var grid = findChild(dialog, "historySpeed_bullet").parent
        var speeds = ["ultraBullet", "bullet", "blitz", "rapid", "classical", "correspondence"].map(function(id) {
            return findChild(dialog, "historySpeed_" + id)
        })
        for (var s = 0; s < speeds.length; s++) {
            compare(speeds[s].y, speeds[s - s % 2].y)
            if (s % 2) {
                compare(speeds[s].x + speeds[s].width, grid.width)
                compare(speeds[s].x, speeds[s - 1].x + speeds[s - 1].width + grid.spacing)
            } else {
                compare(speeds[s].x, 0)
                if (s) verify(speeds[s].y > speeds[s - 1].y)
            }
        }
        var reset = findChild(dialog, "historyResetFilters")
        var apply = findChild(dialog, "historyApplyFilters")
        var footer = reset.parent
        compare(reset.x, 0)
        compare(apply.x, reset.width + footer.spacing)
        compare(apply.x + apply.width, footer.width)
        compare(reset.width, apply.width)

        var panel = findChild(dialog, "dialogPanel")
        var below = panel.mapToItem(dialog, 0, panel.height).y
        verify(below + 20 < dialog.height)
        mouseClick(dialog, dialog.width / 2, below + 10)
        verify(!history.showFilters)
        verify(!dialog.visible)
        compare(sentMessages.length, 0)
    }

    // A screen opens loading, light, with no dialog or notice up.
    function test_aNewScreenOpensLoadingWithNothingElseUp() {
        var sent = []
        var screen = createTemporaryObject(freshHistory, testCase)
        screen.nextRequestId = function() { return 1 }
        screen.backendSender = function(message) { sent.push(message) }
        compare(sent.length, 1)
        compare(sent[0].type, "RequestGameHistory")
        verify(screen.loading)
        verify(!screen.loadingOlder)
        compare(String(screen.color), String(theme.background))
        verify(waitForRendering(screen))
        compare(findChild(screen, "historyEmptyTitle").text, "Loading your games…")
        verify(findChild(screen, "historyEmptyState").visible)
        verify(!findChild(screen, "historyHeader").visible)
        verify(!findChild(screen, "historyFilterDialog").visible)
        verify(!findChild(screen, "historyErrorPanel").visible)
        verify(!findChild(screen, "historyUnavailableGamesNotice").visible)
        verify(!findChild(screen, "loadOlderGamesButton").visible)
        screen.handleMessage({type: "GameHistory", request_id: 1, games: []})
        compare(findChild(screen, "historyEmptyTitle").text, "No finished games yet.")
        verify(!findChild(screen, "historyEndNotice").visible)
    }

    // With no rating to place, a long name keeps the heading to its own
    // line, cut at the card's edge.
    function test_aNameWithoutARatingKeepsTheHeadingToOneLine() {
        var row = showGame({opponent_name: "WWWWWWWWWWWWWWWWWWWW", opponent_rating: null,
                            created_at_ms: history.referenceTimeMs - 3 * 86400000})
        var name = findChild(row, "historyOpponentName")
        verify(!findChild(row, "historyOpponentRating").visible)
        verify(name.truncated)
        compare(findChild(row, "historyGameHeading").height, name.height)
    }

    // Each card rules its foot; only the first also rules its top, so
    // cards share one rule between them.
    function test_onlyTheFirstCardRulesItsTop() {
        loadGames([{game_id: "first", opponent_name: "One"}, {game_id: "second", opponent_name: "Two"}])
        var rows = Array.prototype.filter.call(findChild(history, "historyGameRow").parent.children,
            function(child) { return child.objectName === "historyGameRow" })
        verify(waitForRendering(rows[1]))
        function rules(row, top) {
            return Array.prototype.filter.call(row.children, function(child) {
                return child.visible && child.height === 2 && child.width === row.width &&
                    child.y === (top ? 0 : row.height - 2)
            }).length
        }
        compare([rules(rows[0], true), rules(rows[0], false)], [1, 1])
        compare([rules(rows[1], true), rules(rows[1], false)], [0, 1])
    }

    // A card with no meta line or details to show leaves their lines out.
    function test_aCardSaysOnlyWhatItKnows() {
        loadGames([{game_id: "bare", opponent_name: "Opponent"}])
        var row = findChild(history, "historyGameRow")
        verify(row && waitForRendering(row))
        var meta = findChild(row, "historyGameMeta")
        compare(meta.text, "")
        verify(!meta.parent.visible)
        compare(findChild(row, "historyGameDetails").text, "")
        verify(!findChild(row, "historyGameDetails").visible)
        verify(!findChild(row, "historyAnalysis").visible)
    }

    // The app's first request is number 1; a filter change during a wait
    // still cancels it, and with nothing out cancels nothing.
    function test_aWaitCancelsTheFirstReadAndNothingElse() {
        testCase.requestSequence = 0
        history.requestFiltered()
        compare(sentMessages[0].request_id, 1)
        history.historyRetryAt = Date.now() + 60000
        history.filterRated = "rated"
        history.requestFiltered()
        compare(sentMessages.slice(1), [{type: "CancelGameHistory", request_id: 1}])
        history.filterRated = "casual"
        history.requestFiltered()
        compare(sentMessages.length, 2)
    }

    // A rating with no room beside the name takes the second heading line
    // even with no date to share it, and the meta line stays below it.
    function test_aRatingUnderTheNameTakesItsLineWithoutADate() {
        var row = showGame({opponent_name: "a_very_long_username_indeed", opponent_rating: 2345,
                            created_at_ms: null})
        var name = findChild(row, "historyOpponentName")
        var rating = findChild(row, "historyOpponentRating")
        var meta = findChild(row, "historyGameMeta")
        verify(!findChild(row, "historyGameDate").visible)
        verify(rating.visible)
        var ratingTop = rating.mapToItem(row, 0, 0).y
        verify(ratingTop >= name.mapToItem(row, 0, 0).y + name.height - 1)
        verify(meta.mapToItem(row, 0, 0).y >= ratingTop + rating.height - 1)
        verify(findChild(row, "historyGameHeading").height > name.height + 1)
    }

    function historyRows(screen) {
        return Array.prototype.filter.call(findChild(screen, "loadOlderGamesButton").parent.children,
            function(child) { return child.objectName === "historyGameRow" })
    }

    // Where a visit keeps its place: the row the page starts in and how
    // far into it, moved to the nearest row left when the game Review
    // opened leaves the filtered list.
    function test_aVisitKeepsItsPlaceByRow_data() {
        return [
            {tag: "inside the first game", anchor: 0, reviewed: null, index: 0, inset: 5, reviewedIndex: -1},
            {tag: "past the last game", anchor: "footer", cursor: true, reviewed: null, index: 6, inset: 0,
                reviewedIndex: -1},
            {tag: "a kept game", anchor: 3, reviewed: 3, speed: "blitz", index: 3, inset: 5, reviewedIndex: 3},
            {tag: "removed above the page", anchor: 3, reviewed: 1, index: 2, inset: 5, reviewedIndex: -1},
            {tag: "removed where the page starts", anchor: 3, reviewed: 3, index: 3, inset: 0, reviewedIndex: -1},
            {tag: "removed where the page starts, no more to read", anchor: 3, reviewed: 3, index: 3, inset: 0,
                reviewedIndex: -1},
            {tag: "removed below the page", anchor: 2, reviewed: 5, index: 2, inset: 5, reviewedIndex: -1},
            {tag: "removed last, where the page starts", anchor: 5, reviewed: 5, index: 4, inset: 0,
                reviewedIndex: -1},
            {tag: "removed last, older games follow", anchor: 5, reviewed: 5, cursor: true, index: 5, inset: 0,
                reviewedIndex: -1}
        ]
    }

    function test_aVisitKeepsItsPlaceByRow(data) {
        var pager = findChild(history, "historyList")
        var button = findChild(history, "loadOlderGamesButton")
        history.filterSpeed = "blitz"
        history.requestFiltered()
        history.handleMessage({type: "GameHistory", request_id: history.pendingHistoryRequest,
                               games: gamesForPaging(6), next_cursor: data.cursor ? {until_ms: 1} : null})
        verify(waitForRendering(pager))
        var rows = historyRows(history)
        compare(rows.length, 6)
        pager.contentY = data.anchor === "footer" ? button.y : rows[data.anchor].y + 5
        var reviewedId = data.reviewed === null ? "" : "archive-" + data.reviewed
        var visit = history.captureHistoryVisit(reviewedId, data.reviewed === null ? null
                                                : {speed: data.speed || "rapid"})
        compare(visit.games.length, data.reviewed === null || data.speed ? 6 : 5)
        compare(visit.restoredPosition.index, data.index)
        compare(visit.restoredPosition.inset, data.inset)
        verify(Object.is(visit.restoredPosition.reviewedIndex, data.reviewedIndex))
        pager.contentY = 0
    }

    // Back from Review at the same size, History shows the page it left;
    // at another size it shows the game that was reviewed.
    function test_backFromReviewHistoryShowsWhereItLeft_data() {
        return [
            {tag: "same size", width: 954, reviewed: "onPage"},
            {tag: "same size, the reviewed game on another page", width: 954, reviewed: 0},
            {tag: "narrower", width: 620, reviewed: "onPage"},
            {tag: "narrower, the first game reviewed", width: 620, reviewed: 0}
        ]
    }

    function test_backFromReviewHistoryShowsWhereItLeft(data) {
        var pager = findChild(history, "historyList")
        tryCompare(history, "width", 954)
        loadGames(gamesForPaging(24, true))
        verify(waitForRendering(pager))
        pager.firstPage()
        pager.pageDown()
        var left = pager.contentY
        verify(left > 0)
        var rows = historyRows(history)
        var anchor = rows.findIndex(function(row) { return row.y + row.height > left })
        // The page's last game, which a narrower card pushes to a later page.
        var lastOnPage = anchor
        while (lastOnPage + 1 < rows.length && rows[lastOnPage + 1].headingOnPage) lastOnPage++
        verify(lastOnPage + 1 < rows.length)
        var reviewed = data.reviewed === 0 ? 0 : lastOnPage
        verify(reviewed !== anchor)
        var visit = history.captureHistoryVisit("archive-" + reviewed, null)
        width = data.width
        var screen = createTemporaryObject(freshHistory, testCase, visit)
        var screenPager = findChild(screen, "historyList")
        verify(waitForRendering(screen))
        var screenRows = historyRows(screen)
        compare(screenRows.length, 24)
        function pageStart(y) { return screenPager.effectivePageStops[screenPager.pageIndexFor(y)] }
        if (data.width === 954) {
            tryCompare(screenPager, "contentY", left)
        } else {
            tryCompare(screenPager, "contentY", pageStart(screenRows[reviewed].y))
            // Keeping the old page's first game would show another page.
            verify(pageStart(screenRows[anchor].y) !== screenPager.contentY)
        }
        // A game reviewed from another page stays off the page left.
        compare(screenRows[reviewed].headingOnPage, data.width !== 954 || data.reviewed !== 0)
    }
}
