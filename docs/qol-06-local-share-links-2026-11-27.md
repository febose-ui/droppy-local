# Local share links — 2026-11-27

`ShareLinks.zipAndCopyLocalLink` extends the existing local zip-and-copy implementation without pretending there is a server. It validates the same inputs, creates the same collision-safe zip, then copies one pasteboard item with both useful local flavors: the archive as a file URL for file-aware targets, plus the archive's `file://` URL as text for text fields.

The UI wording is explicit: **local only, this Mac, no expiry**. Limits are the existing honest limits: up to 20 items and 2 GB total. This is not a LAN or hosted link; `HostedShare` remains “Coming later” and no fake URL is generated.

A **Copy local link** Quick Action tile is now one of the default drag tiles, so files dropped on it immediately zip and copy the local link. The same action is available for a multi-selection inside the floating tray, with limits and expiry in the button help; the created archive is added back to the tray.

Tests cover the file-scheme-only link, the single pasteboard item carrying both file and text flavors, and the displayed limits/expiry copy.
