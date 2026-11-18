#!/bin/zsh
# Clipboard burst probe. Writes ONLY to a named pasteboard — never .general, so
# the owner's clipboard is untouched. Does not launch, quit or relaunch Droppy.
#   DROPPY_READY_JSON=<review root>/ready.json probe-hangs-clipboard.sh [count] [bytes]
# or pass the name directly: probe-hangs-clipboard.sh <boardName> [count] [bytes]
set -eu
SCRIPT_DIR=${0:A:h}
COUNT=200
BYTES=4096
BOARD=""
if [[ -n "${DROPPY_READY_JSON:-}" ]]; then
  # The review app supplies the board name; the positionals are count/bytes.
  BOARD=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("clipboard") or "")' "$DROPPY_READY_JSON")
  COUNT=${1:-200}
  BYTES=${2:-4096}
else
  # Manual mode: an explicit board name first, then count/bytes.
  BOARD=${1:-}
  if [[ -n "$BOARD" && "$BOARD" != --* ]]; then
    COUNT=${2:-200}
    BYTES=${3:-4096}
  else
    BOARD=""
  fi
fi
if [[ -z "$BOARD" ]]; then
  echo "usage: $0 <boardName> [count] [bytes]" >&2
  echo "   or: DROPPY_READY_JSON=<review root>/ready.json $0 [count] [bytes]" >&2
  exit 2
fi
exec swift "$SCRIPT_DIR/probe-hangs-helper.swift" clipboard "$BOARD" "$COUNT" "$BYTES"
