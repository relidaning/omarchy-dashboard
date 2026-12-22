"""Read selected local metrics and publish snapshots every two seconds."""

import heapq
from itertools import islice
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time


def read(reader, *args):
    try:
        return reader(*args)
    except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError):
        return None


def cpu_ticks():
    with open("/proc/stat") as stats:
        ticks = [int(value) for value in stats.readline().split()[1:9]]
    return sum(ticks), ticks[3] + ticks[4], ticks[4]


def cpu_usage(previous, current):
    if not previous or not current or current[0] <= previous[0]:
        return None, None
    elapsed = current[0] - previous[0]
    idle = current[1] - previous[1]
    wait = current[2] - previous[2]
    return (100 * (elapsed - idle) / elapsed if 0 <= idle <= elapsed else None,
            100 * wait / elapsed if 0 <= wait <= elapsed else None)


MAX_PROC_ENTRIES = 2048
MAX_CANDIDATES = 8
MAX_THREADS_PER_PROCESS = 64


def process_memory(process):
    # Only decode the name for the handful of processes that make the list.
    with open(process / "status", "rb") as status:
        data = status.read(4096)
    _, sep, rss = data.partition(b"\nVmRSS:")
    if sep:
        return int(rss.split(None, 1)[0]), data.partition(b"\n")[0].partition(b":")[2]
    return None


def task_ticks(task):
    name, _, fields = (task / "stat").read_text(errors="replace").rpartition(") ")
    fields = fields.split()
    # Include the start time so a reused TID cannot inherit an old reading.
    key = (int(task.name), int(fields[19]))
    name = " ".join(name.partition("(")[2].split())
    return key, (name, int(fields[11]) + int(fields[12]))


def process_thread_ticks(process):
    threads = {}
    with os.scandir(process / "task") as entries:
        for entry in islice(entries, MAX_THREADS_PER_PROCESS):
            task = process / "task" / entry.name
            stat = read(task_ticks, task)
            if stat is not None:
                key, sample = stat
                threads[key] = sample
    return threads


def memory_thread_ticks():
    # scandir streams entries even on Python versions where iterdir builds a list.
    proc = Path("/proc")

    def candidates():
        with os.scandir(proc) as entries:
            for entry in islice(entries, MAX_PROC_ENTRIES):
                if not entry.name.isdecimal():
                    continue
                process = proc / entry.name
                memory = read(process_memory, process)
                if memory is not None and memory[0] > 0:
                    rss_kib, name = memory
                    yield rss_kib, int(entry.name), name, process

    processes = heapq.nsmallest(MAX_CANDIDATES, candidates(), key=lambda row: (-row[0], row[1]))
    snapshot = {}
    for rss_kib, pid, name, process in processes:
        threads = read(process_thread_ticks, process)
        if threads:
            snapshot[pid] = (rss_kib, " ".join(name.decode(errors="replace").split()), threads)
            if len(snapshot) == 5:
                break
    return snapshot


def memory_ranked_threads(previous, current, elapsed, ticks_per_second):
    previous = previous or {}
    rows = []
    for pid, (rss_kib, process_name, threads) in (current or {}).items():
        old_threads = previous[pid][2] if pid in previous else {}
        deltas = {key: max(0, ticks - old_threads[key][1])
                  for key, (_, ticks) in threads.items() if key in old_threads}
        # Prefer the main thread when activity ties, then keep the choice stable by TID.
        key = max(threads, key=lambda thread: (deltas.get(thread, -1), thread[0] == pid, -thread[0]))
        cpu = None
        if key in deltas and elapsed > 0:
            cpu = min(100, 100 * deltas[key] / (ticks_per_second * elapsed))
        rows.append({
            "pid": pid, "process_name": process_name, "tid": key[0], "name": threads[key][0],
            "rss_kib": rss_kib, "cpu": cpu,
        })
    return rows


def memory_usage():
    with open("/proc/meminfo") as stats:
        memory = {line.split(":")[0]: int(line.split()[1]) for line in stats}
    return {key: 100 * (memory[total] - memory[free]) / memory[total]
            for key, total, free in (("memory", "MemTotal", "MemAvailable"),
                                     ("swap", "SwapTotal", "SwapFree"))
            if memory.get(total) and free in memory}


def storage_usage():
    space = os.statvfs(Path.home())
    used = space.f_blocks - space.f_bfree
    return 100 * used / (used + space.f_bavail)


