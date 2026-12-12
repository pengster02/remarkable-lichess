import QtQuick 2.9
import QtQuick.Templates 2.5 as T

// The board strip's 96 px tool button (visually smaller than AppButton,
// still a ~9 mm target). Same state language as AppButton: pressed inverts,
// highlighted fills with the accent, disabled drops the fill and keeps a
// light outline (a filled disabled tile read as a selected one).
T.Button {
    id: control
    property bool darkMode: nearestDarkMode(parent)
    // Optional icon before the label: icon.name (an Icon.qml name),
    // icon.width (size, default theme.iconSize), icon.color (default: the
    // label's ink). iconOnly (or display: AbstractButton.IconOnly) shows the
    // glyph alone, for the move-navigation group; `text` still names it.
    property bool iconOnly: false
    readonly property bool hasIcon: control.icon.name.length > 0 &&
        control.display !== T.AbstractButton.TextOnly
    readonly property bool showsLabel: !control.hasIcon ||
        (!control.iconOnly && control.display !== T.AbstractButton.IconOnly)
    readonly property real iconPixelSize: control.icon.width > 0 ? control.icon.width : theme.iconSize

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    Theme { id: theme; darkMode: control.darkMode }
    height: theme.touchTarget
    padding: 4

    background: Rectangle {
        radius: theme.compactControlRadius
        border.width: control.highlighted && control.enabled ? 2 : 1
        border.color: !control.enabled
            ? theme.disabledBorder
            : (control.highlighted ? theme.accentBackground : theme.buttonBorder)
        color: control.pressed
            ? theme.text
            : !control.enabled
            ? "transparent"
            : (control.highlighted ? theme.accentBackground : theme.buttonBackground)
    }

    // A Text like AppButton's, with the icon in its left padding.
    contentItem: Text {
        text: control.showsLabel ? control.text : ""
        leftPadding: control.hasIcon
            ? control.iconPixelSize + (control.showsLabel ? theme.iconLabelGap / 2 : 0)
            : 0
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        font.bold: control.highlighted
        color: control.pressed
            ? theme.background
            : !control.enabled
            ? theme.disabledText
            : (control.highlighted ? theme.accentText : theme.text)
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        fontSizeMode: Text.Fit
        minimumPixelSize: 22
        elide: Text.ElideRight

        Loader {
            objectName: "buttonIcon"
            active: control.hasIcon
            // A property, not an id: ids inside contentItem defeat its deferral.
            readonly property Text label: control.contentItem
            readonly property real labelSpace: label.width - label.leftPadding - label.rightPadding -
                (control.showsLabel ? label.contentWidth : 0)
            // Whole pixels keep the glyph's grid on the panel's grid.
            x: control.showsLabel ? Math.round(labelSpace / 2) : Math.round((label.width - width) / 2)
            y: Math.round((label.height - height) / 2)
            sourceComponent: Icon {
                name: control.icon.name
                size: control.iconPixelSize
                color: control.icon.color.a > 0 && control.enabled && !control.pressed
                    ? control.icon.color : control.contentItem.color
            }
        }
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: control.pressed
            ? EinkRefreshArea.Fast
            : EinkRefreshArea.UI
    }
}
