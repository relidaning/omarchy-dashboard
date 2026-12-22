import contextlib
from datetime import date, timedelta
import importlib.util
import io
import sqlite3
from pathlib import Path
import tempfile
import unittest
from unittest.mock import mock_open, patch

path = Path(__file__).resolve().parents[1] / "sample.py"
spec = importlib.util.spec_from_file_location("sample", path)
sample = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sample)


class DashboardTests(unittest.TestCase):
    def test_cpu(self):
        self.assertEqual(sample.cpu_usage((90, 30, 15), (190, 90, 18)), (40, 3))
        self.assertEqual(sample.cpu_usage((90, 30, 15), (90, 30, 15)), (None, None))
        self.assertEqual(sample.cpu_usage((90, 30, 15), (190, 90, 14)), (40, None))

    def test_memory(self):
        info = "MemTotal: 40 kB\nMemAvailable: 10 kB\nSwapTotal: 20 kB\nSwapFree: 16 kB\n"
        with patch("builtins.open", mock_open(read_data=info)):
            self.assertEqual(sample.memory_usage(), {"memory": 75, "swap": 20})
        with patch("builtins.open", mock_open(read_data=info.replace("20 kB", "0 kB"))):
            self.assertEqual(sample.memory_usage(), {"memory": 75})

    def test_power(self):
        with tempfile.TemporaryDirectory() as base:
            bat = Path(base) / "BAT0"
            bat.mkdir()
            for key, value in {"type": "Battery", "status": "Discharging", "energy_full": 72000000,
                               "energy_full_design": 80000000, "power_now": 17200000}.items():
                (bat / key).write_text(f"{value}\n")
            selected = {"battery_health", "battery_draw"}
            with patch.object(sample, "Path", return_value=Path(base)) as paths:
                paths.read_text = Path.read_text
                self.assertEqual(sample.battery_metrics(selected), {"battery_health": 90, "battery_draw": 17.2})
                (bat / "power_now").unlink()
                self.assertNotIn("battery_draw", sample.battery_metrics(selected))
                (bat / "current_now").write_text("1000000")
                (bat / "voltage_now").write_text("15600000")
                self.assertEqual(sample.battery_metrics(selected)["battery_draw"], 15.6)
                (bat / "status").write_text("Charging\n")
                self.assertEqual(sample.battery_metrics(selected)["battery_draw"], 0)

    def test_hwmon(self):
        with tempfile.TemporaryDirectory() as base:
            fans = Path(base) / "hwmon6"
            fans.mkdir()
            (fans / "name").write_text("yogafan\n")
            (fans / "fan1_input").write_text("0")
            (fans / "fan2_input").write_text("2350")
            with patch.object(sample, "Path", return_value=Path(base)) as paths:
                paths.read_text = Path.read_text
                self.assertEqual(sample.hardware_sensors({"fan1"}), {"fan1": 0})
                self.assertEqual(sample.hardware_sensors({"fan2"}), {"fan2": 2350})

    def test_signal_and_pressure(self):
        with patch("builtins.open", mock_open(read_data="wlp4s0: 0000 70. -42. -256\n")):
            self.assertEqual(sample.wifi_signal(), -42)
        with patch("builtins.open", mock_open(read_data="some avg10=0.12 avg60=2.5 total=14\n")):
            self.assertEqual(sample.pressure("memory"), 0.12)

    def test_disk(self):
        with tempfile.TemporaryDirectory() as base:
            for device in ("nvme0n1", "nvme1n1", "dm-0"):
                node = Path(base) / device
                node.mkdir()
                (node / "stat").write_text("10 20 30 40 50 60 70 80")
            with patch.object(sample, "Path", return_value=Path(base)) as paths:
                paths.read_text = Path.read_text
                counters = sample.disk_counters()
            old = {"nvme0n1": (0, 0), "nvme1n1": (0, 0)}
            self.assertEqual(set(old), set(counters))
            self.assertEqual(sample.byte_rate(old, counters, 2, 0), 30 * 512)
            self.assertEqual(sample.byte_rate(old, counters, 2, 1), 70 * 512)
            self.assertIsNone(sample.byte_rate(counters, old, 2, 0))

    def test_history_upgrade(self):
        with tempfile.TemporaryDirectory() as root, patch.object(sample, "state_directory", return_value=Path(root)):
            with contextlib.closing(sqlite3.connect(Path(root) / "metrics.db")) as old:
                old.execute("CREATE TABLE samples(ts_ms INTEGER PRIMARY KEY, cpu REAL)")
                old.execute("INSERT INTO samples VALUES (1000, 42)")
                old.commit()
            for _ in range(2):
                with contextlib.closing(sample.History(30, sample.SamplerStats("charts"))) as history:
                    history.update(3000, {"fan2": 1250, "wifi_signal": -51})
                    first, last = history.update(3000)
                    self.assertEqual(first["cpu"], 42)
                    self.assertIsNone(first["fan2"])
                    self.assertEqual(last["wifi_signal"], -51)
                    self.assertEqual(last["fan2"], 1250)

    def test_scan_limits(self):
        with tempfile.TemporaryDirectory() as root:
            proc = Path(root)
            for pid in range(10, 20):
                process = proc / str(pid)
                for tid in range(6):
                    (process / "task" / str(tid)).mkdir(parents=True)
                (process / "smaps_rollup").write_text("Pss: 100 kB\n")
            with (patch.object(sample, "Path", return_value=proc),
                  patch.object(sample, "MAX_PROC_ENTRIES", 7),
                  patch.object(sample, "MAX_CANDIDATES", 3),
                  patch.object(sample, "MAX_THREADS_PER_PROCESS", 2),
                  patch.object(sample, "process_memory", return_value=(100, b"name")) as memory,
                  patch.object(sample, "task_ticks", side_effect=lambda t: ((int(t.name), 1), ("t", 0))) as ticks):
                snapshot = sample.memory_thread_ticks()
            self.assertEqual(memory.call_count, 7)
            self.assertEqual(ticks.call_count, 6)
            self.assertEqual(list(snapshot), sorted(int(call.args[0].name) for call in memory.call_args_list)[:3])
            self.assertTrue(all(len(row[2]) == 2 for row in snapshot.values()))

    def test_identity_plain_text(self):
        qml = path.with_name("ThreadList.qml").read_text()
        for marker in ("id: processLabel", "id: threadLabel", "contentItem: Label {"):
            self.assertIn("textFormat: Text.PlainText", qml.split(marker, 1)[1].split("}", 1)[0])

    def test_thread_snapshot(self):
        with tempfile.TemporaryDirectory() as root:
            process = Path(root) / "1"
            task = process / "task/1"
            task.mkdir(parents=True)
            (process / "status").write_bytes(b"Name:\t<img>\nVmRSS:\t123 kB\n")
            (task / "stat").write_text("1 (thread) S" + " 2" * 24)
            with patch.object(sample, "Path", return_value=Path(root)):
                snapshot = sample.memory_thread_ticks()
            rows = sample.memory_ranked_threads(snapshot, snapshot, 2, 100)
            self.assertEqual(rows[0]["process_name"], "<img>")
            self.assertEqual(rows[0]["rss_kib"], 123)
            self.assertEqual(rows[0]["cpu"], 0)

    def test_thread_history(self):
        now = 1_800_000_000_000
        row = dict(pid=7, process_name="<app>", tid=9, name="worker's thread",
                   rss_kib=123, cpu=2.5)
        snapshot = {"cpu": 15, "top_threads": [row] * 6}
        stats = sample.SamplerStats("charts")
        with tempfile.TemporaryDirectory() as root, patch.dict("os.environ", {"XDG_STATE_HOME": root}):
            sample.History(0, stats).update(now, snapshot)
            self.assertFalse((Path(root) / "omarchy-dashboard/metrics.db").exists())
            with contextlib.closing(sample.History(1, stats)) as db:
                db.update(now - 86_401_000, snapshot)
            with contextlib.closing(sample.History(1, stats)) as db:
                db.update(now, snapshot)
                db.update(now, snapshot)
                rows = db.db.execute("SELECT * FROM thread_samples ORDER BY rank").fetchall()
                self.assertEqual(len(rows), 5)
                self.assertEqual(rows[0], (now, 1, 7, "<app>", 9, "worker's thread", 123, None, 2.5))
                self.assertEqual(db.update(now)[0]["cpu"], 15)
                self.assertNotIn("top_threads", db.update(now)[0])

    def test_history(self):
        with tempfile.TemporaryDirectory() as root, patch.dict("os.environ", {"XDG_STATE_HOME": root}):
            path = Path(root) / "omarchy-dashboard/metrics.db"
            stats = sample.SamplerStats("charts")
            now = 1_800_000_000_000
            sample.History(0, stats).update(now, {"cpu": 2})
            self.assertFalse(path.exists())
            with contextlib.closing(sample.History(1, stats)) as db:
                db.update(now - 86_401_000, {"cpu": 1})
            with contextlib.closing(sample.History(1, stats)) as db:
                for i in range(452):
                    db.update(now + i * 2000, {"cpu": 12.5, "storage": None, "top_threads": ["private"]})
                self.assertEqual(db.db.execute("SELECT count(*) FROM samples").fetchone()[0], 452)
            with contextlib.closing(sample.History(1, stats)) as db:
                recent = db.update(now + 451 * 2000)
                self.assertEqual(len(recent), 451)
                self.assertEqual(recent[0]["time"], now + 2000)
                self.assertEqual(recent[-1]["cpu"], 12.5)
                self.assertIsNone(recent[-1]["storage"])
                self.assertNotIn("top_threads", recent[-1])
                self.assertEqual(path.stat().st_mode & 0o077, 0)
                with contextlib.closing(sqlite3.connect(path)) as writer:
                    writer.execute("BEGIN IMMEDIATE")
                    with contextlib.redirect_stderr(io.StringIO()):
                        db.update(now + 904_000, {"cpu": 3})
                    self.assertGreater(db.retry_at, 0)
                    self.assertIsNone(db.db)
                with patch.object(sample.time, "monotonic", return_value=db.retry_at + 1):
                    db.update(now + 940_000, {"cpu": 4})
                self.assertEqual(db.retry_at, 0)
                self.assertEqual(db.update(now + 940_000)[-1]["cpu"], 4)

    def test_sampler_report(self):
        today = date.today()
        yesterday = today - timedelta(days=1)
        with tempfile.TemporaryDirectory() as root, patch.object(sample, "log_directory", return_value=Path(root)):
            times = [str(day) + "T00:00:00+0800" for day in (yesterday, yesterday, today, today, today)]
            with patch.object(sample.time, "strftime", side_effect=times), patch.object(sample.time, "monotonic", return_value=1):
                with sample.SamplerStats("charts") as stats:
                    for _ in range(30):
                        stats.record(0.995)
                    stats.record(0.990)
                with self.assertRaises(ValueError), sample.SamplerStats("charts"):
                    raise ValueError()
            with (Path(root) / f"{today}.log").open("a") as log:
                log.write("partial")
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                sample.report()
            self.assertRegex(output.getvalue(), rf"{yesterday}\s+charts\s+1\s+0\s+30\s+5.00")
            self.assertRegex(output.getvalue(), rf"{today}\s+charts\s+1\s+1\s+1\s+10.00")
            self.assertIn("skipped invalid records: 1", output.getvalue())


if __name__ == "__main__":
    unittest.main()
