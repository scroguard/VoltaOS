#!/bin/bash
# Runs ONCE on the first boot of a freshly installed Debian 13 system.
# Clones VoltaOS, runs scripts/setup-dell-kiosk.sh, cleans up, and reboots into Volta OS kiosk.
set -euo pipefail

LOG="/var/log/volta-firstboot.log"
DONE_FLAG="/var/lib/volta-firstboot.done"
exec > >(tee -a "$LOG") 2>&1

if [ -f "$DONE_FLAG" ]; then
    echo "[volta-firstboot] Already completed."
    exit 0
fi

# Defaults (overridden by /etc/volta-install.conf written during preseed)
VOLTA_USER="volta"
VOLTA_REPO="https://github.com/scroguard/VoltaOS.git"
VOLTA_BRANCH="main"
VOLTA_INSTALL_MODE="source"
if [ -f /etc/volta-install.conf ]; then
    # shellcheck disable=SC1091
    source /etc/volta-install.conf
fi

VOLTA_HOME="$(getent passwd "$VOLTA_USER" | cut -d: -f6)"
VOLTA_DIR="$VOLTA_HOME/volta_os"

echo "================================================================"
echo "  Volta OS First-Boot Provisioning"
echo "  User: $VOLTA_USER | Repo: $VOLTA_REPO ($VOLTA_BRANCH)"
echo "  Log:  $LOG"
echo "================================================================"

echo "==> Waiting for network connectivity..."
ONLINE=0
for i in $(seq 1 60); do
    if curl -fsSL --max-time 5 https://deb.debian.org >/dev/null 2>&1; then
        ONLINE=1
        break
    fi
    echo "    Waiting for internet ($i/60)... (plug in Ethernet or configure Wi-Fi via nmtui)"
    sleep 2
done

if [ "$ONLINE" -ne 1 ]; then
    echo "ERROR: No internet connection after 120s."
    echo "Connect Ethernet (or run 'nmtui' on tty2) and run: sudo systemctl start volta-firstboot.service"
    exit 1
fi

echo "==> Cloning VoltaOS into $VOLTA_DIR..."
if [ ! -d "$VOLTA_DIR/.git" ]; then
    sudo -u "$VOLTA_USER" git clone --branch "$VOLTA_BRANCH" "$VOLTA_REPO" "$VOLTA_DIR"
else
    sudo -u "$VOLTA_USER" git -C "$VOLTA_DIR" pull --ff-only
fi

echo "==> Running Dell SFF fast-boot kiosk & CAN bus installer (--$VOLTA_INSTALL_MODE)..."
export DEBIAN_FRONTEND=noninteractive
sudo -u "$VOLTA_USER" -H bash -lc "cd '$VOLTA_DIR' && ./scripts/setup-dell-kiosk.sh --$VOLTA_INSTALL_MODE"

echo "==> Marking first-boot provisioning complete and removing temporary passwordless sudo..."
touch "$DONE_FLAG"
rm -f /etc/sudoers.d/90-volta-nopasswd
systemctl disable volta-firstboot.service || true

echo "================================================================"
echo "  Volta OS installation complete! Rebooting in 5 seconds..."
echo "================================================================"
sleep 5
reboot
