import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "HistoryFormat"

    HistoryFormat { id: format }

    // Local wall-clock times, so calendar-day rules hold in any time zone.
    readonly property double now: new Date(2026, 10, 29, 15, 0).getTime()

    function test_dateLabel_data() {
        var minute = 60000
        var hour = 60 * minute
        return [
            {tag: "seconds ago", at: now - 30000, label: "Just now"},
            {tag: "small clock skew", at: now + 20000, label: "Just now"},
            {tag: "minutes", at: now - 12 * minute, label: "12 min ago"},
            {tag: "one hour", at: now - hour, label: "1 hour ago"},
            {tag: "hours today", at: now - 5 * hour, label: "5 hours ago"},
            {tag: "yesterday evening", at: new Date(2026, 10, 28, 23, 0).getTime(), label: "Yesterday"},
            {tag: "days", at: new Date(2026, 10, 26, 9, 0).getTime(), label: "3 days ago"},
            {tag: "last day of the week", at: new Date(2026, 10, 23, 9, 0).getTime(), label: "6 days ago"},
            {tag: "earlier this year", at: new Date(2026, 9, 12, 9, 0).getTime(),
                label: Qt.formatDate(new Date(2026, 9, 12), "d MMM")},
            {tag: "an earlier year", at: new Date(2025, 2, 3, 9, 0).getTime(),
                label: Qt.formatDate(new Date(2025, 2, 3), "d MMM yyyy")},
            {tag: "future beyond skew", at: now + 2 * 86400000,
                label: Qt.formatDate(new Date(now + 2 * 86400000), "d MMM yyyy")},
            {tag: "missing", at: undefined, label: ""},
            {tag: "not a number", at: NaN, label: ""},
            {tag: "outside the date range", at: 8640000000000001, label: ""}
        ]
    }

    function test_dateLabel(data) {
        compare(format.dateLabel(data.at, now), data.label)
    }

    function test_dateLabelAfterMidnightUsesTheCalendarDay() {
        var justAfterMidnight = new Date(2026, 10, 29, 1, 0).getTime()
        compare(format.dateLabel(new Date(2026, 10, 28, 23, 0).getTime(), justAfterMidnight), "Yesterday")
        compare(format.dateLabel(new Date(2026, 10, 29, 0, 10).getTime(), justAfterMidnight), "50 min ago")
    }

    function test_metaLabel_data() {
        return [
            {tag: "side, speed, mode", game: {your_color: "white", speed: "blitz", rated: true},
                label: "White · Blitz · Rated"},
            {tag: "variant before mode", game: {your_color: "black", speed: "bullet", variant: "crazyhouse",
                rated: false}, label: "Black · Bullet · Crazyhouse · Casual"},
            {tag: "standard variant is implied", game: {speed: "rapid", variant: "standard"}, label: "Rapid"},
            {tag: "unverified side is omitted", game: {your_color: "purple", speed: "rapid"}, label: "Rapid"},
            {tag: "malformed mode is omitted", game: {speed: "rapid", rated: "false"}, label: "Rapid"},
            {tag: "nothing known", game: {}, label: ""}
        ]
    }

    function test_metaLabel(data) {
        compare(format.metaLabel(data.game), data.label)
    }

    function test_detailsLabel_data() {
        return [
            {tag: "termination and opening", game: {result: "win", termination: "Checkmate",
                opening_name: "Ruy Lopez: Closed"}, label: "Checkmate · Ruy Lopez: Closed"},
            {tag: "draw does not repeat itself", game: {result: "draw", termination: "Draw"}, label: ""},
            {tag: "aborted does not repeat itself", game: {result: "aborted", termination: "Aborted"}, label: ""},
            {tag: "blank opening", game: {result: "loss", termination: "Resignation", opening_name: "  "},
                label: "Resignation"},
            {tag: "opening only", game: {result: "win", opening_name: "French Defense"}, label: "French Defense"}
        ]
    }

    function test_detailsLabel(data) {
        compare(format.detailsLabel(data.game), data.label)
    }

    function test_ratingChangeLabel_data() {
        return [
            {tag: "gain", game: {rating_diff: 7}, label: "+7"},
            {tag: "loss uses a typographic minus", game: {rating_diff: -12}, label: "−12"},
            {tag: "no change", game: {rating_diff: 0, rated: true}, label: "0"},
            {tag: "unknown", game: {rating_diff: null}, label: ""},
            {tag: "casual", game: {rating_diff: 9, rated: false}, label: ""},
            {tag: "aborted", game: {rating_diff: 0, result: "aborted"}, label: ""}
        ]
    }

    function test_ratingChangeLabel(data) {
        compare(format.ratingChangeLabel(data.game), data.label)
    }

    function test_resultMarkerNeedsThePlayersPerspective_data() {
        return [
            {tag: "win", result: "win", marker: "win"},
            {tag: "loss", result: "loss", marker: "loss"},
            {tag: "draw", result: "draw", marker: "draw"},
            {tag: "aborted", result: "aborted", marker: "aborted"},
            {tag: "neutral winner", result: "white", marker: ""},
            {tag: "other status", result: "noStart", marker: ""}
        ]
    }

    function test_resultMarkerNeedsThePlayersPerspective(data) {
        compare(format.resultMarker(data.result), data.marker)
    }
}
