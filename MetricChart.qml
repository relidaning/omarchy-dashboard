import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "DashboardSettings.js" as Settings

Item {
    id: root

    required property string metric
    required property var strings
    required property var history
    required property string chartStyle
    required property int minutes
    required property var ranges
    required property color trace
    signal rangeRequested(int value)

    readonly property string unit: Settings.unit(metric)
    readonly property bool bucketed: chartStyle === "bars" || chartStyle === "heat"
    readonly property bool gauge: chartStyle === "gauge"
    readonly property real endTime: history.length ? history[history.length - 1].time : 0
    readonly property real span: minutes * 60000
    readonly property var series: {
        const data = history
        const start = endTime - span
        const points = []
        let peak = null
        let total = 0
        let count = 0
        for (let i = data.length - 1; i >= 0 && data[i].time >= start; i--) {
            const value = data[i][metric]
            if (!Number.isFinite(value)) continue
            peak = peak === null ? value : Math.max(peak, value)
            total += value
            count++
            points.push({ time: data[i].time, value: value })
        }
        return { points, peak, average: count ? total / count : null }
    }
    readonly property real scaleMin: unit === "dbm" ? -100 : 0
    readonly property real scaleMax: {
        const peak = series.peak ?? 0
        if (unit === "rate") return Math.max(1024, peak)
        if (unit === "temperature") return Math.max(110, peak)
        if (unit === "rpm") return Math.max(3000, peak)
        if (unit === "watts") return Math.max(10, peak)
        if (unit === "ghz") return Math.max(4, peak)
        if (unit === "dbm") return 0
        if (metric.endsWith("_pressure") && !gauge) return Math.max(1, peak)
        return 100
    }
    readonly property var latest: series.points[0]?.time === endTime ? series.points[0].value : null
    // Group dense samples into pixel-sized time buckets, retaining the peak.
    // Hit testing uses the same buckets so each bar reports its actual reading.
    readonly property int bucketCount: Math.max(1, Math.min(minutes * 30, Math.floor(plot.width / (chartStyle === "heat" ? 8 : 5))))
    readonly property real bucketWidth: plot.width / bucketCount
    readonly property var buckets: {
        if (!bucketed) return []
        const result = []
        for (const point of series.points) {
            const i = Math.min(bucketCount - 1, Math.floor((endTime - point.time) * bucketCount / span))
            if (!result[i] || point.value > result[i].value) result[i] = point
        }
        return result
    }
    readonly property int hoveredBucket: Math.min(bucketCount - 1,
        Math.floor((plot.width - hover.point.position.x) / bucketWidth))
    readonly property var hoveredPoint: {
        if (gauge || !hover.hovered || !series.points.length) return null
        if (bucketed) return buckets[hoveredBucket] ?? null
        const time = endTime - span * (1 - hover.point.position.x / plot.width)
        let closest = null
        let delta = Math.max(1500, span * 5 / plot.width)
        for (const point of series.points) {
            const distance = Math.abs(time - point.time)
            if (distance < delta) {
                closest = point
                delta = distance
            }
        }
        return closest
    }

    function formatValue(value) {
        if (value === null) return "—"
        if (unit === "temperature") return Commons.I18n.formatNumber(value, 0) + "°C"
        if (unit === "percent") return Commons.I18n.formatNumber(value, metric.endsWith("_pressure") ? 2 : 0) + "%"
        if (unit === "dbm") return Commons.I18n.formatNumber(value, 0) + " dBm"
        if (unit === "ghz") return Commons.I18n.formatNumber(value, 2) + " GHz"
        if (unit === "rpm") return Commons.I18n.formatNumber(value, 0) + " RPM"
        if (unit === "watts") return Commons.I18n.formatNumber(value, 1) + " W"
        if (value >= 1073741824) return Commons.I18n.formatNumber(value / 1073741824, 1) + " GiB/s"
        if (value >= 1048576) return Commons.I18n.formatNumber(value / 1048576, 1) + " MiB/s"
        return Commons.I18n.formatNumber(value / 1024, 1) + " KiB/s"
    }

    function plotX(time) {
        return 2 + (1 - (endTime - time) / span) * (plot.width - 4)
    }

    function fraction(value) {
        return Math.max(0, Math.min(1, (value - scaleMin) / (scaleMax - scaleMin)))
    }

    function plotY(value) {
        return 2 + (1 - fraction(value)) * (plot.height - 4)
    }

    Accessible.name: title.text + " · " + amount.text + " · " + rangeText.text

    component Label: Text {
        textFormat: Text.PlainText
        font.family: "sans-serif"
        font.pixelSize: 12
        color: Commons.Color.foreground
        elide: Text.ElideRight
    }

    Label {
        id: title
        anchors.left: parent.left
        anchors.leftMargin: 26
        anchors.verticalCenter: amount.verticalCenter
        width: Math.max(0, root.width - 42 - amount.width)
        text: root.strings.t(root.metric)
        font.weight: Font.DemiBold
        font.pixelSize: root.width < 230 ? 12 : 14
    }

    Label {
        id: amount
        opacity: dialValue.visible ? 0 : 1
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.top: parent.top
        anchors.topMargin: 8
        text: root.formatValue(root.hoveredPoint?.value ?? root.latest)
        font.family: Commons.Style.font.family
        font.pixelSize: root.width < 230 ? 12 : 16
        font.bold: true
        color: root.trace
    }

    Canvas {
        id: plot
        anchors.fill: parent
        anchors.margins: 12
        anchors.topMargin: 34
        anchors.bottomMargin: 32
        property string styleName: root.chartStyle
        property var values: root.bucketed ? root.buckets : root.series.points
        onStyleNameChanged: requestPaint()
        readonly property real dialRadius: Math.min(width / 2, height / 1.8) * 0.86
        property color traceColor: root.trace
        property color gridColor: Commons.Util.alpha(Commons.Color.foreground, 0.14)
        onValuesChanged: requestPaint()
        onTraceColorChanged: requestPaint()
        onGridColorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (width < 5 || height < 5) return
            const bottom = height - 2
            if (root.gauge) {
                const start = Math.PI * 0.75
                const sweep = Math.PI * 1.5
                ctx.lineWidth = Math.max(3, dialRadius * 0.15)
                ctx.lineCap = "round"
                ctx.strokeStyle = gridColor
                ctx.beginPath()
                ctx.arc(width / 2, height * 0.57, dialRadius, start, start + sweep)
                ctx.stroke()
                if (root.latest !== null && root.latest > 0) {
                    ctx.strokeStyle = traceColor
                    ctx.beginPath()
                    ctx.arc(width / 2, height * 0.57, dialRadius, start, start + sweep * root.fraction(root.latest))
                    ctx.stroke()
                }
                return
            }
            if (styleName === "heat") {
                const pad = Math.floor(height * 0.22)
                for (let i = 0; i < values.length; i++) {
                    if (!values[i]) continue
                    const left = Math.round(width - (i + 1) * root.bucketWidth)
                    const right = Math.round(width - i * root.bucketWidth)
                    ctx.fillStyle = Commons.Util.alpha(traceColor, 0.10 + 0.90 * Math.sqrt(root.fraction(values[i].value)))
                    ctx.fillRect(left, pad, Math.max(1, right - left - 1), height - pad * 2)
                }
                return
            }
            ctx.lineCap = "butt"
            ctx.lineWidth = 1
            ctx.strokeStyle = gridColor
            ctx.beginPath()
            for (const y of [2, height / 2, bottom]) {
                ctx.moveTo(0, y)
                ctx.lineTo(width, y)
            }
            ctx.stroke()
            if (!values.length) return

            if (styleName === "bars") {
                ctx.fillStyle = traceColor
                const barWidth = Math.max(1, Math.floor(root.bucketWidth * 0.76))
                for (let i = 0; i < values.length; i++) {
                    const point = values[i]
                    if (!point) continue
                    const x = width - (i + 0.5) * root.bucketWidth
                    const h = Math.max(1, bottom - root.plotY(point.value))
                    ctx.fillRect(Math.round(x - barWidth / 2), bottom - h, barWidth, h)
                }
                return
            }
            let gradient = null
            if (styleName === "area") {
                gradient = ctx.createLinearGradient(0, 0, 0, bottom)
                gradient.addColorStop(0, Commons.Util.alpha(traceColor, 0.38))
                gradient.addColorStop(1, Commons.Util.alpha(traceColor, 0.04))
            }
            ctx.strokeStyle = traceColor
            ctx.lineWidth = 2
            ctx.lineJoin = "round"
            // Newest to oldest. Leave a gap for missed samples and suspend.
            for (let i = 0; i < values.length;) {
                const first = i
                const startX = root.plotX(values[i].time)
                const startY = root.plotY(values[i].value)
                ctx.beginPath()
                ctx.moveTo(startX, startY)
                i++
                while (i < values.length && values[i - 1].time - values[i].time < 3500) {
                    const y = root.plotY(values[i].value)
                    if (styleName === "steps") ctx.lineTo(root.plotX(values[i - 1].time), y)
                    ctx.lineTo(root.plotX(values[i].time), y)
                    i++
                }
                if (i === first + 1) {
                    ctx.arc(startX, startY, 2, 0, 2 * Math.PI)
                    ctx.fillStyle = traceColor
                } else {
                    ctx.stroke()
                    if (!gradient) continue
                    ctx.lineTo(root.plotX(values[i - 1].time), bottom)
                    ctx.lineTo(startX, bottom)
                    ctx.closePath()
                    ctx.fillStyle = gradient
                }
                ctx.fill()
            }
        }

        Label {
            id: dialValue
            visible: root.gauge && plot.dialRadius >= 33 && root.latest !== null
            anchors.centerIn: parent
            anchors.verticalCenterOffset: plot.height * 0.07
            text: amount.text
            font.pixelSize: Math.min(32, plot.dialRadius * 0.4)
            font.weight: Font.DemiBold
            color: root.trace
        }

        HoverHandler { id: hover }
        Rectangle {
            visible: !!root.hoveredPoint
            x: root.bucketed ? plot.width - (root.hoveredBucket + 0.5) * root.bucketWidth
                : root.hoveredPoint ? root.plotX(root.hoveredPoint.time) : 0
            width: 1
            height: plot.height
            color: root.bucketed ? Commons.Color.foreground : root.trace
        }
        Label {
            anchors.centerIn: parent
            visible: root.latest === null && !root.hoveredPoint
            text: root.strings.t("unavailable")
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 6
        width: rangeText.implicitWidth + 14
        height: 21
        radius: 6
        color: Commons.Util.alpha(root.trace, rangeMouse.containsMouse ? 0.26 : 0.11)
        Label {
            id: rangeText
            anchors.centerIn: parent
            text: root.strings.t("range").arg(Commons.I18n.formatNumber(root.minutes, 0))
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: root.trace
        }
        MouseArea {
            id: rangeMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            ToolTip.visible: containsMouse
            ToolTip.delay: 400
            ToolTip.text: root.strings.t("cycle_range")
            onClicked: root.rangeRequested(root.ranges[(root.ranges.indexOf(root.minutes) + 1) % root.ranges.length])
        }
    }

    Label {
        anchors.right: parent.right
        anchors.rightMargin: 29
        anchors.verticalCenter: rangeMouse.parent.verticalCenter
        font.pixelSize: 11
        opacity: 0.8
        readonly property string summary: root.strings.t("summary")
            .arg(root.formatValue(root.series.average)).arg(root.formatValue(root.series.peak))
        text: root.hoveredPoint
            ? Qt.locale(Commons.I18n.formatLocale).toString(new Date(root.hoveredPoint.time), "HH:mm:ss")
            : root.width >= 280 ? summary : root.strings.t("now")
        visible: implicitWidth <= root.width - rangeMouse.width - 45
    }
}
