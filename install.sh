#!/usr/bin/env bash
# homemusic for Linux: downloads the latest release from GitHub and installs it
# into ~/.local (GTK 3 and libmpv come from your package manager if missing).
#   curl -fsSL https://raw.githubusercontent.com/FlorianHauber/homemusic/main/install.sh | bash
#   ... | bash -s remove      uninstall
set -euo pipefail
REPO=FlorianHauber/homemusic
URL="https://github.com/$REPO/releases/latest/download/homemusic-linux.tar.gz"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
[ "$(uname -m)" = x86_64 ] || { echo "Only x86_64 Linux builds exist."; exit 1; }
echo "==> Downloading $URL"
curl -fL --progress-bar "$URL" -o "$TMP/homemusic-linux.tar.gz"
tar xzf "$TMP/homemusic-linux.tar.gz" -C "$TMP"
bash "$TMP/homemusic-linux/install.sh" "$@"
