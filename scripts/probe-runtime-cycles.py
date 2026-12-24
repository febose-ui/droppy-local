#!/usr/bin/env python3
"""Open/close, page-switch, Basket and window cycle cost plus memory probe.

Runs the real isolated offscreen app through RuntimeEnergyProbe actions only.
One process performs warm-up cycles, then measured cycles per surface while
validation events supply commit times and a tiny proc_pid_rusage helper samples
memory/CPU counters. No input devices or real user state are touched.
"""
import argparse
import importlib.util
import json
import os
import statistics
import subprocess
import tempfile
import time
from collections import Counter
from datetime import datetime
from pathlib import Path

spec = importlib.util.spec_from_file_location("runtime_probe", Path(__file__).with_name("probe-runtime-energy.py"))
rt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rt)

METRIC_C = r'''
#include <libproc.h>
#include <sys/resource.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc,char**argv){if(argc!=2)return 2;struct rusage_info_v4 r;if(proc_pid_rusage(atoi(argv[1]),RUSAGE_INFO_V4,(rusage_info_t*)&r))return 1;printf("%.6f %.6f %.6f %llu %llu %llu\n",r.ri_phys_footprint/1048576.0,r.ri_resident_size/1048576.0,(r.ri_user_time+r.ri_system_time)/1e9,(unsigned long long)r.ri_interrupt_wkups,(unsigned long long)r.ri_pkg_idle_wkups,(unsigned long long)r.ri_billed_energy);return 0;}
'''

WINDOW_PAIRS = [
    ("settings", "settings-open", "settings-close"),
    ("intro", "intro-open", "intro-close"),
    ("whatsnew", "whatsnew-open", "whatsnew-close"),
    ("lock", "lock-open", "lock-close"),
    ("transform", "transform-open", "transform-close"),
    ("floating", "floating-open", "floating-close"),
    ("launcher", "launcher-open", "launcher-close"),
    ("command", "command-open", "command-close"),
]


def compile_metric(workdir):
    src = os.path.join(workdir, "metric.c")
    exe = os.path.join(workdir, "metric")
    with open(src, "w", encoding="utf-8") as handle:
        handle.write(METRIC_C)
    subprocess.run(["clang", "-O2", src, "-o", exe], check=True)
    return exe


def process_counts(pid):
    counts = {"threads": None, "file_descriptors": None}
    try:
        rows = subprocess.check_output(["ps", "-M", "-p", str(pid)], text=True, stderr=subprocess.DEVNULL).splitlines()
        counts["threads"] = max(0, len(rows) - 1)
    except (subprocess.CalledProcessError, FileNotFoundError):
        pass
    try:
        rows = subprocess.check_output(["lsof", "-nP", "-p", str(pid)], text=True, stderr=subprocess.DEVNULL).splitlines()
        counts["file_descriptors"] = max(0, len(rows) - 1)
    except (subprocess.CalledProcessError, FileNotFoundError):
        pass
    return counts


def metric(exe, pid):
    out = subprocess.check_output([exe, str(pid)], text=True).split()
    row = {
        "footprint_mib": float(out[0]),
        "resident_mib": float(out[1]),
        "cpu_time_s": float(out[2]),
        "interrupt_wakeups": int(out[3]),
        "package_idle_wakeups": int(out[4]),
        "billed_energy": int(out[5]),
    }
    row.update(process_counts(pid))
    return row


def selected_window_pairs(selection):
    wanted = {part.strip() for part in selection.split(",") if part.strip()}
    if not wanted or "all" in wanted:
        return list(WINDOW_PAIRS)
    if wanted == {"none"}:
        return []
    if "none" in wanted:
        raise ValueError("cannot combine 'none' with other window surfaces")
    pairs = [pair for pair in WINDOW_PAIRS if pair[0] in wanted]
    unknown = wanted - {pair[0] for pair in WINDOW_PAIRS}
    if unknown:
        raise ValueError("unknown window surface(s): " + ",".join(sorted(unknown)))
    return pairs


def events_at(path):
    return rt.read_events(path)


def count(events, name, **fields):
    return rt.event_count(events, name, **fields)


def wait_count(path, name, before, timeout=3.0, read_events=events_at, sleep_fn=time.sleep, **fields):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        ev = read_events(path)
        if count(ev, name, **fields) > before:
            return ev
        sleep_fn(0.01)
    raise TimeoutError(name + str(fields))


def pair_latency(events, action, commit):
    aa = [e for e in events if e.get("event") == rt.ACTION_EVENT and e.get("fields", {}).get("action") == action]
    cc = [e for e in events if e.get("event") == commit]
    if not aa or not cc:
        return None
    a = aa[-1]["time"]
    after = [e["time"] for e in cc if e["time"] >= a]
    return round((after[0] - a) * 1000, 3) if after else None


