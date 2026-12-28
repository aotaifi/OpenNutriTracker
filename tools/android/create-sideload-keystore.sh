#!/usr/bin/env bash
# One-time: create the fixed signing key for the sideload APK and store it as
# repository secrets, so every APK from .github/workflows/android-apk.yml
# installs as an update over the previous one.
#
#   tools/android/create-sideload-keystore.sh [owner/repo]
#
# Needs: keytool (any JDK; on a Mac with Android Studio it is bundled) and the
# GitHub CLI `gh`, logged in (`gh auth login`). The keystore is also written to
# ~/.ont-sideload/sideload.jks with its password - keep that as a backup; if it
# is lost, the Android user must uninstall once to switch to a new key.
set -euo pipefail

repo="${1:-}"
repo_args=()
if [ -n "$repo" ]; then
  repo_args=(--repo "$repo")
fi

# macOS ships a /usr/bin/keytool stub that only works with a registered JDK;
# Homebrew's openjdk is keg-only, so look there too.
if ! keytool -help >/dev/null 2>&1; then
  for jdk in "$(brew --prefix openjdk 2>/dev/null)/bin" "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin"; do
    if [ -x "$jdk/keytool" ]; then PATH="$jdk:$PATH"; break; fi
  done
fi
keytool -help >/dev/null 2>&1 || { echo "keytool fehlt: brew install openjdk / keytool missing (install a JDK)" >&2; exit 1; }
command -v gh >/dev/null || { echo "gh fehlt: brew install gh / gh missing" >&2; exit 1; }

dir="$HOME/.ont-sideload"
keystore="$dir/sideload.jks"
mkdir -p "$dir"
chmod 700 "$dir"

if [ -e "$keystore" ]; then
  echo "Vorhandener Schlüssel wird wiederverwendet / reusing existing key: $keystore"
  password="$(cat "$dir/password")"
else
  password="$(openssl rand -hex 24)"
  keytool -genkeypair -noprompt -keystore "$keystore" -storetype PKCS12 \
    -alias sideload -keyalg RSA -keysize 4096 -validity 20000 \
    -storepass "$password" -keypass "$password" -dname "CN=OpenNutriTracker sideload"
  printf '%s' "$password" > "$dir/password"
  chmod 600 "$keystore" "$dir/password"
fi

base64 < "$keystore" | tr -d '\n' | gh secret set ANDROID_KEYSTORE_BASE64 ${repo_args[@]+"${repo_args[@]}"}
printf '%s' "$password" | gh secret set ANDROID_KEYSTORE_PASSWORD ${repo_args[@]+"${repo_args[@]}"}
printf '%s' "$password" | gh secret set ANDROID_KEY_PASSWORD ${repo_args[@]+"${repo_args[@]}"}
printf 'sideload' | gh secret set ANDROID_KEY_ALIAS ${repo_args[@]+"${repo_args[@]}"}

echo "Fertig. Nächster Build auf main ist fest signiert. / Done: the next main build is signed with the fixed key."
echo "Backup: $dir"
