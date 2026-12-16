import QtQuick 2.5

SectionCard {
    id: share
    property var links: null
    // The clock and mode the link was created with, e.g. "10+0 Rapid · Casual".
    property string summary: ""
    property string side: "join"
    readonly property string selectedUrl: !links ? "" : (side === "join"
        ? links.url : side === "white" ? links.url_white : links.url_black) || ""
    readonly property var matrix: links && links.qr_codes ? links.qr_codes[side] || null : null

    compact: true
    title: "Your challenge link"

    readonly property Theme theme: Theme { darkMode: share.darkMode }

    Text {
        objectName: "openChallengeSummary"
        width: parent.width
        visible: share.summary.length > 0
        text: share.summary
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLarge
        font.bold: true
        color: theme.text
    }

    Text {
        width: parent.width
        text: "Whoever opens this link plays"
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        color: theme.text
    }

    // A single selected QR stays large enough to scan. Three codes compete
    // for space on the smaller tablet, and a popup hides the URL fallback.
    SegmentedControl {
        objectName: "openChallengeSide"
        darkMode: share.darkMode
        options: [
            {id: "join", label: "Either side"},
            {id: "white", label: "White"},
            {id: "black", label: "Black"}
        ]
        value: share.side
        onSelected: (value) => share.side = value
    }

    // The code keeps its own white quiet zone in dark mode: phone scanners
    // expect dark modules on light, and a canvas-colored margin would vanish.
    Rectangle {
        visible: share.matrix !== null
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(460, parent.width)
        height: width
        color: qr.lightColor

        QrCode {
            id: qr
            objectName: "openChallengeQr"
            anchors.centerIn: parent
            targetSize: parent.width
            moduleCount: share.matrix ? share.matrix.size : 0
            rows: share.matrix ? share.matrix.rows : []
        }
    }

    TextEdit {
        objectName: "openChallengeUrl"
        readOnly: true
        selectByMouse: true
        textFormat: TextEdit.PlainText
        width: parent.width
        wrapMode: Text.WrapAnywhere
        horizontalAlignment: Text.AlignHCenter
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        font.bold: true
        color: theme.text
        text: share.selectedUrl
    }

    Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: theme.textMuted
        text: (share.matrix ? "Scan with a phone or share the link. " : "Open or share the link. ") +
            "Both players must join within 24 hours. To play here, join with the Lichess account used on this tablet."
    }
}
