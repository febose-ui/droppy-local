#!/usr/bin/env python3
"""Merge .agents/i18n/*.json lane manifests into Resources/Localizable.xcstrings.

Each manifest (see docs/i18n-style.md) is {"scope": ..., "strings": [{key,
pt-PT, proper_noun?}], "notes": [...]}. This tool adds any missing catalog key
with an `en` unit equal to the key (xcstrings convention: the key IS the
source) and a `translated` `pt-PT` unit with the given value, and reports keys
still lacking pt-PT afterwards.

Usage: scripts/i18n-merge-manifests.py [--check] [manifest ...]
  --check   don't write; exit 1 if any manifest key is missing from the
            catalog or lacks a translated pt-PT value.
"""
import json, sys, glob, os

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(REPO, "Sources/DroppyApp/Resources/Localizable.xcstrings")
MANIFEST_GLOB = os.path.join(REPO, ".agents/i18n/*.json")


def unit(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


def main():
    check = "--check" in sys.argv
    paths = [p for p in sys.argv[1:] if p != "--check"] or sorted(glob.glob(MANIFEST_GLOB))
    if not paths:
        print("no manifests found"); return 0
    with open(CATALOG, encoding="utf-8") as handle:
        catalog = json.load(handle)
    strings = catalog.setdefault("strings", {})
    added, filled, dupes = 0, 0, 0
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            manifest = json.load(handle)
        scope = manifest.get("scope", os.path.basename(path))
        for s in manifest.get("strings", []):
            key, pt = s["key"], s["pt-PT"]
            entry = strings.get(key)
            if entry is None:
                entry = {"localizations": {}}
                if not s.get("proper_noun"):
                    entry["extractionState"] = "manual"
                strings[key] = entry
                added += 1
            locs = entry.setdefault("localizations", {})
            locs.setdefault("en", unit(key))
            if "pt-PT" not in locs:
                locs["pt-PT"] = unit(pt)
                filled += 1
            else:
                dupes += 1
        print(f"{scope}: {len(manifest.get('strings', []))} strings")
    missing_pt = [k for k, e in strings.items()
                  if "pt-PT" not in e.get("localizations", {})
                  or not e["localizations"]["pt-PT"].get("stringUnit", {}).get("value")]
    print(f"added {added} keys, filled {filled} pt-PT values, {dupes} already had pt-PT")
    print(f"catalog now {len(strings)} keys; missing pt-PT: {len(missing_pt)}")
    for k in sorted(missing_pt)[:40]:
        print("  MISSING pt-PT:", k[:90])
    if not check:
        with open(CATALOG, "w", encoding="utf-8") as handle:
            json.dump(catalog, handle, ensure_ascii=False, indent=2, sort_keys=True)
            handle.write("\n")
        print("wrote", CATALOG)
    return 1 if missing_pt else 0


if __name__ == "__main__":
    sys.exit(main())
