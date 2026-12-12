import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "SampleGame.js" as Sample

// Board-rendering captures (run through scripts/ui-screenshots.sh). The "lab"
// shots render standalone BoardSquare grids at a live-board size so every
// state, palette, polarity and piece set can be compared side by side; the
// "live" shots drive the real main.qml for the same states in context.
TestCase {
    id: testCase
    name: "CaptureBoard"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property string outDir: "ui-screenshots"
    property var app
    property var endpoint
    property var screen

    // Position A: the sample game's final position, white to move after
    // ...b5-b4, with the g5 bishop selected (targets include the f6 capture).
    readonly property string fenA: Sample.fens[Sample.fens.length - 1]
    // Position B: 1.e4 e5 2.Nf3 d6 3.Bb5+ -- black is in check and white has
    // queued Nf3xe5 as a premove.
    readonly property var fensB: [
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
        "rnbqkbnr/ppp2ppp/3p4/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 3",
        "rnbqkbnr/ppp2ppp/3p4/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 1 3"
    ]

    function pieceMap(fen) {
        var map = {}
        var rows = fen.split(" ")[0].split("/")
        for (var r = 0; r < 8; r++) {
            var file = 0
            for (var i = 0; i < rows[r].length; i++) {
                var c = rows[r].charAt(i)
                if (c >= "1" && c <= "8") {
                    file += parseInt(c)
                } else {
                    var code = (c === c.toUpperCase() ? "w" : "b") + c.toUpperCase()
                    map["abcdefgh".charAt(file) + (8 - r)] = code
                    file += 1
                }
            }
        }
        return map
    }

    function destinations(from) {
        var result = []
        for (var i = 0; i < Sample.finalLegal.length; i++) {
            if (Sample.finalLegal[i].from === from) result.push(Sample.finalLegal[i].to)
        }
        return result
    }

    Component {
        id: labComponent

        Rectangle {
            id: lab
            property bool darkMode: false
            property string boardTheme: "brown"
            property string pieceSet: "cburnett"
            property string caption: ""
            property int boardSize: 760
            property var boards: []
            width: testCase.width
            height: testCase.height
            color: theme.background

            Theme { id: theme; darkMode: lab.darkMode }
            BoardStyle {
                id: style
                darkMode: lab.darkMode
                boardTheme: lab.boardTheme
                pieceSet: lab.pieceSet
            }

            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                y: theme.spacingSmall
                spacing: theme.spacingXs

                Repeater {
                    model: lab.boards

                    Column {
                        id: boardColumn
                        required property var modelData
                        readonly property var pieces: testCase.pieceMap(modelData.fen)
                        readonly property var files: modelData.flipped ? "hgfedcba" : "abcdefgh"
                        readonly property var ranks: modelData.flipped ? "12345678" : "87654321"
                        spacing: theme.spacingXs

                        Text {
                            width: lab.boardSize
                            elide: Text.ElideRight
                            text: boardColumn.modelData.caption
                            color: theme.text
                            font.pixelSize: theme.fontSmall
                            font.bold: true
                        }

                        Grid {
                            columns: 8
                            Repeater {
                                model: 64
                                BoardSquare {
                                    required property int index
                                    readonly property int fileIdx: index % 8
                                    readonly property int rankIdx: Math.floor(index / 8)
                                    readonly property bool isDestination:
                                        (boardColumn.modelData.dests || []).indexOf(squareName) !== -1
                                    readonly property bool minimal: boardColumn.modelData.minimal === true
                                    width: lab.boardSize / 8
                                    height: lab.boardSize / 8
                                    squareName: boardColumn.files.charAt(fileIdx) + boardColumn.ranks.charAt(rankIdx)
                                    pieceCode: boardColumn.pieces[squareName] || ""
                                    isLight: (fileIdx + rankIdx) % 2 === 0
                                    darkMode: lab.darkMode
                                    lightSquareColor: style.lightSquare
                                    darkSquareColor: style.darkSquare
                                    checkSquareColor: style.checkSquare
                                    lastMoveSquareColor: style.lastMoveSquare
                                    inkColor: style.ink
                                    pieceSet: lab.pieceSet
                                    isSelected: boardColumn.modelData.selected === squareName
                                    isHighlighted: isSelected || (!minimal && isDestination)
                                    isLegalDestination: !minimal && isDestination
                                    isLastMove: (boardColumn.modelData.lastMove || []).indexOf(squareName) !== -1
                                    isCheckSquare: boardColumn.modelData.check === squareName
                                    isPremoveSource: boardColumn.modelData.premove !== undefined &&
                                        boardColumn.modelData.premove[0] === squareName
                                    isPremoveDestination: boardColumn.modelData.premove !== undefined &&
                                        boardColumn.modelData.premove[1] === squareName
                                    rankLabel: boardColumn.modelData.coordinates && fileIdx === 0
                                        ? boardColumn.ranks.charAt(rankIdx) : ""
                                    fileLabel: boardColumn.modelData.coordinates && rankIdx === 7
                                        ? boardColumn.files.charAt(fileIdx) : ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    function boardA(caption, extra) {
        var board = {caption: caption, fen: fenA, selected: "g5", dests: destinations("g5"),
                     lastMove: ["b5", "b4"], coordinates: true}
        if (extra) for (var key in extra) board[key] = extra[key]
        return board
    }

    function boardB(caption, extra) {
        var board = {caption: caption, fen: fensB[5], lastMove: ["f1", "b5"], check: "e8",
                     premove: ["f3", "e5"], coordinates: true}
        if (extra) for (var key in extra) board[key] = extra[key]
        return board
    }

    function labShot(name, props) {
        var lab = createTemporaryObject(labComponent, testCase, props)
        verify(lab)
        wait(60)
        var image = grabImage(lab)
        image.save(outDir + "/" + name + ".png")
        lab.destroy()
    }

    function test_palettes_data() {
        var rows = []
        var themes = ["brown", "blue", "green", "mono"]
        for (var i = 0; i < themes.length; i++) {
            rows.push({tag: themes[i] + "-light", theme: themes[i], dark: false})
            rows.push({tag: themes[i] + "-dark", theme: themes[i], dark: true})
        }
        return rows
    }

    function test_palettes(data) {
        labShot("board-palette-" + data.tag, {
            darkMode: data.dark, boardTheme: data.theme,
            boards: [
                boardA(data.tag + " · Bg5 selected, targets, last move, check on g1",
                       {check: "g1"}),
                boardB("check on e8, last move Bb5+, premove Nf3xe5")
            ]
        })
    }

    function test_pieceSets_data() {
        return [{tag: "cburnett"}, {tag: "merida"}, {tag: "chessnut"}]
    }

    function test_pieceSets(data) {
        labShot("board-pieces-" + data.tag, {
            pieceSet: data.tag,
            boards: [boardA(data.tag + " · paper"), boardB("black's view", {flipped: true})]
        })
        labShot("board-pieces-" + data.tag + "-dark", {
            pieceSet: data.tag, darkMode: true,
            boards: [boardA(data.tag + " · dark"), boardB("black's view", {flipped: true})]
        })
    }

    function test_minimalHighlights() {
        labShot("board-minimal-highlights", {
            boards: [
                boardA("minimal highlights: selection only", {minimal: true}),
                boardA("coordinates off", {minimal: true, coordinates: false, selected: ""})
            ]
        })
    }

    // In-context captures through the real app.
    function boot(dark) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
    }

    function liveState(extra) {
        var ply = Sample.fens.length - 1
        var state = {
            type: "BoardState", game_id: "live1", rated: true, position_id: 40,
            game_stream_connected: true, fen: Sample.fens[ply], turn: "white",
            white_time_ms: 412000, black_time_ms: 377000,
            legal_moves: Sample.finalLegal,
            last_move: [Sample.ucis[ply - 1].slice(0, 2), Sample.ucis[ply - 1].slice(2, 4)],
            your_color: "white", in_check: false,
            draw_offered_by_opponent: false, takeback_offered_by_opponent: false,
            draw_offered_by_you: false, takeback_offered_by_you: false,
            can_abort: false, can_berserk: false, can_offer_draw: true,
            can_offer_takeback: true, can_give_time: false,
            move_history: Sample.sans, position_history: Sample.fens,
            captured_by_white: ["bP", "bP"], captured_by_black: ["wP", "wP"],
            your_player: {id: "beezy93", name: "beezy93", title: null, rating: 2284, provisional: false},
            opponent_player: {id: "magnusfan", name: "MagnusFan", title: "FM", rating: 2241, provisional: false},
            game_description: "Rated Rapid 10+5", first_move_time_ms: null,
            main_clock_paused: false, initial_clock_ms: 600000
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function liveShot(name) {
        // Let the changed-square clearing pulse (60 ms) finish first.
        wait(250)
        var image = grabImage(app)
        image.save(outDir + "/" + name + ".png")
    }

    function test_live_data() {
        return [{tag: "light", dark: false}, {tag: "dark", dark: true}]
    }

    function test_live(data) {
        boot(data.dark)
        endpoint.reply({type: "SettingsState", minimal_highlights: false, premoves_enabled: true})
        app.openGame("live1")
        endpoint.reply(liveState())
        var board = screen.item
        board.selectedSquare = "g5"
        liveShot("board-live-targets-" + data.tag)

        board.selectedSquare = ""
        endpoint.reply(liveState({
            fen: fensB[5], turn: "black", in_check: true, legal_moves: [],
            last_move: ["f1", "b5"], position_id: 41,
            move_history: ["e4", "e5", "Nf3", "d6", "Bb5+"], position_history: fensB,
            captured_by_white: [], captured_by_black: []
        }))
        board.pendingPremove = {from: "f3", to: "e5", promotion: null}
        liveShot("board-live-check-premove-" + data.tag)
    }

    function openReview() {
        app.navigateTo("GameHistoryScreen.qml")
        var request = null
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i) {
            if (endpoint.sentMessages[i].type === "RequestGameHistory") {
                request = endpoint.sentMessages[i]
                break
            }
        }
        var game = {game_id: "h1", opponent_name: "MagnusFan", opponent_rating: 2241, your_color: "white",
                    result: "win", termination: "Checkmate", rating_diff: 7, rated: true, speed: "blitz",
                    opening_name: "Ruy Lopez: Closed", created_at_ms: 1785000000000, review_supported: true}
        endpoint.reply({type: "GameHistory", request_id: request.request_id, games: [game]})
        screen.item.selectGameForReview(game)
        var movesRequest = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", game_id: "h1", request_id: movesRequest.request_id,
                        moves: Sample.sans, fens: Sample.fens,
                        clock_ms: Sample.sans.map(function(_, i) { return 300000 - i * 4100 })})
        return screen.item
    }

    function test_review_data() {
        return [{tag: "light", dark: false}, {tag: "dark", dark: true}]
    }

    function test_review(data) {
        boot(data.dark)
        endpoint.reply({type: "SettingsState", minimal_highlights: false})
        var review = openReview()
        review.goLast()
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: fenA, fen: fenA, legal_moves: Sample.finalLegal})
        review.selectedSquare = "b3"
        liveShot("board-review-explore-" + data.tag)
    }

    // Mark legend: every state, and the overlaps a game produces, on both
    // shades of every palette at the live square size, to judge that the
    // marks stay distinct from each other.
    Component {
        id: legendComponent

        Rectangle {
            id: legend
            property bool darkMode: false
            // Gapped cells, so each mark is judged on its own square.
            readonly property int cell: 98
            readonly property var palettes: ["brown", "blue", "green", "mono"]
            readonly property var rows: [
                {label: "rest", piece: "wN"},
                {label: "last move", piece: "wN", lastMove: true},
                {label: "selected", piece: "wB", selected: true},
                {label: "target", piece: "", target: true},
                {label: "capture", piece: "bN", target: true},
                {label: "premove", piece: "wN", premove: true},
                {label: "check", piece: "bK", check: true},
                {label: "last+target", piece: "", lastMove: true, target: true},
                {label: "last+capture", piece: "bP", lastMove: true, target: true},
                {label: "last+selected", piece: "wN", lastMove: true, selected: true},
                {label: "last+premove", piece: "wN", lastMove: true, premove: true},
                {label: "coordinates", piece: "wR", coordinates: true},
                {label: "last+coords", piece: "wR", lastMove: true, coordinates: true}
            ]
            width: testCase.width
            height: testCase.height
            color: theme.background

            Theme { id: theme; darkMode: legend.darkMode }

            Column {
                x: theme.spacingXs
                y: theme.spacingXs
                spacing: 6

                Text {
                    text: (legend.darkMode ? "dark mode" : "paper") + " · brown, blue, green, mono · light | dark"
                    color: theme.text
                    font.pixelSize: theme.fontSmall
                    font.bold: true
                }

                Repeater {
                    model: legend.rows

                    Row {
                        id: legendRow
                        required property var modelData
                        spacing: 6

                        Text {
                            width: 106
                            height: legend.cell
                            verticalAlignment: Text.AlignVCenter
                            wrapMode: Text.Wrap
                            text: legendRow.modelData.label
                            color: theme.text
                            font.pixelSize: 22
                        }

                        Repeater {
                            model: legend.palettes.length * 2

                            BoardSquare {
                                id: cell
                                required property int index
                                readonly property var row: legendRow.modelData
                                BoardStyle {
                                    id: cellStyle
                                    darkMode: legend.darkMode
                                    boardTheme: legend.palettes[Math.floor(cell.index / 2)]
                                }
                                width: legend.cell
                                height: legend.cell
                                isLight: index % 2 === 0
                                darkMode: legend.darkMode
                                lightSquareColor: cellStyle.lightSquare
                                darkSquareColor: cellStyle.darkSquare
                                checkSquareColor: cellStyle.checkSquare
                                lastMoveSquareColor: cellStyle.lastMoveSquare
                                inkColor: cellStyle.ink
                                pieceCode: row.piece
                                isLastMove: row.lastMove === true
                                isSelected: row.selected === true
                                isLegalDestination: row.target === true
                                isHighlighted: isSelected || isLegalDestination
                                isPremoveSource: row.premove === true
                                isCheckSquare: row.check === true
                                rankLabel: row.coordinates === true ? "1" : ""
                                fileLabel: row.coordinates === true ? "a" : ""
                            }
                        }
                    }
                }
            }
        }
    }

    function test_marks_data() {
        return [{tag: "light", dark: false}, {tag: "dark", dark: true}]
    }

    function test_marks(data) {
        var legend = createTemporaryObject(legendComponent, testCase, {darkMode: data.dark})
        verify(legend)
        wait(60)
        grabImage(legend).save(outDir + "/board-marks-" + data.tag + ".png")
    }
}