def delta_float(start, end, key):
    if not start or not end:
        return None
    if start.get(key) is None or end.get(key) is None:
        return None
    return round(end[key] - start[key], 3)


def delta_int(start, end, key):
    if not start or not end:
        return None
    if start.get(key) is None or end.get(key) is None:
        return None
    return end[key] - start[key]


def audit_actions(events, expected_counts):
    observed = Counter(
        e.get("fields", {}).get("action")
        for e in events
        if e.get("event") == rt.ACTION_EVENT and isinstance(e.get("fields", {}).get("action"), str)
    )
    missing = {}
    for action, expected in sorted(expected_counts.items()):
        actual = observed.get(action, 0)
        if actual < expected:
            missing[action] = {"expected": expected, "observed": actual}
    return {
        "expected": dict(sorted(expected_counts.items())),
        "observed": {action: observed.get(action, 0) for action in sorted(expected_counts)},
        "missing": missing,
        "complete": not missing,
    }


def cycle_windows(root, events_path, poster, pairs, present_delay, dismiss_delay,
                  send_action=None, sleep_fn=time.sleep, expected=None):
    sender = send_action or rt.send_action
    for _name, open_action, close_action in pairs:
        sender(root, events_path, poster, open_action)
        if expected is not None:
            expected[open_action] += 1
        if present_delay:
            sleep_fn(present_delay)
        sender(root, events_path, poster, close_action)
        if expected is not None:
            expected[close_action] += 1
        if dismiss_delay:
            sleep_fn(dismiss_delay)


def probe_config_dict(args, exe, pairs):
    return {
        "cycles": args.cycles,
        "warmup": args.warmup,
        "basket_warmup": args.basket_warmup,
        "basket_present_delay": args.basket_present_delay,
        "basket_dismiss_delay": args.basket_dismiss_delay,
        "window_surfaces": args.window_surfaces,
        "selected_window_surfaces": [name for name, _, _ in pairs],
        "window_cycles": args.window_cycles,
        "window_warmup": args.window_warmup,
        "window_present_delay": args.window_present_delay,
        "window_dismiss_delay": args.window_dismiss_delay,
        "window_settle": args.window_settle,
        "executable_name": os.path.basename(exe),
        "require_complete_actions": not getattr(args, "allow_incomplete", False),
    }


def _med(values):
    return round(statistics.median(values), 3) if values else None


