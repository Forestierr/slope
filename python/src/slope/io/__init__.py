"""Décodage/encodage binaire Flash (.slp), paquets BLE LiveData et traces GPS (.fit, .gpx)."""

from __future__ import annotations

import struct
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2, STREAM_ODR_HZ

# Contrat binaire strict avec firmware/include/slope_config.h et docs/protocol-ble.md
SLOPE_SAMPLE_FORMAT = "<hhhhhhH"
SLOPE_SAMPLE_SIZE = struct.calcsize(SLOPE_SAMPLE_FORMAT)
assert SLOPE_SAMPLE_SIZE == 14

LIVE_HEADER_FORMAT = "<HIHBB"
LIVE_HEADER_SIZE = struct.calcsize(LIVE_HEADER_FORMAT)
assert LIVE_HEADER_SIZE == 10

FLASH_HEADER_FORMAT = "<IHIQHBB"
FLASH_HEADER_SIZE = struct.calcsize(FLASH_HEADER_FORMAT)
assert FLASH_HEADER_SIZE == 22

FLASH_FOOTER_FORMAT = "<Hh4sH"
FLASH_FOOTER_SIZE = struct.calcsize(FLASH_FOOTER_FORMAT)
assert FLASH_FOOTER_SIZE == 10

FLASH_MAGIC = 0x504C5331
FLASH_BLOCK_SAMPLES = 16
FLASH_BLOCK_SIZE = 256

ACCEL_FULL_SCALE_G = 16.0
GYRO_FULL_SCALE_DPS = 2000.0

FLAG_BOOT_RIGHT = 1 << 0
FLAG_FLASH_ACTIVE = 1 << 1
FLAG_IMU_SIMULATED = 1 << 3


@dataclass(frozen=True)
class ImuStream:
    """Série temporelle IMU calibrée en unités SI (s, m/s², rad/s)."""

    t_s: NDArray[np.float64]
    accel_mps2: NDArray[np.float64]      # Forme (N, 3) en m/s²
    gyro_rads: NDArray[np.float64]       # Forme (N, 3) en rad/s
    vib_rms_mps2: NDArray[np.float64]    # Forme (N,) en m/s² (bande 50-190 Hz)
    boot_side: str = "R"
    is_simulated: bool = False


@dataclass(frozen=True)
class GpsTrack:
    """Trace cinématique externe (montre Garmin / COROS / Apple Watch ou iPhone) en repère ENU."""

    t_s: NDArray[np.float64]
    pos_enu_m: NDArray[np.float64]       # Forme (M, 3) [Est, Nord, Haut] en m
    vel_enu_mps: NDArray[np.float64]     # Forme (M, 3) [v_E, v_N, v_U] en m/s


def crc16_ccitt_false(data: bytes | bytearray | memoryview) -> int:
    """Calcule le CRC-16/CCITT-FALSE (poly=0x1021, init=0xFFFF) identique au firmware C++."""
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def encode_slp_blocks(stream: ImuStream, session_id: int = 1) -> bytes:
    """Encode un flux `ImuStream` (104 Hz) en pages binaires `.slp` de 256 octets avec CRC-16."""
    n = len(stream.t_s)
    num_blocks = n // FLASH_BLOCK_SAMPLES
    out = bytearray()

    accel_lsb_scale = 32767.0 / (ACCEL_FULL_SCALE_G * GRAVITY_MPS2)
    gyro_lsb_scale = 32767.0 / np.deg2rad(GYRO_FULL_SCALE_DPS)

    mode_flags = FLAG_FLASH_ACTIVE
    if stream.boot_side.upper().startswith("R"):
        mode_flags |= FLAG_BOOT_RIGHT
    if stream.is_simulated:
        mode_flags |= FLAG_IMU_SIMULATED

    dt_us = int(round(1e6 / STREAM_ODR_HZ))

    for blk_idx in range(num_blocks):
        i0 = blk_idx * FLASH_BLOCK_SAMPLES
        t0_us = int(round(float(stream.t_s[i0]) * 1e6))
        block = bytearray(
            struct.pack(
                FLASH_HEADER_FORMAT,
                FLASH_MAGIC,
                session_id,
                blk_idx,
                max(0, t0_us),
                dt_us,
                mode_flags,
                FLASH_BLOCK_SAMPLES,
            )
        )

        for k in range(FLASH_BLOCK_SAMPLES):
            idx = i0 + k
            ax, ay, az = np.clip(
                np.round(stream.accel_mps2[idx] * accel_lsb_scale), -32768, 32767
            ).astype(np.int16)
            gx, gy, gz = np.clip(
                np.round(stream.gyro_rads[idx] * gyro_lsb_scale), -32768, 32767
            ).astype(np.int16)
            vib_mg = int(
                np.clip(round(float(stream.vib_rms_mps2[idx]) / GRAVITY_MPS2 * 1000.0), 0, 65535)
            )
            block.extend(
                struct.pack(
                    SLOPE_SAMPLE_FORMAT, int(ax), int(ay), int(az), int(gx), int(gy), int(gz), vib_mg
                )
            )

        body_without_crc = bytes(block) + struct.pack("<Hh4s", 3950, -200, b"\x00\x00\x00\x00")
        crc = crc16_ccitt_false(body_without_crc)
        full_block = body_without_crc + struct.pack("<H", crc)
        assert len(full_block) == FLASH_BLOCK_SIZE
        out.extend(full_block)

    return bytes(out)


