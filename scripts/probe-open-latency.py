#!/usr/bin/env python3
"""Drive and measure island opens without a keyboard or mouse.

The app must already be running with:

    DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG=<base> <Droppy app>

This script only POSTS a Darwin notification (via the tiny companion C helper)
and READS <base>.events.jsonl. It never presses a key, moves the mouse, launches,
quits or installs anything. Each notification goes through the app's real hotkey
callback (performShortcut(.toggleIsland)); because that is a toggle, the script
alternates open/close and keeps going until it has observed `count` opens.

Usage:
    python3 -I scripts/probe-open-latency.py <base> [--count 50] [--interval 0.25] \
        [--poster PATH] [--parse-only]

`--parse-only` skips posting and just re-parses an existing log. A JSON summary
is written beside the log as <base>.open-latency.json (never into docs/, which
another lane owns). See docs/open-latency.md for the method and limits.
"""
import argparse
import json
import math
import os
import statistics
import subprocess
import sys
import tempfile
import time
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
POSTER_SOURCE = os.path.join(HERE, "probe-open-latency-post.c")
NOTIFY_NAME = "droppy.probeOpenIsland"
OPEN_EVENT = "island-opened"
TRIGGER_EVENT = "open-trigger"
PAIR_WINDOW_S = 5.0


def read_events(path):
    events = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                # A partial last line is possible while the utility queue writes.
                continue
    return events


def count_opened(events):
    return sum(1 for e in events if e.get("event") == OPEN_EVENT)


def count_toggles(events):
    """performShortcut logs this for both an open and a close."""
    return sum(1 for e in events
               if e.get("event") == "shortcut" and e.get("fields", {}).get("action") == "toggleIsland")


def pair_latencies_ms(events):
    """Pair each island-opened with the nearest preceding open-trigger.

    A trigger that toggled the island CLOSED emits no island-opened; the next
    trigger simply replaces it, so only real opens are paired. Events keep call
    order because ValidationRecorder writes on one serial queue.
    """
    latencies = []
    last_trigger = None
    for e in events:
        kind = e.get("event")
        when = float(e.get("time", 0))
        if kind == TRIGGER_EVENT:
            last_trigger = when
        elif kind == OPEN_EVENT:
            if last_trigger is not None and 0 <= when - last_trigger < PAIR_WINDOW_S:
                latencies.append((when - last_trigger) * 1000.0)
            last_trigger = None
    return latencies


def percentile(values, fraction):
    """Linear-interpolated percentile (same convention as numpy's default)."""
    ordered = sorted(values)
    if not ordered:
        return None
    if len(ordered) == 1:
        return ordered[0]
    index = (len(ordered) - 1) * fraction
    low = math.floor(index)
    high = math.ceil(index)
    if low == high:
        return ordered[int(index)]
    return ordered[low] * (high - index) + ordered[high] * (index - low)


def summarize(latencies):
    if not latencies:
        return {"n": 0, "note": "no trigger/island-opened pairs in this log"}
    return {
        "n": len(latencies),
        "min_ms": round(min(latencies), 2),
        "p50_ms": round(percentile(latencies, 0.50), 2),
        "p95_ms": round(percentile(latencies, 0.95), 2),
        "max_ms": round(max(latencies), 2),
        "mean_ms": round(statistics.fmean(latencies), 2),
        "target_p95_ms": 100,
        "passes_target": percentile(latencies, 0.95) < 100,
        "values_ms": [round(v, 2) for v in latencies],
    }


def build_poster(destination):
    if not os.path.isfile(POSTER_SOURCE):
        raise RuntimeError(f"missing poster source: {POSTER_SOURCE}")
    subprocess.run(["clang", "-O2", POSTER_SOURCE, "-o", destination], check=True)
    return destination


def post_once(poster):
    subprocess.run([poster, NOTIFY_NAME], check=True)


def drive(base, count, interval, poster, log_path):
    """Post triggers until `count` opens were observed.

    Wait for the app's `shortcut(toggleIsland)` acknowledgement after every post
    before posting the next. That prevents Darwin-notify from coalescing two
    rapid posts into one callback (which would break the open/close alternation)
    and is faster than a fixed sleep for the close half of each pair.
    """
    target = count_opened(read_events(log_path)) + count
    posts = 0
    max_posts = count * 3 + 10  # tolerate a wrong initial open/close state
    while count_opened(read_events(log_path)) < target and posts < max_posts:
        acknowledged = count_toggles(read_events(log_path))
        post_once(poster)
        posts += 1
        deadline = time.monotonic() + max(interval + 1.0, 2.0)
        while time.monotonic() < deadline:
            if count_toggles(read_events(log_path)) > acknowledged:
                break
            time.sleep(0.05)
    return posts


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("base", help="validation-log base used by the running app")
    parser.add_argument("--count", type=int, default=50, help="number of opens to collect (default 50)")
    parser.add_argument("--interval", type=float, default=0.25, help="seconds between trigger posts")
    parser.add_argument("--poster", help="path to a compiled probe-open-latency-post helper")
    parser.add_argument("--parse-only", action="store_true", help="do not post; just parse the log")
    args = parser.parse_args()

    if args.count < 1 or args.count > 1000:
        print("--count must be 1..1000", file=sys.stderr)
        return 2
    log_path = args.base + ".events.jsonl"
    if not os.path.isfile(log_path):
        print(f"No events file at {log_path}; launch the app with the probe env first", file=sys.stderr)
        return 1

    posts = 0
    if not args.parse_only:
        poster = args.poster
        if not poster:
            cache = os.path.join(tempfile.gettempdir(), "probe-open-latency-post")
            build_poster(cache)
            poster = cache
        if not os.access(poster, os.X_OK):
            print(f"Poster is not executable: {poster}", file=sys.stderr)
            return 1
        posts = drive(args.base, args.count, args.interval, poster, log_path)

    events = read_events(log_path)
    latencies = pair_latencies_ms(events)
    summary = summarize(latencies)
    summary.update({
        "label": os.path.basename(args.base),
        "source": os.path.basename(log_path),
        "generated": datetime.now().astimezone().isoformat(timespec="seconds"),
        "trigger_posts": posts,
        "island_opened_events": count_opened(events),
        "scope": ("Latency is measured inside the app, from receiving the trigger to "
                  "recording island-opened; IPC transit and visible frame time are "
                  "not included. No shortcut key, mouse or keyboard was driven."),
    })

    out_path = args.base + ".open-latency.json"
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump(summary, handle, indent=2, sort_keys=True)
        handle.write("\n")

    print(f"island opens: {summary.get('n', 0)}  (trigger posts: {posts})")
    print(f"p50 {summary.get('p50_ms', 'n/a')} ms   p95 {summary.get('p95_ms', 'n/a')} ms   "
          f"min {summary.get('min_ms', 'n/a')} ms   max {summary.get('max_ms', 'n/a')} ms")
    if "passes_target" in summary:
        print("p95 < 100 ms target: " + ("PASS" if summary["passes_target"] else "FAIL"))
    print(f"wrote {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
