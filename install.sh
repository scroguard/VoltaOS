#!/bin/bash
# Guided installation of Volta OS (Debian / Ubuntu).
# Usage:  ./install.sh
set -e
DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
cd "$DIR"

say() { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
die() { printf '\n\033[1;31mError: %s\033[0m\n' "$1" >&2; exit 1; }

command -v apt >/dev/null || die "Debian or Ubuntu required (apt not found)."
[ "$(id -u)" -eq 0 ] && die "do not run it as root: it asks for the password only when needed."

# Qt: if installed with the official installer in ~/Qt it uses that, otherwise it uses the system packages
QTPREFIX=""
if [ -d "$HOME/Qt" ]; then
    QTPREFIX=$(ls -d "$HOME"/Qt/6.*/gcc_64 2>/dev/null | sort -V | tail -1 || true)
fi

say "1/4  System packages (asks for the password)"
PKGS="build-essential cmake pkg-config git mpv libwayland-dev wayland-protocols libx11-dev \
libusb-1.0-0-dev libavcodec-dev libavutil-dev libssl-dev libprotobuf-dev protobuf-compiler \
python3 python3-pip python3-dbus python3-gi network-manager bluez bluez-obexd pipewire-pulse"
if [ -z "$QTPREFIX" ]; then
    PKGS="$PKGS qt6-base-dev qt6-base-private-dev qt6-declarative-dev qt6-declarative-private-dev qt6-quick3d-dev \
qt6-webengine-dev qt6-multimedia-dev qt6-websockets-dev qt6-positioning-dev qt6-location-dev \
qt6-virtualkeyboard-dev qt6-wayland-dev qt6-wayland-dev-tools qt6-wayland qt6-tools-dev qt6-l10n-tools \
libqt6opengl6-dev qt6-5compat-dev qt6-svg-dev qt6-image-formats-plugins \
qml6-module-qtcore qml6-module-qtquick-window qml6-module-qtquick-controls qml6-module-qtquick-dialogs \
qml6-module-qtquick-layouts qml6-module-qtquick-effects qml6-module-qtquick-shapes \
qml6-module-qtquick-virtualkeyboard qml6-module-qtquick3d qml6-module-qtquick3d-assetutils \
qml6-module-qtquick3d-helpers qml6-module-qtwebengine qml6-module-qtwebsockets \
qml6-module-qtwayland-compositor qml6-module-qtmultimedia qml6-module-qtlocation \
qml6-module-qtpositioning qml6-module-qt5compat-graphicaleffects"
fi
sudo DEBIAN_FRONTEND=noninteractive apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $PKGS

say "2/4  Python libraries"
pip install --user --break-system-packages -r requirements.txt \
    || pip install --user -r requirements.txt

say "3/4  Building (it can take several minutes)"
CMAKE_ARGS="-DCMAKE_BUILD_TYPE=Release"
if [ -n "$QTPREFIX" ]; then
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_PREFIX_PATH=$QTPREFIX"
    # If an earlier build used Debian's system Qt (e.g. 6.8.2), clear stale CMake cache cleanly
    if [ -f build/Release/CMakeCache.txt ] && ! grep -q "Qt6_DIR:PATH=$QTPREFIX" build/Release/CMakeCache.txt; then
        echo "Switching CMake cache to $QTPREFIX..."
        rm -rf build/Release/CMakeCache.txt build/Release/CMakeFiles
    fi
fi
cmake -B build/Release $CMAKE_ARGS
cmake --build build/Release -j"$(nproc)"

say "4/4  Icon in the applications menu"
mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/volta-os.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Volta OS
Comment=In-car interface
Exec=$DIR/start.sh
Terminal=false
Categories=Utility;
DESK

say "Done!"
echo "Start it from the applications menu (Volta OS) or with:  ./start.sh"
echo "On first launch the guided setup helps you create the free keys."
