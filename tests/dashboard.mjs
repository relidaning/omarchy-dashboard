import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

function load(file, names) {
    const url = new URL("../" + file, import.meta.url)
    const source = readFileSync(url, "utf8").replace(/^\.pragma library/, "")
    return new Function(source + "\nreturn {" + names + "}")()
}

const { geometry, arrange, preview, layoutOf, overlaps } = load(
    "ChartPlacement.js", "geometry, arrange, preview, layoutOf, overlaps")
const { normalize, styles, groups, defaultStyle } = load(
    "DashboardSettings.js", "normalize, styles, groups, defaultStyle")
const available = groups.flatMap(group => group.ids)
assert.equal(new Set(available).size, available.length)
for (const id of available) {
    assert(styles(id).includes(defaultStyle(id)))
    for (const style of styles(id)) {
        const saved = normalize({chartStyles: {[id]: style}}, available, [])
        assert.equal(saved.chartStyles[id], style)
    }
}
assert.equal(defaultStyle("fan1"), "steps")
assert.equal(defaultStyle("amd_vram"), "gauge")
assert.equal(defaultStyle("memory_pressure"), "heat")
assert.equal(defaultStyle("disk_write"), "bars")
assert(!styles("wifi_signal").includes("gauge"))
assert(!styles("cpu_temp").includes("gauge"))
const ids = ["clock", "top_threads", "cpu", "memory", "net_rx", "net_tx"]
const metrics = ids.slice(2)
const config = normalize({
    metrics: ["memory", "fake", "cpu", "cpu"],
    chartPositions: { cpu: [2, 0], memory: [-1, 0] },
    chartSizes: { clock: [2, 1], memory: [1.2, 2], cpu: [0, 5] },
    chartMinutes: { cpu: 15, memory: 0, fake: 5 },
    chartStyles: { cpu: "bars", memory: "bad", net_rx: "line", fake: "bars" },
    historyDays: -1
}, metrics, [])
assert.deepEqual(config, {
    metrics: ["memory", "cpu"], chartPositions: { cpu: [2, 0] },
    chartSizes: { clock: [2, 1] }, chartMinutes: { cpu: 15 },
    chartStyles: { cpu: "bars", net_rx: "line" }, historyDays: 30
})

assert.equal(normalize({historyDays: 0}, metrics, []).historyDays, 0)
assert.equal(normalize({historyDays: 90}, metrics, []).historyDays, 90)
assert.deepEqual(normalize({chartPositions: {}}, metrics, []).chartStyles, {})

const grid = geometry(1808, 980, 12, ids.length)
const legacy = arrange(grid, ids, config.chartPositions, config.chartSizes)
assert.deepEqual(legacy.cpu, [2, 0, 1, 1])
const initial = arrange(grid, ids, {}, {})
assert.deepEqual(initial.top_threads, [0, 1, 2, 3])
const swapped = preview(grid, ids, initial, "cpu", initial.memory)
assert.deepEqual(swapped.memory, initial.cpu)
assert.deepEqual(swapped.cpu, initial.memory)
const full = { columns: 6, rows: 4 }
const packed = arrange(full, ids, {}, {})
const partial = preview(full, ids, packed, "cpu", [3, 0, 2, 2])
assert.deepEqual(layoutOf(partial).chartSizes, layoutOf(packed).chartSizes)
const big = preview(grid, ids, initial, "cpu", [2, 0, 4, 4])
assert.deepEqual(big.cpu, [2, 0, 4, 4])
const { chartPositions, chartSizes } = layoutOf(big)
assert.deepEqual(arrange(grid, ids, chartPositions, chartSizes), big)

function check(size, cells) {
    const all = Object.values(cells)
    assert.equal(all.length, Math.min(ids.length, size.columns * size.rows))
    for (const cell of all) {
        const [x, y, w, h] = cell
        assert(x >= 0 && y >= 0 && w >= 1 && h >= 1 && w <= 4 && h <= 4)
        assert(x + w <= size.columns && y + h <= size.rows)
        assert(!all.some(other => other !== cell && overlaps(cell, other)))
    }
}

for (let columns = 1; columns <= 10; columns++) {
    for (let rows = 1; rows <= 8; rows++) {
        const size = { columns, rows }
        const fit = arrange(size, ids, chartPositions, chartSizes)
        check(size, fit)
        for (const id of Object.keys(fit)) {
            const [x, y] = fit[id]
            for (let w = 1; w <= Math.min(columns - x, 4); w++)
                for (let h = 1; h <= Math.min(rows - y, 4); h++)
                    check(size, preview(size, ids, fit, id, [x, y, w, h]))
        }
    }
}

// News participates in the same move, resize and persistence rules as the clock.
const withNews = [...ids, "news"]
const original = arrange(grid, withNews, {}, {})
assert.deepEqual(original.news.slice(2), [3, 2])
const resized = preview(grid, withNews, original, "news", [6, 0, 2, 4])
assert.deepEqual(resized.news, [6, 0, 2, 4])
const moved = preview(grid, withNews, resized, "news", [8, 0, 2, 4])
const saved = normalize(layoutOf(moved), metrics, [])
assert.deepEqual(saved.chartPositions.news, [8, 0])
assert.deepEqual(saved.chartSizes.news, [2, 4])
assert.deepEqual(arrange(grid, withNews, saved.chartPositions, saved.chartSizes), moved)
assert(!saved.metrics.includes("news"))
const tiny = arrange({columns: 1, rows: 1}, ["news"], {}, {})
assert.deepEqual(tiny.news, [0, 0, 1, 1])

