# shellcheck shell=bash
# Shared helpers for tools/iphone/setup.sh, refresh.sh and uninstall-refresh.sh.
#
# macOS only. Written for the /bin/bash 3.2 that macOS ships: no associative
# arrays, no ${var,,}, no mapfile.
#
# How the free-Apple-ID install works:
#   * The upstream Xcode project is signed manually with the maintainer's team
#     and bundle id. A free "Personal Team" cannot use either, so the build
#     never happens in the git checkout: the checkout is mirrored into
#     $ONT_SRC (rsync), and only that copy is patched to the owner's team,
#     automatic signing and an own bundle id (+ matching app group). The repo
#     stays untouched, so `git pull` never conflicts.
#   * A free profile expires after 7 days; the app then stops launching.
#     refresh.sh (run by launchd every 6 h) rebuilds and reinstalls over Wi-Fi
#     once the installed profile is within ONT_REFRESH_MARGIN of expiring.

# shellcheck disable=SC2034 # constants are used by the scripts sourcing this
ONT_UPSTREAM_ID="com.opennutritracker.ont.opennutritracker"
ONT_LABEL="de.opennutritracker.iphone-refresh"
ONT_HOME="$HOME/Library/Application Support/OpenNutriTracker-iPhone"
ONT_CONFIG="$ONT_HOME/config"
ONT_SRC="$ONT_HOME/src"
ONT_DD="$ONT_HOME/DerivedData"
ONT_EXPIRES_FILE="$ONT_HOME/profile-expires"
ONT_LOG_DIR="$HOME/Library/Logs/OpenNutriTracker-iPhone"
ONT_BUILD_LOG="$ONT_LOG_DIR/last-build.log"
ONT_PLIST="$HOME/Library/LaunchAgents/$ONT_LABEL.plist"
ONT_SCHEME="full"
ONT_CONFIGURATION="Release-full"
ONT_APP_PATH="$ONT_DD/Build/Products/Release-full-iphoneos/Runner.app"
# Rebuild when the installed profile has less than this left (seconds).
ONT_REFRESH_MARGIN="${ONT_REFRESH_MARGIN:-172800}"

