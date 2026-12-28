#!/bin/bash
# OpenNutriTracker on your own iPhone with a FREE Apple ID - one command.
#
#   bash <(curl -fsSL https://raw.githubusercontent.com/aotaifi/opennutritracker/main/tools/iphone/setup.sh)
#   # or, inside a checkout:
#   tools/iphone/setup.sh
#
# It installs what is missing (Homebrew, fvm + the Flutter version from
# .fvmrc, CocoaPods), walks you through the few clicks that cannot be
# automated (Apple ID in Xcode, Developer Mode, trusting the certificate),
# builds and installs the app, and sets up the automatic weekly re-signing
# (launchd -> tools/iphone/refresh.sh). Safe to re-run at any time.
#
# UNTESTED on real hardware - written and statically checked on Linux.
set -euo pipefail

[ "$(uname -s)" = Darwin ] || { echo "Nur auf dem Mac / macOS only." >&2; exit 1; }

FORK_URL="${ONT_FORK_URL:-https://github.com/aotaifi/opennutritracker.git}"
DEFAULT_CLONE_DIR="${ONT_REPO_DIR:-$HOME/Developer/opennutritracker}"

# --- 0. Xcode first: git, the compiler and the signing tools all come with it.
if ! xcodebuild -version >/dev/null 2>&1; then
  if [ -d /Applications/Xcode.app ]; then
    echo "Xcode ist installiert, aber nicht ausgewählt. Passwort für sudo:"
    sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  else
    echo
    echo "Xcode fehlt. Der App Store öffnet sich - Xcode installieren (kostenlos, ~10 GB),"
    echo "einmal starten, dann diesen Befehl noch einmal ausführen."
    open "macappstore://apps.apple.com/app/id497799835" || true
    exit 1
  fi
fi

# --- 1. Find (or fetch) the checkout. Under `bash <(curl ...)` there is none.
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [ -n "$script_dir" ] && [ -f "$script_dir/../../pubspec.yaml" ] && [ -f "$script_dir/common.sh" ]; then
  REPO_DIR="$(cd "$script_dir/../.." && pwd)"
else
  if [ ! -d "$DEFAULT_CLONE_DIR/.git" ]; then
    echo "Lade den Code nach $DEFAULT_CLONE_DIR ..."
    mkdir -p "$(dirname "$DEFAULT_CLONE_DIR")"
    git clone "$FORK_URL" "$DEFAULT_CLONE_DIR"
  fi
  exec /bin/bash "$DEFAULT_CLONE_DIR/tools/iphone/setup.sh" "$@"
fi

# shellcheck source=tools/iphone/common.sh
. "$REPO_DIR/tools/iphone/common.sh"
ont_load_config || true
REPO_DIR="$(cd "$script_dir/../.." && pwd)" # the checkout we run from wins

case "$REPO_DIR" in
  "$HOME/Desktop"*|"$HOME/Documents"*|"$HOME/Downloads"*|"$HOME/Library/Mobile Documents"*)
    warn "Der Ordner $REPO_DIR ist von macOS geschützt; die automatische"
    warn "Erneuerung im Hintergrund darf dort nicht lesen. Besser nach ~/Developer verschieben"
    warn "und von dort neu starten (oder: Systemeinstellungen > Datenschutz > Festplattenvollzugriff für /bin/bash)."
    ;;
esac

say "1/7  Xcode"
xcodebuild -version | head -n1 | sed 's/^/  /'
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  info "Xcode-Lizenz und Erst-Einrichtung (Passwort für sudo):"
  sudo xcodebuild -license accept
  sudo xcodebuild -runFirstLaunch
fi

say "2/7  Werkzeuge (Homebrew, Flutter, CocoaPods)"
if ! command -v brew >/dev/null 2>&1; then
  info "Installiere Homebrew (fragt nach dem Mac-Passwort) ..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -x "$b" ] && eval "$("$b" shellenv)" && break
  done
fi
command -v brew >/dev/null 2>&1 || die "Homebrew nicht gefunden."
want_flutter="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["flutter"])' "$REPO_DIR/.fvmrc")"
if ! command -v fvm >/dev/null 2>&1; then
  if command -v flutter >/dev/null 2>&1 && grep -q "Flutter $want_flutter " <<<"$(flutter --version 2>/dev/null)"; then
    info "Flutter $want_flutter ist schon da."
  else
    info "Installiere fvm (Flutter-Versionsverwaltung) ..."
    brew tap leoafarias/fvm >/dev/null
    brew install fvm
  fi
