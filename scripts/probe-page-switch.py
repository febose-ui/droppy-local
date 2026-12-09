#!/usr/bin/env python3
"""Drive and measure isolated island page switches without input devices.

The app must already be running in an isolated review root with:

    DROPPY_PAGE_PROBE=1 DROPPY_PAGE_PROBE_ISOLATED=1 \
    DROPPY_VALIDATION_LOG=<base> <Droppy app>

For each step this script writes one allowlisted tab raw value to
`<review-root>/page-switch-target`, posts `droppy.probePageSwitch` through the
same tiny Darwin-notification helper used by the open probe, then waits for the
app's `page-switch-committed` validation event. It never presses keys, moves
the pointer, opens files or contacts a real preferences root.

The route covers every ordered page pair. For each source page it navigates to
every other page; the return navigations needed by that matrix are real
switches too and are included in the aggregate, so no measurement is invented.
Use several repetitions for stable p95 values.

    python3 -I scripts/probe-page-switch.py <base> --review-root <root> \
        [--repetitions 3] [--poster PATH] [--parse-only]
    python3 -I scripts/probe-page-switch.py --self-test
"""
import argparse
import json
import math
import os
import statistics
import subprocess
import sys
import time
from datetime import datetime

NOTIFY_NAME = "droppy.probePageSwitch"
TRIGGER_EVENT = "page-switch-trigger"
COMMITTED_EVENT = "page-switch-committed"
TARGET_FILE = "page-switch-target"
TABS = ["agents", "usage", "today", "homework", "notes", "files", "clipboard", "shelf"]
PAIR_WINDOW_S = 5.0


def read_events(path):
    events = []
    if not os.path.exists(path):
        return events
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                pass
    return events


def percentile(values, fraction):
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


def summarize(values):
    if not values:
        return {"n": 0}
    return {
        "n": len(values),
        "min_ms": round(min(values), 2),
        "p50_ms": round(percentile(values, 0.5), 2),
        "p95_ms": round(percentile(values, 0.95), 2),
        "max_ms": round(max(values), 2),
        "mean_ms": round(statistics.fmean(values), 2),
    }


def target_sequence(tabs, repetitions):
    """Deterministic transition targets covering every ordered distinct pair.

    The first target only opens the panel. In each repetition every `a -> b`
    is requested once. The extra returns to `a` are themselves reverse pair
    measurements, and consecutive targets are always distinct.
    """
    # Clipboard is never the launch landing page (Agents, Shelf or Schedule),
    # so the first scripted navigation always changes the real page rather
    # than depending on mutable opening-tab policy.
    sequence = ["clipboard"]
    current = "clipboard"
    for _ in range(repetitions):
        for source in tabs:
            for target in tabs:
                if source == target:
                    continue
                if current != source:
                    sequence.append(source)
                    current = source
                sequence.append(target)
                current = target
    return sequence


def pair_measurements(events):
    """Pair trigger -> next commit and infer source from the previous target."""
    pairs = []
    last_trigger = None
    for event in events:
        if event.get("event") == TRIGGER_EVENT:
            last_trigger = event
        elif event.get("event") == COMMITTED_EVENT and last_trigger is not None:
            dt = float(event["time"]) - float(last_trigger["time"])
            if 0 <= dt < PAIR_WINDOW_S:
                pairs.append({
                    "sequence": int(last_trigger.get("fields", {}).get("sequence", -1)),
                    "target": last_trigger.get("fields", {}).get("target"),
                    "committed": event.get("fields", {}).get("tab"),
                    "milliseconds": dt * 1000.0,
                })
            last_trigger = None
    measurements = []
    previous = None
    for pair in pairs:
        if pair["target"] != pair["committed"]:
            pair["mismatched"] = True
        if previous and previous != pair["target"]:
            item = dict(pair)
            item["source"] = previous
            measurements.append(item)
        previous = pair["target"]
    return measurements, pairs


def aggregate(measurements):
    by_pair = {}
    for item in measurements:
        key = item["source"] + "->" + item["target"]
        by_pair.setdefault(key, []).append(item["milliseconds"])
    rows = []
    for key, values in sorted(by_pair.items()):
        source, target = key.split("->", 1)
        row = {"source": source, "target": target, **summarize(values)}
        rows.append(row)
    overall = summarize([item["milliseconds"] for item in measurements])
    return {
        "overall": overall,
        "pairs": rows,
        "slowest_by_p95": sorted(rows, key=lambda row: row.get("p95_ms", -1), reverse=True)[:12],
        "pair_count": len(rows),
    }


def self_test():
    sequence = target_sequence(TABS, 1)
    assert sequence[0] == "clipboard"
    assert len(sequence) > len(TABS) * (len(TABS) - 1), len(sequence)
    assert all(a != b for a, b in zip(sequence, sequence[1:]))
    seen = set(zip(sequence, sequence[1:]))
    expected = {(a, b) for a in TABS for b in TABS if a != b}
    assert expected <= seen, sorted(expected - seen)

    events = []
    t = 100.0
    for seq, target in enumerate(sequence[:4]):
        events.append({"event": TRIGGER_EVENT, "time": t, "fields": {"sequence": str(seq), "target": target}})
        events.append({"event": COMMITTED_EVENT, "time": t + 0.01 + seq / 1000.0, "fields": {"tab": target}})
        t += 0.2
    measurements, pairs = pair_measurements(events)
    assert len(pairs) == 4 and len(measurements) == 3
    assert measurements[0]["source"] == sequence[0]
    assert measurements[0]["target"] == sequence[1]
    assert abs(measurements[0]["milliseconds"] - 11.0) < 0.01
    result = aggregate(measurements)
    assert result["overall"]["n"] == 3 and result["pair_count"] == 3
    return ["sequence-coverage", "distinct-neighbours", "pairing", "aggregate"]


