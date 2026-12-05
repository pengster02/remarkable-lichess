.pragma library

// New game's last setup (mode, clock, rated, color, computer level and
// opponent) for the rest of the app session. The Loader recreates the screen
// on every visit, so its own properties start over; a library script lives as
// long as the QML engine. Nothing is written to disk: a restart, like
// Lichess's own setup forms, starts from the defaults again.
var saved = null

function remember(choices) {
    saved = Object.assign({}, choices)
}

// A copy, so a screen cannot change the memory without remember().
function recall() {
    return saved ? Object.assign({}, saved) : null
}

// Tests and account changes start from the defaults.
function reset() {
    saved = null
}
