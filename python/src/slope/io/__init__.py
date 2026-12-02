"""Décodage des logs binaires Flash (.slp), trames BLE et fichiers GPS (.fit, .gpx)."""

import struct

# Format struct Python correspondant exactement à SlopeSample (14 octets, little-endian)
SLOPE_SAMPLE_FORMAT = "<hhhhhhH"
SLOPE_SAMPLE_SIZE = struct.calcsize(SLOPE_SAMPLE_FORMAT)
assert SLOPE_SAMPLE_SIZE == 14

FLASH_MAGIC = 0x504C5331
FLASH_BLOCK_SIZE = 256
