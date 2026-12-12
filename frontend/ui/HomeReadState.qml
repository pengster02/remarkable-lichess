import QtQuick 2.5
import "SteadyClock.js" as SteadyClock

QtObject {
    id: state
    // A retained screen would keep retrying offscreen. Remembering notices alone loses clocks and cards.
    property var gamesWait: null
    property var ratingsWait: null
    property var startup: null
    // The game list drops finished IDs after a read. A screen-local set also
    // forgets them on navigation, so keep scheduled and excluded updates here.
    property var ratingsSeenGameIds: []

    function reset() {
        gamesWait = null
        ratingsWait = null
        startup = null
        ratingsSeenGameIds = []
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
        }
    }

    function mergePreview(games, clocks, game, receivedAt) {
        var next = games.slice()
        var index = next.findIndex(function(row) { return row.game_id === game.game_id })
        if (index === -1) next.push(game)
        else next[index] = game
        var nextClocks = Object.assign({}, clocks)
        delete nextClocks[game.game_id]
        recordGameClock(nextClocks, game, 0, receivedAt)
        return {games: next, clocks: nextClocks}
    }

    // When a saved wait still ends. One saved before the wall clock was set
    // back would last longer by as much, so it keeps at most what was left
    // of it when it was saved.
    function retryAtFor(wait, now) {
        return Math.min(wait.retryAt, now + Math.max(0, wait.retryAt - wait.savedAt))
    }

    function stageStartup(reply) {
        // Waits keep wall-clock deadlines; game clocks age in SteadyClock's frame.
        startup = {reply: reply, receivedAt: Date.now(), clocksReceivedAt: SteadyClock.now()}
    }

    function restoreStartup(username) {
        var staged = startup
        startup = null
        if (!staged || staged.reply.username !== username) return
        var receivedAt = staged.receivedAt
        var games = staged.reply.games
        var ratings = staged.reply.ratings
        if (games && games.retry_after_ms > 0) {
            var cache = games.cached_games
            var rows = cache ? cache.games : []
            var clocks = {}
            rows.forEach(function(game) {
                state.recordGameClock(clocks, game, cache.age_ms, staged.clocksReceivedAt)
            })
            gamesWait = {retryAt: Math.min(Number.MAX_SAFE_INTEGER, receivedAt + games.retry_after_ms),
                         savedAt: receivedAt, message: games.message, games: rows, clocks: clocks, finished: []}
        }
        if (ratings && ratings.retry_after_ms > 0) {
            ratingsWait = {retryAt: Math.min(Number.MAX_SAFE_INTEGER, receivedAt + ratings.retry_after_ms),
                           savedAt: receivedAt, message: ratings.message, ratings: ratings.ratings}
        }
    }

    function applyGameEvent(msg, receivedAtMs) {
        if (msg.type === "GameFinished" && (msg.rated === false || msg.aborted === true))
            rememberRatingGame(msg.game_id)
        var wait = gamesWait
        if (!wait) return
        if (msg.type === "GameFinished") {
            if (msg.metadata_only === true) return
            if (wait.finished.indexOf(msg.game_id) !== -1) return
            var finished = wait.finished.concat([msg.game_id]).slice(-128)
            var clocks = Object.assign({}, wait.clocks)
            delete clocks[msg.game_id]
            gamesWait = Object.assign({}, wait, {
                games: wait.games.filter(function(game) { return game.game_id !== msg.game_id }),
                finished: finished,
                clocks: clocks
            })
            return
        }
        var game = msg.type === "HomeGameUpdated" ? msg.game : msg.home_game
        if (!game || wait.finished.indexOf(game.game_id) !== -1) return
        gamesWait = Object.assign({}, wait, mergePreview(wait.games, wait.clocks, game, receivedAtMs))
    }
}
