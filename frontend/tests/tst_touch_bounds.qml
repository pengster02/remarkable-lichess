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
    // and the canvas. touchAreasChecked holds every touch area it measured.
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
            checked.push(item)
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

    // Children of `item` from the top of the paint order down.
    function topFirst(item) {
        var kids = []
        for (var i = 0; i < item.children.length; i++) kids.push({child: item.children[i], order: i})
        kids.sort(function(a, b) { return (b.child.z - a.child.z) || (b.order - a.order) })
        return kids.map(function(kid) { return kid.child })
    }

    function inside(item, ancestor) {
        for (var a = item.parent; a; a = a.parent) if (a === ancestor) return true
        return false
    }

    function opaque(item) {
        return item.color !== undefined && item.radius !== undefined && item.visible !== false &&
            item.opacity >= 1 && item.color.a >= 1
    }

    function contains(item, x, y) {
        var p = item.mapFromItem(app, x, y)
        return p.x >= 0 && p.y >= 0 && p.x < item.width && p.y < item.height
    }

    // What a tap at (x, y) on the app reaches first, from the top of the
    // paint order down: `target` itself, another touch area, or nothing.
    // `state.covered` says an opaque fill was met on the way, hiding the
    // point from sight.
    function tapReaches(item, x, y, target, state) {
        if (!item || item.visible === false || item.opacity === 0 || state.reached) return
        var within = contains(item, x, y)
        if (item.clip && !within) return
        var kids = topFirst(item)
        for (var i = 0; i < kids.length && !state.reached; i++) tapReaches(kids[i], x, y, target, state)
        if (state.reached || !within) return
        if (item === target || (takesTouches(item) && item.width > 0 && item.height > 0)) {
            state.reached = item
            return
        }
        if (opaque(item) && !inside(target, item) && !inside(item, target)) state.covered = true
    }

    // "<control> -> <touch area>" for each shown control whose middle, as
    // far as it shows, a tap would give to another touch area painted over
    // it while nothing hides the control. Left out: a touch area the size of
    // a quarter of the screen or more (a dialog's backdrop: the dialog is
    // open over the control), the result card's deliberate tap guards, a
    // panel's own background touch area under the panel's contents, and a
    // control under an opaque panel. tappedControls holds those tried.
    property var tappedControls: []

    function tapsTakenByAnother() {
        var found = []
        var controls = []
        var screenArea = host.width * host.height
        var walk = function(item, shown) {
            if (!item || item.visible === false || item.opacity === 0) return
            var corner = item.mapToItem(app, 0, 0)
            var part = shown
            if (item.clip) {
                part = {x1: Math.max(corner.x, shown.x1), y1: Math.max(corner.y, shown.y1),
                        x2: Math.min(corner.x + item.width, shown.x2), y2: Math.min(corner.y + item.height, shown.y2)}
                if (part.x2 <= part.x1 || part.y2 <= part.y1) return
            }
            if (item.width > 0 && item.height > 0 && takesTouches(item) && item.flicking === undefined &&
                    item.width * item.height < screenArea / 4) {
                var x1 = Math.max(corner.x, part.x1), y1 = Math.max(corner.y, part.y1)
                var x2 = Math.min(corner.x + item.width, part.x2), y2 = Math.min(corner.y + item.height, part.y2)
                if (x2 - x1 >= 4 && y2 - y1 >= 4) controls.push({item: item, x: (x1 + x2) / 2, y: (y1 + y2) / 2})
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i], part)
        }
        walk(app, {x1: 0, y1: 0, x2: host.width, y2: host.height})
        tappedControls = controls.map(function(control) { return control.item })
        for (var c = 0; c < controls.length; c++) {
            var control = controls[c]
            var state = {reached: null, covered: false}
            tapReaches(app, control.x, control.y, control.item, state)
            var other = state.reached
            if (!other || other === control.item || inside(other, control.item) || state.covered) continue
            if (other.width * other.height >= screenArea / 4) continue
            if (/TapGuard$/.test(other.objectName || "")) continue
            if (control.item.acceptedButtons !== undefined && inside(other, control.item.parent)) continue
            var seen = true
            for (var a = other.parent; a && a !== app && !inside(control.item, a); a = a.parent)
                if (opaque(a) && contains(a, control.x, control.y)) { seen = false; break }
            if (seen) found.push(name(control.item) + " -> " + name(other))
        }
        return found
    }

    function tapped(part) {
        return tappedControls.some(function(area) {
            for (var a = area; a && a !== app; a = a.parent) if (a.objectName === part) return true
            return false
        })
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

    function signInCode() {
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "LoginChallenge", authorize_url: "https://lichess.org/oauth?response_type=code",
                        qr_size: 73, qr_rows: qrRows(73), expires_in_secs: 300, request_id: screen.item.signInRequestId})
        return screen.item
    }

    function home() {
        signIn()
        endpoint.reply({type: "HomeState", request_id: screen.item.homeRequestId, ongoing_games: [
            {game_id: "mine", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
             correspondence_seconds_left: 90061},
            {game_id: "theirs", opponent_name: "Stockfish level 3", is_my_turn: false}]})
        return screen.item
    }

    function review() {
        signIn()
        app.navigateTo("GameHistoryScreen.qml")
        endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: historyGames()})
        screen.item.selectGameForReview({game_id: "game0001", opponent_name: "MagnusFan"})
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var moves = [], fens = [start], clocks = []
        for (var i = 0; i < 40; i++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
            fens.push(start)
            clocks.push(600000 - i * 1000)
        }
        endpoint.reply({type: "GameMoves", request_id: request.request_id, moves: moves, fens: fens, clock_ms: clocks})
        return screen.item
    }

    function newGame(mode) {
        signIn()
        app.navigateTo("SeekScreen.qml")
        if (mode) screen.item.mode = mode
        return screen.item
    }

    readonly property var correspondence: ({
        initial_clock_ms: null, correspondence_time_ms: 172800000,
        white_time_ms: 259200000, black_time_ms: 259200000, game_description: "Casual Correspondence"
    })

    readonly property var screens: ({
        "sign-in code": function() { signInCode() },
        "sign-in link": function() { signInCode().linkRequested = true },
        "sign-in token entry": function() { endpoint.reply({type: "AuthenticationRequired"})
            screen.item.manualEntry = true },
        "Home": function() { home() },
        "Home, invitations": function() { home()
            endpoint.reply({type: "PendingChallenges", challenges: [
                {id: "c1", challenger: "EndgameStudy", challenger_rating: 1950, time_control: "correspondence",
                 days_per_turn: 3, variant: "standard", rated: true, board_supported: true},
                {id: "c2", challenger: "AnExceptionallyLongUsername", challenger_title: "IM", time_control: "clock",
                 limit_seconds: 600, increment_seconds: 5, variant: "chess960", rated: false, board_supported: true}]}) },
        "Home, sent challenges": function() { home()
            endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [
                {id: "s1", opponent: "AnExceptionallyLongUsername", opponent_title: "GM", opponent_rating: 2650,
                 your_color: "random", time_control: "correspondence", days_per_turn: 14, variant: "fromPosition",
                 initial_placement: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", rated: false}]}) },
        "History": function() { signIn(); app.navigateTo("GameHistoryScreen.qml")
            endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: historyGames()}) },
        "New game": function() { newGame() },
        "New game, custom clock": function() { newGame().customClock = true },
        "New game, challenge": function() { newGame("challenge") },
        "New game, computer": function() { newGame("computer") },
        "New game, open link": function() { newGame("open") },
        "Settings": function() { signIn(); app.navigateTo("SettingsScreen.qml") },
        "live board": function() { signIn(); board() },
        "live board, Actions": function() { signIn(); board().showGameActions = true },
        "live board, Moves": function() { signIn(); board().showMoves = true },
        "live board, result": function() { signIn(); board()
            endpoint.finishGame("bounds", "white", "Resignation") },
        "live board, offers": function() { signIn()
            board({draw_offered_by_opponent: true, takeback_offered_by_opponent: true}) },
        "live board, Explore": function() { signIn(); board(correspondence).startExploring() },
        "Review": function() { review() },
        "Review, menu": function() { review().showReviewOptions = true },
        "Review, Explore": function() { review().beginExploration() },
        "Review, opening explorer": function() { review().showOpeningExplorer = true },
        "Review, PGN export": function() { review(); app.openPgnExport("game0001") }
    })

    // The screen each opener reaches, and a touch area of what it opened that
    // must be among those measured: so the test never passes on a screen that
    // showed nothing.
    readonly property var opened: ({
        "sign-in code": ["LoginScreen.qml", "newCodeButton"],
        "sign-in link": ["LoginScreen.qml", "signInLinkDialog"],
        "sign-in token entry": ["LoginScreen.qml", "saveTokenButton"],
        "Home": ["HomeScreen.qml", "homeResumeButton"],
        "Home, invitations": ["HomeScreen.qml", "homeAcceptChallenge"],
        "Home, sent challenges": ["HomeScreen.qml", "homeWithdrawChallenge"],
        "History": ["GameHistoryScreen.qml", "historyGameRow"],
        "New game": ["SeekScreen.qml", "findOpponentButton"],
        "New game, custom clock": ["SeekScreen.qml", "minutesField"],
        "New game, challenge": ["SeekScreen.qml", "usernameField"],
        "New game, computer": ["SeekScreen.qml", "computerLevelControl"],
        "New game, open link": ["SeekScreen.qml", "openChallengeButton"],
        "Settings": ["SettingsScreen.qml", "settingsToggleTapArea"],
        "live board": ["BoardScreen.qml", "boardFrame"],
        "live board, Actions": ["BoardScreen.qml", "closeGameActionsButton"],
        "live board, Moves": ["BoardScreen.qml", "historyCloseButton"],
        "live board, result": ["BoardScreen.qml", "gameOverHomeButton"],
        "live board, offers": ["BoardScreen.qml", "offerAcceptButton"],
        "live board, Explore": ["BoardScreen.qml", "boardBackToGameButton"],
        "Review": ["GameReviewScreen.qml", "reviewNextButton"],
        "Review, menu": ["GameReviewScreen.qml", "reviewShowArrowsToggle"],
        "Review, Explore": ["GameReviewScreen.qml", "stopExplorationButton"],
        "Review, opening explorer": ["GameReviewScreen.qml", "openingExplorerDialog"],
        "Review, PGN export": ["GameReviewScreen.qml", "pgnExportDialog"]
    })

    // Whether a measured touch area is the item named `part` or inside it.
    function measured(part) {
        return touchAreasChecked.some(function(area) {
            for (var a = area; a && a !== app; a = a.parent) if (a.objectName === part) return true
            return false
        })
    }

    function measuredNames() {
        return touchAreasChecked.map(name).join(", ")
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
        verify(measured(expected[1]), expected[1] + " not among " + measuredNames())
        // The tablet turns with the screen open.
        host.width = data.h
        host.height = data.w
        settle()
        compare(touchAreasPastAncestors(), [], "after turning")
        verify(measured(expected[1]), expected[1] + " not among " + measuredNames() + " after turning")
    }

    // A tap on the middle of any shown control reaches that control, not a
    // touch area left over it unseen: a stray or oversized touch area would
    // take the tap for something else. The same screens, each on three
    // canvases and turned onto the other three.
    function test_aTapOnAControlReachesIt_data() {
        var canvases = [[954, 1696], [1620, 2160], [1872, 1404]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1]})
        return rows
    }

    function test_aTapOnAControlReachesIt(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        // The board takes more than a quarter of the screen, so it is no
        // control here; its toolbar stands for the live board.
        var part = data.screen === "live board" ? "boardGameActionsButton" : expected[1]
        compare(tapsTakenByAnother(), [], "as opened")
        verify(tapped(part), part + " not among " + tappedControls.map(name).join(", "))
        host.width = data.h
        host.height = data.w
        settle()
        compare(tapsTakenByAnother(), [], "after turning")
        verify(tapped(part), part + " not among the controls tried after turning")
    }

    // Each shown, enabled control's touch area, in millimetres across its
    // narrower side at `ppi`, where that is under `limitMm`. Touch areas of
    // the monkey's probes and the result guard's are left out; a control
    // partly scrolled out of a pager is measured whole.
    function controlsNarrowerThan(limitMm, ppi) {
        var found = []
        var measured = 0
        function walk(item) {
            if (!item || !item.visible || item.opacity === 0) return
            var button = item.background !== undefined && item.pressed !== undefined
            var area = item.acceptedButtons !== undefined && item.pressed !== undefined && item.background === undefined
            if ((button || area) && item.enabled && item.width > 0 && item.height > 0 && item.z < 1000000 &&
                    !/TapGuard$/.test(item.objectName)) {
                var corner = item.mapToItem(app, 0, 0)
                if (corner.x < host.width && corner.y < host.height && corner.x + item.width > 0 && corner.y + item.height > 0) {
                    measured++
                    var mm = Math.min(item.width, item.height) / ppi * 25.4
                    if (mm < limitMm)
                        found.push(name(item) + " " + Math.round(item.width) + "x" + Math.round(item.height) + " px, " + mm.toFixed(1) + " mm")
                }
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        return {found: found, measured: measured}
    }

    // Every control is at least the theme's ~9 mm finger target across, on
    // each panel's own density: 96 px is 9.2 mm on the 264 PPI Paper Pro
    // Move, the densest, and more on the 226 and 229 PPI panels. Round 190
    // found every control on these screens at 96 px or more.
    function test_everyControlIsAFingerWide_data() {
        var canvases = [[954, 1696, 264], [1404, 1872, 226], [1620, 2160, 229]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1], ppi: c[2]})
        return rows
    }

    function test_everyControlIsAFingerWide(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        var upright = controlsNarrowerThan(9, data.ppi)
        compare(upright.found, [], "as opened")
        verify(upright.measured > 0, "no control measured")
        host.width = data.h
        host.height = data.w
        settle()
        compare(controlsNarrowerThan(9, data.ppi).found, [], "after turning")
    }
}
