#!/usr/bin/env python3
"""Measure isolated Droppy runtime energy, memory and run-loop activity.

For each state this launches a real offscreen app shell in a fresh isolated
review root, puts it in the state through the fail-closed runtime-energy probe,
then measures a motionless 30-second window two ways:

* externally, with the existing proc_pid_rusage sampler (CPU time, interrupt
  and package idle wakeups, footprint/resident memory, billed energy counter);
* internally, with the probe's main-run-loop observer (wakeups/s, timer and
  source batches/s, commit passes/s, busy turns, live registered timers).

No input devices are driven and no real preferences, pasteboards or files are
used. The basket is opened through its real controller path, positioned
offscreen by the isolated presentation rule in BasketPanel.

    python3 -I scripts/probe-runtime-energy.py [--seconds 30] [--repetitions 3]
        [--states collapsed,page-agents] [--out path.json]
    python3 -I scripts/probe-runtime-energy.py --self-test
"""
import argparse
import csv
import json
import math
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import uuid
from datetime import datetime
from pathlib import Path

NOTIFY_NAME = "droppy.probeRuntimeEnergy"
ACTION_EVENT = "runtime-perf-action"
RESET_EVENT = "runtime-perf-reset"
SAMPLE_EVENT = "runtime-perf-sample"
ACTION_FILE = "runtime-energy-action"
TABS = ["agents", "usage", "today", "homework", "notes", "files", "clipboard", "shelf"]
DEFAULT_STATES = ["collapsed"] + ["page-" + tab for tab in TABS] + ["basket"]
UNSET_REVIEW_KEYS = [
    "DROPPY_SNAPSHOT_DIR", "DROPPY_SETTINGS_REVIEW", "DROPPY_SHELF_REVIEW",
    "DROPPY_BASKET_REVIEW", "DROPPY_ISLAND_REVIEW", "DROPPY_OPEN_SETTINGS",
    "DROPPY_OPEN_SHELF", "DROPPY_WATCHDOG_PINGS", "DROPPY_PAGE_PROBE",
    "DROPPY_PAGE_PROBE_ISOLATED", "DROPPY_OPEN_PROBE", "DROPPY_OPEN_PROBE_ISOLATED",
]


_EVENT_READ_CACHE = {}


def read_events(path):
    if not os.path.exists(path):
        _EVENT_READ_CACHE.pop(path, None)
        return []
    try:
        st = os.stat(path)
    except OSError:
        return []
    cached = _EVENT_READ_CACHE.get(path)
    if cached is not None and cached["ino"] == st.st_ino and st.st_size >= cached["offset"]:
        offset = cached["offset"]
        events = cached["events"]
        if st.st_size == offset:
            return events
    else:
        offset = 0
        events = []
    with open(path, "rb") as handle:
        handle.seek(offset)
        chunk = handle.read()
    last_nl = chunk.rfind(b"\n")
    if last_nl != -1:
        complete = chunk[: last_nl + 1]
        offset += len(complete)
        for raw in complete.splitlines():
            try:
                events.append(json.loads(raw.decode("utf-8")))
            except (UnicodeDecodeError, json.JSONDecodeError):
                pass
    _EVENT_READ_CACHE[path] = {"ino": st.st_ino, "offset": offset, "events": events}
    return events


def event_count(events, name, **fields):
    count = 0
    for event in events:
        if event.get("event") != name:
            continue
        actual = event.get("fields", {})
        if all(actual.get(key) == value for key, value in fields.items()):
            count += 1
    return count


def wait_for_event(path, name, before, timeout=5.0, **fields):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        events = read_events(path)
        if event_count(events, name, **fields) > before:
            return events
        time.sleep(0.025)
    raise TimeoutError("timed out waiting for %s %s in %s" % (name, fields, path))


