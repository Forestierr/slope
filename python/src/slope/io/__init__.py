"""Décodage/encodage binaire Flash (.slp), paquets BLE LiveData et traces GPS (.fit, .gpx)."""

from __future__ import annotations

import struct
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from datetime import datetime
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

FLASH_FOOTER_FORMAT = "<HhIH"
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
FLAG_AUTO_PAUSED = 1 << 4
FLAG_BARO_PRESENT = 1 << 5

# Base FIT epoch: 1989-12-31 00:00:00 UTC
_FIT_EPOCH_UNIX = 631065600
_FIT_BASE_TYPE_FMT: dict[int, tuple[str, int]] = {
    0x00: ("B", 1),  # enum
    0x01: ("b", 1),  # sint8
    0x02: ("B", 1),  # uint8
    0x83: ("h", 2),  # sint16
    0x84: ("H", 2),  # uint16
    0x85: ("i", 4),  # sint32
    0x86: ("I", 4),  # uint32
    0x07: ("s", 1),  # string
    0x88: ("f", 4),  # float32
    0x89: ("d", 8),  # float64
    0x0A: ("B", 1),  # uint8z
    0x8B: ("H", 2),  # uint16z
    0x8C: ("I", 4),  # uint32z
    0x0D: ("B", 1),  # byte
    0x8E: ("q", 8),  # sint64
    0x8F: ("Q", 8),  # uint64
    0x90: ("Q", 8),  # uint64z
}


@dataclass(frozen=True)
class ImuStream:
    """Série temporelle IMU calibrée en unités SI (s, m/s², rad/s)."""

    t_s: NDArray[np.float64]
    accel_mps2: NDArray[np.float64]                 # Forme (N, 3) en m/s²
    gyro_rads: NDArray[np.float64]                  # Forme (N, 3) en rad/s
    vib_rms_mps2: NDArray[np.float64]               # Forme (N,) en m/s² (bande 50-190 Hz)
    boot_side: str = "R"
    is_simulated: bool = False
    pressure_pa: NDArray[np.float64] | None = None  # Forme (N,) en Pa (BMP390 si présent)


@dataclass(frozen=True)
class GpsTrack:
    """Trace cinématique externe (montre Garmin / COROS / Apple Watch ou iPhone) en repère ENU."""

    t_s: NDArray[np.float64]
    pos_enu_m: NDArray[np.float64]                      # Forme (M, 3) [Est, Nord, Haut] en m
    vel_enu_mps: NDArray[np.float64]                    # Forme (M, 3) [v_E, v_N, v_U] en m/s
    alt_m: NDArray[np.float64] | None = None            # Altitude absolue en mètres
    hr_bpm: NDArray[np.float64] | None = None           # Fréquence cardiaque (bpm) si présente
    speed_watch_mps: NDArray[np.float64] | None = None  # Vitesse native montre (m/s) si présente
    start_unix_s: float = 0.0                           # Horodatage UTC de départ (s)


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
    if stream.pressure_pa is not None:
        mode_flags |= FLAG_BARO_PRESENT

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

        press_dpa = 0
        if stream.pressure_pa is not None:
            press_dpa = int(max(0, round(float(stream.pressure_pa[i0]) * 10.0)))
        body_without_crc = bytes(block) + struct.pack("<HhI", 3950, -200, press_dpa)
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
    press_rows: list[float] = []
    has_baro = False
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

        (_batt, _temp, press_dpa, crc_stored) = struct.unpack_from(
            FLASH_FOOTER_FORMAT, page, FLASH_BLOCK_SIZE - FLASH_FOOTER_SIZE
        )
        if verify_crc:
            crc_calc = crc16_ccitt_false(page[: FLASH_BLOCK_SIZE - 2])
            if crc_calc != crc_stored:
                raise ValueError(
                    f"CRC-16 invalide au bloc {b}: attendu 0x{crc_stored:04X}, calculé 0x{crc_calc:04X}"
                )

        if press_dpa > 0:
            has_baro = True
        press_pa = press_dpa * 0.1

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
            press_rows.append(press_pa)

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
        pressure_pa=np.asarray(press_rows, dtype=np.float64) if has_baro else None,
    )


@dataclass(frozen=True)
class SanitizeReport:
    """Bilan du nettoyage d'un flux `.slp` (déduplication BLE et réparation des timestamps)."""

    original_samples: int
    cleaned_samples: int
    duplicate_packets_removed: int
    wrap32_repaired: int
    timestamp_jumps_repaired: int


