import QtQuick
import QtQuick.Controls
import qs.Commons as Commons

Item {
    id: root
    required property date date
    required property var strings
    signal edit()

    Column {
        anchors.centerIn: parent
        spacing: 2
        width: parent.width - 32
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: Qt.locale(Commons.I18n.formatLocale).toString(root.date, "HH:mm")
            font.family: "sans-serif"
            font.pixelSize: Math.max(18, Math.min(92, root.height * 0.45, (root.width - 74) / 3))
            font.weight: Font.Light
            color: Commons.Color.foreground
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: Qt.locale(Commons.I18n.formatLocale).toString(root.date, "dddd, MMM d")
            font.family: "sans-serif"
            font.pixelSize: 13
            elide: Text.ElideRight
            color: Commons.Color.foreground
            opacity: 0.8
        }
    }

    Button {
        id: editButton
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 8
        width: 30
        height: 30
        hoverEnabled: true
        Accessible.name: root.strings.t("edit")
        ToolTip.text: Accessible.name
        ToolTip.visible: hovered
        ToolTip.delay: 350
        onClicked: root.edit()
        contentItem: Text {
            textFormat: Text.PlainText
            text: "󰒓"
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: Commons.Style.font.family
            font.pixelSize: 16
            color: Commons.Color.foreground
        }
        background: Rectangle {
            radius: 9
            color: Commons.Util.alpha(Commons.Color.foreground, editButton.hovered ? 0.18 : 0.09)
        }
    }
}
