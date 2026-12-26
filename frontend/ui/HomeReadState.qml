import QtQuick 2.5
import "SteadyClock.js" as SteadyClock

QtObject {
    id: state
    // A retained screen would keep retrying offscreen. Remembering notices alone loses clocks and cards.
    property var gamesWait: null
    property var ratingsWait: null
    // The games as the backend's cached list holds them, in a wait's shape
    // ({games, clocks, finished, moreOnLichess, unlistedMyTurn}): every
    // games read main.qml tracks replaces them (rememberGames), and account
    // events and board turns move them on as they do a wait's list. A Home
    // opened again starts from them, so its first frame shows the games
    // rather than "Loading your games…" a moment before that cached list
    // lands. Kept by main.qml, not saved by a closing Home: a sign-out's
    // reset() runs before that Home's teardown.
    property var lastGames: null
    // The challenge lists ({incoming, outgoing}) as the backend's last
    // PendingChallenges gave them, less what main.qml has since seen
    // answered, for the same first frame.
    property var lastChallenges: null
    property var startup: null
    // The game list drops finished IDs after a read. A screen-local set also
    // forgets them on navigation, so keep scheduled and excluded updates here.
    property var ratingsSeenGameIds: []
    // Whether a saved wait still runs. Each keeps time as Home's own waits do
    // (sleep counts toward it, a clock set back does not stretch it) and
    // outlasts Home, where a deadline saved on the wall clock would outlast
    // the wait after a set-back: Home extends and clears them along with its
    // own waits.
    property RequestCooldown gamesHold: RequestCooldown { objectName: "savedGamesWait" }
    property RequestCooldown ratingsHold: RequestCooldown { objectName: "savedRatingsWait" }
    // How long Home keeps reading challenges after a real-time invitation
    // left its list without an answer from here: its challenger can come
    // back to it. Kept here so a Home opened again goes on with it. Time
    // asleep counts toward it, as the challenger does not wait for the
    // tablet; a clock set forward ends it early by as much, leaving the
    // challenge to Home's next read.
    property RequestCooldown challengeSweepLinger: RequestCooldown { objectName: "challengeSweepLinger" }
    readonly property int challengeSweepLingerMs: 180000
    // A real-time invitation that a read from Lichess left out while its
    // answer was under way: if that answer fails, it was left unanswered.
    // Kept here, and settled by main.qml, as the answer can end on any screen.
    property string leftWhileAnsweringId: ""
    // A board's reread of the account games, due since the account stream
    // reconnected until a games read answers: made whenever a board shows
    // and no saved games wait runs.
    property bool boardRereadDue: false
    // A rated finish was heard and no ratings read has left since.
    property bool ratingsReadDue: false
    // When Home's openings sent a ratings read (SteadyClock ms). lila lets an
    // account read its profile (GET /api/account, Limiters.apiMe) 30 times in
    // 5 minutes and refuses the rest with 429, the backend's sign-in check
    // among them: a run of quick returns to Home, each reading the ratings
    // again, could leave the next start-up's sign-in refused. An opening
    // past the reads allowed in the window reads the games alone.
    property var openingRatingsReads: []
    readonly property int openingRatingsWindowMs: 300000
    readonly property int openingRatingsReadsAllowed: 10

    function reset() {
        gamesWait = null
        ratingsWait = null
        lastGames = null
        lastChallenges = null
        startup = null
        ratingsSeenGameIds = []
        gamesHold.retryAt = 0
        ratingsHold.retryAt = 0
        challengeSweepLinger.retryAt = 0
        leftWhileAnsweringId = ""
        boardRereadDue = false
        ratingsReadDue = false
        openingRatingsReads = []
    }

    // Whether an opening of Home may still read the ratings. A read noted
    // after nowMs (the clock set back) no longer counts.
    function openingRatingsReadAllowed(nowMs) {
        var windowMs = openingRatingsWindowMs
        openingRatingsReads = openingRatingsReads.filter(function(at) {
            return at <= nowMs && nowMs - at < windowMs
        })
        return openingRatingsReads.length < openingRatingsReadsAllowed
    }

    function noteOpeningRatingsRead(nowMs) {
        openingRatingsReads = openingRatingsReads.concat([nowMs])
    }

    function lingerChallengeSweep() {
        challengeSweepLinger.extend(challengeSweepLingerMs)
    }

    function rememberRatingGame(gameId) {
        if (typeof gameId !== "string" || !gameId || ratingsSeenGameIds.indexOf(gameId) !== -1) return false
        ratingsSeenGameIds = ratingsSeenGameIds.concat([gameId]).slice(-128)
        return true
    }

    function recordGameClock(clocks, game, ageMs, receivedAtMs) {
        if (!game.is_my_turn) return
        var age = typeof game.correspondence_age_ms === "number" ? game.correspondence_age_ms : ageMs
        if (typeof game.correspondence_seconds_left === "number") {
            clocks[game.game_id] = {remainingMs: game.correspondence_seconds_left * 1000 - age,
                                   receivedAtMs: receivedAtMs}
        } else if (typeof game.clock_seconds_left === "number") {
            // A real-time clock stands still until the account's first move
            // (Lichess counts the first-move timer instead), so only a running
            // one ages. Same map: a cooldown keeps and restores both kinds.
            var running = game.clock_running === true
            clocks[game.game_id] = {remainingMs: game.clock_seconds_left * 1000 - (running ? age : 0),
                                   receivedAtMs: receivedAtMs, running: running, realtime: true}
        } else if (typeof game.unstarted_seconds_left === "number" && game.speed === "correspondence") {
            // Before your first move a deadline already runs (lila's
            // CorrespondenceClock counts from the game's start), though
            // Lichess shows none: kept, unshown, to order a started game.
            clocks[game.game_id] = {remainingMs: game.unstarted_seconds_left * 1000 - age,
                                   receivedAtMs: receivedAtMs, unmoved: true}
        }
    }

    // Where the backend puts a game a start event adds (home_rank and
    // home_goes_before): lila lists real-time games first and, within each,
    // your turn first. Listed rows keep their order.
    function homeRank(game) {
        var realtime = typeof game.speed === "string" && game.speed.length > 0 && game.speed !== "correspondence"
        return (realtime ? 0 : 2) + (game.is_my_turn === true ? 0 : 1)
    }

    // The account's time on its turn now, and whether it has moved
    // (home_turn_time): a moved game's clock from Home's clocks, aged to
    // now whether or not they show it ticking; before the first move the
    // time the clock starts from (unstarted_seconds_left), never shown,
    // standing still for a real-time clock and running for a deadline.
    // null for a game with no clock, which still says whether you have
    // moved in it (unmoved).
    function turnTime(row, clocks, receivedAt) {
        var clock = clocks[row.game_id]
        if (clock) {
            var aged = clock.running !== false ? Math.max(0, receivedAt - clock.receivedAtMs) : 0
            return {leftMs: clock.remainingMs - aged, moved: clock.unmoved !== true}
        }
        var start = row.unstarted_seconds_left
        var unstarted = typeof start === "number"
        return {leftMs: unstarted ? start * 1000 : null, moved: !unstarted && row.unmoved !== true}
    }

    // lila's Pov.priority between a started game and a listed one
    // (home_goes_before): whether the started game goes first. On the
    // opponent's turn the freshest leads, which a game that has just started
    // is. On yours, a game under 30 seconds comes before one over, then one
    // you have not moved in, then the one with less time, where no clock
    // counts as endless time. Two games with no time keep the new one first.
    function goesBefore(game, time, row, rowTime) {
        var rank = homeRank(game)
        var rowRank = homeRank(row)
        if (rank !== rowRank) return rank < rowRank
        if (game.is_my_turn !== true) return true
        function under(t) { return t.leftMs !== null && t.leftMs < 30000 }
        function over(t) { return t.leftMs === null || t.leftMs > 30000 }
        if (under(time) && over(rowTime)) return true
        if (under(rowTime) && over(time)) return false
        if (time.moved !== rowTime.moved) return !time.moved
        if (time.leftMs !== null && rowTime.leftMs !== null) return time.leftMs < rowTime.leftMs
        return rowTime.leftMs === null
    }

    function mergePreview(games, clocks, game, receivedAt) {
        var next = games.slice()
        var nextClocks = Object.assign({}, clocks)
        delete nextClocks[game.game_id]
        recordGameClock(nextClocks, game, 0, receivedAt)
        var index = next.findIndex(function(row) { return row.game_id === game.game_id })
        if (index === -1) {
            var time = turnTime(game, nextClocks, receivedAt)
            var at = next.findIndex(function(row) {
                return goesBefore(game, time, row, turnTime(row, nextClocks, receivedAt))
            })
            next.splice(at === -1 ? next.length : at, 0, game)
        } else {
            next[index] = game
        }
        return {games: next, clocks: nextClocks}
    }

    function stageStartup(reply) {
        // Game clocks age in SteadyClock's frame; the waits count from here.
        startup = {reply: reply, clocksReceivedAt: SteadyClock.now()}
        gamesHold.retryAt = 0
        ratingsHold.retryAt = 0
        if (reply.games && reply.games.retry_after_ms > 0) gamesHold.extend(reply.games.retry_after_ms)
        if (reply.ratings && reply.ratings.retry_after_ms > 0) ratingsHold.extend(reply.ratings.retry_after_ms)
    }

    function restoreStartup(username) {
        var staged = startup
        startup = null
        if (!staged) return
        if (staged.reply.username !== username) {
            gamesHold.retryAt = 0
            ratingsHold.retryAt = 0
            return
        }
        var games = staged.reply.games
        var ratings = staged.reply.ratings
        if (games && games.retry_after_ms > 0) {
            var cache = games.cached_games
            var rows = cache ? cache.games : []
            var clocks = {}
            rows.forEach(function(game) {
                state.recordGameClock(clocks, game, cache.age_ms, staged.clocksReceivedAt)
            })
            gamesWait = {message: games.message, games: rows, clocks: clocks, finished: []}
        }
        if (ratings && ratings.retry_after_ms > 0) {
            ratingsWait = {message: ratings.message, ratings: ratings.ratings}
        }
    }

    // A board's snapshot settles a listed game's turn, so the list saved for
    // a wait does not offer a move already made. The saved time left, and
    // whether you had moved, describe the turn before, so they go with it.
    // A board's position as a row's thumbnail ({fen: placement, last_move:
    // "e2e4"}), or null when it gives none.
    function boardThumbnail(msg) {
        var placement = msg && typeof msg.fen === "string" ? msg.fen.split(" ")[0] : ""
        if (placement.split("/").length !== 8) return null
        var last = msg.last_move
        return {fen: placement,
                last_move: Array.isArray(last) && last.length === 2 ? String(last[0]) + String(last[1]) : ""}
    }

    // Lichess sends a blindfold player's games with an empty board (lila
    // JsonView.maybeFen), which is neither compared with a board's position
    // nor replaced by it.
    function blankBoard(fen) {
        return typeof fen === "string" && fen.split(" ")[0] === "8/8/8/8/8/8/8/8"
    }

    function showsPosition(fen) {
        return typeof fen === "string" && fen.length > 0 && !blankBoard(fen)
    }

    // Whether two last moves are the same, for a row whose board is blank:
    // lila keeps a blindfold player's last move. Castling may be written
    // king to rook ("e1h1") or king to its square ("e1g1").
    function sameLastMove(a, b) {
        var castles = {e1h1: "e1g1", e1a1: "e1c1", e8h8: "e8g8", e8a8: "e8c8"}
        var key = function(move) {
            var squares = typeof move === "string" ? move : ""
            return castles[squares] || squares
        }
        return key(a) === key(b)
    }

    // Whether a board's position is newer than a row's at the same turn:
    // its placement when the row shows one, its last move when the row's
    // board is blank. A row without either says nothing to compare.
    function positionMovedOn(row, thumbnail) {
        if (!thumbnail) return false
        if (showsPosition(row.fen)) return thumbnail.fen !== row.fen
        return blankBoard(row.fen) && !sameLastMove(thumbnail.last_move, row.last_move)
    }

    // A listed row after a turn seen since its read: the side to move, and
    // the last move and position when known (a row without a position knows
    // no side to turn it to, and a blank board stays blank). The saved time
    // left, and whether you had moved, describe a turn before, so they go
    // with it.
    function rowAfterTurn(row, myTurn, thumbnail) {
        var next = Object.assign({}, row, {is_my_turn: myTurn})
        ;["correspondence_seconds_left", "correspondence_age_ms", "clock_seconds_left", "clock_running",
          "unstarted_seconds_left", "unmoved"].forEach(function(field) { delete next[field] })
        if (thumbnail && (showsPosition(next.fen) || blankBoard(next.fen))) {
            if (showsPosition(next.fen)) next.fen = thumbnail.fen
            if (thumbnail.last_move) next.last_move = thumbnail.last_move
            else delete next.last_move
        }
        return next
    }

    // A board's turn, or a newer position at the same turn (moves made
    // elsewhere), moves the row on.
    function applyBoardTurn(gameId, myTurn, thumbnail) {
        var wait = listAfterBoardTurn(gamesWait, gameId, myTurn, thumbnail)
        if (wait !== gamesWait) gamesWait = wait
        var last = listAfterBoardTurn(lastGames, gameId, myTurn, thumbnail)
        if (last !== lastGames) lastGames = last
    }

    // A saved list after a board's turn: the same list when it does not
    // move a row on.
    function listAfterBoardTurn(list, gameId, myTurn, thumbnail) {
        if (!list) return list
        var index = list.games.findIndex(function(game) { return game.game_id === gameId })
        if (index === -1) return list
        var listed = list.games[index]
        if ((listed.is_my_turn === true) === myTurn && !positionMovedOn(listed, thumbnail)) return list
        var games = list.games.slice()
        games[index] = rowAfterTurn(games[index], myTurn, thumbnail)
        var clocks = Object.assign({}, list.clocks)
        delete clocks[gameId]
        return Object.assign({}, list, {games: games, clocks: clocks})
    }

    function applyGameEvent(msg, receivedAtMs) {
        if (msg.type === "GameFinished" && (msg.rated === false || msg.aborted === true))
            rememberRatingGame(msg.game_id)
        var wait = listAfterGameEvent(gamesWait, msg, receivedAtMs)
        if (wait !== gamesWait) gamesWait = wait
        var last = listAfterGameEvent(lastGames, msg, receivedAtMs)
        if (last !== lastGames) lastGames = last
    }

    // A saved list after an account event: the same list when it changes
    // nothing.
    function listAfterGameEvent(list, msg, receivedAtMs) {
        if (!list) return list
        if (msg.type === "GameFinished") {
            if (msg.metadata_only === true) return list
            if (list.finished.indexOf(msg.game_id) !== -1) return list
            var finished = list.finished.concat([msg.game_id]).slice(-128)
            var clocks = Object.assign({}, list.clocks)
            delete clocks[msg.game_id]
            return Object.assign({}, list, {
                games: list.games.filter(function(game) { return game.game_id !== msg.game_id }),
                finished: finished,
                clocks: clocks
            })
        }
        var game = msg.type === "HomeGameUpdated" ? msg.game : msg.home_game
        if (!game || list.finished.indexOf(game.game_id) !== -1) return list
        return Object.assign({}, list, mergePreview(list.games, list.clocks, game, receivedAtMs))
    }

    // A challenge list the backend sent (as main.qml passes it on), for
    // lastChallenges: a sent challenge without an ID is left out, as Home
    // leaves it.
    function rememberChallenges(msg) {
        lastChallenges = {
            incoming: Array.isArray(msg.challenges) ? msg.challenges : [],
            outgoing: (Array.isArray(msg.outgoing) ? msg.outgoing : []).filter(function(challenge) {
                return challenge && typeof challenge.id === "string" && challenge.id.length > 0
            })
        }
    }

    // A challenge answered, withdrawn or gone: neither list has it.
    function forgetChallenge(id) {
        var lists = lastChallenges
        if (!lists) return
        var keep = function(challenge) { return !challenge || challenge.id !== id }
        lastChallenges = {incoming: lists.incoming.filter(keep), outgoing: lists.outgoing.filter(keep)}
    }

    // A games read the backend answered, for lastGames: a read's rows
    // (`read`, its HomeState, also says how many games Lichess left out)
    // or a cached list's, aged by its age. Games seen to finish stay out,
    // as on Home, and a read that no longer lists one has caught up. Those
    // are the ones this list kept and `finishedIds`, the ones main.qml has
    // heard of since its last read: a finish heard before any list was kept
    // had no list to keep it.
    function rememberGames(rows, ageMs, read, receivedAtMs, finishedIds) {
        var last = lastGames
        var finished = last ? last.finished : []
        var heard = (Array.isArray(finishedIds) ? finishedIds : []).filter(function(id) {
            return finished.indexOf(id) === -1
        })
        if (heard.length > 0) finished = finished.concat(heard).slice(-128)
        var listed = Array.isArray(rows) ? rows : []
        var games = listed.filter(function(game) {
            return game && finished.indexOf(game.game_id) === -1
        })
        var clocks = {}
        games.forEach(function(game) { state.recordGameClock(clocks, game, ageMs, receivedAtMs) })
        var unlisted = read ? read.unlisted_my_turn : last ? last.unlistedMyTurn : 0
        lastGames = {
            games: games,
            clocks: clocks,
            finished: read ? finished.filter(function(id) {
                return listed.some(function(game) { return game && game.game_id === id })
            }) : finished,
            moreOnLichess: read ? read.more_on_lichess === true : !!last && last.moreOnLichess === true,
            unlistedMyTurn: Number.isInteger(unlisted) && unlisted > 0 ? unlisted : 0
        }
    }
}
