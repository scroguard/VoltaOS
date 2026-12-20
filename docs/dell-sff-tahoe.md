# Dell SFF + Debian 13 Fast-Boot Kiosk & 2007 Tahoe (GMT900) CAN Bus Guide

This guide sets up **Volta OS** on an `x86_64` **Dell SFF / OptiPlex** running minimal **Debian 13 ("Trixie")** with **no GNOME desktop**, booting directly into a Wayland kiosk (`cage` + `XWayland`) and reading live High-Speed GMLAN telemetry via a **DSD TECH SH-C30A** USB-to-CAN adapter.

---

## 1. Fastest Path: All-in-One Bootable Volta OS Installer ISO (Recommended)

Instead of stepping through Debian's installer manually, you can build a single **hybrid UEFI + Legacy BIOS** USB-bootable ISO that installs minimal Debian 13 unattended and automatically provisions Volta OS on first boot:

```bash
./scripts/build-installer-iso.sh
```

*(Runs natively on Linux with `xorriso`, or automatically via Docker on macOS.)*

Optional overrides before running:
```bash
VOLTA_USER=volta VOLTA_PASSWORD=volta VOLTA_TIMEZONE=America/Chicago ./scripts/build-installer-iso.sh
```

1. Flash `build/VoltaOS-Debian13-amd64-installer.iso` to a USB drive (BalenaEtcher, Rufus in **DD mode**, or `dd`).
2. Plug **Ethernet** into the Dell SFF (for unattended internet access during netinst + first boot) and boot from the USB drive.
3. Choose either boot entry (defaults after 5 seconds):
   - **Install Volta OS (Auto — Wipes First Internal SSD)** — completely hands-free.
   - **Install Volta OS (Interactive Disk Selection)** — same automation, but lets you pick the drive manually.
4. After Debian installs and reboots, **`volta-firstboot.service`** automatically clones `VoltaOS`, runs `scripts/setup-dell-kiosk.sh` (live progress shown on screen and logged to `/var/log/volta-firstboot.log`), and reboots straight into **Volta OS**.
5. **First login & SSH:** Default user **`volta`**, password **`volta`**, hostname **`volta-tahoe`**. On your very first login (either on `tty1` before Volta OS starts, or via **`ssh -p 2222 volta@volta-tahoe`**), Linux will require you to change the default password (with no recurring expiration afterward). Full logs are saved at `/var/log/volta-firstboot.log`.

---

## 2. Manual Path: Minimal Debian 13 ("Trixie") Netinst

If you prefer installing Debian 13 manually:

1. Flash the **Debian 13 amd64 netinst** ISO to a USB stick.
2. During **Software selection (`tasksel`)**, **uncheck** `Debian desktop environment` and `GNOME`.
   - Keep only **`SSH server`** (for easy remote tweaks) and **`standard system utilities`**.
3. Use an SSD (SATA or NVMe) and make sure your user has `sudo` access.
4. Clone your fork and run the kiosk installer:

```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/scroguard/VoltaOS.git ~/volta_os
cd ~/volta_os
./scripts/setup-dell-kiosk.sh
```

