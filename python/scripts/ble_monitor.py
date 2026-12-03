#!/usr/bin/env python3
"""Client BLE temps réel (bleak) pour tester un XIAO ESP32C3 ou XIAO nRF52840 Sense."""

from __future__ import annotations

import argparse
import asyncio
import struct
import time

from slope import GRAVITY_MPS2
from slope.calibration import ClockSynchronizer
from slope.io import parse_live_packet

UUID_CONFIG = "534c0002-4500-4000-8000-00805f9b34fb"
UUID_LIVE_DATA = "534c0003-4500-4000-8000-00805f9b34fb"
UUID_SYNC = "534c0004-4500-4000-8000-00805f9b34fb"


async def run_monitor(device_name: str, duration_s: float) -> None:
    try:
        from bleak import BleakClient, BleakScanner
    except ImportError as exc:
        raise SystemExit(
            "Installe bleak pour le monitoring BLE : pip install bleak"
        ) from exc

    print(f"Recherche du capteur BLE '{device_name}'...")
    device = await BleakScanner.find_device_by_name(device_name, timeout=10.0)
    if device is None:
        raise SystemExit(f"Capteur '{device_name}' introuvable. Vérifie l'alimentation USB/LiPo.")

    sync = ClockSynchronizer()
    t_origin = time.monotonic()
    packets_rx = 0

    async with BleakClient(device) as client:
        print(f"Connecté à {device.name} ({device.address})")

        def on_live(_sender: object, data: bytearray) -> None:
            nonlocal packets_rx
            packets_rx += 1
            stream = parse_live_packet(bytes(data))
            if len(stream.t_s) == 0:
                return
            acc_g = stream.accel_mps2[-1] / GRAVITY_MPS2
            gyr_dps = stream.gyro_rads[-1] * (180.0 / 3.141592653589793)
            vib_mg = stream.vib_rms_mps2[-1] / GRAVITY_MPS2 * 1000.0
            mode_tag = "SIM" if stream.is_simulated else "IMU"
            if packets_rx % 5 == 0:
                print(
                    f"[{mode_tag} {stream.boot_side}] t={stream.t_s[-1]:7.2f}s | "
                    f"a=({acc_g[0]:+5.2f}, {acc_g[1]:+5.2f}, {acc_g[2]:+5.2f})g | "
                    f"w=({gyr_dps[0]:+6.1f}, {gyr_dps[1]:+6.1f}, {gyr_dps[2]:+6.1f})°/s | "
                    f"vib={vib_mg:5.0f} mg"
                )

        def on_sync(_sender: object, data: bytearray) -> None:
            t3_s = time.monotonic() - t_origin
            if len(data) >= 16:
                t1_us, t2_us = struct.unpack("<QQ", bytes(data[:16]))
                accepted = sync.add_exchange(t1_us * 1e-6, t2_us * 1e-6, t3_s)
                rtt_ms = (t3_s - t1_us * 1e-6) * 1000.0
                print(f"  [SYNC] RTT={rtt_ms:.1f} ms (accepté={accepted})")

        await client.start_notify(UUID_SYNC, on_sync)
        await client.start_notify(UUID_LIVE_DATA, on_live)

        t_end = time.monotonic() + duration_s
        next_sync = 0.0
        while time.monotonic() < t_end:
            now = time.monotonic() - t_origin
            if now >= next_sync:
                t1_us = int(now * 1e6)
                await client.write_gatt_char(UUID_SYNC, struct.pack("<Q", t1_us), response=False)
                next_sync = now + 10.0
            await asyncio.sleep(0.2)

        await client.stop_notify(UUID_LIVE_DATA)
        await client.stop_notify(UUID_SYNC)
        print(f"Terminé ({packets_rx} paquets LiveData reçus).")


def main() -> None:
    parser = argparse.ArgumentParser(description="Moniteur BLE temps réel Slope")
    parser.add_argument("--name", default="SLOPE-R", help="Nom BLE du capteur (SLOPE-R ou SLOPE-L)")
    parser.add_argument("--duration", type=float, default=30.0, help="Durée d'écoute en secondes")
    args = parser.parse_args()
    asyncio.run(run_monitor(args.name, args.duration))


if __name__ == "__main__":
    main()
