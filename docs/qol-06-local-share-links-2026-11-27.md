# Local share links — 2026-11-27

`ShareLinks.zipAndCopyLocalLink` extends the existing local zip-and-copy implementation without pretending there is a server. It validates the same inputs, creates the same collision-safe zip, then copies the archive's `file://` URL as text.

The UI wording is explicit: **local only, this Mac, no expiry**. Limits are the existing honest limits: up to 20 items and 2 GB total. This is not a LAN or hosted link; `HostedShare` remains “Coming later” and no fake URL is generated.

Tests cover the file-scheme-only link and the displayed limits/expiry copy.
