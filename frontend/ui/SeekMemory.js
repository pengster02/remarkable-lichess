.pragma library

// New game's last setup (mode, clock or days per move, rated, color, computer
// level, opponent, and Quick pairing's opponent rating range as ±points, 0
// for any) for the rest of the app session. The Loader recreates
// the screen on every visit, so its own properties start over; a library
// script lives as long as the QML engine. Nothing is written to disk: a
// restart, like Lichess's own setup forms, starts from the defaults again.
var saved = null

// Lichess's days per move for correspondence (lila's DaysPerTurn options).
var correspondenceDays = [1, 2, 3, 5, 7, 10, 14]

// Correspondence seeks posted this session, [{id, days}], for Home's notice.
// They stay open on Lichess until someone joins, and the app cannot cancel
// them, so the notice lasts until it is dismissed or the account changes.
var posted = []

// Correspondence seeks sent but not yet answered, [{requestId, days, sentAt}].
// New game can close while one is sent, and Lichess may still post it; the
// app then records the answer here so Home's notice names it.
var posting = []
// The backend gives up on the POST after 20 s (ONE_SHOT_REQUEST_TIMEOUT in
// client.rs). An entry this old has no answer coming, say after a backend
// restart, and must not hold New game back.
var postingLifetimeMs = 45000
// Entries past their lifetime still record a late answer: the lifetime is
// measured on the wall clock, which can jump forward while a post is out.
// New game's hold keeps posts to about one at a time, so a few suffice.
var postingLimit = 8

// A correspondence seek that failed after New game closed, {days, message},
// for Home to say it was not posted. A new post supersedes it.
var failedPost = null

// The game a result card's Rematch or New opponent asked for, until the New
// game screen it opens takes it. Board and New game are separate Loader
// screens, so the request waits here rather than in either one.
var queued = null

function remember(choices) {
    saved = Object.assign({}, choices)
}

// A copy, so a screen cannot change the memory without remember().
function recall() {
    return saved ? Object.assign({}, saved) : null
}

function rememberPostedSeek(seek) {
    if (posted.some(function(known) { return known.id === seek.id })) return
    posted = posted.concat([{id: seek.id, days: seek.days}])
}

function postedSeeks() {
    return posted.map(function(seek) { return Object.assign({}, seek) })
}

function forgetPostedSeeks() {
    posted = []
}

// Someone joined a correspondence seek: Lichess has used it up, so Home
// stops naming it. Lichess's gameStart names no days per move, but the new
// game's clock does: the seek that goes is the one with the fewest days that
// hold secondsLeft (a minute of slack for rounding), the oldest of those,
// posted or still being sent. A seek still being sent is marked, so its
// answer records nothing. Without a clock (the poster got Black and the
// joiner moves first) a join is matched only when every seek offers the
// same days. Returns whether a seek was retired.
function retireJoinedSeek(secondsLeft) {
    var clock = typeof secondsLeft === "number" && secondsLeft > 0
    var candidates = posted.map(function(seek) { return {seek: seek, posted: true} })
        .concat(posting.filter(function(known) { return !known.joined })
            .map(function(known) { return {seek: known, posted: false} }))
    if (candidates.length === 0) return false
    if (!clock && candidates.some(function(candidate) { return candidate.seek.days !== candidates[0].seek.days }))
        return false
    var best = null
    candidates.forEach(function(candidate) {
        if (clock && candidate.seek.days * 86400 + 60 < secondsLeft) return
        if (best === null || candidate.seek.days < best.seek.days) best = candidate
    })
    if (best === null) return false
    if (best.posted) posted = posted.filter(function(seek) { return seek !== best.seek })
    else best.seek.joined = true
    return true
}

// A real-time seek the player stopped, or that ended, {preferences, until}.
// Lichess can pair it just before the cancel lands, and the game then waits
// on the first move. Lichess's site opens such a game; so does the app, for
// a matching lobby start within closedSeekWindowMs.
var closedSeek = null
var closedSeekWindowMs = 20000

// Whether a lobby start fits a seek's terms (fields Lichess leaves out fit).
function seekMatches(preferences, game) {
    return !!preferences &&
        (typeof game.rated !== "boolean" || game.rated === preferences.rated) &&
        (!game.color || preferences.color === "random" || game.color === preferences.color) &&
        (!game.speed || game.speed === preferences.speed)
}

function rememberClosedSeek(preferences, now) {
    closedSeek = preferences
        ? {preferences: Object.assign({}, preferences), until: (now === undefined ? Date.now() : now) + closedSeekWindowMs}
        : null
}

// Taken once, by the first matching start in the window. A clock set back
// leaves the window's age unknown, so it closes.
function takeClosedSeekMatch(game, now) {
    if (!closedSeek) return false
    var at = now === undefined ? Date.now() : now
    if (at > closedSeek.until || at < closedSeek.until - closedSeekWindowMs) {
        closedSeek = null
        return false
    }
    if (!seekMatches(closedSeek.preferences, game)) return false
    closedSeek = null
    return true
}

// A real-time challenge whose answer was lost, {terms, until}: Lichess
// keeps a challenge for about 20 s after its request's stream stops, so the
// friend may still accept it, and the game then waits on the first move.
// A start against that player on the challenge's terms within
// closedSeekWindowMs opens, as a closed seek's late match does.
var lostChallenge = null

