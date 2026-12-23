import QtQuick 2.9

AppDialog {
    id: dialog
    objectName: "openingExplorerDialog"
    title: "Opening explorer"
    pageByRow: true
    property string database: "masters"
    // False for a Chess960 game: only Lichess's own games are offered.
    property bool mastersOffered: true
    property var lookup: null
    property bool coolingDown: false
    property string cooldownMessage: ""
    property bool canTryMove: false
    readonly property var statistics: lookup && lookup.phase === "ready" ? lookup.data : null
    // Wide enough for the widest move listed at the smallest size its row
    // shrinks to. A promotion with check ("gxh8=Q+") or a queen named by its
    // square ("Qh4xe1+") needs up to 139 px in bold at 30 px, and the
    // standard column leaves 130 (round 225); the bar beside it gives way.
    // Measured as Text lays the moves out: under full hinting the advance
    // and a pixel's margin left "exd8=Q#" a pixel short (round 234).
    readonly property real sanColumnWidth: Math.max(theme.touchTarget * 1.6,
                                                    Math.ceil(dialog.sanLines.implicitWidth) + theme.spacingSmall)
    readonly property real gamesColumnWidth: theme.touchTarget * 1.9
    signal databaseSelected(string database)
    signal lookupRequested()
    signal moveSelected(string uci)

    Theme { id: theme; darkMode: dialog.darkMode }
    // OpeningMoveRow's move, bold at the size it fits down to: one line per
    // move listed, so its width is the widest move's (Text lays each line
    // out on its own). A property, not a child, so no page holds it.
    readonly property Text sanLines: Text {
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        font.bold: true
        text: (dialog.statistics ? dialog.statistics.moves : []).map(function(move) {
            return move.san || ""
        }).join("\n")
    }

    function games(stats) {
        return stats.white + stats.draws + stats.black
    }

    // The app's words are English, and Lichess formats numbers by the
    // language of its words, so counts group as English does ("1,234,567")
    // whatever the tablet's language. Qt.formatDate dates are English too.
    readonly property var countLocale: Qt.locale("en_US")

    function gamesLabel(count) {
        return count === 1 ? "1 game" : count.toLocaleString(dialog.countLocale, "f", 0) + " games"
    }

    // The Games column fits seven digits at the body size. Early moves in
    // the Lichess database count hundreds of millions, which shrank under the
    // smallest font: from ten million on, counts read as Lichess abbreviates
    // them ("420M", "1.2B"), never rounded up.
    function gamesCount(count) {
        if (count >= 1e10) return Math.floor(count / 1e9).toLocaleString(dialog.countLocale, "f", 0) + "B"
        if (count >= 1e9) return (Math.floor(count / 1e8) / 10).toLocaleString(dialog.countLocale, "f", 1) + "B"
        if (count >= 1e7) return Math.floor(count / 1e6).toLocaleString(dialog.countLocale, "f", 0) + "M"
        return count.toLocaleString(dialog.countLocale, "f", 0)
    }

    function percentages(move) {
        var total = games(move)
        if (total === 0) return [0, 0, 0]
        // Assign leftover percentage points by remainder. Independent rounding
        // can miss 100, and giving every leftover point to draws distorts the split.
        // Equal remainders go White, Draw, Black: the engine's sort need not
        // keep their order, and the split should not vary with the Qt version.
        var shares = [move.white, move.draws, move.black].map(function(count) { return count / total * 100 })
        var percent = shares.map(Math.floor)
        var remainderOrder = [0, 1, 2].sort(function(a, b) {
            return (shares[b] - percent[b]) - (shares[a] - percent[a]) || a - b
        })
        var leftover = 100 - percent[0] - percent[1] - percent[2]
        for (var index = 0; index < leftover; index++) percent[remainderOrder[index]]++
        return percent
    }

    function results(move) {
        var total = games(move)
        if (total === 0) return "No recorded games"
        var percent = percentages(move)
        return gamesLabel(total) + "\n" +
            percent[0] + "% White · " + percent[1] + "% Draw · " + percent[2] + "% Black"
    }

    SegmentedControl {
        objectName: "openingDatabaseSelector"
        width: parent.width
        visible: dialog.mastersOffered
        darkMode: dialog.darkMode
        value: dialog.database
        options: [{id: "masters", label: "Masters"}, {id: "lichess", label: "Lichess rated"}]
        onSelected: (database) => dialog.databaseSelected(database)
    }

    Text {
        objectName: "openingDatabaseNote"
        width: parent.width
        visible: !dialog.mastersOffered
        text: "Lichess rated Chess960 games"
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: theme.textMuted
        wrapMode: Text.Wrap
    }

    Text {
        objectName: "openingName"
        readonly property var opening: dialog.statistics ? dialog.statistics.opening : null
        width: parent.width
        visible: text.length > 0
        text: opening && opening.name ? (opening.eco ? opening.eco + " · " : "") + opening.name : ""
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
        font.bold: true
        color: theme.text
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
    }

    Text {
        objectName: "openingExplorerStatus"
        width: parent.width
        visible: text.length > 0
        text: {
            if (dialog.statistics) {
                var total = dialog.games(dialog.statistics)
                return total === 0 ? "No games found at this position."
                    : dialog.gamesLabel(total) +
                      (dialog.statistics.moves.length === 0 ? " · No continuations found" : "")
            }
            if (dialog.lookup && dialog.lookup.phase === "pending") return "Loading opening statistics…"
            if (dialog.coolingDown && dialog.cooldownMessage) return dialog.cooldownMessage
            if (dialog.lookup && dialog.lookup.phase === "failed") return dialog.lookup.message
            return dialog.coolingDown ? "Lichess limited opening statistics requests." : ""
        }
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: dialog.lookup && dialog.lookup.phase === "failed" ? theme.errorText : theme.textMuted
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
    }

    AppButton {
        objectName: "openingExplorerRetry"
        width: parent.width
        visible: !dialog.lookup || dialog.lookup.phase === "failed"
        enabled: !dialog.coolingDown
        text: dialog.coolingDown ? (dialog.lookup ? "Retry available shortly" : "Statistics available shortly")
            : dialog.lookup ? "Retry" : "Load statistics"
        onClicked: dialog.lookupRequested()
    }

    // Column captions for the table below, aligned with OpeningMoveRow.
    Item {
        objectName: "openingMovesHeader"
        width: parent.width
        height: Math.ceil(theme.fontSmall * 1.3)
        visible: !!dialog.statistics && dialog.statistics.moves.length > 0

        Text {
            x: theme.spacingSmall
            text: "Move"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
        Text {
            x: dialog.sanColumnWidth
            width: dialog.gamesColumnWidth
            rightPadding: theme.spacingSmall
            horizontalAlignment: Text.AlignRight
            text: "Games"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
        // Its final "k" reaches a pixel past its advance, so a hidden copy
        // gives the width Text lays it out in (round 232).
        Text {
            id: resultsCaption
            visible: false
            textFormat: Text.PlainText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            text: "White · Draw · Black"
        }
        Text {
            objectName: "openingResultsCaption"
            x: dialog.sanColumnWidth + dialog.gamesColumnWidth
            width: parent.width - x
            elide: Text.ElideRight
            // Narrow dialogs name the bar instead of eliding its three sides.
            text: resultsCaption.implicitWidth <= width ? resultsCaption.text : "Results"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
    }

    Repeater {
        model: dialog.statistics ? dialog.statistics.moves : []
        OpeningMoveRow {
            required property var modelData
            objectName: "openingMove-" + modelData.uci
            darkMode: dialog.darkMode
            title: modelData.san
            subtitle: dialog.results(modelData)
            gamesLabel: dialog.gamesCount(dialog.games(modelData))
            shares: dialog.percentages(modelData)
            sanColumnWidth: dialog.sanColumnWidth
            gamesColumnWidth: dialog.gamesColumnWidth
            marker: dialog.canTryMove ? "Try" : ""
            enabled: dialog.canTryMove
            onClicked: dialog.moveSelected(modelData.uci)
        }
    }

    footer: AppButton {
        objectName: "closeOpeningExplorerButton"
        width: parent.width
        text: "Close"
        onClicked: dialog.dismissed()
    }
}
