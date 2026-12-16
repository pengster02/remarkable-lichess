import QtQuick 2.5

// One Home section label: an uppercase title, an optional count, and optional
// compact actions on the right. Plain labels on the page keep Home calm; a card
// around every section stacked borders inside borders around the rows.
Item {
    id: sectionHeader
    property bool darkMode: false
    property string title: ""
    property string count: ""
    default property alias actions: actionRow.children
    width: parent ? parent.width : implicitWidth
    height: Math.max(titleRow.height, actionRow.height)

    Theme { id: theme; darkMode: sectionHeader.darkMode }

    Row {
        id: titleRow
        anchors.left: parent.left
        anchors.right: actionRow.left
        anchors.rightMargin: actionRow.width > 0 ? theme.spacingSmall : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spacingXs

        Text {
            id: titleText
            objectName: "homeSectionTitle"
            width: Math.min(implicitWidth, titleRow.width - (countText.visible ? countText.width + titleRow.spacing : 0))
            text: sectionHeader.title
            elide: Text.ElideRight
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: true
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.5
            color: theme.cardTitleText
        }

        Text {
            id: countText
            objectName: "homeSectionCount"
            visible: sectionHeader.count.length > 0
            anchors.baseline: titleText.baseline
            text: sectionHeader.count
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            color: theme.textMuted
        }
    }

    Row {
        id: actionRow
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spacingXs
    }
}