# Homebrew (Apple silicon + Intel), fvm and pub-cache; launchd starts with a
# bare PATH, so refresh.sh relies on this too.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.pub-cache/bin:$HOME/fvm/default/bin:$PATH"
# CocoaPods aborts without a UTF-8 locale.
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
info() { printf '  %s\n' "$*"; }
warn() { printf '\033[33m  ! %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[31m  ✗ %s\033[0m\n' "$*" >&2; exit 1; }
log()  { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

# Wait for Enter in interactive runs.
pause() { printf '\n  → %s\n    [Enter] ' "$1"; read -r _ </dev/tty; }

ont_notify() { # title message
  osascript - "$1" "$2" >/dev/null 2>&1 <<'OSA' || true
on run argv
  display notification (item 2 of argv) with title (item 1 of argv) sound name "Basso"
end run
OSA
}

# Optional e-mail through the Mail app (needs an account set up in Mail and a
# one-time "allow automation" click). Silently skipped without NOTIFY_EMAIL.
ont_mail() { # subject body
  [ -n "${NOTIFY_EMAIL:-}" ] || return 0
  osascript - "$NOTIFY_EMAIL" "$1" "$2" >/dev/null 2>&1 <<'OSA' || true
on run argv
  tell application "Mail"
    set m to make new outgoing message with properties {subject:(item 2 of argv), content:(item 3 of argv), visible:false}
    tell m to make new to recipient at end of to recipients with properties {address:(item 1 of argv)}
    send m
  end tell
end run
OSA
}

ont_load_config() {
  [ -f "$ONT_CONFIG" ] || return 1
  # shellcheck source=/dev/null
  . "$ONT_CONFIG"
}

ont_save_config() {
  mkdir -p "$ONT_HOME"
  {
    echo "# Written by tools/iphone/setup.sh - re-run setup to change."
    printf 'REPO_DIR=%q\n' "$REPO_DIR"
    printf 'TEAM_ID=%q\n' "$TEAM_ID"
    printf 'BUNDLE_ID=%q\n' "$BUNDLE_ID"
    printf 'DEVICE_ID=%q\n' "$DEVICE_ID"
    printf 'DEVICE_UDID=%q\n' "${DEVICE_UDID:-}"
    printf 'NOTIFY_EMAIL=%q\n' "${NOTIFY_EMAIL:-}"
    printf 'AUTO_PULL=%q\n' "${AUTO_PULL:-1}"
    printf 'STRIP_HEALTHKIT=%q\n' "${STRIP_HEALTHKIT:-0}"
    printf 'STRIP_APP_GROUPS=%q\n' "${STRIP_APP_GROUPS:-0}"
  } > "$ONT_CONFIG"
}

# Run a command with a time limit (macOS has no `timeout`).
ont_timeout() { # seconds cmd...
  local secs=$1 pid watcher rc=0
  shift
  "$@" &
  pid=$!
  ( sleep "$secs"; kill "$pid" 2>/dev/null ) &
  watcher=$!
  wait "$pid" || rc=$?
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  return "$rc"
}

# Flutter through fvm when available (pins the version from .fvmrc),
# otherwise a flutter on PATH. Run from inside a project directory.
ont_flutter() {
  if command -v fvm >/dev/null 2>&1; then fvm flutter "$@"; else flutter "$@"; fi
}
ont_dart() {
  if command -v fvm >/dev/null 2>&1; then fvm dart "$@"; else dart "$@"; fi
}

# Physical iOS devices CoreDevice knows about, one per line:
#   identifier<TAB>udid<TAB>name<TAB>developerModeStatus<TAB>pairingState
ont_list_devices() {
  local json
  json="$(mktemp "${TMPDIR:-/tmp}/ont-devices.XXXXXX")"
  if ! xcrun devicectl list devices --json-output "$json" >/dev/null 2>&1; then
    rm -f "$json"
    return 1
  fi
  python3 - "$json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for dev in data.get("result", {}).get("devices", []):
    hw = dev.get("hardwareProperties", {}) or {}
    props = dev.get("deviceProperties", {}) or {}
    conn = dev.get("connectionProperties", {}) or {}
    if hw.get("platform") != "iOS" or hw.get("reality", "physical") != "physical":
        continue
    print("\t".join([
        dev.get("identifier", ""),
        hw.get("udid", "") or "",
        props.get("name", "iPhone") or "iPhone",
        props.get("developerModeStatus", "") or "unknown",
        conn.get("pairingState", "") or "unknown",
    ]))
PY
  rm -f "$json"
}

# True when the device answers (cable or Wi-Fi) within 60 s.
ont_device_reachable() {
  ont_timeout 60 xcrun devicectl device info details --device "$DEVICE_ID" >/dev/null 2>&1
}

# Expiry (epoch seconds) of the provisioning profile inside an .app.
ont_profile_expiry() { # path/to/App.app
  python3 - "$1/embedded.mobileprovision" <<'PY'
import calendar, plistlib, sys
raw = open(sys.argv[1], "rb").read()
start, end = raw.index(b"<?xml"), raw.index(b"</plist>") + len(b"</plist>")
expires = plistlib.loads(raw[start:end])["ExpirationDate"]  # naive UTC
print(calendar.timegm(expires.timetuple()))
PY
}

# Delete cached profiles for our bundle ids that expire within the margin, so
# -allowProvisioningUpdates has to create a fresh 7-day one instead of
# re-embedding the old profile.
ont_drop_stale_profiles() {
  python3 - "$BUNDLE_ID" "$ONT_REFRESH_MARGIN" \
    "$HOME/Library/MobileDevice/Provisioning Profiles" \
    "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" <<'PY'
import calendar, glob, os, plistlib, sys, time
bundle, margin, dirs = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
wanted = (bundle, bundle + ".widget")
for directory in dirs:
    for path in glob.glob(os.path.join(directory, "*.mobileprovision")):
        try:
            raw = open(path, "rb").read()
            p = plistlib.loads(raw[raw.index(b"<?xml"):raw.index(b"</plist>") + 8])
            app_id = p.get("Entitlements", {}).get("application-identifier", "")
            expires = calendar.timegm(p["ExpirationDate"].timetuple())
        except Exception:
            continue
        if app_id.split(".", 1)[-1] in wanted and expires - time.time() < margin:
            os.remove(path)
            print(f"removed stale profile {os.path.basename(path)}")
PY
}

# Mirror the checkout into $ONT_SRC and patch signing there.
ont_prepare_tree() {
  mkdir -p "$ONT_SRC" "$ONT_LOG_DIR"
  rsync -a --delete \
    --exclude=/.git/ --exclude=/build/ --exclude=/.dart_tool/ --exclude=/.fvm/ \
    --exclude=/ios/Pods/ --exclude=/ios/.symlinks/ --exclude=/android/.gradle/ \
    "$REPO_DIR/" "$ONT_SRC/" || return 1

  local pbx="$ONT_SRC/ios/Runner.xcodeproj/project.pbxproj"
  UP="$ONT_UPSTREAM_ID" NEW="$BUNDLE_ID" TEAM="$TEAM_ID" perl -pi -e '
    s/\Q$ENV{UP}\E/$ENV{NEW}/g;
    s/DEVELOPMENT_TEAM = [A-Z0-9]+;/DEVELOPMENT_TEAM = $ENV{TEAM};/g;
    s/CODE_SIGN_STYLE = Manual;/CODE_SIGN_STYLE = Automatic;/g;
    s/CODE_SIGN_IDENTITY = "Apple Distribution";/CODE_SIGN_IDENTITY = "Apple Development";/g;
    s/PROVISIONING_PROFILE_SPECIFIER = "[^"]*";/PROVISIONING_PROFILE_SPECIFIER = "";/g;
  ' "$pbx" || return 1
  if ! grep -q "DEVELOPMENT_TEAM = $TEAM_ID;" "$pbx" || grep -q "$ONT_UPSTREAM_ID" "$pbx"; then
    log "Patching the Xcode project failed - its layout changed upstream."
    return 1
  fi

  # The app group id is hard-coded on the Dart and widget side as well.
  grep -rlF "group.$ONT_UPSTREAM_ID" "$ONT_SRC/lib" "$ONT_SRC/ios/CalorieWidget" "$ONT_SRC/ios/Runner" 2>/dev/null |
    while IFS= read -r f; do
      UP="group.$ONT_UPSTREAM_ID" NEW="group.$BUNDLE_ID" perl -pi -e 's/\Q$ENV{UP}\E/$ENV{NEW}/g' "$f"
    done

  ont_strip_capabilities
}

