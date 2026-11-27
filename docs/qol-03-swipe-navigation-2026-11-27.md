# Swipe navigation — 2026-11-27

The island now has a focused three-page horizontal journey: **Music → Files → Clipboard**. A horizontal drag past 48pt moves one step in that order; it does not pull the Agents, Schedule, Homework or Notes pages into the gesture. Page changes use a directional slide + opacity transition rather than the old uniform replacement, and Reduce Motion keeps the plain opacity path.

The new **Files** page is deliberately not the removed shelf Tray: it is a filtered, focused view of file clips created today. It supports dropping files, Quick Look, dragging a row out, Droppy sharing, and a header button that opens the floating tray by unfolding from the notch.

Clipboard category pills now slide their content in the direction of the category order (Text/All, Images, Files, Code), so moving right through categories enters from the trailing edge and moving back reverses the travel.

Tests cover the exact swipe order, edge behaviour, direction geometry, and the Files page's today-only filtering.
