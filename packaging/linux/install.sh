#!/usr/bin/env bash
# homemusic desktop app installer (Debian/Ubuntu, Arch/Manjaro/EndeavourOS, Fedora).
# Installs for the current user into ~/.local (no root needed except for the
# two system libraries GTK 3 and libmpv). Run again to update; ./install.sh remove
# uninstalls (your downloads/login in ~/.local/share/at.homemusic.homemusic stay).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=$HOME/.local/opt/homemusic
APPS=$HOME/.local/share/applications
ICON=$HOME/.local/share/icons/hicolor/scalable/apps
BIN=$HOME/.local/bin

if [ "${1:-}" = remove ]; then
    rm -rf "$DEST" "$APPS/at.homemusic.homemusic.desktop" "$ICON/at.homemusic.homemusic.svg" "$BIN/homemusic-desktop"
    echo "homemusic desktop removed."
    exit 0
fi

no_libmpv2() {
    echo "!! homemusic needs libmpv.so.2 (mpv 0.35 or newer). This system only offers an"
    echo "!! older libmpv (Ubuntu 22.04 and Linux Mint 21 ship libmpv1 = mpv 0.34)."
    echo "!! Use Ubuntu 24.04, Linux Mint 22, Debian 12, Fedora or Arch, or the web player"
    echo "!! at https://hauber.beer."
    exit 1
}
LIBS=$(ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null || true)
need() { [[ "$LIBS" != *"$1"* ]]; }
if need libmpv.so.2 || need libgtk-3.so.0 || need libGLESv2.so.2 || need libEGL.so.1; then
    echo "==> Installing system libraries (GTK 3, libmpv, OpenGL ES) - sudo asks for your password"
    if command -v pacman >/dev/null; then
        sudo pacman -S --needed --noconfirm gtk3 mpv mesa
    elif command -v apt-get >/dev/null; then
        sudo apt-get update -qq
        apt-cache show libmpv2 >/dev/null 2>&1 || no_libmpv2
        sudo apt-get install -y libgtk-3-0 libmpv2 libegl1 libgles2
    elif command -v dnf >/dev/null; then
        sudo dnf install -y gtk3 mpv-libs mesa-libEGL mesa-libGLES
    elif command -v zypper >/dev/null; then
        sudo zypper install -y libgtk-3-0 libmpv2 libEGL1 libGLESv2-2
    else
        echo "!! Install GTK 3 and libmpv (libmpv.so.2) with your package manager, then run this again."
        exit 1
    fi
fi
LIBS=$(ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null || true)
need libmpv.so.2 && no_libmpv2
# Refuse to install a bundle that cannot start here (missing library or a
# GLib/GTK too old for it); the app would otherwise just not open.
MISSING=$(ldd -r "$HERE/bundle/homemusic" 2>&1 | grep -E "not found|undefined symbol" | sort -u || true)
if [ -n "$MISSING" ]; then
    echo "!! homemusic cannot run on this system, these libraries or symbols are missing:"
    echo "$MISSING" | sed 's/^/!!   /'
    exit 1
fi
command -v xdg-open >/dev/null || echo "(tip: install xdg-utils so links open in your browser)"

echo "==> Installing to $DEST"
mkdir -p "$DEST" "$APPS" "$ICON" "$BIN"
rm -rf "$DEST.new" && cp -r "$HERE/bundle" "$DEST.new"
rm -rf "$DEST" && mv "$DEST.new" "$DEST"
cp "$HERE/homemusic.svg" "$ICON/at.homemusic.homemusic.svg"
ln -sf "$DEST/homemusic" "$BIN/homemusic-desktop"
cat > "$APPS/at.homemusic.homemusic.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=homemusic
GenericName=Music player
Comment=Your home server's music, movies and Homie AI
Exec=$DEST/homemusic
Icon=at.homemusic.homemusic
Terminal=false
Categories=AudioVideo;Audio;Player;
Keywords=music;player;homie;
StartupWMClass=at.homemusic.homemusic
EOF
update-desktop-database "$APPS" 2>/dev/null || true
gtk-update-icon-cache -q "$HOME/.local/share/icons/hicolor" 2>/dev/null || true

echo
echo "Done. Start 'homemusic' from your app menu (or run homemusic-desktop)."
echo "Log in with your music account (server https://hauber.beer, works from anywhere)."
echo "Updates install from inside the app (Settings > Check for updates)."
