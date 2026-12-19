pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons
import "ChartPlacement.js" as Placement
import "DashboardSettings.js" as Settings

Item {
    id: grid

    required property var settings
    required property var ranges
    required property date date
    required property var topThreads
    required property var history
    required property var metricColors
    required property var strings
    signal configure(var changes)
    signal edit()

    readonly property int gap: 12
    property bool newsEnabled: false
    readonly property string tileNames: ["clock", "top_threads"].concat(settings.metrics,
        newsEnabled ? ["news"] : []).join(",")
    readonly property var ids: tileNames.split(",")
    readonly property var size: Placement.geometry(width, height, gap, ids.length)
    readonly property var cells: Placement.arrange(size, ids, settings.chartPositions, settings.chartSizes)
    readonly property int unplacedCount: ids.length - Object.keys(cells).length
    readonly property list<Region> inputRegions: children.map(child => child.inputRegion).filter(region => region)
    readonly property bool rtl: Commons.I18n.rightToLeft

    property string active: ""
    property var target: null
    property point delta: Qt.point(0, 0)
    property bool resizing: false
    readonly property bool menuOpen: styleMenu.visible
    readonly property bool dragging: active !== ""
    readonly property var preview: dragging && target && cells[active]
        ? Placement.preview(size, ids, cells, active, target) : cells

    onCellsChanged: cancel()
    onRtlChanged: cancel()
    onVisibleChanged: if (!visible) {
        cancel()
        styleMenu.close()
    }
    onTileNamesChanged: styleMenu.close()

    function cancel() {
        active = ""
        target = null
    }

    function finish() {
        const layout = Placement.layoutOf(preview)
        configure({
            chartPositions: Object.assign({}, settings.chartPositions, layout.chartPositions),
            chartSizes: Object.assign({}, settings.chartSizes, layout.chartSizes)
        })
        cancel()
    }

    component Snap: NumberAnimation {
        duration: Commons.Style.duration(140)
        easing.type: Easing.OutCubic
    }

    Popup {
        id: styleMenu
        property string metric: ""
        readonly property string selected: grid.settings.chartStyles?.[metric] ?? Settings.defaultStyle(metric)
        padding: 4
        modal: true
        dim: false
        background: Rectangle {
            radius: 10
            color: Commons.Color.background
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.25)
        }
        contentItem: Grid {
            columns: 2
            spacing: 3
            Repeater {
                model: Settings.styles(styleMenu.metric)
                Button {
                    id: option
                    required property string modelData
                    width: 68
                    height: 26
                    hoverEnabled: true
                    highlighted: styleMenu.selected === modelData
                    Accessible.name: grid.strings.t(modelData)
                    ToolTip.visible: hovered
                    ToolTip.delay: 400
                    ToolTip.text: grid.strings.t(modelData + "_help")
                    contentItem: Text {
                        textFormat: Text.PlainText
                        text: grid.strings.t(option.modelData)
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: Commons.Color.foreground
                    }
                    background: Rectangle {
                        radius: 7
                        color: Commons.Util.alpha(grid.metricColors[styleMenu.metric] ?? Commons.Color.accent,
                            option.highlighted ? 0.34 : option.hovered ? 0.18 : 0)
                    }
                    onClicked: {
                        const next = Object.assign({}, grid.settings.chartStyles)
                        next[styleMenu.metric] = modelData
                        styleMenu.close()
                        grid.configure({ chartStyles: next })
                    }
                }
            }
        }
    }

    component Handle: MouseArea {
        id: handle
        required property string tileId
        property bool resize: false
        property point start
        property bool started: false
        readonly property bool current: grid.active === tileId
        readonly property bool chartHeader: !resize && tileId !== "clock" && tileId !== "top_threads" && tileId !== "news"
        acceptedButtons: chartHeader ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
        preventStealing: true
        hoverEnabled: true
        cursorShape: resize ? (grid.rtl ? Qt.SizeBDiagCursor : Qt.SizeFDiagCursor)
            : current ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        ToolTip.visible: containsMouse && !pressed && !grid.dragging
        ToolTip.delay: 500
        ToolTip.text: grid.strings.t(resize ? "resize" : chartHeader ? "chart_actions" : "drag_charts")

        onClicked: mouse => {
            if (mouse.button !== Qt.RightButton) return
            styleMenu.metric = tileId
            const pos = mapToItem(grid, 0, height)
            styleMenu.x = pos.x + Math.max(0, Math.min(width - styleMenu.width, mouse.x - styleMenu.width / 2))
            styleMenu.y = pos.y
            styleMenu.open()
        }
        onPressed: mouse => {
            started = false
            start = mapToItem(grid, mouse.x, mouse.y)
        }
        onPositionChanged: mouse => {
            if (!(pressedButtons & Qt.LeftButton) || (started && !current)) return
            const p = mapToItem(grid, mouse.x, mouse.y)
            const dx = (p.x - start.x) * (grid.rtl ? -1 : 1)
            const dy = p.y - start.y
            grid.delta = Qt.point(dx, dy)
            if (!started) {
                if (Math.abs(dx) + Math.abs(dy) < Qt.styleHints.startDragDistance) return
                started = true
                grid.resizing = resize
                grid.active = tileId
            }
            const [x, y, w, h] = grid.cells[tileId]
            const col = Math.round(dx / grid.size.columnStep)
            const row = Math.round(dy / grid.size.rowStep)
            const next = resize
                ? [x, y, Math.max(1, Math.min(4, grid.size.columns - x, w + col)),
                         Math.max(1, Math.min(4, grid.size.rows - y, h + row))]
                : [Math.max(0, Math.min(grid.size.columns - w, x + col)),
                   Math.max(0, Math.min(grid.size.rows - h, y + row)), w, h]
            if (!grid.target || grid.target.some((value, i) => value !== next[i]))
                grid.target = next
        }
        onReleased: {
            if (!current || !grid.target) return
            if (grid.preview[tileId].some((value, i) => value !== grid.cells[tileId][i]))
                grid.finish()
            else grid.cancel()
        }
        onCanceled: if (current) grid.cancel()
    }

    Repeater {
        model: grid.ids

        Rectangle {
            id: tile
            required property string modelData
            readonly property var cell: grid.preview[modelData]
            readonly property bool moving: grid.active === modelData
            readonly property bool animate: !moving && visible && ready
            property bool ready: false
            Component.onCompleted: ready = true
            readonly property var origin: grid.cells[modelData]
            readonly property real leftEdge: moving && origin ? origin[0] * grid.size.columnStep : 0
            readonly property real topEdge: moving && origin ? origin[1] * grid.size.rowStep : 0
            readonly property Region inputRegion: Region { item: tile.visible ? tile : null }

            visible: !!cell
            // Track the pointer continuously. Only the drop target and neighboring
            // tiles use the snapped preview while the pointer is down.
            width: moving && grid.resizing && origin
                ? Math.max(grid.size.columnStep, Math.min(4 * grid.size.columnStep,
                    grid.width - leftEdge + grid.gap, origin[2] * grid.size.columnStep + grid.delta.x)) - grid.gap
                : cell ? Math.max(0, cell[2] * grid.size.columnStep - grid.gap) : 0
            height: moving && grid.resizing && origin
                ? Math.max(grid.size.rowStep, Math.min(4 * grid.size.rowStep,
                    grid.height - topEdge + grid.gap, origin[3] * grid.size.rowStep + grid.delta.y)) - grid.gap
                : cell ? Math.max(0, cell[3] * grid.size.rowStep - grid.gap) : 0
            x: {
                const left = moving
                    ? Math.max(0, Math.min(grid.width - width, leftEdge + (grid.resizing ? 0 : grid.delta.x)))
                    : cell ? cell[0] * grid.size.columnStep : 0
                return grid.rtl ? grid.size.columns * grid.size.columnStep - grid.gap - width - left : left
            }
            y: moving ? Math.max(0, Math.min(grid.height - height, topEdge + (grid.resizing ? 0 : grid.delta.y)))
                : cell ? cell[1] * grid.size.rowStep : 0
            Behavior on x { enabled: tile.animate; Snap {} }
            Behavior on y { enabled: tile.animate; Snap {} }
            Behavior on width { enabled: tile.animate; Snap {} }
            Behavior on height { enabled: tile.animate; Snap {} }
            z: moving ? 1 : 0
            radius: 16
            color: Commons.Util.alpha(Commons.Color.background, moving ? 1 : 0.85)
            border.width: moving ? 2 : 1
            border.color: moving ? Commons.Color.accent : Commons.Util.alpha(Commons.Color.foreground, 0.2)
            LayoutMirroring.enabled: grid.rtl
            LayoutMirroring.childrenInherit: true

            Loader {
                anchors.fill: parent
                active: tile.visible
                sourceComponent: tile.modelData === "clock" ? clockCard
                    : tile.modelData === "top_threads" ? threads
                    : tile.modelData === "news" ? newsCard : metric
            }

            Component {
                id: newsCard
                Loader {
                    source: Qt.resolvedUrl("../lidaning.news/NewsTile.qml")
                }
            }

            Component {
                id: threads
                ThreadList {
                    topThreads: grid.topThreads
                    metricColors: grid.metricColors
                    strings: grid.strings
                }
            }

            Component {
                id: clockCard
                ClockTile {
                    date: grid.date
                    strings: grid.strings
                    onEdit: grid.edit()
                }
            }

            Component {
                id: metric
                MetricChart {
                    metric: tile.modelData
                    chartStyle: grid.settings.chartStyles?.[tile.modelData] ?? Settings.defaultStyle(tile.modelData)
                    strings: grid.strings
                    trace: grid.metricColors[tile.modelData] ?? Commons.Color.accent
                    history: grid.history
                    minutes: grid.settings.chartMinutes[tile.modelData] ?? 2
                    ranges: grid.ranges
                    onRangeRequested: value => {
                        const next = Object.assign({}, grid.settings.chartMinutes)
                        next[tile.modelData] = value
                        grid.configure({ chartMinutes: next })
                    }
                }
            }

            Handle {
                tileId: tile.modelData
                width: parent.width - (tile.modelData === "clock" ? 46 : 0)
                height: tile.modelData === "clock" ? parent.height - 24 : 32
                Text {
                    x: grid.rtl ? parent.width - width - 10 : 10
                    y: 8
                    textFormat: Text.PlainText
                    text: "⠿"
                    color: Commons.Color.foreground
                    opacity: parent.containsMouse ? 1 : 0.45
                    font.pixelSize: 14
                }
            }

            Handle {
                tileId: tile.modelData
                id: resizeHandle
                resize: true
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                width: 26
                height: 26
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        x: 6 + index * 5
                        y: 12 + index * 3
                        width: 14 - index * 4
                        height: 2
                        radius: 1
                        rotation: grid.rtl ? 45 : -45
                        color: resizeHandle.containsMouse ? Commons.Color.accent : Commons.Color.foreground
                        opacity: resizeHandle.containsMouse ? 1 : 0.45
                    }
                }
            }
        }
    }
}
