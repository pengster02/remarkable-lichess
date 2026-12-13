import QtQuick 2.5
import QtTest 1.2
import "MonkeyLib.js" as Lib
import "MonkeySeed.js" as Seed
import "../ui/SteadyClock.js" as SteadyClock

// Random play against the whole app: run it with scripts/monkey.sh, which
// writes MonkeyLib.js (every backend message the QML suite sends the app,
// by type) and MonkeySeed.js (seed and step count) beside this file in a
// scratch copy. Each step taps a visible, enabled control, answers a request
// the app sent with a reply of a type that request can get, injects a
// message, navigates, opens a game or a review, swipes, or lets time pass:
// a running timer fires as its interval would, and the wall clock moves on,
// or back as when a tablet corrects its time. The run passes when nothing
// throws; scripts/monkey.sh then flags any warning that is not the app's
// own log of an injected error. Not part of frontend/tests: it is slow and
// random, and its finds become tests there.
TestCase {
    id: testCase
    name: "Monkey"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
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
            var p = item.mapToItem(testCase, item.width / 2, item.height / 2)
            if (p.x >= 0 && p.y >= 0 && p.x < testCase.width && p.y < testCase.height) out.push(item)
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
        mouseClick(item, item.width / 2, item.height / 2)
    }

    function test_monkey() {
        rng = Seed.seed * 7919 + 17
        SteadyClock.reset(testCase.fakeClock)
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        var handled = 0
        for (var step = 0; step < Seed.steps; step++) {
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
            } else if (roll < 0.98) {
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
            } else {
                var x = 100 + rand() * (width - 200), y = 300 + rand() * (height - 600)
                console.log("MONKEY " + step + " swipe")
                mouseDrag(testCase, x, y, (rand() < 0.5 ? -1 : 1) * 300, 0)
            }
            wait(rand() < 0.1 ? 60 : 2)
        }
        verify(true)
    }
}
