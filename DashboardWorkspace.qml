import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons

Item {
    id: workspace

    required property date date
    required property var settings
    required property var ranges
    required property var metrics
    required property var history
    required property var topThreads
    required property var metricColors
    required property var strings
    required property bool saveFailed
    property bool historyError: false
    property bool newsEnabled: false
    property bool editing: false
    readonly property bool menuOpen: charts.menuOpen
    readonly property bool dragging: charts.dragging
    readonly property list<Region> chartRegions: charts.inputRegions
    signal configure(var changes)

    readonly property int sideMargin: width < 880 ? 24 : 56
    readonly property int topMargin: height < 660 ? 40 : 76

    ChartGrid {
        id: charts
        x: workspace.sideMargin
        y: workspace.topMargin
        width: Math.max(0, workspace.width - 2 * workspace.sideMargin)
        height: Math.max(0, workspace.height - workspace.topMargin - 24)
        settings: workspace.settings
        ranges: workspace.ranges
        date: workspace.date
        newsEnabled: workspace.newsEnabled
        topThreads: workspace.topThreads
        history: workspace.history
        metricColors: workspace.metricColors
        strings: workspace.strings
        onConfigure: changes => workspace.configure(changes)
        onEdit: workspace.editing = true
    }

    Rectangle {
        anchors.fill: parent
        visible: workspace.editing
        color: Commons.Util.alpha(Commons.Color.background, 0.6)
        MouseArea {
            anchors.fill: parent
            onClicked: workspace.editing = false
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(448, parent.width - 24)
            height: Math.min(charts.height, settingsPanel.implicitHeight + 36)
            color: Commons.Color.background
            radius: 16
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.22)
            MouseArea { anchors.fill: parent }
            Flickable {
                anchors.fill: parent
                anchors.margins: 16
                contentWidth: width
                contentHeight: settingsPanel.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                ScrollBar.vertical: ScrollBar {}

                Dashboard {
                    id: settingsPanel
                    width: parent.width
                    selected: workspace.settings.metrics
                    metrics: workspace.metrics
                    metricColors: workspace.metricColors
                    strings: workspace.strings
                    ranges: workspace.ranges
                    chartMinutes: workspace.settings.chartMinutes
                    onConfigure: changes => workspace.configure(changes)
                    onClose: workspace.editing = false
                }
            }
        }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Math.max(0, workspace.topMargin - height - 6)
        textFormat: Text.PlainText
        visible: workspace.saveFailed || workspace.historyError || charts.unplacedCount > 0
        text: workspace.saveFailed ? workspace.strings.t("error")
            : workspace.historyError ? workspace.strings.t("history_error")
            : workspace.strings.tn("charts_overflow", charts.unplacedCount)
                .arg(Commons.I18n.formatNumber(charts.unplacedCount, 0))
        font.pixelSize: 13
        color: Commons.Color.foreground
        style: Text.Outline
        styleColor: Commons.Color.background
    }
}