# Capabilities a free Personal Team may refuse; stripped only after a build
# failed on exactly that (see ont_build).
ont_strip_capabilities() {
  local ent
  for ent in "$ONT_SRC/ios/Runner/Runner.entitlements" "$ONT_SRC/ios/CalorieWidget/CalorieWidget.entitlements"; do
    [ -f "$ent" ] || continue
    if [ "${STRIP_HEALTHKIT:-0}" = 1 ]; then
      /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.healthkit" "$ent" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.healthkit.access" "$ent" 2>/dev/null || true
    fi
    if [ "${STRIP_APP_GROUPS:-0}" = 1 ]; then
      /usr/libexec/PlistBuddy -c "Delete :com.apple.security.application-groups" "$ent" 2>/dev/null || true
    fi
  done
}

ont_codegen() {
  (
    cd "$ONT_SRC" || exit 1
    if command -v fvm >/dev/null 2>&1; then fvm install || exit 1; fi
    ont_flutter config --no-enable-swift-package-manager >/dev/null || exit 1 # as CI does
    ont_flutter pub get || exit 1
    ont_flutter gen-l10n || exit 1
    ont_dart run build_runner build --delete-conflicting-outputs || exit 1
    # Writes ios/Flutter/Generated.xcconfig and runs pod install.
    ont_flutter build ios --config-only --release --flavor "$ONT_SCHEME" || exit 1
  )
}

