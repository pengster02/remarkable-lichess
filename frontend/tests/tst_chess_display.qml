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
        compare(display.terminationLabel("unknownFinish"), "Unknown finish")
        compare(display.terminationLabel("insufficientMaterialClaim"), "Insufficient material")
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
        var shortDate = new Date(date).toLocaleDateString(Qt.locale(), "d MMM yyyy")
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
