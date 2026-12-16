import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock
import "ScreenSoakSettings.js" as Settings

// Memory soak, outside the suite (scripts/screen-soak.sh writes
// ScreenSoakSettings.js and runs it). Each cycle opens a live board from a
// snapshot and plays its last moves one stream frame at a time, opens Home
// with a dozen games, New game and Settings, then reviews a finished game
// and steps through it, as a long tablet session does. The event loop runs
// for a moment between cycles, as it does on the tablet between taps, so
// closed screens are freed; no collection is forced. From Qt 6.8 the
// collector works in steps the event loop drives: with no time between
// cycles it falls behind (600 MB after 800 cycles on Qt 6.12), and 50 ms
// lets it keep up. The process's resident memory is read every 50
// cycles, and the run fails if it grows more than the allowed megabytes
// past its reading at cycle 50. The game is a Ruy Lopez, its positions and
// moves from python-chess.
TestCase {
    name: "ScreenSoak"
    when: windowShown
    visible: true
    width: 954
    height: 1696
    property var app
    property var endpoint
    property var screen
    readonly property var fens: ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1", "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2", "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2", "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3", "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3", "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 4", "r1bqkbnr/1ppp1ppp/p1n5/4p3/B3P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 1 4", "r1bqkb1r/1ppp1ppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 2 5", "r1bqkb1r/1ppp1ppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 3 5", "r1bqk2r/1pppbppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQ1RK1 w kq - 4 6", "r1bqk2r/1pppbppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQR1K1 b kq - 5 6", "r1bqk2r/2ppbppp/p1n2n2/1p2p3/B3P3/5N2/PPPP1PPP/RNBQR1K1 w kq - 0 7", "r1bqk2r/2ppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 b kq - 1 7", "r1bqk2r/2p1bppp/p1np1n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w kq - 0 8", "r1bqk2r/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 b kq - 0 8", "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 w - - 1 9", "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 b - - 0 9", "rnbq1rk1/2p1bppp/p2p1n2/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 w - - 1 10", "rnbq1rk1/2p1bppp/p2p1n2/1p2p3/3PP3/1BP2N1P/PP3PP1/RNBQR1K1 b - - 0 10", "r1bq1rk1/2pnbppp/p2p1n2/1p2p3/3PP3/1BP2N1P/PP3PP1/RNBQR1K1 w - - 1 11", "r1bq1rk1/2pnbppp/p2p1n2/1p2p3/2PPP3/1B3N1P/PP3PP1/RNBQR1K1 b - - 0 11", "r1bq1rk1/3nbppp/p1pp1n2/1p2p3/2PPP3/1B3N1P/PP3PP1/RNBQR1K1 w - - 0 12", "r1bq1rk1/3nbppp/p1pp1n2/1P2p3/3PP3/1B3N1P/PP3PP1/RNBQR1K1 b - - 0 12", "r1bq1rk1/3nbppp/2pp1n2/1p2p3/3PP3/1B3N1P/PP3PP1/RNBQR1K1 w - - 0 13", "r1bq1rk1/3nbppp/2pp1n2/1p2p3/3PP3/1BN2N1P/PP3PP1/R1BQR1K1 b - - 1 13", "r2q1rk1/1b1nbppp/2pp1n2/1p2p3/3PP3/1BN2N1P/PP3PP1/R1BQR1K1 w - - 2 14", "r2q1rk1/1b1nbppp/2pp1n2/1p2p1B1/3PP3/1BN2N1P/PP3PP1/R2QR1K1 b - - 3 14", "r2q1rk1/1b1nbppp/2pp1n2/4p1B1/1p1PP3/1BN2N1P/PP3PP1/R2QR1K1 w - - 0 15", "r2q1rk1/1b1nbppp/2pp1n2/4p1B1/1p1PP3/1B3N1P/PP3PP1/RN1QR1K1 b - - 1 15", "r2q1rk1/1b1nbpp1/2pp1n1p/4p1B1/1p1PP3/1B3N1P/PP3PP1/RN1QR1K1 w - - 0 16", "r2q1rk1/1b1nbpp1/2pp1n1p/4p3/1p1PP2B/1B3N1P/PP3PP1/RN1QR1K1 b - - 1 16", "r2q1rk1/1b1nbpp1/3p1n1p/2p1p3/1p1PP2B/1B3N1P/PP3PP1/RN1QR1K1 w - - 0 17", "r2q1rk1/1b1nbpp1/3p1n1p/2p1P3/1p2P2B/1B3N1P/PP3PP1/RN1QR1K1 b - - 0 17", "r2q1rk1/1b1nbpp1/3p3p/2p1P3/1p2n2B/1B3N1P/PP3PP1/RN1QR1K1 w - - 0 18", "r2q1rk1/1b1nBpp1/3p3p/2p1P3/1p2n3/1B3N1P/PP3PP1/RN1QR1K1 b - - 0 18", "r4rk1/1b1nqpp1/3p3p/2p1P3/1p2n3/1B3N1P/PP3PP1/RN1QR1K1 w - - 0 19", "r4rk1/1b1nqpp1/3P3p/2p5/1p2n3/1B3N1P/PP3PP1/RN1QR1K1 b - - 0 19", "r4rk1/1b1n1pp1/3P1q1p/2p5/1p2n3/1B3N1P/PP3PP1/RN1QR1K1 w - - 1 20", "r4rk1/1b1n1pp1/3P1q1p/2p5/1p2n3/1B3N1P/PP1N1PP1/R2QR1K1 b - - 2 20", "r4rk1/1b1n1pp1/3n1q1p/2p5/1p6/1B3N1P/PP1N1PP1/R2QR1K1 w - - 0 21"]
    readonly property var ucis: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "d7d6", "c2c3", "e8g8", "h2h3", "c6b8", "d2d4", "b8d7", "c3c4", "c7c6", "c4b5", "a6b5", "b1c3", "c8b7", "c1g5", "b5b4", "c3b1", "h7h6", "g5h4", "c6c5", "d4e5", "f6e4", "h4e7", "d8e7", "e5d6", "e7f6", "b1d2", "e4d6"]
    readonly property var sans: ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5", "Bb3", "d6", "c3", "O-O", "h3", "Nb8", "d4", "Nbd7", "c4", "c6", "cxb5", "axb5", "Nc3", "Bb7", "Bg5", "b4", "Nb1", "h6", "Bh4", "c5", "dxe5", "Nxe4", "Bxe7", "Qxe7", "exd6", "Qf6", "Nbd2", "Nxd6"]
    readonly property var finalLegalMoves: [{"from": "f3", "to": "g5"}, {"from": "f3", "to": "e5"}, {"from": "f3", "to": "h4"}]

    function residentMegabytes() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "file:///proc/self/status", false)
        xhr.send()
        var match = /VmRSS:\s+(\d+)/.exec(xhr.responseText)
        verify(match, "QML_XHR_ALLOW_FILE_READ=1 lets the soak read /proc/self/status")
        return Math.round(Number(match[1]) / 1024)
    }

    function lastSent() {
        return endpoint.sentMessages[endpoint.sentMessages.length - 1]
    }

    function cycle(i) {
        var id = "live" + (i % 7)
        app.openGame(id)
        var board = screen.item
        var last = fens.length - 1
        var start = last - 5
        endpoint.reply({type: "BoardState", game_id: id, position_id: 100 + start, fen: fens[start],
                        turn: start % 2 ? "black" : "white", your_color: "white",
                        white_time_ms: 300000, black_time_ms: 300000, legal_moves: [],
                        position_history: fens.slice(0, start + 1), move_history: ucis.slice(0, start),
                        game_stream_connected: true})
        for (var ply = start + 1; ply <= last; ++ply) {
            endpoint.reply({type: "BoardState", game_id: id, position_id: 100 + ply,
                            previous_position_id: 99 + ply, fen: fens[ply], appended_move: ucis[ply - 1],
                            turn: ply % 2 ? "black" : "white", your_color: "white",
                            white_time_ms: 300000 - ply * 1000, black_time_ms: 300000 - ply * 900,
                            legal_moves: ply === last ? finalLegalMoves : [], game_stream_connected: true})
        }
        compare(board.fen, fens[last])
        board.onSquareTapped(finalLegalMoves[0].from)

        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var games = []
        for (var g = 0; g < 12; ++g)
            games.push({game_id: "home" + g, opponent_name: "Opponent " + g, is_my_turn: g % 2 === 0,
                        fen: fens[g * 3], color: g % 2 ? "black" : "white", last_move: ucis[g * 3]})
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        compare(home.ongoingGames.length, 12)
        // Invitations and sent challenges, one withdrawn: rows made and
        // dropped every cycle, as a day of correspondence makes them.
        var sentId = "sent" + i
        endpoint.reply({type: "PendingChallenges", challenges: [
            {id: "invite" + i, challenger: "Challenger", challenger_rating: 1800, time_control: "correspondence",
             days_per_turn: 3, rated: true, variant: "standard", board_supported: true}
        ], outgoing: [
            {id: sentId, opponent: "Friend", opponent_rating: 1700, your_color: "white", time_control: "clock",
             limit_seconds: 300, increment_seconds: 3, rated: false, variant: "standard"},
            {id: "open" + i, open: true, your_color: "random", time_control: "correspondence", days_per_turn: 2,
             limit_seconds: null, increment_seconds: null, rated: false, variant: "standard"}
        ]})
        compare(home.sentChallenges.length, 2)
        verify(app.respondToChallenge("withdraw", sentId))
        endpoint.reply({type: "ChallengeCancelled", challenge_id: sentId, request_id: lastSent().request_id})
        compare(home.sentChallenges.length, 1)
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: []})

        app.navigateTo("SeekScreen.qml")
        app.navigateTo("SettingsScreen.qml")

        app.navigateTo("GameHistoryScreen.qml")
        var reviewId = "review" + (i % 5)
        app.selectGameForReview({game_id: reviewId, opponent_name: "Reviewed", your_color: "white",
                                 result: "win", created_at_ms: 1795500619000})
        endpoint.reply({type: "GameMoves", request_id: lastSent().request_id, game_id: reviewId,
                        moves: sans, fens: fens})
        var review = screen.item
        compare(review.fens.length, fens.length)
        for (var step = 0; step < 10; ++step) review.goNext()
        app.navigateTo("GameHistoryScreen.qml")
        endpoint.sentMessages = []
    }

    function test_memoryHoldsOverALongSession() {
        SeekMemory.reset()
        SteadyClock.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        var readings = []
        var settled = null
        for (var i = 0; i < Settings.cycles; ++i) {
            cycle(i)
            wait(Settings.pauseMilliseconds)
            if (i % 50 === 0 || i === Settings.cycles - 1) {
                var reading = residentMegabytes()
                readings.push(reading)
                console.log("cycle " + i + ": " + reading + " MB")
                if (i === 50) settled = reading
            }
        }
        console.log("readings " + JSON.stringify(readings))
        verify(settled !== null, "run at least 51 cycles")
        var peak = Math.max.apply(null, readings.slice(readings.indexOf(settled)))
        verify(peak - settled <= Settings.allowedGrowthMegabytes,
               "grew " + (peak - settled) + " MB after cycle 50")
    }
}
