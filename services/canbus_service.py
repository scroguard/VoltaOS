#!/usr/bin/env python3
"""
canbus_service.py — Passive Linux SocketCAN reader for Volta OS.

Designed for USB-to-CAN adapters using the mainline `gs_usb` driver
(such as the DSD TECH SH-C30A / SH-C30G running candleLight firmware)
connected to a 2007 Chevrolet Tahoe (GMT900) High-Speed GMLAN bus (500 kbps).

HTTP API (127.0.0.1:9096, protected by local_security):
  GET /can/state   Current decoded telemetry (speed, gear, RPM, coolant, link state)
  GET /can/raw     Most recent raw frames seen per CAN ID (helpful for calibration)

Environment variables:
  VOLTA_CAN_IFACE      SocketCAN interface name (default: can0)
  VOLTA_CAN_PROFILE    Path to JSON CAN profile (default: services/can_profiles/gm_gmt900_hs.json)
  VOLTA_SPEED_UNIT     Display unit: "mph" (default) or "km/h"
  VOLTA_CAN_SIM        Set to "1" to run built-in bench simulator without hardware

CLI quick test:
  python3 services/canbus_service.py --sniff
"""
import argparse
import json
import logging
import math
import os
import sys
import threading
import time
from pathlib import Path

try:
    import can  # python-can
    logging.getLogger("can").setLevel(logging.CRITICAL)
    HAVE_CAN = True
except ImportError:
    can = None
    HAVE_CAN = False

from local_security import protect

PORT = int(os.environ.get("VOLTA_CAN_PORT", "9096"))
DEFAULT_IFACE = os.environ.get("VOLTA_CAN_IFACE", "can0")
DEFAULT_UNIT = os.environ.get("VOLTA_SPEED_UNIT", "mph").strip().lower()
SIM_MODE = os.environ.get("VOLTA_CAN_SIM", "0") == "1"
DEFAULT_PROFILE = Path(__file__).resolve().parent / "can_profiles" / "gm_gmt900_hs.json"

KMH_TO_MPH = 0.621371


def log(*args):
    print("[canbus]", *args, file=sys.stderr, flush=True)


def _parse_int(val) -> int:
    if isinstance(val, int):
        return val
    return int(str(val), 0)


def load_profile(path: Path) -> dict:
    with open(path, "r", encoding="utf-8") as fh:
        raw = json.load(fh)
    signals = raw.get("signals", {})
    parsed = {
        "name": raw.get("name", path.stem),
        "bitrate": int(raw.get("bitrate", 500000)),
        "by_id": {},
    }
    for sig_name, cfg in signals.items():
        cid = _parse_int(cfg["can_id"])
        entry = dict(cfg)
        entry["name"] = sig_name
        entry["can_id_int"] = cid
        if "mask" in entry:
            entry["mask_int"] = _parse_int(entry["mask"])
        parsed["by_id"].setdefault(cid, []).append(entry)
    return parsed


def decode_signal(cfg: dict, data: bytes):
    if "bytes" in cfg:
        idxs = cfg["bytes"]
        if max(idxs) >= len(data):
            return None
        raw_bytes = bytes(data[i] for i in idxs)
        endian = "little" if cfg.get("endian") == "little" else "big"
        val = int.from_bytes(raw_bytes, byteorder=endian, signed=bool(cfg.get("signed", False)))
    else:
        idx = int(cfg["byte"])
        if idx >= len(data):
            return None
        val = data[idx]
        if "mask_int" in cfg:
            val = (val & cfg["mask_int"]) >> int(cfg.get("shift", 0))

    if "map" in cfg:
        return cfg["map"].get(str(val))

    scaled = val * float(cfg.get("scale", 1.0)) + float(cfg.get("offset", 0.0))
    max_v = cfg.get("max_valid")
    if max_v is not None and scaled > float(max_v):
        return None
    return scaled


