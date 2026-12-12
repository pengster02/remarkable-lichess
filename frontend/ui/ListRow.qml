import QtQuick 2.5
import QtQuick.Templates 2.5 as T

// The one list row: a title, an optional subtitle, and optional trailing
// value, check and chevron, all one tap target (lichess mobile's ListTile,
// KOReader's menu item). Built on T.Button for pressed/enabled/Accessible.
//
//   ListRow { title: "Board"; value: "Brown"; chevron: true; onClicked: ... }
//   ListRow { title: "Merida"; checked: pieceSet === "merida"; flat: true }
//   ListRow { title: "Unsaved lines"; icon.name: "lines"; subtitle: "2 games" }
//
// Properties:
//   title, subtitle        main line and a muted second line (one line,
//                          elided, unless wrapSubtitle)
//   icon.name              optional leading Icon (see Icon.qml for names)
//   value                  trailing value text, e.g. a setting's current choice
//   checked                trailing check mark (bind it; leave `checkable`
//                          false so a tap cannot break the binding)
//   chevron                trailing › for rows that open a page or chooser
//   highlighted            the current row: heavy outline and a bold title
//   flat                   no frame or fill, a rule underneath: rows inside a
//                          SectionCard, so a card never frames framed rows
//   divider                that rule (default: flat); off for a last row
//   minimumHeight          at least theme.listRowMinHeight (96 px, ~9 mm)
//   titlePixelSize         default theme.fontBody
// States carry by outline and weight, never by a flat fill: highlighted is a
// 4 px ink outline, disabled a light outline with legible muted text, and
// pressed a full inversion refreshed Fast (UI at rest), like AppButton.
T.Button {
    id: row
    property bool darkMode: nearestDarkMode(parent)
    property string title: ""
    property string subtitle: ""
    property bool wrapSubtitle: false
    property string value: ""
    property bool chevron: false
    property bool divider: row.flat
    property real minimumHeight: theme.listRowMinHeight
    property int titlePixelSize: theme.fontBody
    // Exposed so a wrapper can keep its own objectNames (MenuRow does).
    readonly property alias titleItem: titleText
    readonly property alias subtitleItem: subtitleText
    readonly property color ink: row.pressed ? theme.background
        : !row.enabled ? theme.disabledText : theme.text
    readonly property color mutedInk: row.pressed ? theme.background
        : !row.enabled ? theme.disabledText : theme.textMuted

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    Theme { id: theme; darkMode: row.darkMode }

    text: row.title
    width: parent ? parent.width : implicitWidth
    // Real height, not implicitHeight: Control recomputes its implicit size
    // from contentItem + padding and would drop this floor (see AppButton).
    height: Math.max(row.minimumHeight, row.contentItem.implicitHeight + row.topPadding + row.bottomPadding)
    leftPadding: theme.listRowPaddingH
    rightPadding: theme.listRowPaddingH
    topPadding: theme.listRowPaddingV
    bottomPadding: theme.listRowPaddingV

    background: Rectangle {
        objectName: "listRowBackground"
        radius: theme.compactControlRadius
        color: row.pressed ? theme.text
            : (row.flat || !row.enabled ? "transparent" : theme.buttonBackground)
        border.width: row.highlighted ? theme.listRowHighlightBorder
            : (row.flat && !row.pressed ? 0 : theme.controlBorderWidth)
        border.color: row.highlighted && row.enabled ? theme.text
            : !row.enabled ? theme.disabledBorder
            : (row.pressed ? theme.text : theme.buttonBorder)

        Rectangle {
            objectName: "listRowDivider"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: theme.hairlineWidth
            color: theme.divider
            visible: row.divider && !row.highlighted && !row.pressed
        }
    }

    // Sizing only. The parts below are plain children of the row, so they
    // can carry ids: an id inside the deferred contentItem defeats deferral.
    contentItem: Item {
        // From the texts, not the Column: its width follows the row's.
        implicitWidth: leading.width + Math.max(titleText.implicitWidth, subtitleText.implicitWidth) +
            (trailing.width > 0 ? trailing.width + theme.spacingXs : 0)
        implicitHeight: Math.max(copy.implicitHeight, trailing.height, leading.height)
    }

    Item {
        objectName: "listRowLayout"
        x: row.leftPadding
        y: row.topPadding
        width: row.availableWidth
        height: row.availableHeight

        Item {
            id: leading
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: leadingIcon.active ? theme.iconSize + theme.iconLabelGap : 0
            height: leadingIcon.active ? theme.iconSize : 0

            Loader {
                id: leadingIcon
                active: row.icon.name.length > 0
                sourceComponent: Icon {
                    objectName: "listRowIcon"
                    name: row.icon.name
                    color: row.ink
                }
            }
        }

        Column {
            id: copy
            anchors.left: leading.right
            anchors.right: trailing.left
            anchors.rightMargin: trailing.width > 0 ? theme.spacingXs : 0
            anchors.verticalCenter: parent.verticalCenter
            spacing: theme.spacingXs / 2

            Text {
                id: titleText
                objectName: "listRowTitle"
                width: parent.width
                text: row.title
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: row.titlePixelSize
                font.bold: row.highlighted
                elide: Text.ElideRight
                color: row.ink
            }

            Text {
                id: subtitleText
                objectName: "listRowSubtitle"
                visible: row.subtitle.length > 0
                width: parent.width
                text: row.subtitle
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                wrapMode: row.wrapSubtitle ? Text.WordWrap : Text.NoWrap
                elide: row.wrapSubtitle ? Text.ElideNone : Text.ElideRight
                color: row.mutedInk
            }
        }

        Row {
            id: trailing
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: theme.spacingXs
            height: theme.iconSize

            Text {
                objectName: "listRowValue"
                anchors.verticalCenter: parent.verticalCenter
                visible: row.value.length > 0
                // A long value gives way to the title rather than pushing it out.
                width: Math.min(implicitWidth, row.availableWidth * 0.45)
                text: row.value
                textFormat: Text.PlainText
                font.family: theme.fontFamily
                font.pixelSize: row.titlePixelSize
                elide: Text.ElideRight
                color: row.mutedInk
            }

            Loader {
                objectName: "listRowCheck"
                anchors.verticalCenter: parent.verticalCenter
                active: row.checked
                visible: active
                sourceComponent: Icon { name: "check"; color: row.ink }
            }

            Loader {
                objectName: "listRowChevron"
                anchors.verticalCenter: parent.verticalCenter
                active: row.chevron
                visible: active
                sourceComponent: Icon { name: "chevron"; color: row.ink }
            }
        }
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: row.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }
}
