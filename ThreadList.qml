pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons as Commons

Item {
    id: root
    required property var topThreads
    required property var metricColors
    required property var strings

    function formatRss(kib) {
        if (kib >= 1048576) return Commons.I18n.formatNumber(kib / 1048576, 1) + " GiB"
        if (kib >= 1024) return Commons.I18n.formatNumber(kib / 1024, 0) + " MiB"
        return Commons.I18n.formatNumber(kib, 0) + " KiB"
    }

    component Label: Text {
        textFormat: Text.PlainText
        font.family: Commons.Style.font.family
        color: Commons.Color.foreground
    }

    component ThreadMeter: ColumnLayout {
        id: meter
        required property string amount
        required property real fraction
        required property color trace
        Layout.fillWidth: false
        spacing: 4

        Label {
            Layout.fillWidth: true
            text: meter.amount
            horizontalAlignment: Text.AlignRight
            font.pixelSize: 11
            font.weight: Font.DemiBold
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 4
            radius: 2
            color: Commons.Util.alpha(meter.trace, 0.18)

            Rectangle {
                anchors.left: parent.left
                width: parent.width * meter.fraction
                height: parent.height
                radius: parent.radius
                color: meter.trace
            }
        }
    }

    Label {
        anchors.left: parent.left
        anchors.leftMargin: 26
        y: 10
        text: root.strings.t("top_threads")
        font.pixelSize: 14
        font.weight: Font.DemiBold
    }

    Flickable {
        id: threadCard
        readonly property bool compact: width < 280
        readonly property bool narrow: width < 230
        readonly property int rowPadding: 7
        readonly property int columnGap: compact ? 6 : 10
        readonly property int memoryWidth: narrow ? 49 : compact ? 62 : 82
        readonly property int cpuWidth: compact ? 42 : 54
        readonly property real maxRss: Math.max(1, root.topThreads[0]?.rss_kib ?? 0)

        anchors.fill: parent
        anchors.topMargin: 32
        anchors.bottomMargin: 12
        contentWidth: width
        contentHeight: threadList.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}

        ColumnLayout {
            id: threadList
            x: 12
            height: Math.max(threadCard.height, implicitHeight)
            width: parent.width - 24
            spacing: 4

            Label {
                visible: root.topThreads.length === 0
                text: root.strings.t("unavailable")
                font.pixelSize: 12
                opacity: 0.7
            }

            RowLayout {
                visible: root.topThreads.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: threadCard.rowPadding
                Layout.rightMargin: threadCard.rowPadding
                spacing: threadCard.columnGap

                Label {
                    Layout.fillWidth: true
                    text: root.strings.t("process")
                    font.pixelSize: 10
                    opacity: 0.7
                }

                Label {
                    Layout.preferredWidth: threadCard.memoryWidth
                    text: root.strings.t("memory_descending")
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    HoverHandler { id: memoryHeaderHover }
                    ToolTip.visible: memoryHeaderHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: root.strings.t("process_rss")
                }

                Label {
                    visible: !threadCard.narrow
                    Layout.preferredWidth: threadCard.cpuWidth
                    text: root.strings.t("cpu")
                    horizontalAlignment: Text.AlignRight
                    font.pixelSize: 10
                    opacity: 0.7
                    HoverHandler { id: cpuHeaderHover }
                    ToolTip.visible: cpuHeaderHover.hovered
                    ToolTip.delay: 500
                    ToolTip.text: root.strings.t("thread_cpu")
                }
            }

            Repeater {
                model: root.topThreads.length

                Rectangle {
                    id: threadRow
                    required property int index
                    readonly property var thread: root.topThreads[index] ?? ({})
                    readonly property var cpu: thread.cpu ?? null
                    readonly property real rss: thread.rss_kib ?? 0

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: threadCells.implicitHeight + 10
                    color: Commons.Util.alpha(Commons.Color.foreground, 0.055)
                    radius: 7

                    RowLayout {
                        id: threadCells
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: threadCard.rowPadding
                        anchors.rightMargin: threadCard.rowPadding
                        spacing: threadCard.columnGap

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            Label {
                                id: processLabel
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: threadRow.thread.process_name ?? ""
                                elide: Text.ElideRight
                                font.family: "sans-serif"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            Label {
                                id: threadLabel
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: {
                                    const thread = threadRow.thread
                                    return thread.name && thread.name !== thread.process_name
                                        ? root.strings.t("named_thread").arg(String(thread.tid)).arg(thread.name)
                                        : root.strings.t("thread_id").arg(String(thread.tid ?? ""))
                                }
                                elide: Text.ElideRight
                                opacity: 0.68
                                font.family: "sans-serif"
                                font.pixelSize: 10
                            }

                            HoverHandler { id: identityHover }
                            ToolTip {
                                visible: identityHover.hovered && (processLabel.truncated || threadLabel.truncated)
                                delay: 500
                                contentItem: Label {
                                    textFormat: Text.PlainText
                                    text: processLabel.text + "\n" + threadLabel.text
                                    font.pixelSize: 12
                                }
                            }
                        }

                        ThreadMeter {
                            Layout.preferredWidth: threadCard.memoryWidth
                            amount: root.formatRss(threadRow.rss)
                            fraction: threadRow.rss / threadCard.maxRss
                            trace: root.metricColors.memory
                        }

                        ThreadMeter {
                            visible: !threadCard.narrow
                            Layout.preferredWidth: threadCard.cpuWidth
                            amount: threadRow.cpu === null ? "—" : Commons.I18n.formatNumber(threadRow.cpu, 1) + "%"
                            fraction: (threadRow.cpu ?? 0) / 100
                            trace: root.metricColors.cpu
                        }
                    }
                }
            }
        }
    }

}