def battery_metrics(selected):
    for supply in sorted(Path("/sys/class/power_supply").glob("*")):
        if read(Path.read_text, supply / "type") != "Battery\n":
            continue
        result = {}
        if "battery" in selected:
            result["battery"] = read(read_int, supply / "capacity")
        if "battery_health" in selected:
            for source in ("energy", "charge"):
                full = read(read_int, supply / f"{source}_full")
                design = read(read_int, supply / f"{source}_full_design")
                if full and design:
                    result["battery_health"] = 100 * full / design
                    break
        if "battery_draw" in selected:
            status = read(Path.read_text, supply / "status")
            if status == "Discharging\n":
                power = read(read_int, supply / "power_now")
                if power is not None:
                    result["battery_draw"] = abs(power) / 1e6
                else:
                    current = read(read_int, supply / "current_now")
                    voltage = read(read_int, supply / "voltage_now")
                    if current is not None and voltage:
                        result["battery_draw"] = abs(current * voltage) / 1e12
            elif status in ("Full\n", "Charging\n", "Not charging\n"):
                result["battery_draw"] = 0
        return result
    return {}


def cpu_clock():
    base = Path("/sys/devices/system/cpu/cpufreq")
    values = [khz for path in base.glob("policy*/scaling_cur_freq") if (khz := read(read_int, path))]
    return sum(values) / len(values) / 1e6 if values else None


def pressure(resource):
    with open(f"/proc/pressure/{resource}") as stats:
        for line in stats:
            if line.startswith("some "):
                return float(dict(pair.split("=") for pair in line.split()[1:])["avg10"])
    return None


def wifi_signal():
    # Only accept negative signal levels. Some drivers report relative quality.
    levels = []
    with open("/proc/net/wireless") as stats:
        for line in stats:
            _, sep, data = line.partition(":")
            if sep:
                level = float(data.split()[2])
                if -127 <= level < 0:
                    levels.append(level)
    return max(levels, default=None)


def read_int(path):
    return int(path.read_text())


def hardware_sensors(selected):
    drivers = {"k10temp": "cpu_temp", "coretemp": "cpu_temp", "zenpower": "cpu_temp",
               "nvme": "ssd_temp", "amdgpu": "amd_temp"}
    readings = {}
    for sensor in Path("/sys/class/hwmon").glob("hwmon*"):
        name = read(Path.read_text, sensor / "name")
        if not name:
            continue
        if name.strip() == "yogafan":
            for fan in ("fan1", "fan2"):
                if fan in selected:
                    readings[fan] = read(read_int, sensor / f"{fan}_input")
        metric = drivers.get(name.strip())
        if metric not in selected:
            continue
        for path in sensor.glob("temp*_input"):
            value = read(read_int, path)
            if value is not None:
                readings[metric] = max(value / 1000, readings.get(metric, float("-inf")))
    return readings


def gpu_devices(vendor):
    for gpu in Path("/sys/class/drm").glob("card*"):
        device = gpu / "device"
        if gpu.name[4:].isdigit() and read(Path.read_text, device / "vendor") == vendor + "\n":
            yield device


def amd_usage():
    values = (read(read_int, device / "gpu_busy_percent") for device in gpu_devices("0x1002"))
    return max((value for value in values if value is not None), default=None)


def amd_vram():
    for device in gpu_devices("0x1002"):
        used = read(read_int, device / "mem_info_vram_used")
        total = read(read_int, device / "mem_info_vram_total")
        if used is not None and total:
            return 100 * used / total
    return None


def nvidia_metrics():
    active = [device for device in gpu_devices("0x10de")
              if read(Path.read_text, device / "power/runtime_status") == "active\n"]
    if not active:
        return None, None

    # Query only already-awake devices. The executable and its arguments are fixed.
    readings = []
    for device in active:
        try:
            bus = device.resolve(strict=True).name
            result = subprocess.run(
                ["/usr/bin/nvidia-smi", "--id", bus,
                 "--query-gpu=utilization.gpu,temperature.gpu", "--format=csv,noheader,nounits"],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                timeout=1, check=True,
            )
            utilization, temp = result.stdout.strip().split(",")
            readings.append((float(utilization), float(temp)))
        except (OSError, ValueError, subprocess.SubprocessError):
            continue
    return tuple(map(max, zip(*readings))) if readings else (None, None)


