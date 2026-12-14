# Relay 3 ClipboardService split — 2026-12-09

## Changes

- Split the 902-line `ClipboardService.swift` into a 179-line state/init/mutation core plus focused filtering (90), locate-original (124), retention/size-cap/undo (319), pasteboard capture (83) and persistence/encryption (139) extensions.
- No test or behavior surface was added or removed; implementation members shared by the extensions are module-internal, while the public API remains unchanged.

## Proof

- `swift build`: passed, **0 warnings**.
- `swift test --filter Clipboard`: **75 tests, 1 failure**. The failure is the pre-existing relay3 baseline benchmark `testSearchOverFiveThousandClipsAndRepeatedReadsStayInsideBudget` at 504.732 ms vs the 500 ms budget (baseline was 506.774 ms); all other clipboard tests passed. This confirms the split did not introduce a behavioral regression and reproduces the known performance backlog item.
