pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons as Commons
import "DashboardSettings.js" as Settings

ColumnLayout {
    id: root

    required property var selected
    required property var metrics
    required property var metricColors
    required property var strings
    required property var ranges
    required property var chartMinutes
    signal configure(var changes)
    signal close()

    spacing: 8
    LayoutMirroring.enabled: Commons.I18n.rightToLeft
    LayoutMirroring.childrenInherit: true

    component Label: Text {
        textFormat: Text.PlainText
        font.family: Commons.Style.font.family
        color: Commons.Color.foreground
    }

    component ActionButton: Button {
        id: button
        property string description: text

        implicitWidth: Math.max(28, contentItem.implicitWidth + 16)
        implicitHeight: 28
        hoverEnabled: true
        Accessible.name: description
        ToolTip.visible: hovered && description !== text
        ToolTip.text: description
        ToolTip.delay: 350
        contentItem: Label {
            text: button.text
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.pixelSize: 13
            opacity: button.enabled ? 1 : 0.35
        }
        background: Rectangle {
            radius: 8
            color: Commons.Util.alpha(Commons.Color.foreground,
                button.down ? 0.26 : button.highlighted ? 0.22 : button.hovered ? 0.17 : 0.08)
        }
    }

    RowLayout {
        Label {
            Layout.fillWidth: true
            text: root.strings.t("edit")
            font.pixelSize: 15
            font.bold: true
        }
        ActionButton {
            text: root.strings.t("done")
            onClicked: root.close()
        }
    }

    Label {
        text: root.strings.t("all_ranges")
        font.pixelSize: 12
        opacity: 0.8
    }

    RowLayout {
        Repeater {
            model: root.ranges
            ActionButton {
                required property int modelData
                Layout.fillWidth: true
                text: root.strings.t("range").arg(Commons.I18n.formatNumber(modelData, 0))
                highlighted: root.selected.every(id => (root.chartMinutes[id] ?? 2) === modelData)
                enabled: root.selected.length > 0
                onClicked: {
                    const next = Object.assign({}, root.chartMinutes)
                    for (const id of root.selected) next[id] = modelData
                    root.configure({ chartMinutes: next })
                }
            }
        }
    }

    Repeater {
        model: Settings.groups
        ColumnLayout {
            id: group
            required property var modelData
            Layout.fillWidth: true
            spacing: 5
            Label {
                text: root.strings.t(group.modelData.label)
                font.pixelSize: 12
                opacity: 0.8
            }
            GridLayout {
                columns: root.width >= 370 ? 2 : 1
                uniformCellWidths: true
                Layout.fillWidth: true
                Repeater {
                    model: group.modelData.ids.filter(id => root.metrics.includes(id))
                    ActionButton {
                        required property string modelData
                        readonly property bool selected: root.selected.includes(modelData)
                        Layout.fillWidth: true
                        text: root.strings.t(modelData)
                        description: root.strings.t(modelData + "_help", text)
                        highlighted: selected
                        Accessible.role: Accessible.CheckBox
                        Accessible.checked: selected
                        onClicked: root.configure({ metrics: selected
                            ? root.selected.filter(id => id !== modelData)
                            : root.selected.concat(modelData) })

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 9
                            height: width
                            radius: width / 2
                            border.color: root.metricColors[parent.modelData]
                            color: parent.selected ? border.color : "transparent"
                        }
                    }
                }
            }
        }
    }

    ActionButton {
        Layout.fillWidth: true
        text: root.strings.t("reset_layout")
        onClicked: root.configure({ chartPositions: {}, chartSizes: {} })
    }
}