def sanitize_imu_stream(
    stream: ImuStream,
    live_packet_samples: int = 10,
    max_valid_dt_s: float = 2.0,
) -> tuple[ImuStream, SanitizeReport]:
    """Nettoie un flux `ImuStream` issu d'une capture BLE live potentiellement corrompue.

    1. Supprime les paquets BLE de `live_packet_samples` (10 éch.) dupliqués à l'identique
       suite à un double abonnement sur reconnexion.
    2. Répare les retours arrière causés par le débordement 32 bits (`2^32 µs = 4294.967296 s`)
       ou par une désynchronisation d'horloge après redémarrage capteur, en garantissant une base
       temporelle strictement monotone.
    3. Laisse strictement inchangé tout flux déjà propre et monotone.
    """
    n_orig = len(stream.t_s)
    if n_orig < 2:
        return stream, SanitizeReport(n_orig, n_orig, 0, 0, 0)

    # 1. Détection et suppression des paquets 10-échantillons consécutifs strictement identiques
    dup_pkts = 0
    keep_mask = np.ones(n_orig, dtype=np.bool_)
    n_pkts = n_orig // live_packet_samples
    if n_pkts >= 2:
        p_acc = stream.accel_mps2[: n_pkts * live_packet_samples].reshape(n_pkts, live_packet_samples, 3)
        p_gyr = stream.gyro_rads[: n_pkts * live_packet_samples].reshape(n_pkts, live_packet_samples, 3)
        p_vib = stream.vib_rms_mps2[: n_pkts * live_packet_samples].reshape(n_pkts, live_packet_samples)
        same_acc = np.all(p_acc[1:] == p_acc[:-1], axis=(1, 2))
        same_gyr = np.all(p_gyr[1:] == p_gyr[:-1], axis=(1, 2))
        same_vib = np.all(p_vib[1:] == p_vib[:-1], axis=1)
        dup_flags = same_acc & same_gyr & same_vib
        dup_pkts = int(np.sum(dup_flags))
        if dup_pkts > 0:
            for p_idx in np.flatnonzero(dup_flags):
                i0 = int(p_idx + 1) * live_packet_samples
                keep_mask[i0 : i0 + live_packet_samples] = False

    t_s = stream.t_s[keep_mask].copy()
    acc = stream.accel_mps2[keep_mask]
    gyr = stream.gyro_rads[keep_mask]
    vib = stream.vib_rms_mps2[keep_mask]
    press = stream.pressure_pa[keep_mask] if stream.pressure_pa is not None else None

    # 2. Réparation des wraps 32 bits et discontinuités temporelles
    wrap32_s = (2**32) * 1e-6
    dt = np.diff(t_s)
    wrap_repaired = 0
    jumps_repaired = 0

    if np.any(dt <= 0.0) or np.any(dt > max_valid_dt_s):
        valid_dts = dt[(dt > 1e-4) & (dt < 0.05)]
        nom_dt = float(np.median(valid_dts)) if len(valid_dts) > 0 else (1.0 / STREAM_ODR_HZ)
        t_clean = np.empty_like(t_s)
        t_clean[0] = t_s[0]
        for i in range(1, len(t_s)):
            d = float(t_s[i] - t_s[i - 1])
            if 0.0 < d <= max_valid_dt_s:
                t_clean[i] = t_clean[i - 1] + d
            elif abs(d + wrap32_s) <= 2.0:
                wrap_repaired += 1
                d_unwrapped = d + wrap32_s
                t_clean[i] = t_clean[i - 1] + (d_unwrapped if 0.0 < d_unwrapped <= max_valid_dt_s else nom_dt)
            else:
                jumps_repaired += 1
                t_clean[i] = t_clean[i - 1] + nom_dt
        t_s = t_clean

    cleaned = ImuStream(
        t_s=t_s,
        accel_mps2=acc,
        gyro_rads=gyr,
        vib_rms_mps2=vib,
        boot_side=stream.boot_side,
        is_simulated=stream.is_simulated,
        pressure_pa=press,
    )
    report = SanitizeReport(
        original_samples=n_orig,
        cleaned_samples=len(t_s),
        duplicate_packets_removed=dup_pkts,
        wrap32_repaired=wrap_repaired,
        timestamp_jumps_repaired=jumps_repaired,
    )
    return cleaned, report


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


