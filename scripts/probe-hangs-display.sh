#!/bin/zsh
# Display-change probe. DRY RUN by default: prints the planned mode cycle and
# touches nothing. With --confirm it briefly cycles the main display between two
# modes and ALWAYS restores the original, to drive the app's real
# didChangeScreenParametersNotification handler. Lead-only; run when it is safe
# for the desktop to flicker. Never quits or modifies any app.
#   probe-hangs-display.sh [count] [intervalMs] [--confirm]
set -eu
SCRIPT_DIR=${0:A:h}
exec swift "$SCRIPT_DIR/probe-hangs-helper.swift" display "${1:-8}" "${2:-100}" "${@:3}"
