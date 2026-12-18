.pragma library

// Review options' "Show arrows" for the rest of the app session. The Loader
// recreates Review for every game, so its own properties start over; a
// library script lives as long as the QML engine. Nothing is written to
// disk: a restart starts with arrows on again, as reset() does, so the
// tests of reset() pin what a fresh session shows.
var arrowsShownAtStart = true
var arrowsShown = arrowsShownAtStart

function showArrows() {
    return arrowsShown
}

function setShowArrows(shown) {
    arrowsShown = shown === true
}

// Tests start from the default.
function reset() {
    arrowsShown = arrowsShownAtStart
}
