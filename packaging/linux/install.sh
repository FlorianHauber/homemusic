#!/usr/bin/env bash
# homemusic desktop app installer. Installs for the current user into ~/.local.
# Missing system libraries (GTK 3, libmpv 2, OpenGL ES / EGL, fonts) are installed
# with the system's package manager; sudo asks for your password once.
# Tested in clean containers: Debian 12, Ubuntu 22.04 and 24.04, Fedora 41, Arch and
# openSUSE Tumbleweed (Void: package names only, untested). Systems too old for the native app (Ubuntu 22.04 / Mint 21) get
# the web player as an app window instead.
#   ./install.sh          install or update
#   ./install.sh remove   uninstall (login and downloads in ~/.local/share/at.homemusic.homemusic stay)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=$HOME/.local/opt/homemusic
APPS=$HOME/.local/share/applications
ICON=$HOME/.local/share/icons/hicolor/scalable/apps
BIN=$HOME/.local/bin
say() { echo "==> $*"; }
die() { echo "!! $*" >&2; exit 1; }

if [ "${1:-}" = remove ]; then
    rm -rf "$DEST" "$APPS/at.homemusic.homemusic.desktop" "$ICON/at.homemusic.homemusic.svg" "$BIN/homemusic-desktop"
    echo "homemusic desktop removed."
    exit 0
fi

[ "$(uname -m)" = x86_64 ] || die "homemusic for Linux exists for x86_64 only. Use the web player: https://hauber.beer/player/"

# root runs the package manager directly; everyone else through sudo (or doas)
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null; then SUDO=sudo
    elif command -v doas >/dev/null; then SUDO=doas
    fi
fi
asroot() {
    if [ "$(id -u)" -eq 0 ]; then "$@"
    elif [ -n "$SUDO" ]; then $SUDO "$@"
    else die "Need root rights to install system libraries, but sudo/doas is missing. Run: su -c '$*'"
    fi
}

# Libraries the app links against (from readelf on the bundle). Plugin libraries
# are checked too; libdartjni.so is Android-only code and never loaded on Linux.
missing_libs() {
    local f out=""
    for f in "$HERE/bundle/homemusic" "$HERE"/bundle/lib/*.so; do
        case "$f" in *libdartjni.so|*libapp.so) continue ;; esac
        out+=$(LD_LIBRARY_PATH="$HERE/bundle/lib" ldd "$f" 2>/dev/null | awk '/not found/ {print $1}')$'\n'
    done
    echo "$out" | sort -u | sed '/^$/d'
}

# Web player as an app window: for systems whose libraries are too old for the
# native app (Ubuntu 22.04 / Mint 21: no libmpv2, glibc 2.35). Same features.
install_webapp() {
    local url=https://hauber.beer/player/ exec="" b
    for b in chromium chromium-browser google-chrome-stable google-chrome brave-browser microsoft-edge vivaldi; do
        if command -v "$b" >/dev/null; then exec="$b --app=$url --class=homemusic"; break; fi
    done
    [ -n "$exec" ] || exec="xdg-open $url"
    mkdir -p "$APPS" "$ICON" "$BIN"
    rm -rf "$DEST"
    cp "$HERE/homemusic.svg" "$ICON/at.homemusic.homemusic.svg"
    printf '#!/bin/sh\nexec %s\n' "$exec" > "$BIN/homemusic-desktop"
    chmod +x "$BIN/homemusic-desktop"
    cat > "$APPS/at.homemusic.homemusic.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=homemusic
GenericName=Music player
Comment=Your home server's music, movies and Homie AI (web player)
Exec=$exec
Icon=at.homemusic.homemusic
Terminal=false
Categories=AudioVideo;Audio;Player;
StartupWMClass=homemusic
EOF
    update-desktop-database "$APPS" 2>/dev/null || true
    echo
    echo "This system is too old for the native app (it needs libmpv 2 and glibc 2.36+)."
    echo "Installed homemusic as a web app instead: same features, opens from your app menu."
    exit 0
}

install_deps() {
    if command -v apt-get >/dev/null; then
        export DEBIAN_FRONTEND=noninteractive
        asroot apt-get update
        apt-cache show libmpv2 >/dev/null 2>&1 || install_webapp
        asroot apt-get install -y libgtk-3-0 libmpv2 libegl1 libgles2 libwayland-egl1 libepoxy0 \
            fonts-dejavu-core fonts-noto-color-emoji xdg-utils
    elif command -v pacman >/dev/null; then
        # -Syu: Arch does not support installing packages against an old database
        asroot pacman -Syu --needed --noconfirm gtk3 mpv mesa libepoxy ttf-dejavu noto-fonts-emoji xdg-utils
    elif command -v dnf >/dev/null; then
        if ! dnf -q list --available mpv-libs >/dev/null 2>&1 && ! rpm -q mpv-libs >/dev/null 2>&1; then
            say "Enabling RPM Fusion (mpv)"
            asroot dnf install -y "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm"
        fi
        asroot dnf install -y gtk3 mpv-libs mesa-libEGL mesa-libGLES libepoxy dejavu-sans-fonts \
            google-noto-color-emoji-fonts xdg-utils
    elif command -v zypper >/dev/null; then
        asroot zypper --non-interactive refresh
        asroot zypper --non-interactive install libgtk-3-0 libmpv2 Mesa-libEGL1 Mesa-libGLESv2-2 libepoxy0 \
            dejavu-fonts noto-coloremoji-fonts xdg-utils
    elif command -v xbps-install >/dev/null; then
        asroot xbps-install -Sy gtk+3 mpv libmpv mesa libepoxy dejavu-fonts-ttf noto-fonts-emoji xdg-utils
    else
        die "Unknown package manager. Install GTK 3 and libmpv 2 (mpv 0.35+), then run this again."
    fi
}

MISSING=$(missing_libs)
if [ -n "$MISSING" ] || ! fc-list 2>/dev/null | grep -qi .; then
    say "Installing system libraries ($(echo $MISSING | tr '\n' ' '))"
    [ -n "$SUDO" ] && [ "$(id -u)" -ne 0 ] && echo "   sudo asks for your password"
    install_deps
    MISSING=$(missing_libs)
fi
if [ -n "$MISSING" ]; then
    echo "!! Still missing after the install: $(echo $MISSING | tr '\n' ' ')"
    install_webapp
fi

say "Installing to $DEST"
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
