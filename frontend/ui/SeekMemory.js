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
// game's clock does: its days are the fewest that a posted seek offers and
// that hold secondsLeft (a minute of slack for rounding). The oldest such
// seek goes. One still being sent is marked, so its answer records nothing.
// Returns whether a seek was retired.
function retireJoinedSeek(secondsLeft) {
    if (typeof secondsLeft !== "number" || !(secondsLeft > 0)) return false
    function holds(days) { return days * 86400 + 60 >= secondsLeft }
    var fewest = -1
    posted.forEach(function(seek) {
        if (holds(seek.days) && (fewest === -1 || seek.days < fewest)) fewest = seek.days
    })
    if (fewest !== -1) {
        var index = posted.findIndex(function(seek) { return seek.days === fewest })
        posted = posted.slice(0, index).concat(posted.slice(index + 1))
        return true
    }
    var sending = null
    posting.forEach(function(known) {
        if (!known.joined && holds(known.days) && (sending === null || known.days < sending.days)) sending = known
    })
    if (sending === null) return false
    sending.joined = true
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
}