def network_counters():
    with open("/proc/net/dev") as stats:
        counters = {}
        for line in stats:
            name, sep, fields = line.rpartition(":")
            name = name.strip()
            if sep and (Path("/sys/class/net") / name / "device").exists():
                values = fields.split()
                counters[name] = (int(values[0]), int(values[8]))
    return counters


def disk_counters():
    counters = {}
    # Whole namespaces only. Never count their partitions or device-mapper aliases.
    for device in Path("/sys/block").glob("nvme*n*"):
        raw = read(Path.read_text, device / "stat")
        if raw:
            fields = raw.split()
            counters[device.name] = (int(fields[2]) * 512, int(fields[6]) * 512)
    return counters


def byte_rate(previous, current, elapsed, direction):
    if previous is None or not current or elapsed <= 0:
        return None
    deltas = [values[direction] - previous[name][direction]
              for name, values in current.items() if name in previous]
    return sum(deltas) / elapsed if deltas and min(deltas) >= 0 else None


# Chart history contains only numeric measurements. Thread identities live separately.
METRICS = ("cpu", "memory", "storage", "battery", "swap", "io_wait",
           "net_rx", "net_tx", "cpu_temp", "ssd_temp", "amd_gpu",
           "amd_temp", "nvidia_gpu", "nvidia_temp", "cpu_clock", "battery_draw",
           "battery_health", "fan1", "fan2", "disk_read", "disk_write", "wifi_signal",
           "amd_vram", "memory_pressure", "io_pressure")


class History:
    def __init__(self, days, stats):
        self.days = days
        self.stats = stats
        self.db = None
        self.retry_at = 0
        self.prune_at = 0

    def close(self):
        if self.db is not None:
            self.db.close()
            self.db = None

    def connect(self):
        path = state_directory() / "metrics.db"
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        if not path.exists():
            path.touch(mode=0o600)
        self.db = sqlite3.connect(path, timeout=0.1)
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.execute("PRAGMA synchronous=NORMAL")
        self.db.execute("PRAGMA foreign_keys=ON")
        columns = ", ".join(name + " REAL" for name in METRICS)
        self.db.execute(f"CREATE TABLE IF NOT EXISTS samples (ts_ms INTEGER PRIMARY KEY, {columns})")
        self.db.execute("""
            CREATE TABLE IF NOT EXISTS thread_samples (
                ts_ms INTEGER NOT NULL, rank INTEGER NOT NULL,
                pid INTEGER, process_name TEXT, tid INTEGER, thread_name TEXT,
                rss_kib INTEGER, pss_kib INTEGER, cpu REAL,
                PRIMARY KEY (ts_ms, rank),
                FOREIGN KEY (ts_ms) REFERENCES samples(ts_ms) ON DELETE CASCADE
            ) WITHOUT ROWID
        """)
        existing = {row[1] for row in self.db.execute("PRAGMA table_info(samples)")}
        # Preserve old readings and leave newly introduced measurements NULL.
        if not existing.issuperset(METRICS):
            with self.db:
                self.db.execute("BEGIN IMMEDIATE")
                for key in METRICS:
                    if key not in existing:
                        self.db.execute(f"ALTER TABLE samples ADD COLUMN {key} REAL")

    def update(self, timestamp, snapshot=None):
        now = time.monotonic()
        if not self.days or now < self.retry_at:
            return []
        try:
            if self.db is None:
                self.connect()
            if snapshot is None:
                rows = self.db.execute(
                    f"SELECT ts_ms, {', '.join(METRICS)} FROM samples "
                    "WHERE ts_ms BETWEEN ? AND ? ORDER BY ts_ms DESC LIMIT 451",
                    (timestamp - 900_000, timestamp))
                return [dict(zip(("time", *METRICS), row)) for row in rows][::-1]
            with self.db:
                values = [snapshot.get(key) for key in METRICS]
                inserted = self.db.execute(
                    f"INSERT INTO samples (ts_ms, {', '.join(METRICS)}) "
                    f"VALUES (?, {', '.join('?' for _ in METRICS)}) ON CONFLICT(ts_ms) DO NOTHING",
                    [timestamp, *values])
                if inserted.rowcount and snapshot.get("top_threads"):
                    self.db.executemany(
                        "INSERT INTO thread_samples "
                        "(ts_ms, rank, pid, process_name, tid, thread_name, rss_kib, pss_kib, cpu) "
                        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                        [(timestamp, rank, row["pid"], row["process_name"], row["tid"], row["name"],
                          row["rss_kib"], row.get("pss_kib"), row["cpu"])
                         for rank, row in enumerate(snapshot["top_threads"][:5], 1)
                         if isinstance(row, dict)])
                if now >= self.prune_at:
                    # Bound cleanup work even after a long shutdown or retention change.
                    removed = self.db.execute(
                        "DELETE FROM samples WHERE ts_ms IN "
                        "(SELECT ts_ms FROM samples WHERE ts_ms < ? LIMIT 4096)",
                        (timestamp - self.days * 86_400_000,)).rowcount
                    self.prune_at = now + (2 if removed == 4096 else 3600)
            self.retry_at = 0
        except (OSError, sqlite3.Error) as exc:
            self.close()
            self.retry_at = now + 30
            self.stats.write("database", type(exc))
            print(f"Dashboard history unavailable: {exc}", file=sys.stderr)
            return []


