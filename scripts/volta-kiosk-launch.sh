#!/bin/bash
# Launches Volta OS inside a minimal Wayland kiosk compositor (cage) with XWayland.
# Intended to be started automatically on tty1 (no GNOME/GDM overhead).
set -euo pipefail

VOLTA_ROOT="${VOLTA_DIR:-$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)}"
export VOLTA_DIR="$VOLTA_ROOT"

# Wait briefly for PipeWire user audio socket so volume/Bluetooth audio are ready on boot
for _ in $(seq 1 20); do
    [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/pipewire-0" ] && break
    sleep 0.1
done

# Prefer a locally built binary; fall back to an AppImage in VOLTA_ROOT if present
LAUNCH_CMD=()
BIN=$(ls -t "$VOLTA_ROOT"/build/VoltaOS "$VOLTA_ROOT"/build/*/VoltaOS 2>/dev/null | head -1 || true)
if [ -n "$BIN" ] && [ -x "$BIN" ]; then
    LAUNCH_CMD=("$BIN")
else
    APPIMAGE=$(ls -t "$VOLTA_ROOT"/VoltaOS-*.AppImage 2>/dev/null | head -1 || true)
    if [ -n "$APPIMAGE" ] && [ -x "$APPIMAGE" ]; then
        LAUNCH_CMD=("$APPIMAGE")
    else
        echo "[volta-kiosk] No VoltaOS binary or AppImage found in $VOLTA_ROOT" >&2
        exit 1
    fi
fi

# VoltaOS uses XWayland (xcb) so QtVirtualKeyboard works cleanly; xcb_glx avoids Mesa iris/MapLibre EGL crashes on Intel GPUs.
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-xcb}"
export QT_XCB_GL_INTEGRATION="${QT_XCB_GL_INTEGRATION:-xcb_glx}"
export QT_WAYLAND_CLIENT_BUFFER_INTEGRATION="${QT_WAYLAND_CLIENT_BUFFER_INTEGRATION:-wayland-egl;linux-dmabuf-unstable-v1}"

# US units & Tahoe CAN defaults (override in ~/.config/volta-kiosk.env)
export VOLTA_SPEED_UNIT="${VOLTA_SPEED_UNIT:-mph}"
export VOLTA_CAN_IFACE="${VOLTA_CAN_IFACE:-can0}"
if [ -f "$HOME/.config/volta-kiosk.env" ]; then
    # shellcheck disable=SC1091
    source "$HOME/.config/volta-kiosk.env"
fi

# -d hides server-side window decorations; cage starts XWayland automatically when installed.
# Log stdout/stderr to /tmp/volta-kiosk.log for easy debugging over SSH or tty2.
exec /usr/bin/cage -d -- "${LAUNCH_CMD[@]}" "$@" > /tmp/volta-kiosk.log 2>&1
