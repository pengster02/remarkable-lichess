import QtQuick 2.5
import QtTest 1.2

// From Qt 6.11, a touch outside an item skips the item's children once Qt
// has seen them all inside it, and Qt looks again only when a child itself
// moves or resizes: not when the item shrinks, nor when a grandchild moves
// out. A touch area that reaches past any ancestor can then miss touches on
// that part although it is drawn (DEVELOPER_HANDOFF.md, newer Qt). So on
// every screen, on each of the six canvases and again after the tablet
// turns, no shown touch area may reach past an ancestor where it shows.
// The monkey checks the same during random play.
TestCase {
    id: testCase
    name: "TouchBounds"
    when: windowShown
    visible: true
    // Room for the largest canvas; the app fills `host`, which turns.
    width: 2160
    height: 2160

    Item { id: host; width: 954; height: 1696 }

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    property var app
    property var endpoint
    property var screen

    function init() {
        host.width = 954
        host.height = 1696
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, host)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
    }

    function signIn() {
        endpoint.reply({type: "TokenVerified", username: "Player"})
    }

    function takesTouches(item) {
        if (item.enabled === false) return false
        if (item.acceptedButtons !== undefined) return item.acceptedButtons !== Qt.NoButton // MouseArea
        if ((item.down !== undefined && item.autoRepeat !== undefined) // buttons
            || item.cursorPosition !== undefined || item.flicking !== undefined) return true
        var data = item.data
        for (var i = 0; data && i < data.length; i++) {
            if (data[i] && data[i].grabPermissions !== undefined && data[i].enabled) return true
        }
        return false
    }

    // "<touch area> reaches N px past <ancestor>" for each shown touch area
    // that does, measured on the part that shows: inside clipping ancestors
    // and the canvas. touchAreasChecked names every touch area it measured.
    property var touchAreasChecked: []

    function touchAreasPastAncestors() {
        var found = []
        var checked = []
        var check = function(item) {
            var r = item.mapToItem(app, 0, 0)
            var x1 = Math.max(r.x, 0), y1 = Math.max(r.y, 0)
            var x2 = Math.min(r.x + item.width, host.width), y2 = Math.min(r.y + item.height, host.height)
            var chain = []
            for (var a = item.parent; a && a !== app; a = a.parent) chain.push(a)
            for (var i = 0; i < chain.length; i++) {
                if (!chain[i].clip) continue
                var c = chain[i].mapToItem(app, 0, 0)
                x1 = Math.max(x1, c.x); y1 = Math.max(y1, c.y)
                x2 = Math.min(x2, c.x + chain[i].width); y2 = Math.min(y2, c.y + chain[i].height)
            }
            if (x2 - x1 < 1 || y2 - y1 < 1) return
            checked.push(name(item))
            for (var j = 0; j < chain.length; j++) {
                var p = chain[j].mapToItem(app, 0, 0)
                var out = Math.max(p.x - x1, x2 - (p.x + chain[j].width), p.y - y1, y2 - (p.y + chain[j].height))
                if (out >= 1) {
                    found.push(name(item) + " reaches " + Math.round(out) + " px past " + name(chain[j]))
                    return
                }
            }
        }
        var walk = function(item) {
            if (!item || item.visible === false || item.opacity === 0) return
            if (item.width > 0 && item.height > 0 && takesTouches(item)) check(item)
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        touchAreasChecked = checked
        return found
    }

    function name(item) {
        var path = []
        for (var a = item; a && a !== app && path.length < 4; a = a.parent)
            path.push(a.objectName || String(a).split("(")[0].replace(/_QML(TYPE)?_[0-9]+/g, ""))
        return path.join(" < ")
    }

    // Lets the positioners and anchors lay out what changed.
    function settle() {
        for (var round = 0; round < 5; round++) wait(20)
    }

    function board(extra) {
        app.openGame("bounds")
        var state = {
            type: "BoardState", game_id: "bounds", fen: afterE5, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
            legal_moves: [{from: "g1", to: "f3", promotion: null}, {from: "b1", to: "c3", promotion: null}],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"],
            last_move: ["e7", "e5"], game_description: "Rated Rapid 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "MagnusFan", title: "FM", rating: 2241}
        }
        for (var key in extra || {}) state[key] = extra[key]
        endpoint.reply(state)
        return screen.item
    }

    function historyGames() {
        return [{game_id: "game0001", opponent_name: "MagnusFan", opponent_rating: 2241, result: "win",
                 speed: "rapid", rated: true},
                {game_id: "game0002", opponent_name: "Stockfish level 3", result: "loss", speed: "blitz"},
                {game_id: "var00001", opponent_name: "VariantPlayer", variant: "crazyhouse",
                 review_supported: false}]
    }

    readonly property var screens: ({
        "sign-in code": function() { endpoint.reply({type: "AuthenticationRequired"})
            var login = screen.item
            endpoint.reply({type: "LoginChallenge", authorize_url: "https://lichess.org/oauth?response_type=code",
                            qr_size: 73, qr_rows: qrRows(73), expires_in_secs: 300, request_id: login.signInRequestId}) },
        "sign-in token entry": function() { endpoint.reply({type: "AuthenticationRequired"})
            screen.item.manualEntry = true },
        "Home": function() { signIn(); app.navigateTo("HomeScreen.qml")
            var home = screen.item
            endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
                {game_id: "mine", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
                 correspondence_seconds_left: 90061},
                {game_id: "theirs", opponent_name: "Stockfish level 3", is_my_turn: false}]}) },
        "History": function() { signIn(); app.navigateTo("GameHistoryScreen.qml")
            endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: historyGames()}) },
        "New game": function() { signIn(); app.navigateTo("SeekScreen.qml") },
        "Settings": function() { signIn(); app.navigateTo("SettingsScreen.qml") },
        "live board": function() { signIn(); board() },
        "live board, Actions": function() { signIn(); board().showGameActions = true },
        "live board, Moves": function() { signIn(); board().showMoves = true },
        "live board, result": function() { signIn(); board()
            endpoint.reply({type: "GameOver", game_id: "bounds", result: "white", reason: "Resignation"}) },
        "Review": function() { signIn(); app.navigateTo("GameHistoryScreen.qml")
            endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: historyGames()})
            screen.item.selectGameForReview({game_id: "game0001", opponent_name: "MagnusFan"})
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            var moves = [], fens = [start], clocks = []
            for (var i = 0; i < 40; i++) {
                moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
                fens.push(start)
                clocks.push(600000 - i * 1000)
            }
            endpoint.reply({type: "GameMoves", request_id: request.request_id, moves: moves, fens: fens, clock_ms: clocks}) }
    })

    // The screen each opener reaches, and a touch area of what it opened that
    // must be among those measured: so the test never passes on a screen that
    // showed nothing.
    readonly property var opened: ({
        "sign-in code": ["LoginScreen.qml", "newCodeButton"],
        "sign-in token entry": ["LoginScreen.qml", "saveTokenButton"],
        "Home": ["HomeScreen.qml", "homeResumeButton"],
        "History": ["GameHistoryScreen.qml", "historyGameRow"],
        "New game": ["SeekScreen.qml", "findOpponentButton"],
        "Settings": ["SettingsScreen.qml", "settingsToggleTapArea"],
        "live board": ["BoardScreen.qml", "boardFrame"],
        "live board, Actions": ["BoardScreen.qml", "closeGameActionsButton"],
        "live board, Moves": ["BoardScreen.qml", "historyCloseButton"],
        "live board, result": ["BoardScreen.qml", "gameOverHomeButton"],
        "Review": ["GameReviewScreen.qml", "reviewNextButton"]
    })

    function measured(part) {
        return touchAreasChecked.some(function(area) { return area.indexOf(part) >= 0 })
    }

    function qrRows(size) {
        var rows = []
        for (var y = 0; y < size; ++y) {
            var row = ""
            for (var x = 0; x < size; ++x) row += ((x * 7 + y * 3) % 5 < 2) ? "1" : "0"
            rows.push(row)
        }
        return rows
    }

    function test_noTouchAreaReachesPastAnAncestor_data() {
        var canvases = [[954, 1696], [1404, 1872], [1620, 2160], [1696, 954], [1872, 1404], [2160, 1620]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1]})
        return rows
    }

    function test_noTouchAreaReachesPastAnAncestor(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        compare(touchAreasPastAncestors(), [], "as opened")
        verify(measured(expected[1]), expected[1] + " not among " + touchAreasChecked.join(", "))
        // The tablet turns with the screen open.
        host.width = data.h
        host.height = data.w
        settle()
        compare(touchAreasPastAncestors(), [], "after turning")
        verify(measured(expected[1]), expected[1] + " not among " + touchAreasChecked.join(", ") + " after turning")
    }
}
