#!/bin/bash
# Builds a bootable hybrid UEFI+BIOS Debian 13 ("Trixie") amd64 preseeded installer ISO
# that installs minimal Debian 13 and automatically runs Volta OS first-boot provisioning.
#
# Runs natively on Linux if xorriso is installed, or automatically inside Docker on macOS/Linux
# (works from any drive path, including external macOS volumes not shared with Docker).
#
# Optional environment overrides:
#   VOLTA_USER=volta
#   VOLTA_PASSWORD=volta
#   VOLTA_HOSTNAME=volta-tahoe
#   VOLTA_TIMEZONE=America/Chicago
#   VOLTA_REPO=https://github.com/scroguard/VoltaOS.git
#   VOLTA_BRANCH=main
#   VOLTA_INSTALL_MODE=source   # or appimage
#   OUT_ISO=build/VoltaOS-Debian13-amd64-installer.iso
set -euo pipefail

DIR="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
cd "$DIR"

OUT_ISO="${OUT_ISO:-build/VoltaOS-Debian13-amd64-installer.iso}"

# If xorriso is missing locally (e.g. macOS), run inside our Debian 13 Docker builder
if ! command -v xorriso >/dev/null 2>&1; then
    if ! command -v docker >/dev/null 2>&1; then
        echo "Error: neither 'xorriso' nor 'docker' is installed." >&2
        exit 1
    fi
    IMAGE="voltaos-iso-builder:debian13"
    CACHE_VOL="voltaos-iso-cache"
    echo "==> Building Docker ISO builder image ($IMAGE)..."
    docker build -q -t "$IMAGE" -f "$DIR/packaging/iso/Dockerfile" "$DIR/packaging/iso" >/dev/null

    CID="$(docker create \
        -v "$CACHE_VOL:/work/build/iso-cache" \
        -e VOLTA_USER="${VOLTA_USER:-volta}" \
        -e VOLTA_PASSWORD="${VOLTA_PASSWORD:-volta}" \
        -e VOLTA_HOSTNAME="${VOLTA_HOSTNAME:-volta-tahoe}" \
        -e VOLTA_TIMEZONE="${VOLTA_TIMEZONE:-America/Chicago}" \
        -e VOLTA_REPO="${VOLTA_REPO:-https://github.com/scroguard/VoltaOS.git}" \
        -e VOLTA_BRANCH="${VOLTA_BRANCH:-main}" \
        -e VOLTA_INSTALL_MODE="${VOLTA_INSTALL_MODE:-source}" \
        -e OUT_ISO="/work/build/out.iso" \
        "$IMAGE" /work/scripts/build-installer-iso.sh)"
    trap 'docker rm -f "$CID" >/dev/null 2>&1 || true' EXIT

    # Stage only the small ISO builder scripts/configs into the container (avoids macOS volume-sharing & xattr issues)
    COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -cf - scripts/build-installer-iso.sh packaging/iso 2>/dev/null \
        | docker cp - "$CID:/work"

    echo "==> Running ISO builder inside Docker container..."
    docker start -a "$CID"

    mkdir -p "$(dirname "$OUT_ISO")"
    echo "==> Copying finished ISO to $DIR/$OUT_ISO..."
    docker cp "$CID:/work/build/out.iso" "$OUT_ISO"
    docker cp "$CID:/work/build/out.iso.sha256" "$OUT_ISO.sha256"
    # Fix filename inside .sha256 to match host output name
    sed -i.bak "s|/work/build/out.iso|$(basename "$OUT_ISO")|" "$OUT_ISO.sha256" && rm -f "$OUT_ISO.sha256.bak"
    ls -lh "$OUT_ISO" "$OUT_ISO.sha256"
    exit 0
fi

VOLTA_USER="${VOLTA_USER:-volta}"
VOLTA_PASSWORD="${VOLTA_PASSWORD:-volta}"
VOLTA_HOSTNAME="${VOLTA_HOSTNAME:-volta-tahoe}"
VOLTA_TIMEZONE="${VOLTA_TIMEZONE:-America/Chicago}"
VOLTA_REPO="${VOLTA_REPO:-https://github.com/scroguard/VoltaOS.git}"
VOLTA_BRANCH="${VOLTA_BRANCH:-main}"
VOLTA_INSTALL_MODE="${VOLTA_INSTALL_MODE:-source}"

