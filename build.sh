#!/usr/bin/env bash
# Build homemusic (Android APK, Linux, web player) on the laptop and publish it
# to the homeserver. Usage:  ./build.sh            build + publish everything
#                            ./build.sh apk|linux|web   one target, still publishes
# Bump `version:` in pubspec.yaml first (the +N build number decides updates).
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/flutter/bin:$PATH" JAVA_HOME=/usr/lib/jvm/java-21-openjdk
HOST=homeserver
DEST=music
VER=$(grep '^version:' pubspec.yaml | sed 's/version: *//')
NAME=${VER%+*}
CODE=${VER#*+}
WHAT=${1:-all}
OUT=$(mktemp -d)

if [[ $WHAT == all || $WHAT == apk ]]; then
  flutter build apk --release --target-platform android-arm,android-arm64
  scp build/app/outputs/flutter-apk/app-release.apk "$HOST:$DEST/apk/homemusic.apk.new"
  ssh "$HOST" "cd $DEST/apk && mv homemusic.apk.new homemusic.apk && echo '{\"versionCode\": $CODE, \"versionName\": \"$NAME\"}' > version.json"
fi

if [[ $WHAT == all || $WHAT == linux ]]; then
  flutter build linux --release
  mkdir -p "$OUT/homemusic-linux"
  cp packaging/linux/install.sh packaging/linux/homemusic.svg "$OUT/homemusic-linux/"
  cp -r build/linux/x64/release/bundle "$OUT/homemusic-linux/bundle"
  tar czf "$OUT/homemusic-linux.tar.gz" -C "$OUT" homemusic-linux
  scp "$OUT/homemusic-linux.tar.gz" "$HOST:$DEST/apk/homemusic-linux.tar.gz.new"
  ssh "$HOST" "cd $DEST/apk && mv homemusic-linux.tar.gz.new homemusic-linux.tar.gz && echo '{\"versionCode\": $CODE, \"versionName\": \"$NAME\"}' > linux-version.json"
fi

if [[ $WHAT == all || $WHAT == web ]]; then
  flutter build web --release --base-href /player/ --no-wasm-dry-run
  ssh "$HOST" "rm -rf $DEST/web/site/player.new && mkdir -p $DEST/web/site/player.new"
  scp -rq build/web/. "$HOST:$DEST/web/site/player.new/"
  ssh "$HOST" "cd $DEST/web/site && rm -rf player.old && { [ -d player ] && mv player player.old || true; } && mv player.new player && rm -rf player.old"
fi

# keep the source on the server (no build output)
tar czf - --exclude=./build --exclude=./.dart_tool --exclude=./android/.gradle \
  --exclude=./linux/flutter/ephemeral --exclude=./.idea . |
  ssh "$HOST" "rm -rf $DEST/app.new && mkdir -p $DEST/app.new && tar xzf - -C $DEST/app.new && rm -rf $DEST/app && mv $DEST/app.new $DEST/app && chmod 600 $DEST/app/android/key.properties $DEST/app/android/keystore/homemusic.jks"
if [[ ${2:-} == release ]]; then
  git push origin HEAD
  APKS=build/app/outputs/flutter-apk/app-release.apk
  cp "$APKS" "$OUT/homemusic.apk"
  NOTES="Android: homemusic.apk. Linux: homemusic-linux.tar.gz or install.sh. iPhone: homemusic.ipa (built by GitHub in ~15 min)."
  gh release create "v$NAME" "$OUT/homemusic.apk" "$OUT/homemusic-linux.tar.gz" --title "homemusic $NAME" --notes "$NOTES"
fi
rm -rf "$OUT"
echo "published $NAME ($CODE)"