# xcodebuild with automatic signing. $1 = destination ("id=<udid>" registers
# that device with the personal team; "generic/platform=iOS" for refreshes).
ont_xcodebuild() {
  (
    cd "$ONT_SRC/ios" || exit 1
    xcodebuild \
      -workspace Runner.xcworkspace \
      -scheme "$ONT_SCHEME" \
      -configuration "$ONT_CONFIGURATION" \
      -destination "$1" \
      -derivedDataPath "$ONT_DD" \
      -allowProvisioningUpdates \
      -allowProvisioningDeviceRegistration \
      build
  )
}

# Full pipeline: mirror, patch, codegen, build. Retries once with a refused
# capability stripped. Writes everything to $ONT_BUILD_LOG.
ont_build() { # destination
  local dest="$1" attempt
  : > "$ONT_BUILD_LOG"
  ont_drop_stale_profiles >> "$ONT_BUILD_LOG" 2>&1 || true
  ont_prepare_tree >> "$ONT_BUILD_LOG" 2>&1 || return 1
  ont_codegen >> "$ONT_BUILD_LOG" 2>&1 || return 1
  for attempt in 1 2; do
    if [ "$attempt" = 2 ]; then
      ont_strip_capabilities >> "$ONT_BUILD_LOG" 2>&1
    fi
    if ont_xcodebuild "$dest" >> "$ONT_BUILD_LOG" 2>&1; then
      return 0
    fi
    # "Personal development teams ... do not support the X capability."
    if grep -q "do not support the HealthKit" "$ONT_BUILD_LOG" && [ "${STRIP_HEALTHKIT:-0}" != 1 ]; then
      STRIP_HEALTHKIT=1; ont_save_config
      log "Free team refused HealthKit - retrying without it (Apple Health sync off)." >> "$ONT_BUILD_LOG"
    elif grep -q "do not support the App Groups" "$ONT_BUILD_LOG" && [ "${STRIP_APP_GROUPS:-0}" != 1 ]; then
      STRIP_APP_GROUPS=1; ont_save_config
      log "Free team refused App Groups - retrying without it (home-screen widget stays empty)." >> "$ONT_BUILD_LOG"
    else
      return 1
    fi
  done
  return 1
}

# Short human hint for the most common build failures.
ont_build_hint() {
  local l="$ONT_BUILD_LOG"
  if grep -q "maximum number of apps for free development" "$l" 2>/dev/null; then
    echo "Gratis-Konto: max. 3 eigene Apps auf dem iPhone. Eine andere selbst installierte App löschen."
  elif grep -qi "No Accounts\|No account for team\|not logged in" "$l" 2>/dev/null; then
    echo "Xcode ist nicht (mehr) mit der Apple-ID angemeldet: Xcode > Einstellungen > Accounts."
  elif grep -qi "is not available because it is unlocked\|locked" "$l" 2>/dev/null; then
    echo "iPhone entsperren und erneut versuchen."
  elif grep -qi "errSecInternalComponent\|User interaction is not allowed" "$l" 2>/dev/null; then
    echo "Schlüsselbund gesperrt: einmal tools/iphone/refresh.sh --force im Terminal laufen lassen und 'Immer erlauben' klicken."
  else
    grep -E "error:|\*\* BUILD FAILED" "$l" 2>/dev/null | tail -n 3
  fi
}

ont_install() {
  [ -d "$ONT_APP_PATH" ] || { log "No app at $ONT_APP_PATH"; return 1; }
  ont_timeout 600 xcrun devicectl device install app --device "$DEVICE_ID" "$ONT_APP_PATH"
}

ont_record_expiry() {
  local expires
  expires="$(ont_profile_expiry "$ONT_APP_PATH")" || return 1
  printf '%s\n' "$expires" > "$ONT_EXPIRES_FILE"
  echo "$expires"
}
