#!/usr/bin/env python3
"""Manifest and comparison helper for the Droppy accessibility snapshot matrix."""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import os
from pathlib import Path
import sys
import tempfile


MATRIX_VARIANTS = {
    'baseline', 'reduce-transparency', 'increase-contrast', 'xlarge-type',
    'light', 'xlarge-light', 'no-notch',
}


def scan_matrix(root: Path) -> dict:
    entries = []
    # Fixture support folders (for example `snapshot-support`) live beside the
    # variants so renders can reference real images. They are inputs, not
    # scenes, and must not inflate the 7 × 119 matrix.
    for variant_dir in sorted(p for p in root.iterdir() if p.is_dir() and p.name in MATRIX_VARIANTS):
        for png in sorted(variant_dir.glob('*.png')):
            data = png.read_bytes()
            entries.append({
                'variant': variant_dir.name,
                'scene': png.name,
                'bytes': len(data),
                'sha256': hashlib.sha256(data).hexdigest(),
            })
    return {'format': 1, 'entries': entries}


def write_manifest(root: Path) -> dict:
    manifest = scan_matrix(root)
    (root / 'manifest.json').write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    return manifest


def load_manifest(root: Path) -> dict:
    path = root / 'manifest.json'
    if not path.exists():
        raise SystemExit(f'missing manifest: {path}; write it with --write or render the matrix first')
    return json.loads(path.read_text())


def keyed(manifest: dict) -> dict:
    return {(e['variant'], e['scene']): e for e in manifest.get('entries', [])}


def contact_sheet(out: Path, previous: Path, current: Path, changed: list) -> None:
    cards = []
    for variant, scene in changed:
        before = previous / variant / scene
        after = current / variant / scene
        cards.append(
            '<section><h2>{} / {}</h2><div class="row">'
            '<figure><img src="{}"><figcaption>previous</figcaption></figure>'
            '<figure><img src="{}"><figcaption>current</figcaption></figure>'
            '</div></section>'.format(
                html.escape(variant), html.escape(scene),
                html.escape(before.resolve().as_uri()), html.escape(after.resolve().as_uri())
            )
        )
    document = '''<!doctype html><meta charset="utf-8"><title>Changed a11y matrix scenes</title>
<style>body{font:14px -apple-system,sans-serif;background:#111;color:#eee}img{max-width:430px;image-rendering:auto;background:#333}.row{display:flex;gap:16px;align-items:flex-start}section{margin:24px 0;padding:16px;border:1px solid #444}</style>
<h1>Changed a11y matrix scenes</h1>
''' + ('\n'.join(cards) if cards else '<p>No changed scenes.</p>')
    out.write_text(document)


def compare(previous: Path, current: Path, allow_changes: bool) -> int:
    before = keyed(load_manifest(previous))
    after = keyed(load_manifest(current))
    added = sorted(set(after) - set(before))
    removed = sorted(set(before) - set(after))
    changed = sorted(k for k in set(before) & set(after)
                     if before[k]['sha256'] != after[k]['sha256'] or before[k]['bytes'] != after[k]['bytes'])
    print(f'compare: {len(before)} previous entries, {len(after)} current entries')
    print(f'added={len(added)} removed={len(removed)} changed={len(changed)}')
    for label, rows in [('added', added), ('removed', removed), ('changed', changed)]:
        for variant, scene in rows:
            print(f'{label}: {variant}/{scene}')
    sheet = current / 'changed-contact-sheet.html'
    contact_sheet(sheet, previous, current, changed)
    print(f'contact sheet: {sheet}')
    if (added or removed or changed) and not allow_changes:
        print('compare: FAIL (pass --allow-changes to accept differences)')
        return 1
    print('compare: PASS')
    return 0


def self_test() -> int:
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        old = base / 'old'; new = base / 'new'
        for root in (old / 'baseline', new / 'baseline'):
            root.mkdir(parents=True)
        (old / 'baseline' / 'same.png').write_bytes(b'same')
        (old / 'baseline' / 'changed.png').write_bytes(b'before')
        (old / 'baseline' / 'removed.png').write_bytes(b'removed')
        (new / 'baseline' / 'same.png').write_bytes(b'same')
        (new / 'baseline' / 'changed.png').write_bytes(b'after')
        (new / 'baseline' / 'added.png').write_bytes(b'added')
        (new / 'snapshot-support').mkdir()
        (new / 'snapshot-support' / 'fixture.png').write_bytes(b'fixture')
        write_manifest(old); write_manifest(new)
        assert len(load_manifest(new)['entries']) == 3
        if compare(old, new, allow_changes=False) == 0:
            print('self-test failed: differences did not exit non-zero')
            return 1
        if compare(old, new, allow_changes=True) != 0:
            print('self-test failed: --allow-changes did not pass')
            return 1
        if not (new / 'changed-contact-sheet.html').exists():
            print('self-test failed: contact sheet missing')
            return 1
    print('compare-a11y-matrix self-test: PASS')
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', type=Path, help='scan this matrix folder and write manifest.json')
    parser.add_argument('--compare', type=Path, help='previous matrix folder')
    parser.add_argument('current', type=Path, nargs='?', help='current matrix folder for --compare')
    parser.add_argument('--allow-changes', action='store_true')
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.write:
        manifest = write_manifest(args.write)
        print(f"manifest: {len(manifest['entries'])} entries in {args.write / 'manifest.json'}")
        return 0
    if args.compare:
        if not args.current:
            parser.error('--compare requires the current matrix folder as a positional argument')
        return compare(args.compare, args.current, args.allow_changes)
    parser.print_help()
    return 2


if __name__ == '__main__':
    raise SystemExit(main())