fi
if command -v fvm >/dev/null 2>&1; then
  info "Flutter $want_flutter über fvm (beim ersten Mal ein paar Minuten) ..."
  (cd "$REPO_DIR" && fvm install)
fi
command -v pod >/dev/null 2>&1 || brew install cocoapods
# macOS 15.4+ ships openrsync as /usr/bin/rsync, which lacks parts of the
# filter syntax used for the build mirror; Homebrew's rsync wins on PATH.
rsync_version="$(rsync --version 2>/dev/null | head -n1 || true)"
case "$rsync_version" in
  "rsync  version 3"*|"rsync version 3"*) ;;
  *) brew install rsync ;;
esac

if [ ! -f "$REPO_DIR/.env" ]; then
  # The same stub values CI builds and boots with. Not .env.example: its
  # "DNS_URL"/"PROJECT_URL" are not even URLs, and a release build hands them
  # to Sentry (after the crash-report opt-in) and to Supabase at start-up.
  cat > "$REPO_DIR/.env" <<'ENV'
SENTRY_DNS="https://stub@sentry.io/0"
SUPABASE_PROJECT_URL="https://stub.supabase.co"
SUPABASE_PROJECT_ANON_KEY="sideload-stub"
ENV
  info ".env mit Platzhaltern angelegt (reichen für die App)."
fi

say "3/7  Apple-ID in Xcode (einmalig)"
find_teams() {
  # Personal teams Xcode knows about, from its preferences ...
  defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null |
    grep -Eo 'teamID = "?[A-Z0-9]{10}' | grep -Eo '[A-Z0-9]{10}$' || true
  defaults read com.apple.dt.Xcode IDEProvisioningTeams 2>/dev/null |
    grep -Eo 'teamID = "?[A-Z0-9]{10}' | grep -Eo '[A-Z0-9]{10}$' || true
  # ... and from "Apple Development" certificates in the keychain (OU = team).
  security find-certificate -a -c "Apple Development" -p 2>/dev/null |
    awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject"; close("openssl x509 -noout -subject")}' 2>/dev/null |
    grep -Eo 'OU ?= ?[A-Z0-9]{10}' | grep -Eo '[A-Z0-9]{10}$' || true
}
TEAM_ID="${TEAM_ID:-}"
if [ -z "$TEAM_ID" ]; then
  teams="$(find_teams | sort -u)"
  if [ -z "$teams" ]; then
    info "Xcode öffnet sich gleich. Dort:"
    info "  1. Menü Xcode > Einstellungen (Settings) > Accounts"
    info "  2. Unten links '+' > Apple ID > mit deiner normalen Apple-ID anmelden"
    info "  3. Den Eintrag '(Personal Team)' anklicken > 'Manage Certificates…'"
    info "     > '+' > 'Apple Development' > Fertig"
    open -a Xcode || true
    pause "Wenn das erledigt ist"
    teams="$(find_teams | sort -u)"
  fi
  if [ "$(printf '%s\n' "$teams" | grep -c .)" = 1 ]; then
    TEAM_ID="$teams"
  else
    [ -n "$teams" ] && info "Gefundene Teams: $(echo "$teams" | tr '\n' ' ')"
    printf '  Team-ID (10 Zeichen) eingeben: '
    read -r TEAM_ID </dev/tty
  fi
fi
grep -Eq '^[A-Z0-9]{10}$' <<<"$TEAM_ID" || die "Ungültige Team-ID: '$TEAM_ID'"
info "Team: $TEAM_ID"

if [ -z "${BUNDLE_ID:-}" ]; then
  # Free teams need a bundle id nobody else registered; user name + random.
  user_part="$(id -un | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9' | cut -c1-12)"
  BUNDLE_ID="de.${user_part:-me}$(openssl rand -hex 2).opennutritracker"
fi
info "Bundle-ID: $BUNDLE_ID"

say "4/7  iPhone verbinden (einmalig per Kabel)"
info "iPhone per USB-Kabel anschließen, entsperren, 'Diesem Computer vertrauen' tippen."
DEVICE_ID=""
DEVICE_UDID=""
while :; do
  devices="$(ont_list_devices || true)"
  if [ -n "$devices" ]; then
    if [ "$(printf '%s\n' "$devices" | grep -c .)" -gt 1 ]; then
      printf '%s\n' "$devices" | awk -F'\t' '{printf "    %d) %s\n", NR, $3}'
      printf '  Welches Gerät? Nummer: '
      read -r pick </dev/tty
      line="$(printf '%s\n' "$devices" | sed -n "${pick:-1}p")"
    else
      line="$devices"
    fi
    DEVICE_ID="$(printf '%s' "$line" | cut -f1)"
    DEVICE_UDID="$(printf '%s' "$line" | cut -f2)"
    device_name="$(printf '%s' "$line" | cut -f3)"
    dev_mode="$(printf '%s' "$line" | cut -f4)"
    [ -n "$DEVICE_ID" ] && break
  fi
  pause "Kein iPhone gefunden. Anschließen, entsperren, vertrauen"
