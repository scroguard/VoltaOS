#!/bin/bash
# Installs official Qt 6.11.1 (linux_gcc_64) into ~/Qt/6.11.1/gcc_64 via aqtinstall.
#
# Why Qt 6.11.1 on Debian 13 ("Trixie") x86_64:
#   1. Debian 13 ships Qt 6.8.2 without Qt6LocationPrivate headers (required to compile maplibre-native-qt).
#   2. VoltaOS already bundles a prebuilt x86_64 MapLibre plugin in third_party/maplibre/ compiled for Qt 6.11.1.
#   3. Installing Qt 6.11.1 via aqtinstall takes ~1 minute, requires no Qt account, and matches upstream 1:1.
#
# Usage:
#   ./scripts/install-qt611.sh           # skips download if ~/Qt/6.11.1/gcc_64 already exists
#   ./scripts/install-qt611.sh --force   # re-downloads/repairs Qt 6.11.1
set -euo pipefail

QT_VER="6.11.1"
QT_ARCH="linux_gcc_64"
QT_DIR="$HOME/Qt/$QT_VER/gcc_64"
FORCE=0

for arg in "$@"; do
    case "$arg" in
        --force) FORCE=1 ;;
        -h|--help)
            echo "Usage: $0 [--force]"
            exit 0
            ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

say() { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
die() { printf '\n\033[1;31mError: %s\033[0m\n' "$1" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] && die "Run as your normal user, not root (installs into ~/Qt)."
[ "$(uname -m)" = "x86_64" ] || die "Official Qt 6.11.1 prebuilt binaries are x86_64 only (detected $(uname -m))."

say "1/3  Installing Debian 13 runtime libraries needed by Qt 6.11.1 & MapLibre"
sudo DEBIAN_FRONTEND=noninteractive apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    python3 python3-pip \
    libgl-dev libegl-dev libopengl0 \
    libxkbcommon0 libxkbcommon-x11-0 \
    libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0 libxcb-render-util0 \
    libxcb-shape0 libxcb-xinerama0 libxcb-xkb1 libxcb-glx0 libxcb-shm0 \
    libxcb-sync1 libxcb-xfixes0 libxcb-render0 libxcb-cursor0 \
    libnss3 libnspr4 libxtst6 libxdamage1 libxcomposite1 libxrandr2 libxfixes3 \
    libpulse0 libcups2t64 libdbus-1-3 libicu76 libfontconfig1 libfreetype6

if [ "$FORCE" -eq 0 ] && [ -f "$QT_DIR/lib/cmake/Qt6/Qt6Config.cmake" ] && [ -f "$QT_DIR/lib/libQt6WebEngineQuick.so.6" ] && [ -f "$QT_DIR/lib/libQt6Location.so.6" ] && [ -f "$QT_DIR/lib/libQt6QuickTimeline.so.6" ]; then
    say "Qt $QT_VER already installed at $QT_DIR (use --force to reinstall)"
    exit 0
fi

say "2/3  Installing/upgrading aqtinstall (CLI Qt binary downloader)"
pip install --user --break-system-packages --upgrade aqtinstall \
    || pip install --user --upgrade aqtinstall

say "3/3  Downloading Qt $QT_VER ($QT_ARCH) + VoltaOS modules into $HOME/Qt"
mkdir -p "$HOME/Qt"
# Core + all addons + qtwebengine extension required by CMakeLists.txt & QML modules
python3 -m aqt install-qt linux desktop "$QT_VER" "$QT_ARCH" \
    -O "$HOME/Qt" \
    -m qt5compat qtimageformats qtlocation qtmultimedia qtpositioning \
       qtquick3d qtquicktimeline qtshadertools qtvirtualkeyboard qtwaylandcompositor \
       qtwebchannel qtwebengine qtwebsockets

if [ ! -f "$QT_DIR/lib/cmake/Qt6/Qt6Config.cmake" ]; then
    die "Qt $QT_VER installation did not produce $QT_DIR/lib/cmake/Qt6/Qt6Config.cmake"
fi

say "Qt $QT_VER installed successfully at $QT_DIR!"
echo "Rebuild VoltaOS against Qt $QT_VER with:  ./install.sh"
