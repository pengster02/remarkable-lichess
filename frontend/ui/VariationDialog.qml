import QtQuick 2.9
import "VariationTree.js" as VariationTree

AppDialog {
    id: dialog
    objectName: "variationDialog"
    title: "Variations"
    pageByRow: true
    // Arming Delete adds a row; pinned to the top, the rows above it stay
    // where they were instead of moving by half a row.
    verticalAlignment: Qt.AlignTop
    property var lines: []
    // Lines saved at other moves of the game, each with its own ply.
    property var otherLines: []
    property var currentNode: null
    property bool showGamePosition: true
    property string gamePositionLabel: "Starting position"
    // Empty hides the action. It deletes the current move and everything after it.
    property string deleteLabel: ""
    property int deleteCount: 0
    property string storageError: ""
    property bool showRetryLoad: false
    property bool loadingSaved: false
    property bool canRetrySave: false
    signal selected(var nodeIndex)
    signal openedLine(int ply, int nodeIndex)
    signal deleteConfirmed()
    signal retryLoad()
    signal retrySave()

    Theme { id: theme; darkMode: dialog.darkMode }

    // The game ply the lines start from; a row elsewhere carries its own.
    property int linesPly: -1

    // Each line row's title by "ply:node", fitted to the row among every row
    // shown (VariationTree.fittedLine): a long line shows from where it
    // leaves the others instead of reading like them. A row not fitted yet
    // shows its label.
    property var lineTitles: ({})
    readonly property real lineTitleWidth: startRow.titleItem.width
    readonly property string lineFont: theme.fontFamily + " " + theme.fontBody
    // Measured on a Text in the rows' own font, so what fits is what a row
    // lays out whole, whatever the font's hinting. Fitting sets and reads it
    // in a function run on change, not in a binding, so its text can change.
    readonly property Text lineProbe: Text {
        visible: false
        textFormat: Text.PlainText
    }

    // By position as well as ply: the tree keys its roots by both.
    function lineKey(ply, fen, nodeIndex) {
        return ply + ":" + fen + ":" + nodeIndex
    }

    // Whether each text measured fits, by weight, font and room: refitting
    // after one list or the current line changes lays out few texts anew.
    readonly property var fitsMeasured: ({})
    property int fitsMeasuredCount: 0
    function fitsRoom(text, bold, width) {
        var key = (bold ? "b" : "r") + width + "|" + lineFont + "|" + text
        var known = fitsMeasured[key]
        if (known !== undefined) return known
        lineProbe.font.family = theme.fontFamily
        lineProbe.font.pixelSize = theme.fontBody
        lineProbe.font.bold = bold
        lineProbe.text = text
        known = lineProbe.implicitWidth <= width
        if (fitsMeasuredCount >= 4000) {
            Object.keys(fitsMeasured).forEach(function(old) { delete fitsMeasured[old] })
            fitsMeasuredCount = 0
        }
        fitsMeasured[key] = known
        fitsMeasuredCount++
        return known
    }

    // The current line fitted bold at the last refit.
    property var boldNode: null
    // only: the line rows (by node) to refit, the others keeping their titles.
    function refitTitles(only) {
        var width = lineTitleWidth
        var current = lines.map(function(row) { return Object.assign({ply: linesPly}, row) })
        var rows = current.concat(otherLines)
        var index = VariationTree.movesAt(rows)
        var titles = {}
        rows.forEach(function(row, i) {
            var key = lineKey(row.ply, row.fen, row.nodeIndex)
            if (only && !(i < current.length && only.indexOf(row.nodeIndex) >= 0) && lineTitles[key] !== undefined) {
                titles[key] = lineTitles[key]
                return
            }
            // Only the current line is bold.
            var bold = i < current.length && currentNode === row.nodeIndex
            titles[key] = !(width > 0) ? row.label
                : VariationTree.fittedLine(row, rows, function(text) {
                    return dialog.fitsRoom(text, bold, width)
                }, index)
        })
        boldNode = currentNode
        lineTitles = titles
    }

    onLinesChanged: refitTitles()
    onOtherLinesChanged: refitTitles()
    // Only the line that was bold and the one that is change weight.
    onCurrentNodeChanged: refitTitles([boldNode, currentNode])
    onLinesPlyChanged: refitTitles()
    onLineTitleWidthChanged: refitTitles()
    onLineFontChanged: refitTitles()
    Component.onCompleted: refitTitles()

    Text {
        objectName: "variationStorageError"
        width: parent.width
        text: dialog.storageError
        visible: text.length > 0
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: theme.errorText
        wrapMode: Text.WordWrap
    }

    AppButton {
        objectName: "retryLoadingVariationsButton"
        text: dialog.loadingSaved ? "Loading…" : "Retry loading"
        width: parent.width
        visible: dialog.showRetryLoad
        enabled: !dialog.loadingSaved
        onClicked: dialog.retryLoad()
    }

    AppButton {
        objectName: "retrySavingVariationsButton"
        text: "Retry saving"
        width: parent.width
        visible: dialog.canRetrySave
        onClicked: dialog.retrySave()
    }

    // Two taps, like other destructive actions. Saves replace the stored
    // snapshot, so a deleted line cannot be restored afterwards.
    ConfirmAction {
        objectName: "deleteVariationAction"
        width: parent.width
        visible: dialog.deleteLabel.length > 0
        actionText: dialog.deleteLabel
        confirmText: dialog.deleteCount === 1 ? "Delete 1 move" : "Delete " + dialog.deleteCount + " moves"
        cancelText: "Keep moves"
        critical: true
        onConfirmed: dialog.deleteConfirmed()
    }

    MenuRow {
        id: startRow
        objectName: "variationStartRow"
        title: dialog.gamePositionLabel
        visible: dialog.showGamePosition
        highlighted: dialog.currentNode === null
        darkMode: dialog.darkMode
        onClicked: dialog.selected(null)
    }

    // Numbered like the score sheet ("7… O-O 8. c3") so each line shows who
    // moved first and where it sits in the game.
    Repeater {
        model: dialog.lines
        MenuRow {
            objectName: "variationLine-" + modelData.nodeIndex
            required property var modelData
            title: dialog.lineTitles[dialog.lineKey(dialog.linesPly, modelData.fen, modelData.nodeIndex)] || modelData.label
            highlighted: dialog.currentNode === modelData.nodeIndex
            darkMode: dialog.darkMode
            onClicked: dialog.selected(modelData.nodeIndex)
        }
    }

    Text {
        objectName: "otherVariationsHeading"
        // Pages with the first line it heads (AppDialog.pageRows).
        property bool keepWithNext: true
        width: parent.width
        visible: dialog.otherLines.length > 0
        text: "Elsewhere in the game"
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        font.bold: true
        color: theme.textMuted
    }

    Repeater {
        model: dialog.otherLines
        MenuRow {
            objectName: "savedLine-" + modelData.ply + "-" + modelData.nodeIndex
            required property var modelData
            title: dialog.lineTitles[dialog.lineKey(modelData.ply, modelData.fen, modelData.nodeIndex)] || modelData.label
            darkMode: dialog.darkMode
            onClicked: dialog.openedLine(modelData.ply, modelData.nodeIndex)
        }
    }

    footer: AppButton {
        width: parent.width
        text: "Close"
        onClicked: dialog.dismissed()
    }
}