class CanBusState:
    def __init__(self, iface: str, profile_path: Path, speed_unit: str, simulate: bool):
        self.iface = iface
        self.profile_path = profile_path
        self.profile = load_profile(profile_path)
        self.speed_unit = "km/h" if speed_unit in ("kmh", "km/h") else "mph"
        self.simulate = simulate

        self._lock = threading.Lock()
        self.connected = False
        self.error = None if (HAVE_CAN or simulate) else "python-can not installed (sudo apt install python3-can)"
        self.speed_kmh = 0.0
        self.rpm = 0
        self.gear = "P"
        self.coolant_c = None
        self.rx_count = 0
        self.last_rx_mono = 0.0
        self.raw_frames: dict[str, dict] = {}
        self._stop = threading.Event()

    def stop(self):
        self._stop.set()

    def apply_frame(self, arb_id: int, data: bytes):
        now = time.monotonic()
        id_hex = f"0x{arb_id:03X}"
        with self._lock:
            self.rx_count += 1
            self.last_rx_mono = now
            self.raw_frames[id_hex] = {
                "data": data.hex(" ").upper(),
                "dlc": len(data),
                "ageMs": 0,
                "_ts": now,
            }
            for sig in self.profile["by_id"].get(arb_id, ()):
                val = decode_signal(sig, data)
                if val is None:
                    continue
                name = sig["name"]
                if name == "speed_kmh":
                    self.speed_kmh = max(0.0, float(val))
                elif name == "rpm":
                    self.rpm = max(0, int(round(float(val))))
                elif name == "gear":
                    self.gear = str(val)
                elif name == "coolant_c":
                    self.coolant_c = round(float(val), 1)

    def snapshot(self) -> dict:
        now = time.monotonic()
        with self._lock:
            age_ms = int((now - self.last_rx_mono) * 1000) if self.last_rx_mono > 0 else -1
            fresh = self.connected and age_ms >= 0 and age_ms < 3000
            kmh = self.speed_kmh if fresh else 0.0
            mph = kmh * KMH_TO_MPH
            disp = int(round(kmh if self.speed_unit == "km/h" else mph))
            max_scale = 200.0 if self.speed_unit == "km/h" else 120.0
            fill_pct = min(100.0, max(0.0, ((kmh if self.speed_unit == "km/h" else mph) / max_scale) * 100.0))
            return {
                "connected": self.connected,
                "fresh": fresh,
                "simulated": self.simulate,
                "iface": self.iface,
                "profile": self.profile["name"],
                "error": self.error,
                "speedKmh": round(kmh, 1),
                "speedMph": round(mph, 1),
                "speedDisplay": disp,
                "speedUnit": self.speed_unit,
                "speedBarPct": round(fill_pct, 1),
                "rpm": self.rpm if fresh else 0,
                "gear": self.gear,
                "coolantC": self.coolant_c,
                "rxCount": self.rx_count,
                "lastRxAgeMs": age_ms,
            }

    def raw_snapshot(self) -> dict:
        now = time.monotonic()
        with self._lock:
            out = {}
            for k, v in sorted(self.raw_frames.items()):
                out[k] = {
                    "data": v["data"],
                    "dlc": v["dlc"],
                    "ageMs": int((now - v["_ts"]) * 1000),
                }
            return {
                "connected": self.connected,
                "iface": self.iface,
                "rxCount": self.rx_count,
                "frames": out,
            }

    def run_simulator(self):
        log("Starting CAN bench simulator (VOLTA_CAN_SIM=1)")
        t0 = time.monotonic()
        with self._lock:
            self.connected = True
            self.error = None
        while not self._stop.is_set():
            dt = (time.monotonic() - t0) % 24.0
            if dt < 3.0:
                gear, mph, rpm = "P", 0.0, 700
            elif dt < 6.0:
                gear, mph, rpm = "R", 5.0 * math.sin((dt - 3.0) / 3.0 * math.pi), 950
            elif dt < 8.0:
                gear, mph, rpm = "N", 0.0, 720
            else:
                phase = (dt - 8.0) / 16.0
                mph = 65.0 * (0.5 - 0.5 * math.cos(phase * 2.0 * math.pi))
                gear = "D"
                rpm = int(800 + mph * 32)
            with self._lock:
                self.gear = gear
                self.speed_kmh = mph / KMH_TO_MPH
                self.rpm = rpm
                self.coolant_c = 90.0
                self.rx_count += 1
                self.last_rx_mono = time.monotonic()
            self._stop.wait(0.1)

    def run_socketcan(self):
        if not HAVE_CAN:
            log("python-can not installed; CAN bus reader idle")
            return

        log(f"Listening passively on SocketCAN '{self.iface}' with profile '{self.profile['name']}'")
        last_err = None
        while not self._stop.is_set():
            bus = None
            try:
                bus = can.interface.Bus(channel=self.iface, interface="socketcan")
                with self._lock:
                    self.connected = True
                    self.error = None
                if last_err is not None:
                    log(f"Connected to {self.iface}")
                    last_err = None
                while not self._stop.is_set():
                    msg = bus.recv(timeout=0.5)
                    if msg is not None and not msg.is_error_frame:
                        self.apply_frame(msg.arbitration_id, bytes(msg.data))
            except Exception as exc:
                err_str = f"{type(exc).__name__}: {exc}"
                with self._lock:
                    self.connected = False
                    self.error = err_str
                if err_str != last_err:
                    log(f"Waiting for {self.iface} ({err_str})")
                    last_err = err_str
                self._stop.wait(2.0)
            finally:
                if bus is not None:
                    try:
                        bus.shutdown()
                    except Exception:
                        pass


def main():
    parser = argparse.ArgumentParser(description="Volta OS SocketCAN service")
    parser.add_argument("--iface", default=DEFAULT_IFACE, help="SocketCAN interface (default: can0)")
    parser.add_argument("--profile", default=os.environ.get("VOLTA_CAN_PROFILE", str(DEFAULT_PROFILE)))
    parser.add_argument("--unit", default=DEFAULT_UNIT, choices=["mph", "km/h", "kmh"])
    parser.add_argument("--sim", action="store_true", default=SIM_MODE, help="Run bench simulator")
    parser.add_argument("--sniff", action="store_true", help="Print decoded CAN state to stdout instead of HTTP server")
    args = parser.parse_args()

    state = CanBusState(args.iface, Path(args.profile), args.unit, args.sim)
    worker = threading.Thread(
        target=state.run_simulator if args.sim else state.run_socketcan,
        daemon=True,
    )
    worker.start()

    if args.sniff:
        try:
            while True:
                snap = state.snapshot()
                print(
                    f"conn={snap['connected']} gear={snap['gear']} "
                    f"speed={snap['speedDisplay']} {snap['speedUnit']} "
                    f"rpm={snap['rpm']} coolant={snap['coolantC']}C rx={snap['rxCount']}",
                    flush=True,
                )
                time.sleep(0.25)
        except KeyboardInterrupt:
            state.stop()
            return

    from flask import Flask, jsonify

    app = Flask(__name__)
    protect(app)

    @app.route("/can/state")
    def can_state():
        return jsonify(state.snapshot())

    @app.route("/can/raw")
    def can_raw():
        return jsonify(state.raw_snapshot())

    log(f"HTTP service listening on 127.0.0.1:{PORT}")
    app.run(host="127.0.0.1", port=PORT, threaded=True, use_reloader=False)


if __name__ == "__main__":
    main()
