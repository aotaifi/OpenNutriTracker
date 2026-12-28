#!/bin/bash
# Re-sign and reinstall OpenNutriTracker on the iPhone before the free 7-day
# signature runs out. Started by launchd every 6 h and at login (installed by
# tools/iphone/setup.sh); does nothing until the installed signature has less
# than 2 days left. Run by hand with --force to rebuild right now.
#
# Failure -> macOS notification (+ e-mail via Mail.app if NOTIFY_EMAIL is set
# in the config) and details in ~/Library/Logs/OpenNutriTracker-iPhone/.
#
# UNTESTED on real hardware - written and statically checked on Linux.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/iphone/common.sh
. "$script_dir/common.sh"

force=0
[ "${1:-}" = "--force" ] && force=1

mkdir -p "$ONT_LOG_DIR"
ont_load_config || { log "No config - run tools/iphone/setup.sh first."; exit 1; }

fail() {
  local hint
  hint="$(ont_build_hint)"
  log "FAILED: $1 ${hint}"
  ont_notify "OpenNutriTracker: Erneuerung fehlgeschlagen" "$1 $hint"
  ont_mail "OpenNutriTracker: iPhone-Erneuerung fehlgeschlagen" \
    "$1
$hint

Die App läuft noch bis $(date -r "${expires:-0}" '+%d.%m.%Y %H:%M' 2>/dev/null || echo '?').
Log: $ONT_BUILD_LOG
Von Hand neu versuchen: $REPO_DIR/tools/iphone/refresh.sh --force"
  exit 1
}

# One run at a time (login + timer can overlap).
lock="$ONT_HOME/refresh.lock"
if ! mkdir "$lock" 2>/dev/null; then
  if [ -n "$(find "$lock" -maxdepth 0 -mmin +180 2>/dev/null)" ]; then
    rmdir "$lock" 2>/dev/null; mkdir "$lock" 2>/dev/null || exit 0
  else
    log "Another refresh is running."; exit 0
  fi
fi
trap 'rmdir "$lock" 2>/dev/null' EXIT

now="$(date +%s)"
expires="$(cat "$ONT_EXPIRES_FILE" 2>/dev/null || echo 0)"
left=$((expires - now))
if [ "$force" = 0 ] && [ "$left" -gt "$ONT_REFRESH_MARGIN" ]; then
  log "Signature valid for $((left / 3600)) h more - nothing to do."
  exit 0
fi

log "Refreshing (signature left: $((left / 3600)) h, force=$force)."

if ! ont_device_reachable; then
  log "iPhone not reachable (not on the same Wi-Fi, or off). Will retry in 6 h."
  if [ "$left" -lt 86400 ]; then
    ont_notify "OpenNutriTracker läuft bald ab" \
      "iPhone entsperrt ins selbe WLAN wie den Mac bringen (oder per Kabel anschließen)."
  fi
  exit 0
fi

# Pick up new commits from the fork when the checkout is clean on main.
if [ "${AUTO_PULL:-1}" = 1 ] &&
   [ "$(git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)" = main ] &&
   [ -z "$(git -C "$REPO_DIR" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
  git -C "$REPO_DIR" pull --ff-only --quiet || log "git pull failed - building the current checkout."
fi

ont_build "generic/platform=iOS" || fail "Build fehlgeschlagen."
ont_install >> "$ONT_BUILD_LOG" 2>&1 || fail "Installation aufs iPhone fehlgeschlagen."

new_expires="$(ont_record_expiry)" || fail "Signatur nicht lesbar."
expires="$new_expires"
if [ $((new_expires - now)) -lt "$ONT_REFRESH_MARGIN" ]; then
  fail "Xcode hat kein neues 7-Tage-Profil erstellt."
fi
log "OK - installed, valid until $(date -r "$new_expires" '+%Y-%m-%d %H:%M')."
ont_notify "OpenNutriTracker erneuert" "Gültig bis $(date -r "$new_expires" '+%d.%m. %H:%M')."
