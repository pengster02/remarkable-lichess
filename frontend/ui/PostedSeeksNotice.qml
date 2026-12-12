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
    readonly property var days: seeks.map(function(seek) { return seek.days })

    visible: seeks.length > 0
    title: seeks.length === 1
        ? "Seek posted: " + (days[0] === 1 ? "1 day" : days[0] + " days") + " per move"
        : seeks.length + " seeks posted: " + days.join(", ") + " days per move"
    text: seeks.length === 1
        ? "The game appears here when someone joins. Cancel it on lichess.org."
        : "Each game appears here when someone joins. Cancel them on lichess.org."
    actionText: "Dismiss"

    function refresh() {
        notice.seeks = SeekMemory.postedSeeks()
    }

    onActionClicked: {
        SeekMemory.forgetPostedSeeks()
        notice.seeks = []
    }
}
