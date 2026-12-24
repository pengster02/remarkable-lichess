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

    // Every status in lila's GameStatus, worded as the backend's
    // termination_label (backend/src/game/outcome.rs) words it, for a
    // summary that carries the raw status.
    function test_everyLichessStatusReadsAsTheBackendWordsIt_data() {
        return [
            {tag: "created", status: "created", label: "Game created"},
            {tag: "started", status: "started", label: "In progress"},
            {tag: "aborted", status: "aborted", label: "Aborted"},
            {tag: "mate", status: "mate", label: "Checkmate"},
            {tag: "resign", status: "resign", label: "Resignation"},
            {tag: "stalemate", status: "stalemate", label: "Stalemate"},
            {tag: "timeout", status: "timeout", label: "Disconnection"},
            {tag: "draw", status: "draw", label: "Draw"},
            {tag: "outoftime", status: "outoftime", label: "Time forfeit"},
            {tag: "cheat", status: "cheat", label: "Cheat detected"},
            {tag: "noStart", status: "noStart", label: "First move deadline missed"},
            {tag: "unknownFinish", status: "unknownFinish", label: "Finished"},
            {tag: "insufficientMaterialClaim", status: "insufficientMaterialClaim",
             label: "Draw claimed: insufficient material"},
            {tag: "variantEnd", status: "variantEnd", label: "Variant ending"}
        ]
    }

    function test_everyLichessStatusReadsAsTheBackendWordsIt(data) {
        compare(display.terminationLabel(data.status), data.label)
    }

    // Variants as Lichess names them; standard chess needs no name.
    function test_variantsReadAsLichessNamesThem() {
        compare(display.variantLabel("standard"), "")
        compare(display.variantLabel("chess960"), "Chess960")
        compare(display.variantLabel("kingOfTheHill"), "King of the Hill")
        compare(display.variantLabel("racingKings"), "Racing Kings")
        compare(display.variantLabel("threeCheck"), "Three-check")
        compare(display.variantLabel("fromPosition"), "From Position")
        compare(display.variantLabel("antichess"), "Antichess")
        compare(display.variantLabel("crazyhouse"), "Crazyhouse")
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
        // Nor does a later move that would fit alone take the first one's place.
        compare(display.judgmentText(blunder, 35, start, within("Blunder. Best: hxg6".length)),
                "Blunder. Best: 18. Nxg6 …")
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

    function test_aSummaryWithOnlyCountsStillNamesItsAccuracy() {
        // One count without an accuracy still leads with the accuracy it lacks.
        compare(display.playerAnalysisLabel({blunders: 1}, false), "Accuracy n/a \u00b7 1 blunder")
        compare(display.playerAnalysisLabel({mistakes: 2, blunders: 0}, true),
                "Your accuracy: n/a \u00b7 2 mistakes, 0 blunders")
        // Nothing usable reads as nothing at all.
        compare(display.playerAnalysisLabel({accuracy: 101, blunders: -1, acpl: 1.5}, true), "")
        compare(display.playerAnalysisLabel({}, false), "")
        compare(display.playerAnalysisLabel(null, true), "")
        // Accuracy alone, and the short form leaves out inaccuracies and the loss.
        compare(display.playerAnalysisLabel({accuracy: 0}, false), "Accuracy 0%")
        compare(display.playerAnalysisLabel({accuracy: 90, inaccuracies: 3, acpl: 12}, false), "Accuracy 90%")
    }

    // Accuracy is a percentage; counts and the loss fit the backend's
    // unsigned 32-bit fields, and nothing past either edge is shown.
    function test_analysisValuesStopAtTheirEdges() {
        compare(display.playerAnalysisValue({accuracy: 100}, "accuracy"), 100)
        compare(display.playerAnalysisValue({accuracy: 101}, "accuracy"), null)
        compare(display.playerAnalysisValue({blunders: 4294967295}, "blunders"), 4294967295)
        compare(display.playerAnalysisValue({blunders: 4294967296}, "blunders"), null)
        compare(display.playerAnalysisValue({acpl: 0}, "acpl"), 0)
        compare(display.playerAnalysisValue({acpl: -1}, "acpl"), null)
        compare(display.playerAnalysisValue({acpl: "12"}, "acpl"), null)
        compare(display.playerAnalysisValue(null, "acpl"), null)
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
            {tag: "a rook along the back rank", before: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1", after: "4k3/8/8/8/8/8/8/3RK3 b - - 1 1", chess960: false, squares: ["a1", "d1"]},
            // Several plies at once (a board that reconnects) mark nothing
            // unless they read as one move.
            {tag: "plies at once, the moved piece since taken", before: "k7/8/8/8/8/8/8/R3K3 w - - 0 1", after: "8/k7/8/8/8/8/8/4K3 w - - 0 2", chess960: false, squares: []},
            {tag: "plies at once, the king off its rank", before: "4k3/8/8/8/8/8/8/4K2R w - - 0 1", after: "4k3/8/8/8/8/7R/5K2/8 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, a rook moved and a knight taken", before: "4k3/8/8/8/8/8/8/1N2K2R w - - 0 1", after: "4k3/8/8/8/8/8/8/4KR2 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, the rook taken and its square refilled", before: "4k3/8/8/8/8/8/8/4K2R w - - 0 1", after: "4k3/8/8/8/8/8/8/3K3N w - - 0 3", chess960: false, squares: []},
            // A castle leaves the king on g and the h-side rook on f, or on c
            // and d: plies that leave them elsewhere are no castle.
            {tag: "plies at once, a knight and a rook moved beside a king that stayed", before: "rnbqkbnr/pppppppp/8/8/7P/8/PPPPPPP1/RNBQKBNR b KQkq - 0 1", after: "1rbqkbnr/pppppppp/2n5/8/7P/5N2/PPPPPPP1/RNBQKB1R w KQk - 3 3", chess960: false, squares: []},
            {tag: "plies at once, the king and the a-rook past each other off the castle squares", before: "4k3/8/8/8/8/8/8/R2K4 w - - 0 1", after: "4k3/8/8/8/8/8/8/3RK3 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, the king toward a rook but not onto c", before: "4k3/8/8/8/8/8/8/3R3K w - - 0 1", after: "4k3/8/8/8/8/8/8/3RK3 w - - 0 4", chess960: false, squares: ["h1", "e1"]},
            {tag: "plies at once, the king on g and its rook not on f", before: "4k3/8/8/8/8/8/8/4K2R w - - 0 1", after: "4k3/8/8/8/8/8/8/4R1K1 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, the rook from off the back rank", before: "4k3/8/8/8/8/7R/8/4K3 w - - 0 1", after: "4k3/8/8/8/8/8/8/5RK1 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, the rook from the king's other side", before: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1", after: "4k3/8/8/8/8/8/8/5RK1 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, a knight moved and a rook round a king that stayed", before: "4k3/8/8/8/8/8/8/1N4KR w - - 0 1", after: "4k3/8/8/8/8/2N5/8/5RK1 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, a rook round its king past f", before: "4k3/8/8/8/8/8/8/6KR w - - 0 1", after: "4k3/8/8/8/8/8/8/4R1K1 w - - 0 3", chess960: true, squares: ["h1", "e1"]},
            {tag: "plies at once, the rook onto f and the king off its rank on g", before: "4k3/8/8/8/8/8/8/4K2R w - - 0 1", after: "4k3/8/8/8/8/8/6K1/5R2 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, the king onto g past its rook and the other rook taken", before: "4k3/8/8/8/8/8/8/4KR1R w - - 0 1", after: "4k3/8/8/8/8/8/8/5RK1 w - - 0 3", chess960: false, squares: []},
            {tag: "plies at once, castled and a knight taken", before: "4k3/8/8/8/8/8/8/1N2K2R w - - 0 1", after: "4k3/8/8/8/8/8/8/5RK1 w - - 0 3", chess960: false, squares: []}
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

    // A real-time clock reads minutes and seconds, with hours ahead of them
    // from an hour on; time run out reads 0:00, never a negative.
    function test_clocksReadMinutesAndSecondsAndHoursFromAnHour() {
        compare(display.formatClock(0), "0:00")
        compare(display.formatClock(999), "0:00")
        compare(display.formatClock(-5000), "0:00")
        compare(display.formatClock(9999), "0:09")
        compare(display.formatClock(10000), "0:10")
        compare(display.formatClock(60000), "1:00")
        compare(display.formatClock(600000), "10:00")
        compare(display.formatClock(3599999), "59:59")
        compare(display.formatClock(3600000), "1:00:00")
        compare(display.formatClock(3609000), "1:00:09")
        compare(display.formatClock(3610000), "1:00:10")
        compare(display.formatClock(3660000), "1:01:00")
        compare(display.formatClock(4200000), "1:10:00")
    }

    // A correspondence clock reads its two largest units, rounded down:
    // days and hours from a day, hours and minutes from an hour, minutes
    // under an hour, and under a minute "<1m".
    function test_correspondenceClocksReadTheirTwoLargestUnits() {
        compare(display.formatCorrespondenceClock(0), "0m")
        compare(display.formatCorrespondenceClock(1), "<1m")
        compare(display.formatCorrespondenceClock(59999), "<1m")
        compare(display.formatCorrespondenceClock(60000), "1m")
        compare(display.formatCorrespondenceClock(3599999), "59m")
        compare(display.formatCorrespondenceClock(3600000), "1h 0m")
        compare(display.formatCorrespondenceClock(3660000), "1h 1m")
        compare(display.formatCorrespondenceClock(86399999), "23h 59m")
        compare(display.formatCorrespondenceClock(86400000), "1d 0h")
        compare(display.formatCorrespondenceClock(90000000), "1d 1h")
        compare(display.formatCorrespondenceClock(172800000), "2d 0h")
        compare(display.formatCorrespondenceClock(279000000), "3d 5h")
    }

    // The next wake of a correspondence clock is when its label next
    // changes: each second under a minute, at the next minute under a day
    // and at the next hour from one, counted in whole seconds.
    function test_correspondenceClocksWakeWhenTheirLabelNextChanges() {
        compare(display.nextCorrespondenceTickMs(1), 1000)
        compare(display.nextCorrespondenceTickMs(59000), 59000)
        compare(display.nextCorrespondenceTickMs(59001), 60000)
        compare(display.nextCorrespondenceTickMs(60000), 1000)
        compare(display.nextCorrespondenceTickMs(61000), 2000)
        compare(display.nextCorrespondenceTickMs(119999), 60000)
        compare(display.nextCorrespondenceTickMs(86399999), 60000)
        compare(display.nextCorrespondenceTickMs(86400000), 1000)
        compare(display.nextCorrespondenceTickMs(86400000 + 1800500), 1801000)
    }

    function test_ratingChangesUseATrueMinusSign() {
        compare(display.ratingChangeLabel(7), "+7")
        compare(display.ratingChangeLabel(-12), "\u221212")
        compare(display.ratingChangeLabel(0), "\u00b10")
        compare(display.ratingChangeLabel(null), "")
        compare(display.ratingChangeLabel(undefined), "")
        compare(display.ratingChangeLabel(1), "+1")
        compare(display.ratingChangeLabel(NaN), "")
        compare(display.ratingChangeLabel(Infinity), "")
        compare(display.ratingChangeLabel("7"), "")
    }

    // A move with no analysis or clock beside it reads plainly; a ply past
    // the moves has no entry.
    function test_moveEntriesWithoutAnalysisOrClocks() {
        var entry = display.moveEntry(["e4", "e5"], null, null, 1)
        compare(entry.san, "e5")
        compare(entry.glyph, "")
        compare(entry.clockLabel, "")
        compare(entry.judgment, null)
        compare(entry.fenIndex, 2)
        compare(display.moveEntry(["e4"], [600000], [], 0).clockLabel, "10:00")
        compare(display.moveEntry(["e4"], [], [], 1), null)
        compare(display.moveEntry(null, [], [], 0), null)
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
        compare(display.terminationLabel(null), "Unknown")
        compare(display.terminationLabel(undefined), "Unknown")
        compare(display.terminationLabel(""), "Unknown")
        compare(display.terminationLabel("x"), "X")
        compare(display.terminationLabel("round2Draw"), "Round2 Draw")
        compare(display.terminationLabel("some_new-reason"), "Some new reason")
        compare(display.terminationLabel("Already worded"), "Already worded")
    }

    // A game's result as the player's own: a win or a loss for a side the
    // player had, the result as given otherwise.
    function test_resultsReadForTheSidePlayed() {
        compare(display.resultForSide("white", "white"), "win")
        compare(display.resultForSide("white", "black"), "loss")
        compare(display.resultForSide("black", "black"), "win")
        compare(display.resultForSide("black", "white"), "loss")
        compare(display.resultForSide("draw", "white"), "draw")
        compare(display.resultForSide("white", null), "white")
        compare(display.resultForSide("white", "spectator"), "white")
        verify(display.resultForSide(null, "white") === "")
        verify(display.resultForSide(undefined, "black") === "")
    }

    // An archive's details keep only text that says something and a date a
    // clock can show.
    function test_archiveDetailsKeepOnlyUsableFields() {
        var date = 1795500619000
        compare(display.archiveDetailsFields(null), null)
        compare(display.archiveDetailsFields({}), null)
        compare(display.archiveDetailsFields({variant: "chess960", speed: " ", opening_name: 5, created_at_ms: date}),
                {variant: "chess960", created_at_ms: date})
        compare(display.archiveDetailsFields({speed: "blitz", created_at_ms: 1.5}), {speed: "blitz"})
        compare(display.archiveDetailsFields({created_at_ms: 1e20}), null)
    }

    function test_archiveDetailsNameModeSpeedVariantFinishOpeningAndDate() {
        var date = 1795500619000
        var longDate = Qt.formatDate(new Date(date), "dddd, d MMMM yyyy")
        compare(display.archiveDetailsLabel({rated: true, speed: "blitz", variant: "chess960", result: "white",
                                             termination: "mate", opening_name: "Ruy Lopez: Closed",
                                             created_at_ms: date}),
                "Rated · Blitz · Chess960 · Checkmate · Ruy Lopez: Closed · " + longDate)
        compare(display.archiveDetailsLabel({rated: false}), "Casual")
        compare(display.archiveDetailsLabel({rated: true}), "Rated")
        compare(display.archiveDetailsLabel({}), "")
        compare(display.archiveDetailsLabel(null), "")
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

    // The board's history from BoardState: a full history, or one move
    // appended to the history already held, as the backend sends them.
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterD5: "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterExd5: "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"

    function fullHistory(changes) {
        return Object.assign({type: "BoardState", game_id: "g1", position_id: 4, fen: afterD5,
                              position_history: [startFen, afterE4, afterD5], move_history: ["e4", "d5"],
                              capture_history: [], in_check: false}, changes || {})
    }

    function appendedMove(changes) {
        return Object.assign({type: "BoardState", game_id: "g1", position_id: 5, previous_position_id: 4,
                              fen: afterExd5, appended_move: "exd5", appended_capture: "bP"}, changes || {})
    }

    function test_aBoardsStartIsItsFirstPositionOrTheOmittedStart() {
        compare(display.boardInitialFen(fullHistory()), startFen)
        compare(display.boardInitialFen(fullHistory({position_history: [startFen]})), startFen)
        compare(display.boardInitialFen(fullHistory({position_history: []})), null)
        compare(display.boardInitialFen(fullHistory({position_history: ["", afterE4]})), null)
        compare(display.boardInitialFen(fullHistory({position_history: [5, afterE4]})), null)
        compare(display.boardInitialFen(fullHistory({type: "GameState"})), null)
        // A history left out names its start apart, and only as text.
        compare(display.boardInitialFen({type: "BoardState", omitted_history_initial_fen: startFen}), startFen)
        compare(display.boardInitialFen({type: "BoardState", omitted_history_initial_fen: 7}), null)
        compare(display.boardInitialFen({type: "BoardState", omitted_history_initial_fen: ""}), null)
        compare(display.boardInitialFen({type: "BoardState"}), null)
        compare(display.omittedBoardHistoryStart({omitted_history_initial_fen: startFen}), startFen)
        compare(display.omittedBoardHistoryStart({omitted_history_initial_fen: 7}), null)
    }

    function test_onlyAFinishedBoardStateCarriesItsLinesHash() {
        var outcome = {result: "white", reason: "Resignation"}
        compare(display.terminalBoardLineHash({type: "BoardState", outcome: outcome, terminal_line_hash: "line"}), "line")
        compare(display.terminalBoardLineHash({type: "BoardState", terminal_line_hash: "line"}), null)
        compare(display.terminalBoardLineHash({type: "BoardState", outcome: null, terminal_line_hash: "line"}), null)
        compare(display.terminalBoardLineHash({type: "BoardState", outcome: outcome, terminal_line_hash: 5}), null)
        compare(display.terminalBoardLineHash({type: "BoardState", outcome: outcome}), null)
        compare(display.terminalBoardLineHash({type: "GameState", outcome: outcome, terminal_line_hash: "line"}), null)
    }

    function test_aFullHistoryRunsFromItsStartToTheShownPosition() {
        verify(display.hasFullBoardHistory(fullHistory()))
        verify(display.hasFullBoardHistory(fullHistory({position_history: [startFen], move_history: [], fen: startFen})))
        verify(!display.hasFullBoardHistory(fullHistory({move_history: undefined})))
        verify(!display.hasFullBoardHistory(fullHistory({position_history: undefined})))
        // The last position must be the one shown, and one more than the moves.
        verify(!display.hasFullBoardHistory(fullHistory({fen: afterE4})))
        verify(!display.hasFullBoardHistory(fullHistory({move_history: ["e4"]})))
        verify(!display.hasFullBoardHistory(fullHistory({move_history: ["e4", "d5", "exd5"]})))
        // Nor is a history whose start cannot be read full.
        verify(!display.hasFullBoardHistory(fullHistory({position_history: ["", afterE4, afterD5]})))
    }

    function test_aMoveExtendsOnlyTheHistoryItFollows() {
        verify(display.extendsBoardHistory(4, afterD5, appendedMove()))
        // Without the previous id, the next id must follow on.
        verify(display.extendsBoardHistory(4, afterD5, appendedMove({previous_position_id: undefined})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({previous_position_id: undefined, position_id: 6})))
        // With it, the ids may skip, but must name this position.
        verify(display.extendsBoardHistory(4, afterD5, appendedMove({position_id: 7})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({previous_position_id: 3})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({position_id: 4})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({position_id: 3})))
        // A move needs its own text and a new position.
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({appended_move: ""})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({appended_move: 7})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({fen: afterD5})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({fen: ""})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({fen: 5})))
        // A message carrying any history of its own replaces, never extends.
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({position_history: [startFen]})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({move_history: ["e4"]})))
        // Both ids must be whole numbers.
        verify(!display.extendsBoardHistory(4.5, afterD5, appendedMove({previous_position_id: 4.5})))
        verify(!display.extendsBoardHistory(null, afterD5, appendedMove({previous_position_id: null, position_id: 1})))
        verify(!display.extendsBoardHistory(4, afterD5, appendedMove({position_id: 5.5})))
        // The same position sent again, with no move, still follows.
        var again = {type: "BoardState", game_id: "g1", position_id: 4, fen: afterD5}
        verify(display.extendsBoardHistory(4, afterD5, again))
        verify(!display.extendsBoardHistory(4, afterD5, Object.assign({}, again, {fen: afterE4})))
        verify(!display.extendsBoardHistory(4, afterD5, Object.assign({}, again, {position_id: 5})))
    }

    function test_theHeldHistoryTakesAFullOneOrOneMoreMove() {
        var held = display.boardHistoryAfter(null, fullHistory())
        compare(held, {game_id: "g1", position_id: 4, fen: afterD5,
                       position_history: [startFen, afterE4, afterD5], move_history: ["e4", "d5"],
                       capture_history: [], initial_in_check: false})
        compare(display.boardHistoryAfter(null, fullHistory({capture_history: undefined})).capture_history, null)

        var next = display.boardHistoryAfter(held, appendedMove())
        compare(next, {game_id: "g1", position_id: 5, fen: afterExd5,
                       position_history: [startFen, afterE4, afterD5, afterExd5],
                       move_history: ["e4", "d5", "exd5"],
                       capture_history: [{ply: 3, piece: "bP"}], initial_in_check: false})
        compare(held.move_history.length, 2, "the held history is left as it was")
        compare(display.boardHistoryAfter(held, appendedMove({appended_capture: null})).capture_history, [])
        // A history that never had captures gains none.
        var uncounted = display.boardHistoryAfter(null, fullHistory({capture_history: null}))
        compare(display.boardHistoryAfter(uncounted, appendedMove()).capture_history, null)
        // The same position again keeps the history held.
        compare(display.boardHistoryAfter(held, {type: "BoardState", game_id: "g1", position_id: 4, fen: afterD5}), held)
        // Nothing to extend, another game, or a move that does not follow.
        compare(display.boardHistoryAfter(null, appendedMove()), null)
        compare(display.boardHistoryAfter(held, appendedMove({game_id: "g2"})), null)
        compare(display.boardHistoryAfter(held, appendedMove({previous_position_id: 3})), null)
    }

    function test_aStartInCheckIsSentOrReadFromAnEmptyHistory() {
        var inCheck = "4k3/8/8/8/8/8/8/4K2r w - - 0 1"
        var empty = {position_history: [inCheck], move_history: [], fen: inCheck, in_check: true}
        compare(display.boardHistoryAfter(null, fullHistory(empty)).initial_in_check, true)
        compare(display.boardHistoryAfter(null, fullHistory(Object.assign({}, empty, {in_check: false}))).initial_in_check, false)
        compare(display.boardHistoryAfter(null, fullHistory({in_check: true})).initial_in_check, false,
                "a check now is not the start's once a move is made")
        // What the backend sends wins over what the shown position says.
        compare(display.boardHistoryAfter(null, fullHistory({initial_in_check: true})).initial_in_check, true)
        compare(display.boardHistoryAfter(null, fullHistory(Object.assign({}, empty, {initial_in_check: false}))).initial_in_check, false)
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

    // Widths that make word wrap break only between " • " parts. With one
    // unit a character, each width falls between the line and the line plus
    // the next part's first word; a part wider than the line ends the list,
    // so word wrap takes it from there.
    function test_partLineWidthsBreakOnlyBetweenParts() {
        var text = "Rated Classical • From Position • 180 min + 180 sec/move"
        var count = function(candidate) { return candidate.length }
        compare(display.partLineWidths(text, " • ", 100, count), [])
        compare(display.partLineWidths("Blitz", " • ", 3, count), [])
        // "Rated Classical • From Position •" (33) / "180 min + 180 sec/move".
        compare(display.partLineWidths(text, " • ", 40, count), [(33 + 37) / 2])
        // "Rated Classical •" (17) / "From Position •" (15), then the clock,
        // wider than 20, wraps between its own words.
        compare(display.partLineWidths(text, " • ", 20, count), [(17 + 22) / 2, (15 + 19) / 2])
        compare(display.partLineWidths("", " • ", 20, count), [])
    }

    // Word wrap also breaks after a hyphen, so "Three-check" offers
    // "Three-" as the next word; and a line fits only `slack` short of the
    // width, as Text can lay one out a pixel wider than its advance. Without
    // either, "Casual Unlimited • Three-" / "check" (round 230).
    function test_partLineWidthsBreakAfterAHyphenAndKeepSlack() {
        var count = function(candidate) { return candidate.length }
        // "Rated Rapid •" (13) / "Three-check • 10 min": the width falls
        // short of "Rated Rapid • Three-" (20), not "… Three-check" (25).
        compare(display.partLineWidths("Rated Rapid • Three-check • 10 min", " • ", 20, count), [(13 + 20) / 2])
        // 30 characters in 30: whole without slack, at the mark with it.
        compare(display.partLineWidths("Casual Unlimited • Three-check", " • ", 30, count), [])
        compare(display.partLineWidths("Casual Unlimited • Three-check", " • ", 30, count, 2), [(18 + 25) / 2])
        // No width is wider than the text's own.
        compare(display.partLineWidths("Ab • Cdefghijklmnopqrst", " • ", 20, function(candidate) {
            return candidate.length === 4 ? 4 : 50
        }), [20])
    }

    // A part wider than the line ends the list even where parts follow it:
    // word wrap breaks inside that part, so later widths would fall on the
    // wrong lines. A part exactly as wide as the line fits it, and the list
    // goes on (round 261).
    function test_partLineWidthsEndAtAPartWiderThanTheLine() {
        var count = function(candidate) { return candidate.length }
        var text = "Rated Classical • From Position • 180 min + 180 sec/move • Casual"
        compare(display.partLineWidths(text, " • ", 20, count), [(17 + 22) / 2, (15 + 19) / 2])
        compare(display.partLineWidths("Blitz • Casual • Rated", " • ", 3, count), [])
        // "Blitz •" (7) / "Casual •" (8 of 8) / "Rated".
        compare(display.partLineWidths("Blitz • Casual • Rated", " • ", 8, count), [8, 8])
    }
}
