# Relay 3 clipboard search performance — 2026-12-09

## Change

Clipboard filtering still searches clip text, detail, tag and every file path with the same case/diacritic-insensitive semantics, but each searchable document is now folded once and cached by those exact fields. Distinct keystrokes scan plain folded text; unchanged clips no longer pay Foundation's insensitive-comparison setup for every field on every search. Tag edits naturally use a new cache key.

## Numbers

- Before (relay3 baseline): 30 distinct searches over 5,000 clips **506.774 ms**; after the service split it reproduced at **504.732 ms**, so the split was not the improvement.
- After folded-document cache: **424.950 ms** focused run and **428.970 ms** in the full scale-benchmark suite, both below the unchanged **500 ms** budget.
- Repeated unchanged SwiftUI reads remain cached: **11.847 ms** for 1,000 body-style reads in the full suite.

## Proof

- `swift test --filter ClipboardSearchTests`: **6 tests, 0 failures**.
- `swift test --filter ClipboardScaleBenchmarkTests`: **4 tests, 0 failures**.
