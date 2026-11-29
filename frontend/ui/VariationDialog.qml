import QtQuick 2.9

AppDialog {
    id: dialog
    objectName: "variationDialog"
    title: "Variations"
    pageByRow: true
    property var lines: []
    property var currentNode: null
    // Where the lines branch from in the game, e.g. "After 7. Bb3".
    property string rootLabel: ""
    property string storageError: ""
    property bool showRetryLoad: false
    property bool loadingSaved: false
    property bool canRetrySave: false
    signal selected(var nodeIndex)
    signal retryLoad()
    signal retrySave()

    Theme { id: theme; darkMode: dialog.darkMode }

    Text {
        width: parent.width
        text: dialog.storageError
        visible: text.length > 0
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

    MenuRow {
        objectName: "variationStartRow"
        title: "Game position"
        subtitle: dialog.rootLabel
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
            title: modelData.notation || modelData.label
            highlighted: dialog.currentNode === modelData.nodeIndex
            darkMode: dialog.darkMode
            onClicked: dialog.selected(modelData.nodeIndex)
        }
    }

    footer: AppButton {
        width: parent.width
        text: "Close"
        onClicked: dialog.dismissed()
    }
}
