#!/usr/bin/env bash
# Read-only. Prints timing metadata only, never transcript or field contents.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_PATH="${1:-$HOME/Library/Logs/H2T.log}"
SINCE="${2:-$(date +%Y-%m-%d)}"
if [[ ! -r "$LOG_PATH" ]]; then
  echo "H2T log is not readable: $LOG_PATH" >&2
  exit 1
fi
awk -v since="$SINCE" -f "$SCRIPT_DIR/latency_report.awk" "$LOG_PATH"
