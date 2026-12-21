import QtQuick 2.9
import QtQuick.Templates 2.5 as T

// Uses an explicit app-specific type name so Qt cannot resolve call sites to
// QtQuick Controls' desktop-sized Button instead.
// Templates skip platform-style objects entirely. Explicit Basic style and a
// qtquickcontrols2.conf style lock were the next-best options, but both retain
// a style layer this fully drawn control does not use.
T.Button {
    id: control
    property bool darkMode: nearestDarkMode(parent)
    property bool critical: false
    // Quiet = text-only at rest (pager chevrons, secondary navigation). It
    // still inverts while pressed, so the tap is acknowledged on e-ink.
    property bool quiet: false
    // Dialog-level density avoids duplicated call-site flags; separate dialog
    // buttons would split one interaction system, while global compactness is too broad.
    property bool compact: nearestDenseActions(parent)
    property int textAlignment: Text.AlignHCenter
    property real cornerRadius: control.compact
        ? theme.compactControlRadius
        : theme.controlRadius
    // Optional icon before the label, through Qt's own grouped property:
    // icon.name (an Icon.qml name), icon.width (size, default
    // theme.iconSize), icon.color (default: the label's ink). Icon-only is
    // for move navigation: iconOnly, or display: AbstractButton.IconOnly;
    // `text` still names the button for accessibility and tests.
    // iconAfterLabel puts it after the label instead ("Next ›").
    property bool iconOnly: false
    property bool iconAfterLabel: false
    // Lines the label may wrap onto before it elides. Keep 1 for ordinary
    // actions; 2 lets a long state label ("Retry available shortly") stay
    // whole in a narrow button instead of losing its end.
    property int maximumLabelLines: 1
    readonly property bool hasIcon: control.icon.name.length > 0 &&
        control.display !== T.AbstractButton.TextOnly
    readonly property bool showsLabel: !control.hasIcon ||
        (!control.iconOnly && control.display !== T.AbstractButton.IconOnly)
    readonly property real iconPixelSize: control.icon.width > 0 ? control.icon.width : theme.iconSize
    // Room the icon takes beside the label (in the label's padding).
    readonly property real iconSpace: !control.hasIcon ? 0
        : control.iconPixelSize + (control.showsLabel ? theme.iconLabelGap : 0)

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    function nearestDenseActions(item) {
        while (item) {
            if (item.hasOwnProperty("denseActions")) return item.denseActions
            item = item.parent
        }
        return false
    }

    Theme { id: theme; darkMode: control.darkMode }
    font.family: theme.fontFamily
    font.pixelSize: control.compact ? theme.fontLabel : theme.fontButton
    font.bold: (control.highlighted || control.critical) && !control.quiet
    topPadding: control.compact ? theme.spacingXs : theme.buttonPaddingV
    bottomPadding: control.compact ? theme.spacingXs : theme.buttonPaddingV
    leftPadding: control.compact ? theme.spacingSmall : theme.buttonPaddingH
    rightPadding: control.compact ? theme.spacingSmall : theme.buttonPaddingH
    // Width the label actually needs. Call sites that override `width` must
    // keep this as their floor, or the text renders outside the background.
    readonly property real naturalWidth: contentItem.implicitWidth + leftPadding + rightPadding

    // Real height/width, not implicitHeight/implicitWidth: Control's C++
    // side recomputes implicit size from contentItem+padding on its own and
    // silently clears any QML binding on it, throwing away this floor.
    height: control.compact
        ? theme.touchTarget
        : Math.max(contentItem.implicitHeight + topPadding + bottomPadding, theme.buttonMinHeight)
    width: Math.max(control.naturalWidth, theme.touchTarget * 2)

    // Variants: primary (highlighted) = accent fill, critical = dark red
    // fill, secondary (default) = paper fill with a 2 px outline, quiet = no
    // frame. In dark mode a fill is too near the page to show the button's
    // shape, so a filled button there also takes a 2 px outline in its
    // hue's light edge tone. Pressed is a full inversion for every variant -- more visible at
    // e-ink refresh latency than a subtle mid-tone shift. Disabled drops the
    // fill and keeps a light outline with legible (not faint) text.
    background: Rectangle {
        radius: control.cornerRadius
        border.width: control.quiet && !control.pressed
            ? 0
            : (control.highlighted || control.critical) && control.enabled && !theme.darkMode
            ? 0
            : theme.controlBorderWidth
        border.color: !control.enabled
            ? theme.disabledBorder
            : control.pressed
            ? theme.text
            : control.critical
            ? theme.criticalEdge
            : (control.highlighted ? theme.accentEdge : theme.buttonBorder)
        color: control.pressed
            ? theme.text
            : !control.enabled || control.quiet
            ? "transparent"
            : (control.critical
                ? theme.criticalBackground
                : (control.highlighted ? theme.accentBackground : theme.buttonBackground))
    }

    // Still a Text, so call sites and tests keep reading its color,
    // implicitWidth and truncated. The icon sits in its side padding, which
    // keeps the icon and label centered together and in naturalWidth.
    contentItem: Text {
        text: control.showsLabel ? control.text : ""
        leftPadding: control.iconAfterLabel ? 0 : control.iconSpace
        rightPadding: control.iconAfterLabel ? control.iconSpace : 0
        font: control.font
        color: control.pressed
            ? theme.background
            : !control.enabled
            ? theme.disabledText
            : (control.quiet
                ? theme.text
                : (control.critical
                    ? theme.criticalText
                    : (control.highlighted ? theme.accentText : theme.text)))
        horizontalAlignment: control.textAlignment
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        wrapMode: control.maximumLabelLines > 1 ? Text.WordWrap : Text.NoWrap
        maximumLineCount: control.maximumLabelLines

        Loader {
            objectName: "buttonIcon"
            active: control.hasIcon
            // A property, not an id: ids inside contentItem defeat its deferral.
            readonly property Text label: control.contentItem
            // Where the label's own text starts, from the padded edge.
            readonly property real labelOffset: {
                var spare = label.width - label.leftPadding - label.rightPadding - label.contentWidth
                return label.horizontalAlignment === Text.AlignLeft ? 0
                    : label.horizontalAlignment === Text.AlignRight ? spare : spare / 2
            }
            // Whole pixels keep the glyph's grid on the panel's grid.
            x: !control.showsLabel ? Math.round((label.width - width) / 2)
                : Math.round(labelOffset +
                    (control.iconAfterLabel ? label.contentWidth + theme.iconLabelGap : 0))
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