def _parse_gpx_native(path: Path) -> tuple[
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64] | None,
    NDArray[np.float64] | None,
    float,
]:
    """Parseur GPX 1.1 natif (stdlib xml.etree, zéro dépendance externe)."""
    tree = ET.parse(path)
    root = tree.getroot()

    t_list: list[float] = []
    lat_list: list[float] = []
    lon_list: list[float] = []
    alt_list: list[float] = []
    hr_list: list[float] = []
    spd_list: list[float] = []

    for elem in root.iter():
        if not elem.tag.endswith("trkpt"):
            continue
        lat_str = elem.attrib.get("lat")
        lon_str = elem.attrib.get("lon")
        if lat_str is None or lon_str is None:
            continue

        t_val: float | None = None
        ele_val: float | None = None
        hr_val = np.nan
        spd_val = np.nan

        for child in elem:
            tag = child.tag.split("}")[-1]
            if tag == "time" and child.text:
                t_val = datetime.fromisoformat(child.text.replace("Z", "+00:00")).timestamp()
            elif tag == "ele" and child.text:
                ele_val = float(child.text)
            elif tag == "extensions":
                for ext in child.iter():
                    etag = ext.tag.split("}")[-1]
                    if etag == "hr" and ext.text:
                        hr_val = float(ext.text)
                    elif etag == "speed" and ext.text:
                        spd_val = float(ext.text)

        if t_val is not None and ele_val is not None:
            t_list.append(t_val)
            lat_list.append(float(lat_str))
            lon_list.append(float(lon_str))
            alt_list.append(ele_val)
            hr_list.append(hr_val)
            spd_list.append(spd_val)

    if len(t_list) < 2:
        raise ValueError(f"Pas assez de points GPS horodatés dans {path}")

    t_unix = np.asarray(t_list, dtype=np.float64)
    start_unix = float(t_unix[0])
    hr_arr = np.asarray(hr_list, dtype=np.float64)
    spd_arr = np.asarray(spd_list, dtype=np.float64)
    return (
        t_unix - start_unix,
        np.asarray(lat_list, dtype=np.float64),
        np.asarray(lon_list, dtype=np.float64),
        np.asarray(alt_list, dtype=np.float64),
        hr_arr if np.any(np.isfinite(hr_arr)) else None,
        spd_arr if np.any(np.isfinite(spd_arr)) else None,
        start_unix,
    )


