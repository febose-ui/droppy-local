#!/usr/bin/env python3
"""Inventory concurrency, crash-risk and file-size patterns in Swift sources.

The scan is lexical but comment/string aware for code constructs.  It is meant
as a reproducible baseline and ratchet input, not as proof that every hit is a
defect; R-phase tables classify the hits individually.

Usage:
    scripts/code-inventory.py [--root Sources/DroppyApp] [--json OUT] [--csv OUT]
    scripts/code-inventory.py --self-test
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import tempfile
from pathlib import Path

PATTERNS: dict[str, re.Pattern[str]] = {
    "task_detached": re.compile(r"\bTask\.detached\b"),
    "task_brace": re.compile(r"(?<![\w.])Task\s*(?:\([^)]*\)\s*)?\{"),
    "main_asyncAfter": re.compile(r"\bDispatchQueue\.main\.asyncAfter\b"),
    "notification_addObserver": re.compile(r"\bNotificationCenter\.default\.addObserver\b"),
    "unchecked_sendable": re.compile(r"@unchecked\s+Sendable"),
    "try_bang": re.compile(r"\btry!"),
    "timer_type": re.compile(r"\bTimer\b"),
    "dispatch_source": re.compile(r"\bDispatchSource\b"),
}


def blank_comments(text: str) -> str:
    """Blank comments while preserving strings and newline positions."""
    out = list(text)
    i = 0
    state = "code"
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if state == "code":
            if ch == "/" and nxt == "/":
                out[i] = out[i + 1] = " "
                i += 2
                state = "line"
                continue
            if ch == "/" and nxt == "*":
                out[i] = out[i + 1] = " "
                i += 2
                state = "block"
                continue
        elif state == "line":
            if ch == "\n":
                state = "code"
            else:
                out[i] = " "
        elif state == "block":
            if ch == "*" and nxt == "/":
                out[i] = out[i + 1] = " "
                i += 2
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        i += 1
    return "".join(out)


def scan_file(path: Path) -> list[dict[str, object]]:
    original = path.read_text(errors="replace")
    code_lines = blank_comments(original).splitlines()
    original_lines = original.splitlines()
    hits: list[dict[str, object]] = []
    for line_number, code in enumerate(code_lines, 1):
        for name, pattern in PATTERNS.items():
            if pattern.search(code):
                hits.append({
                    "kind": name,
                    "file": str(path),
                    "line": line_number,
                    "text": original_lines[line_number - 1].strip() if line_number <= len(original_lines) else "",
                })
    return hits


def scan(root: Path) -> dict[str, object]:
    hits: list[dict[str, object]] = []
    files: list[dict[str, object]] = []
    for path in sorted(root.rglob("*.swift")):
        text = path.read_text(errors="replace")
        lines = len(text.splitlines())
        files.append({"file": str(path), "lines": lines})
        hits.extend(scan_file(path))
    counts = {name: 0 for name in PATTERNS}
    by_file: dict[str, dict[str, int]] = {}
    for hit in hits:
        kind = str(hit["kind"])
        file = str(hit["file"])
        counts[kind] += 1
        by_file.setdefault(file, {})[kind] = by_file.setdefault(file, {}).get(kind, 0) + 1
    return {
        "root": str(root),
        "counts": counts,
        "files450Plus": [row for row in files if int(row["lines"]) >= 450],
        "files350To449": [row for row in files if 350 <= int(row["lines"]) < 450],
        "hits": hits,
    }


def print_summary(result: dict[str, object]) -> None:
    print("code inventory")
    for name, count in sorted(result["counts"].items()):  # type: ignore[union-attr]
        print(f"  {name}: {count}")
    print(f"  files 450+ lines: {len(result['files450Plus'])}")
    print(f"  files 350-449 lines: {len(result['files350To449'])}")


def self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="code-inventory-selftest-") as tmp:
        root = Path(tmp)
        (root / "Sample.swift").write_text('''// Task.detached in a comment
let text = "Task { still scanned because strings are code lexically, but comments are not }"
final class X: @unchecked Sendable {
  func f() {
    Task.detached { print("x") }
    Task { print("x") }
    DispatchQueue.main.asyncAfter(deadline: .now()) {}
    NotificationCenter.default.addObserver(self, selector: #selector(f), name: nil, object: nil)
    let r = try! NSRegularExpression(pattern: "x")
    var t: Timer?
    var s: DispatchSource?
  }
}
''')
        result = scan(root)
        counts = result["counts"]
        assert counts["task_detached"] == 1, counts
        assert counts["task_brace"] == 2, counts
        assert counts["main_asyncAfter"] == 1, counts
        assert counts["notification_addObserver"] == 1, counts
        assert counts["unchecked_sendable"] == 1, counts
        assert counts["try_bang"] == 1, counts
        assert counts["timer_type"] == 1, counts
        assert counts["dispatch_source"] == 1, counts
    print("code-inventory self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("Sources/DroppyApp"))
    parser.add_argument("--json", type=Path)
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    result = scan(args.root)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(result, indent=2) + "\n")
    if args.csv:
        args.csv.parent.mkdir(parents=True, exist_ok=True)
        with args.csv.open("w", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=["kind", "file", "line", "text"])
            writer.writeheader()
            writer.writerows(result["hits"])  # type: ignore[arg-type]
    print_summary(result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
