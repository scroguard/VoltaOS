#!/bin/bash
# Fast-boot kiosk provisioning for Volta OS on a Dell SFF PC running minimal Debian 13 ("Trixie").
#
# Run as your normal (non-root) user after installing Debian 13 netinst with NO desktop environment:
#   ./scripts/setup-dell-kiosk.sh            # installs runtime + kiosk + CAN + builds from source
#   ./scripts/setup-dell-kiosk.sh --appimage # skips source build (uses VoltaOS-*.AppImage in repo root)
set -euo pipefail

DIR="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
cd "$DIR"

MODE="source"
for arg in "$@"; do
    case "$arg" in
        --appimage) MODE="appimage" ;;
        --source)   MODE="source" ;;
        -h|--help)
            echo "Usage: $0 [--source | --appimage]"
            exit 0
            ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

say() { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
die() { printf '\n\033[1;31mError: %s\033[0m\n' "$1" >&2; exit 1; }

command -v apt >/dev/null || die "Debian 13 (apt) required."
[ "$(id -u)" -eq 0 ] && die "Run as your normal user, not root (sudo will be prompted when needed)."
USER_NAME="$(id -un)"

say "1/7  Installing lightweight Wayland kiosk (cage + XWayland), graphics, audio, Bluetooth, and CAN packages"
sudo DEBIAN_FRONTEND=noninteractive apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    cage xwayland seatd \
    libgl1 libegl1 libopengl0 libgbm1 libdrm2 libgl1-mesa-dri libegl-mesa0 libglx-mesa0 mesa-vulkan-drivers \
    libx11-6 libx11-xcb1 libxcb1 libxcb-dri3-0 libxcb-cursor0 \
    libfontconfig1 libfreetype6 libexpat1 \
    libwayland-client0 libwayland-server0 \
    libasound2t64 libusb-1.0-0 libcom-err2 libfuse2t64 \
    pipewire-audio libspa-0.2-bluetooth pipewire-alsa pipewire-pulse wireplumber pulseaudio-utils \
    bluez bluez-obexd network-manager wpasupplicant rfkill wireless-regdb polkitd mpv \
    can-utils iproute2 \
    python3 python3-pip python3-dbus python3-gi python3-can python3-numpy \
    git curl

# Wi-Fi & Bluetooth hardware firmware (Intel, Realtek, Qualcomm/Atheros, USB dongles)
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    firmware-iwlwifi firmware-realtek firmware-atheros firmware-misc-nonfree || \
    echo "[warn] Some non-free-firmware packages could not be installed (check non-free-firmware repo)."

# Ensure user can access DRM/input/audio/video/dialout (USB GPS), Bluetooth, and NetworkManager
sudo usermod -aG video,render,audio,input,dialout,plugdev,bluetooth,netdev "$USER_NAME" || true

say "2/7  Installing Python service dependencies"
pip install --user --break-system-packages -r "$DIR/requirements.txt"

if [ "$MODE" = "source" ]; then
    say "3/7  Installing Qt 6.11.1 (for native MapLibre maps) and compiling Volta OS from source"
    if [ "$(uname -m)" = "x86_64" ]; then
        "$DIR/scripts/install-qt611.sh"
    fi
    "$DIR/install.sh"
else
    say "3/7  Skipping source build (--appimage mode)"
    echo "Place VoltaOS-*-x86_64.AppImage in $DIR and chmod +x it."
fi

say "4/7  Installing udev rules (Android Auto USB + DSD TECH SH-C30A SocketCAN)"
sudo cp "$DIR/packaging/51-volta-android-auto.rules" /etc/udev/rules.d/
sudo cp "$DIR/packaging/52-volta-canbus.rules" /etc/udev/rules.d/
sudo cp "$DIR/packaging/kiosk/volta-can@.service" /etc/systemd/system/

if [ ! -f /etc/default/volta-can ]; then
    sudo tee /etc/default/volta-can >/dev/null <<'EOF'
# 2007 Chevrolet Tahoe (GMT900) High-Speed GMLAN (OBD-II Pins 6 & 14)
CAN_BITRATE=500000
# Safe passive mode: never transmits onto the vehicle bus
CAN_LISTEN_ONLY=on
EOF
fi

sudo systemctl daemon-reload
sudo udevadm control --reload-rules
sudo udevadm trigger

say "5/7  Configuring Wi-Fi permissions, BlueZ Car Audio profile, and PipeWire/WirePlumber"
sudo mkdir -p /etc/wireplumber/wireplumber.conf.d /etc/polkit-1/rules.d
sudo cp "$DIR/packaging/kiosk/50-volta-bluetooth.conf" /etc/wireplumber/wireplumber.conf.d/
sudo cp "$DIR/packaging/kiosk/50-volta-net-bt.rules" /etc/polkit-1/rules.d/

# Configure BlueZ as a Car Audio receiver (Class 0x200420) with AutoEnable + FastConnectable
if [ -f /etc/bluetooth/main.conf ]; then
    sudo cp -n /etc/bluetooth/main.conf /etc/bluetooth/main.conf.volta-bak || true
    sudo python3 - <<'PY'
from pathlib import Path
import re

p = Path("/etc/bluetooth/main.conf")
txt = p.read_text(encoding="utf-8")

def set_kv(text, section, key, value):
    sec_re = re.compile(rf"(^\[{re.escape(section)}\]\s*$)", re.M)
    m = sec_re.search(text)
    if not m:
        return text.rstrip() + f"\n\n[{section}]\n{key} = {value}\n"
    start = m.end()
    next_sec = re.search(r"^\[[^\]]+\]\s*$", text[start:], re.M)
    end = start + next_sec.start() if next_sec else len(text)
    body = text[start:end]
    key_re = re.compile(rf"^[#\s]*{re.escape(key)}\s*=.*$", re.M)
    if key_re.search(body):
        body = key_re.sub(f"{key} = {value}", body, count=1)
    else:
        body = f"\n{key} = {value}" + body
    return text[:start] + body + text[end:]

txt = set_kv(txt, "General", "Class", "0x200420")
txt = set_kv(txt, "General", "FastConnectable", "true")
txt = set_kv(txt, "General", "ControllerMode", "dual")
txt = set_kv(txt, "Policy", "AutoEnable", "true")
p.write_text(txt, encoding="utf-8")
PY
fi

sudo rfkill unblock wifi bluetooth 2>/dev/null || true
sudo systemctl enable --now NetworkManager bluetooth polkit 2>/dev/null || sudo systemctl enable --now NetworkManager bluetooth
sudo loginctl enable-linger "$USER_NAME" 2>/dev/null || true
systemctl --user enable pipewire pipewire-pulse wireplumber || true

say "6/7  Configuring passwordless tty1 autologin directly into Volta OS (cage kiosk)"
chmod +x "$DIR/scripts/volta-kiosk-launch.sh"
sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
sudo tee /etc/systemd/system/getty@tty1.service.d/autologin.conf >/dev/null <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $USER_NAME --noclear %I \$TERM
EOF

# Add guarded tty1 kiosk launcher to ~/.profile (only runs on tty1 when no graphical display is active)
PROFILE="$HOME/.profile"
MARKER="# >>> VOLTA_OS_KIOSK >>>"
if ! grep -q "$MARKER" "$PROFILE" 2>/dev/null; then
    cat >> "$PROFILE" <<EOF

$MARKER
if [ -z "\${WAYLAND_DISPLAY:-}" ] && [ -z "\${DISPLAY:-}" ] && [ "\$(tty 2>/dev/null)" = "/dev/tty1" ]; then
    exec "$DIR/scripts/volta-kiosk-launch.sh"
fi
# <<< VOLTA_OS_KIOSK <<<
EOF
fi

say "7/7  Applying fast-boot optimizations (GRUB timeout=0, non-blocking network)"
sudo systemctl mask NetworkManager-wait-online.service 2>/dev/null || true
sudo systemctl mask systemd-networkd-wait-online.service 2>/dev/null || true
sudo systemctl set-default multi-user.target

if [ -f /etc/default/grub ]; then
    sudo cp /etc/default/grub /etc/default/grub.volta-bak
    sudo sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=0/' /etc/default/grub
    sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="quiet loglevel=3 systemd.show_status=auto"/' /etc/default/grub
    sudo update-grub
fi

say "Setup complete!"
echo "Next steps:"
echo "  1. Reboot into Volta OS kiosk:   sudo reboot"
echo "  2. Switch to tty2 (Ctrl+Alt+F2) or SSH anytime for maintenance."
echo "  3. Verify boot timing with:      systemd-analyze && systemd-analyze critical-chain"
echo "  4. Test SH-C30A on Tahoe HS-CAN: candump can0"
echo "  5. Bench-test CAN UI simulator:  echo 'export VOLTA_CAN_SIM=1' >> ~/.config/volta-kiosk.env"
