#!/bin/zsh
# Media-change probe. Posts the same DistributedNotificationCenter player-change
# names the app observes, so NowPlayingService.refresh() runs on the main queue.
# It NEVER launches, quits, plays, pauses or otherwise controls Music/Spotify.
#   probe-hangs-media.sh [count] [intervalMs]
set -eu
SCRIPT_DIR=${0:A:h}
exec swift "$SCRIPT_DIR/probe-hangs-helper.swift" media "${1:-40}" "${2:-50}"
