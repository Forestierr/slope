#!/usr/bin/env python3
"""Télécharge la mémoire Flash (.slp) d'un capteur Slope en BLE (protocole FlashDump 134 o)."""

from __future__ import annotations

import argparse
import asyncio
import struct
from pathlib import Path

from slope import GRAVITY_MPS2
from slope.io import FLASH_BLOCK_SIZE, decode_slp_bytes

UUID_FLASH_DUMP = "534c0005-4500-4000-8000-00805f9b34fb"
UUID_STATUS = "534c0006-4500-4000-8000-00805f9b34fb"
DUMP_EOF_BLOCK = 0xFFFFFFFF


async def download_flash(device_name: str, output_path: Path, start_block: int, count: int) -> None:
    try:
        from bleak import BleakClient, BleakScanner
    except ImportError as exc:
        raise SystemExit("Installe bleak pour le téléchargement BLE : pip install bleak") from exc

    print(f"Recherche du capteur BLE '{device_name}'...")
    device = await BleakScanner.find_device_by_name(device_name, timeout=10.0)
    if device is None:
        raise SystemExit(f"Capteur '{device_name}' introuvable.")

    chunks_by_block: dict[int, dict[int, bytes]] = {}
    eof_event = asyncio.Event()

    async with BleakClient(device) as client:
        print(f"Connecté à {device.name} ({device.address})")

        # Lecture du statut pour connaître le nombre de blocs stockés
        raw_status = await client.read_gatt_char(UUID_STATUS)
        if len(raw_status) >= 16:
            fw_maj, fw_min, _side, _flags, batt_mv, temp_x100, blocks_used, _samples = struct.unpack(
                "<BBBBHhII", bytes(raw_status[:16])
            )
            print(
                f"Statut capteur : FW v{fw_maj}.{fw_min} | Batt={batt_mv} mV | "
                f"Temp={temp_x100/100:.2f}°C | Blocs Flash={blocks_used} ({blocks_used * 256} octets)"
            )
            if blocks_used == 0:
                print("Mémoire Flash vide — rien à télécharger.")
                return

        def on_dump_notify(_sender: object, data: bytearray) -> None:
            if len(data) < 6:
                return
            blk_idx, chunk_id, total_chunks = struct.unpack_from("<IBB", data, 0)
            if blk_idx == DUMP_EOF_BLOCK:
                eof_event.set()
                return
            payload = bytes(data[6 : 6 + 128])
            if len(payload) == 128 and total_chunks == 2:
                chunks_by_block.setdefault(blk_idx, {})[chunk_id] = payload
                if chunk_id == 1 and (blk_idx + 1) % 25 == 0:
                    print(f"  ... {blk_idx + 1} blocs reçus")

        await client.start_notify(UUID_FLASH_DUMP, on_dump_notify)

        req = struct.pack("<II", start_block, count)
        print(f"Lancement du transfert FlashDump (start={start_block}, count={count or 'ALL'})...")
        await client.write_gatt_char(UUID_FLASH_DUMP, req, response=True)

        try:
            await asyncio.wait_for(eof_event.wait(), timeout=120.0)
        except TimeoutError:
            print("Avertissement : timeout avant réception de la sentinelle EOF.")

        await client.stop_notify(UUID_FLASH_DUMP)

    # Réassemblage des blocs complets de 256 octets
    ordered_blocks = bytearray()
    incomplete = 0
    for blk_idx in sorted(chunks_by_block):
        parts = chunks_by_block[blk_idx]
        if 0 in parts and 1 in parts:
            ordered_blocks.extend(parts[0])
            ordered_blocks.extend(parts[1])
        else:
            incomplete += 1

    if not ordered_blocks:
        raise SystemExit("Aucun bloc complet reçu.")

    assert len(ordered_blocks) % FLASH_BLOCK_SIZE == 0
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(bytes(ordered_blocks))

    # Validation immédiate des CRC-16 et décodage SI
    stream = decode_slp_bytes(bytes(ordered_blocks), verify_crc=True)
    dur_s = float(stream.t_s[-1] - stream.t_s[0]) if len(stream.t_s) > 1 else 0.0
    vib_mg = stream.vib_rms_mps2 / GRAVITY_MPS2 * 1000.0
    print(f"\nFichier sauvegardé : {output_path} ({len(ordered_blocks)} octets, {incomplete} blocs incomplets)")
    print(
        f"Validation CRC-16 OK : {len(stream.t_s)} échantillons ({dur_s:.1f} s @ 104 Hz) | "
        f"Mode={'SIM' if stream.is_simulated else 'IMU'} | Côté={stream.boot_side} | "
        f"Vib RMS min/max = {vib_mg.min():.0f}/{vib_mg.max():.0f} mg"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Téléchargement BLE FlashDump (.slp) Slope")
    parser.add_argument("--name", default="SLOPE-R", help="Nom BLE du capteur (SLOPE-R / SLOPE-L)")
    parser.add_argument(
        "--out",
        default="data/raw/esp32_dump.slp",
        help="Chemin du fichier .slp de sortie",
    )
    parser.add_argument("--start", type=int, default=0, help="Index du 1er bloc Flash")
    parser.add_argument("--count", type=int, default=0, help="Nombre de blocs (0 = tous)")
    args = parser.parse_args()
    asyncio.run(download_flash(args.name, Path(args.out), args.start, args.count))


if __name__ == "__main__":
    main()
