# Workspace Dashboard

A clock, customizable resource charts and a live thread list for Omarchy on Hyprland.
The dashboard stays on workspace 1. Open an overlay on the focused workspace with
`omarchy-shell dotfiles.dashboard open`. Press Escape or run
`omarchy-shell dotfiles.dashboard hide` to close it.

![Workspace Dashboard showing the clock, top threads and live system charts](preview.png)

## Install

Requires Omarchy Shell with service plugin support, Git and Python 3 with SQLite.
Available metrics depend on Linux kernel interfaces and hardware. NVIDIA readings
use nvidia-smi. The news tile appears only when lidaning.news is enabled.

```sh
omarchy plugin add https://github.com/relidaning/omarchy-dashboard.git --enable
```

If you already manage this directory with dotfiles, use just one installation.

## Customize

Drag a tile header to move it or its lower-right grip to resize it.
Tiles follow the pointer and snap into place on release. The clock,
thread list and charts share a grid with 1–4 units per axis. Tiles reflow on
smaller displays. The clock gear opens metric selection, a shared time range
and **Reset tile sizes and positions**. A reset keeps the selected metrics and
time ranges. Both views share the `lidaning.dashboard` entry in
`~/.config/omarchy/shell.json`. It stores `metrics`, zero-based
`chartPositions`, `chartSizes` in width and height units and `chartMinutes`
by metric ID. Right-click a chart title to choose **Line**, **Area**, **Bars**,
**Steps** or **Heat**. Percentage charts also offer a **Gauge** for the latest
reading. Each choice persists in `chartStyles`. Area keeps the original filled
trace. Line draws just the stroke. Steps holds each value until the next reading.
Bars and Heat show the peak in each time interval. Brighter cells indicate higher
values within the chart’s scale. Hover to inspect the peak and its timestamp.

Click a chart’s time label to cycle through 1, 2, 5 and 15 minutes. Hover over a
trace to inspect a sample. Wider charts show the mean and peak of available
readings. Selected charts sample every two seconds, including while hidden.
The dashboard restores up to 15 minutes on startup. Missing readings leave
gaps. With history enabled, the dashboard also samples the top processes
and their busiest sampled threads every two seconds while hidden.
With history disabled, process scans run only while the dashboard is visible.
Each full scan checks up to 2,048 /proc entries, keeps the 8 highest-RSS
candidates and samples up to 64 threads per candidate. On busy systems,
processes or threads beyond these limits may be missing from the rankings.

### Local metric history
The sampler writes one row per snapshot to the SQLite `samples` table in
`~/.local/state/omarchy-dashboard/metrics.db` (under `$XDG_STATE_HOME` if set).
The dashboard’s `historyDays` setting defaults to 30. Use 1–365 days or set it
to 0 to stop recording and reading history. Disabling leaves the file intact.
The local `thread_samples` table holds up to five rows per snapshot. Join on
`ts_ms` to match chart readings. Each row includes rank, PID, process name,
TID, thread name, RSS in KiB, PSS in KiB when available, and thread CPU
percentage (100% represents one core). Names can reveal application activity.
No command lines are collected. At five rows every two seconds, 30 days of
continuous recording can store up to 6.48 million thread rows.
Both tables share the same retention period.

During recording, the sampler periodically deletes older rows, so back up
the database before reducing retention. SQLite can reuse the freed space.
If writes fail, live charts continue and the sampler retries after 30 seconds.
Readings missed during the outage stay out of the database.

## Remove

Disable Workspace Dashboard, move the lidaning.dashboard directory out of
~/.config/omarchy/plugins and run `omarchy-shell shell rescanPlugins`.
Local history remains until you remove the omarchy-dashboard state directory.

## Test

Run `node tests/dashboard.mjs` and `python3 -B tests/test_dashboard.py`.

## License

[MIT](LICENSE)