def main(selected, stats, history):
    if history.days:
        recent = history.update(time.time_ns() // 1_000_000)
        if recent:
            print(json.dumps({"history": recent}, separators=(",", ":")), flush=True)
    readers = {
        "storage": storage_usage,
        "cpu_clock": cpu_clock,
        "wifi_signal": wifi_signal,
        "amd_vram": amd_vram,
        "memory_pressure": lambda: pressure("memory"),
        "io_pressure": lambda: pressure("io"),
        "amd_gpu": amd_usage,
    }
    watch_sensors = selected & {"cpu_temp", "ssd_temp", "amd_temp", "fan1", "fan2"}
    watch_battery = selected & {"battery", "battery_health", "battery_draw"}
    watch_cpu = selected & {"cpu", "io_wait"}
    watch_memory = selected & {"memory", "swap"}
    rate_sources = {keys: reader for keys, reader in (
        (("net_rx", "net_tx"), network_counters), (("disk_read", "disk_write"), disk_counters))
        if not selected.isdisjoint(keys)}
    watch_nvidia = bool(selected & {"nvidia_gpu", "nvidia_temp"})
    watch_threads = "top_threads" in selected
    ticks_per_second = os.sysconf("SC_CLK_TCK")
    previous_cpu = read(cpu_ticks) if watch_cpu else None
    counters = {keys: read(reader) for keys, reader in rate_sources.items()}
    previous_time = time.monotonic()
    previous_threads = read(memory_thread_ticks) if watch_threads else None
    if watch_threads:
        # Show RSS while CPU deltas warm up.
        rows = memory_ranked_threads(None, previous_threads, 0, ticks_per_second)
        print(json.dumps({"top_threads": rows}), flush=True)
        stats.record(previous_time)
    deadline = previous_time + 2
    nvidia_due = deadline
    nvidia_usage, nvidia_temp = None, None

    while True:
        time.sleep(max(0, deadline - time.monotonic()))
        now = time.monotonic()
        deadline = now + 2
        snapshot = {key: read(reader) for key, reader in readers.items() if key in selected}

        if watch_sensors:
            snapshot.update(read(hardware_sensors, watch_sensors) or {})
        if watch_battery:
            snapshot.update(read(battery_metrics, watch_battery) or {})

        if watch_threads:
            current = read(memory_thread_ticks)
            snapshot["top_threads"] = memory_ranked_threads(
                previous_threads, current, now - previous_time, ticks_per_second
            )
            previous_threads = current

        if watch_cpu:
            current = read(cpu_ticks)
            cpu, wait = cpu_usage(previous_cpu, current)
            if "cpu" in selected:
                snapshot["cpu"] = cpu
            if "io_wait" in selected:
                snapshot["io_wait"] = wait
            previous_cpu = current

        if watch_memory:
            usage = read(memory_usage) or {}
            for key in watch_memory:
                snapshot[key] = usage.get(key)

        for keys, reader in rate_sources.items():
            current = read(reader)
            for index, key in enumerate(keys):
                if key in selected:
                    snapshot[key] = byte_rate(counters[keys], current, now - previous_time, index)
            counters[keys] = current

        if watch_nvidia:
            if now >= nvidia_due:
                nvidia_usage, nvidia_temp = nvidia_metrics()
                nvidia_due = now + 8
            if "nvidia_gpu" in selected:
                snapshot["nvidia_gpu"] = nvidia_usage
            if "nvidia_temp" in selected:
                snapshot["nvidia_temp"] = nvidia_temp

        previous_time = now
        if history.days or not watch_threads:
            timestamp = time.time_ns() // 1_000_000
            history.update(timestamp, snapshot)
            snapshot["time"] = timestamp
            snapshot["history_error"] = bool(history.retry_at)
        print(json.dumps(snapshot), flush=True)
        stats.record(now)


def state_directory():
    # The plugin source directory is watched for hot reloads.
    state = Path(os.getenv("XDG_STATE_HOME", ""))
    if not state.is_absolute():
        state = Path.home() / ".local/state"
    return state / "omarchy-dashboard"


def log_directory():
    return state_directory() / "logs"


class SamplerStats:
    """Batch diagnostics without writing metric values or process names."""

    def __init__(self, mode):
        self.mode = mode
        self.samples = 0
        self.duration = 0

    def write(self, event, error=None):
        now = time.strftime("%Y-%m-%dT%H:%M:%S%z")
        entry = dict(time=now, level="ERROR" if error else "INFO", mode=self.mode,
                     event=event, samples=self.samples, ms=round(self.duration * 1000, 2))
        if error:
            entry["error"] = error.__name__
        try:
            directory = log_directory()
            directory.mkdir(mode=0o700, parents=True, exist_ok=True)
            with (directory / (now[:10] + ".log")).open("a") as log:
                log.write(json.dumps(entry) + "\n")
        except OSError as exc:
            print(f"Dashboard diagnostics unavailable: {exc}", file=sys.stderr)
        self.samples = 0
        self.duration = 0

    def record(self, start):
        self.samples += 1
        self.duration += time.monotonic() - start
        if self.samples >= 30:
            self.write("batch")

    def __enter__(self):
        self.write("start")
        return self

    def __exit__(self, exc_type, *_):
        self.write("stop", None if exc_type in (KeyboardInterrupt, SystemExit) else exc_type)


def report():
    from datetime import date, timedelta
    print("Local day    Sampler  Starts Errors Samples   Mean ms/sample")
    for day in (date.today() - timedelta(days=i) for i in reversed(range(7))):
        totals = {}
        skipped = 0
        path = log_directory() / f"{day}.log"
        if path.exists():
            with path.open("rb") as log:
                if path.stat().st_size > 2**20:
                    log.seek(-2**20, 2)
                    log.readline()
                    print(day, "showing only the last MiB")
                for line in log:
                    try:
                        entry = json.loads(line)
                        mode, count, ms = entry["mode"], entry["samples"], entry["ms"]
                        if (mode not in ("charts", "threads") or type(count) is not int or
                                not 0 <= count <= 30 or not isinstance(ms, (float, int)) or
                                not 0 <= ms < 1e10):
                            raise ValueError
                        row = totals.setdefault(mode, [0, 0, 0, 0])
                        row[0] += entry["event"] == "start"
                        row[1] += entry["level"] == "ERROR"
                        row[2] += count
                        row[3] += ms
                    except (ValueError, TypeError, KeyError):
                        skipped += 1
        if skipped:
            print(day, "skipped invalid records:", skipped)
        if not totals:
            print(day, " no observations")
        for mode, (starts, errors, count, ms) in totals.items():
            mean = ms / count if count else None
            bar = "█" * min(40, round(mean / 2)) if count else ""
            label = f"{mean:.2f}" if count else "—"
            print(f"{day}   {mode:7} {starts:6} {errors:6} {count:7}   {label:>6} {bar}")


if __name__ == "__main__":
    if sys.argv[1:] == ["--report"]:
        report()
    else:
        import signal
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        import argparse
        from contextlib import closing
        parser = argparse.ArgumentParser()
        parser.add_argument("--history-days", type=int, default=0)
        parser.add_argument("metrics", nargs="+", choices=(*METRICS, "top_threads"))
        args = parser.parse_args()
        if not 0 <= args.history_days <= 365:
            parser.error("--history-days must be between 0 and 365")
        selected = set(args.metrics)
        with SamplerStats("threads" if selected == {"top_threads"} else "charts") as stats:
            with closing(History(args.history_days, stats)) as history:
                main(selected, stats, history)
