pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "DashboardSettings.js" as Settings

Scope {
    id: root

    property var shell: null
    readonly property string pluginId: "lidaning.dashboard"
    readonly property var defaults: ["cpu", "memory", "storage", "battery"]
    readonly property var palette: ({
        cpu: "#ff785f", memory: "#ce91ff", storage: "#54e6a3", battery: "#ffd45e",
        swap: "#78b6ff", io_wait: "#ffa87a", cpu_clock: "#8bbaff", amd_vram: "#c7a2ff",
        battery_draw: "#ff9f56", battery_health: "#a0e676", wifi_signal: "#57c4ff",
        fan1: "#58e4c6", fan2: "#70c9ff", disk_read: "#5cdd98", disk_write: "#f8aa65",
        memory_pressure: "#ec83cb", io_pressure: "#ff8675",
        net_rx: "#52dcff", net_tx: "#ff85c9", cpu_temp: "#ffae58", ssd_temp: "#9fe86e",
        amd_gpu: "#ff676f", amd_temp: "#f99472", nvidia_gpu: "#b4f253", nvidia_temp: "#61eccf"
    })
    readonly property var metrics: Object.keys(palette)
    property var settings: Settings.normalize(null, metrics, defaults)
    property bool settingsLoaded: false
    property bool newsEnabled: false
    property bool historyError: false
    readonly property bool recordThreads: settingsLoaded && settings.historyDays > 0
    readonly property string sampledMetrics: settings.metrics.slice().sort()
        .concat(recordThreads ? ["top_threads"] : []).join(",")
    readonly property int sampleLimit: 1 + Math.max(...Settings.ranges) * 30
    property var history: []
    readonly property string samplerArgs: settingsLoaded && sampledMetrics
        ? "--history-days=" + settings.historyDays + "," + sampledMetrics : ""
    onSamplerArgsChanged: {
        if (!samplerArgs) history = []
        historyError = false
    }
    readonly property bool watchingThreads: desktops.instances.some(panel => panel.visible)
        || overlays.instances.some(panel => panel.visible)
    onWatchingThreadsChanged: if (!watchingThreads && !recordThreads) topThreads = []
    property var topThreads: []
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR")
    property var placement: []
    readonly property string targetOutput: placement[0] ?? ""
    readonly property int targetWorkspace: Number(placement[1]) || 0
    property var overlayPlacement: null
    property bool saveFailed: false

    function workspaceOn(monitor) {
        return monitor?.lastIpcObject?.specialWorkspace?.name
            || monitor?.activeWorkspace?.name || ""
    }

    Commons.ShellIpc {
        target: "dotfiles.dashboard"
        function open(): void {
            const monitor = Hyprland.focusedMonitor
            const workspace = root.workspaceOn(monitor)
            if (workspace && !root.shell?.sessionLocked)
                root.overlayPlacement = { output: monitor.name, workspace: workspace }
        }
        function hide(): void { root.overlayPlacement = null }
        function isOpen(): bool { return root.overlayPlacement !== null }
    }

    Commons.Translations {
        id: translations
        directory: Qt.resolvedUrl("i18n")
    }

    function applySettings(text) {
        try {
            const plugins = JSON.parse(text).plugins ?? []
            const entry = plugins.find(plugin => plugin?.id === root.pluginId)
            newsEnabled = plugins.some(plugin => plugin?.id === "lidaning.news" && plugin.enabled !== false)
            const next = Settings.normalize(entry, metrics, defaults)
            if (JSON.stringify(next) !== JSON.stringify(settings)) settings = next
        } catch (error) {
            console.warn("Workspace dashboard could not read its settings:", error)
        }
    }

    function saveSettings(changes) {
        const next = Settings.normalize(Object.assign({}, settings, changes), metrics, defaults)
        if (JSON.stringify(next) === JSON.stringify(settings)) return
        saveFailed = !shell?.updateEntryInline(pluginId, next)
        if (!saveFailed) settings = next
    }

    function acceptSample(line) {
        let sample
        try {
            sample = JSON.parse(line)
        } catch (error) {
            console.warn("Invalid dashboard sample:", error)
            return
        }
        if (Array.isArray(sample?.top_threads)) {
            if (recordThreads || watchingThreads) topThreads = sample.top_threads.slice(0, 5)
            // The initial thread-only reading has no chart values yet.
            if (!Number.isSafeInteger(sample.time)) return
        }
        if (Array.isArray(sample?.history)) {
            const recent = sample.history.slice(-sampleLimit)
            if (recent.length && recent.every((row, i) => Number.isSafeInteger(row?.time)
                    && (!i || row.time > recent[i - 1].time))) {
                // Keep any live readings that could not be written during a DB outage.
                const byTime = new Map()
                for (const row of recent.concat(history)) byTime.set(row.time, row)
                history = Array.from(byTime.values()).sort((a, b) => a.time - b.time).slice(-sampleLimit)
            }
            return
        }
        historyError = sample?.history_error === true
        const point = { time: Number.isSafeInteger(sample?.time) ? sample.time : Date.now() }
        for (const id of settings.metrics) {
            const value = sample?.[id]
            point[id] = Number.isFinite(value) ? (id === "wifi_signal" ? value : Math.max(0, value)) : null
        }
        // One bounded timeline shared by all displays and time ranges.
        const last = history[history.length - 1]
        const next = last && last.time < point.time ? history.slice(1 - sampleLimit) : []
        next.push(point)
        history = next
    }

    FileView {
        path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.applySettings(text())
            root.settingsLoaded = true
        }
        onLoadFailed: root.settingsLoaded = true
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    FileView {
        path: root.runtime ? root.runtime + "/omarchy-dashboard-output" : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.placement = text().split("\t")
    }

    Instantiator {
        model: root.samplerArgs ? [root.samplerArgs] : []
        delegate: Process {
            required property string modelData
            command: ["/usr/bin/python3", "-I", "-u", Quickshell.env("HOME") +
                      "/.config/omarchy/plugins/lidaning.dashboard/sample.py",
                      ...modelData.split(",")]
            running: true
            stdout: SplitParser {
                onRead: line => root.acceptSample(line)
            }
        }
    }

    Process {
        command: ["/usr/bin/python3", "-I", "-u", Quickshell.env("HOME") +
                  "/.config/omarchy/plugins/lidaning.dashboard/sample.py", "top_threads"]
        running: root.settingsLoaded && !root.recordThreads && root.watchingThreads
        stdout: SplitParser {
            onRead: line => root.acceptSample(line)
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (["workspacev2", "activespecialv2", "activespecial", "moveworkspacev2",
                 "monitoraddedv2", "monitorremovedv2", "changeworkspaceid",
                 "configreloaded"].includes(event.name)) {
                Hyprland.refreshMonitors()
                Hyprland.refreshWorkspaces()
            }
        }
    }

    Variants {
        id: desktops
        model: Quickshell.screens

        PanelWindow {
            id: panel
            required property var modelData
            readonly property bool showsDashboard: root.targetOutput === modelData.name
                && root.targetWorkspace > 0
                && Hyprland.monitors.values.some(monitor => monitor.name === modelData.name
                    && monitor.activeWorkspace?.id === root.targetWorkspace)
                && !root.shell?.sessionLocked

            screen: modelData
            visible: root.shell !== null && showsDashboard
            onShowsDashboardChanged: if (!showsDashboard) dashboard.editing = false
            color: "transparent"
            anchors { top: true; right: true; bottom: true; left: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "workspace-dashboard"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            // Hyprland gives an on-demand layer focus when it maps. Remap
            // only the keyboard surface after the reader finishes closing.
            PanelWindow {
                id: newsKeys
                readonly property var monitor: Hyprland.monitorFor(panel.modelData)
                property var reader: null
                Timer {
                    running: panel.visible && root.newsEnabled && !newsKeys.reader
                    triggeredOnStart: true
                    repeat: true
                    interval: 1500
                    onTriggered: newsKeys.reader = Commons.IpcRegistry.handlerFor("dotfiles.news")
                }
                screen: panel.modelData
                visible: panel.visible && root.newsEnabled && !reader?.readerVisible
                    && monitor === Hyprland.focusedMonitor
                    && monitor?.activeWorkspace?.toplevels.values.length === 0
                    && !monitor?.lastIpcObject?.specialWorkspace?.name
                implicitWidth: 1
                implicitHeight: 1
                color: "transparent"
                mask: Region {}
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.namespace: "dashboard-news-keys"
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

                Shortcut {
                    sequence: "N"
                    autoRepeat: false
                    enabled: newsKeys.visible && !dashboard.editing && !dashboard.menuOpen && !dashboard.dragging
                    onActivated: newsKeys.reader?.open(panel.modelData.name, -1)
                }
            }

            mask: Region {
                item: dashboard.dragging || dashboard.editing || dashboard.menuOpen ? dashboard : null
                regions: dashboard.chartRegions
            }

            DashboardView {
                id: dashboard
                anchors.fill: parent
                visible: panel.visible
            }
        }
    }

    Variants {
        id: overlays
        model: Quickshell.screens

        PanelWindow {
            id: overlayPanel
            required property var modelData
            readonly property bool showsDashboard: root.overlayPlacement?.output === modelData.name
                && root.workspaceOn(Hyprland.monitorFor(modelData)) === root.overlayPlacement.workspace
                && !root.shell?.sessionLocked

            screen: modelData
            visible: root.shell !== null && showsDashboard
            onShowsDashboardChanged: {
                if (!showsDashboard) {
                    overlayView.editing = false
                    if (root.overlayPlacement?.output === modelData.name)
                        root.overlayPlacement = null
                }
            }
            Component.onDestruction: {
                if (root.overlayPlacement?.output === modelData.name)
                    root.overlayPlacement = null
            }
            color: Commons.Util.alpha(Commons.Color.background, 0.75)
            anchors { top: true; right: true; bottom: true; left: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "workspace-dashboard"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            Shortcut {
                sequence: "Escape"
                enabled: overlayPanel.visible
                onActivated: root.overlayPlacement = null
            }

            DashboardView {
                id: overlayView
                anchors.fill: parent
                visible: overlayPanel.visible
            }
        }
    }

    component DashboardView: DashboardWorkspace {
        date: clock.date
        newsEnabled: root.newsEnabled
        settings: root.settings
        ranges: Settings.ranges
        metrics: root.metrics
        history: root.history
        topThreads: root.topThreads
        strings: translations
        saveFailed: root.saveFailed
        historyError: root.historyError
        metricColors: root.palette
        onConfigure: changes => root.saveSettings(changes)
    }
}
