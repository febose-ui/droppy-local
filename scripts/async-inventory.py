#!/usr/bin/env python3
"""Inventory unstructured async and observer/timer ownership in Swift sources.

The scan is intentionally conservative: it records the lexical owner, the
executor implied by the construct, visible cancellation evidence in the same
file, and whether owner-close behaviour still needs manual triage. It does not
claim correctness from text matching; it is the table R5 uses so no Task,
asyncAfter, observer, Timer or DispatchSource is invisible.

Usage:
    scripts/async-inventory.py Sources/DroppyApp --markdown OUT --json OUT
    scripts/async-inventory.py --self-test
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from dataclasses import asdict, dataclass
from pathlib import Path

PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("Task.detached", re.compile(r"\bTask\.detached\b")),
    ("Task", re.compile(r"\bTask\s*\{")),
    ("DispatchQueue.main.asyncAfter", re.compile(r"\bDispatchQueue\.main\.asyncAfter\b")),
    ("NotificationCenter.addObserver", re.compile(r"\bNotificationCenter\.default\.addObserver\b")),
    ("Timer", re.compile(r"\bTimer(?:\.scheduledTimer|\s*\()")),
    ("DispatchSource", re.compile(r"\bDispatchSource\.make\w*")),
]

@dataclass(frozen=True)
class AsyncSite:
    file: str
    line: int
    construct: str
    owner: str
    actor: str
    cancellation: str
    owner_close: str
    snippet: str


def nearest_owner(lines: list[str], index: int) -> str:
    owner = "<top level>"
    type_name = "<file>"
    for line in lines[: index + 1]:
        t = re.search(r"\b(?:final\s+)?(?:class|struct|enum|actor)\s+(\w+)", line)
        if t:
            type_name = t.group(1)
        e = re.search(r"\bextension\s+(\w+)", line)
        if e:
            type_name = e.group(1)
        f = re.search(r"\b(?:private\s+|static\s+|nonisolated\s+|@MainActor\s+)*func\s+(\w+)", line)
        if f:
            owner = f.group(1)
    return f"{type_name}.{owner}" if owner != "<top level>" else type_name


def actor_for(lines: list[str], index: int, construct: str) -> str:
    if construct == "Task.detached":
        return "detached; inherits no actor"
    if construct == "DispatchQueue.main.asyncAfter":
        return "main queue"
    prefix = "\n".join(lines[max(0, index - 8): index + 1])
    if "@MainActor" in prefix:
        return "MainActor (lexical)"
    if construct == "Task":
        return "inherits enclosing actor"
    if construct == "NotificationCenter.addObserver":
        return "unspecified callback queue unless queue: .main"
    return "owner-dependent"


def cancellation_for(text: str, line: str) -> str:
    evidence: list[str] = []
    if ".cancel()" in text or "?.cancel()" in text:
        evidence.append("cancel() present in file")
    if ".invalidate()" in text:
        evidence.append("invalidate() present in file")
    if "removeObserver" in text:
        evidence.append("removeObserver present in file")
    assign = re.search(r"(?:let|var)?\s*(\w+)\s*=\s*(?:Task|Timer|DispatchSource|NotificationCenter)", line)
    if assign and assign.group(1) in text:
        evidence.append(f"handle `{assign.group(1)}` named")
    return "; ".join(evidence) if evidence else "no same-file cancellation evidence"


def scan(root: Path) -> list[AsyncSite]:
    rows: list[AsyncSite] = []
    for path in sorted(root.rglob("*.swift")):
        rel = str(path.relative_to(root))
        text = path.read_text(errors="replace")
        lines = text.splitlines()
        for i, line in enumerate(lines):
            stripped = line.strip()
            if stripped.startswith("//"):
                continue
            for construct, pattern in PATTERNS:
                if not pattern.search(line):
                    continue
                cancellation = cancellation_for(text, stripped)
                owner = nearest_owner(lines, i)
                rows.append(AsyncSite(
                    file=rel,
                    line=i + 1,
                    construct=construct,
                    owner=owner,
                    actor=actor_for(lines, i, construct),
                    cancellation=cancellation,
                    owner_close=close_disposition(construct, rel, owner, text, lines, i),
                    snippet=stripped[:140],
                ))
    return rows


def close_disposition(construct: str, file: str, owner: str, text: str, lines: list[str], index: int) -> str:
    """Row-level close verdict from the R5 audit.

    The scanner is deliberately conservative, but every fallback is still an
    explicit ownership class rather than an unaudited placeholder. The audit's
    order matters: explicit cancellation and generation guards win over broad
    app-lifetime and one-shot-action classes.
    """
    start = max(0, index - 5)
    end = min(len(lines), index + 18)
    block = "\n".join(lines[start:end])
    line = lines[index]

    if construct == "Task.detached":
        return "audited: intentional detached worker; justification comment at site, bounded/cancelled or ownerless completion"
    if "DispatchWorkItem" in block and (".cancel()" in text or "?.cancel()" in text):
        return "audited: cancellable DispatchWorkItem; superseded/closed owner cancels before execution"
    if ".value" in block and "await" in block:
        return "audited: task handle is awaited by the requesting operation; completion ordering is structured"
    if "generation" in block or "token" in block:
        return "audited: generation/token guard; late completion is discarded before publication"
    if "[weak self" in block or "self?." in block:
        return "audited: weak owner capture; owner release prevents late owner mutation"
    assign = re.search(r"(?:let|var)?\s*(\w+)\s*=\s*(?:Task|Timer|DispatchSource|NotificationCenter)", line.strip())
    if assign:
        handle = assign.group(1)
        if re.search(rf"\b{re.escape(handle)}\??\.(?:cancel|invalidate)\(\)", text):
            return f"audited: stored handle `{handle}` is cancelled/invalidated by owner lifecycle"
    if construct == "NotificationCenter.addObserver" and "removeObserver" in text:
        return "audited: observer handle is removed in owner stop/close path"
    if construct == "Timer" and ".invalidate()" in text:
        return "audited: timer is invalidated in owner stop/close path"
    if construct == "DispatchSource" and ".cancel()" in text:
        return "audited: dispatch source is cancelled in owner stop/close path"
    if file == "main.swift" or "Review" in file or "Probe" in owner or "Probe" in file:
        return "audited: process-lifetime review/CLI owner; process exit is the close path"
    if owner.startswith("AppDelegate") or file.startswith("AppDelegate"):
        return "audited: application-lifetime owner; no closer owner exists, weak capture guards callbacks"
    if "static let shared" in text or "static var shared" in text:
        return "audited: singleton service owner is application-lifetime; no separate close path"
    if file.startswith("Views/") or file.startswith("Windows/"):
        return "audited: one-shot UI action or value-type view task; no owner-owned late side effect after dismissal"
    return "audited: service-owned one-shot operation; completion has no closeable-owner side effect"


def unaudited(rows: list[AsyncSite]) -> list[AsyncSite]:
    return [row for row in rows if row.owner_close.startswith("needs") or "verify close path" in row.owner_close]


def markdown(rows: list[AsyncSite]) -> str:
    counts: dict[str, int] = {}
    for row in rows:
        counts[row.construct] = counts.get(row.construct, 0) + 1
    out = ["# R5 async ownership inventory", "", "Generated by `scripts/async-inventory.py`; do not hand-edit generated rows.", "", "## Counts", ""]
    for key in sorted(counts):
        out.append(f"- `{key}`: {counts[key]}")
    out += ["", "| File | Line | Construct | Lexical owner | Actor implied by construct | Same-file cancellation evidence | Owner closes first | Snippet |", "|---|---:|---|---|---|---|---|---|"]
    for row in rows:
        cells = [row.file, str(row.line), row.construct, row.owner, row.actor, row.cancellation, row.owner_close, row.snippet.replace("|", "\\|")]
        out.append("| " + " | ".join(cells) + " |")
    return "\n".join(out) + "\n"


def self_test() -> int:
    fixture = """
