#!/usr/bin/env python3
"""Count XCTest assertion call sites per Swift test file.

The count is deliberately lexical and stable rather than semantic: it is a guard
against a speed pass silently deleting or weakening assertions.  Comments and
string literals are blanked before matching `XCTAssert*`, `XCTFail` and bare
`expect` invocations.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ASSERTION_RE = re.compile(r"\b(?:XCTAssert\w*|XCTFail|expect)\s*\(")
def blank_comments_and_strings(text: str) -> str:
    """Replace comments and string contents with spaces, preserving newlines."""
    out = list(text)
    i = 0
    state = "code"
    raw_hashes = 0
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if state == "code":
            if ch == "/" and nxt == "/":
                out[i] = out[i + 1] = " "
                i += 2
                state = "line_comment"
                continue
            if ch == "/" and nxt == "*":
                out[i] = out[i + 1] = " "
                i += 2
                state = "block_comment"
                continue
            # Swift raw strings (#"..."#, ##"..."##) make quote characters
            # part of the literal without backslash escaping. They occur in
            # regex patterns throughout the tests and must not swallow the
            # rest of the file for this lexical assertion count.
            if ch == "#" or ch == '"':
                hashes = 0
                while i + hashes < len(text) and text[i + hashes] == "#":
                    hashes += 1
                quote_at = i + hashes
                if quote_at < len(text) and text[quote_at] == '"':
                    raw_hashes = hashes
                    for pos in range(i, quote_at + 1):
                        out[pos] = " "
                    if text.startswith('"""', quote_at):
                        if quote_at + 2 < len(text):
                            out[quote_at + 1] = out[quote_at + 2] = " "
                        i = quote_at + 3
                        state = "raw_multiline_string" if hashes else "multiline_string"
                    else:
                        i = quote_at + 1
                        state = "raw_string" if hashes else "string"
                    continue
        elif state == "line_comment":
            if ch == "\n":
                state = "code"
            else:
                out[i] = " "
        elif state == "block_comment":
            if ch == "*" and nxt == "/":
                out[i] = out[i + 1] = " "
                i += 2
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        elif state == "string":
            if ch == "\\":
                out[i] = " "
                if i + 1 < len(text) and text[i + 1] != "\n":
                    out[i + 1] = " "
                i += 2
                continue
            if ch == '"':
                out[i] = " "
                i += 1
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        elif state == "raw_string":
            if ch == '"' and text.startswith("#" * raw_hashes, i + 1):
                out[i] = " "
                for pos in range(i + 1, min(i + 1 + raw_hashes, len(text))):
                    out[pos] = " "
                i += 1 + raw_hashes
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        elif state == "raw_multiline_string":
            if text.startswith('"""' + "#" * raw_hashes, i):
                for pos in range(i, min(i + 3 + raw_hashes, len(text))):
                    out[pos] = " "
                i += 3 + raw_hashes
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        elif state == "multiline_string":
            if text.startswith('"""', i):
                out[i] = out[i + 1] = out[i + 2] = " "
                i += 3
                state = "code"
                continue
            if ch != "\n":
                out[i] = " "
        i += 1
    return "".join(out)


def count_file(path: Path) -> int:
    text = blank_comments_and_strings(path.read_text(errors="replace"))
    return len(ASSERTION_RE.findall(text))


def counts_under(root: Path) -> dict[str, int]:
    rows: dict[str, int] = {}
    for path in sorted(root.rglob("*.swift")):
        rows[str(path)] = count_file(path)
    return rows


def self_test() -> int:
    fixture = r'''import XCTest
// XCTAssertTrue(false) in a comment
final class X: XCTestCase {
  func testA() {
    XCTAssertTrue(true) // XCTFail("comment")
    let text = "XCTAssertEqual(1, 1)"
    expect(value, equals: 1)
    let pattern = #"L10n\.s\(\s*"((?:[^"\\]|\\.)*)""#
    XCTAssertTrue(pattern.isEmpty == false)
    /*
     XCTAssertNotNil(nil)
     */
  }
}
'''
    cleaned = blank_comments_and_strings(fixture)
    assert "comment" not in cleaned
    assert len(ASSERTION_RE.findall(cleaned)) == 3, ASSERTION_RE.findall(cleaned)
    print("count-assertions self-test: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", type=Path, default=Path("Tests/DroppyAppTests"))
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()

    rows = counts_under(args.root)
    total = 0
    print("file\tassertion_call_sites")
    for path, count in rows.items():
        print(f"{path}\t{count}")
        total += count
    print(f"TOTAL\t{total}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
