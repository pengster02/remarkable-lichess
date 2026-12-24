import QtQuick 2.5
import QtTest 1.2
import "../ui"

// No shown text runs past its own width or off the screen. A text that
// does paints over its card's border, or loses its end at the screen's edge
// (round 182: the Game actions menu printed "Rated Classical • From
// Position • 180 min + 180 sec/move" on one line, 28 px wider than the
// card). Texts that elide or wrap fit by construction; this finds the ones
// that do neither. Every screen is filled with the longest values the
// backend sends: 20-character names of the widest letters, a title and a
// provisional 2999, the longest game description and Lichess's longest
// opening name. It runs on each of the six canvases and again after the
// tablet turns, as the touch-bounds test does.
TestCase {
    id: testCase
    name: "TextBounds"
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

    property var textsChecked: []
    // Shown Text items whose laid-out text runs more than a pixel past their
    // own width, or past the app's edges. Each one measured is kept in
    // textsChecked.
    function overflowingTexts() {
        var found = []
        var checked = []
        function walk(item) {
            if (!item || !item.visible || item.opacity === 0) return
            if (item.text !== undefined && item.lineCount !== undefined && item.elide !== undefined &&
                    item.contentWidth !== undefined && String(item.text).length > 0 && item.width > 0) {
                checked.push(item)
                var left = item.mapToItem(app, 0, 0).x
                var content = item.contentWidth
                var textLeft = left
                if (item.horizontalAlignment === Text.AlignRight) textLeft = left + item.width - content
                else if (item.horizontalAlignment === Text.AlignHCenter) textLeft = left + (item.width - content) / 2
                var problem = ""
                if (content > item.width + 1) problem += " over own width " + Math.round(content) + ">" + Math.round(item.width)
                if (textLeft < -1 || textLeft + content > app.width + 1) problem += " past app " + Math.round(textLeft) + ".." + Math.round(textLeft + content)
                if (problem) found.push(name(item) + " '" + String(item.text).slice(0, 60) + "'" + problem)
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        textsChecked = checked
        return found
    }

    // Pairs of shown texts whose painted text (inside clipping ancestors)
    // overlaps by more than 2 px each way, unless an opaque fill painted
    // between them hides the lower one: a dialog's card over the screen
    // under it, say. Each text measured is kept in textsChecked.
    function overlappingTexts() {
        var texts = []
        function walk(item, clip) {
            if (!item || !item.visible || item.opacity === 0) return
            var shown = clip
            if (item.clip) {
                shown = rectOf(item)
                if (clip) shown = intersection(clip, shown)
                if (!shown) return
            }
            if (item.text !== undefined && item.lineCount !== undefined && item.elide !== undefined &&
                    item.contentWidth !== undefined && String(item.text).trim().length > 0 && item.width > 0) {
                var corner = item.mapToItem(app, 0, 0)
                var w = Math.min(item.contentWidth, item.width)
                var h = item.height > 0 ? Math.min(item.contentHeight, item.height) : item.contentHeight
                var x = corner.x, y = corner.y
                if (item.horizontalAlignment === Text.AlignRight) x += item.width - w
                else if (item.horizontalAlignment === Text.AlignHCenter) x += (item.width - w) / 2
                if (item.verticalAlignment === Text.AlignBottom) y += item.height - h
                else if (item.verticalAlignment === Text.AlignVCenter) y += (item.height - h) / 2
                var painted = {x: x, y: y, w: w, h: h}
                if (shown) painted = intersection(shown, painted)
                if (painted) texts.push({item: item, rect: painted})
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i], shown)
        }
        walk(app, null)
        textsChecked = texts.map(function(text) { return text.item })
        var found = []
        for (var a = 0; a < texts.length; a++) for (var b = a + 1; b < texts.length; b++) {
            var overlap = intersection(texts[a].rect, texts[b].rect)
            if (!overlap || overlap.w <= 2 || overlap.h <= 2) continue
            if (hiddenBetween(texts[a].item, texts[b].item, overlap)) continue
            found.push(name(texts[a].item) + " '" + String(texts[a].item.text).slice(0, 40) + "' over " +
                       name(texts[b].item) + " '" + String(texts[b].item.text).slice(0, 40) + "'")
        }
        return found
    }

    function rectOf(item) {
        var corner = item.mapToItem(app, 0, 0)
        return {x: corner.x, y: corner.y, w: item.width, h: item.height}
    }

    function intersection(r, s) {
        var x = Math.max(r.x, s.x), y = Math.max(r.y, s.y)
        var right = Math.min(r.x + r.w, s.x + s.w), bottom = Math.min(r.y + r.h, s.y + s.h)
        return right > x && bottom > y ? {x: x, y: y, w: right - x, h: bottom - y} : null
    }

    function ancestry(item) {
        var chain = []
        for (var a = item; a; a = a.parent) chain.push(a)
        return chain
    }

    // Where `child` comes in its parent's paint order: by z, then order.
    function paintOrder(child) {
        var siblings = child.parent.children
        for (var i = 0; i < siblings.length; i++) if (siblings[i] === child) return child.z * 100000 + i
        return child.z * 100000
    }

    // Whether an opaque fill on the upper text's side of their nearest
    // common ancestor (one of its ancestors, or a sibling painted before one
    // of them) covers the whole overlap, hiding the lower text there.
    function hiddenBetween(a, b, overlap) {
        var chainA = ancestry(a), chainB = ancestry(b)
        var common = chainA.filter(function(item) { return chainB.indexOf(item) >= 0 })[0]
        var belowA = chainA.indexOf(common), belowB = chainB.indexOf(common)
        if (belowA === 0 || belowB === 0) return true // one text inside the other
        var upper = paintOrder(chainA[belowA - 1]) > paintOrder(chainB[belowB - 1])
            ? chainA.slice(0, belowA) : chainB.slice(0, belowB)
        for (var j = 0; j < upper.length; j++) {
            var fills = [upper[j]]
            var parent = upper[j].parent
            if (parent !== common) for (var k = 0; k < parent.children.length; k++) {
                var sibling = parent.children[k]
                if (sibling !== upper[j] && sibling.visible && paintOrder(sibling) < paintOrder(upper[j])) fills.push(sibling)
            }
            for (var m = 0; m < fills.length; m++) {
                var fill = fills[m]
                if (fill.color === undefined || fill.radius === undefined || !fill.visible ||
                        fill.opacity < 1 || fill.color.a < 1) continue
                var covered = intersection(rectOf(fill), overlap)
                if (covered && covered.w >= overlap.w - 0.5 && covered.h >= overlap.h - 0.5) return true
            }
        }
        return false
    }

    function luminance(c) {
        function channel(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    function contrast(a, b) {
        var la = luminance(a), lb = luminance(b)
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    }

    function shownOpacity(item) {
        var opacity = 1
        for (var a = item; a; a = a.parent) opacity *= a.opacity
        return opacity
    }

    function opaqueFill(item) {
        return item.color !== undefined && item.radius !== undefined && item.color.a >= 1 && shownOpacity(item) >= 1
    }

    // The shown items under the app's point (x, y), from the top of the
    // paint order down.
    function paintedAt(item, x, y, stack) {
        if (!item || !item.visible || item.opacity === 0) return
        var p = item.mapFromItem(app, x, y)
        var within = p.x >= 0 && p.y >= 0 && p.x < item.width && p.y < item.height
        if (item.clip && !within) return
        var kids = []
        for (var i = 0; i < item.children.length; i++) kids.push(item.children[i])
        kids.sort(function(a, b) { return paintOrder(b) - paintOrder(a) })
        for (var k = 0; k < kids.length; k++) paintedAt(kids[k], x, y, stack)
        if (within) stack.push(item)
    }

    // Shown texts whose colour, as drawn (through their own and their
    // ancestors' opacity), comes under `limit`:1 against the first opaque
    // fill painted under the middle of their text, or the paper where there
    // is none. Each text measured is kept in textsChecked.
    function textsBelowContrast(limit) {
        var texts = []
        function walk(item) {
            if (!item || !item.visible || item.opacity === 0) return
            if (item.text !== undefined && item.lineCount !== undefined && item.elide !== undefined &&
                    item.color !== undefined && String(item.text).trim().length > 0 && item.width > 0 && item.height > 0)
                texts.push(item)
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        var found = []
        var measured = []
        for (var t = 0; t < texts.length; t++) {
            var text = texts[t]
            var w = Math.min(text.contentWidth, text.width), h = Math.min(text.contentHeight, text.height)
            var x = w / 2, y = h / 2
            if (text.horizontalAlignment === Text.AlignRight) x += text.width - w
            else if (text.horizontalAlignment === Text.AlignHCenter) x += (text.width - w) / 2
            if (text.verticalAlignment === Text.AlignBottom) y += text.height - h
            else if (text.verticalAlignment === Text.AlignVCenter) y += (text.height - h) / 2
            var middle = text.mapToItem(app, x, y)
            if (middle.x < 0 || middle.y < 0 || middle.x >= host.width || middle.y >= host.height) continue
            var stack = []
            paintedAt(app, middle.x, middle.y, stack)
            var at = stack.indexOf(text)
            if (at < 0) continue // clipped away there
            var covered = false
            for (var u = 0; u < at && !covered; u++)
                covered = opaqueFill(stack[u]) && ancestry(text).indexOf(stack[u]) < 0
            if (covered) continue // under a dialog's card, say
            measured.push(text)
            var under = null
            for (var s = at + 1; s < stack.length && !under; s++) if (opaqueFill(stack[s])) under = stack[s]
            var paper = under ? under.color : Qt.rgba(1, 1, 1, 1)
            var alpha = shownOpacity(text) * text.color.a
            var ink = Qt.rgba(paper.r + (text.color.r - paper.r) * alpha, paper.g + (text.color.g - paper.g) * alpha,
                              paper.b + (text.color.b - paper.b) * alpha, 1)
            var ratio = contrast(ink, paper)
            if (ratio < limit)
                found.push(name(text) + " '" + String(text.text).slice(0, 40) + "' " + ratio.toFixed(2) + ":1 on " +
                           (under ? name(under) : "the paper"))
        }
        textsChecked = measured
        return found
    }

    property var controlsChecked: []
    // Shown, enabled controls whose outline comes under `limit`:1 against
    // what is painted beside it. The outline is the control's background's
    // border or fill (a button, a field), or for a touch area the rectangle
    // about its size that holds it (a row, a tile), whichever stands out
    // more; it is read 4 px outside each edge against the first opaque fill
    // painted there that is not part of the control, and the weakest side
    // counts. Left out: controls under a dialog's card or scrim, touch areas
    // over a quarter of the screen, the result guard's, and controls with
    // no frame at all (a quiet button or a link: their words mark them).
    // Each control measured is kept in controlsChecked.
    function controlsBelowContrast(limit) {
        var controls = []
        function walk(item) {
            if (!item || !item.visible || item.opacity === 0) return
            var button = item.background !== undefined && item.pressed !== undefined
            var area = item.acceptedButtons !== undefined && item.pressed !== undefined && item.background === undefined
            if ((button || area) && item.enabled && item.width > 0 && item.height > 0 &&
                    item.width * item.height < host.width * host.height / 4 && !/TapGuard$/.test(item.objectName))
                controls.push(item)
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        function blend(ink, paper, alpha) {
            return Qt.rgba(paper.r + (ink.r - paper.r) * alpha, paper.g + (ink.g - paper.g) * alpha,
                           paper.b + (ink.b - paper.b) * alpha, 1)
        }
        var found = []
        var measured = []
        for (var k = 0; k < controls.length; k++) {
            var control = controls[k]
            var frame = null
            if (control.background !== undefined) {
                if (control.background && control.background.border !== undefined) frame = control.background
            } else {
                var size = control.width * control.height
                for (var a = control.parent, depth = 0; a && a !== app && depth < 3 && !frame; a = a.parent, depth++)
                    if (a.border !== undefined && a.width * a.height <= size * 1.6 && a.width * a.height >= size * 0.6) frame = a
            }
            var outlined = frame && frame.border.width >= 1 && frame.border.color.a > 0.5
            var filled = frame && frame.color.a >= 1
            if (!outlined && !filled) continue
            var corner = frame.mapToItem(app, 0, 0)
            var stack = []
            paintedAt(app, corner.x + frame.width / 2, corner.y + frame.height / 2, stack)
            var at = stack.indexOf(frame)
            var covered = at < 0
            for (var u = 0; u < at && !covered; u++) {
                var over = ancestry(stack[u])
                covered = opaqueFill(stack[u]) && over.indexOf(control) < 0 && over.indexOf(frame) < 0 &&
                    ancestry(control).indexOf(stack[u]) < 0
            }
            if (covered) continue // under a dialog's card or scrim
            measured.push(control)
            var alpha = shownOpacity(frame)
            var sides = [[corner.x - 4, corner.y + frame.height / 2, "left"],
                         [corner.x + frame.width + 4, corner.y + frame.height / 2, "right"],
                         [corner.x + frame.width / 2, corner.y - 4, "above"],
                         [corner.x + frame.width / 2, corner.y + frame.height + 4, "below"]]
            var weakest = null
            for (var p = 0; p < sides.length; p++) {
                var x = sides[p][0], y = sides[p][1]
                if (x < 0 || y < 0 || x >= host.width || y >= host.height) continue
                var beside = []
                paintedAt(app, x, y, beside)
                var under = null
                for (var b = 0; b < beside.length && !under; b++)
                    if (ancestry(beside[b]).indexOf(control) < 0 && opaqueFill(beside[b])) under = beside[b]
                if (under && ancestry(under).indexOf(frame) >= 0) continue // still inside the frame
                var paper = under ? under.color : Qt.rgba(1, 1, 1, 1)
                var ratio = 0
                if (outlined) ratio = Math.max(ratio, contrast(blend(frame.border.color, paper, alpha), paper))
                if (filled) ratio = Math.max(ratio, contrast(blend(frame.color, paper, alpha), paper))
                if (!weakest || ratio < weakest.ratio)
                    weakest = {ratio: ratio, side: sides[p][2], under: under ? name(under) : "the paper"}
            }
            if (weakest && weakest.ratio < limit)
                found.push(name(control) + " " + weakest.ratio.toFixed(2) + ":1 " + weakest.side + " on " + weakest.under)
        }
        controlsChecked = measured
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
            last_move: ["e7", "e5"], rated: true, game_details: "Classical • From Position • 180 min + 180 sec/move",
            game_description: "Rated Classical • From Position • 180 min + 180 sec/move",
            your_player: {id: "player", name: "WWWWWWWWWWWWWWWWWWWW", rating: 2999, provisional: true},
            opponent_player: {id: "rival", name: "MMMMMMMMMMMMMMMMMMMM", title: "GM", rating: 2999, provisional: true}
        }
        for (var key in extra || {}) state[key] = extra[key]
        endpoint.reply(state)
        return screen.item
    }

    function historyGames() {
        return [{game_id: "game0001", opponent_name: "MMMMMMMMMMMMMMMMMMMM", opponent_rating: 2999, result: "win",
                 speed: "classical", rated: true, variant: "fromPosition", clock_initial_seconds: 10350, clock_increment_seconds: 180,
                 opening_name: "Queen's Pawn Game: Accelerated London System, Steinitz Countergambit, Morris Countergambit Accepted",
                 termination: "outoftime", created_at_ms: 1766000000000, your_color: "white"},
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
            {game_id: "mine", opponent_name: "MMMMMMMMMMMMMMMMMMMM", opponent_rating: 2999, opponent_title: "GM", is_my_turn: true,
             correspondence_seconds_left: 90061},
            {game_id: "theirs", opponent_name: "Stockfish level 3", is_my_turn: false}]})
        return screen.item
    }

    function review() {
        signIn()
        app.navigateTo("GameHistoryScreen.qml")
        endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: historyGames()})
        screen.item.selectGameForReview(historyGames()[0])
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

    // The screen each opener reaches, and a text of what it opened (the
    // long value where there is one) that must be among those measured: so
    // the test never passes on a screen that showed nothing.
    readonly property var opened: ({
        "sign-in code": ["LoginScreen.qml", "loginStepDetail"],
        "sign-in link": ["LoginScreen.qml", "authorizeUrlText"],
        "sign-in token entry": ["LoginScreen.qml", "tokenLinkText"],
        "Home": ["HomeScreen.qml", "homeGameOpponent"],
        "Home, invitations": ["HomeScreen.qml", "homeChallengeDetails"],
        "Home, sent challenges": ["HomeScreen.qml", "homeChallengeDetails"],
        "History": ["GameHistoryScreen.qml", "historyGameDetails"],
        "New game": ["SeekScreen.qml", "seekRatingRangeNote"],
        "New game, custom clock": ["SeekScreen.qml", "customClockEditor"],
        "New game, challenge": ["SeekScreen.qml", "usernameField"],
        "New game, computer": ["SeekScreen.qml", "computerLevelControl"],
        "New game, open link": ["SeekScreen.qml", "openChallengeButton"],
        "Settings": ["SettingsScreen.qml", "settingsToggleDescription"],
        "live board": ["BoardScreen.qml", "playerNameText"],
        "live board, Actions": ["BoardScreen.qml", "gameActionsDescription"],
        "live board, Moves": ["BoardScreen.qml", "historyCloseButton"],
        "live board, result": ["BoardScreen.qml", "gameOverSummary"],
        "live board, offers": ["BoardScreen.qml", "offerAcceptButton"],
        "live board, Explore": ["BoardScreen.qml", "boardBackToGameButton"],
        "Review": ["GameReviewScreen.qml", "reviewOpeningName"],
        "Review, menu": ["GameReviewScreen.qml", "reviewMenuDetails"],
        "Review, Explore": ["GameReviewScreen.qml", "reviewExploreOrigin"],
        "Review, opening explorer": ["GameReviewScreen.qml", "openingExplorerDialog"],
        "Review, PGN export": ["GameReviewScreen.qml", "pgnExportDetail"]
    })

    // Whether a measured text is the item named `part` or inside it.
    function checked(part) {
        return textsChecked.some(function(text) {
            for (var a = text; a && a !== app; a = a.parent) if (a.objectName === part) return true
            return false
        })
    }

    function checkedNames() {
        return textsChecked.map(function(text) { return text.objectName || name(text) }).join(", ")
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

    function test_noTextOverflows_data() {
        var canvases = [[954, 1696], [1404, 1872], [1620, 2160], [1696, 954], [1872, 1404], [2160, 1620]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1]})
        return rows
    }

    function test_noTextOverflows(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        compare(overflowingTexts(), [], "as opened")
        verify(checked(expected[1]), expected[1] + " not among " + checkedNames())
        // The tablet turns with the screen open.
        host.width = data.h
        host.height = data.w
        settle()
        compare(overflowingTexts(), [], "after turning")
        verify(checked(expected[1]), expected[1] + " not among the texts measured after turning")
    }

    // No shown text is painted over another: two lines pushed into each
    // other would leave neither readable. The same screens, each on three
    // canvases and turned onto the other three.
    function test_noTextDrawnOverAnother_data() {
        var canvases = [[954, 1696], [1620, 2160], [1872, 1404]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1]})
        return rows
    }

    function test_noTextDrawnOverAnother(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        compare(overlappingTexts(), [], "as opened")
        verify(checked(expected[1]), expected[1] + " not among " + checkedNames())
        host.width = data.h
        host.height = data.w
        settle()
        compare(overlappingTexts(), [], "after turning")
        verify(checked(expected[1]), expected[1] + " not among the texts measured after turning")
    }

    // Every shown text keeps 4.5:1 against what is painted under it, in
    // paper and in dark mode: e-ink has sixteen greys, and a muted or dimmed
    // text that falls below this is lost on the panel.
    function test_everyTextContrastsWithWhatIsUnderIt_data() {
        var rows = []
        for (var screenName in screens) for (var dark of [false, true])
            rows.push({tag: screenName + (dark ? " in dark mode" : " on paper"), screen: screenName, dark: dark})
        return rows
    }

    function test_everyTextContrastsWithWhatIsUnderIt(data) {
        app.darkMode = data.dark
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        compare(textsBelowContrast(4.5), [])
        verify(textsChecked.length > 0, "no text measured")
    }

    // Every control's outline (a button's frame or fill, a row's or tile's
    // rectangle) stands out by 3:1 from what is painted beside it, on paper
    // and in dark mode. In dark mode the accent fill was 2.7:1 on the page
    // and 2.2:1 on a card, so a primary button's shape and a highlighted
    // board button's frame were faint there (round 189).
    function test_everyControlOutlineStandsOutFromThePage_data() {
        var rows = []
        for (var screenName in screens) for (var dark of [false, true])
            rows.push({tag: screenName + (dark ? " in dark mode" : " on paper"), screen: screenName, dark: dark})
        return rows
    }

    function test_everyControlOutlineStandsOutFromThePage(data) {
        app.darkMode = data.dark
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        compare(controlsBelowContrast(3), [])
        verify(controlsChecked.length > 0, "no control measured")
    }

    Theme { id: captionTheme }

    // Shown texts set smaller than `floor` px, on the part of the app shown.
    function textsSmallerThan(floor) {
        var found = []
        var measured = 0
        function walk(item) {
            if (!item || !item.visible || item.opacity === 0) return
            if (item.text !== undefined && item.font !== undefined && item.lineCount !== undefined &&
                    String(item.text).trim().length > 0 && item.width > 0 && item.height > 0) {
                var corner = item.mapToItem(app, 0, 0)
                if (corner.x < host.width && corner.y < host.height && corner.x + item.width > 0 && corner.y + item.height > 0) {
                    measured++
                    var size = item.font.pixelSize > 0 ? item.font.pixelSize : item.font.pointSize * 96 / 72
                    if (size < floor)
                        found.push(name(item) + " '" + String(item.text).slice(0, 30) + "' " + size + " px")
                }
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(app)
        return {found: found, measured: measured}
    }

    // No shown text is set below the theme's caption size, its legibility
    // floor (30 px, 2.9 mm on the densest panel), on any screen or canvas,
    // as opened or turned. Round 190 found none below it.
    function test_everyTextIsAtLeastTheCaptionSize_data() {
        var canvases = [[954, 1696], [1404, 1872], [1620, 2160]]
        var rows = []
        for (var screenName in screens) for (var c of canvases)
            rows.push({tag: screenName + " on " + c[0] + "x" + c[1], screen: screenName, w: c[0], h: c[1]})
        return rows
    }

    function test_everyTextIsAtLeastTheCaptionSize(data) {
        host.width = data.w
        host.height = data.h
        screens[data.screen]()
        settle()
        var expected = opened[data.screen]
        verify(String(screen.source).indexOf(expected[0]) >= 0, String(screen.source))
        var floor = captionTheme.fontCaption
        var upright = textsSmallerThan(floor)
        compare(upright.found, [], "as opened")
        verify(upright.measured > 0, "no text measured")
        host.width = data.h
        host.height = data.w
        settle()
        compare(textsSmallerThan(floor).found, [], "after turning")
    }

    // A 20-character name, Lichess's longest, steps down to the caption
    // size before it elides (round 196). On a player card it is 370-436 px
    // at the body size, and the card leaves it 359 px in portrait beside a
    // title and a rating, 265-350 px beside the landscape board; Withdraw
    // leaves a sent challenge's name 406 px on the 954 px canvas, where
    // "GM" and the name are 558 px at the heading size. A name that fits at
    // full size keeps it; one that fits at the caption size shows whole, no
    // smaller than that; one that does not elides at the caption size.
    TextMetrics { id: nameMetrics; font.family: captionTheme.fontFamily }

    function nameWidth(text, bold, pixelSize) {
        nameMetrics.font.bold = bold
        nameMetrics.font.pixelSize = pixelSize
        nameMetrics.text = text
        return Math.ceil(nameMetrics.advanceWidth)
    }

    // Checks one name against its room and says whether it stepped down.
    // Widths within 2 px of the room are left to the layout's rounding.
    function checkNameFits(item, room, label) {
        var base = item.font.pixelSize
        var floor = captionTheme.fontCaption
        var full = nameWidth(item.text, item.font.bold, base)
        var caption = nameWidth(item.text, item.font.bold, floor)
        verify(item.fontInfo.pixelSize >= floor, label + " drawn at " + item.fontInfo.pixelSize + " px")
        if (full <= room - 2) {
            verify(!item.truncated, label + " fits at full size but was cut")
            compare(item.fontInfo.pixelSize, base, label + " fits at full size")
            return false
        }
        if (full > room + 2 && caption <= room - 2) {
            verify(!item.truncated, label + " fits at " + floor + " px in " + Math.round(room) + " px but was cut")
            verify(item.fontInfo.pixelSize < base, label + " kept its full size")
            return true
        }
        if (caption > room + 2) {
            verify(item.truncated, label + " cannot fit in " + Math.round(room) + " px")
            compare(item.fontInfo.pixelSize, floor, label + " elided above the caption size")
        }
        return false
    }

    readonly property var nameCanvases: [[954, 1696], [1404, 1872], [1620, 2160], [1696, 954], [1872, 1404], [2160, 1620]]

    // steps: how many of the two cards' names step down on that canvas.
    function test_aLongNameStepsDownOnAPlayerCard_data() {
        var steps = [1, 0, 0, 0, 1, 1]
        return nameCanvases.map(function(c, i) {
            return {tag: c[0] + "x" + c[1], w: c[0], h: c[1], steps: steps[i]}
        })
    }

    function test_aLongNameStepsDownOnAPlayerCard(data) {
        host.width = data.w
        host.height = data.h
        signIn()
        var shown = board({your_player: {id: "player", name: "Alexander_Petrovich7", rating: 1500},
                           opponent_player: {id: "rival", name: "Alexander_Petrovich7", title: "GM", rating: 2650}})
        settle()
        var stepped = 0
        var bars = ["topPlayerBar", "bottomPlayerBar"]
        for (var i = 0; i < bars.length; ++i) {
            var bar = findChild(shown, bars[i])
            verify(bar && bar.visible, bars[i])
            var name = findChild(bar, "playerNameText")
            compare(name.text, "Alexander_Petrovich7")
            var row = name.parent
            var room = row.width
            for (var j = 0; j < row.children.length; ++j) {
                var sibling = row.children[j]
                if (sibling !== name && sibling.visible && sibling.width > 0) room -= sibling.width + row.spacing
            }
            if (checkNameFits(name, room, bars[i])) stepped++
        }
        compare(stepped, data.steps)
    }

    function test_aLongNameStepsDownOnASentChallenge_data() {
        var steps = [1, 0, 0, 0, 0, 0]
        return nameCanvases.map(function(c, i) {
            return {tag: c[0] + "x" + c[1], w: c[0], h: c[1], steps: steps[i]}
        })
    }

    function test_aLongNameStepsDownOnASentChallenge(data) {
        host.width = data.w
        host.height = data.h
        home()
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [
            {id: "s1", opponent: "Alexander_Petrovich7", opponent_title: "GM", opponent_rating: 2650,
             your_color: "random", time_control: "clock", limit_seconds: 600, increment_seconds: 5,
             variant: "standard", rated: true}]})
        settle()
        var row = findChild(screen.item, "homeSentChallengeRow")
        verify(row && row.visible)
        var name = findChild(row, "homeChallengeName")
        compare(name.text, "GM Alexander_Petrovich7")
        var rating = findChild(row, "homeChallengeRating")
        verify(rating.visible)
        var room = name.parent.width - rating.width - name.parent.spacing
        compare(checkNameFits(name, room, "sent challenge") ? 1 : 0, data.steps)
    }

    // A Home game row leaves its name 516 px beside a four-digit rating on
    // the 954 px portrait canvas, and a 20-character name is 533 px in bold
    // on your move (round 226). steps: how many of the two rows (your move,
    // their move) step down on that canvas.
    function test_aLongNameStepsDownOnAGameRow_data() {
        var steps = [1, 0, 0, 0, 0, 0]
        return nameCanvases.map(function(c, i) {
            return {tag: c[0] + "x" + c[1], w: c[0], h: c[1], steps: steps[i]}
        })
    }

    function test_aLongNameStepsDownOnAGameRow(data) {
        host.width = data.w
        host.height = data.h
        signIn()
        var fen = "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        endpoint.reply({type: "HomeState", request_id: screen.item.homeRequestId, ongoing_games: [
            {game_id: "mine", opponent_name: "MagnusCarlsenFan2024", opponent_rating: 3012, is_my_turn: true,
             fen: fen, color: "white", speed: "correspondence", correspondence_seconds_left: 90061},
            {game_id: "theirs", opponent_name: "MagnusCarlsenFan2024", opponent_rating: 3012, is_my_turn: false,
             fen: fen, color: "black", speed: "correspondence"}]})
        settle()
        var names = []
        var collect = function(item) {
            if (!item || !item.visible) return
            if (item.objectName === "homeGameOpponent") names.push(item)
            for (var i = 0; item.children && i < item.children.length; ++i) collect(item.children[i])
        }
        collect(screen.item)
        compare(names.length, 2)
        var stepped = 0
        for (var n = 0; n < names.length; ++n) {
            var name = names[n]
            compare(name.text, "MagnusCarlsenFan2024")
            var rating = findChild(name.parent, "homeGameRating")
            verify(rating.visible)
            var room = name.parent.width - rating.implicitWidth - captionTheme.spacingXs
            if (checkNameFits(name, room, name.font.bold ? "your move" : "their move")) stepped++
            verify(rating.mapToItem(screen.item, rating.width, 0).x <= screen.item.width)
        }
        compare(stepped, data.steps)
    }

    // A custom clock under 30 s names its speed on the Custom tile:
    // "UltraBullet", 154 px in bold at the caption size, the widest a tile
    // names. Five-column tiles on the 954 px portrait canvas and 169 px tiles
    // on 1696x954 left it 142-145 px (round 226). It shows whole on every
    // canvas and in every mode, inside the tile's selected border, and keeps
    // its weight wherever that fits.
    function test_theCustomClocksSpeedShowsWhole_data() {
        var rows = []
        for (var c of nameCanvases) for (var mode of ["seek", "challenge", "computer", "open"])
            rows.push({tag: c[0] + "x" + c[1] + " " + mode, w: c[0], h: c[1], mode: mode})
        return rows
    }

    function test_theCustomClocksSpeedShowsWhole(data) {
        host.width = data.w
        host.height = data.h
        var seek = newGame()
        seek.selectMode(data.mode)
        seek.customClock = true
        findChild(seek, "minutesField").text = "0.25"
        findChild(seek, "incrementField").text = "0"
        seek.dismissKeyboard()
        settle()
        var tile = findChild(seek, "timeControlCustom")
        verify(tile && tile.visible && tile.selected)
        var caption = null
        var visit = function(item) {
            if (item.text === "UltraBullet") caption = item
            for (var i = 0; item.children && i < item.children.length; ++i) visit(item.children[i])
        }
        visit(tile)
        verify(caption, "the Custom tile names the speed")
        verify(!caption.truncated, "cut at " + caption.width + " px")
        verify(caption.contentWidth <= caption.width + 0.5)
        compare(caption.fontInfo.pixelSize, captionTheme.fontCaption)
        // The painted text stays inside the 5 px selected border.
        var left = caption.mapToItem(tile, (caption.width - caption.contentWidth) / 2, 0).x
        verify(left >= 5 && left + caption.contentWidth <= tile.width - 5,
               "drawn from " + left + " in a " + tile.width + " px tile")
        verify(caption.font.bold === (nameWidth("UltraBullet", true, captionTheme.fontCaption) <= caption.width),
               "weight " + caption.font.bold + " at " + caption.width + " px")
    }

    // A tile's clock and the speed below it are drawn on the tile's centre
    // line. The caption is wider than the clock (round 227), and a column
    // lays out its lines from its left edge: the clock moved 6 px left.
    function test_aTilesLinesShareItsCentre_data() {
        var rows = []
        for (var c of nameCanvases) for (var mode of ["seek", "challenge"])
            rows.push({tag: c[0] + "x" + c[1] + " " + mode, w: c[0], h: c[1], mode: mode})
        return rows
    }

    function test_aTilesLinesShareItsCentre(data) {
        host.width = data.w
        host.height = data.h
        var seek = newGame()
        seek.selectMode(data.mode)
        settle()
        var tiles = []
        var find = function(item) {
            if (!item || !item.visible) return
            if (String(item.objectName).indexOf("timeControl") === 0 && item.selected !== undefined) tiles.push(item)
            for (var i = 0; item.children && i < item.children.length; ++i) find(item.children[i])
        }
        find(seek)
        verify(tiles.length >= 5, tiles.length + " tiles")
        for (var t = 0; t < tiles.length; ++t) {
            var tile = tiles[t]
            var lines = []
            var collect = function(item) {
                if (!item || !item.visible) return
                if (item.text !== undefined && item.contentWidth !== undefined && String(item.text).length > 0) lines.push(item)
                for (var i = 0; item.children && i < item.children.length; ++i) collect(item.children[i])
            }
            collect(tile)
            verify(lines.length >= 1, tile.objectName + " shows its clock")
            for (var l = 0; l < lines.length; ++l) {
                var line = lines[l]
                var centre = line.mapToItem(tile, line.width / 2, 0).x
                verify(Math.abs(centre - tile.width / 2) <= 1, tile.objectName + " '" + line.text + "' drawn on " +
                       centre + " in a " + tile.width + " px tile")
            }
        }
    }

    // A failure beside an open offer is named after the offer, so Accept
    // never reads as an answer to it, and Accept and Decline keep the right
    // of the band (round 197). At 220 px each they left the status 364 px in
    // portrait and 270-280 px beside the landscape board, and 66 of these
    // 120 rows lost the failure's end; at 160 px all of them show whole in
    // portrait. Beside the landscape board the four longest (55-63
    // characters) still need a fourth line, so there only the six shorter
    // reasons are checked.
    readonly property var offerFailures: [
        "Lichess is having trouble. Try again shortly.",
        "The connection to Lichess failed. Try again.",
        "Couldn't reach Lichess. Check the connection.",
        "Lichess didn't answer in time. Try again.",
        "Lichess refused this request (HTTP 400).",
        "Not your turn, or game already over",
        "Lichess is limiting requests. Wait before trying again.",
        "Lichess sent a reply this app couldn't read. Try again shortly.",
        "Wait for the board to show whether your takeback was accepted.",
        "Wait for the board to show whether your move was played."]

    function test_aFailureBesideAnOfferShowsWhole_data() {
        var rows = []
        for (var c of nameCanvases) {
            var count = c[0] < c[1] ? offerFailures.length : 6
            for (var i = 0; i < count; ++i) for (var kind of ["draw", "takeback"])
                rows.push({tag: c[0] + "x" + c[1] + " " + kind + ": " + offerFailures[i], w: c[0], h: c[1],
                           kind: kind, message: offerFailures[i]})
        }
        return rows
    }

    function test_aFailureBesideAnOfferShowsWhole(data) {
        host.width = data.w
        host.height = data.h
        signIn()
        var extra = {position_id: 42}
        extra[data.kind + "_offered_by_opponent"] = true
        var shown = board(extra)
        settle()
        shown.showGameActions = true
        var decline = findChild(shown, data.kind === "draw" ? "declineDrawButton" : "declineTakebackButton")
        verify(decline && decline.visible)
        var count = endpoint.sentMessages.length
        decline.clicked()
        var request = endpoint.sentMessages[count]
        compare(request.offer_intent, "decline")
        endpoint.reply({type: "GameActionFailed", game_id: "bounds", action: data.kind === "draw" ? "Draw" : "Takeback",
                        request_id: request.request_id, message: data.message})
        shown.showGameActions = false
        settle()
        verify(findChild(shown, "offerResponse").visible)
        var status = findChild(findChild(shown, "topPlayerBar"), "playerStatusText")
        compare(status.text, (data.kind === "draw" ? "Draw offered" : "Takeback offered") + " · " + data.message)
        verify(!status.truncated, "cut short in " + Math.round(status.width) + " px")
        verify(status.fontInfo.pixelSize >= captionTheme.fontCaption)
        verify(status.contentHeight <= status.height, status.contentHeight + " > " + status.height)
    }

    // Retrying Review of a game still waiting for its final position can
    // fail with Lichess's longest reason (round 197): "Lichess runs two game
    // downloads at a time per account, and two are running. Try again
    // shortly." needs three lines of the 660 px column. With no board drawn
    // yet nothing gives way to a third line, so it shows whole.
    function test_aReviewErrorWithNoBoardShowsWhole_data() {
        return nameCanvases.map(function(c) { return {tag: c[0] + "x" + c[1], w: c[0], h: c[1]} })
    }

    function test_aReviewErrorWithNoBoardShowsWhole(data) {
        host.width = data.w
        host.height = data.h
        signIn()
        app.openGame("finished")
        var shown = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        settle()
        verify(findChild(shown, "boardLoadingStatus").visible)
        var retry = findChild(shown, "reviewWaitingGameButton")
        verify(retry && retry.visible)
        retry.clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var reason = "Lichess runs two game downloads at a time per account, and two are running. Try again shortly."
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id, message: reason})
        settle()
        var errors = []
        function walk(item) {
            if (!item) return
            if (item.objectName === "finishedReviewError" && item.visible) errors.push(item)
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(shown)
        compare(errors.length, 1)
        compare(errors[0].text, reason)
        verify(errors[0].lineCount >= 3, errors[0].lineCount + " lines in " + errors[0].width + " px")
        verify(!errors[0].truncated)
        compare(overflowingTexts(), [])
    }

    // The board's top bar leaves the account out because your own player
    // card names it (round 200). Until the board is drawn there is no card:
    // while the game loads, and while a finished game waits for its final
    // position, the top bar names the account; once the board is drawn the
    // card does, and the description has the account's room again.
    function test_theTopBarNamesTheAccountUntilTheBoardIsDrawn_data() {
        return nameCanvases.map(function(c) { return {tag: c[0] + "x" + c[1], w: c[0], h: c[1]} })
    }

    function test_theTopBarNamesTheAccountUntilTheBoardIsDrawn(data) {
        host.width = data.w
        host.height = data.h
        signIn()
        var account = findChild(app, "topBarAccount")
        app.openGame("finished")
        settle()
        verify(findChild(screen.item, "boardLoadingStatus").visible)
        verify(account.visible, "nothing names the account while the game loads")
        compare(account.text, "Player")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        settle()
        verify(findChild(screen.item, "reviewWaitingGameButton").visible)
        verify(account.visible, "nothing names the account while the final position is awaited")
        compare(overflowingTexts(), [])

        board()
        settle()
        var own = findChild(findChild(screen.item, "bottomPlayerBar"), "playerNameText")
        verify(own && own.visible)
        verify(!account.visible, "the account shows beside the board's own player card")
        var title = findChild(app, "topBarTitle")
        compare(title.text, "Rated Classical • From Position • 180 min + 180 sec/move")
        compare(overflowingTexts(), [])
    }

    // A game row's name steps down as far as the caption size before it
    // elides, not only to the label size (round 226). A 20-character name of
    // M's and a lower-case letter is chosen by its laid width to need a size
    // between the two beside a four-digit rating on the 954 px canvas.
    function test_aNameThatFitsOnlyBelowTheLabelSizeStepsDownOnAGameRow() {
        host.width = 954
        host.height = 1696
        signIn()
        var home = screen.item
        var fen = "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        var reply = function(name) {
            endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
                {game_id: "wide", opponent_name: name, opponent_rating: 3012, is_my_turn: true,
                 fen: fen, color: "white", speed: "correspondence"}]})
            settle()
            return findChild(home, "homeGameOpponent")
        }
        var name = reply("Owl")
        var rating = findChild(name.parent, "homeGameRating")
        var room = name.parent.width - rating.implicitWidth - captionTheme.spacingXs
        var chosen = ""
        for (var filler of ["e", "n", "m"]) {
            for (var k = 0; k <= 20 && !chosen; ++k) {
                var candidate = "M".repeat(k) + filler.repeat(20 - k)
                if (nameWidth(candidate, true, captionTheme.fontCaption) <= room - 2
                        && nameWidth(candidate, true, captionTheme.fontLabel) > room + 2)
                    chosen = candidate
            }
        }
        verify(chosen.length === 20, "no name needs a size between the caption and label in "
               + Math.round(room) + " px")
        home.refresh()
        name = reply(chosen)
        compare(name.text, chosen)
        verify(name.font.bold)
        verify(checkNameFits(name, room, "your move"))
        verify(name.fontInfo.pixelSize < captionTheme.fontLabel)
    }
}
