import QtQuick 2.5

// A titled group of related content. Per the Kirigami HIG, spacing groups
// before frames do: use a card for two or more related rows, not around a
// single button, and never frame framed content twice. `framed: false`
// keeps the title and spacing without the frame and tint, for a group of
// rows or tiles that are already outlined. The card no longer carries a
// side rail: one frame, one tint and one small-caps title are enough
// structure, and the rail read as a glyph beside compact titles.
Rectangle {
    id: sectionCard
    property bool darkMode: false
    property bool compact: false
    property string title: ""
    property bool framed: true
    default property alias content: contentColumn.children
    readonly property real contentTop: innerColumn.y + contentColumn.y
    readonly property real contentSpacing: contentColumn.spacing
    readonly property real horizontalPadding: !sectionCard.framed ? 0
        : (sectionCard.compact ? theme.cardPaddingCompact : theme.spacingSmall)
    readonly property real verticalPadding: !sectionCard.framed ? 0
        : (sectionCard.compact ? theme.spacingXs : theme.spacingSmall)
    width: parent ? parent.width : implicitWidth
    height: innerColumn.height + sectionCard.verticalPadding * 2

    Theme { id: theme; darkMode: sectionCard.darkMode }
    radius: theme.cardRadius
    color: sectionCard.framed ? theme.cardBackground : "transparent"
    border.width: sectionCard.framed ? 1 : 0
    border.color: theme.cardBorder

    Column {
        id: innerColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: sectionCard.horizontalPadding
        anchors.rightMargin: sectionCard.horizontalPadding
        anchors.topMargin: sectionCard.verticalPadding
        spacing: sectionCard.compact ? theme.spacingXs : theme.spacingSmall

        // A small-caps style label one step below the body copy it
        // introduces, so the card's content leads rather than its name.
        Text {
            objectName: "sectionCardTitle"
            width: parent.width
            visible: sectionCard.title.length > 0
            text: sectionCard.title
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            font.bold: true
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 2
            elide: Text.ElideRight
            color: theme.cardTitleText
        }

        Column {
            id: contentColumn
            width: parent.width
            spacing: sectionCard.compact ? theme.spacingXs : theme.spacingSmall
        }
    }
}
