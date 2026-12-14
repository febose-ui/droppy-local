#!/usr/bin/env python3
"""Inventory literal design values in Settings and Design Swift sources.

The scan is intentionally source-based and deterministic: it strips comments
without moving line numbers, scans files in sorted order, and prints both counts
and the exact file:line evidence for each match. A line is counted once per
category even when it carries two values, because the file:line list is the
actionable ratchet unit. It is an inventory tool, not a judgement that every
match is a defect; token definitions and review fixtures are reported in their
own scopes so the lane can enforce a narrower ratchet.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

SETTINGS_DIR = Path("Sources/DroppyApp/Views/Settings")
SETTINGS_WINDOW = Path("Sources/DroppyApp/Windows/SettingsWindow.swift")
DESIGN_DIR = Path("Sources/DroppyApp/Design")
DESIGN_EXCLUDED_PREFIXES = ("SnapshotRenderer",)
DESIGN_EXCLUDED_NAMES = {
    "SnapshotA11yOverrides.swift",
    "IslandMotion.swift",
    "ListMotion.swift",
    "ImageDownsampler.swift",
}

PATTERNS: dict[str, re.Pattern[str]] = {
    # The lane baseline counts direct system-size calls, including symbol sizing
    # and expressions such as 26 * scale. Literalness is refined by the ratchet;
    # this inventory must reproduce the measured 49 Settings calls first.
    "font_system_size": re.compile(r"(?:\.font\(\s*\.system\(\s*size\s*:|Font\.system\(\s*size\s*:)"),
    "corner_radius_literal": re.compile(r"(?:cornerRadius\s*:\s*|\.cornerRadius\(\s*)\d+(?:\.\d+)?"),
    "opacity_literal": re.compile(r"\.opacity\(\s*0?\.\d+"),
    "color_hex_literal": re.compile(r"Color\(hex\s*:\s*(?:\"#?[0-9A-Fa-f]{6,8}\"|0x[0-9A-Fa-f]{6,8})"),
    "color_component_literal": re.compile(r"Color\(\s*(?:\.sRGB\s*,\s*)?(?:red\s*:|white\s*:)"),
    "color_opacity_literal": re.compile(r"(?:(?:Color\.)?(?:white|black))\.opacity\(\s*0?\.\d+"),
    "animation_modifier": re.compile(r"\.animation\s*\("),
    "with_animation_call": re.compile(r"\bwithAnimation\s*\("),
    "transition_modifier": re.compile(r"\.transition\s*\("),
    "symbol_effect": re.compile(r"\.symbolEffect\s*\("),
}

ANIMATION_KEYS = ["animation_modifier", "with_animation_call", "transition_modifier", "symbol_effect"]
COLOR_KEYS = ["color_hex_literal", "color_component_literal", "color_opacity_literal"]


@dataclass(frozen=True)
class Hit:
    scope: str
    category: str
    path: str
    line: int
    text: str


def strip_swift_comments(source: str) -> str:
    """Blank line and block comments while preserving byte line positions.

    This is not a full Swift lexer; it deliberately keeps string contents intact
    because Swift interpolation can contain real expressions. Nested block
    comments are handled. Newlines inside comments remain newlines.
    """
    out = list(source)
    i = 0
    block_depth = 0
    in_string = False
    multiline_string = False
    while i < len(source):
        if block_depth:
            if source.startswith("/*", i):
                block_depth += 1
                out[i] = " "
                out[i + 1] = " "
                i += 2
                continue
            if source.startswith("*/", i):
                block_depth -= 1
                out[i] = " "
                out[i + 1] = " "
                i += 2
                continue
            if source[i] != "\n":
                out[i] = " "
            i += 1
            continue
        if in_string:
            if multiline_string and source.startswith('\"\"\"', i):
                in_string = False
                multiline_string = False
                i += 3
                continue
            if not multiline_string and source[i] == '"' and (i == 0 or source[i - 1] != "\\"):
                in_string = False
            i += 1
            continue
        if source.startswith('\"\"\"', i):
            in_string = True
            multiline_string = True
            i += 3
            continue
        if source[i] == '"':
            in_string = True
            i += 1
            continue
        if source.startswith("//", i):
            end = source.find("\n", i)
            if end == -1:
                end = len(source)
            for j in range(i, end):
                out[j] = " "
            i = end
            continue
        if source.startswith("/*", i):
            block_depth = 1
            out[i] = " "
            out[i + 1] = " "
            i += 2
            continue
        i += 1
    return "".join(out)


def design_is_excluded(path: Path) -> bool:
    return path.name in DESIGN_EXCLUDED_NAMES or any(path.name.startswith(prefix) for prefix in DESIGN_EXCLUDED_PREFIXES)


def source_files(root: Path) -> dict[str, list[Path]]:
    scopes: dict[str, list[Path]] = {"settings": [], "design-owned": [], "design-excluded": []}
    settings_dir = root / SETTINGS_DIR
    if settings_dir.is_dir():
        scopes["settings"].extend(sorted(settings_dir.glob("*.swift")))
    settings_window = root / SETTINGS_WINDOW
    if settings_window.is_file():
        scopes["settings"].append(settings_window)
    design_dir = root / DESIGN_DIR
    if design_dir.is_dir():
        for path in sorted(design_dir.glob("*.swift")):
            scopes["design-excluded" if design_is_excluded(path) else "design-owned"].append(path)
    return scopes


def scan_file(root: Path, scope: str, path: Path) -> list[Hit]:
    source = path.read_text(encoding="utf-8")
    stripped = strip_swift_comments(source)
    lines = stripped.splitlines()
    original_lines = source.splitlines()
    hits: list[Hit] = []
    rel = path.relative_to(root).as_posix()
    for line_number, line in enumerate(lines, start=1):
        for category, pattern in PATTERNS.items():
            if not pattern.search(line):
                continue
            text = original_lines[line_number - 1].strip() if line_number <= len(original_lines) else line.strip()
            hits.append(Hit(scope, category, rel, line_number, text))
    return hits


def scan(root: Path) -> list[Hit]:
    hits: list[Hit] = []
    for scope, files in source_files(root).items():
        for path in files:
            hits.extend(scan_file(root, scope, path))
    return hits


def counts_by_scope_and_category(hits: list[Hit]) -> dict[str, dict[str, int]]:
    result: dict[str, dict[str, int]] = {}
    for hit in hits:
        result.setdefault(hit.scope, {})[hit.category] = result.setdefault(hit.scope, {}).get(hit.category, 0) + 1
    return result


def aggregate_counts_for_hits(hits: list[Hit], category_counts: dict[str, int]) -> dict[str, int]:
    def union_count(keys: list[str]) -> int:
        return len({(hit.path, hit.line) for hit in hits if hit.category in keys})

    return {
        "font_system_size": category_counts.get("font_system_size", 0),
        "corner_radius_literal": category_counts.get("corner_radius_literal", 0),
        "opacity_literal": category_counts.get("opacity_literal", 0),
        "hardcoded_color_total": union_count(COLOR_KEYS),
        "animation_call_total": union_count(ANIMATION_KEYS),
    }


def print_summary(hits: list[Hit]) -> None:
    counts = counts_by_scope_and_category(hits)
    for scope in ("settings", "design-owned", "design-excluded"):
        scope_counts = counts.get(scope, {})
        scope_hits = [hit for hit in hits if hit.scope == scope]
        aggregate = aggregate_counts_for_hits(scope_hits, scope_counts)
        print(f"[{scope}]")
        for key in ("font_system_size", "corner_radius_literal", "opacity_literal", "hardcoded_color_total", "animation_call_total"):
            print(f"{key}: {aggregate[key]}")
        detail_keys = [key for key in PATTERNS if scope_counts.get(key)]
        for key in detail_keys:
            print(f"  {key}: {scope_counts[key]}")
        print()


def print_full(hits: list[Hit]) -> None:
    print_summary(hits)
    for hit in sorted(hits, key=lambda h: (h.scope, h.category, h.path, h.line, h.text)):
        print(f"{hit.scope}/{hit.category}: {hit.path}:{hit.line}: {hit.text}")


def self_test() -> int:
    fixture = '''// .font(.system(size: 99)) in a comment must not count
/* cornerRadius: 99 in a block comment must not count */
struct Fixture {
    let a = Text("x").font(.system(size: 12))
    let b = RoundedRectangle(cornerRadius: 7, style: .continuous)
    let c = Color(hex: "#112233").opacity(0.42)
    let d = Color(.sRGB, red: 1, green: 0, blue: 0)
    let e = Color.white.opacity(0.2)
    let e2 = EmptyView().foregroundStyle(.white.opacity(0.9)).background(.white.opacity(0.12))
    func f() {
        withAnimation(.easeOut) {}
    }
    let g = EmptyView().animation(.default, value: 1).transition(.opacity)
}
'''
    with tempfile.TemporaryDirectory(prefix="settings-literal-scan-selftest-") as tmp:
        root = Path(tmp)
        target = root / SETTINGS_DIR
        target.mkdir(parents=True)
        (target / "Fixture.swift").write_text(fixture, encoding="utf-8")
        hits = scan(root)
    counts = counts_by_scope_and_category(hits).get("settings", {})
    expected = {
        "font_system_size": 1,
        "corner_radius_literal": 1,
        "opacity_literal": 3,
        "color_hex_literal": 1,
        "color_component_literal": 1,
        "color_opacity_literal": 2,
        "animation_modifier": 1,
        "with_animation_call": 1,
        "transition_modifier": 1,
    }
    failures = [f"{key}: got {counts.get(key, 0)}, want {want}" for key, want in expected.items() if counts.get(key, 0) != want]
    if failures:
        print("settings-literal-scan self-test: FAIL", file=sys.stderr)
        for failure in failures:
            print(f"  {failure}", file=sys.stderr)
        return 1
    print("settings-literal-scan self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="scan Settings/Design Swift sources for literal design values")
    parser.add_argument("--root", default=".", help="repository root (default: current directory)")
    parser.add_argument("--format", choices=("full", "summary", "json"), default="full")
    parser.add_argument("--self-test", action="store_true", help="run the deterministic fixture self-test")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    root = Path(args.root).resolve()
    hits = scan(root)
    if args.format == "json":
        print(json.dumps({"counts": counts_by_scope_and_category(hits), "hits": [hit.__dict__ for hit in hits]}, indent=2, sort_keys=True))
    elif args.format == "summary":
        print_summary(hits)
    else:
        print_full(hits)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
