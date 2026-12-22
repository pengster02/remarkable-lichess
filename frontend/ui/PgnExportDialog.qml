import QtQuick 2.9

AppDialog {
    id: dialog
    objectName: "pgnExportDialog"
    title: "Export PGN"
    visible: false
    dismissOnBackground: !saving
    property var backendSender
    property var nextRequestId
    property bool gameExportCoolingDown: false
    property string gameId: ""
    property int pendingRequestId: 0
    readonly property bool saving: pendingRequestId > 0
    property string savedPath: ""
    property string errorMessage: ""
    readonly property bool failed: errorMessage.length > 0 && !saving
    readonly property bool saved: savedPath.length > 0 && !saving && !failed

    Theme { id: theme; darkMode: dialog.darkMode }

    // One status line leads, a quieter line explains what happens next, and
    // the saved file sits in its own outlined box so a long path stays legible.
    // Before a save the game's ID is the file's name (the backend saves
    // exports/<game id>.pgn), so the detail names the file rather than the
    // lead naming "game abc12345".
    Text {
        objectName: "pgnExportStatus"
        width: parent.width
        text: dialog.saving ? "Saving PGN…"
            : dialog.errorMessage ? dialog.errorMessage
            : dialog.savedPath ? "PGN saved"
            : dialog.gameExportCoolingDown ? "Game exports are paused. Try again shortly."
            : "Save this game as a PGN file."
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
        font.bold: dialog.saving || dialog.saved || dialog.failed
        color: dialog.failed ? theme.errorText : theme.text
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
    }

    Text {
        objectName: "pgnExportDetail"
        width: parent.width
        visible: text.length > 0
        text: dialog.saving ? "Downloading the game from Lichess. Cancel stops the download."
            : dialog.failed ? (dialog.savedPath ? "Nothing new was saved. The earlier file is still here:"
                                                : "Nothing was saved.")
            : dialog.saved ? "Saved on this tablet:"
            : dialog.gameExportCoolingDown ? ""
            : "It is saved on this tablet as " + dialog.gameId + ".pgn."
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: theme.textMuted
        wrapMode: Text.WordWrap
    }

    Rectangle {
        width: parent.width
        visible: dialog.savedPath.length > 0
        height: visible ? pathText.height + theme.spacingXs * 2 : 0
        radius: theme.compactControlRadius
        color: "transparent"
        border.width: 1
        border.color: theme.cardBorder

        Text {
            id: pathText
            objectName: "pgnExportPath"
            x: theme.spacingSmall
            y: theme.spacingXs
            width: parent.width - theme.spacingSmall * 2
            text: dialog.savedPath
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.text
            // A path has few spaces; break anywhere so it never overflows.
            wrapMode: Text.WrapAnywhere
            textFormat: Text.PlainText
        }
    }

    Item {
        width: parent.width
        height: theme.spacingXs
    }

    AppButton {
        objectName: "savePgnButton"
        width: parent.width
        visible: !dialog.saving
        enabled: !dialog.gameExportCoolingDown
        highlighted: !dialog.savedPath
        text: dialog.gameExportCoolingDown ? (dialog.errorMessage ? "Retry available shortly" : "Saving available shortly")
            : dialog.errorMessage ? "Retry"
            : dialog.savedPath ? "Save again" : "Save PGN"
        onClicked: dialog.requestSave()
    }

    footer: AppButton {
        objectName: "closePgnExportButton"
        width: parent.width
        text: dialog.saving ? "Cancel" : "Close"
        onClicked: dialog.dismissed()
    }

    onDismissed: {
        cancelPending()
        visible = false
    }

    function openFor(id, saveNow) {
        if (!id) return
        if (gameId !== id) {
            reset()
            gameId = id
        }
        visible = true
        if (saveNow && !savedPath) requestSave()
    }

    function requestSave() {
        if (!gameId || saving || gameExportCoolingDown) return
        pendingRequestId = nextRequestId()
        errorMessage = ""
        backendSender({type: "RequestPgnExport", game_id: gameId, request_id: pendingRequestId})
    }

    function cancelPending() {
        if (!saving) return
        var requestId = pendingRequestId
        pendingRequestId = 0
        backendSender({type: "CancelPgnExport", request_id: requestId})
    }

    function reset() {
        cancelPending()
        visible = false
        gameId = ""
        savedPath = ""
        errorMessage = ""
    }

    function handleMessage(message) {
        if (!saving || message.request_id !== pendingRequestId || message.game_id !== gameId) return
        pendingRequestId = 0
        if (message.type === "PgnExported") {
            savedPath = message.path
        } else {
            errorMessage = message.message || "Could not save the PGN file."
        }
    }
}
