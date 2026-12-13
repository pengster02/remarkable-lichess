import QtQuick 2.5
import QtTest 1.2
import "SampleGame.js" as Sample
import "UiAudit.js" as Audit

// Automated UI audit. Boots the real main.qml through the stub AppLoad
// endpoint (like tst_capture.qml), drives each screen/state in light and dark
// mode, pages through paged content, and reports touch-target, text, contrast,
// canvas and overlap problems. It never fails on findings: it prints a report
// (AUDIT| lines) that scripts/ui-audit.sh turns into ui-screenshots/audit.txt,
// audit.json and annotated screenshots. See docs/ui-audit.md.
//
// States are reached through public screen functions, backend messages and
// taps on controls found by their visible label, with property fallbacks, so
// a redesigned screen degrades to "skipped: <reason>" instead of an error.
TestCase {
    id: testCase
    name: "UiAudit"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    // scripts/ui-screenshots.sh runs every tst_*.qml in this directory; the
    // audit only does work when this file or a UiAudit:: function is named.
    readonly property bool requested: {
        var args = Qt.application.arguments.join(" ")
        return args.indexOf("tst_audit") >= 0 || args.indexOf("UiAudit::") >= 0
    }
    property var app: null
    property var endpoint: null
    property var screen: null
    property string outDir: "ui-screenshots/audit"
    property int maxPagesPerPager: 4
    property var store: Audit.newStore()
    property var thresholds: null

    // ------------------------------------------------------------ plumbing

    function settle() {
        wait(60)
    }

    function need(value, what) {
        if (!value) throw new Error("could not reach " + what)
        return value
    }

    function readTheme(root) {
        var out = {touchTarget: 96, fontSmall: 30, largeText: 44, boldLargeText: 34,
                   source: "built-in defaults (no Theme instance found)"}
        var data = root.data
        for (var i = 0; i < data.length; ++i) {
            var o = data[i]
            if (o && o.touchTarget !== undefined && o.fontSmall !== undefined) {
                out.touchTarget = o.touchTarget
                out.fontSmall = o.fontSmall
                out.source = "main.qml Theme instance"
                break
            }
        }
        return out
    }

    function boot(dark) {
        teardown()
        var component = Qt.createComponent("../ui/main.qml")
        if (component.status !== Component.Ready) throw new Error(component.errorString())
        app = component.createObject(testCase)
        need(app, "main.qml")
        endpoint = need(findChild(app, "testAppLoadEndpoint"), "the stub AppLoad endpoint")
        screen = findChild(app, "screenLoader")
        if (!screen) {
            for (var i = 0; i < app.children.length && !screen; ++i)
                if (String(app.children[i]).indexOf("Loader") === 0) screen = app.children[i]
        }
        need(screen, "the screen Loader")
        if (dark) app.darkMode = true
        if (!thresholds) thresholds = readTheme(app)
    }

    function teardown() {
        if (app) {
            app.destroy()
            app = null
            wait(0)
        }
    }

    function online() {
        endpoint.reply({type: "ConnectivityState", online: true, wifi_connected: true})
    }

    // Like the app: sign-in lands on Home, whose HomeState reply is what
    // marks the account online in the top bar.
    function signIn() {
        online()
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
        settle()
        try { fillHome() } catch (e) { /* Home changed shape; the bar may read Connecting */ }
    }

    function lastRequest(type) {
        var sent = endpoint.sentMessages
        for (var i = sent.length - 1; i >= 0; --i) {
            if (sent[i].type === type) return sent[i]
        }
        return null
    }

    function navigate(file) {
        need(typeof app.navigateTo === "function", "main.qml navigateTo()")
        app.navigateTo(file)
        settle()
        return need(screen.item, file)
    }

    // Tap the visible, reachable control whose label matches. Real input, so
    // it honours overlays exactly like a finger would.
    function tapControl(pattern) {
        var nodes = Audit.collect(app)
        var canvasArea = app.width * app.height
        for (var i = nodes.length - 1; i >= 0; --i) {
            var n = nodes[i]
            if (!n.acceptor || Audit.area(n.vis) <= 0) continue
            if (Audit.touchBlocked(nodes, n, canvasArea) || Audit.visuallyCovered(nodes, n)) continue
            var label = Audit.labelFor(nodes, n)
            if (label && pattern.test(label)) {
                var c = Audit.center(n.vis)
                var local = n.item.mapFromItem(app, c.x, c.y)
                mouseClick(n.item, local.x, local.y)
                settle()
                return true
            }
        }
        return false
    }

    function setIfPresent(target, prop, value) {
        if (target && target[prop] !== undefined) {
            target[prop] = value
            settle()
            return true
        }
        return false
    }

    function slug(s) {
        return s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "")
    }

    // ------------------------------------------------------------ auditing

    // Short pagers (settings, forms) are audited page by page; long uniform
    // ones (move lists) only at their first and last page.
    function pagesToVisit(count, start) {
        var pages = []
        if (count <= maxPagesPerPager) {
            for (var p = 1; p <= count; ++p) pages.push(p)
        } else {
            pages = [1, count]
        }
        return pages.filter(function(page) { return page !== start })
    }

    function goToPage(pager, page) {
        var guard = 0
        while (pager.currentPage > page && guard++ < 60) { pager.pageUp(); wait(0) }
        while (pager.currentPage < page && guard++ < 120) { pager.pageDown(); wait(0) }
        return pager.currentPage === page
    }

    function auditPage(screenName, id) {
        settle()
        var image = grabImage(app)
        image.save(outDir + "/" + id + ".png")   // returns undefined on Qt 6.4; not checked
        var nodes = Audit.collect(app)
        var result = Audit.analyze(nodes, image, {
            touchTarget: thresholds.touchTarget, fontSmall: thresholds.fontSmall,
            largeText: thresholds.largeText, boldLargeText: thresholds.boldLargeText,
            canvasW: app.width, canvasH: app.height
        })
        Audit.merge(store, screenName, id, result)
        store.states.push({id: id, screen: screenName, findings: result.findings.length,
                           texts: result.stats.texts, targets: result.stats.interactive,
                           ink: Audit.inkMetrics(image, 8)})
    }

    // Audits the state as shown, then the other pages of the topmost pager.
    function auditAllPages(screenName, baseId) {
        settle()
        var pagers = Audit.pagerNodes(Audit.collect(app), app.width * app.height)
        if (!pagers.length) {
            auditPage(screenName, baseId)
            return
        }
        var pagerNode = pagers[pagers.length - 1]
        var pager = pagerNode.item
        var count = pager.pageCount
        var start = pager.currentPage
        var seen = {}
        function visit(page) {
            var id = baseId + "-p" + page + "of" + count
            auditPage(screenName, id)
            if (pager.contentY !== undefined) {
                var h = pager.visiblePageHeight !== undefined ? pager.visiblePageHeight
                    : pager.pageHeight !== undefined ? pager.pageHeight : pagerNode.vis.h
                seen[page] = {y: pager.contentY, h: h, id: id}
            }
        }
        visit(start)
        var pages = pagesToVisit(count, start)
        for (var i = 0; i < pages.length; ++i) {
            if (!goToPage(pager, pages[i])) break
            visit(pages[i])
        }
        Audit.mergePaging(store, screenName, seen, pagerNode, thresholds.touchTarget)
    }

    function runState(screenName, variant, dark, setup) {
        var id = slug(screenName) + (variant ? "-" + slug(variant) : "") + (dark ? "-dark" : "-light")
        if (store.screens.indexOf(screenName) < 0) store.screens.push(screenName)
        try {
            boot(dark)
            setup()
            auditAllPages(screenName, id)
        } catch (e) {
            var reason = String(e && e.message ? e.message : e)
            store.skipped.push({id: id, reason: reason})
            console.warn("AUDIT skipped " + id + ": " + reason)
        }
        teardown()
    }

    // --------------------------------------------------------- sample data

    function fakeQrRows(size) {
        var rows = []
        var seed = 7
        function finder(x, y) {
            var corners = [[0, 0], [size - 7, 0], [0, size - 7]]
            for (var i = 0; i < corners.length; ++i) {
                var dx = x - corners[i][0], dy = y - corners[i][1]
                if (dx >= 0 && dx < 7 && dy >= 0 && dy < 7) {
                    var ring = Math.min(dx, dy, 6 - dx, 6 - dy)
                    return ring === 1 ? "0" : "1"
                }
            }
            return null
        }
        for (var y = 0; y < size; ++y) {
            var row = ""
            for (var x = 0; x < size; ++x) {
                var f = finder(x, y)
                seed = (seed * 1103515245 + 12345) % 2147483648
                row += f !== null ? f : (seed % 7 < 3 ? "1" : "0")
            }
            rows.push(row)
        }
        return rows
    }

    function fillHome(games) {
        var home = need(screen.item, "Home")
        var request = home.homeRequestId || (lastRequest("RequestHome") || {}).request_id || 0
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: games !== undefined ? games : [
                            {game_id: "g1", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
                             speed: "rapid", clock_seconds_left: 462, clock_running: true, color: "white",
                             fen: "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R", last_move: "a7a6"},
                            {game_id: "g2", opponent_name: "Stockfish level 3", is_my_turn: false,
                             speed: "classical", color: "black", last_move: "b1c3",
                             fen: "rnbqkb1r/pppp1ppp/4pn2/8/2PP4/2N5/PP2PPPP/R1BQKBNR"},
                            {game_id: "g3", opponent_name: "corr_player", opponent_rating: 1890, is_my_turn: true,
                             correspondence_seconds_left: 86400 * 2 + 3600, speed: "correspondence", color: "white",
                             fen: "8/5pk1/6p1/3R4/8/6P1/5PK1/3r4", last_move: "d8d1"}
                        ]})
        var ratings = home.ratingsRequestId || (lastRequest("RequestHomeRatings") || {}).request_id || request
        endpoint.reply({type: "HomeRatings", request_id: ratings,
                        ratings: [{speed: "bullet", rating: 2104}, {speed: "blitz", rating: 2220},
                                  {speed: "rapid", rating: 2284}, {speed: "classical", rating: 2150},
                                  {speed: "correspondence", rating: 1990}]})
        settle()
    }

    function liveBoardState(extra) {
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

    function openLive(extra) {
        need(typeof app.openGame === "function", "main.qml openGame()")
        app.openGame("live1")
        endpoint.reply(liveBoardState(extra))
        settle()
        return need(screen.item, "the live board")
    }

    function historyGames() {
        var now = 1785000000000
        return [
            {game_id: "h1", opponent_name: "MagnusFan", opponent_rating: 2241, your_color: "white",
             result: "win", termination: "Checkmate", rating_diff: 7, rated: true, speed: "blitz",
             clock_initial_seconds: 180, clock_increment_seconds: 2,
             opening_name: "Ruy Lopez: Closed", created_at_ms: now - 3600000, review_supported: true},
            {game_id: "h2", opponent_name: "Stockfish level 3", your_color: "black",
             result: "loss", termination: "Resignation", rated: false, speed: "rapid",
             clock_initial_seconds: 600, clock_increment_seconds: 5,
             opening_name: "Sicilian Defense: Najdorf", created_at_ms: now - 86400000, review_supported: true},
            {game_id: "h3", opponent_name: "a_very_long_username_indeed", opponent_rating: 1988, your_color: "white",
             result: "draw", termination: "Stalemate", rating_diff: -1, rated: true, speed: "classical",
             clock_initial_seconds: 1800, clock_increment_seconds: 0,
             opening_name: "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation",
             created_at_ms: now - 86400000 * 3, review_supported: true,
             your_analysis: {inaccuracy: 2, mistake: 1, blunder: 0, acpl: 31}},
            {game_id: "h4", opponent_name: "zh_lover", opponent_rating: 2010, your_color: "black",
             result: "win", termination: "Time forfeit", rating_diff: 6, rated: true, speed: "bullet",
             clock_initial_seconds: 30, clock_increment_seconds: 0,
             variant: "crazyhouse", review_supported: false, created_at_ms: now - 86400000 * 9},
            {game_id: "h5", opponent_name: "DrNykterstein", opponent_rating: 3150, your_color: "white",
             result: "loss", termination: "Checkmate", rating_diff: -4, rated: true, speed: "rapid",
             clock_initial_seconds: 900, clock_increment_seconds: 10,
             opening_name: "Queen's Gambit Declined: Harrwitz Attack, Main Line",
             created_at_ms: now - 86400000 * 12, review_supported: true}
        ]
    }

    function openHistory() {
        var history = navigate("GameHistoryScreen.qml")
        var request = lastRequest("RequestGameHistory")
        if (request) endpoint.reply({type: "GameHistory", request_id: request.request_id, games: historyGames()})
        settle()
        return history
    }

    function openReview() {
        var history = openHistory()
        need(typeof history.selectGameForReview === "function", "GameHistoryScreen.selectGameForReview()")
        history.selectGameForReview(historyGames()[0])
        var request = lastRequest("RequestGameMoves") || endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", game_id: "h1", request_id: request.request_id,
                        moves: Sample.sans, fens: Sample.fens,
                        clock_ms: Sample.sans.map(function(_, i) { return 300000 - i * 4100 })})
        settle()
        var review = need(screen.item, "the review screen")
        // A mid-game position shows last-move marks and a current move token.
        setIfPresent(review, "currentIndex", 21)
        return review
    }

    // ------------------------------------------------------------- states

    // One planted defect per check on a synthetic scene, so the report can
    // say whether every check still fires (e.g. after a Qt upgrade).
    function test_00_selftest() {
        if (!requested) return
        var scene = Qt.createQmlObject('import QtQuick 2.5
            import QtQuick.Templates 2.5 as T
            Rectangle {
                width: 954; height: 1696; color: "#f4f1e8"
                MouseArea { x: 10; y: 10; width: 60; height: 60 }
                MouseArea { x: 100; y: 100; width: 200; height: 120 }
                MouseArea { x: 200; y: 150; width: 200; height: 120 }
                MouseArea { x: 500; y: 100; width: 120; height: 120 }
                MouseArea { x: 480; y: 80; width: 200; height: 200 }
                Text { x: 10; y: 300; text: "Low contrast"; color: "#a8a49a"; font.pixelSize: 34 }
                Text { x: 10; y: 360; text: "Tiny"; color: "#1f1d19"; font.pixelSize: 20 }
                Text { x: 10; y: 420; width: 100; elide: Text.ElideRight; text: "Truncated label text"; font.pixelSize: 34 }
                Text { x: 10; y: 480; width: 100; text: "Overflowing label text"; font.pixelSize: 34 }
                Rectangle { x: 880; y: 560; width: 200; height: 50; color: "#315f7c" }
                Text { x: 10; y: 640; text: "Collide one"; font.pixelSize: 34 }
                Text { x: 40; y: 650; text: "Collide two"; font.pixelSize: 34 }
                Item {
                    x: 10; y: 720; width: 300; height: 30; clip: true
                    Text { text: "Clipped text"; font.pixelSize: 40 }
                    MouseArea { width: 200; height: 96 }
                }
                Flickable {
                    x: 600; y: 900; width: 200; height: 200; contentHeight: 600
                    T.Popup { }
                    Behavior on opacity { NumberAnimation { } }
                }
            }', testCase, "selftest")
        settle()
        var nodes = Audit.collect(scene)
        var result = Audit.analyze(nodes, grabImage(scene), {
            touchTarget: 96, fontSmall: 30, largeText: 44, boldLargeText: 34, canvasW: 954, canvasH: 1696
        })
        var pagingStore = Audit.newStore()
        Audit.mergePaging(pagingStore, "selftest", {1: {y: 0, h: 500, id: "a"}, 2: {y: 300, h: 500, id: "b"}},
                          nodes[0], 96)
        scene.destroy()
        var fired = {}
        for (var i = 0; i < result.findings.length; ++i) fired[result.findings[i].check] = true
        for (var key in pagingStore.findings) fired[pagingStore.findings[key].check] = true
        var missing = Object.keys(Audit.CHECKS).filter(function(check) { return !fired[check] })
        var total = Object.keys(Audit.CHECKS).length
        store.selfTest = missing.length ? "FAILED — no finding for: " + missing.join(", ")
                                        : "ok (" + total + "/" + total + " checks fire on planted defects)"
    }

    function test_10_startup() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("Startup", "", dark === 1, function() { settle() })
        }
    }

    function test_20_signin() {
        if (!requested) return
        function showQr() {
            online()
            endpoint.reply({type: "AuthenticationRequired"})
            settle()
            var login = need(screen.item, "the sign-in screen")
            if (login.signInRequestId) {
                endpoint.reply({type: "LoginChallenge", request_id: login.signInRequestId,
                                authorize_url: "https://lichess.org/oauth?response_type=code&client_id=remarkable-lichess",
                                qr_size: 33, qr_rows: fakeQrRows(33), expires_in_secs: 300})
            }
            settle()
            return login
        }
        for (var dark = 0; dark < 2; ++dark) runState("Sign-in", "qr", dark === 1, showQr)
        runState("Sign-in", "token", false, function() {
            var login = showQr()
            if (typeof login.showManualEntry === "function") login.showManualEntry()
            else need(tapControl(/token/i), "the token-entry control")
            settle()
        })
    }

    function test_30_home() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("Home", "", dark === 1, function() { signIn(); fillHome() })
        }
        runState("Home", "empty", false, function() { signIn(); fillHome([]) })
    }

    function test_40_newgame() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("New game", "", dark === 1, function() { signIn(); navigate("SeekScreen.qml") })
        }
        runState("New game", "searching", false, function() {
            signIn()
            var seek = navigate("SeekScreen.qml")
            if (typeof seek.submitSeek === "function") seek.submitSeek()
            else need(tapControl(/find|opponent|seek|play/i), "the seek control")
            settle()
        })
        // Quick pairing's opponents: a chosen range, and the note that holds
        // its place while the rating at that speed is provisional.
        runState("New game", "rating range", false, function() {
            signIn()
            navigate("SeekScreen.qml")
            need(tapControl(/^±200$/), "the ±200 opponents segment")
            settle()
        })
        runState("New game", "provisional rating", true, function() {
            signIn()
            app.speedRatings = [{speed: "rapid", rating: 1520, provisional: true}]
            navigate("SeekScreen.qml")
        })
    }

    function test_50_live() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            var isDark = dark === 1
            runState("Live game", "", isDark, function() { signIn(); openLive() })
            runState("Live game", "actions", isDark, function() {
                signIn()
                var board = openLive({draw_offered_by_opponent: true})
                if (!tapControl(/^(actions|game actions|draw offer|menu)$/i))
                    need(setIfPresent(board, "showGameActions", true), "the Actions overlay")
            })
            runState("Live game", "moves", isDark, function() {
                signIn()
                var board = openLive()
                if (!tapControl(/^(moves|move list|notation)$/i))
                    need(setIfPresent(board, "showMoves", true), "the Moves overlay")
            })
        }
        runState("Live game", "promotion", false, function() {
            signIn()
            var board = openLive()
            need(setIfPresent(board, "pendingPromotion", {from: "b7", to: "b8", options: ["q", "r", "b", "n"]}),
                 "the promotion dialog")
        })
        // A parked move shown played (Bxf6), under its docked Confirm.
        runState("Live game", "confirm-preview", false, function() {
            signIn()
            need(typeof app.setConfirmMoves === "function", "the Confirm moves choice")
            app.setConfirmMoves("always")
            var board = openLive()
            board.onSquareTapped("g5")
            board.onSquareTapped("f6")
            var request = need(endpoint.sentMessages.filter(function(message) {
                return message.type === "MakeAnalysisMove"
            }).pop(), "the confirmation preview request")
            endpoint.reply({type: "AnalysisMove", request_id: request.request_id, from_fen: request.fen,
                            fen: "r2q1rk1/1b1nbppp/2pp1B2/4p3/1p1PP3/1BN2N1P/PP3PP1/R2QR1K1 b - - 0 15", san: "Bxf6",
                            legal_moves: [], in_check: false, status: "playing", captured_piece: "bN"})
            tryVerify(function() { return board.flashSquares.length === 0 }, 1000, "the board settles")
            settle()
        })
        // Explore in a correspondence game, one move tried.
        for (var exploreDark = 0; exploreDark < 2; ++exploreDark) {
            runState("Live game", "correspondence-explore", exploreDark === 1, function() {
                signIn()
                var board = openLive({initial_clock_ms: null, correspondence_time_ms: 86400000 * 2,
                                      white_time_ms: 259200000, black_time_ms: 259200000,
                                      game_description: "Rated Correspondence"})
                need(typeof board.startExploring === "function", "Explore")
                board.startExploring()
                var position = need(endpoint.sentMessages.filter(function(message) {
                    return message.type === "RequestAnalysisPosition"
                }).pop(), "the Explore position request")
                endpoint.reply({type: "AnalysisPosition", request_id: position.request_id,
                                requested_fen: position.fen, fen: position.fen, legal_moves: Sample.finalLegal,
                                in_check: false, status: "playing"})
                board.onSquareTapped("g5")
                board.onSquareTapped("f6")
                var request = need(endpoint.sentMessages.filter(function(message) {
                    return message.type === "MakeAnalysisMove"
                }).pop(), "an Explore move")
                endpoint.reply({type: "AnalysisMove", request_id: request.request_id, from_fen: request.fen,
                                fen: "r2q1rk1/1b1nbppp/2pp1B2/4p3/1p1PP3/1BN2N1P/PP3PP1/R2QR1K1 b - - 0 15", san: "Bxf6",
                                legal_moves: [], in_check: false, status: "playing", captured_piece: "bN"})
                tryVerify(function() { return board.flashSquares.length === 0 }, 1000, "the board settles")
                settle()
            })
        }
        runState("Live game", "opponent-turn", false, function() {
            signIn()
            openLive({turn: "black", fen: Sample.fens[Sample.fens.length - 1].replace(" w ", " b "),
                      white_time_ms: 9000, black_time_ms: 377000})
        })
        runState("Live game", "game-over", false, function() {
            signIn()
            var board = openLive()
            endpoint.reply({type: "GameOver", game_id: "live1", result: "white", reason: "Checkmate"})
            // The result card ignores taps for its first second (TapGuard, so a
            // pen aimed at the board cannot land on Review or Home); that
            // window is covered by tst_board_prompts. Audit the card the
            // player can actually tap once it has armed.
            if (board.hasOwnProperty("resultActionsArmed"))
                tryVerify(function() { return board.resultActionsArmed }, 3000, "result actions arm")
            settle()
        })
        // Rematch and New opponent turn the card's rows three-up.
        runState("Live game", "game-over-rematch", false, function() {
            signIn()
            var board = openLive({legal_moves: [], outcome: {result: "white", reason: "Resignation"},
                                  rematch: {username: "MagnusFan", minutes: 10, increment: 5, rated: true,
                                            color: "black", new_opponent: true}})
            need(board.rematchOffered && board.newOpponentOffered, "the Rematch and New opponent actions")
            tryVerify(function() { return board.resultActionsArmed }, 3000, "result actions arm")
            settle()
        })
        // Chat early in the game: the opponent's line on the status line,
        // then the start presets in Actions with one sent.
        var opening = {fen: Sample.fens[2], move_history: Sample.sans.slice(0, 2),
                       position_history: Sample.fens.slice(0, 3), captured_by_white: [], captured_by_black: [],
                       last_move: [Sample.ucis[1].slice(0, 2), Sample.ucis[1].slice(2, 4)]}
        runState("Live game", "chat-line", false, function() {
            signIn()
            openLive(opening)
            endpoint.reply({type: "ChatLine", game_id: "live1", username: "MagnusFan", text: "Good luck!"})
            settle()
        })
        runState("Live game", "chat-presets", false, function() {
            signIn()
            var board = openLive(opening)
            need(setIfPresent(board, "showGameActions", true), "the Actions overlay")
            endpoint.reply({type: "ChatSent", game_id: "live1", text: "Hello"})
            settle()
        })
    }

    function test_60_history() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("History", "", dark === 1, function() { signIn(); openHistory() })
        }
        runState("History", "filters", false, function() {
            signIn()
            var history = openHistory()
            if (!tapControl(/^(change|filters?)$/i)) {
                need(typeof history.openFilters === "function", "the filter dialog")
                history.openFilters()
                settle()
            }
        })
    }

    function test_70_review() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("Review", "", dark === 1, function() { signIn(); openReview() })
        }
        runState("Review", "menu", false, function() {
            signIn()
            var review = openReview()
            if (!tapControl(/^menu$/i)) need(setIfPresent(review, "showReviewOptions", true), "the review menu")
        })
        runState("Review", "explore", false, function() {
            signIn()
            var review = openReview()
            if (!tapControl(/^explore$/i)) need(setIfPresent(review, "exploreMode", true), "Explore mode")
        })
    }

    function test_80_settings() {
        if (!requested) return
        for (var dark = 0; dark < 2; ++dark) {
            runState("Settings", "", dark === 1, function() { signIn(); navigate("SettingsScreen.qml") })
        }
        runState("Settings", "confirm-moves-choice", false, function() {
            signIn()
            navigate("SettingsScreen.qml")
            need(setIfPresent(screen.item, "showConfirmMovesChoice", true), "the Confirm moves choices")
        })
        runState("Settings", "auto-queen-choice", true, function() {
            signIn()
            navigate("SettingsScreen.qml")
            need(setIfPresent(screen.item, "showAutoQueenChoice", true), "the Auto-queen choices")
        })
    }

    // ------------------------------------------------------------- report

    function test_99_report() {
        if (!requested) return
        var meta = {canvasW: testCase.width, canvasH: testCase.height,
                    touchTarget: thresholds ? thresholds.touchTarget : 96,
                    fontSmall: thresholds ? thresholds.fontSmall : 30,
                    largeText: thresholds ? thresholds.largeText : 44,
                    boldLargeText: thresholds ? thresholds.boldLargeText : 34,
                    themeSource: thresholds ? thresholds.source : "not read",
                    selfTest: store.selfTest || "not run"}
        var report = Audit.formatReport(store, meta)
        for (var i = 0; i < report.lines.length; ++i) console.log("AUDIT|" + report.lines[i])
        for (var j = 0; j < report.list.length; ++j) {
            var f = report.list[j]
            console.log("AUDITJSON|" + JSON.stringify({
                id: f.id, check: f.check, screen: f.screen, what: f.what, where: f.where,
                detail: f.detail, states: f.states, occurrences: f.occurrences
            }))
        }
        for (var k = 0; k < store.states.length; ++k)
            console.log("AUDITSTATE|" + JSON.stringify(store.states[k]))
    }
}
