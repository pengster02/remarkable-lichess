import QtQuick 2.5

// The one bar above every screen, like KOReader's TitleBar and the Lichess
// app bar: Back at the top left, named after its destination, then the
// screen title, then a connection dot and the account. A status strip plus a
// bottom Back button cost about 14% of every screen.
// The connection is spelled out only when it is not online. An offline
// warning takes the title's place, since it matters more than the title.
Rectangle {
    id: topBar
    property bool darkMode: false
    property string title: ""
    // Destination in sentence case ("Home", "History"). Empty hides Back.
    property string backLabel: ""
    property string account: ""
    property bool connectivityKnown: false
    property bool online: false
    // Wording for a state that is not online: "Connecting…" or the warning.
    property string connectivityText: ""
    // Trailing shortcuts take the account's place while they are shown.
    property bool actionsShown: false
    // A screen that names the account itself (the live board's own player
    // bar) gives the title the account's room.
    property bool showAccount: true
    default property alias actions: actionRow.data
    readonly property bool offline: connectivityKnown && !online
    // Horizontal slots between Back and the trailing shortcuts.
    readonly property real leadingEdge: backButton.visible
        ? backButton.x + backButton.width + theme.spacingXs : theme.pageSideMargin
    readonly property real trailingEdge: actionsShown
        ? actionRow.x - theme.spacingSmall : width - theme.pageSideMargin
    readonly property Text statusLabel: accountLabel.visible ? accountLabel : connectivityLabel
    // Back gives up its label, keeping the chevron, when the title would not
    // fit whole beside it even at the caption size: beside the "Unsaved
    // variations · Reopen" chip on the 954 px portrait bar, "History" had 94
    // px and needs 107. Where you are matters more than the name of where
    // Back goes, which the chevron still marks (iOS's back button gives way
    // the same way). Measured without the title's own layout, so no loop;
    // the chevron's width is ReviewNavIcon's for "previous" (an id inside
    // Back's content would defeat its deferral).
    readonly property real labelledBackWidth: Math.max(theme.touchTarget, backButton.leftPadding +
        theme.navIconSize * 1.4 / 2 + theme.navIconStroke + theme.spacingXs +
        backLabelMetrics.advanceWidth + backButton.rightPadding)
    readonly property real labelledTitleRoom:
        statusDot.x - theme.spacingSmall - (backButton.x + labelledBackWidth + theme.spacingXs)
    // A title that fits beside the label in regular, or on two lines (see
    // titleTwoLines), keeps the label too: "Casual Blitz • Chess960 • 3 min
    // + 2 sec/move" is 658 px in regular and 666 in bold, with 666 beside
    // "Home" on the 954 px bar (round 232).
    readonly property bool backChevronOnly: backButton.visible && !offline && title.length > 0 &&
        captionRegularWidth > labelledTitleRoom && twoLinePlan(labelledTitleRoom) === null
    // The width Text lays the title out in at the caption size. A last glyph
    // that reaches past its advance adds a pixel ("k" in Inter: "Unlimited
    // • Three-check" elided in its measure rounded up, round 231), and no
    // font metric predicts it, while a blanket 2 px margin took Back's label
    // and the bold where they fit (round 232). Hidden copies of the title
    // give it exactly; they do not depend on the title's own layout, so no
    // loop.
    readonly property real captionBoldWidth: captionBoldLaid.implicitWidth
    readonly property real captionRegularWidth: captionRegularLaid.implicitWidth
    signal backClicked()

    height: theme.topBarHeight
    color: theme.background

    Theme { id: theme; darkMode: topBar.darkMode }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: theme.ruleWidth
        color: theme.divider
    }

    // Quiet at rest like the pager chevrons: the chevron is the affordance,
    // and a framed button beside the title read as two equal controls. It
    // inverts while pressed. The whole bar height stays the touch target.
    AppButton {
        id: backButton
        objectName: "topBarBackButton"
        anchors.left: parent.left
        anchors.leftMargin: theme.pageSideMargin - leftPadding
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(naturalWidth, theme.touchTarget)
        darkMode: topBar.darkMode
        compact: true
        quiet: true
        topInset: theme.spacingXs / 2
        bottomInset: theme.spacingXs / 2
        visible: topBar.backLabel.length > 0
        text: topBar.backLabel
        onClicked: if (visible) topBar.backClicked()

        readonly property color ink: pressed ? theme.background : theme.text

        contentItem: Row {
            spacing: theme.spacingXs

            ReviewNavIcon {
                anchors.verticalCenter: parent.verticalCenter
                kind: "previous"
                darkMode: topBar.darkMode
                color: backButton.ink
            }

            Text {
                objectName: "topBarBackLabel"
                anchors.verticalCenter: parent.verticalCenter
                visible: !topBar.backChevronOnly
                text: backButton.text
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: backButton.ink
            }
        }
    }

    TextMetrics {
        id: backLabelMetrics
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        text: topBar.backLabel
    }
    Text {
        id: captionBoldLaid
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontCaption
        font.bold: true
        text: topBar.title
    }
    Text {
        id: captionRegularLaid
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontCaption
        text: topBar.title
    }
    FontMetrics {
        id: captionBoldFont
        font.family: theme.fontFamily
        font.pixelSize: theme.fontCaption
        font.bold: true
    }
    FontMetrics {
        id: captionRegularFont
        font.family: theme.fontFamily
        font.pixelSize: theme.fontCaption
    }

    readonly property real titleRoom: Math.max(0, statusDot.x - theme.spacingSmall - topBar.leadingEdge)
    // A game's description too wide for one line even at the caption size
    // takes two, broken after one of its " • " where each line fits: beside
    // Back once a game ends, "Casual Classical • From Position • 30 min + 20
    // sec/move" needs 811 px and the 954 px bar leaves 757 (round 229), and
    // the cut took the clock's end. Two caption lines are 73 px in the 96 px
    // bar. {width, bold}: a width that keeps the break there (below),
    // bold where both lines fit in bold; null where the title fits on one
    // line or has no such break, and then it elides as before. Measured
    // apart from the title's own layout, so no loop; the metrics' fonts are
    // read here, as a binding that only calls advanceWidth runs before the
    // metrics take their font and not again (round 193).
    readonly property var titleTwoLines: twoLinePlan(titleRoom)

    function twoLinePlan(room) {
        var title = topBar.title
        if (captionBoldFont.font.pixelSize !== theme.fontCaption ||
                captionRegularFont.font.pixelSize !== theme.fontCaption ||
                captionBoldFont.font.family !== captionRegularFont.font.family) return null
        if (topBar.captionRegularWidth <= room) return null
        // Word wrap fills the first line while words fit, so both lines
        // must fit in a width narrower than the first line with the next
        // word: a clock wider than that would pull its first words up
        // ("Casual Classical • 30" / "min + 20 sec/move"), and such a title
        // keeps one line. The width falls midway between the wider line
        // and that, as ChessDisplay.partLineWidths sets the Game actions
        // description's, half a pixel or more from each, so the font's
        // rounding cannot move the break. The first line ends at a mark,
        // laid out at its advance; the second ends as the title does, and
        // takes the title's overhang.
        var parts = title.split(" • ")
        for (var weight = 0; weight < 2; ++weight) {
            var metrics = weight === 0 ? captionBoldFont : captionRegularFont
            var overhang = Math.max(0, (weight === 0 ? topBar.captionBoldWidth : topBar.captionRegularWidth) -
                                       metrics.advanceWidth(title))
            for (var k = parts.length - 1; k >= 1; --k) {
                var headText = parts.slice(0, k).join(" • ") + " •"
                var lines = Math.max(metrics.advanceWidth(headText),
                                     metrics.advanceWidth(parts.slice(k).join(" • ")) + overhang)
                // Word wrap may also break after a hyphen ("Three-" / "check").
                var nextWord = parts[k].split(" ")[0].replace(/-.*/, "-")
                var withNextWord = metrics.advanceWidth(headText + " " + nextWord)
                var width = Math.min(room, (lines + withNextWord) / 2)
                if (lines + 0.5 <= width && withNextWord >= width + 0.5)
                    return {width: width, bold: weight === 0}
            }
        }
        return null
    }

    Text {
        id: titleText
        objectName: "topBarTitle"
        x: topBar.leadingEdge
        width: topBar.titleTwoLines ? topBar.titleTwoLines.width : topBar.titleRoom
        anchors.verticalCenter: parent.verticalCenter
        visible: !topBar.offline && text.length > 0
        text: topBar.title
        textFormat: Text.PlainText
        elide: Text.ElideRight
        wrapMode: topBar.titleTwoLines ? Text.WordWrap : Text.NoWrap
        maximumLineCount: 2
        // A live game's title is its whole description ("Rated Blitz • 3
        // min + 2 sec/move"), 690 px at full size and more with a variant:
        // wider than the 954 px portrait bar leaves it. It steps down to the
        // caption size before it elides, so the time control stays whole.
        // The longest a game can have, a casual From Position game on the
        // longest clock ("Casual Classical • From Position • 180 min + 180
        // sec/move"), is 851 px in bold at the caption size, and the board's
        // bar leaves 841 (round 227): the title gives up its weight only
        // where bold would still not fit, as a time-control tile does.
        // A title on two lines (titleTwoLines above) is set at the caption
        // size.
        fontSizeMode: topBar.titleTwoLines ? Text.FixedSize : Text.HorizontalFit
        minimumPixelSize: theme.fontCaption
        font.family: theme.fontFamily
        font.pixelSize: topBar.titleTwoLines ? theme.fontCaption : theme.fontLarge
        font.bold: topBar.titleTwoLines ? topBar.titleTwoLines.bold
            : topBar.captionBoldWidth <= width
        color: theme.text
    }

    // Filled dot = online, hollow ring = connecting or offline: a solid-vs-open
    // shape reads at a glance on e-ink even where the color barely shifts.
    Rectangle {
        id: statusDot
        objectName: "topBarStatusDot"
        x: topBar.offline ? topBar.leadingEdge
            : statusLabel.visible ? statusLabel.x - theme.spacingXs - width
            : topBar.trailingEdge - width
        anchors.verticalCenter: parent.verticalCenter
        width: Math.round(theme.fontLabel * 0.48)
        height: width
        radius: width / 2
        color: topBar.online ? theme.text : "transparent"
        border.width: topBar.online ? 0 : theme.controlBorderWidth
        border.color: topBar.offline ? theme.errorText : theme.textMuted
    }

    // Names the signed-in account like a running head: which Lichess account
    // this tablet acts as matters on a shared device. Capped so the title
    // keeps the room it needs. While connecting, the ring alone says so.
    Text {
        id: accountLabel
        objectName: "topBarAccount"
        x: topBar.trailingEdge - width
        width: Math.min(implicitWidth, topBar.width * 0.4)
        anchors.verticalCenter: parent.verticalCenter
        visible: !topBar.offline && topBar.account.length > 0 && !topBar.actionsShown && topBar.showAccount
        text: topBar.account
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignRight
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        color: theme.textMuted
    }

    Text {
        id: connectivityLabel
        objectName: "connectivityLabel"
        readonly property real maximumWidth: topBar.offline
            ? topBar.trailingEdge - (statusDot.x + statusDot.width + theme.spacingXs)
            : topBar.width * 0.4
        x: topBar.offline ? statusDot.x + statusDot.width + theme.spacingXs : topBar.trailingEdge - width
        width: Math.max(0, Math.min(implicitWidth, maximumWidth))
        anchors.verticalCenter: parent.verticalCenter
        visible: topBar.offline || (!topBar.online && topBar.account.length === 0 && !topBar.actionsShown)
        text: topBar.connectivityText
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        font.bold: topBar.offline
        color: topBar.offline ? theme.errorText : theme.textMuted
    }

    Row {
        id: actionRow
        objectName: "topBarActions"
        anchors.right: parent.right
        anchors.rightMargin: theme.pageSideMargin
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spacingSmall
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: EinkRefreshArea.UI
    }
}
