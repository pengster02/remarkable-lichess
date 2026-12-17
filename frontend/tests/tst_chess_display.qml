import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "ChessDisplay"
    when: windowShown
    width: 600
    height: 600

    ChessDisplay { id: display }

    function test_officialStatusesAreReadable() {
        compare(display.terminationLabel("outoftime"), "Time forfeit")
        compare(display.terminationLabel("noStart"), "First move deadline missed")
        compare(display.terminationLabel("timeout"), "Disconnection")
        compare(display.terminationLabel("unknownFinish"), "Finished")
        compare(display.terminationLabel("insufficientMaterialClaim"), "Draw claimed: insufficient material")
    }

    function test_mateJudgmentCommentsAreShortenedAndOthersKept() {
        compare(display.judgmentComment("Checkmate is now unavoidable. Nf6 was best."), "Allows mate. Nf6 was best.")
        compare(display.judgmentComment("Lost forced checkmate sequence. Qxf7+ was best."), "Misses mate. Qxf7+ was best.")
        compare(display.judgmentComment("Not the best checkmate sequence. Qh8# was best."), "Slower mate. Qh8# was best.")
        compare(display.judgmentComment("Checkmate is now unavoidable."), "Allows mate.")
        compare(display.judgmentComment("Blunder. Nxg6 was best."), "Blunder. Nxg6 was best.")
        compare(display.judgmentComment("Développer le cavalier."), "Développer le cavalier.")
        compare(display.judgmentComment("The checkmate is now unavoidable."), "The checkmate is now unavoidable.")
        compare(display.judgmentComment(null), "")
        compare(display.judgmentComment(undefined), "")
    }

    // Lichess's suggested line takes the place of the comment's "… was
    // best.", numbered as the score sheet numbers it.
    function test_aJudgedMoveNamesLichessSuggestedLine() {
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        var blunder = {judgment: "Blunder", judgment_comment: "Blunder. Nxg6 was best.", best_line: ["Nxg6", "hxg6", "Qf3"]}
        // Black's 17th move: ply 34, position 34.
        compare(display.judgmentText(blunder, 34, start), "Blunder. Best: 17\u2026 Nxg6 18. hxg6 Qf3")
        // White's 18th move.
        compare(display.judgmentText(blunder, 35, start), "Blunder. Best: 18. Nxg6 hxg6 19. Qf3")
        // A set position keeps its own numbers: Black to move at move 30.
        var later = "4k3/8/8/8/8/8/8/4K3 b - - 0 30"
        compare(display.judgmentText(blunder, 1, later), "Blunder. Best: 30\u2026 Nxg6 31. hxg6 Qf3")
        // A mate comment is shortened first.
        var mate = {judgment: "Blunder", judgment_comment: "Checkmate is now unavoidable. g6 was best.", best_line: ["g6"]}
        compare(display.judgmentText(mate, 6, start), "Allows mate. Best: 3\u2026 g6")
        // Without a line, or a comment, as before.
        compare(display.judgmentText({judgment: "Mistake", judgment_comment: "Mistake. d4 was best."}, 17, start),
                "Mistake. d4 was best.")
        compare(display.judgmentText({judgment: "Mistake", best_line: ["d4", "exd4"]}, 17, start),
                "Mistake. Best: 9. d4 exd4")
        compare(display.judgmentText({judgment: "Mistake"}, 17, start), "Mistake")
        compare(display.judgmentText({judgment: "Mistake", best_line: []}, 17, start), "Mistake")
        compare(display.judgmentText(null, 17, start), "")
    }

    // A line too wide for its row loses whole moves from its tail, marked,
    // rather than eliding through a move.
    function test_aLongSuggestedLineDropsWholeMovesToFit() {
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        var blunder = {judgment: "Blunder", judgment_comment: "Blunder. Nxg6 was best.", best_line: ["Nxg6", "hxg6", "Qf3", "Kg7"]}
        function within(limit) { return function(candidate) { return candidate.length <= limit } }
        var full = "Blunder. Best: 18. Nxg6 hxg6 19. Qf3 Kg7"
        compare(display.judgmentText(blunder, 35, start, within(full.length)), full)
        compare(display.judgmentText(blunder, 35, start, within(full.length - 1)), "Blunder. Best: 18. Nxg6 hxg6 19. Qf3 …")
        compare(display.judgmentText(blunder, 35, start, within(34)), "Blunder. Best: 18. Nxg6 hxg6 …")
        // Where only the mark is too wide, the first move alone, unmarked.
        compare(display.judgmentText(blunder, 35, start, within("Blunder. Best: 18. Nxg6".length)),
                "Blunder. Best: 18. Nxg6")
        compare(display.judgmentText(blunder, 35, start, within("Blunder. Best: 18. Nxg6 …".length - 1)),
                "Blunder. Best: 18. Nxg6")
        compare(display.judgmentText(blunder, 35, start, within("Blunder. Best: 18. Nxg6 …".length)),
                "Blunder. Best: 18. Nxg6 …")
        // The first move stays, even when nothing fits; the row's own elide
        // is left to cut it.
        compare(display.judgmentText(blunder, 35, start, within(0)), "Blunder. Best: 18. Nxg6 …")
        // A one-move line has no tail to drop.
        var single = {judgment: "Mistake", best_line: ["d4"]}
        compare(display.judgmentText(single, 17, start, within(0)), "Mistake. Best: 9. d4")
        // Without a measure, the whole line, as before.
        compare(display.judgmentText(blunder, 35, start), full)
    }

    function test_theOpponentsSummaryNamesItsOwner() {
        var summary = {accuracy: 72, inaccuracies: 1, mistakes: 0, blunders: 2, acpl: 63}
        compare(display.playerAnalysisLabel(summary, true, false, "Opponent's"),
                "Opponent's accuracy: 72% \u00b7 1 inaccuracy, 0 mistakes, 2 blunders \u00b7 Average centipawn loss 63")
        compare(display.playerAnalysisLabel(summary, true, true),
                "Your accuracy: 72% \u00b7 Average centipawn loss 63")
    }

    function pieceMap(fen) {
        var map = {}
        fen.split(" ")[0].split("/").forEach(function(row, rankIndex) {
            var file = 0
            for (var i = 0; i < row.length; i++) {
                var c = row.charAt(i)
                if (/[1-8]/.test(c)) { file += Number(c); continue }
                map[String.fromCharCode(97 + file) + (8 - rankIndex)] = c
                file += 1
            }
        })
        return map
    }

    // The squares a move is marked by are the ones its UCI names on Lichess,
    // as the live board's last move from the backend: a castle off e1/e8
    // with the a/h rook outside Chess960 is the king's two squares, any other
    // castle the king's and its rook's, whichever of the two stays put.
    // Positions and UCI are python-chess's (chess960=True for Chess960).
    function test_moveEndpointsMarkACastleAsItsUci_data() {
        return [
            {tag: "standard O-O, standard squares", before: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", after: "r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1", chess960: false, squares: ["e1", "g1"]},
            {tag: "Chess960 O-O from the standard squares", before: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", after: "r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1", chess960: true, squares: ["e1", "h1"]},
            {tag: "standard O-O-O, Black", before: "r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", after: "2kr3r/8/8/8/8/8/8/R3K2R w KQ - 1 2", chess960: false, squares: ["e8", "c8"]},
            {tag: "Chess960 king onto the next square's rook", before: "nrbbqkrn/pppppppp/8/8/8/8/PPPPPPPP/NRBBQKRN w KQkq - 0 1", after: "nrbbqkrn/pppppppp/8/8/8/8/PPPPPPPP/NRBBQRKN b kq - 1 1", chess960: true, squares: ["f1", "g1"]},
            {tag: "Chess960 king stays, rook crosses it", before: "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBB1KR w KQkq - 2 2", after: "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBBRK1 b kq - 3 2", chess960: true, squares: ["g1", "h1"]},
            {tag: "Chess960 king stays, Black", before: "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBB1KR b KQkq - 2 2", after: "qnrbbrk1/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBB1KR w KQ - 3 3", chess960: true, squares: ["g8", "h8"]},
            {tag: "Chess960 rook stays, king goes two files", before: "4k3/8/8/8/8/8/8/R3KR2 w FA - 0 1", after: "4k3/8/8/8/8/8/8/R4RK1 b - - 1 1", chess960: true, squares: ["e1", "f1"]},
            {tag: "Chess960 O-O-O both moving", before: "4k3/8/8/8/8/8/8/RK5R w HA - 0 1", after: "4k3/8/8/8/8/8/8/2KR3R b - - 1 1", chess960: true, squares: ["b1", "a1"]},
            {tag: "Chess960 O-O-O king stays on c1", before: "4k3/8/8/8/8/8/8/R1K4R w HA - 0 1", after: "4k3/8/8/8/8/8/8/2KR3R b - - 1 1", chess960: true, squares: ["c1", "a1"]},
            {tag: "a king step beside its rook", before: "4k3/8/8/8/8/8/8/5R1K w - - 0 1", after: "4k3/8/8/8/8/8/8/5RK1 b - - 1 1", chess960: true, squares: ["h1", "g1"]},
            {tag: "a rook along the back rank", before: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1", after: "4k3/8/8/8/8/8/8/3RK3 b - - 1 1", chess960: false, squares: ["a1", "d1"]}
        ]
    }

    function test_moveEndpointsMarkACastleAsItsUci(data) {
        compare(display.moveEndpoints(data.before, pieceMap(data.before), pieceMap(data.after), data.chess960),
                data.squares)
    }

    function test_speedAndVariantIdentifiersAreReadable() {
        compare(display.speedLabel("ultraBullet"), "UltraBullet")
        compare(display.speedLabel("kingOfTheHill"), "King of the Hill")
        compare(display.speedLabel("threeCheck"), "Three-check")
        compare(display.speedLabel("futureSpeedMode"), "Future Speed Mode")
    }

    function test_moveRowsPairWhiteAndBlackPlies() {
        var rows = display.moveRows(
            ["e4", "e5", "Nf3"],
            [599000, 598000, 3900000],
            [{judgment: null}, {judgment: "Mistake"}, {judgment: "Blunder"}]
        )
        compare(rows.length, 2)
        compare(rows[0].number, 1)
        compare(rows[0].white.san, "e4")
        compare(rows[0].black.san, "e5?")
        compare(rows[0].black.clockLabel, "9:58")
        compare(rows[1].white.san, "Nf3??")
        compare(rows[1].white.clockLabel, "1:05:00")
        compare(rows[1].black, null)
    }

    function test_moveRowsKeepBlackFirstCustomNumberingAndSelection() {
        var initialFen = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
        var rows = display.moveRows(["e5", "a4"], [599000, 598000], [], initialFen)
        compare(rows.length, 2)
        compare(rows[0].number, 17)
        compare(rows[0].white, null)
        compare(rows[0].black.san, "e5")
        compare(rows[0].black.clockLabel, "9:59")
        compare(rows[0].black.fenIndex, 1)
        compare(rows[1].number, 18)
        compare(rows[1].white.san, "a4")
        compare(rows[1].white.fenIndex, 2)
        compare(display.moveRowIndex(1, initialFen), 0)
        compare(display.moveRowIndex(2, initialFen), 1)
        compare(display.moveRows([], [], [], initialFen).length, 0)
    }

    function test_ratingChangesUseATrueMinusSign() {
        compare(display.ratingChangeLabel(7), "+7")
        compare(display.ratingChangeLabel(-12), "\u221212")
        compare(display.ratingChangeLabel(0), "\u00b10")
        compare(display.ratingChangeLabel(null), "")
        compare(display.ratingChangeLabel(undefined), "")
    }

    function test_moveEntriesSplitTheJudgmentGlyph() {
        var rows = display.moveRows(["e4", "e5"], [], [{judgment: "Inaccuracy"}, {judgment: null}])
        compare(rows[0].white.san, "e4?!")
        compare(rows[0].white.baseSan, "e4")
        compare(rows[0].white.glyph, "?!")
        compare(rows[0].black.baseSan, "e5")
        compare(rows[0].black.glyph, "")
    }

    function test_moveLabelsNumberFromTheStartingPosition() {
        var moves = ["e4", "e5", "Nf3"]
        compare(display.moveLabel(moves, 1), "1. e4")
        compare(display.moveLabel(moves, 2), "1… e5")
        compare(display.moveLabel(moves, 3, "", [{}, {}, {judgment: "Blunder"}]), "2. Nf3??")
        compare(display.moveLabel(moves, 0), "")
        compare(display.moveLabel(moves, 4), "")
        var custom = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
        compare(display.moveLabel(["e5", "a4"], 1, custom), "17… e5")
        compare(display.moveLabel(["e5", "a4"], 2, custom), "18. a4")
    }

    function test_archiveSummaryKeepsTheHeaderToOneLine() {
        var date = 1795500619000
        var shortDate = Qt.formatDate(new Date(date), "d MMM yyyy")
        // English like the app's words, whatever the tablet's language.
        verify(/^\d{1,2} (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) 2026$/.test(shortDate), shortDate)
        compare(display.archiveSummaryLabel({rated: true, speed: "blitz", result: "win", termination: "Checkmate",
                                             opening_name: "Ruy Lopez: Closed", created_at_ms: date}),
                "Rated Blitz · Checkmate · " + shortDate)
        compare(display.archiveSummaryLabel({rated: false, variant: "chess960", result: "draw", termination: "draw"}),
                "Casual · Chess960")
        compare(display.archiveSummaryLabel({speed: "rapid"}), "Rapid")
        compare(display.archiveSummaryLabel(null), "")
    }

    function test_plyLabelMatchesTheScoreSheet() {
        var custom = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
        compare(display.plyLabel(1, custom, "e5"), "17… e5")
        compare(display.plyLabel(2, custom, "a4"), "18. a4")
        compare(display.plyLabel(3, custom, "Kd7"), "18… Kd7")
        var standard = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        compare(display.plyLabel(1, standard, "e4"), "1. e4")
        compare(display.plyLabel(3, standard, "Nf3"), "2. Nf3")
        compare(display.plyLabel(4, standard, "Nc6"), "2… Nc6")
        compare(display.plyLabel(2, "", "e5"), "1… e5")
    }

    function test_resultFallbackNeverLeaksCamelCase() {
        compare(display.resultLabel("win"), "Win")
        compare(display.resultLabel("noStart"), "First move deadline missed")
        compare(display.resultLabel("futureFinishReason"), "Future Finish Reason")
    }

    function test_drawDetailsKeepOnlyDistinctTerminationReasons() {
        compare(display.archiveTerminationLabel("draw", "draw"), "")
        compare(display.archiveTerminationLabel("draw", "Stalemate"), "Stalemate")
        compare(display.archiveTerminationLabel("draw", "Time expired"), "Time expired")
        compare(display.archiveTerminationLabel("draw", "Insufficient material"), "Insufficient material")
        compare(display.archiveTerminationLabel("aborted", "Aborted"), "")
    }

    function test_backendFinalPositionReasonsShowAsSent() {
        compare(display.archiveTerminationLabel("draw", "Threefold repetition"), "Threefold repetition")
        compare(display.archiveTerminationLabel("draw", "Fifty moves without progress"), "Fifty moves without progress")
        compare(display.archiveTerminationLabel("draw", "Draw by agreement"), "Draw by agreement")
        compare(display.archiveTerminationLabel("loss", "White left the game"), "White left the game")
        compare(display.archiveTerminationLabel("win", "Black didn't move"), "Black didn't move")
    }

    function test_opponentLabelRequiresASeatOrLegacyName() {
        compare(display.opponentLabel({your_color: null, opponent_name: "Old name"}), "Side unavailable")
        compare(display.opponentLabel({your_color: ""}), "Side unavailable")
        compare(display.opponentLabel({your_color: "unexpected"}), "Side unavailable")
        compare(display.opponentLabel({}), "Side unavailable")
        compare(display.opponentLabel({opponent_name: " Owl "}), "vs Owl")
        compare(display.opponentLabel({your_color: "black"}), "vs Opponent")
        compare(display.opponentLabel({your_color: "white", opponent_name: "Fox"}), "vs Fox")
    }
}
