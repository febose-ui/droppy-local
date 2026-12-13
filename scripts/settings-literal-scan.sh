#!/bin/bash
# Inventory literal font/radius/opacity/colour/animation values in Settings and Design.
# Usage: scripts/settings-literal-scan.sh [--format full|summary|json]
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 scripts/settings-literal-scan.py "$@"
