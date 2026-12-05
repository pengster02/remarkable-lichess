import QtQuick 2.9

// In-canvas modal (never a Qt Popup: AppLoad's host scaling can place one
// outside the scaled canvas). Anatomy follows Material/Kirigami dialogs --
// fixed title, content, pinned footer actions -- adapted to e-ink:
//  * an opaque scrim instead of a translucent dim (translucency is a flat
//    gray on this panel anyway) hides the busy screen behind the dialog;
//  * a heavy ink frame and a rule under the title separate the parts the way
//    KOReader's dialogs do, without shadows or tints;
//  * the title and footer stay put while long content pages beneath them.
Item {
    id: dialog
    property bool darkMode: false
    property string title: ""
    property bool dismissOnBackground: true
    property int maximumWidth: 840
    property bool denseActions: true
    // Rows always stay whole on a page now; this keeps every page start on
    // a row, the last page included (no bottom-aligned overlap).
    property bool pageByRow: false
    property Component footer: null
    // Optional line under the title (context such as "Rated Rapid 10+5").
    property string subtitle: ""
    // What covers the dialog's area behind the card: "scrim" (default, the
    // opaque scrim token), "page" (an opaque page-colored cover: the screen
    // behind is replaced, as by a full-screen sheet), or "none" (nothing
    // painted, so a docked prompt keeps the board beside it in view). Taps
    // outside the card are caught in every case.
    property string backdrop: "scrim"
    // Where the card sits: Qt.AlignVCenter (default), Qt.AlignTop, or
    // Qt.AlignBottom of its placement area -- the dialog's area minus
    // placementTopMargin/placementBottomMargin. The backdrop still covers the
    // whole dialog, so a card can dock right below a board.
    property int verticalAlignment: Qt.AlignVCenter
    property real placementTopMargin: 0
    property real placementBottomMargin: 0
    // Height this dialog's area needs to show every row on one page (content,
    // title, footer, padding and the area margins). A docked owner can grow its
    // area to this so a short prompt never pages its own action buttons away.
    readonly property real fitHeight: dialogContent.height + panel.chromeHeight +
        theme.pageTopMargin + theme.pageBottomMargin +
        dialog.placementTopMargin + dialog.placementBottomMargin
    readonly property bool atLastPage: dialogFlickable.currentPage === dialogFlickable.pageCount
    default property alias content: dialogContent.data
    signal dismissed()

    function showPageContaining(item) {
        if (!item) return
        dialogContent.forceLayout()
        dialogFlickable.updatePageStops()
        if (item.y >= dialogFlickable.contentY &&
                item.y + item.height <= dialogFlickable.contentY + dialogFlickable.pageHeight +
                    dialogFlickable.positionTolerance) return
        dialogFlickable.showPageContaining(item.y, item.height)
    }

    Theme { id: theme; darkMode: dialog.darkMode }
    z: 100

    onVisibleChanged: {
        if (visible) dialogFlickable.moveTo(0)
    }

    Rectangle {
        id: scrim
        objectName: "dialogScrim"
        anchors.fill: parent
        color: dialog.backdrop === "none" ? "transparent"
            : dialog.backdrop === "page" ? theme.background
            : theme.dialogScrim

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (dialog.dismissOnBackground) dialog.dismissed()
            }
        }
    }

    Rectangle {
        id: panel
        objectName: "dialogPanel"
        readonly property real padding: theme.spacingSmall
        readonly property real chromeHeight: (header.visible ? header.height : 0) +
            (footerArea.visible ? footerArea.height : 0) + panel.padding * 2
        readonly property real areaTop: dialog.placementTopMargin
        readonly property real areaHeight: Math.max(0,
            dialog.height - dialog.placementTopMargin - dialog.placementBottomMargin)
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - theme.pageSideMargin * 2, dialog.maximumWidth)
        height: Math.min(
            areaHeight - theme.pageTopMargin - theme.pageBottomMargin,
            dialogContent.height + chromeHeight
        )
        y: dialog.verticalAlignment === Qt.AlignTop
            ? areaTop + theme.pageTopMargin
            : dialog.verticalAlignment === Qt.AlignBottom
            ? areaTop + areaHeight - theme.pageBottomMargin - height
            : areaTop + (areaHeight - height) / 2
        color: theme.background
        border.width: theme.dialogBorderWidth
        border.color: theme.text
        radius: theme.dialogRadius

        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: header
            objectName: "dialogHeader"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: panel.padding
            spacing: theme.spacingXs
            visible: dialog.title.length > 0 || dialog.subtitle.length > 0
            // Bottom gap matches the title-to-rule gap so the rule sits
            // centered between the title and the first content row.
            height: visible ? implicitHeight + theme.spacingXs : 0

            Text {
                objectName: "dialogTitle"
                width: parent.width
                text: dialog.title
                font.pixelSize: theme.fontLarge
                font.bold: true
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                color: theme.text
                visible: text.length > 0
            }

            Text {
                objectName: "dialogSubtitle"
                width: parent.width
                text: dialog.subtitle
                textFormat: Text.PlainText
                visible: text.length > 0
                font.pixelSize: theme.fontSmall
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                color: theme.textMuted
            }

            Rectangle {
                width: parent.width
                height: theme.ruleWidth
                color: theme.divider
            }
        }

        EinkPagedFlickable {
            id: dialogFlickable
            objectName: "dialogPager"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: header.visible ? header.bottom : parent.top
            anchors.bottom: footerArea.visible ? footerArea.top : parent.bottom
            anchors.leftMargin: panel.padding
            anchors.rightMargin: panel.padding
            anchors.topMargin: header.visible ? 0 : panel.padding
            anchors.bottomMargin: footerArea.visible ? 0 : panel.padding
            contentHeight: dialogContent.height
            onPageHeightChanged: updatePageStops()

            function updatePageStops() {
                if (dialog.pageByRow && dialogContent) pageStops = rowPageStops(dialogContent.children, true)
            }

            Column {
                id: dialogContent
                width: dialogFlickable.width
                spacing: theme.spacingXs
                onPositioningComplete: dialogFlickable.updatePageStops()
            }
        }

        Item {
            id: footerArea
            objectName: "dialogFooter"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: panel.padding
            visible: footerLoader.active
            height: visible ? footerLoader.height + theme.spacingXs : 0

            Loader {
                id: footerLoader
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                active: dialog.footer !== null
                sourceComponent: dialog.footer
            }
        }
    }
}
