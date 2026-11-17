#!/usr/bin/env python3
"""Summarise a DROPPY_VALIDATION_LOG run (startup and island-open latency).

Reads only: `<base>.events.jsonl`, written by the app when it was launched with
DROPPY_VALIDATION_LOG=<base>. This script never launches, quits or installs anything.
Run it with `python3 -I scripts/measure-launch.py <base> <label>`.

Recorded by the app today: startup-menu-ready and startup-ready (milliseconds since
process start), and shortcut (action name). Island visibility is NOT recorded yet, so
island-open latency is reported as unmeasured unless the app emits an `island-opened`
event after a toggleIsland shortcut (see docs/measurements/METHOD-perf-probes.md).
"""
import json
import os
import statistics
import sys
from datetime import datetime

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "measurements")


def main() -> int:
    if len(sys.argv) != 3 or not sys.argv[2].replace("-", "").isalnum():
        print("usage: python3 -I scripts/measure-launch.py <validation-log-base> <label>", file=sys.stderr)
        return 2
    base, label = sys.argv[1], sys.argv[2]
    path = base + ".events.jsonl"
    if not os.path.isfile(path):
        print(f"No events file at {path}", file=sys.stderr)
        return 1

    events = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if line:
                events.append(json.loads(line))

    menu = [float(e["fields"]["milliseconds"]) for e in events if e["event"] == "startup-menu-ready"]
    ready = [float(e["fields"]["milliseconds"]) for e in events if e["event"] == "startup-ready"]

    # Pair each toggleIsland shortcut with the next island-opened event, if the app logs one.
    shortcuts = [e["time"] for e in events if e["event"] == "shortcut" and e["fields"].get("action") == "toggleIsland"]
    opened = sorted(e["time"] for e in events if e["event"] == "island-opened")
    latencies = []
    for t0 in shortcuts:
        nxt = next((t for t in opened if t >= t0), None)
        if nxt is not None and nxt - t0 < 5:
            latencies.append((nxt - t0) * 1000)

    def stats(values):
        if not values:
            return None
        return {"n": len(values), "min": min(values), "max": max(values),
                "median": statistics.median(values), "values": values}

    summary = {
        "label": label,
        "source": os.path.basename(path),
        "generated": datetime.now().astimezone().isoformat(timespec="seconds"),
        "startup_ready_ms": stats(ready),
        "startup_menu_ready_ms": stats(menu),
        "island_open_latency_ms": stats(latencies),
        "island_open_note": ("unmeasured: no island-opened event in this log"
                             if not opened else f"{len(opened)} island-opened events; latency pairs with the nearest preceding toggleIsland shortcut"),
        "scope": "One launch per log file. Startup is measured from process start by the app itself. Keyboard/pointer input was not driven by this script.",
    }
    out = os.path.join(OUT_DIR, f"launch-{label}.json")
    if os.path.exists(out):
        print(f"{out} exists; choose another label", file=sys.stderr)
        return 1
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(summary, handle, indent=2, sort_keys=True)
        handle.write("\n")
    print(json.dumps(summary, indent=2, sort_keys=True))
    print(f"wrote {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
