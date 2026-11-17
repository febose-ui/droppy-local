#!/bin/zsh
# Large / many-file drop probe. Generates temporary files and publishes their
# URLs on a NAMED drag pasteboard only (never .general). Does not touch the
# owner's clipboard or any other app. Does not launch or relaunch Droppy.
#   DROPPY_READY_JSON=<review root>/ready.json probe-hangs-drop.sh [count] [bytesEach]
# or: probe-hangs-drop.sh <boardName> [count] [bytesEach]
set -eu
SCRIPT_DIR=${0:A:h}
BOARD=${1:-}
COUNT=12
BYTES=2097152
if [[ -n "$BOARD" && "$BOARD" != --* ]]; then
  COUNT=${2:-12}
  BYTES=${3:-2097152}
else
  BOARD=""
fi
if [[ -z "$BOARD" && -n "${DROPPY_READY_JSON:-}" ]]; then
  BOARD=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["drag"])' "$DROPPY_READY_JSON")
fi
if [[ -z "$BOARD" ]]; then
  echo "usage: $0 <boardName> [count] [bytesEach]" >&2
  echo "   or: DROPPY_READY_JSON=<review root>/ready.json $0 [count] [bytesEach]" >&2
  exit 2
fi
exec swift "$SCRIPT_DIR/probe-hangs-helper.swift" drop "$BOARD" "$COUNT" "$BYTES"