CACHE_DIR="$DIR/build/iso-cache"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/volta-iso.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$CACHE_DIR" "$(dirname "$OUT_ISO")"

BASE_URL="https://cdimage.debian.org/debian-cd/current/amd64/iso-cd"
echo "==> Resolving latest Debian 13 amd64 netinst ISO..."
SUM_LINE="$(curl -fsSL "$BASE_URL/SHA256SUMS" | grep -E '  debian-13\.[0-9]+\.[0-9]+-amd64-netinst\.iso$' | head -1)"
if [ -z "$SUM_LINE" ]; then
    echo "Error: Could not resolve Debian 13 amd64 netinst ISO from $BASE_URL/SHA256SUMS" >&2
    exit 1
fi
EXPECTED_SHA="$(echo "$SUM_LINE" | awk '{print $1}')"
ISO_NAME="$(echo "$SUM_LINE" | awk '{print $2}')"
BASE_ISO="$CACHE_DIR/$ISO_NAME"

if [ ! -f "$BASE_ISO" ] || [ "$(sha256sum "$BASE_ISO" | awk '{print $1}')" != "$EXPECTED_SHA" ]; then
    echo "==> Downloading $ISO_NAME..."
    curl -fL --progress-bar "$BASE_URL/$ISO_NAME" -o "$BASE_ISO.part"
    ACTUAL_SHA="$(sha256sum "$BASE_ISO.part" | awk '{print $1}')"
    if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
        rm -f "$BASE_ISO.part"
        echo "Error: SHA256 mismatch for $ISO_NAME (got $ACTUAL_SHA, expected $EXPECTED_SHA)" >&2
        exit 1
    fi
    mv "$BASE_ISO.part" "$BASE_ISO"
else
    echo "==> Using verified cached $ISO_NAME"
fi

echo "==> Extracting base ISO..."
ISO_TREE="$WORK_DIR/iso"
mkdir -p "$ISO_TREE"
xorriso -osirrox on -indev "$BASE_ISO" -extract / "$ISO_TREE" 2>/dev/null
chmod -R u+w "$ISO_TREE"

# Extract exact hybrid MBR boot code from original Debian ISO
dd if="$BASE_ISO" bs=1 count=432 of="$WORK_DIR/isohdpfx.bin" status=none

echo "==> Generating preseed.cfg and staging first-boot payload..."
esc() { printf '%s' "$1" | sed -e 's/[\/&|]/\\&/g'; }
sed \
    -e "s|@@VOLTA_USER@@|$(esc "$VOLTA_USER")|g" \
    -e "s|@@VOLTA_PASSWORD@@|$(esc "$VOLTA_PASSWORD")|g" \
    -e "s|@@VOLTA_HOSTNAME@@|$(esc "$VOLTA_HOSTNAME")|g" \
    -e "s|@@VOLTA_TIMEZONE@@|$(esc "$VOLTA_TIMEZONE")|g" \
    "$DIR/packaging/iso/preseed.cfg.in" > "$WORK_DIR/preseed.cfg"

mkdir -p "$ISO_TREE/volta"
cp "$DIR/packaging/iso/volta-firstboot.sh" "$ISO_TREE/volta/volta-firstboot.sh"
cp "$DIR/packaging/iso/volta-firstboot.service" "$ISO_TREE/volta/volta-firstboot.service"
chmod 0755 "$ISO_TREE/volta/volta-firstboot.sh"
cat > "$ISO_TREE/volta/volta-install.conf" <<EOF
VOLTA_USER='$VOLTA_USER'
VOLTA_REPO='$VOLTA_REPO'
VOLTA_BRANCH='$VOLTA_BRANCH'
VOLTA_INSTALL_MODE='$VOLTA_INSTALL_MODE'
EOF

