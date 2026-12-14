#!/usr/bin/env python3
"""Reduce Swift compiler diagnostics to unique file/line/message rows.

Batch compilation repeats one diagnostic once for every compilation unit that
sees the same file.  This script keeps both the raw count (useful for cost)
and the deduplicated count (the actionable ratchet), normalizing absolute
paths inside the repository back to relative paths.

Usage:
    scripts/strict-diagnostics.py LOG [LOG ...] [--json OUT] [--markdown OUT]
    scripts/strict-diagnostics.py --self-test
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from dataclasses import asdict, dataclass
from pathlib import Path

DIAGNOSTIC_RE = re.compile(
    r"^(?P<file>.+?\.swift):(?P<line>\d+):(?P<column>\d+):\s+"
    r"(?P<kind>warning|error):\s+(?P<message>.*?)\s*(?:\[-W[^\]]+\])?$"
)


@dataclass(frozen=True)
class Diagnostic:
    file: str
    line: int
    column: int | None
    kind: str
    message: str
    category: str

    @property
    def key(self) -> tuple[str, int, str]:
        return (self.file, self.line, self.message)


def normalize_file(path: str, root: Path) -> str:
    try:
        p = Path(path)
        if p.is_absolute():
            return str(p.resolve().relative_to(root.resolve()))
    except (OSError, ValueError):
        pass
    return path


def category_for(message: str) -> str:
    lower = message.lower()
    if "deinit" in lower and ("nonisolated" in lower or "isolated" in lower):
        return "nonisolated deinit"
    if "@unchecked sendable" in lower or "unchecked sendable" in lower:
        return "unchecked Sendable"
    if "global mutable variable" in lower or "shared mutable state" in lower or "mutable global" in lower:
        return "global mutable state"
    if "capture" in lower or "closure" in lower or "completion" in lower or "executor" in lower:
        return "cross-executor capture"
    if "non-sendable" in lower or "sendable" in lower and ("cross" in lower or "sending" in lower or "passing" in lower):
        return "non-Sendable crossing"
    if "sendable" in lower:
        return "non-Sendable crossing"
    return "other"


def parse_lines(lines: list[str], root: Path) -> tuple[int, list[Diagnostic]]:
    raw = 0
    diagnostics: list[Diagnostic] = []
    for line in lines:
        match = DIAGNOSTIC_RE.match(line.rstrip("\n"))
        if not match:
            continue
        raw += 1
        message = match.group("message").strip()
        column_text = match.group("column")
        diagnostics.append(
            Diagnostic(
                file=normalize_file(match.group("file"), root),
                line=int(match.group("line")),
                column=int(column_text),
                kind=match.group("kind"),
                message=message,
                category=category_for(message),
            )
        )
    return raw, diagnostics


def unique_rows(diagnostics: list[Diagnostic]) -> list[Diagnostic]:
    seen: set[tuple[str, int, str]] = set()
    rows: list[Diagnostic] = []
    for diagnostic in diagnostics:
        if diagnostic.key in seen:
            continue
        seen.add(diagnostic.key)
        rows.append(diagnostic)
    rows.sort(key=lambda d: (d.file, d.line, d.message))
    return rows


def summarize(raw: int, rows: list[Diagnostic]) -> dict[str, object]:
    by_category: dict[str, int] = {}
    by_file: dict[str, int] = {}
    for row in rows:
        by_category[row.category] = by_category.get(row.category, 0) + 1
        by_file[row.file] = by_file.get(row.file, 0) + 1
    return {
        "rawDiagnostics": raw,
        "uniqueDiagnostics": len(rows),
        "byCategory": dict(sorted(by_category.items())),
        "byFile": dict(sorted(by_file.items())),
        "diagnostics": [asdict(row) | {"key": list(row.key)} for row in rows],
    }


def markdown(summary: dict[str, object]) -> str:
    lines = [
        "| File | Line | Kind | Category | Message |",
        "|---|---:|---|---|---|",
    ]
    for row in summary["diagnostics"]:  # type: ignore[index]
        message = str(row["message"]).replace("|", "\\|")
        lines.append(f"| `{row['file']}` | {row['line']} | {row['kind']} | {row['category']} | {message} |")
    return "\n".join(lines) + "\n"


def self_test() -> int:
    fixture = """
/tmp/repo/Sources/A.swift:10:7: warning: capture of 'self' with non-Sendable type in a `@Sendable` closure
/tmp/repo/Sources/A.swift:10:7: warning: capture of 'self' with non-Sendable type in a `@Sendable` closure
/tmp/repo/Sources/A.swift:11:1: error: global mutable variable 'x' is not concurrency-safe
/tmp/repo/Sources/B.swift:20: warning: not a diagnostic because the column is missing in this malformed sample
not a diagnostic
""".splitlines()
    with tempfile.TemporaryDirectory(prefix="strict-diagnostics-selftest-") as tmp:
        root = Path("/tmp/repo")
        raw, diagnostics = parse_lines(fixture, root)
        rows = unique_rows(diagnostics)
        assert raw == 3, raw
        assert len(rows) == 2, rows
        assert rows[0].file == "Sources/A.swift", rows[0]
        assert rows[0].category == "cross-executor capture", rows[0].category
        assert rows[1].category == "global mutable state", rows[1].category
        out = summarize(raw, rows)
        assert out["rawDiagnostics"] == 3
        assert out["uniqueDiagnostics"] == 2
        assert "| `Sources/A.swift` | 10 |" in markdown(out)
    print("strict-diagnostics self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="*", type=Path)
    parser.add_argument("--json", type=Path, help="write the full machine-readable summary")
    parser.add_argument("--markdown", type=Path, help="write unique rows as a Markdown table")
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    if not args.logs:
        parser.error("at least one compiler log is required")
    lines: list[str] = []
    for log in args.logs:
        lines.extend(log.read_text(errors="replace").splitlines())
    raw, diagnostics = parse_lines(lines, args.root)
    rows = unique_rows(diagnostics)
    result = summarize(raw, rows)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(result, indent=2) + "\n")
    if args.markdown:
        args.markdown.parent.mkdir(parents=True, exist_ok=True)
        args.markdown.write_text(markdown(result))
    print(f"raw diagnostics: {raw}")
    print(f"unique file/line/message diagnostics: {len(rows)}")
    for category, count in result["byCategory"].items():  # type: ignore[union-attr]
        print(f"  {category}: {count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
