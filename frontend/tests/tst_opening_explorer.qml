import QtQuick 2.5
import QtTest 1.2
import "../ui"

// The opening explorer dialog and its move rows on their own: what each
// lookup state says and offers, how counts and splits are written, and how
// a row draws its split. tst_app_message_routing.qml and
// tst_game_review_layout.qml cover it on the Review screen.
TestCase {
    id: testCase
    name: "OpeningExplorer"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Theme { id: theme }

    Component {
        id: dialogComponent
        OpeningExplorerDialog { anchors.fill: parent; visible: true }
    }

    Component {
        id: rowComponent
        OpeningMoveRow { width: 900; title: "e4"; gamesLabel: "7" }
    }

    function openDialog(properties) {
        var dialog = createTemporaryObject(dialogComponent, testCase, properties || {})
        verify(dialog)
        return dialog
    }

    function move(uci, san, white, draws, black) {
        return {uci: uci, san: san, white: white, draws: draws, black: black}
    }

    function ready(moves, opening) {
        var stats = {white: 0, draws: 0, black: 0, moves: moves, opening: opening || null}
        for (var m of moves) {
            stats.white += m.white
            stats.draws += m.draws
            stats.black += m.black
        }
        return {phase: "ready", data: stats}
    }

    // Nothing asked yet: both databases, and a way to load.
    function test_aNewDialogOffersBothDatabasesAndALoad() {
        var dialog = openDialog()
        verify(findChild(dialog, "openingDatabaseSelector").visible)
        verify(!findChild(dialog, "openingDatabaseNote").visible)
        verify(!findChild(dialog, "openingName").visible)
        verify(!findChild(dialog, "openingExplorerStatus").visible)
        verify(!findChild(dialog, "openingMovesHeader").visible)
        var retry = findChild(dialog, "openingExplorerRetry")
        verify(retry.visible && retry.enabled)
        compare(retry.text, "Load statistics")
        // Rows wait for a board that can try them.
        dialog.lookup = ready([move("e2e4", "e4", 1, 0, 0)])
        var row = findChild(dialog, "openingMove-e2e4")
        verify(!row.enabled)
        compare(row.marker, "")
    }

    function test_chess960OffersOnlyLichessGames() {
        var dialog = openDialog({mastersOffered: false})
        verify(!findChild(dialog, "openingDatabaseSelector").visible)
        verify(findChild(dialog, "openingDatabaseNote").visible)
    }

    function test_countsReadAsLichessWritesThem_data() {
        return [
            {tag: "one", count: 1, label: "1 game", short: "1"},
            {tag: "none", count: 0, label: "0 games", short: "0"},
            {tag: "a few", count: 5, label: "5 games", short: "5"},
            {tag: "grouped", count: 1234567, label: "1,234,567 games", short: "1,234,567"},
            {tag: "just under ten million", count: 9999999, short: "9,999,999"},
            {tag: "ten million", count: 1e7, short: "10M"},
            {tag: "never rounded up", count: 999999999, short: "999M"},
            {tag: "a billion", count: 1e9, short: "1.0B"},
            {tag: "billions", count: 1234567890, short: "1.2B"},
            {tag: "just under ten billion", count: 9999999999, short: "9.9B"},
            {tag: "ten billion", count: 1e10, short: "10B"},
        ]
    }

    function test_countsReadAsLichessWritesThem(data) {
        var dialog = openDialog()
        if (data.label !== undefined)
            compare(dialog.gamesLabel(data.count), data.label)
        compare(dialog.gamesCount(data.count), data.short)
    }

    // Whole percentages that sum to 100, leftover points by remainder.
    function test_splitsSumToAHundred_data() {
        return [
            {tag: "no games", counts: [0, 0, 0], split: [0, 0, 0], words: "No recorded games"},
            {tag: "one game", counts: [1, 0, 0], split: [100, 0, 0], words: "1 game\n100% White · 0% Draw · 0% Black"},
            {tag: "draws have the largest remainder", counts: [1, 2, 4], split: [14, 29, 57],
             words: "7 games\n14% White · 29% Draw · 57% Black"},
            {tag: "black has the largest remainder", counts: [4, 1, 2], split: [57, 14, 29]},
            {tag: "two leftover points", counts: [337, 335, 328], split: [34, 33, 33]},
            // Equal remainders go White, Draw, Black, whatever the engine's sort.
            {tag: "even thirds", counts: [1, 1, 1], split: [34, 33, 33]},
            {tag: "a tie behind the largest remainder", counts: [42, 42, 41], split: [34, 33, 33]},
            {tag: "a tie between draws and black", counts: [2, 1, 1], split: [50, 25, 25]},
            {tag: "tied draws and black take the leftover", counts: [41, 42, 42], split: [33, 34, 33]},
        ]
    }

    function test_splitsSumToAHundred(data) {
        var dialog = openDialog()
        var counts = move("e2e4", "e4", data.counts[0], data.counts[1], data.counts[2])
        compare(dialog.percentages(counts), data.split)
        if (data.words !== undefined)
            compare(dialog.results(counts), data.words)
    }

    // What each state of the lookup says, and what Retry offers.
    function test_eachLookupStateSaysWhereItStands_data() {
        var failed = {phase: "failed", message: "Lichess could not be reached."}
        return [
            {tag: "not asked", lookup: null, status: "", retry: "Load statistics", enabled: true},
            {tag: "not asked, waiting", lookup: null, cooling: true, wait: "Try again in 30 s.",
             status: "Try again in 30 s.", retry: "Statistics available shortly", enabled: false},
            {tag: "not asked, waiting without words", lookup: null, cooling: true,
             status: "Lichess limited opening statistics requests.", retry: "Statistics available shortly", enabled: false},
            {tag: "loading", lookup: {phase: "pending"}, status: "Loading opening statistics…"},
            {tag: "loading through a wait", lookup: {phase: "pending"}, cooling: true, wait: "Try again in 30 s.",
             status: "Loading opening statistics…"},
            {tag: "failed", lookup: failed, status: "Lichess could not be reached.", retry: "Retry", enabled: true, error: true},
            {tag: "failed, a spent wait's words left", lookup: failed, wait: "Try again in 30 s.",
             status: "Lichess could not be reached.", retry: "Retry", enabled: true, error: true},
            {tag: "failed, waiting", lookup: failed, cooling: true, wait: "Try again in 30 s.",
             status: "Try again in 30 s.", retry: "Retry available shortly", enabled: false, error: true},
            {tag: "no games", lookup: ready([]), status: "No games found at this position."},
            {tag: "one game", lookup: ready([move("e2e4", "e4", 1, 0, 0)]), status: "1 game", header: true},
            {tag: "games without continuations", lookup: {phase: "ready", data: {white: 600, draws: 34, black: 600, moves: []}},
             status: "1,234 games · No continuations found"},
            {tag: "two moves", lookup: ready([move("e2e4", "e4", 3, 1, 2), move("d2d4", "d4", 1, 0, 0)]),
             status: "7 games", header: true},
        ]
    }

    function test_eachLookupStateSaysWhereItStands(data) {
        var dialog = openDialog({coolingDown: !!data.cooling, cooldownMessage: data.wait || "",
                                 lookup: data.lookup})
        var status = findChild(dialog, "openingExplorerStatus")
        compare(status.text, data.status)
        compare(status.visible, data.status.length > 0)
        compare(status.color, data.error ? theme.errorText : theme.textMuted)
        var retry = findChild(dialog, "openingExplorerRetry")
        compare(retry.visible, data.retry !== undefined)
        if (data.retry !== undefined) {
            compare(retry.text, data.retry)
            compare(retry.enabled, data.enabled)
        }
        compare(findChild(dialog, "openingMovesHeader").visible, !!data.header)
    }

    function test_theOpeningIsNamedWhenLichessNamesIt() {
        var dialog = openDialog({lookup: ready([move("e2e4", "e4", 1, 0, 0)], {eco: "B00", name: "King's Pawn"})})
        var name = findChild(dialog, "openingName")
        verify(name.visible && name.font.bold)
        compare(name.text, "B00 · King's Pawn")
        dialog.lookup = ready([move("e2e4", "e4", 1, 0, 0)], {eco: "", name: "King's Pawn"})
        compare(name.text, "King's Pawn")
        dialog.lookup = ready([move("e2e4", "e4", 1, 0, 0)], {eco: "B00", name: ""})
        verify(!name.visible)
    }

    // Paged by row, every page (the last too) starts on a move.
    function test_everyPageStartsOnAMove() {
        var moves = []
        for (var i = 0; i < 30; ++i) moves.push(move("m" + i, "N" + i, i + 1, 1, 1))
        var dialog = openDialog({lookup: ready(moves), canTryMove: true})
        var pager = findChild(dialog, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 })
        var rows = []
        for (i = 0; i < 30; ++i) rows.push(findChild(dialog, "openingMove-m" + i))
        var stops = pager.effectivePageStops
        for (var p = 1; p < stops.length; ++p)
            verify(rows.some(function(row) { return Math.abs(row.y - stops[p]) < 0.5 }),
                   "page " + (p + 1) + " starts on a move")
    }

    function segments(row) {
        var lane = findChild(row, "openingMoveResults").children[0]
        var found = []
        for (var i = 0; i < lane.children.length; ++i)
            if (lane.children[i].hasOwnProperty("share")) found.push(lane.children[i])
        return found
    }

    function test_aRowDrawsTheSplitInTheSidesColours() {
        var row = createTemporaryObject(rowComponent, testCase, {shares: [14, 29, 57]})
        verify(waitForRendering(row))
        compare(row.border.width, 1)
        compare(row.color, theme.buttonBackground)
        verify(findChild(row, "openingMoveSan").font.bold)
        var bar = findChild(row, "openingMoveResults")
        var parts = segments(row)
        compare(parts.length, 3)
        var colours = [row.whiteShare, row.drawShare, row.blackShare]
        var x = 0
        for (var i = 0; i < 3; ++i) {
            fuzzyCompare(parts[i].width, bar.width * row.shares[i] / 100, 0.01)
            compare(parts[i].x, x)
            x += parts[i].width
            compare(parts[i].color, colours[i])
            var label = parts[i].children[0]
            compare(label.text, row.shares[i] + "%")
            verify(label.font.bold)
            // Light ink on Black's segment, dark on the others.
            compare(label.color, i === 2 ? row.whiteShare : row.blackShare)
        }
        // The frame around the bar.
        compare(bar.children[1].border.width, 2)
        // A side with no share takes no room; one too thin hides its label.
        row.shares = [97, 3, 0]
        compare(parts[2].width, 0)
        verify(parts[0].children[0].visible)
        verify(!parts[1].children[0].visible)
    }

    function test_aNewRowShowsNoSplit() {
        var row = createTemporaryObject(rowComponent, testCase)
        for (var part of segments(row)) compare(part.width, 0)
    }

    function test_theTryMarkerOnlyWhenAMoveCanBeTried() {
        var row = createTemporaryObject(rowComponent, testCase, {shares: [50, 0, 50]})
        verify(waitForRendering(row))
        var bar = findChild(row, "openingMoveResults")
        var fullRight = bar.x + bar.width
        var marker = null
        for (var i = 0; i < row.children.length; ++i) {
            var child = row.children[i]
            if (child.font !== undefined && child.font.capitalization === Font.AllUppercase) marker = child
        }
        verify(marker)
        verify(!marker.visible)
        compare(fullRight, row.width - theme.spacingSmall)
        row.marker = "Try"
        verify(marker.visible && marker.font.bold)
        compare(marker.font.letterSpacing, 1)
        compare(bar.x + bar.width, marker.x - theme.spacingSmall)
    }

    // The longest moves Lichess writes are seven characters: a promotion with
    // check or mate, or a queen named by its square. In bold at the caption
    // size they need up to 139 px, and the standard move column left 130, so
    // they lost their end (round 225). The column takes the widest listed;
    // the bar beside it gives way and still shows the split.
    Item { id: canvas }

    function test_everyListedMoveShowsWhole_data() {
        var sizes = [[954, 1696], [1696, 954], [1620, 2160], [2160, 1620], [1404, 1872], [1872, 1404]]
        var rows = []
        for (var size of sizes)
            for (var san of ["gxh8=Q+", "exd8=Q#", "Qh4xh4+", "Nbxd7+", "O-O-O+"])
                rows.push({tag: size[0] + "x" + size[1] + " " + san, width: size[0], height: size[1], san: san})
        return rows
    }

    function test_everyListedMoveShowsWhole(data) {
        canvas.width = data.width
        canvas.height = data.height
        var dialog = createTemporaryObject(dialogComponent, canvas, {canTryMove: true})
        verify(dialog)
        dialog.lookup = ready([move("e2e4", "e4", 52000, 31000, 40000), move("g7h8q", data.san, 1234567, 89, 98765)])
        verify(waitForRendering(dialog))
        for (var uci of ["e2e4", "g7h8q"]) {
            var row = findChild(dialog, "openingMove-" + uci)
            verify(row && row.visible, uci)
            var san = findChild(row, "openingMoveSan")
            verify(!san.truncated, san.text + " is cut short in " + san.width + " px")
            verify(san.contentWidth <= san.width + 0.5, san.text)
            compare(san.text, uci === "e2e4" ? "e4" : data.san)
            var games = findChild(row, "openingMoveGames")
            verify(!games.truncated && games.contentWidth <= games.width + 0.5, games.text)
            var bar = findChild(row, "openingMoveResults")
            verify(bar.x >= games.x + games.width - 0.5)
            verify(bar.width >= theme.touchTarget, bar.width)
            verify(bar.x + bar.width <= row.width, uci)
        }
        // Every row keeps one column edge.
        compare(findChild(findChild(dialog, "openingMove-e2e4"), "openingMoveGames").x,
                findChild(findChild(dialog, "openingMove-g7h8q"), "openingMoveGames").x)
    }

    // The caption's final "k" lays out a pixel past its advance. The
    // caption names the three sides wherever Text shows them whole, and the
    // bar just short of that: a 2 px margin had named the bar with room to
    // spare (round 232).
    Text { id: laidCaption; visible: false; textFormat: Text.PlainText; text: "White · Draw · Black" }

    function test_theResultsCaptionNamesTheSidesWhereverTheyFit() {
        var dialog = openDialog()
        dialog.lookup = ready([move("e2e4", "e4", 52000, 31000, 40000)])
        verify(waitForRendering(dialog))
        var caption = findChild(dialog, "openingResultsCaption")
        verify(caption && caption.visible)
        laidCaption.font = caption.font
        var laid = laidCaption.implicitWidth
        var steps = [0, 0.25, 0.5, 1, 1.5, 2]
        for (var s = 0; s < steps.length; ++s) {
            caption.width = laid + steps[s]
            compare(caption.text, "White · Draw · Black", "in " + caption.width + " px (Text needs " + laid + ")")
            verify(!caption.truncated, "cut short in " + caption.width + " px")
        }
        caption.width = laid - 0.25
        compare(caption.text, "Results")
        verify(!caption.truncated)
    }

    // The column header draws its three captions once each: the copy that
    // measures the results caption stays hidden (round 260).
    function test_theColumnHeaderDrawsEachCaptionOnce() {
        var dialog = openDialog()
        dialog.lookup = ready([move("e2e4", "e4", 52000, 31000, 40000)])
        verify(waitForRendering(dialog))
        var header = findChild(dialog, "openingMovesHeader")
        verify(header && header.visible)
        var shown = []
        for (var i = 0; i < header.children.length; i++) {
            var caption = header.children[i]
            if (caption.visible && caption.text !== undefined && caption.text.length > 0)
                shown.push(caption.text)
        }
        compare(shown.join(" | "), "Move | Games | White · Draw · Black")
    }
}
