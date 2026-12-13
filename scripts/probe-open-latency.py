#!/usr/bin/env python3
"""Drive and measure island opens without a keyboard or mouse.

The app must already be running with:

    DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG=<base> <Droppy app>

This script only POSTS a Darwin notification (via the tiny companion C helper)
and READS <base>.events.jsonl. It never presses a key, moves the mouse, launches,
quits or installs anything. Each notification goes through the app's real hotkey
callback (performShortcut(.toggleIsland)); because that is a toggle, the script
alternates open/close and keeps going until it has observed `count` opens.

Two opt-in stop signals are timed, both paired to the same `open-trigger`:
  * island-opened          — end of NotchPanel.setExpanded(true)
  * island-open-committed  — the next main run-loop turn, after SwiftUI has
                             laid out/committed the first frame
Both series get their own n/min/p50/p95/max. The committed series is the closer
proxy for time-to-first-frame; opened stays comparable with earlier runs.

Usage:
    python3 -I scripts/probe-open-latency.py <base> [--count 50] [--interval 0.25] \
        [--poster PATH] [--parse-only]
    python3 -I scripts/probe-open-latency.py --self-test

`--parse-only` skips posting and just re-parses an existing log. `--self-test`
exercises the pure pairing/percentile maths on synthetic events (no app, no
posting, no log needed). A JSON summary is written beside the log as
<base>.open-latency.json (never into docs/, which another lane owns). See
docs/open-latency.md for the method, the pure parser maths and the limits.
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
TRIGGER_EVENT = "open-trigger"
OPEN_EVENT = "island-opened"
COMMITTED_EVENT = "island-open-committed"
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


def pair_latencies_ms(events, stop_event=OPEN_EVENT):
    """Pure: pair each `stop_event` with the nearest preceding open-trigger.

    Works for both stop signals without changing the rule. A trigger that
    toggled the island CLOSED emits no stop event; the next trigger simply
    replaces it, so only real opens are paired. Events keep call order because
    ValidationRecorder writes on one serial queue.

    For `island-open-committed` this is still the right trigger: the committed
    event follows its `island-opened` by one main run-loop turn (~16 ms), while
    the next trigger is at least one `--interval` (0.25 s) away. No trigger can
    land between an open and its commit at the supported cadence.

    The maths (used by `--self-test` and documented in docs/open-latency.md):
      last_trigger = None
      for event in call order:
        if event is open-trigger: last_trigger = event.time
        elif event is stop_event:
          if 0 <= event.time - last_trigger < PAIR_WINDOW_S: emit difference
          last_trigger = None
    """
    latencies = []
    last_trigger = None
    for e in events:
        kind = e.get("event")
        when = float(e.get("time", 0))
        if kind == TRIGGER_EVENT:
            last_trigger = when
        elif kind == stop_event:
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
        return {"n": 0, "note": "no trigger/stop-signal pairs in this log"}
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


def self_test():
    """Pure checks of the pairing/percentile maths. No app, post or log needed.

    Returns the names of the checks passed; raises AssertionError on failure so
    `--self-test` exits non-zero. Kept here (rather than in a thrown-away block)
    so the doc can point at the exact functions the probe uses in production.
    """
    def ev(kind, when):
        return {"event": kind, "time": when}

    # open, close (no stop), open: two paired opens, close trigger ignored.
    events = [
        ev(TRIGGER_EVENT, 100.0),
        ev(OPEN_EVENT, 100.2),
        ev(COMMITTED_EVENT, 100.23),
        ev(TRIGGER_EVENT, 100.5),          # close — emits neither stop event
        ev(TRIGGER_EVENT, 100.8),
        ev(OPEN_EVENT, 101.1),             # +300 ms
        ev(COMMITTED_EVENT, 101.14),       # +340 ms
    ]
    opened = pair_latencies_ms(events, OPEN_EVENT)
    committed = pair_latencies_ms(events, COMMITTED_EVENT)
    assert len(opened) == 2, opened
    assert len(committed) == 2, committed
    assert all(abs(a - b) < 1e-6 for a, b in zip(opened, [200.0, 300.0])), opened
    assert all(abs(a - b) < 1e-6 for a, b in zip(committed, [230.0, 340.0])), committed

    # A stop event with no preceding trigger, or beyond the window, is ignored.
    assert pair_latencies_ms([ev(OPEN_EVENT, 1.0)]) == []
    assert pair_latencies_ms([ev(TRIGGER_EVENT, 0.0), ev(OPEN_EVENT, 9.0)]) == []

    # Linear-interpolated percentile (numpy default convention).
    assert percentile([], 0.5) is None
    assert percentile([7.0], 0.95) == 7.0
    assert percentile([0.0, 10.0, 20.0, 30.0], 0.50) == 15.0
    assert percentile([0.0, 10.0, 20.0, 30.0], 0.25) == 7.5
    assert abs(percentile([0.0, 10.0, 20.0, 30.0], 0.95) - 28.5) < 1e-9

    stats = summarize([1.0, 2.0, 3.0, 4.0])
    assert stats["n"] == 4 and stats["min_ms"] == 1.0 and stats["max_ms"] == 4.0
    assert stats["p50_ms"] == 2.5 and stats["p95_ms"] == 3.85
    return ["pair-open", "pair-committed", "no-trigger", "pair-window",
            "percentile", "summarize"]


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
        posted_at = time.monotonic()
        post_once(poster)
        posts += 1
        deadline = posted_at + max(interval + 1.0, 2.0)
        while time.monotonic() < deadline:
            if count_toggles(read_events(log_path)) > acknowledged:
                break
            time.sleep(0.05)
        remaining = interval - (time.monotonic() - posted_at)
        if remaining > 0:
            time.sleep(remaining)
    return posts


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("base", nargs="?", help="validation-log base used by the running app")
    parser.add_argument("--count", type=int, default=50, help="number of opens to collect (default 50)")
    parser.add_argument("--interval", type=float, default=0.25, help="seconds between trigger posts")
    parser.add_argument("--poster", help="path to a compiled probe-open-latency-post helper")
    parser.add_argument("--parse-only", action="store_true", help="do not post; just parse the log")
    parser.add_argument("--self-test", action="store_true",
                        help="check the pure pairing/percentile maths on synthetic data, then exit")
    args = parser.parse_args()

    if args.self_test:
        try:
            checks = self_test()
        except AssertionError as exc:
            print(f"self-test FAILED: {exc}", file=sys.stderr)
            return 1
        print("self-test passed: " + ", ".join(checks))
        return 0

    if not args.base:
        print("a validation-log base is required unless --self-test is given", file=sys.stderr)
        return 2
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
    opened_latencies = pair_latencies_ms(events, OPEN_EVENT)
    committed_latencies = pair_latencies_ms(events, COMMITTED_EVENT)
    summary = summarize(opened_latencies)
    committed = summarize(committed_latencies)
    # Flat opened keys stay for compatibility with earlier runs. The committed
    # series is nested and also mirrored as committed_* for easy table filling.
    summary["committed"] = committed
    for key in ("n", "min_ms", "p50_ms", "p95_ms", "max_ms", "mean_ms", "values_ms"):
        if key in committed:
            summary["committed_" + key] = committed[key]
    summary.update({
        "label": os.path.basename(args.base),
        "source": os.path.basename(log_path),
        "generated": datetime.now().astimezone().isoformat(timespec="seconds"),
        "trigger_posts": posts,
        "island_opened_events": count_opened(events),
        "scope": ("Latency is measured inside the app, from receiving the trigger to "
                  "each stop signal. island-opened ends setExpanded(true); "
                  "island-open-committed is the next main run-loop turn, after "
                  "SwiftUI's first-frame layout/commit. IPC transit and window-server "
                  "compositing are not included. No shortcut key, mouse or keyboard "
                  "was driven."),
    })

    out_path = args.base + ".open-latency.json"
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump(summary, handle, indent=2, sort_keys=True)
        handle.write("\n")

    print(f"island opens: {summary.get('n', 0)}  (trigger posts: {posts})")
    print(f"trigger -> island-opened:          n={summary.get('n', 0)}  "
          f"p50 {summary.get('p50_ms', 'n/a')} ms   p95 {summary.get('p95_ms', 'n/a')} ms   "
          f"min {summary.get('min_ms', 'n/a')} ms   max {summary.get('max_ms', 'n/a')} ms")
    print(f"trigger -> island-open-committed:  n={committed.get('n', 0)}  "
          f"p50 {committed.get('p50_ms', 'n/a')} ms   p95 {committed.get('p95_ms', 'n/a')} ms   "
          f"min {committed.get('min_ms', 'n/a')} ms   max {committed.get('max_ms', 'n/a')} ms")
    if "passes_target" in summary:
        print("island-opened p95 < 100 ms target: " + ("PASS" if summary["passes_target"] else "FAIL"))
    if "passes_target" in committed:
        print("island-open-committed p95 < 100 ms target: " + ("PASS" if committed["passes_target"] else "FAIL"))
    print(f"wrote {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
