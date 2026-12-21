import QtQuick 2.5
import QtTest 1.2

// Review's score sheet keeps its lines while their moves are filled in.
// Opening a replay hands Review its moves, positions, clocks and analysis
// one after another (main.qml's onLoaded); a sheet rebuilt whenever a line's
// text changed built every line of an analysed game with clocks three times,
// about two thirds of the time to open a long game. The lines are kept by
// count, and clocks, judgments, numbers and moves arriving later fill the
// same lines in place.
TestCase {
    name: "ReviewSheet"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    // Black to move at move 12 of some position: the sheet starts "12. …".
    readonly property string blackStartFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 12"
    // White to move at move 30: same line count, other numbers.
    readonly property string laterStartFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 30"

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
    }

    function shuffle(plies) {
        var moves = []
        for (var i = 0; i < plies; i++) moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
        return moves
    }

    function sameFens(plies, first) {
        var fens = [first || startFen]
        for (var i = 0; i < plies; i++) fens.push(startFen)
        return fens
    }

    function clocks(plies) {
        var out = []
        for (var i = 0; i < plies; i++) out.push(600000 - i * 1000)
        return out
    }

    // A judgment on every seventh ply, the rest plain evaluations.
    function judged(plies) {
        var out = []
        for (var i = 0; i < plies; i++)
            out.push(i % 7 === 3 ? {eval_cp: 80, judgment: "Mistake", judgment_comment: "Mistake. Nc3 was best."}
                                 : {eval_cp: 10})
        return out
    }

    function openReview(packet) {
        screen.item.selectGameForReview({game_id: "sheet", opponent_name: "Owl", result: "win"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply(Object.assign({type: "GameMoves", request_id: requestId, game_id: "sheet"}, packet))
        var review = screen.item
        compare(review.pgnGameId, "sheet")
        verify(waitForRendering(review))
        return review
    }

    function lines(review) {
        var found = []
        function collect(item) {
            if (item.objectName === "archiveMoveRow") found.push(item)
            for (var i = 0; i < item.children.length; i++) collect(item.children[i])
        }
        collect(findChild(review, "reviewMoveList"))
        return found
    }

    function cell(line, side) { return findChild(line, side === "white" ? "whiteMoveCell" : "blackMoveCell") }
    function sanText(line, side) { return findChild(cell(line, side), "moveSanText").text }
    function clockText(line, side) {
        var text = findChild(cell(line, side), "moveClockText")
        return text.visible ? text.text : ""
    }

    function sameLines(before, after, what) {
        compare(after.length, before.length, what + ": line count")
        for (var i = 0; i < before.length; i++)
            verify(after[i] === before[i], what + ": line " + i + " is the line built on open")
    }

    // Each line shows the moves the replay's own sheet gives it.
    function verifyLinesMatch(review, what) {
        var shown = lines(review)
        var want = review.moveRows()
        compare(shown.length, want.length, what + ": line count")
        for (var i = 0; i < want.length; i++) {
            compare(shown[i].moveNumber, want[i].number, what + ": number of line " + i)
            compare(shown[i].whiteMove, want[i].white, what + ": White's move on line " + i)
            compare(shown[i].blackMove, want[i].black, what + ": Black's move on line " + i)
        }
    }

    function test_openingAReplayKeepsTheLinesItBuilt() {
        var review = openReview({moves: shuffle(40), fens: sameFens(40), clock_ms: clocks(40), analysis: judged(40)})
        var built = lines(review)
        compare(built.length, 20)
        verifyLinesMatch(review, "opened")
        compare(clockText(built[0], "white"), "10:00")
        verify(sanText(built[1], "black").indexOf("?") > 0, "the fourth ply's judgment is marked")
        // What main.qml sets on open, set again as new arrays holding the
        // same values: each leaves the lines standing.
        review.fens = review.fens.slice()
        sameLines(built, lines(review), "positions again")
        review.clockMs = review.clockMs.slice()
        sameLines(built, lines(review), "clocks again")
        review.analysis = review.analysis.slice()
        sameLines(built, lines(review), "analysis again")
        review.moves = review.moves.slice()
        sameLines(built, lines(review), "moves again")
        verifyLinesMatch(review, "after the same values")
    }

    function test_cluesArrivingLaterFillTheSameLines() {
        var review = openReview({moves: shuffle(12), fens: sameFens(12)})
        var built = lines(review)
        compare(built.length, 6)
        verify(!built[0].hasClock)
        compare(clockText(built[0], "white"), "")
        compare(sanText(built[1], "black"), "Ng8")

        review.clockMs = clocks(12)
        sameLines(built, lines(review), "clocks")
        verify(built[0].hasClock)
        compare(clockText(built[0], "white"), "10:00")
        compare(clockText(built[5], "black"), "9:49")

        review.analysis = judged(12)
        sameLines(built, lines(review), "analysis")
        compare(built[1].blackMove.judgment, "Mistake")
        compare(sanText(built[1], "black").indexOf("Ng8"), 0)
        verify(sanText(built[1], "black").indexOf("?") > 0, "the judgment shows on the line built before it")
        compare(built[0].whiteMove.judgment, null)
        verifyLinesMatch(review, "clues filled in")

        // Clocks and judgments leaving clear them from the same lines.
        review.clockMs = []
        review.analysis = []
        sameLines(built, lines(review), "cleared")
        verify(!built[0].hasClock)
        compare(built[1].blackMove.judgment, null)
        compare(sanText(built[1], "black"), "Ng8")
    }

    function test_aNewStartRenumbersOrReshapesTheSheet() {
        var review = openReview({moves: shuffle(6), fens: sameFens(6), clock_ms: clocks(6)})
        var built = lines(review)
        compare(built.map(function(line) { return line.moveNumber }), [1, 2, 3])

        // Same line count from a later move: the lines take the new numbers.
        review.fens = sameFens(6, laterStartFen)
        sameLines(built, lines(review), "later start")
        compare(built.map(function(line) { return line.moveNumber }), [30, 31, 32])
        compare(findChild(built[0], "moveNumberLabel").text, "30.")
        verifyLinesMatch(review, "later start")

        // Black to move first: one more line, opening "12. … Nf3".
        review.fens = sameFens(6, blackStartFen)
        var shown = lines(review)
        compare(shown.length, 4)
        compare(shown.map(function(line) { return line.moveNumber }), [12, 13, 14, 15])
        compare(shown[0].whiteMove, null)
        compare(sanText(shown[0], "white"), "…")
        compare(sanText(shown[0], "black"), "Nf3")
        compare(shown[3].blackMove, null)
        compare(sanText(shown[3], "white"), "Nf6")
        compare(clockText(shown[0], "black"), "10:00")
        verifyLinesMatch(review, "Black first")
    }

    function test_movesChangingKeepTheSheetInStep() {
        var review = openReview({moves: shuffle(8), fens: sameFens(8)})
        var built = lines(review)
        compare(built.length, 4)

        // Other moves of the same length fill the same lines.
        var other = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6"]
        review.moves = other
        sameLines(built, lines(review), "other moves")
        compare(sanText(built[2], "white"), "Bb5")
        compare(sanText(built[3], "black"), "Nf6")

        // Fewer and more moves change the count.
        review.fens = sameFens(3)
        review.moves = ["d4", "d5", "c4"]
        var fewer = lines(review)
        compare(fewer.length, 2)
        compare(fewer[1].blackMove, null)
        compare(sanText(fewer[1], "white"), "c4")
        verifyLinesMatch(review, "fewer")

        review.fens = sameFens(10)
        review.moves = shuffle(10)
        var more = lines(review)
        compare(more.length, 5)
        verifyLinesMatch(review, "more")

        // The current move's outline and a tap still follow each line's own move.
        review.currentIndex = 9
        verify(waitForRendering(review))
        verify(cell(more[4], "white").isCurrent)
        verify(!cell(more[4], "black").isCurrent)
        var target = cell(more[1], "black")
        verify(target.visible)
        mouseClick(target, target.width / 2, target.height / 2)
        compare(review.currentIndex, 4)
        verify(cell(more[1], "black").isCurrent)
    }
}
