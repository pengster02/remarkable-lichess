import QtQuick 2.5
import "SeekMemory.js" as SeekMemory

// Home's note about correspondence seeks posted from New game. A seek stays
// open on Lichess until someone joins and the API documents no way to cancel
// it, so the note says where to do that and stays until it is dismissed.
HomeNotice {
    id: notice
    // Read when Home opens; New game records each seek before it goes there,
    // and Home refreshes it for one posted after New game closed.
    property var seeks: SeekMemory.postedSeeks()
    // Each length once, shortest first: two 1-day seeks read "1 day", not
    // "1, 1 days"; the count in front says how many there are.
    readonly property var days: seeks.map(function(seek) { return seek.days })
        .filter(function(day, index, all) { return all.indexOf(day) === index })
        .sort(function(a, b) { return a - b })

    visible: seeks.length > 0
    title: (seeks.length === 1 ? "Seek posted: " : seeks.length + " seeks posted: ") + daysText() + " per move"
    text: seeks.length === 1
        ? "The game appears here when someone joins. Cancel it on lichess.org."
        : "Each game appears here when someone joins. Cancel them on lichess.org."
    actionText: "Dismiss"

    function daysText() {
        var words = days.map(String)
        var list = words.length < 2 ? words.join("")
            : words.slice(0, -1).join(", ") + " and " + words[words.length - 1]
        return list + (words.length === 1 && days[0] === 1 ? " day" : " days")
    }

    function refresh() {
        notice.seeks = SeekMemory.postedSeeks()
    }

    onActionClicked: {
        SeekMemory.forgetPostedSeeks()
        notice.seeks = []
    }
}
