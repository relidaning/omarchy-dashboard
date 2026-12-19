.pragma library

var ranges = [1, 2, 5, 15]

var groups = [
    { label: "compute", ids: ["cpu", "cpu_clock", "memory", "swap", "memory_pressure", "io_wait"] },
    { label: "power_cooling", ids: ["battery", "battery_draw", "battery_health", "cpu_temp", "fan1", "fan2"] },
    { label: "drives", ids: ["storage", "ssd_temp", "disk_read", "disk_write", "io_pressure"] },
    { label: "network", ids: ["net_rx", "net_tx", "wifi_signal"] },
    { label: "graphics", ids: ["amd_gpu", "amd_temp", "amd_vram", "nvidia_gpu", "nvidia_temp"] }
]

function unit(id) {
    if (id.startsWith("net_") || id.startsWith("disk_")) return "rate"
    if (id.endsWith("_temp")) return "temperature"
    if (id.startsWith("fan")) return "rpm"
    if (id === "battery_draw") return "watts"
    if (id === "cpu_clock") return "ghz"
    if (id === "wifi_signal") return "dbm"
    return "percent"
}

function styles(id) {
    const options = ["line", "bars", "area", "steps", "heat"]
    if (unit(id) === "percent") options.push("gauge")
    return options
}

function defaultStyle(id) {
    if (id.startsWith("disk_")) return "bars"
    if (id.startsWith("fan")) return "steps"
    if (id.endsWith("_pressure")) return "heat"
    if (id === "battery_health" || id === "amd_vram") return "gauge"
    if (id === "wifi_signal" || id === "cpu_clock") return "line"
    return "area"
}

function normalize(entry, metrics, defaults) {
    const selection = Array.isArray(entry?.metrics)
        ? entry.metrics.filter((id, i, ids) => metrics.includes(id) && ids.indexOf(id) === i)
        : defaults
    const chartPositions = {}
    const chartSizes = {}
    const chartMinutes = {}
    const chartStyles = {}
    for (const id of ["clock", "top_threads", "news"].concat(metrics)) {
        const pos = entry?.chartPositions?.[id]
        if (Array.isArray(pos) && pos.length === 2 && pos.every(n => Number.isSafeInteger(n) && n >= 0))
            chartPositions[id] = pos
        const size = entry?.chartSizes?.[id]
        if (Array.isArray(size) && size.length === 2 && size.every(n => Number.isInteger(n) && n >= 1 && n <= 4))
            chartSizes[id] = size
        const style = entry?.chartStyles?.[id]
        if (metrics.includes(id) && styles(id).includes(style)) chartStyles[id] = style
        const minutes = entry?.chartMinutes?.[id]
        if (metrics.includes(id) && ranges.includes(minutes)) chartMinutes[id] = minutes
    }
    const days = entry?.historyDays
    const historyDays = Number.isInteger(days) && days >= 0 && days <= 365 ? days : 30
    return { metrics: selection, chartPositions, chartSizes, chartMinutes, chartStyles, historyDays }
}
