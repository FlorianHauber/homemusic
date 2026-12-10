#!/usr/bin/env bash
# homemusic for Linux: downloads the newest build and installs it into ~/.local.
# Missing system libraries are installed with your package manager (sudo asks once).
#   curl -fsSL https://raw.githubusercontent.com/FlorianHauber/homemusic/main/install.sh | bash
#   ... | bash -s remove      uninstall
set -euo pipefail
# the home server always has the newest build; GitHub releases are the fallback
URLS=(https://hauber.beer/dl/homemusic-linux.tar.gz
      https://github.com/FlorianHauber/homemusic/releases/latest/download/homemusic-linux.tar.gz)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
[ "$(uname -m)" = x86_64 ] || { echo "Only x86_64 Linux builds exist. Web player: https://hauber.beer/player/"; exit 1; }
command -v curl >/dev/null || { echo "Install curl first."; exit 1; }
for url in "${URLS[@]}"; do
    echo "==> Downloading $url"
    if curl -fL --progress-bar "$url" -o "$TMP/homemusic-linux.tar.gz" && tar tzf "$TMP/homemusic-linux.tar.gz" >/dev/null 2>&1; then
        break
    fi
    rm -f "$TMP/homemusic-linux.tar.gz"
done
[ -f "$TMP/homemusic-linux.tar.gz" ] || { echo "!! Download failed. Check the internet connection."; exit 1; }
tar xzf "$TMP/homemusic-linux.tar.gz" -C "$TMP"
bash "$TMP/homemusic-linux/install.sh" "$@"