def run_single_repetition(rep, args, exe, poster, meter, *,
                          fresh_root_fn=None, launch_fn=None, wait_ready_fn=None,
                          stop_fn=None, send_action_fn=None, read_events_fn=None,
                          metric_fn=None, sleep_fn=None):
    fresh_root = fresh_root_fn or rt.fresh_review_root
    launch = launch_fn or rt.launch_app
    wait_ready = wait_ready_fn or rt.wait_ready
    stop = stop_fn or rt.stop_process
    send_action = send_action_fn or rt.send_action
    read_events = read_events_fn or events_at
    sample_metric = metric_fn or (lambda pid: metric(meter, pid))
    sleep = sleep_fn or time.sleep

    pairs = selected_window_pairs(args.window_surfaces)
    root = fresh_root()
    proc, events_path = launch(exe, root)
    expected = Counter()

    def send(action):
        send_action(root, events_path, poster, action)
        expected[action] += 1

    try:
        wait_ready(proc, root)
        sleep(2.0)

        # Warm first-use island caches only when island/page cycles are requested.
        if args.cycles:
            for _ in range(args.warmup):
                send("page:agents")
                sleep(0.12)
                send("collapse")
                sleep(0.45)

        start = sample_metric(proc.pid)
        open_lat = []
        close_lat = []
        switch_lat = []
        checkpoints = {}
        incomplete = []

        if args.cycles:
            for i in range(args.cycles):
                ev = read_events(events_path)
                bc = count(ev, "island-open-committed")
                send("page:agents")
                ev = wait_count(events_path, "island-open-committed", bc, read_events=read_events, sleep_fn=sleep)
                x = pair_latency(ev, "page:agents", "island-open-committed")
                if x is not None:
                    open_lat.append(x)

                ev = read_events(events_path)
                bc = count(ev, "island-close-committed")
                send("collapse")
                ev = wait_count(events_path, "island-close-committed", bc, read_events=read_events, sleep_fn=sleep)
                x = pair_latency(ev, "collapse", "island-close-committed")
                if x is not None:
                    close_lat.append(x)

                if (i + 1) % 100 == 0:
                    checkpoints["open_close_" + str(i + 1)] = sample_metric(proc.pid)

            after_open = sample_metric(proc.pid)

            # Seed with Files because the opening page may already be Today/Schedule;
            # a same-tab seed produces no commit by design.
            ev = read_events(events_path)
            bc = count(ev, "page-switch-committed", tab="files")
            send("page:files")
            wait_count(events_path, "page-switch-committed", bc, read_events=read_events, sleep_fn=sleep, tab="files")

            for i in range(args.cycles):
                tab = "today" if i % 2 == 0 else "files"
                action = "page:" + tab
                ev = read_events(events_path)
                bc = count(ev, "page-switch-committed", tab=tab)
                send(action)
                ev = wait_count(events_path, "page-switch-committed", bc, read_events=read_events, sleep_fn=sleep, tab=tab)
                x = pair_latency(ev, action, "page-switch-committed")
                if x is not None:
                    switch_lat.append(x)
                if (i + 1) % 100 == 0:
                    checkpoints["page_switch_" + str(i + 1)] = sample_metric(proc.pid)

            after_pages = sample_metric(proc.pid)
            send("collapse")
            sleep(0.5)
            if len(open_lat) < args.cycles or len(close_lat) < args.cycles:
                incomplete.append("open_close")
            if len(switch_lat) < args.cycles:
                incomplete.append("page_switch")
        else:
            after_open = start
            after_pages = start

        # Skip Basket warmup/measurement/settle completely when neither warmup
        # nor measured Basket cycles were requested.
        basket_start = basket_end = None
        basket_wall = None
        if args.cycles or args.basket_warmup:
            for _ in range(args.basket_warmup):
                send("basket")
                sleep(args.basket_present_delay)
                send("basket-close")
                sleep(args.basket_dismiss_delay)
            if args.cycles:
                sleep(args.window_settle)
                basket_start = sample_metric(proc.pid)
                t0 = time.monotonic()
                for i in range(args.cycles):
                    send("basket")
                    sleep(args.basket_present_delay)
                    send("basket-close")
                    sleep(args.basket_dismiss_delay)
                    if (i + 1) % 100 == 0:
                        checkpoints["basket_" + str(i + 1)] = sample_metric(proc.pid)
                sleep(args.window_settle)
                basket_wall = round(time.monotonic() - t0, 3)
                basket_end = sample_metric(proc.pid)

        # The first window_warmup cycles warm frameworks; window_cycles is the
        # measured second batch (default 100 + 100).
        window_start = window_end = None
        if args.window_cycles and pairs:
            for _ in range(args.window_warmup):
                cycle_windows(root, events_path, poster, pairs, args.window_present_delay,
                              args.window_dismiss_delay, send_action=send_action, sleep_fn=sleep, expected=expected)
            sleep(args.window_settle)
            window_start = sample_metric(proc.pid)
            for i in range(args.window_cycles):
                cycle_windows(root, events_path, poster, pairs, args.window_present_delay,
                              args.window_dismiss_delay, send_action=send_action, sleep_fn=sleep, expected=expected)
                if (i + 1) % 100 == 0:
                    checkpoints["windows_" + str(i + 1)] = sample_metric(proc.pid)
            sleep(args.window_settle)
            window_end = sample_metric(proc.pid)

        end = window_end or basket_end or after_pages or start
        audit = audit_actions(read_events(events_path), expected)
        if not audit["complete"]:
            incomplete.append("actions")
        if incomplete and not getattr(args, "allow_incomplete", False):
            raise RuntimeError("incomplete runtime cycle run: " + ",".join(incomplete) + " missing=" + json.dumps(audit["missing"]))

        return {
            "repetition": rep,
            "start": start,
            "after_open_close": after_open,
            "after_page_switches": after_pages,
            "end": end,
            "open_latency_ms_median": _med(open_lat),
            "close_latency_ms_median": _med(close_lat),
            "page_switch_latency_ms_median": _med(switch_lat),
            "open_close_count": len(open_lat),
            "close_count": len(close_lat),
            "page_switch_count": len(switch_lat),
            "open_close_footprint_delta_mib": delta_float(start, after_open, "footprint_mib"),
            "page_switch_footprint_delta_mib": delta_float(after_open, after_pages, "footprint_mib"),
            "basket_start": basket_start,
            "basket_end": basket_end,
            "basket_warmup_cycles": args.basket_warmup if (args.cycles or args.basket_warmup) else 0,
            "basket_footprint_delta_mib": delta_float(basket_start, basket_end, "footprint_mib"),
            "basket_resident_delta_mib": delta_float(basket_start, basket_end, "resident_mib"),
            "basket_thread_delta": delta_int(basket_start, basket_end, "threads"),
            "basket_fd_delta": delta_int(basket_start, basket_end, "file_descriptors"),
            "total_footprint_delta_mib": delta_float(start, end, "footprint_mib"),
            "basket_wall_s": basket_wall,
            "window_start": window_start,
            "window_end": window_end,
            "window_surfaces": [name for name, _, _ in pairs],
            "window_cycles": args.window_cycles if pairs else 0,
            "window_warmup_cycles": args.window_warmup if pairs else 0,
            "window_footprint_delta_mib": delta_float(window_start, window_end, "footprint_mib"),
            "window_resident_delta_mib": delta_float(window_start, window_end, "resident_mib"),
            "window_thread_delta": delta_int(window_start, window_end, "threads"),
            "window_fd_delta": delta_int(window_start, window_end, "file_descriptors"),
            "action_audit": audit,
            "incomplete_phases": incomplete,
            "latencies": {"open_ms": open_lat, "close_ms": close_lat, "page_ms": switch_lat},
            "checkpoints": checkpoints,
        }
    finally:
        stop(proc)