def decode_slp_bytes(raw: bytes, verify_crc: bool = True) -> ImuStream:
    """Décode un fichier ou tampon `.slp` (pages de 256 octets) vers un `ImuStream` en unités SI."""
    if len(raw) % FLASH_BLOCK_SIZE != 0:
        raise ValueError(f"Taille .slp invalide ({len(raw)} o), non multiple de {FLASH_BLOCK_SIZE}.")

    num_blocks = len(raw) // FLASH_BLOCK_SIZE
    t_list: list[float] = []
    acc_rows: list[tuple[int, int, int]] = []
    gyr_rows: list[tuple[int, int, int]] = []
    vib_rows: list[int] = []
    boot_side = "L"
    is_simulated = False

    mv = memoryview(raw)
    for b in range(num_blocks):
        page = mv[b * FLASH_BLOCK_SIZE : (b + 1) * FLASH_BLOCK_SIZE]
        magic, _sess, _bidx, t0_us, dt_us, flags, count = struct.unpack_from(
            FLASH_HEADER_FORMAT, page, 0
        )
        if magic != FLASH_MAGIC:
            raise ValueError(f"Magic invalide au bloc {b}: 0x{magic:08X}")

        if verify_crc:
            (_batt, _temp, _res, crc_stored) = struct.unpack_from(
                FLASH_FOOTER_FORMAT, page, FLASH_BLOCK_SIZE - FLASH_FOOTER_SIZE
            )
            crc_calc = crc16_ccitt_false(page[: FLASH_BLOCK_SIZE - 2])
            if crc_calc != crc_stored:
                raise ValueError(
                    f"CRC-16 invalide au bloc {b}: attendu 0x{crc_stored:04X}, calculé 0x{crc_calc:04X}"
                )

        boot_side = "R" if (flags & FLAG_BOOT_RIGHT) else "L"
        is_simulated = bool(flags & FLAG_IMU_SIMULATED)
        valid_count = min(count, FLASH_BLOCK_SAMPLES)

        for k in range(valid_count):
            offset = FLASH_HEADER_SIZE + k * SLOPE_SAMPLE_SIZE
            ax, ay, az, gx, gy, gz, vib_mg = struct.unpack_from(SLOPE_SAMPLE_FORMAT, page, offset)
            t_list.append((t0_us + k * dt_us) * 1e-6)
            acc_rows.append((ax, ay, az))
            gyr_rows.append((gx, gy, gz))
            vib_rows.append(vib_mg)

    acc_lsb = np.asarray(acc_rows, dtype=np.float64)
    gyr_lsb = np.asarray(gyr_rows, dtype=np.float64)
    vib_arr = np.asarray(vib_rows, dtype=np.float64)

    accel_mps2 = acc_lsb * ((ACCEL_FULL_SCALE_G * GRAVITY_MPS2) / 32767.0)
    gyro_rads = gyr_lsb * (np.deg2rad(GYRO_FULL_SCALE_DPS) / 32767.0)
    vib_mps2 = (vib_arr * 1e-3) * GRAVITY_MPS2

    return ImuStream(
        t_s=np.asarray(t_list, dtype=np.float64),
        accel_mps2=accel_mps2,
        gyro_rads=gyro_rads,
        vib_rms_mps2=vib_mps2,
        boot_side=boot_side,
        is_simulated=is_simulated,
    )


