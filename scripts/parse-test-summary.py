#!/usr/bin/env python3
"""Extract the whole-suite XCTest summary from a noisy swift test log.

`swift test` prints one `Executed …` line per suite and may end with output
from the newer Swift Testing runner.  Picking the last line is therefore wrong;
the whole-suite XCTest row is the row with the largest test count.  The output
is one tab-separated row: tests, skips, failures, seconds, original summary.

Usage:
    scripts/parse-test-summary.py LOG
    scripts/parse-test-summary.py --self-test
"""
from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path

SUMMARY_RE = re.compile(
    r"Executed\s+(?P<tests>\d+)\s+tests?,\s+with\s+"
    r"(?:(?P<skips>\d+)\s+tests?\s+skipped\s+and\s+)?"
    r"(?P<failures>\d+)\s+failures?\s+(?:\([^)]*\)\s+)?in\s+"
    r"(?P<seconds>[0-9]+(?:\.[0-9]+)?)"
)


def parse(text: str) -> dict[str, object]:
    matches: list[tuple[int, str, re.Match[str]]] = []
    for index, line in enumerate(text.splitlines()):
        match = SUMMARY_RE.search(line)
        if match:
            matches.append((index, line.strip(), match))
    if not matches:
        raise ValueError("no XCTest Executed summary found")
    index, line, match = max(matches, key=lambda row: (int(row[2].group("tests")), row[0]))
    return {
        "tests": int(match.group("tests")),
        "skips": int(match.group("skips") or 0),
        "failures": int(match.group("failures")),
        "seconds": float(match.group("seconds")),
        "summary": line,
        "line": index + 1,
    }


def self_test() -> int:
    fixture = """Test Suite 'Tiny' passed
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'All tests' failed
\t Executed 1507 tests, with 11 tests skipped and 1 failure (0 unexpected) in 256.457 (256.580) seconds
◇ Test run started.
✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.
"""
    row = parse(fixture)
    assert row["tests"] == 1507, row
    assert row["skips"] == 11, row
    assert row["failures"] == 1, row
    assert row["seconds"] == 256.457, row
    assert row["summary"].startswith("Executed 1507 tests"), row
    no_skip = parse("\t Executed 21 tests, with 0 failures (0 unexpected) in 0.508 seconds\n")
    assert no_skip["skips"] == 0, no_skip
    print("parse-test-summary self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", nargs="?", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    if not args.log:
        parser.error("LOG is required")
    try:
        row = parse(args.log.read_text(errors="replace"))
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 1
    print(f"{row['tests']}\t{row['skips']}\t{row['failures']}\t{row['seconds']:.3f}\t{row['summary']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