def _parse_fit_native(path: Path) -> tuple[
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64],
    NDArray[np.float64] | None,
    NDArray[np.float64] | None,
    float,
]:
    """Parseur binaire Garmin/COROS FIT natif (global msg 20 = record, sans dépendance externe)."""
    data = path.read_bytes()
    if len(data) < 14 or data[8:12] != b".FIT":
        raise ValueError(f"En-tête FIT invalide dans {path}")

    header_size = data[0]
    data_size = struct.unpack_from("<I", data, 4)[0]
    pos = header_size
    end = min(len(data), header_size + data_size)

    # Local message type -> (global_msg_num, endian_char, list[(field_num, size, base_type)], dev_size)
    local_defs: dict[int, tuple[int, str, list[tuple[int, int, int]], int]] = {}
    last_timestamp = 0

    t_list: list[float] = []
    lat_list: list[float] = []
    lon_list: list[float] = []
    alt_list: list[float] = []
    hr_list: list[float] = []
    spd_list: list[float] = []

    semicircle_to_deg = 180.0 / (2**31)

    while pos < end:
        rec_hdr = data[pos]
        pos += 1

        if rec_hdr & 0x80:
            # Compressed Timestamp Header
            local_msg_type = (rec_hdr >> 5) & 0x03
            time_offset = rec_hdr & 0x1F
            if time_offset >= (last_timestamp & 0x1F):
                last_timestamp = (last_timestamp & ~0x1F) + time_offset
            else:
                last_timestamp = (last_timestamp & ~0x1F) + 0x20 + time_offset
            is_def = False
            has_dev = False
        else:
            is_def = bool(rec_hdr & 0x40)
            has_dev = bool(rec_hdr & 0x20)
            local_msg_type = rec_hdr & 0x0F

        if is_def:
            if pos + 5 > end:
                break
            arch = data[pos + 1]
            endian = ">" if arch == 1 else "<"
            global_msg_num = struct.unpack_from(f"{endian}H", data, pos + 2)[0]
            num_fields = data[pos + 4]
            pos += 5

            fields: list[tuple[int, int, int]] = []
            for _ in range(num_fields):
                f_num, f_size, f_type = data[pos], data[pos + 1], data[pos + 2]
                pos += 3
                fields.append((f_num, f_size, f_type))

            dev_bytes = 0
            if has_dev:
                num_dev_fields = data[pos]
                pos += 1
                for _ in range(num_dev_fields):
                    dev_bytes += data[pos + 1]
                    pos += 3

            local_defs[local_msg_type] = (global_msg_num, endian, fields, dev_bytes)
        else:
            defn = local_defs.get(local_msg_type)
            if defn is None:
                break
            global_msg_num, endian, fields, dev_bytes = defn

            if global_msg_num != 20:
                # Sauter rapidement tout message non-record
                skip = sum(f[1] for f in fields) + dev_bytes
                pos += skip
                continue

            ts_val: int | None = None
            lat_raw: int | None = None
            lon_raw: int | None = None
            alt_raw: int | None = None
            enh_alt_raw: int | None = None
            hr_raw: int | None = None
            spd_raw: int | None = None
            enh_spd_raw: int | None = None

            for f_num, f_size, f_type in fields:
                if pos + f_size > end:
                    break
                fmt_info = _FIT_BASE_TYPE_FMT.get(f_type)
                if fmt_info is not None and f_size == fmt_info[1] and fmt_info[0] != "s":
                    val = struct.unpack_from(f"{endian}{fmt_info[0]}", data, pos)[0]
                    if f_num == 253 and val != 0xFFFFFFFF:
                        ts_val = int(val)
                        last_timestamp = ts_val
                    elif f_num == 0 and val != 0x7FFFFFFF:
                        lat_raw = int(val)
                    elif f_num == 1 and val != 0x7FFFFFFF:
                        lon_raw = int(val)
                    elif f_num == 2 and val != 0xFFFF:
                        alt_raw = int(val)
                    elif f_num == 78 and val != 0xFFFFFFFF:
                        enh_alt_raw = int(val)
                    elif f_num == 3 and val != 0xFF:
                        hr_raw = int(val)
                    elif f_num == 6 and val != 0xFFFF:
                        spd_raw = int(val)
                    elif f_num == 73 and val != 0xFFFFFFFF:
                        enh_spd_raw = int(val)
                pos += f_size
            pos += dev_bytes

            if ts_val is None and (rec_hdr & 0x80):
                ts_val = last_timestamp

            if ts_val is not None and lat_raw is not None and lon_raw is not None:
                if enh_alt_raw is not None:
                    alt_m = enh_alt_raw / 5.0 - 500.0
                elif alt_raw is not None:
                    alt_m = alt_raw / 5.0 - 500.0
                else:
                    alt_m = np.nan

                if enh_spd_raw is not None:
                    spd_mps = enh_spd_raw / 1000.0
                elif spd_raw is not None:
                    spd_mps = spd_raw / 1000.0
                else:
                    spd_mps = np.nan

                if np.isfinite(alt_m):
                    t_list.append(float(ts_val + _FIT_EPOCH_UNIX))
                    lat_list.append(lat_raw * semicircle_to_deg)
                    lon_list.append(lon_raw * semicircle_to_deg)
                    alt_list.append(alt_m)
                    hr_list.append(float(hr_raw) if hr_raw is not None else np.nan)
                    spd_list.append(spd_mps)

    if len(t_list) < 2:
        raise ValueError(f"Pas assez d'enregistrements GPS valides dans {path}")

    t_unix = np.asarray(t_list, dtype=np.float64)
    start_unix = float(t_unix[0])
    hr_arr = np.asarray(hr_list, dtype=np.float64)
    spd_arr = np.asarray(spd_list, dtype=np.float64)
    return (
        t_unix - start_unix,
        np.asarray(lat_list, dtype=np.float64),
        np.asarray(lon_list, dtype=np.float64),
        np.asarray(alt_list, dtype=np.float64),
        hr_arr if np.any(np.isfinite(hr_arr)) else None,
        spd_arr if np.any(np.isfinite(spd_arr)) else None,
        start_unix,
    )


def load_gps_file(path: str | Path) -> GpsTrack:
    """Charge un fichier `.fit` (Garmin / COROS / Apple Watch) ou `.gpx` vers `GpsTrack` ENU."""
    p = Path(path)
    suffix = p.suffix.lower()

    if suffix == ".gpx":
        t_s, lat, lon, alt, hr, spd, start_unix = _parse_gpx_native(p)
    elif suffix == ".fit":
        t_s, lat, lon, alt, hr, spd, start_unix = _parse_fit_native(p)
    else:
        raise ValueError(f"Format GPS non supporté ({suffix}). Attendu : .fit ou .gpx")

    # Dédupliquer d'éventuels timestamps identiques pour éviter toute division par zéro dans gradient
    keep = np.concatenate([[True], np.diff(t_s) > 1e-3])
    t_s = t_s[keep]
    lat = lat[keep]
    lon = lon[keep]
    alt = alt[keep]
    if hr is not None:
        hr = hr[keep]
    if spd is not None:
        spd = spd[keep]

    pos_enu = geodetic_to_local_enu(lat, lon, alt)
    vel_enu = np.gradient(pos_enu, t_s, axis=0)
    return GpsTrack(
        t_s=t_s,
        pos_enu_m=pos_enu,
        vel_enu_mps=vel_enu,
        alt_m=alt,
        hr_bpm=hr,
        speed_watch_mps=spd,
        start_unix_s=start_unix,
    )
