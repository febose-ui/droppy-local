#!/usr/bin/env python3
"""Turn `xcrun llvm-cov export` JSON into a committed per-file coverage table.

The report is intentionally simple and reproducible: one row per Swift source
file, sorted by least-covered production logic first. It is a reporting tool,
not a coverage ratchet; R1 uses it to choose behaviour tests honestly.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path


def rows_from_export(data: dict, root: Path) -> list[dict]:
    rows: dict[str, dict] = {}
    for datum in data.get("data", []):
        for file_row in datum.get("files", []):
            filename = file_row.get("filename", "")
            if not filename.endswith(".swift") or "/.build/" in filename:
                continue
            try:
                rel = str(Path(filename).resolve().relative_to(root.resolve()))
            except (ValueError, OSError):
                rel = filename
            summary = file_row.get("summary", {}).get("lines", {})
            count = int(summary.get("count", 0) or 0)
            covered = int(summary.get("covered", 0) or 0)
            if rel in rows:
                rows[rel]["count"] += count
                rows[rel]["covered"] += covered
            else:
                rows[rel] = {"file": rel, "count": count, "covered": covered}
    out = list(rows.values())
    for row in out:
        row["percent"] = 100.0 * row["covered"] / row["count"] if row["count"] else 100.0
    out.sort(key=lambda row: (row["percent"], -row["count"], row["file"]))
    return out


def markdown(rows: list[dict]) -> str:
    modules: dict[str, dict] = {}
    for row in rows:
        parts = row["file"].split("/")
        module = parts[1] if len(parts) > 1 and parts[0] == "Sources" else parts[0]
        bucket = modules.setdefault(module, {"count": 0, "covered": 0})
        bucket["count"] += row["count"]
        bucket["covered"] += row["covered"]
    lines = [
        "# Line coverage",
        "",
        "Generated from `swift test --enable-code-coverage` plus `xcrun llvm-cov export` and `scripts/coverage-summary.py`.",
        "",
        "## Per-module summary",
        "",
        "| Module | Covered lines | Total lines | Coverage |",
        "|---|---:|---:|---:|",
    ]
    for module, bucket in sorted(modules.items()):
        percent = 100.0 * bucket["covered"] / bucket["count"] if bucket["count"] else 100.0
        lines.append(f"| `{module}` | {bucket['covered']} | {bucket['count']} | {percent:.2f}% |")
    lines += [
        "",
        "## Per-file table",
        "",
        "| File | Covered lines | Total lines | Coverage |",
        "|---|---:|---:|---:|",
    ]
    for row in rows:
        lines.append(f"| `{row['file']}` | {row['covered']} | {row['count']} | {row['percent']:.2f}% |")
    lines.append("")
    return "\n".join(lines)


def self_test() -> int:
    fixture = {
        "data": [{"files": [
            {"filename": str(Path.cwd() / "Sources/DroppyApp/A.swift"),
             "summary": {"lines": {"count": 10, "covered": 7}}},
            {"filename": str(Path.cwd() / "Sources/DroppyApp/B.swift"),
             "summary": {"lines": {"count": 4, "covered": 4}}},
        ]}]
    }
    rows = rows_from_export(fixture, Path.cwd())
    assert [row["file"] for row in rows] == ["Sources/DroppyApp/A.swift", "Sources/DroppyApp/B.swift"], rows
    assert rows[0]["percent"] == 70.0
    assert "| `Sources/DroppyApp/A.swift` | 7 | 10 | 70.00% |" in markdown(rows)
    print("coverage-summary self-test: PASS")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export_json", nargs="?", type=Path)
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--out", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.export_json is None:
        parser.error("export_json is required unless --self-test is used")
    rows = rows_from_export(json.loads(args.export_json.read_text()), args.root)
    report = markdown(rows)
    if args.out:
        args.out.write_text(report)
    else:
        print(report, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
