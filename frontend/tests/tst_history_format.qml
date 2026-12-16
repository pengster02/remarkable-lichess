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
            {tag: "a minute to the millisecond", at: now - minute, label: "1 min ago"},
            {tag: "minutes", at: now - 12 * minute, label: "12 min ago"},
            {tag: "one hour", at: now - hour, label: "1 hour ago"},
            {tag: "hours today", at: now - 5 * hour, label: "5 hours ago"},
            {tag: "yesterday evening", at: new Date(2026, 10, 28, 23, 0).getTime(), label: "Yesterday"},
            {tag: "days", at: new Date(2026, 10, 26, 9, 0).getTime(), label: "3 days ago"},
            {tag: "last day of the week", at: new Date(2026, 10, 23, 9, 0).getTime(), label: "6 days ago"},
            {tag: "a week ago", at: new Date(2026, 10, 22, 9, 0).getTime(),
                label: Qt.formatDate(new Date(2026, 10, 22), "d MMM")},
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

    function test_metaLabelNamesTheTimeControl_data() {
        return [
            {tag: "clock after the speed", game: {your_color: "white", speed: "blitz", rated: true,
                clock_initial_seconds: 180, clock_increment_seconds: 2}, label: "White · Blitz 3+2 · Rated"},
            {tag: "variant after the clock", game: {your_color: "black", speed: "bullet", variant: "crazyhouse",
                rated: false, clock_initial_seconds: 60, clock_increment_seconds: 0},
                label: "Black · Bullet 1+0 · Crazyhouse · Casual"},
            {tag: "correspondence days", game: {your_color: "white", speed: "correspondence", rated: true,
                days_per_turn: 3}, label: "White · Correspondence · 3 days · Rated"}
        ]
    }

    function test_metaLabelNamesTheTimeControl(data) {
        compare(format.metaLabel(data.game), data.label)
    }

    // Lichess's own notation (scalachess Clock.Config.limitString).
    function test_clockLimitLabel_data() {
        return [
            {tag: "no initial time", seconds: 0, label: "0"},
            {tag: "quarter minute", seconds: 15, label: "¼"},
            {tag: "half minute", seconds: 30, label: "½"},
            {tag: "three quarters", seconds: 45, label: "¾"},
            {tag: "one minute", seconds: 60, label: "1"},
            {tag: "ninety seconds", seconds: 90, label: "1.5"},
            {tag: "odd seconds", seconds: 20, label: "0.33"},
            {tag: "ten minutes", seconds: 600, label: "10"},
            {tag: "three hours", seconds: 10800, label: "180"}
        ]
    }

    function test_clockLimitLabel(data) {
        compare(format.clockLimitLabel(data.seconds), data.label)
    }

    function test_speedWithTimeControl_data() {
        return [
            {tag: "blitz", game: {speed: "blitz", clock_initial_seconds: 180, clock_increment_seconds: 2},
                label: "Blitz 3+2"},
            {tag: "rapid", game: {speed: "rapid", clock_initial_seconds: 600, clock_increment_seconds: 5},
                label: "Rapid 10+5"},
            {tag: "half-minute bullet", game: {speed: "bullet", clock_initial_seconds: 30, clock_increment_seconds: 0},
                label: "Bullet ½+0"},
            {tag: "quarter-minute ultrabullet", game: {speed: "ultraBullet", clock_initial_seconds: 15,
                clock_increment_seconds: 0}, label: "UltraBullet ¼+0"},
            {tag: "increment only", game: {speed: "bullet", clock_initial_seconds: 0, clock_increment_seconds: 1},
                label: "Bullet 0+1"},
            {tag: "correspondence", game: {speed: "correspondence", days_per_turn: 3},
                label: "Correspondence · 3 days"},
            {tag: "one day", game: {speed: "correspondence", days_per_turn: 1}, label: "Correspondence · 1 day"},
            {tag: "unlimited correspondence", game: {speed: "correspondence"}, label: "Correspondence · Unlimited"},
            {tag: "older backend", game: {speed: "blitz"}, label: "Blitz"},
            {tag: "terms without a speed", game: {clock_initial_seconds: 180, clock_increment_seconds: 2},
                label: "3+2"},
            {tag: "half a clock", game: {speed: "blitz", clock_initial_seconds: 180}, label: "Blitz"},
            {tag: "malformed clock", game: {speed: "blitz", clock_initial_seconds: -60, clock_increment_seconds: 2},
                label: "Blitz"},
            {tag: "fractional clock", game: {speed: "blitz", clock_initial_seconds: 180.5,
                clock_increment_seconds: 2}, label: "Blitz"},
            {tag: "text clock", game: {speed: "blitz", clock_initial_seconds: "180", clock_increment_seconds: 2},
                label: "Blitz"},
            {tag: "zero days", game: {speed: "correspondence", days_per_turn: 0}, label: "Correspondence · Unlimited"},
            {tag: "days beside half a clock", game: {speed: "correspondence", clock_initial_seconds: 180,
                days_per_turn: 3}, label: "Correspondence · 3 days"},
            {tag: "nothing known", game: {}, label: ""}
        ]
    }

    function test_speedWithTimeControl(data) {
        compare(format.speedWithTimeControl(data.game), data.label)
    }

    // A fixed advance per character stands in for font metrics.
    function charWidths(text) { return text.length * 10 }

    function test_fitsLinesWrapsAtSpaces() {
        verify(format.fitsLines("aaa bbb ccc", 70, 2, charWidths))
        verify(!format.fitsLines("aaa bbb ccc", 70, 1, charWidths))
        verify(format.fitsLines("aaa bbb ccc", 110, 1, charWidths))
        // A word wider than the line cannot wrap.
        verify(!format.fitsLines("aaaaaaaa bb", 70, 3, charWidths))
        verify(!format.fitsLines("bb aaaaaaaa", 70, 3, charWidths))
        verify(format.fitsLines("", 70, 1, charWidths))
    }

    // Only the space after each separator stays breakable.
    function test_wrapBetweenPartsKeepsEachPartWhole() {
        var n = String.fromCharCode(160)
        compare(format.wrapBetweenParts("White · Blitz 3+2 · King of the Hill · Rated"),
                "White" + n + "· Blitz" + n + "3+2" + n + "· King" + n + "of" + n + "the" + n + "Hill" + n + "· Rated")
        compare(format.wrapBetweenParts("Correspondence"), "Correspondence")
        compare(format.wrapBetweenParts(""), "")
    }

    function test_fitAtWordBoundary_data() {
        var opening = "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation"
        return [
            {tag: "fits unchanged", text: opening, limit: 80, label: opening},
            {tag: "cut between words", text: opening, limit: 40, label: "Queen's Gambit Declined: Orthodox…"},
            {tag: "separator goes with the cut", text: opening, limit: 26, label: "Queen's Gambit Declined…"},
            {tag: "after the termination", text: "Checkmate · Ruy Lopez: Closed", limit: 12, label: "Checkmate…"},
            {tag: "one long word is left to the text's own elide", text: "Supercalifragilistic", limit: 8,
                label: "Supercalifragilistic"},
            {tag: "empty", text: "", limit: 8, label: ""}
        ]
    }

    function test_fitAtWordBoundary(data) {
        compare(format.fitAtWordBoundary(data.text, function(candidate) {
            return candidate.length <= data.limit
        }), data.label)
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
            // As Lichess writes an unchanged rating, and as Review's header does.
            {tag: "no change", game: {rating_diff: 0, rated: true}, label: "±0"},
            {tag: "unknown", game: {rating_diff: null}, label: ""},
            {tag: "not a number", game: {rating_diff: "7"}, label: ""},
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