echo "==> Injecting preseed.cfg into install.amd/initrd.gz..."
INITRD="$ISO_TREE/install.amd/initrd.gz"
if [ ! -f "$INITRD" ]; then
    echo "Error: $INITRD not found in base ISO" >&2
    exit 1
fi
# Appending a gzip-compressed cpio archive containing /preseed.cfg is natively unpacked by Linux initramfs
(cd "$WORK_DIR" && printf 'preseed.cfg\n' | cpio -H newc -o --quiet | gzip -9) >> "$INITRD"

echo "==> Configuring UEFI (GRUB) and Legacy BIOS (ISOLINUX) boot menus..."
cat > "$ISO_TREE/boot/grub/grub.cfg" <<'EOF'
set default=0
set timeout=5

menuentry "Install Volta OS (Auto - Wipes First Internal SSD)" {
    set background_color=black
    linux    /install.amd/vmlinuz auto=true priority=critical preseed/file=/preseed.cfg vga=788 --- quiet
    initrd   /install.amd/initrd.gz
}

menuentry "Install Volta OS (Interactive Disk Selection)" {
    set background_color=black
    linux    /install.amd/vmlinuz auto=true priority=high preseed/file=/preseed.cfg partman-auto/disk?="" partman/confirm=false vga=788 --- quiet
    initrd   /install.amd/initrd.gz
}

menuentry "Standard Debian 13 Installer (Manual / No Preseed)" {
    set background_color=black
    linux    /install.amd/vmlinuz vga=788 --- quiet
    initrd   /install.amd/initrd.gz
}
EOF

if [ -d "$ISO_TREE/isolinux" ]; then
    MENU_UI=""
    [ -f "$ISO_TREE/isolinux/menu.c32" ] && MENU_UI="UI menu.c32"
    cat > "$ISO_TREE/isolinux/isolinux.cfg" <<EOF
$MENU_UI
DEFAULT volta-auto
PROMPT 0
TIMEOUT 50
MENU TITLE Volta OS — Debian 13 Installer

LABEL volta-auto
    MENU LABEL Install Volta OS (Auto - Wipes First Internal SSD)
    KERNEL /install.amd/vmlinuz
    APPEND initrd=/install.amd/initrd.gz auto=true priority=critical preseed/file=/preseed.cfg vga=788 --- quiet

LABEL volta-disk
    MENU LABEL Install Volta OS (Interactive Disk Selection)
    KERNEL /install.amd/vmlinuz
    APPEND initrd=/install.amd/initrd.gz auto=true priority=high preseed/file=/preseed.cfg partman-auto/disk?="" partman/confirm=false vga=788 --- quiet

LABEL debian-manual
    MENU LABEL Standard Debian 13 Installer (Manual / No Preseed)
    KERNEL /install.amd/vmlinuz
    APPEND initrd=/install.amd/initrd.gz vga=788 --- quiet
EOF
fi

echo "==> Updating md5sum.txt..."
(cd "$ISO_TREE" && find . -type f ! -name md5sum.txt ! -path './isolinux/*' -print0 | xargs -0 md5sum > md5sum.txt)

echo "==> Repacking hybrid UEFI+BIOS bootable ISO -> $OUT_ISO..."
xorriso -as mkisofs \
    -r -V "VOLTAOS_DEB13" \
    -o "$OUT_ISO" \
    -J -joliet-long \
    -isohybrid-mbr "$WORK_DIR/isohdpfx.bin" \
    -b isolinux/isolinux.bin \
    -c isolinux/boot.cat \
    -boot-load-size 4 -boot-info-table -no-emul-boot \
    -eltorito-alt-boot \
    -e boot/grub/efi.img \
    -no-emul-boot -isohybrid-gpt-basdat \
    "$ISO_TREE"

sha256sum "$OUT_ISO" > "$OUT_ISO.sha256"
ls -lh "$OUT_ISO" "$OUT_ISO.sha256"
echo "==> Done! Flash $OUT_ISO to a USB drive with BalenaEtcher, Rufus (DD mode), or dd."
