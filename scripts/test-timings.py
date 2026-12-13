#!/usr/bin/env python3
"""Parse XCTest console logs into per-test and per-suite timing CSVs.

Usage:
  scripts/test-timings.py LOG [LOG ...] --tests-out tests.csv --suites-out suites.csv
  scripts/test-timings.py --self-test

The parser intentionally reads the plain console format emitted by XCTest.  Suite
summary durations are on the indented `Executed ... in wall (total) seconds` line
that follows a suite's pass/fail line; the wall-clock field is the first one.
"""

from __future__ import annotations

import argparse
import csv
import re
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, TextIO

CASE_RE = re.compile(
    r"^Test Case '-\[(?P<module>\S+)\.(?P<suite>\S+)\s+(?P<test>[^\]]+)\]' "
    r"(?P<status>passed|failed|skipped) \((?P<duration>[0-9]+(?:\.[0-9]+)?) seconds\)\."
)
SUITE_END_RE = re.compile(r"^Test Suite '(?P<suite>.+)' (?P<status>passed|failed) at ")
EXECUTED_RE = re.compile(
    r"^\s+Executed (?P<count>\d+) tests?, with (?P<failures>\d+) failures? "
    r"\((?P<unexpected>\d+) unexpected\) in (?P<wall>[0-9]+(?:\.[0-9]+)?) "
    r"\((?P<total>[0-9]+(?:\.[0-9]+)?)\) seconds"
)
SKIPPED_RE = re.compile(r"^Test Case '.+' skipped \([0-9.]+ seconds\)\.")


@dataclass(frozen=True)
class TestTiming:
    source: str
    suite: str
    test: str
    status: str
    duration_seconds: float


@dataclass(frozen=True)
class SuiteTiming:
    source: str
    suite: str
    status: str
    test_count: int
    failure_count: int
    wall_seconds: float
    total_seconds: float


def parse_log(text: str, source: str) -> tuple[list[TestTiming], list[SuiteTiming]]:
    tests: list[TestTiming] = []
    suites: list[SuiteTiming] = []
    pending_suite: tuple[str, str] | None = None

    for line in text.splitlines():
        case = CASE_RE.match(line)
        if case:
            tests.append(
                TestTiming(
                    source=source,
                    suite=case.group("suite"),
                    test=case.group("test"),
                    status=case.group("status"),
                    duration_seconds=float(case.group("duration")),
                )
            )
            continue

        ended = SUITE_END_RE.match(line)
        if ended:
            pending_suite = (ended.group("suite"), ended.group("status"))
            continue

        executed = EXECUTED_RE.match(line)
        if executed and pending_suite is not None:
            suite_name, status = pending_suite
            suites.append(
                SuiteTiming(
                    source=source,
                    suite=suite_name,
                    status=status,
                    test_count=int(executed.group("count")),
                    failure_count=int(executed.group("failures")),
                    wall_seconds=float(executed.group("wall")),
                    total_seconds=float(executed.group("total")),
                )
            )
            pending_suite = None

    return tests, suites


def parse_files(paths: Iterable[Path]) -> tuple[list[TestTiming], list[SuiteTiming]]:
    all_tests: list[TestTiming] = []
    all_suites: list[SuiteTiming] = []
    for path in paths:
        tests, suites = parse_log(path.read_text(errors="replace"), path.name)
        all_tests.extend(tests)
        all_suites.extend(suites)
    return all_tests, all_suites


def write_tests(rows: list[TestTiming], out: TextIO) -> None:
    writer = csv.writer(out)
    writer.writerow(["source", "suite", "test", "status", "duration_seconds"])
    for row in rows:
        writer.writerow([row.source, row.suite, row.test, row.status, f"{row.duration_seconds:.3f}"])


def write_suites(rows: list[SuiteTiming], out: TextIO) -> None:
    writer = csv.writer(out)
    writer.writerow(["source", "suite", "status", "test_count", "failure_count", "wall_seconds", "total_seconds"])
    for row in rows:
        writer.writerow(
            [
                row.source,
                row.suite,
                row.status,
                row.test_count,
                row.failure_count,
                f"{row.wall_seconds:.3f}",
                f"{row.total_seconds:.3f}",
            ]
        )


FIXTURE_LOG = """Test Suite 'Selected tests' started at 2026-12-13 05:00:00.000.
Test Suite 'DroppyAppPackageTests.xctest' started at 2026-12-13 05:00:00.001.
Test Suite 'SampleTests' started at 2026-12-13 05:00:00.002.
Test Case '-[DroppyAppTests.SampleTests testFast]' started.
Test Case '-[DroppyAppTests.SampleTests testFast]' passed (0.012 seconds).
Test Case '-[DroppyAppTests.SampleTests testSkip]' started.
Test Case '-[DroppyAppTests.SampleTests testSkip]' skipped (0.001 seconds).
Test Suite 'SampleTests' passed at 2026-12-13 05:00:00.020.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.013 (0.014) seconds
Test Suite 'DroppyAppPackageTests.xctest' passed at 2026-12-13 05:00:00.021.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.013 (0.015) seconds
Test Suite 'Selected tests' passed at 2026-12-13 05:00:00.022.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.013 (0.016) seconds
"""


def self_test() -> int:
    tests, suites = parse_log(FIXTURE_LOG, "fixture.log")
    assert len(tests) == 2, tests
    assert tests[0].suite == "SampleTests"
    assert tests[0].test == "testFast"
    assert tests[0].duration_seconds == 0.012
    assert tests[1].status == "skipped"
    assert len(suites) == 3, suites
    assert suites[0].suite == "SampleTests"
    assert suites[0].wall_seconds == 0.013
    assert suites[0].total_seconds == 0.014
    assert suites[-1].suite == "Selected tests"

    with tempfile.TemporaryDirectory(prefix="droppy-test-timings-selftest-") as tmp:
        log = Path(tmp) / "fixture.log"
        tests_out = Path(tmp) / "tests.csv"
        suites_out = Path(tmp) / "suites.csv"
        log.write_text(FIXTURE_LOG)
        parsed_tests, parsed_suites = parse_files([log])
        assert parsed_tests == tests
        assert parsed_suites == suites
        with tests_out.open("w", newline="") as fh:
            write_tests(parsed_tests, fh)
        with suites_out.open("w", newline="") as fh:
            write_suites(parsed_suites, fh)
        assert "SampleTests,testFast,passed,0.012" in tests_out.read_text()
        assert "SampleTests,passed,2,0,0.013,0.014" in suites_out.read_text()

    print("test-timings self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="*", type=Path)
    parser.add_argument("--tests-out", type=Path)
    parser.add_argument("--suites-out", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
    if not args.logs:
        parser.error("at least one XCTest log is required unless --self-test is used")

    tests, suites = parse_files(args.logs)
    if args.tests_out:
        with args.tests_out.open("w", newline="") as fh:
            write_tests(tests, fh)
    else:
        write_tests(sys.stdout)
    if args.suites_out:
        with args.suites_out.open("w", newline="") as fh:
            write_suites(suites, fh)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
