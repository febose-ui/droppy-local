#!/bin/zsh
# Large / many-file drop probe. Generates temporary files and publishes their
# URLs on a NAMED drag pasteboard only (never .general). Does not touch the
# owner's clipboard or any other app. Does not launch or relaunch Droppy.
#   DROPPY_READY_JSON=<review root>/ready.json probe-hangs-drop.sh [count] [bytesEach]
# or: probe-hangs-drop.sh <boardName> [count] [bytesEach]
set -eu
SCRIPT_DIR=${0:A:h}
COUNT=12
BYTES=2097152
BOARD=""
if [[ -n "${DROPPY_READY_JSON:-}" ]]; then
  # The review app supplies the board name; the positionals are count/bytes.
  # ready.json names this key "dragBoard" (older harnesses wrote "drag").
  BOARD=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("dragBoard") or d.get("drag") or "")' "$DROPPY_READY_JSON")
  COUNT=${1:-12}
  BYTES=${2:-2097152}
else
  # Manual mode: an explicit board name first, then count/bytes.
  BOARD=${1:-}
  if [[ -n "$BOARD" && "$BOARD" != --* ]]; then
    COUNT=${2:-12}
    BYTES=${3:-2097152}
  else
    BOARD=""
  fi
fi
if [[ -z "$BOARD" ]]; then
  echo "usage: $0 <boardName> [count] [bytesEach]" >&2
  echo "   or: DROPPY_READY_JSON=<review root>/ready.json $0 [count] [bytesEach]" >&2
  exit 2
fi
exec swift "$SCRIPT_DIR/probe-hangs-helper.swift" drop "$BOARD" "$COUNT" "$BYTES"