def cycle_probe(args):
    pairs = selected_window_pairs(args.window_surfaces)
    workdir = tempfile.mkdtemp(prefix="swarm-perf-energy-cycles-", dir="/tmp")
    poster = os.path.join(workdir, "poster")
    subprocess.run(["clang", "-O2", "scripts/probe-open-latency-post.c", "-o", poster], check=True)
    meter = compile_metric(workdir)
    exe = args.executable or os.path.join(".build", args.config, "DroppyApp")
    artifact = {
        "generated": datetime.now().astimezone().isoformat(timespec="seconds"),
        "git": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
        "cycles": args.cycles,
        "config": args.config,
        "probe_config": probe_config_dict(args, exe, pairs),
        "scope": "fresh isolated offscreen process per repetition; RuntimeEnergyProbe file+Darwin actions only; memory from read-only proc_pid_rusage",
        "repetitions": [],
        "workdir": workdir,
        "load_average_start": rt.load_average(),
    }
    rt.write_json(args.out, artifact)
    for rep in range(1, args.repetitions + 1):
        row = run_single_repetition(rep, args, exe, poster, meter)
        artifact["repetitions"].append(row)
        rt.write_json(args.out, artifact)
        print(
            "rep", rep,
            "open", row["open_latency_ms_median"],
            "close", row["close_latency_ms_median"],
            "page", row["page_switch_latency_ms_median"],
            "footprint delta", row["total_footprint_delta_mib"],
            "windows", row["window_footprint_delta_mib"],
            row["window_thread_delta"],
            row["window_fd_delta"],
            flush=True,
        )
    artifact["load_average_end"] = rt.load_average()
    artifact["finished"] = datetime.now().astimezone().isoformat(timespec="seconds")
    rt.write_json(args.out, artifact)
    print(args.out)


def build_parser():
    p = argparse.ArgumentParser()
    p.add_argument("--config", default="release", choices=["release", "debug"])
    p.add_argument("--executable")
    p.add_argument("--cycles", type=int, default=100)
    p.add_argument("--repetitions", type=int, default=3)
    p.add_argument("--warmup", type=int, default=5)
    p.add_argument("--basket-present-delay", type=float, default=0.32)
    p.add_argument("--basket-dismiss-delay", type=float, default=0.10)
    p.add_argument("--basket-warmup", type=int, default=100)
    p.add_argument("--window-cycles", type=int, default=100)
    p.add_argument("--window-warmup", type=int, default=100)
    p.add_argument("--window-present-delay", type=float, default=0.01)
    p.add_argument("--window-dismiss-delay", type=float, default=0.005)
    p.add_argument("--window-settle", type=float, default=5.0)
    p.add_argument("--window-surfaces", default="all")
    p.add_argument("--allow-incomplete", action="store_true")
    p.add_argument("--self-test", action="store_true")
    p.add_argument("--out", default="docs/measurements/runtime-cycles-" + datetime.now().strftime("%Y%m%d-%H%M%S") + ".json")
    return p


def self_test():
    assert len(WINDOW_PAIRS) == 8
    assert selected_window_pairs("all") == WINDOW_PAIRS
    assert selected_window_pairs("none") == []
    for name, open_a, close_a in WINDOW_PAIRS:
        assert selected_window_pairs(name) == [(name, open_a, close_a)]
    audit = audit_actions(
        [{"event": rt.ACTION_EVENT, "fields": {"action": "settings-open"}}],
        {"settings-open": 2, "settings-close": 1},
    )
    assert not audit["complete"]
    assert audit["missing"] == {
        "settings-open": {"expected": 2, "observed": 1},
        "settings-close": {"expected": 1, "observed": 0},
    }
    print("self-test passed: window-surfaces, none-mode, action-audit")


def main():
    args = build_parser().parse_args()
    if args.self_test:
        self_test()
        return
    cycle_probe(args)


if __name__ == "__main__":
    main()
