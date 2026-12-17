import QtQuick 2.5
import QtTest 1.2
import "MonkeyLib.js" as Lib
import "MonkeySeed.js" as Seed
import "../ui/SteadyClock.js" as SteadyClock

// Random play against the whole app: run it with scripts/monkey.sh, which
// writes MonkeyLib.js (every backend message the QML suite sends the app, by
// type) and MonkeySeed.js (seed and step count) beside this file in a scratch
// copy. Each step taps a visible, enabled control, answers a request the app
// sent with a reply of a type that request can get, injects a message,
// navigates, opens a game or a review, swipes, turns the screen (the Move,
// Paper Pro and reMarkable 2 canvases, upright or on a keyboard folio), or
// lets time pass: a running timer fires as its interval would, and the wall
// clock moves on, or back as when a tablet corrects its time. A tap on a
// control nothing covers must reach it, and after each turn a few shown,
// uncovered texts and QR codes must take a tap on a touch area laid over
// them; a miss names the culled row and ends the run. After each step no
// shown touch area may reach past any of its ancestors (see checkOverhangs).
// scripts/monkey.sh flags any warning that is not the app's own log of an
// injected error, and any exception. Not part of frontend/tests: it is slow
// and random, and its finds become tests there.
TestCase {
    id: testCase
    name: "Monkey"
    when: windowShown
    visible: true
    // Room for the largest canvas; the app fills `host`, which turns.
    width: 2160
    height: 2160

    Item { id: host; width: 954; height: 1696 }
    // A throwaway touch area laid over a shown item (see probeShown).
    Component { id: probeArea; MouseArea { z: 1000000 } }
    readonly property var canvases: [[954, 1696], [1696, 954], [1620, 2160], [2160, 1620], [1404, 1872], [1872, 1404]]

    property var app
    property bool stopped: false
    property var endpoint
    property var screen
    property real rng: 0
    property double timeShift: 0
    readonly property var fakeClock: function() { return Date.now() + testCase.timeShift }

    function isTimer(o) {
        return o && typeof o.triggered === "function" && typeof o.restart === "function" &&
            o.interval !== undefined && o.running !== undefined
    }
    function isCooldown(o) {
        return o && o.wallClock !== undefined && typeof o.extend === "function" && o.counts !== undefined
    }
    // Every Timer and wait in the app, items and their non-visual resources.
    function collectTimers(o, out, depth, seen) {
        if (!o || depth > 90 || seen.indexOf(o) >= 0) return
        seen.push(o)
        if (isTimer(o)) out.timers.push(o)
        if (isCooldown(o)) {
            out.cooldowns.push(o)
            if (o.wallClock !== testCase.fakeClock) o.wallClock = testCase.fakeClock
            for (var c = 0; c < o.counts.length; c++) if (o.counts[c].running) out.timers.push(o.counts[c])
            // Its watch for sleep and set-backs, which the clock moves feed.
            if (o.wakeWatch && o.wakeWatch.running) out.timers.push(o.wakeWatch)
        }
        var lists = [o.children, o.resources]
        for (var l = 0; l < lists.length; l++) {
            var kids = lists[l]
            if (kids) for (var i = 0; i < kids.length; i++) collectTimers(kids[i], out, depth + 1, seen)
        }
        // Objects held in properties (readState and the like).
        if (o.readState) collectTimers(o.readState, out, depth + 1, seen)
        if (o.item) collectTimers(o.item, out, depth + 1, seen)
    }
    // Lets time pass: the wall clock moves (now and then back, as a tablet
    // corrects its time) and a running timer fires as its interval would.
    function passTime(step) {
        var out = {timers: [], cooldowns: []}
        collectTimers(app, out, 0, [])
        var running = out.timers.filter(function(t) { return t.running })
        if (rand() < 0.15) {
            var back = Math.floor(rand() * 600000)
            timeShift -= back
            console.log("MONKEY " + step + " clock back " + back)
            return
        }
        if (!running.length) {
            var jump = Math.floor(Math.pow(10, 3 + rand() * 4))
            timeShift += jump
            console.log("MONKEY " + step + " clock forward " + jump + " (no timers of " + out.timers.length + ", screen " + (screen.source + "").split("/").pop() + ")")
            return
        }
        var timer = pick(running)
        timeShift += Math.max(0, timer.interval)
        console.log("MONKEY " + step + " fire " + (timer.objectName || String(timer).split("(")[0]) + " interval " +
            timer.interval + " repeat " + timer.repeat + " of " + running.length + "/" + out.timers.length + " cooldowns " + out.cooldowns.length +
            " screen " + (screen.source + "").split("/").pop())
        if (!timer.repeat) timer.stop()
        timer.triggered()
    }

    readonly property var replies: ({
        RequestHome: ["HomeState", "HomeLoadFailed", "HomeGamesCached"],
        RequestHomeRatings: ["HomeRatings", "HomeRatingsCached"],
        RequestChallenges: ["PendingChallenges", "ChallengesLoadFailed", "ChallengesLoading", "ChallengeRetryPending"],
        RequestGameHistory: ["GameHistory", "GameHistoryFailed", "GameHistoryCached", "GameHistoryCooldown"],
        RequestGameMoves: ["GameMoves", "GameMovesFailed", "GameExportCooldown"],
        RequestPgnExport: ["PgnExported", "PgnExportFailed", "GameExportCooldown"],
        RequestOpeningExplorer: ["OpeningExplorer", "OpeningExplorerFailed", "OpeningExplorerCooldown"],
        RequestCloudEvaluation: ["CloudEvaluation", "CloudEvaluationFailed", "CloudEvaluationUnavailable", "CloudEvaluationCooldown"],
        RequestAnalysisPosition: ["AnalysisPosition", "AnalysisFailed"],
        MakeAnalysisMove: ["AnalysisMove", "AnalysisFailed"],
        MakeMove: ["MoveSubmitted", "MoveRejected", "MovePreview", "BoardState", "MoveSubmissionCooldown"],
        CreateSeek: ["SeekCreated", "SeekFailed", "CorrespondenceSeekPosted", "CorrespondenceSeekPosting", "SeekEnded", "GameStarted", "MatchCreationCooldown"],
        CancelMatch: ["SeekEnded", "SeekFailed"],
        CreateChallenge: ["ChallengeCreated", "ChallengeCreateFailed", "ChallengeAccepted", "ChallengeDeclined", "MatchCreationFailed"],
        CreateOpenChallenge: ["OpenChallengeCreated", "ChallengeCreateFailed", "MatchCreationFailed"],
        ChallengeAi: ["ComputerGameCreated", "MatchCreationFailed", "GameStarted"],
        AcceptChallenge: ["ChallengeResolved", "ChallengeActionFailed", "ChallengeAccepted", "GameStarted", "ChallengeActionCooldown"],
        DeclineChallenge: ["ChallengeResolved", "ChallengeActionFailed", "ChallengeActionCooldown"],
        CancelChallenge: ["ChallengeResolved", "ChallengeActionFailed"],
        SaveSettings: ["SettingsState", "SettingsSaveFailed"],
        RequestSettings: ["SettingsState"],
        SaveReviewVariations: ["ReviewVariationsSaved", "ReviewVariationsSaveFailed"],
        RequestReviewVariations: ["ReviewVariations", "ReviewVariationsLoadFailed"],
        SendChat: ["ChatSent", "ChatFailed", "ChatLine"],
        StartLogin: ["SignInOptions", "LoginChallenge", "LoginFailed", "SignInReady", "SignInCooldown"],
        CompleteSignIn: ["LoginVerifying", "TokenVerified", "LoginFailed", "LoginCompleted"],
        SaveToken: ["LoginVerifying", "TokenVerified", "LoginFailed", "TokenInvalid"],
        RetryAuthentication: ["TokenVerified", "AuthenticationCheckFailed", "TokenInvalid"],
        LogOut: ["SignedOut", "LogoutFailed"],
        RequestAppInfo: ["AppInfo"],
        ResumeGame: ["BoardState", "GameStreamFailed", "FinalPositionUnavailable", "GameStreamReconnecting"],
        RequestBoardSnapshot: ["BoardState", "FinalPositionUnavailable"],
        LeaveGame: ["BoardState"]
    })
    readonly property var gameActions: ["AddTime", "Abort", "Resign", "Berserk", "ClaimVictory", "ClaimDraw",
        "OfferDraw", "AcceptDraw", "DeclineDraw", "ProposeTakeback", "AcceptTakeback", "DeclineTakeback", "CancelTakeback"]

    function rand() {
        // Park-Miller, seeded per run.
        rng = (rng * 48271) % 2147483647
        return (rng - 1) / 2147483646
    }
    function pick(list) { return list[Math.floor(rand() * list.length)] }
    function libMessage(type) {
        var list = Lib.byType[type]
        return list && list.length ? JSON.parse(JSON.stringify(pick(list))) : null
    }
    function label(item) {
        return (item.objectName || "") + "|" + (typeof item.text === "string" ? item.text.slice(0, 40) : "") + "|" +
            String(item).split("(")[0]
    }

    function collect(item, out, depth) {
        if (!item || depth > 80 || item.visible === false || item.opacity === 0) return
        if (item.enabled !== false && typeof item.clicked === "function" && item.width > 4 && item.height > 4) {
            var p = item.mapToItem(host, item.width / 2, item.height / 2)
            if (p.x >= 0 && p.y >= 0 && p.x < host.width && p.y < host.height) out.push(item)
        }
        var kids = item.children
        if (kids) for (var i = 0; i < kids.length; i++) collect(kids[i], out, depth + 1)
    }

    function knownGameId(message) {
        if (app.selectedGameId && rand() < 0.7) return app.selectedGameId
        var review = screen.item && screen.item.pgnGameId
        if (review && rand() < 0.5) return review
        return message.game_id
    }

    // Fields a harvest from older tests can lack.
    function freshen(message) {
        if (message.type === "ChallengeActionFailed" && rand() < 0.5) message.gone = true
        if (message.type === "MatchCreationCooldown" && rand() < 0.5) message.challenges_only = true
        if (message.type === "ChallengeCreateFailed" && rand() < 0.5) message.retry_after_ms = 1000 + Math.floor(rand() * 90000)
        // The backend always sends both sides' links; some test fixtures left them out.
        if (message.type === "OpenChallengeCreated" && typeof message.url === "string") {
            if (typeof message.url_white !== "string") message.url_white = message.url + "?color=white"
            if (typeof message.url_black !== "string") message.url_black = message.url + "?color=black"
        }
        return message
    }

    function answer(step, request) {
        var types = replies[request.type] || (gameActions.indexOf(request.type) >= 0
            ? ["GameActionCompleted", "GameActionFailed", "GameActionCooldown"] : null)
        if (!types) return false
        var type = pick(types)
        var message = libMessage(type)
        if (!message) return false
        if (request.request_id !== undefined) message.request_id = request.request_id
        if (request.game_id !== undefined) message.game_id = request.game_id
        if (type === "GameActionCompleted" || type === "GameActionFailed") message.action = request.type
        console.log("MONKEY " + step + " answer " + request.type + " -> " + type)
        endpoint.reply(freshen(message))
        return true
    }

    function inject(step) {
        var types = Object.keys(Lib.byType)
        var type = !app.hasToken && rand() < 0.3 ? "TokenVerified" : pick(types)
        var message = libMessage(type)
        if (message.game_id !== undefined) message.game_id = knownGameId(message)
        if (message.request_id !== undefined && rand() < 0.5 && endpoint.sentMessages.length) {
            var recent = endpoint.sentMessages[endpoint.sentMessages.length - 1 - Math.floor(rand() * Math.min(5, endpoint.sentMessages.length))]
            if (recent.request_id !== undefined) message.request_id = recent.request_id
        }
        console.log("MONKEY " + step + " inject " + type)
        endpoint.reply(freshen(message))
    }

    function tap(step) {
        var out = []
        collect(app, out, 0)
        if (!out.length) return
        var item = pick(out)
        console.log("MONKEY " + step + " tap " + label(item) + " of " + out.length)
        settle(item)
        // A control nothing covers must take the tap. Qt 6.9+ positioners
        // can leave a shown row culled after a turn, and a culled control is
        // drawn nowhere and takes no touch, with no error to show for it.
        var centre = item.mapToItem(app, item.width / 2, item.height / 2)
        var top = pressTarget(app, centre.x, centre.y)
        var expected = top !== null && (top === item || isAncestor(item, top))
        // A covered control still gets the tap: whatever is on top takes
        // it, as a scrim takes one meant for the page under a dialog.
        if (!expected) {
            mouseClick(item, item.width / 2, item.height / 2)
            return
        }
        var name = label(item)
        if (!takesTap(item, top)) {
            wait(50)
            if (gone(item)) {
                missedAndLeft(step, "tap not delivered: " + name)
            } else if (takesTap(item, top)) {
                console.log("MONKEY " + step + " tap needed a frame: " + name)
            } else {
                console.warn("MONKEY " + step + " tap not delivered: " + name + " on " + host.width + "x" + host.height)
                diagnose(item)
                stopped = true
            }
        }
    }

    // A missed tap lands on whatever is under the target, and that can
    // change screen, taking the target with it: there is nothing left to
    // retry or diagnose then, only the miss to report.
    function gone(item) {
        return !item || typeof item.clicked !== "function"
    }

    function missedAndLeft(step, what) {
        console.warn("MONKEY " + step + " " + what + " on " + host.width + "x" + host.height
                     + " (the tap went through to what was under it, which left the screen)")
        stopped = true
    }

    // A finger lands on what a frame drew, after the layouts that frame
    // ran: a row shown a moment ago can still be waiting for its column.
    function settle(item) {
        for (var round = 0; round < 8; round++) {
            var pending = null
            for (var a = item; a && a !== testCase && !pending; a = a.parent) if (isPolishScheduled(a)) pending = a
            if (!pending) return
            waitForItemPolished(pending, 1000)
        }
    }

    function takesTap(item, top) {
        var watched = top !== item && typeof top.clicked === "function" ? [item, top] : [item]
        var fired = false
        var mark = function() { fired = true }
        for (var i = 0; i < watched.length; i++) watched[i].clicked.connect(mark)
        mouseClick(item, item.width / 2, item.height / 2)
        for (var j = 0; j < watched.length; j++) {
            try { watched[j].clicked.disconnect(mark) } catch (e) {}
        }
        return fired
    }

    // Names the culled item: hides and shows each ancestor in turn, laying
    // out its positioner between, until the tap lands. That rewrites
    // `visible` bindings, so the run stops after it.
    function diagnose(item) {
        for (var a = item; a && a !== app; a = a.parent) {
            var column = a.parent
            if (!column || column.populate === undefined) continue // positioners only
            a.visible = false
            column.forceLayout()
            a.visible = true
            column.forceLayout()
            if (takesTap(item, item)) {
                var path = []
                for (var b = column; b && b !== app; b = b.parent) path.push(String(b).split("(")[0] + (b.objectName ? "#" + b.objectName : ""))
                console.warn("MONKEY culled: " + label(a) + " in " + path.join(" < "))
                return
            }
        }
        console.warn("MONKEY no positioner had culled it")
    }

    function isAncestor(ancestor, item) {
        for (var p = item.parent; p; p = p.parent) if (p === ancestor) return true
        return false
    }

    function takesPresses(item) {
        if (item.acceptedButtons !== undefined) return item.acceptedButtons !== Qt.NoButton // MouseArea
        if ((item.down !== undefined && item.autoRepeat !== undefined) // buttons
            || item.cursorPosition !== undefined || item.flicking !== undefined) return true
        // An enabled pointer handler, such as a pager's swipe on its blank
        // space, has the press before anything under its item.
        var data = item.data
        for (var i = 0; data && i < data.length; i++) {
            if (data[i] && data[i].grabPermissions !== undefined && data[i].enabled) return true
        }
        return false
    }

    // The item a press at (x, y) reaches first, the way Qt delivers it:
    // children in reverse paint order, those with z below 0 after their
    // parent, skipping hidden and disabled items and a clipping item's
    // children outside it. Culling is the one thing it cannot see.
    function pressTarget(item, x, y) {
        var inside = x >= 0 && y >= 0 && x < item.width && y < item.height
        if (item.clip && !inside) return null
        var kids = []
        for (var k = 0; k < item.children.length; k++) kids.push({child: item.children[k], index: k})
        kids.sort(function(a, b) { return a.child.z - b.child.z || a.index - b.index })
        var selfDone = false
        for (var i = kids.length - 1; i >= 0; i--) {
            var child = kids[i].child
            if (!selfDone && child.z < 0) {
                selfDone = true
                if (inside && takesPresses(item)) return item
            }
            if (!child.visible || !child.enabled) continue
            var p = item.mapToItem(child, x, y)
            var hit = pressTarget(child, p.x, p.y)
            if (hit) return hit
        }
        return !selfDone && inside && takesPresses(item) ? item : null
    }

    function turn(step) {
        var sizes = canvases.filter(function(c) { return c[0] !== host.width || c[1] !== host.height })
        var size = pick(sizes)
        console.log("MONKEY " + step + " turn " + size[0] + "x" + size[1])
        host.width = size[0]
        host.height = size[1]
        probeShown(step)
    }

    function collectShown(item, out, depth) {
        if (!item || depth > 80 || item.visible === false || item.opacity === 0) return
        // Texts and QR codes only: a child laid into anything else, a
        // positioner above all, could move what it is probing. (Text has a
        // forceLayout of its own; only positioners have populate.) An item
        // view culls the delegates it caches off screen too: should the app
        // ever use one unclipped, leave those out here.
        var shows = (item.textFormat !== undefined && typeof item.text === "string" && item.text.length > 0
                     && item.populate === undefined && typeof item.clicked !== "function")
            || item.totalModules > 0 // a QR code
        if (shows && item.width > 4 && item.height > 4) {
            var p = item.mapToItem(host, item.width / 2, item.height / 2)
            if (p.x >= 0 && p.y >= 0 && p.x < host.width && p.y < host.height) out.push(item)
        }
        var kids = item.children
        if (kids) for (var i = 0; i < kids.length; i++) collectShown(kids[i], out, depth + 1)
    }

    // A culled row is drawn nowhere, its text and codes included, and the
    // only sign of it is that touches pass by. So lay a throwaway touch area
    // over a few shown, uncovered texts and codes and tap it.
    function probeShown(step) {
        var out = []
        collectShown(app, out, 0)
        for (var n = 0; n < 6 && out.length; n++) {
            var item = pick(out)
            settle(item)
            if (!item.visible || item.width <= 4 || item.height <= 4) continue
            // Only the part inside every ancestor: past one, Qt 6.11+ can
            // skip the touch even though the text is drawn there.
            var part = partInsideAncestors(item)
            if (!part || part.width <= 4 || part.height <= 4) continue
            var probe = probeArea.createObject(item, part)
            var centre = probe.mapToItem(app, probe.width / 2, probe.height / 2)
            var inside = centre.x >= 0 && centre.y >= 0 && centre.x < host.width && centre.y < host.height
            if (inside && pressTarget(app, centre.x, centre.y) === probe && !takesTap(probe, probe)) {
                var name = label(item)
                wait(50)
                if (gone(probe)) {
                    missedAndLeft(step, "shown but not drawn: " + name)
                    return
                }
                // The text may have moved or resized in that frame: refit.
                var again = partInsideAncestors(item)
                if (!again || again.width <= 4 || again.height <= 4) {
                    probe.destroy()
                    continue
                }
                probe.x = again.x; probe.y = again.y
                probe.width = again.width; probe.height = again.height
                if (!takesTap(probe, probe)) {
                    console.warn("MONKEY " + step + " shown but not drawn: " + name + " on " + host.width + "x" + host.height)
                    diagnose(probe)
                    stopped = true
                    probe.destroy()
                    return
                }
            }
            probe.destroy()
        }
    }

    // The part of `item` inside each of its ancestors up to the app and the
    // screen, in its own coordinates, or null when nothing is.
    function partInsideAncestors(item) {
        var x1 = 0, y1 = 0, x2 = item.width, y2 = item.height
        var bounds = function(o, w, h) {
            var p = o.mapToItem(item, 0, 0)
            x1 = Math.max(x1, p.x); y1 = Math.max(y1, p.y)
            x2 = Math.min(x2, p.x + w); y2 = Math.min(y2, p.y + h)
        }
        for (var a = item.parent; a && a !== app; a = a.parent) bounds(a, a.width, a.height)
        bounds(host, host.width, host.height)
        return x2 > x1 && y2 > y1 ? {x: x1, y: y1, width: x2 - x1, height: y2 - y1} : null
    }

    // Qt 6.11+ skips an item's children for a touch outside the item once it
    // has seen them all inside, and looks again only when a child itself
    // moves or resizes: not when the item shrinks, nor when a grandchild
    // moves out. A touch area that reaches past an ancestor can then miss
    // touches on that part with nothing drawn wrong (Settings' board preview
    // reaches past its card's column, but takes no touches). So after each
    // step, once their layouts have run, no shown, enabled touch area may
    // reach past an ancestor, where it shows (inside clipping ancestors and
    // the screen).
    function checkOverhangs(step) {
        var found = ""
        var walk = function(item, depth) {
            if (found || !item || depth > 90 || item.visible === false || item.opacity === 0) return
            if (item.width > 0 && item.height > 0 && item.enabled !== false && takesPresses(item)) found = hangsOut(item)
            var kids = item.children
            if (kids) for (var i = 0; i < kids.length && !found; i++) walk(kids[i], depth + 1)
        }
        walk(app, 0)
        if (found) {
            console.warn("MONKEY " + step + " " + found + " on " + host.width + "x" + host.height)
            stopped = true
        }
    }

    function hangsOut(item) {
        for (var q = item; q && q !== app; q = q.parent) if (isPolishScheduled(q)) return ""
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
        if (x2 - x1 < 1 || y2 - y1 < 1) return ""
        for (var j = 0; j < chain.length; j++) {
            var p = chain[j].mapToItem(app, 0, 0)
            var out = Math.max(p.x - x1, x2 - (p.x + chain[j].width), p.y - y1, y2 - (p.y + chain[j].height))
            if (out >= 1) {
                var path = []
                for (var b = chain[j]; b && b !== app; b = b.parent) path.push(String(b).split("(")[0] + (b.objectName ? "#" + b.objectName : ""))
                return "touch area " + label(item) + " reaches " + Math.round(out) + " px past " + path.join(" < ")
            }
        }
        return ""
    }

    function test_monkey() {
        rng = Seed.seed * 7919 + 17
        SteadyClock.reset(testCase.fakeClock)
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, host)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        var handled = 0
        for (var step = 0; step < Seed.steps && !stopped; step++) {
            var roll = rand()
            var waiting = endpoint.sentMessages.length - handled
            if (rand() < 0.12) {
                passTime(step)
            } else if (roll < 0.42) {
                tap(step)
            } else if (roll < 0.72 && waiting > 0) {
                var index = handled + Math.floor(rand() * waiting)
                answer(step, endpoint.sentMessages[index])
                if (rand() < 0.6) handled = index + 1
            } else if (roll < 0.9) {
                inject(step)
            } else if (roll < 0.92) {
                var target = pick(["HomeScreen.qml", "GameHistoryScreen.qml", "SeekScreen.qml", "SettingsScreen.qml"])
                console.log("MONKEY " + step + " navigate " + target)
                app.navigateTo(target)
            } else if (roll < 0.96) {
                var gameMessage = libMessage(pick(["BoardState", "GameStarted", "HomeState"]))
                var gameId = gameMessage.game_id || (gameMessage.games && gameMessage.games[0] && gameMessage.games[0].game_id) || "monkey1"
                if (rand() < 0.5) {
                    console.log("MONKEY " + step + " open " + gameId)
                    app.openGame(gameId)
                    var board = libMessage("BoardState")
                    board.game_id = gameId
                    endpoint.reply(board)
                } else {
                    console.log("MONKEY " + step + " review " + gameId)
                    app.openGameReview(gameId, null)
                    var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
                    if (request && request.type === "RequestGameMoves" && rand() < 0.8) {
                        var moves = libMessage("GameMoves")
                        moves.request_id = request.request_id
                        moves.game_id = gameId
                        endpoint.reply(moves)
                    }
                }
            } else if (roll < 0.99) {
                turn(step)
            } else {
                var x = 100 + rand() * (host.width - 200), y = 300 + rand() * (host.height - 600)
                console.log("MONKEY " + step + " swipe")
                mouseDrag(host, x, y, (rand() < 0.5 ? -1 : 1) * 300, 0)
            }
            wait(rand() < 0.1 ? 60 : 2)
            if (!stopped) checkOverhangs(step)
        }
        verify(true)
    }
}