done
info "Gefunden: $device_name"

while [ "$dev_mode" != enabled ] && [ "$dev_mode" != unknown ]; do
  info "Entwicklermodus ist aus. Auf dem iPhone:"
  info "  Einstellungen > Datenschutz & Sicherheit > Entwicklermodus > an > Neustart"
  info "  Nach dem Neustart 'Aktivieren' bestätigen und Code eingeben."
  info "  (Fehlt der Schalter: Xcode > Window > Devices and Simulators einmal öffnen.)"
  pause "Wenn der Entwicklermodus an ist"
  dev_mode="$( (ont_list_devices || true) | awk -F'\t' -v id="$DEVICE_ID" '$1==id {print $4}')"
done

info "Für die Erneuerung über WLAN: Xcode > Window > Devices and Simulators >"
info "dein iPhone > Haken bei 'Connect via network'."

say "5/7  App bauen (beim ersten Mal 10-20 Minuten)"
info "Bei 'codesign möchte auf den Schlüsselbund zugreifen': Mac-Passwort + 'Immer erlauben'."
info "Protokoll: $ONT_BUILD_LOG"
ont_save_config
dest="generic/platform=iOS"
[ -n "$DEVICE_UDID" ] && dest="id=$DEVICE_UDID"
if ! ont_build "$dest"; then
  warn "Build fehlgeschlagen. $(ont_build_hint)"
  die "Details: $ONT_BUILD_LOG"
fi

say "6/7  Auf das iPhone installieren"
ont_install || die "Installation fehlgeschlagen - iPhone entsperrt und verbunden?"
expires="$(ont_record_expiry || echo 0)"
info "Installiert. Signatur gültig bis $(date -r "$expires" '+%d.%m.%Y %H:%M' 2>/dev/null || echo '?')."
info "Jetzt EINMALIG auf dem iPhone:"
info "  Einstellungen > Allgemein > VPN & Geräteverwaltung > deine Apple-ID > 'Vertrauen'"
pause "Danach die App öffnen. Weiter"

say "7/7  Automatische Erneuerung (alle 6 Tage, über WLAN)"
if [ -z "${NOTIFY_EMAIL:-}" ]; then
  printf '  Optional: E-Mail bei Fehlern über die Mail-App (leer = nur Mitteilung): '
  read -r NOTIFY_EMAIL </dev/tty || true
fi
ont_save_config
mkdir -p "$(dirname "$ONT_PLIST")" "$ONT_LOG_DIR"
cat > "$ONT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$ONT_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$REPO_DIR/tools/iphone/refresh.sh</string>
  </array>
  <!-- Checks every 6 h and at login; rebuilds only when the signature has
       less than 2 days left, i.e. about every 5-6 days. -->
  <key>StartInterval</key><integer>21600</integer>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$ONT_LOG_DIR/refresh.log</string>
  <key>StandardErrorPath</key><string>$ONT_LOG_DIR/refresh.log</string>
</dict>
</plist>
PLIST
plutil -lint "$ONT_PLIST" >/dev/null
launchctl bootout "gui/$(id -u)/$ONT_LABEL" 2>/dev/null || true
# bootstrap right after bootout can fail with "Input/output error" while the
# old job is still being torn down; one retry covers it.
launchctl bootstrap "gui/$(id -u)" "$ONT_PLIST" 2>/dev/null ||
  { sleep 2; launchctl bootstrap "gui/$(id -u)" "$ONT_PLIST"; }
info "Hintergrund-Job aktiv ($ONT_LABEL)."

say "Fertig ✓"
info "Die App erneuert sich selbst, solange Mac und iPhone ab und zu im selben WLAN sind."
info "Bei Problemen kommt eine Mitteilung. Log: $ONT_LOG_DIR/refresh.log"
info "Sofort neu bauen:   tools/iphone/refresh.sh --force"
info "Abschalten:         tools/iphone/uninstall-refresh.sh"
