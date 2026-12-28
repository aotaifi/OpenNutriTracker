#!/bin/bash
# Stop the automatic iPhone re-signing set up by tools/iphone/setup.sh.
#
#   tools/iphone/uninstall-refresh.sh          # stop the background job
#   tools/iphone/uninstall-refresh.sh --all    # also delete build copy, config, logs
#
# The app stays on the iPhone, but stops opening once its 7-day signature
# runs out. Delete it there like any other app.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/iphone/common.sh
. "$script_dir/common.sh"

launchctl bootout "gui/$(id -u)/$ONT_LABEL" 2>/dev/null || true
rm -f "$ONT_PLIST"
echo "Hintergrund-Job entfernt / background job removed ($ONT_LABEL)."

if [ "${1:-}" = "--all" ]; then
  rm -rf "$ONT_HOME" "$ONT_LOG_DIR"
  echo "Build-Kopie, Einstellungen und Logs gelöscht / build copy, config and logs deleted."
fi