def parse_live_packet(payload: bytes) -> ImuStream:
    """Décode un paquet BLE `SlopeLivePacket` (jusqu'à 150 octets) reçu en notification."""
    if len(payload) < LIVE_HEADER_SIZE:
        raise ValueError("Paquet BLE LiveData trop court.")
    _seq, t0_us, dt_us, count, flags = struct.unpack_from(LIVE_HEADER_FORMAT, payload, 0)
    t_list: list[float] = []
    acc_rows: list[tuple[int, int, int]] = []
    gyr_rows: list[tuple[int, int, int]] = []
    vib_rows: list[int] = []

    for k in range(count):
        offset = LIVE_HEADER_SIZE + k * SLOPE_SAMPLE_SIZE
        if offset + SLOPE_SAMPLE_SIZE > len(payload):
            break
        ax, ay, az, gx, gy, gz, vib_mg = struct.unpack_from(SLOPE_SAMPLE_FORMAT, payload, offset)
        t_list.append((t0_us + k * dt_us) * 1e-6)
        acc_rows.append((ax, ay, az))
        gyr_rows.append((gx, gy, gz))
        vib_rows.append(vib_mg)

    accel_mps2 = np.asarray(acc_rows, dtype=np.float64) * (
        (ACCEL_FULL_SCALE_G * GRAVITY_MPS2) / 32767.0
    )
    gyro_rads = np.asarray(gyr_rows, dtype=np.float64) * (
        np.deg2rad(GYRO_FULL_SCALE_DPS) / 32767.0
    )
    vib_mps2 = np.asarray(vib_rows, dtype=np.float64) * 1e-3 * GRAVITY_MPS2

    return ImuStream(
        t_s=np.asarray(t_list, dtype=np.float64),
        accel_mps2=accel_mps2,
        gyro_rads=gyro_rads,
        vib_rms_mps2=vib_mps2,
        boot_side="R" if (flags & FLAG_BOOT_RIGHT) else "L",
        is_simulated=bool(flags & FLAG_IMU_SIMULATED),
    )


def geodetic_to_local_enu(
    lat_deg: NDArray[np.float64],
    lon_deg: NDArray[np.float64],
    alt_m: NDArray[np.float64],
) -> NDArray[np.float64]:
    """Convertit des coordonnées WGS84 (lat, lon, alt) en coordonnées métriques locales ENU."""
    earth_radius_m = 6_378_137.0
    lat_rad = np.deg2rad(lat_deg)
    lon_rad = np.deg2rad(lon_deg)
    lat0 = float(lat_rad[0])
    lon0 = float(lon_rad[0])
    alt0 = float(alt_m[0])

    east = (lon_rad - lon0) * np.cos(lat0) * earth_radius_m
    north = (lat_rad - lat0) * earth_radius_m
    up = alt_m - alt0
    return np.column_stack([east, north, up])


def load_gps_file(path: str | Path) -> GpsTrack:
    """Charge un fichier `.fit` (Garmin / COROS / Apple Watch) ou `.gpx` vers `GpsTrack` ENU."""
    p = Path(path)
    suffix = p.suffix.lower()

    if suffix == ".gpx":
        import gpxpy  # type: ignore[import-untyped]

        with p.open("r", encoding="utf-8") as fh:
            gpx = gpxpy.parse(fh)
        pts = [
            pt
            for trk in gpx.tracks
            for seg in trk.segments
            for pt in seg.points
            if pt.time is not None and pt.elevation is not None
        ]
        if len(pts) < 2:
            raise ValueError(f"Pas assez de points GPS horodatés dans {p}")
        t0 = pts[0].time.timestamp()
        t_s = np.array([pt.time.timestamp() - t0 for pt in pts], dtype=np.float64)
        lat = np.array([pt.latitude for pt in pts], dtype=np.float64)
        lon = np.array([pt.longitude for pt in pts], dtype=np.float64)
        alt = np.array([pt.elevation for pt in pts], dtype=np.float64)

    elif suffix == ".fit":
        import fitparse  # type: ignore[import-untyped]

        fitfile = fitparse.FitFile(str(p))
        t_list, lat_list, lon_list, alt_list = [], [], [], []
        semicircle_to_deg = 180.0 / (2**31)
        for record in fitfile.get_messages("record"):
            vals = {d.name: d.value for d in record}
            if (
                vals.get("timestamp") is not None
                and vals.get("position_lat") is not None
                and vals.get("position_long") is not None
            ):
                t_list.append(vals["timestamp"].timestamp())
                lat_list.append(float(vals["position_lat"]) * semicircle_to_deg)
                lon_list.append(float(vals["position_long"]) * semicircle_to_deg)
                elev = vals.get("enhanced_altitude", vals.get("altitude", 0.0))
                alt_list.append(float(elev) if elev is not None else 0.0)
        if len(t_list) < 2:
            raise ValueError(f"Pas assez d'enregistrements GPS dans le fichier FIT {p}")
        t_s = np.asarray(t_list, dtype=np.float64) - t_list[0]
        lat = np.asarray(lat_list, dtype=np.float64)
        lon = np.asarray(lon_list, dtype=np.float64)
        alt = np.asarray(alt_list, dtype=np.float64)
    else:
        raise ValueError(f"Format GPS non supporté ({suffix}). Attendu : .fit ou .gpx")

    pos_enu = geodetic_to_local_enu(lat, lon, alt)
    vel_enu = np.gradient(pos_enu, t_s, axis=0)
    return GpsTrack(t_s=t_s, pos_enu_m=pos_enu, vel_enu_mps=vel_enu)
