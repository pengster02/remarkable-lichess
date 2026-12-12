.pragma library

// Release-judged swipes, shared by EinkPagedFlickable (west turns to the
// next page, east to the previous one, as KOReader's menus do) and main.qml
// (a diagonal swipe refreshes the window, KOReader's short_diagonal_swipe).
// As in Oxide's gesture area, a swipe is judged once, from where it was
// pressed and where it was released: nothing follows the finger, so a swipe
// costs one refresh, not one per dragged frame.
//
// Thresholds are Theme tokens (`swipe4` block): swipeEdgeMargin,
// swipeMinDistance and swipeDirectionRatio.

// The scene's root item: the window's content item, the whole screen on the
// tablet, so the edge band below is measured from the screen's edges.
function sceneRoot(item) {
    while (item && item.parent) item = item.parent
    return item
}

// AppLoad and the system own swipes that start at a screen edge (Oxide
// leaves them a 100 px band), so a press inside that band is never a swipe.
function inEdgeBand(root, x, y, band) {
    return !root || x < band || y < band || x > root.width - band || y > root.height - band
}

// A page swipe travels at least `minDistance` across and more than `ratio`
// times as far across as down. Returns -1 for west (next page), 1 for east
// (previous page) and 0 for anything else, which stays a tap or nothing.
function pageSwipeDirection(dx, dy, minDistance, ratio) {
    if (Math.abs(dx) < minDistance || Math.abs(dx) <= ratio * Math.abs(dy)) return 0
    return dx < 0 ? -1 : 1
}

// A diagonal swipe travels at least `minDistance` both across and down, and
// neither by more than `ratio` times the other, so it never overlaps a page
// swipe (which needs more than `ratio` times).
function isDiagonalSwipe(dx, dy, minDistance, ratio) {
    var across = Math.abs(dx)
    var down = Math.abs(dy)
    return across >= minDistance && down >= minDistance &&
        across <= ratio * down && down <= ratio * across
}

// Text fields own horizontal drags (they select text) and boards own every
// drag (a drag is a move), so a swipe never starts on either. A board's
// squares say so with `blocksSwipes`; a board's input area, like any
// MouseArea that keeps its own drags, sets preventStealing.
function ownsItsDrags(item) {
    if (item.blocksSwipes === true) return true
    if ("cursorPosition" in item && "selectByMouse" in item) return true
    return isMouseArea(item) && item.preventStealing === true
}

function isMouseArea(item) {
    return "preventStealing" in item && "pressAndHoldInterval" in item
}

// MouseAreas (left button) and buttons (T.Button, T.AbstractButton) are the
// app's only items that take a press.
function takesPresses(item) {
    if (isMouseArea(item)) return (item.acceptedButtons & 1) !== 0
    return "autoRepeat" in item && "checkable" in item && "pressed" in item
}

// Children bottom to top: by z, then by declaration, as Qt paints them.
function paintOrder(item) {
    var children = []
    var list = item.children
    for (var i = 0; i < list.length; ++i) children.push({item: list[i], index: i})
    children.sort(function(a, b) { return (a.item.z - b.item.z) || (a.index - b.index) })
    return children.map(function(entry) { return entry.item })
}

// Only items that hold the point, or that have no size of their own (plain
// wrappers whose children carry the geometry), are searched, so judging a
// press stays cheap. A disabled item takes no press, but a board in it still
// blocks swipes: a drag there is never a page turn or a refresh.
function visit(item, x, y, stopAt, disabled) {
    if (!item.visible) return null
    var inside = item.contains(item.mapFromItem(null, x, y))
    if (!inside && (item.clip || (item.width > 0 && item.height > 0))) return null
    disabled = disabled || !item.enabled
    var children = paintOrder(item)
    var i = children.length - 1
    // Children with z >= 0 sit above their parent, the rest below it.
    for (; i >= 0 && children[i].z >= 0; --i) {
        var above = visit(children[i], x, y, stopAt, disabled)
        if (above) return above
    }
    if (inside) {
        if (item.blocksSwipes === true) return {kind: "exempt", item: item}
        if (!disabled) {
            if (item === stopAt) return {kind: "stop", item: item}
            if (ownsItsDrags(item)) return {kind: "exempt", item: item}
            if (takesPresses(item)) return {kind: "input", item: item}
        }
    }
    for (; i >= 0; --i) {
        var below = visit(children[i], x, y, stopAt, disabled)
        if (below) return below
    }
    return null
}

// What a press at scene point (x, y) lands on, picked the way Qt Quick picks
// a pointer target: the topmost visible, enabled item that takes it. The
// first match from the top is {kind: "exempt", item} for a text field or a
// board (ownsItsDrags; a board even when disabled), {kind: "input", item}
// for a MouseArea or button, or
// {kind: "stop", item} on reaching `stopAt` itself (nothing above it took
// the press); null when there is none.
function pressTarget(root, x, y, stopAt) {
    return root ? visit(root, x, y, stopAt || null, false) : null
}
