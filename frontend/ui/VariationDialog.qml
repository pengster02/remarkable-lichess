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

    // A row's title at its own weight (bold marks the current line).
    readonly property FontMetrics lineMetrics: FontMetrics {
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
    }
    readonly property FontMetrics boldLineMetrics: FontMetrics {
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
        font.bold: true
    }

    // Lines from one position share their first moves, so a long line shows
    // from where it leaves the others (VariationTree.fittedLine). Its glyphs
    // (moves, numbers and "…") lay out at their advance.
    function fittedTitle(row, rows, width, bold) {
        if (!(width > 0)) return row.label
        var metrics = bold ? boldLineMetrics : lineMetrics
        return VariationTree.fittedLine(row, rows, function(text) {
            return metrics.advanceWidth(text) <= width
        })
    }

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
            title: dialog.fittedTitle(modelData, dialog.lines, titleItem.width, highlighted)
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
            title: dialog.fittedTitle(modelData, dialog.otherLines, titleItem.width, highlighted)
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