// Whether a start fits a challenge's terms: not a lobby or event pairing,
// against the player challenged (Lichess names are case-blind), and the
// challenge's clock speed, rated and color where Lichess gives them.
function lostChallengeMatches(terms, game) {
    var summary = game.home_game
    var opponent = summary && typeof summary.opponent_name === "string" ? summary.opponent_name : ""
    return !!terms && game.from_lobby !== true && game.from_realtime_lobby !== true && !game.paired_event &&
        opponent.length > 0 && opponent.toLowerCase() === terms.opponent.toLowerCase() &&
        (typeof game.rated !== "boolean" || game.rated === terms.rated) &&
        (!game.color || terms.color === "random" || game.color === terms.color) &&
        (!game.speed || game.speed === terms.speed)
}

function rememberLostChallenge(terms, now) {
    lostChallenge = terms
        ? {terms: Object.assign({}, terms), until: (now === undefined ? Date.now() : now) + closedSeekWindowMs}
        : null
}

// Taken once, like the closed seek.
function takeLostChallengeMatch(game, now) {
    if (!lostChallenge) return false
    var at = now === undefined ? Date.now() : now
    if (at > lostChallenge.until || at < lostChallenge.until - closedSeekWindowMs) {
        lostChallenge = null
        return false
    }
    if (!lostChallengeMatches(lostChallenge.terms, game)) return false
    lostChallenge = null
    return true
}

function rememberPostingSeek(requestId, days, now) {
    posting = posting.filter(function(known) { return known.requestId !== requestId })
        .concat([{requestId: requestId, days: days, sentAt: now === undefined ? Date.now() : now}])
        .slice(-postingLimit)
    failedPost = null
}

// Lichess refuses any new game while a post is being sent, so New game
// says so itself rather than sending a request bound to fail. An entry
// past its lifetime stops holding New game back for good but is kept for
// its answer. One sent "later than now" means the clock went back, and its
// age is unknown: it stops holding too, as holding on could block New game
// with nothing in flight. The backend still refuses a second creation while
// a post is out, with its own reason.
function hasPostingSeek(now) {
    var at = now === undefined ? Date.now() : now
    var holding = false
    posting.forEach(function(known) {
        if (known.sentAt > at || at - known.sentAt >= postingLifetimeMs) known.expired = true
        if (!known.expired) holding = true
    })
    return holding
}

// How long the posts still holding New game back hold, in ms (0: none). A
// post sent "later than now" holds no longer, as in hasPostingSeek.
function postingHoldRemainingMs(now) {
    var at = now === undefined ? Date.now() : now
    if (!hasPostingSeek(at)) return 0
    return posting.reduce(function(longest, known) {
        return known.expired ? longest : Math.max(longest, known.sentAt + postingLifetimeMs - at)
    }, 0)
}

// lila refuses a correspondence seek while the account plays as many games
// as it allows (Processor.createSeekIfAllowed: maxPlaying, 200 today) with
// these bare words. The app's own words name no count, so a change at
// Lichess leaves them true.
function seekRefusalText(message) {
    if (/^Already playing too many games\.?$/i.test(message || ""))
        return "This account is playing as many games as Lichess allows. Finish one first."
    // lila's NoCurrentGame (CtrlFilters): no seek while a game with a clock
    // against a person is on your move or was moved in the last 15 s, with
    // 403 "You are already playing NAME" (Namer: "Anon." for no account).
    var playing = /^You are already playing (.+)$/i.exec(message || "")
    if (playing) {
        var name = playing[1] === "Anon." ? "an anonymous player" : playing[1].replace(/\.$/, "")
        return "Lichess won't pair you while your game against " + name + " is going on. Finish it first."
    }
    return message
}

// lila refuses a challenge to a name with no enabled account behind it, none
// or a closed one, with "No such user: NAME" (Challenge.apiCreate). New game
// says it in a sentence, with the way on.
function challengeRefusalText(message) {
    var unknown = /^No such user: (.+?)\.?$/i.exec(message || "")
    return unknown ? "Lichess has no active account named " + unknown[1] + ". Check the username." : message
}

function rememberFailedPost(days, message) {
    failedPost = {days: days, message: message || ""}
}

function lastFailedPost() {
    return failedPost ? Object.assign({}, failedPost) : null
}

function forgetFailedPost() {
    failedPost = null
}

// Taken once, by whichever answer arrives first: {requestId, days} or null.
function takePostingSeek(requestId) {
    var found = null
    posting = posting.filter(function(known) {
        if (known.requestId !== requestId) return true
        found = {requestId: known.requestId, days: known.days}
        if (known.joined) found.joined = true
        return false
    })
    return found
}

// The answer to a seek this session sent: records it as posted, and says
// whether it was one. Days Lichess does not offer keep the days sent.
function recordPostedSeek(requestId, seekId, days) {
    var sent = takePostingSeek(requestId)
    if (!sent || !seekId) return false
    if (sent.joined) return true
    rememberPostedSeek({id: seekId, days: correspondenceDays.indexOf(days) !== -1 ? days : sent.days})
    return true
}

function queueGame(request) {
    queued = Object.assign({}, request)
}

function hasQueuedGame() {
    return queued !== null
}

// Taken once: going back to New game later shows the setup, not a resend.
function takeQueuedGame() {
    var request = queued
    queued = null
    return request
}

// Tests and account changes start from the defaults.
function reset() {
    saved = null
    posted = []
    posting = []
    failedPost = null
    queued = null
    closedSeek = null
    lostChallenge = null
}