*(If you'd rather run a prebuilt x86_64 AppImage instead of compiling from source, drop `VoltaOS-*-x86_64.AppImage` in `~/volta_os` and run `./scripts/setup-dell-kiosk.sh --appimage`.)*

What `setup-dell-kiosk.sh` configures:
- **Qt 6.11.1 + native MapLibre maps:** Runs `scripts/install-qt611.sh` (via `aqtinstall` into `~/Qt/6.11.1/gcc_64`) so VoltaOS builds against Qt 6.11.1 and loads the bundled `third_party/maplibre/` navigation plugin out of the box.
- **Lightweight kiosk:** `cage` + `xwayland` on `tty1` with passwordless autologin (no GDM, no GNOME Shell).
- **Fast boot:** GRUB timeout set to `0`, `NetworkManager-wait-online` masked, `multi-user.target` default.
- **Audio, Wi-Fi, Bluetooth & cellular stack:** `pipewire-audio` (`libspa-0.2-bluetooth`, `pipewire-alsa`, `pipewire-pulse`, `wireplumber`), `bluez` configured as Car Audio (`Class = 0x200420`), `bluez-obexd`, `network-manager`, `wpasupplicant`, `modemmanager` + `libqmi-utils`/`libmbim-utils`/`usb-modeswitch` (cellular WWAN), Wi-Fi/BT firmware (`firmware-iwlwifi`, `firmware-realtek`, `firmware-atheros`), `polkitd` rules for non-root Wi-Fi/cellular management, and `mpv`.
- **USB & hardware udev rules:** Android Auto USB rule, `gs_usb` SocketCAN rule bringing `can0` up automatically at **500 kbps in passive `listen-only` mode**, and `53-volta-gps.rules` marking dedicated USB GPS receivers with `ID_MM_DEVICE_IGNORE="1"` + `/dev/volta-gps` so `ModemManager` never steals your USB GPS and VoltaOS automatically prefers accurate 10 Hz USB GPS over cellular GPS.
- **Security & updates:** Hardened `openssh-server` strictly on **port `2222`** (`PermitRootLogin no`, `ssh.socket` masked), **UFW firewall** enabled (`deny incoming`, only **`2222/tcp`** open), one-time default password change on first login (no recurring expiry), and **automatic Debian security updates** via `unattended-upgrades` with automatic reboots explicitly **disabled** (`Automatic-Reboot "false"`).

Reboot and check boot timing over SSH (or press `Ctrl+Alt+F2` for a terminal):
```bash
systemd-analyze
systemd-analyze critical-chain
```

### Fast Resume (S3 Sleep) Tip for the Dell SFF
In the Dell BIOS, enable **Deep Sleep / S3** and disable unnecessary boot delays (PXE/network boot, Fast Boot = Minimal). Triggering `systemctl suspend` when the Tahoe's **RAP switched 12V** turns off (via a small delay timer) lets the Dell wake back into Volta OS in **~1–2 seconds**.

---

## 3. Bench-Testing the CAN Cluster UI Before Installing in the Tahoe

To see live simulated speed (`mph`), gear (`P / R / N / D`), and speed bar in Volta OS on your desk:

```bash
echo 'export VOLTA_CAN_SIM=1' >> ~/.config/volta-kiosk.env
```

Remove that line when connecting to the real vehicle.

---

## 4. Wiring the DSD TECH SH-C30A to Your 2007 Tahoe (GMT900)

### Important Hardware Safety Notes
1. **Turn the 120Ω termination switch OFF** on the SH-C30A! The Tahoe's High-Speed GMLAN bus is already terminated at the ECM/BCM ends.
2. **Add a USB galvanic isolator (~$10–$15 ADuM3160/ADuM4160 dongle) before permanent in-car use:** The **SH-C30A** is *non-isolated* (unlike the SH-C30G). When the Dell PC is powered from the vehicle's 12V electrical system, an inline USB isolator protects the motherboard from ground loops and automotive voltage spikes.
3. **Passive listen-only safety:** `/etc/default/volta-can` defaults to `CAN_LISTEN_ONLY=on`, so the adapter can only *read* frames and cannot transmit onto or disrupt the truck's bus.

### OBD-II Connections (High-Speed GMLAN — 500 kbps)
| OBD-II Pin | Signal | SH-C30A Terminal |
|---|---|---|
| **Pin 6** | HS-GMLAN High (`CAN_H`) | `CAN_H` |
| **Pin 14** | HS-GMLAN Low (`CAN_L`) | `CAN_L` |
| **Pin 4 or 5** | Signal Ground | `GND` |

*(Note: Low-Speed GMLAN / SW-CAN on **OBD-II Pin 1** runs at 33.3 kbps single-wire and cannot be read by the 2-wire SH-C30A. Keep your existing GM chime/radio adapter for chimes/RAP, and add an NCV7356/TH8056 SW-CAN module later if you want doors/locks/illumination on `can1`.)*

### Verify Live Tahoe Traffic
Plug the SH-C30A into the Dell PC and OBD-II port with ignition ON:
```bash
# 1. Confirm SocketCAN interface came up automatically
ip -details link show can0

# 2. Watch raw Tahoe 500 kbps HS-GMLAN traffic
candump can0

# 3. Test live decoded speed / gear / RPM / coolant
python3 ~/volta_os/services/canbus_service.py --sniff
```

If your specific 2007 Tahoe ECM/TCM calibration shifts any byte offset (for example PRNDL gear values in `0x1F5` or speed scaling in `0x3E9`), edit `services/can_profiles/gm_gmt900_hs.json` — no C++ recompile needed.