def write_target(root, target):
    path = os.path.join(root, TARGET_FILE)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        handle.write(target + "\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)


def commit_count(events, target=None):
    return sum(
        1 for event in events
        if event.get("event") == COMMITTED_EVENT
        and (target is None or event.get("fields", {}).get("tab") == target)
    )


def merge_augmented(log_path):
    """Fold synthetic stall commits back into the real event stream, ordered by time."""
    real = read_events(log_path)
    augmented = read_events(log_path.replace(".events.jsonl", ".augmented.jsonl"))
    synthetic = [e for e in augmented if e.get("fields", {}).get("syntheticStall") == "1"]
    merged = sorted(real + synthetic, key=lambda e: e.get("time", 0))
    with open(log_path, "w", encoding="utf-8") as handle:
        for event in merged:
            handle.write(json.dumps(event) + "\n")


def drive(base, root, repetitions, settle, poster):
    log_path = base + ".events.jsonl"
    sequence = target_sequence(TABS, repetitions)
    posts = 0
    for index, target in enumerate(sequence):
        before = commit_count(read_events(log_path), target)
        write_target(root, target)
        subprocess.run([poster, NOTIFY_NAME], check=True)
        posts += 1
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            events = read_events(log_path)
            if commit_count(events, target) > before:
                break
            time.sleep(0.015)
        else:
            # A commit that never arrives is itself the measurement: the page
            # stalled past the harness ceiling. Record it as a synthetic commit
            # at the ceiling so the pair shows up in the report instead of
            # killing the whole run, then keep driving.
            stall_file = base + ".stalls.jsonl"
            with open(stall_file, "a", encoding="utf-8") as handle:
                handle.write(json.dumps({"sequence": index, "target": target, "ceiling_ms": 3000.0}) + "\n")
            synthetic = {
                "event": COMMITTED_EVENT,
                "time": time.time(),
                "fields": {"tab": target, "syntheticStall": "1"},
            }
            events = read_events(log_path)
            events.append(synthetic)
            with open(base + ".augmented.jsonl", "w", encoding="utf-8") as handle:
                for event in events:
                    handle.write(json.dumps(event) + "\n")
        time.sleep(settle)
    return posts, len(sequence)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("base", nargs="?", help="validation-log base used by the running isolated app")
    parser.add_argument("--review-root", help="isolated review root passed to the app")
    parser.add_argument("--repetitions", type=int, default=3, help="matrix repetitions (default 3)")
    parser.add_argument("--settle", type=float, default=0.04, help="seconds to settle after each commit")
    parser.add_argument("--poster", required=False, help="compiled probe-open-latency-post helper")
    parser.add_argument("--parse-only", action="store_true")
    parser.add_argument("--self-test", action="store_true")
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
        parser.error("base is required unless --self-test is used")
    log_path = args.base + ".events.jsonl"
    if not os.path.exists(log_path):
        parser.error(f"missing validation event log: {log_path}")
    if not args.parse_only:
        if not args.review_root or not os.path.isdir(args.review_root):
            parser.error("--review-root must name the app's isolated review directory")
        if not args.poster or not os.path.isfile(args.poster):
            parser.error("--poster must name the compiled Darwin notification helper")
        posts, steps = drive(args.base, args.review_root, max(1, args.repetitions), max(0, args.settle), args.poster)
    else:
        posts, steps = 0, 0
    # The utility write queue is serial but asynchronous; give the final commit
    # a short grace before parsing. When the harness recorded a stall, the
    # augmented log carries the synthetic commit in sequence order.
    time.sleep(0.2)
    if os.path.exists(args.base + ".augmented.jsonl"):
        merge_augmented(log_path)
    events = read_events(log_path)
    measurements, raw_pairs = pair_measurements(events)
    result = aggregate(measurements)
    result.update({
        "generated": datetime.now().astimezone().isoformat(timespec="seconds"),
        "label": os.path.basename(args.base),
        "posts": posts,
        "requested_steps": steps,
        "trigger_count": sum(1 for e in events if e.get("event") == TRIGGER_EVENT),
        "commit_count": commit_count(events),
        "raw_pair_count": len(raw_pairs),
        "mismatched_commits": sum(1 for p in raw_pairs if p.get("mismatched")),
        "tabs": TABS,
        "scope": "Latency is inside the isolated app, from receiving the scripted page notification to the first committed frame after the tab change. Window-server compositing and real input-device latency are not included.",
    })
    output = args.base + ".page-switch.json"
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=2, sort_keys=True)
        handle.write("\n")
    print(json.dumps({"output": output, "overall": result["overall"], "pair_count": result["pair_count"], "mismatched": result["mismatched_commits"]}, indent=2))
    return 0 if result["overall"].get("n") and result["pair_count"] == len(TABS) * (len(TABS) - 1) else 1


if __name__ == "__main__":
    raise SystemExit(main())
