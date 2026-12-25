#pragma once

#include <stddef.h>
#include <stdint.h>

namespace slope {

// ============================================================================
// 1. Constantes d'échantillonnage et échelles physiques (Invariants P1/V1/V2)
// ============================================================================
constexpr uint16_t kImuInternalOdrHz  = 416;   // Fréquence interne IMU (Nyquist > 200 Hz)
constexpr uint8_t  kDecimationFactor  = 4;     // 416 Hz / 4 = 104 Hz
constexpr uint16_t kStreamOdrHz       = kImuInternalOdrHz / kDecimationFactor; // 104 Hz
constexpr uint32_t kImuPeriodUs       = 2404;  // ~1e6 / 416 Hz en microsecondes
constexpr uint16_t kStreamPeriodUs    = 9615;  // ~1e6 / 104 Hz en microsecondes

constexpr float    kAccelRangeG       = 16.0f;   // +/- 16 g
constexpr float    kGyroRangeDps      = 2000.0f; // +/- 2000 deg/s
constexpr float    kAccelLsbToG       = 0.000488f; // Sensibilité typique LSM6DS3 FS=+/-16g (0.488 mg/LSB)
constexpr float    kGyroLsbToDps      = 0.070f;    // Sensibilité typique LSM6DS3 FS=+/-2000dps (70 mdps/LSB)

// Échelle normalisée dans les structures binaires SlopeSample (pleine échelle int16)
constexpr float    kSampleGToInt16    = 32767.0f / kAccelRangeG;
constexpr float    kSampleDpsToInt16  = 32767.0f / kGyroRangeDps;

// Gestion d'énergie : timeouts adaptatifs & auto-pause Flash
constexpr uint32_t kSleepTimeoutIdleMs      = 60000;  // 1 min : veille rapide si non connecté BLE & hors REC
constexpr uint32_t kSleepTimeoutConnectedMs = 180000; // 3 min : veille si connecté BLE
constexpr uint32_t kSleepTimeoutRecordingMs = 180000; // 3 min : arrêt propre REC + veille après immobilité prolongée
constexpr uint32_t kSleepTimeoutMs          = kSleepTimeoutConnectedMs;
constexpr uint32_t kAutoPauseTimeoutMs      = 30000;  // 30 s  : auto-pause Flash sur télésiège / immobilité

// Seuils logiciels sur signal filtré LP 30 Hz (104 Hz)
constexpr float    kStillAccelTolG          = 0.08f;  // Immobilité fine (auto-pause REC) : |‖a‖ - 1g| < 0.08 g
constexpr float    kStillGyroMaxDps         = 6.0f;   // Immobilité fine (auto-pause REC) : ‖ω - b_g‖ < 6 deg/s
constexpr float    kGyroMaxStaticBiasDps    = 20.0f;  // Plage max d'offset zéro-rate MEMS (LSM6DS3 ±10 dps + marge froid)
constexpr float    kStillGyroVarMaxDps      = 2.5f;   // Variation max autour du suivi court-terme pour verrouiller le biais
constexpr uint16_t kGyroBiasLockSamples104  = 52u;    // ~0.5 s immobile @ 104 Hz pour verrouiller le biais gyro
constexpr uint16_t kGyroBiasRelockSamples104 = 208u;  // ~2.0 s immobile @ 104 Hz pour reverrouiller après forte dérive thermique
constexpr float    kGyroTrackEmaAlpha       = 0.05f;  // Suivi court-terme (~0.2 s @ 104 Hz) pour détecter un plateau constant
constexpr float    kGyroBiasEmaAlpha        = 0.005f; // Suivi lent de la dérive thermique du biais (~2 s @ 104 Hz)
constexpr float    kBigMotionAccelDeltaG    = 0.25f;  // Gros mouvement (maintien éveillé) : |‖a‖ - 1g| > 0.25 g
constexpr float    kBigMotionGyroMinDps     = 25.0f;  // Gros mouvement (maintien éveillé) : ‖ω - b_g‖ > 25 deg/s
constexpr uint8_t  kBigMotionMinSamples104  = 5u;     // Maintenu >= ~48 ms @ 104 Hz (filtre micro-chocs)

// Paramètres matériels Wake-on-Motion LSM6DS3 / LSM6DS3TR-C (mode ENREGISTREMENT actif)
// Filtre passe-haut (SLOPE_FDS=1, fc ≈ 0.26 Hz @ 26 Hz) + FS = +/-2g (1 LSB = 2g/64 = 31.25 mg)
// -> 3 LSB = 93.75 mg maintenu sur 2 cycles (WAKE_DUR=1 -> 77 ms) + LIR=1 (INT1 latché HAUT) :
// réveille au moindre mouvement naturel de la chaussure (soulever, incliner ~10°, faire un pas).
constexpr uint8_t  kWomThresholdLsb         = 3u;
constexpr uint8_t  kWomDurationCycles       = 1u;

// Paramètres matériels Double-Tap LSM6DS3 / LSM6DS3TR-C (mode HORS ENREGISTREMENT / transport)
// ODR = 416 Hz, FS = +/-2g (1 LSB = 2g/32 = 62.5 mg), axes X/Y/Z activés, LIR=1 :
// -> 10 LSB = 625 mg ; INT_DUR2 = 0x7F (DUR ≈ 538 ms, QUIET ≈ 29 ms, SHOCK ≈ 58 ms, ST AN4650).
// Empêche tout réveil parasite dans un sac/voiture ; 2 taps francs sur le capteur réveillent le MCU.
constexpr uint8_t  kDoubleTapThresholdLsb   = 10u;
constexpr uint8_t  kDoubleTapIntDur2        = 0x7Fu;

// Baromètre BMP390 : polling 10 Hz + auto-pause télésiège (uniquement si auto_pause_en == true,
// désactivable pour ski de rando / ski de fond afin d'enregistrer les montées)
constexpr uint32_t kBaroPollPeriodMs        = 100u;    // 10 Hz non bloquant
constexpr uint8_t  kBaroVzWindowSamples     = 50u;     // Fenêtre glissante 5.0 s @ 10 Hz
constexpr float    kBaroLiftClimbMinMps     = 0.35f;   // Montée soutenue > +0.35 m/s (télésiège/télécabine)
constexpr uint32_t kBaroLiftConfirmMs       = 6000u;   // Maintenu >= 6 s avant pause télésiège
constexpr uint16_t kBaroLiftMaxVibMg        = 150u;    // Faible vibration neige (distingue glisse/marche)
constexpr float    kBaroDescentResumeMps    = -0.35f;  // Reprise immédiate au début de descente
constexpr uint16_t kBaroDescentResumeVibMg  = 300u;    // Ou reprise immédiate sur appui/carving franc
constexpr uint16_t kBatteryLowMv            = 3550u;   // Seuil alerte LED orange batterie faible (~15 % au froid)

// Paramètres OTA firmware BLE-only (v0.5.0+, ESP32-C3 dual-slot anti-brick)
constexpr uint16_t kOtaMaxPayloadBytes      = 240u;    // 4 o offset + 240 o payload = 244 o <= MTU 247 - 3
constexpr uint16_t kOtaWindowBufferBytes    = 4096u;   // Tampon RAM statique = 1 secteur Flash 4 Ko
constexpr uint16_t kOtaDefaultWindowBytes   = 3840u;   // 16 paquets * 240 o par fenêtre ACK
constexpr uint16_t kOtaMinBatteryMv         = 3650u;   // Refus OTA si batterie mesurée < 3,65 V
constexpr uint32_t kOtaRollbackConfirmMs    = 3000u;   // Validation anti-rollback après 3 s de boot sain
constexpr uint32_t kOtaIdleTimeoutMs        = 20000u;  // Abandon auto si silence BLE > 20 s pendant OTA
constexpr uint32_t kOtaResyncQuietMs        = 30u;     // Drain rafale avant ACK_WINDOW sur paquet manquant
constexpr uint32_t kOtaPartialFlushMs       = 250u;    // Flush fenêtre partielle si dernier paquet perdu

constexpr uint8_t  kLiveBatchSamples   = 10;     // 10 échantillons par paquet BLE (~10.4 Hz)
constexpr uint8_t  kFlashBlockSamples  = 16;     // 16 échantillons par page Flash de 256 o

// ============================================================================
// 2. Identifiants GATT BLE (UUID 128-bit Slope — docs/protocol-ble.md)
// ============================================================================
constexpr const char* kUuidSlopeService  = "534c0001-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharConfig    = "534c0002-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharLiveData  = "534c0003-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharSync      = "534c0004-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharFlashDump = "534c0005-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharStatus    = "534c0006-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharOtaCtrl   = "534c0007-4500-4000-8000-00805f9b34fb";
constexpr const char* kUuidCharOtaData   = "534c0008-4500-4000-8000-00805f9b34fb";

enum class BootSide : uint8_t {
    Left         = 0,
    Right        = 1,
    Unconfigured = 2,
};

// Bits du champ `flags` (SlopeLivePacket, SlopeStatusPayload & SlopeFlashBlock)
constexpr uint8_t kFlagBootRight     = (1u << 0); // 0 = Left, 1 = Right
constexpr uint8_t kFlagFlashActive   = (1u << 1); // Enregistrement Flash armé / actif
constexpr uint8_t kFlagImuSaturated  = (1u << 2); // Saturation accel (+/-16g) ou gyro (+/-2000 dps)
constexpr uint8_t kFlagImuSimulated  = (1u << 3); // 1 = Mode synthétique (pas d'IMU physique détecté)
constexpr uint8_t kFlagAutoPaused    = (1u << 4); // 1 = Enregistrement Flash en pause auto (immobile ou télésiège)
constexpr uint8_t kFlagBaroPresent   = (1u << 5); // 1 = Baromètre BMP390/BMP388 physique détecté sur I2C
constexpr uint8_t kFlagOtaActive     = (1u << 6); // 1 = Mise à jour firmware OTA BLE en cours

// Commandes de contrôle pour la caractéristique `Config` (1er octet)
enum class ConfigOpcode : uint8_t {
    StopRecording   = 0x00,
    StartRecording  = 0x01,
    EraseFlash      = 0x02,
    SetBootLeft     = 0x10,
    SetBootRight    = 0x11,
    SetAutoPauseOff = 0x20, // Désactive auto-pause arrêt + télésiège (ski de rando / ski de fond)
    SetAutoPauseOn  = 0x21, // Active auto-pause arrêt + télésiège (ski alpin de piste, défaut)
    EnterSleep      = 0x30, // Force l'entrée en veille profonde (Double-Tap hors REC / Mouvement si REC)
};

// Opcodes de contrôle pour `OtaControl` (`534c0007-...`)
enum class OtaOpcode : uint8_t {
    Start  = 0x01,
    Commit = 0x02,
    Abort  = 0x03,
};

// Codes d'état notifiés par le capteur sur `OtaControl`
enum class OtaStatus : uint8_t {
    OkReady           = 0x00, // START accepté, prêt à recevoir les paquets OtaData
    AckWindow         = 0x01, // Fenêtre flashée (ou resynchronisation sur next_offset)
    CommitOkRebooting = 0x02, // SHA-256 validé + partition boot basculée, reboot imminent
    Aborted           = 0x03, // OTA annulée proprement, reprise acquisition normale
    ErrUnsupported    = 0x10, // Cible sans OTA BLE custom (ex. nRF52840 DFU natif)
    ErrLowBattery     = 0x11, // Tension batterie < 3650 mV
    ErrRecording      = 0x12, // Enregistrement .slp actif (arrêter REC avant OTA)
    ErrTooLarge       = 0x13, // Taille firmware nulle ou > partition OTA cible
    ErrNotActive      = 0x14, // COMMIT reçu sans session active ou transfert incomplet
    ErrFlashWrite     = 0x15, // Échec esp_ota_begin / esp_ota_write / esp_ota_set_boot_partition
    ErrSha256Mismatch = 0x16, // Empreinte SHA-256 calculée différente de l'attendue
    ErrInvalidImage   = 0x17, // Validation binaire ESP-IDF échouée (esp_ota_end)
};

// ============================================================================
// 3. Structures binaires packées (Contrat strict avec docs/protocol-ble.md)
// ============================================================================

#pragma pack(push, 1)

/**
 * Échantillon consolidé à 104 Hz (14 octets).
 */
struct SlopeSample {
    int16_t  ax;       // Accel X filtrée LP 30 Hz (LSB = 16g / 32767)
    int16_t  ay;       // Accel Y filtrée LP 30 Hz
    int16_t  az;       // Accel Z filtrée LP 30 Hz
    int16_t  gx;       // Gyro X filtré LP 30 Hz (LSB = 2000 dps / 32767)
    int16_t  gy;       // Gyro Y filtré LP 30 Hz
    int16_t  gz;       // Gyro Z filtré LP 30 Hz
    uint16_t vib_rms;  // Énergie RMS 50-190 Hz en mg (1 LSB = 1 mg)
};
static_assert(sizeof(SlopeSample) == 14, "SlopeSample must be exactly 14 bytes");

/**
 * Paquet BLE LiveData (150 octets pour K = 10 échantillons).
 */
struct SlopeLivePacket {
    uint16_t    seq;
    uint32_t    t0_us;
    uint16_t    dt_us;
    uint8_t     count;
    uint8_t     flags;
    SlopeSample samples[kLiveBatchSamples];
};
static_assert(sizeof(SlopeLivePacket) == 150, "SlopeLivePacket must be exactly 150 bytes");

/**
 * Trame de synchronisation d'horloge NTP-like (16 octets).
 */
struct SlopeSyncFrame {
    uint64_t t1_phone_us;
    uint64_t t2_sensor_us;
};
static_assert(sizeof(SlopeSyncFrame) == 16, "SlopeSyncFrame must be exactly 16 bytes");

/**
 * État capteur exposé sur la caractéristique `Status` (20 octets, rétrocompatible >= 16 o).
 */
struct SlopeStatusPayload {
    uint8_t  fw_major;
    uint8_t  fw_minor;
    uint8_t  boot_side;
    uint8_t  state_flags;      // kFlagBootRight | kFlagFlashActive | ... | kFlagBaroPresent
    uint16_t batt_mv;
    int16_t  temp_c_x100;
    uint32_t flash_blocks_used;
    uint32_t sample_counter;
    uint32_t pressure_dpa;     // Pression baro en 0.1 Pa (1 LSB ≈ 0.8 cm ; 0 = baromètre absent)
};
static_assert(sizeof(SlopeStatusPayload) == 20, "SlopeStatusPayload must be exactly 20 bytes");

/**
 * Bloc de page Flash NOR / LittleFS (256 octets exactement = 1 page standard).
 */
constexpr uint32_t kFlashMagic = 0x504C5331; // "1SLP" en Little-Endian

struct SlopeFlashBlock {
    uint32_t    magic;                        // 0..3   : 0x504C5331
    uint16_t    session_id;                   // 4..5   : ID de session
    uint32_t    block_idx;                    // 6..9   : Index de bloc
    uint64_t    t0_us;                        // 10..17 : Timestamp 1er échantillon (us)
    uint16_t    dt_us;                        // 18..19 : Période inter-échantillons (us)
    uint8_t     mode_flags;                   // 20     : Mode et côté L/R
    uint8_t     sample_count;                 // 21     : Nb d'échantillons valides (<= 16)
    SlopeSample samples[kFlashBlockSamples];  // 22..245: 16 * 14 = 224 octets
    uint16_t    batt_mv;                      // 246..247: Tension batterie (mV)
    int16_t     temp_c_x100;                  // 248..249: Température (0.01 °C)
    uint32_t    pressure_dpa;                 // 250..253: Pression BMP390 en 0.1 Pa (0 = absent)
    uint16_t    crc16;                        // 254..255: CRC-16/CCITT-FALSE sur [0..253]
};
static_assert(sizeof(SlopeFlashBlock) == 256, "SlopeFlashBlock must be exactly 256 bytes");

/**
 * Requête de téléchargement Flash écrite sur `FlashDump` (8 octets).
 * `block_count == 0` signifie "tous les blocs disponibles depuis start_block".
 */
struct SlopeDumpRequest {
    uint32_t start_block;
    uint32_t block_count;
};
static_assert(sizeof(SlopeDumpRequest) == 8, "SlopeDumpRequest must be exactly 8 bytes");

/**
 * Fragment de transfert Flash notifié sur `FlashDump` (134 octets, compatible MTU iOS/BLE 5).
 */
constexpr uint32_t kDumpEofBlockIdx = 0xFFFFFFFFu;
constexpr uint8_t  kDumpChunkCount  = 2u;
constexpr size_t   kDumpChunkBytes  = 128u;

struct SlopeDumpChunk {
    uint32_t block_idx;
    uint8_t  chunk_id;
    uint8_t  total_chunks;
    uint8_t  payload[kDumpChunkBytes];
};
static_assert(sizeof(SlopeDumpChunk) == 134, "SlopeDumpChunk must be exactly 134 bytes");

/**
 * Requête START d'une mise à jour OTA BLE écrite sur `OtaControl` (39 octets).
 */
struct SlopeOtaStartReq {
    uint8_t  opcode;        // OtaOpcode::Start (0x01)
    uint32_t total_size;    // Taille exacte de l'image .bin (octets)
    uint8_t  sha256[32];    // Empreinte SHA-256 attendue du .bin complet
    uint16_t window_bytes;  // Taille de fenêtre souhaitée (0 -> kOtaDefaultWindowBytes)
};
static_assert(sizeof(SlopeOtaStartReq) == 39, "SlopeOtaStartReq must be exactly 39 bytes");

/**
 * Acquittement / état OTA notifié par le capteur sur `OtaControl` (8 octets).
 */
struct SlopeOtaAck {
    uint8_t  status;        // OtaStatus
    uint8_t  reserved;      // 0
    uint16_t max_chunk;     // Taille max payload utile OtaData (240 o)
    uint32_t next_offset;   // Prochain octet attendu par le capteur
};
static_assert(sizeof(SlopeOtaAck) == 8, "SlopeOtaAck must be exactly 8 bytes");

#pragma pack(pop)

} // namespace slope
