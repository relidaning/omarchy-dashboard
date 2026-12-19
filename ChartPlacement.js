.pragma library

function geometry(width, height, gap, count) {
    function size(w, h) {
        const columns = Math.max(1, Math.floor((width + gap) / (w + gap)))
        const rows = Math.max(1, Math.floor((height + gap) / (h + gap)))
        return {
            columns, rows,
            columnStep: Math.floor((width + gap) / columns),
            rowStep: Math.floor((height + gap) / rows)
        }
    }
    const regular = size(168, 108)
    return regular.columns * regular.rows >= count ? regular : size(144, 90)
}

function overlaps(a, b) {
    return a[0] < b[0] + b[2] && b[0] < a[0] + a[2]
        && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
}

// A cell is [logical column, row, width in units, height in units].
function arrange(grid, ids, positions, sizes) {
    const cells = {}
    const occupied = []
    const capacity = grid.columns * grid.rows
    const roomy = grid.columns >= 4 && capacity >= 8 + (ids.length - 2) * 4
    let free = capacity

    function fits(cell) {
        return cell[0] >= 0 && cell[1] >= 0 && cell[0] + cell[2] <= grid.columns
            && cell[1] + cell[3] <= grid.rows && !occupied.some(other => overlaps(cell, other))
    }

    function place(id, cell) {
        cells[id] = cell
        occupied.push(cell)
        free -= cell[2] * cell[3]
    }

    function desired(id) {
        if (sizes[id]) return sizes[id]
        if (id === "news") return [3, 2]
        if (id === "clock") return [2, 1]
        if (id === "top_threads") return [2, 3]
        // Old saved positions described a single chart unit.
        return roomy && !positions[id] ? [2, 2] : [1, 1]
    }

    // Leave at least one unit for every remaining tile. Prefer saved locations.
    function budget() {
        return Math.max(1, free - (ids.length - occupied.length - 1))
    }

    for (const id of ids) {
        const pos = positions[id] ?? (id === "clock" ? [0, 0] : id === "top_threads" ? [0, 1] : null)
        if (!pos) continue
        const [w, h] = desired(id)
        const cell = [pos[0], pos[1], w, h]
        if (w * h <= budget() && fits(cell)) place(id, cell)
    }
    for (const id of ids) {
        if (cells[id] || !free) continue
        const [w, h] = desired(id)
        const options = []
        for (let cols = Math.min(w, grid.columns); cols > 0; cols--)
            for (let rows = Math.min(h, grid.rows); rows > 0; rows--)
                if (cols * rows <= budget()) options.push([cols, rows])
        options.sort((a, b) => b[0] * b[1] - a[0] * a[1])
        search: for (const [cols, rows] of options) {
            for (let y = 0; y <= grid.rows - rows; y++) {
                for (let x = 0; x <= grid.columns - cols; x++) {
                    const cell = [x, y, cols, rows]
                    if (!fits(cell)) continue
                    place(id, cell)
                    break search
                }
            }
        }
    }
    return cells
}

function layoutOf(cells) {
    const chartPositions = {}
    const chartSizes = {}
    for (const id of Object.keys(cells)) {
        chartPositions[id] = cells[id].slice(0, 2)
        chartSizes[id] = cells[id].slice(2)
    }
    return { chartPositions, chartSizes }
}

function preview(grid, ids, cells, active, target) {
    // Refuse an oversized drop instead of teleporting it to a fallback cell.
    if (target[2] * target[3] > Math.max(1, grid.columns * grid.rows - ids.length + 1)) return cells
    const origin = cells[active]
    const layout = layoutOf(cells)
    for (const id of ids) {
        if (id !== active && cells[id] && overlaps(cells[id], target))
            layout.chartPositions[id] = origin.slice(0, 2)
    }
    layout.chartPositions[active] = target.slice(0, 2)
    layout.chartSizes[active] = target.slice(2)
    const next = arrange(grid, [active].concat(ids.filter(id => id !== active)),
                         layout.chartPositions, layout.chartSizes)
    // A partial overlap during a move can leave a narrow hole. Don't let
    // the automatic compact layout permanently resize a neighboring tile.
    const moving = origin[2] === target[2] && origin[3] === target[3]
    if (moving && Object.keys(cells).some(id => !next[id]
            || cells[id][2] !== next[id][2] || cells[id][3] !== next[id][3])) return cells
    return next
}
