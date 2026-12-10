#!/usr/bin/env bash
# Installs the latest homemusic APK on a phone connected by USB (USB debugging on).
# Easier: open https://hauber.beer on the phone and tap "Android app".
set -euo pipefail
command -v adb >/dev/null || { echo "Needs adb (android-tools / android-sdk-platform-tools)."; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fL --progress-bar https://github.com/FlorianHauber/homemusic/releases/latest/download/homemusic.apk -o "$TMP/homemusic.apk"
adb install -r "$TMP/homemusic.apk"