def write_action(root, action):
    path = os.path.join(root, ACTION_FILE)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        handle.write(action + "\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)


def send_action(root, events_path, poster, action):
    before = event_count(read_events(events_path), ACTION_EVENT, action=action)
    write_action(root, action)
    subprocess.run([poster, NOTIFY_NAME], check=True)
    return wait_for_event(events_path, ACTION_EVENT, before, action=action)


def parse_sampler_csv(path):
    with open(path, newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    if not rows:
        raise ValueError("empty sampler csv: %s" % path)
    previous = 0.0
    cpu_time = 0.0
    interrupt_wakeups = 0.0
    package_idle_wakeups = 0.0
    billed_energy = 0
    footprints = []
    residents = []
    cpu_rates = []
    wakeup_rates = []
    for row in rows:
        elapsed = float(row["elapsed_s"])
        dt = max(0.0, elapsed - previous)
        cpu_percent = float(row["cpu_percent"])
        wakeups = float(row["interrupt_wakeups_s"])
        package = float(row["package_idle_wakeups_s"])
        cpu_time += cpu_percent / 100.0 * dt
        interrupt_wakeups += wakeups * dt
        package_idle_wakeups += package * dt
        billed_energy += int(row["billed_energy_counter_delta"])
        footprints.append(float(row["footprint_mib"]))
        residents.append(float(row["resident_mib"]))
        cpu_rates.append(cpu_percent)
        wakeup_rates.append(wakeups)
        previous = elapsed
    duration = previous
    return {
        "samples": len(rows),
        "duration_s": round(duration, 3),
        "cpu_time_s": round(cpu_time, 5),
        "cpu_percent_mean": round(cpu_time / duration * 100.0, 5) if duration else 0.0,
        "cpu_percent_median": round(statistics.median(cpu_rates), 5),
        "interrupt_wakeups_total": round(interrupt_wakeups, 3),
        "interrupt_wakeups_per_s": round(interrupt_wakeups / duration, 4) if duration else 0.0,
        "interrupt_wakeups_per_s_median": round(statistics.median(wakeup_rates), 4),
        "package_idle_wakeups_per_s": round(package_idle_wakeups / duration, 4) if duration else 0.0,
        "footprint_mib_mean": round(statistics.fmean(footprints), 3),
        "footprint_mib_first": round(footprints[0], 3),
        "footprint_mib_last": round(footprints[-1], 3),
        "footprint_mib_min": round(min(footprints), 3),
        "footprint_mib_max": round(max(footprints), 3),
        "resident_mib_mean": round(statistics.fmean(residents), 3),
        "resident_mib_last": round(residents[-1], 3),
        "billed_energy_delta": billed_energy,
    }


def numeric_fields(fields, names):
    return {name: float(fields.get(name, "0")) for name in names}


def internal_sample(events, state):
    matches = [
        event for event in events
        if event.get("event") == SAMPLE_EVENT and event.get("fields", {}).get("state") == state
    ]
    if not matches:
        raise KeyError("missing internal sample for " + state)
    fields = matches[-1].get("fields", {})
    numeric = numeric_fields(fields, [
        "duration_s", "main_wakeups_per_s", "timer_batches_per_s",
        "source_batches_per_s", "commit_passes_per_s", "busy_turns_per_s",
        "busy_ms_total", "busy_ms_max", "timers_registered", "direct_display_links",
    ])
    try:
        labels = json.loads(fields.get("timer_labels", "{}"))
    except json.JSONDecodeError:
        labels = {}
    numeric["timer_labels"] = labels
    return numeric


def median_report(rows):
    numeric_keys = sorted({key for row in rows for key in row.keys() if isinstance(row.get(key), (int, float))})
    report = {}
    for key in numeric_keys:
        values = [float(row[key]) for row in rows]
        report[key] = round(statistics.median(values), 5)
        report[key + "_spread"] = [round(min(values), 5), round(max(values), 5)]
    return report


def compile_helpers(workdir):
    sampler = os.path.join(workdir, "idle-sample")
    poster = os.path.join(workdir, "poster")
    subprocess.run(["clang", "-O2", "scripts/idle-sample.c", "-o", sampler], check=True)
    subprocess.run(["clang", "-O2", "scripts/probe-open-latency-post.c", "-o", poster], check=True)
    return sampler, poster


def fresh_review_root():
    base = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    root = os.path.join(base, "DroppyReview-" + str(uuid.uuid4()).upper())
    os.mkdir(root, 0o700)
    return root


def launch_app(executable, root):
    validation = os.path.join(root, "validation")
    env = os.environ.copy()
    for key in UNSET_REVIEW_KEYS:
        env.pop(key, None)
    env.update({
        "DROPPY_ISOLATED_REVIEW_ROOT": root,
        "DROPPY_VALIDATION_LOG": validation,
        "DROPPY_PERF_PROBE": "1",
        "DROPPY_PERF_PROBE_ISOLATED": "1",
    })
    log_path = os.path.join(root, "app.log")
    with open(log_path, "wb") as log:
        process = subprocess.Popen([executable], stdout=log, stderr=log, env=env)
    return process, validation + ".events.jsonl"


def wait_ready(process, root, timeout=12.0):
    ready = os.path.join(root, "ready.json")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if os.path.exists(ready):
            return
        if process.poll() is not None:
            raise RuntimeError("app exited before ready; log: " + os.path.join(root, "app.log"))
        time.sleep(0.05)
    raise TimeoutError("app did not become ready in " + root)


def stop_process(process):
    if process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)


def state_action(state):
    if state == "collapsed":
        return "collapse"
    if state == "basket":
        return "basket"
    if state.startswith("page-") and state[5:] in TABS:
        return "page:" + state[5:]
    raise ValueError("unknown state " + state)


def measure_state(root, events_path, poster, sampler, pid, state, seconds, workdir, repetition, settle):
    # The action event proves the app consumed the command; one second then
    # covers the open/close and crossfade animations, leaving a static window.
    send_action(root, events_path, poster, state_action(state))
    time.sleep(settle)

    before_reset = event_count(read_events(events_path), RESET_EVENT)
    write_action(root, "reset")
    subprocess.run([poster, NOTIFY_NAME], check=True)
    wait_for_event(events_path, RESET_EVENT, before_reset)

    csv_path = os.path.join(workdir, "idle-rep%d-%s.csv" % (repetition, state))
    with open(csv_path, "wb") as output:
        subprocess.run([sampler, str(pid), str(seconds)], stdout=output, check=True)

    before_sample = event_count(read_events(events_path), SAMPLE_EVENT, state=state)
    write_action(root, "snapshot:" + state)
    subprocess.run([poster, NOTIFY_NAME], check=True)
    events = wait_for_event(events_path, SAMPLE_EVENT, before_sample, state=state)

    external = parse_sampler_csv(csv_path)
    internal = internal_sample(events, state)
    expected = seconds // 5
    external["expected_samples"] = expected
    external["sample_count_exact"] = external["samples"] == expected
    return {"external": external, "internal": internal, "csv": csv_path}


def load_average():
    try:
        return [round(value, 2) for value in os.getloadavg()]
    except OSError:
        return None


def write_json(path, artifact):
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump(artifact, handle, indent=2, sort_keys=True)
        handle.write("\n")
    os.replace(temporary, path)


def run_probe(args):
    executable = args.executable or os.path.join(".build", args.config, "DroppyApp")
    if not os.path.exists(executable) or not os.access(executable, os.X_OK):
        raise SystemExit("Build %s first: missing executable %s" % (args.config, executable))
    if args.seconds % 5 != 0:
        raise SystemExit("--seconds must be a multiple of 5 because the sampler rows are five seconds apart")
    states = args.states.split(",") if args.states else DEFAULT_STATES
    for state in states:
        state_action(state)

    workdir = tempfile.mkdtemp(prefix="swarm-perf-energy-runtime-", dir="/tmp")
    sampler, poster = compile_helpers(workdir)
    started = datetime.now().astimezone().isoformat(timespec="seconds")
    artifact = {
        "generated": started,
        "git": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
        "config": args.config,
        "seconds_per_state": args.seconds,
        "repetitions_requested": args.repetitions,
        "states": {},
        "load_average_start": load_average(),
        "scope": "Fresh isolated offscreen app per repetition; no input devices, real preferences or real pasteboards. External CPU/wakeups are whole-process proc_pid_rusage counters. Internal wakeups are main-run-loop afterWaiting events. Timer inventory covers app-registered Timer/BackgroundTicker instances; direct display links are zero, while SwiftUI animation cost appears as timer batches, commit passes, wakeups and CPU.",
        "workdir": workdir,
    }
    write_json(args.out, artifact)
    print("workdir " + workdir, flush=True)

    try:
        for repetition in range(1, args.repetitions + 1):
            root = fresh_review_root()
            process = None
            try:
                process, events_path = launch_app(executable, root)
                wait_ready(process, root)
                time.sleep(args.launch_settle)
                for state in states:
                    row = measure_state(
                        root, events_path, poster, sampler, process.pid,
                        state, args.seconds, workdir, repetition, args.transition_settle,
                    )
                    row["repetition"] = repetition
                    bucket = artifact["states"].setdefault(state, {"repetitions": []})
                    bucket["repetitions"].append(row)
                    combined = []
                    for item in bucket["repetitions"]:
                        flat = {}
                        flat.update(item["external"])
                        for key, value in item["internal"].items():
                            if isinstance(value, (int, float)):
                                flat[key] = value
                        combined.append(flat)
                    bucket["median"] = median_report(combined)
                    write_json(args.out, artifact)
                    print("rep %d %-14s cpu %.4fs wakeups %.3f/s main %.3f/s footprint %.2f MiB" % (
                        repetition, state, row["external"]["cpu_time_s"],
                        row["external"]["interrupt_wakeups_per_s"],
                        row["internal"]["main_wakeups_per_s"],
                        row["external"]["footprint_mib_mean"],
                    ), flush=True)
            finally:
                if process is not None:
                    stop_process(process)
        artifact["load_average_end"] = load_average()
        artifact["finished"] = datetime.now().astimezone().isoformat(timespec="seconds")
        write_json(args.out, artifact)
    except Exception:
        artifact["load_average_end"] = load_average()
        artifact["failed"] = datetime.now().astimezone().isoformat(timespec="seconds")
        write_json(args.out, artifact)
        raise
    print(args.out, flush=True)


def self_test():
    sample = """elapsed_s,cpu_percent,interrupt_wakeups_s,package_idle_wakeups_s,footprint_mib,resident_mib,billed_energy_counter_delta
5.000,1.00000,2.00000,1.00000,30.000,20.000,10
10.000,3.00000,4.00000,2.00000,31.000,21.000,20
"""
    fd, path = tempfile.mkstemp(prefix="swarm-perf-energy-selftest-", suffix=".csv")
    os.close(fd)
    try:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(sample)
        parsed = parse_sampler_csv(path)
    finally:
        os.unlink(path)
    assert parsed["samples"] == 2
    assert abs(parsed["cpu_time_s"] - 0.2) < 0.0001, parsed
    assert abs(parsed["interrupt_wakeups_total"] - 30.0) < 0.0001, parsed
    assert parsed["billed_energy_delta"] == 30
    rows = [
        {"cpu_time_s": 0.1, "main_wakeups_per_s": 2.0},
        {"cpu_time_s": 0.3, "main_wakeups_per_s": 4.0},
        {"cpu_time_s": 0.2, "main_wakeups_per_s": 3.0},
    ]
    medians = median_report(rows)
    assert medians["cpu_time_s"] == 0.2
    assert medians["main_wakeups_per_s"] == 3.0
    assert state_action("collapsed") == "collapse"
    assert state_action("page-shelf") == "page:shelf"
    assert state_action("basket") == "basket"
    return ["sampler-parsing", "medians", "state-actions"]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", default="release", choices=["release", "debug"])
    parser.add_argument("--executable")
    parser.add_argument("--seconds", type=int, default=30)
    parser.add_argument("--repetitions", type=int, default=3)
    parser.add_argument("--states")
    parser.add_argument("--out", default="docs/measurements/runtime-energy-%s.json" % datetime.now().strftime("%Y%m%d-%H%M%S"))
    parser.add_argument("--launch-settle", type=float, default=4.0)
    parser.add_argument("--transition-settle", type=float, default=1.0)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        for name in self_test():
            print(name)
        return
    run_probe(args)


if __name__ == "__main__":
    main()