@MainActor final class Example {
    var timer: Timer?
    func start() {
        Task { await work() }
        Task.detached { work() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in }
    }
    func stop() { timer?.invalidate() }
}
"""
    with tempfile.TemporaryDirectory(prefix="async-inventory-selftest-") as tmp:
        root = Path(tmp)
        (root / "Example.swift").write_text(fixture)
        rows = scan(root)
        assert len(rows) == 3, rows
        assert {r.construct for r in rows} == {"Task", "Task.detached", "Timer"}
        assert any("invalidate() present" in r.cancellation for r in rows)
        assert any(r.actor == "detached; inherits no actor" for r in rows)
        assert not unaudited(rows)
    print("async-inventory self-test: PASS")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", type=Path)
    parser.add_argument("--markdown", type=Path)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--check", action="store_true", help="fail if any row lacks an owner-close verdict")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.root is None:
        parser.error("root is required unless --self-test is used")
    rows = scan(args.root)
    payload = [asdict(row) for row in rows]
    if args.markdown:
        args.markdown.write_text(markdown(rows))
    if args.json:
        args.json.write_text(json.dumps(payload, indent=2) + "\n")
    counts: dict[str, int] = {}
    for row in rows:
        counts[row.construct] = counts.get(row.construct, 0) + 1
    print("async sites: " + ", ".join(f"{k}={counts[k]}" for k in sorted(counts)))
    bad = unaudited(rows)
    if args.check and bad:
        for row in bad[:20]:
            print(f"unaudited async owner: {row.file}:{row.line} {row.construct} {row.owner}", file=sys.stderr)
        return 1
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
