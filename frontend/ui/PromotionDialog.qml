import QtQuick 2.5

AppDialog {
    id: promotionDialog
    objectName: "promotionDialog"
    property var options: []
    property var pieceCodeFor: function() { return "" }
    property string pieceSet: "cburnett"
    // The move being completed, without its piece ("a8", "bxa8", "a7–a8").
    property string moveLabel: ""
    // Off while the choice cannot be played yet: the pieces keep a light
    // outline, as a disabled button does, and take no tap.
    property bool choicesEnabled: true
    signal chosen(string piece)

    // Verb first, naming the move: "Promote bxa8". The piece is the choice.
    title: promotionDialog.moveLabel.length > 0 ? "Promote " + promotionDialog.moveLabel : "Choose promotion"
    dismissOnBackground: false

    Theme { id: theme; darkMode: promotionDialog.darkMode }

    Row {
        id: promotionOptionsRow
        width: parent.width
        spacing: theme.spacingXs

        Repeater {
            model: promotionDialog.options

            Rectangle {
                required property string modelData
                objectName: "promotionOption-" + modelData
                width: (promotionOptionsRow.width - promotionOptionsRow.spacing *
                    Math.max(0, promotionDialog.options.length - 1)) /
                    Math.max(1, promotionDialog.options.length)
                height: Math.max(theme.touchTarget, Math.min(width, theme.livePromotionTileMax))
                color: promotionMouseArea.pressed ? theme.text : theme.cardBackground
                border.width: 1
                border.color: promotionDialog.choicesEnabled ? theme.text : theme.disabledBorder
                radius: theme.cardRadius

                Image {
                    anchors.centerIn: parent
                    width: parent.height * 0.82
                    height: width
                    fillMode: Image.PreserveAspectFit
                    smooth: false
                    source: "../assets/pieces/" + promotionDialog.pieceSet + "/" +
                        promotionDialog.pieceCodeFor(modelData) + ".png"
                    sourceSize.width: width
                    sourceSize.height: height
                }

                EinkRefreshArea {
                    anchors.fill: parent
                    displayMethod: promotionMouseArea.pressed
                        ? EinkRefreshArea.Fast
                        : EinkRefreshArea.UI
                }

                MouseArea {
                    id: promotionMouseArea
                    objectName: "promotionOptionTap"
                    anchors.fill: parent
                    enabled: promotionDialog.choicesEnabled
                    onClicked: promotionDialog.chosen(modelData)
                }
            }
        }
    }

    // An explicit target avoids accidental backdrop dismissal and lets the
    // player leave even when move confirmation is disabled.
    AppButton {
        objectName: "promotionCancelButton"
        width: parent.width
        text: "Cancel"
        onClicked: promotionDialog.dismissed()
    }
}
