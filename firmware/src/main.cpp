#include <Arduino.h>
#include <math.h>

#if defined(SLOPE_TARGET_ESP32C3)
#include <Preferences.h>
#endif

#include "hal_ble.h"
#include "hal_imu.h"
#include "hal_storage.h"
#include "slope_config.h"
#include "slope_dsp.h"

namespace {

slope::HalImu               g_imu;
slope::HalStorage           g_storage;
slope::HalBle               g_ble;
slope::ImuPipeline416To104  g_dsp;
slope::FlashBlockBuilder    g_block_builder;

#if defined(SLOPE_TARGET_ESP32C3)
Preferences                 g_prefs;
#endif

slope::BootSide             g_boot_side        = slope::BootSide::Right;
uint16_t                    g_session_id       = 1u;
uint16_t                    g_live_seq         = 0u;
uint32_t                    g_samples_104      = 0u;
int16_t                     g_last_temp_c      = 2000;
uint16_t                    g_last_batt_mv     = 0u;
bool                        g_imu_saturated    = false;

// Auto-pause Flash sur télésiège / immobilité (préserve la capacité Flash 2 Mo)
bool                        g_auto_pause_en    = true;
bool                        g_auto_paused      = false;
uint32_t                    g_still_since_ms   = 0u;

slope::SlopeLivePacket      g_live_pkt{};
uint8_t                     g_live_idx         = 0u;

uint32_t                    g_next_imu_us      = 0u;
uint32_t                    g_last_stat_ms     = 0u;

// État non bloquant du transfert BLE FlashDump (1 fragment de 134 o toutes les 15 ms)
bool                        g_dump_active      = false;
uint32_t                    g_dump_cur_blk     = 0u;
uint32_t                    g_dump_end_blk     = 0u;
uint8_t                     g_dump_chunk       = 0u;
uint32_t                    g_last_dump_ms     = 0u;
slope::SlopeFlashBlock      g_dump_buf{};

uint64_t monotonic_us() {
#if defined(SLOPE_TARGET_ESP32C3)
    return static_cast<uint64_t>(esp_timer_get_time());
#else
    static uint32_t prev_us = 0u;
    static uint64_t high_us = 0u;
    const uint32_t now_us = micros();
    if (now_us < prev_us) {
        high_us += (1ULL << 32);
    }
    prev_us = now_us;
    return high_us | now_us;
#endif
}

uint16_t read_battery_mv() {
#if defined(SLOPE_TARGET_NRF52840) && defined(PIN_VBAT)
    // Seeed XIAO nRF52840 Sense : pont diviseur 1M / 510k activé par VBAT_ENABLE (LOW = ON)
#if defined(VBAT_ENABLE)
    pinMode(VBAT_ENABLE, OUTPUT);
    digitalWrite(VBAT_ENABLE, LOW);
#endif
    analogReadResolution(12);
    const uint32_t raw = static_cast<uint32_t>(analogRead(PIN_VBAT));
    // Référence 3.6 V (AR_DEFAULT) sur 4095 pas, facteur pont = (1000 + 510) / 510 ≈ 2.9608
    const float mv = (static_cast<float>(raw) * 3600.0f / 4095.0f) * (1510.0f / 510.0f);
    return static_cast<uint16_t>(mv + 0.5f);
#elif defined(SLOPE_TARGET_ESP32C3) && defined(SLOPE_PIN_VBAT)
    // Pont diviseur externe optionnel (ex. 200k / 200k -> x2) sur SLOPE_PIN_VBAT
    const uint32_t mv = static_cast<uint32_t>(analogReadMilliVolts(SLOPE_PIN_VBAT)) * 2u;
    return static_cast<uint16_t>(mv);
#else
    // Aucun pont diviseur VBAT câblé (alimentation USB ou proto nu) : 0 = inconnu
    return 0u;
#endif
}

void save_boot_side(slope::BootSide side) {
#if defined(SLOPE_TARGET_ESP32C3)
    if (g_prefs.begin("slope", false)) {
        g_prefs.putUChar("side", static_cast<uint8_t>(side));
        g_prefs.end();
    }
#else
    (void)side;
#endif
}

slope::BootSide load_boot_side() {
#if defined(SLOPE_TARGET_ESP32C3)
    slope::BootSide side = slope::BootSide::Right;
    if (g_prefs.begin("slope", true)) {
        const uint8_t v = g_prefs.getUChar("side", static_cast<uint8_t>(slope::BootSide::Right));
        if (v <= static_cast<uint8_t>(slope::BootSide::Unconfigured)) {
            side = static_cast<slope::BootSide>(v);
        }
        g_prefs.end();
    }
    return side;
#else
    return slope::BootSide::Right;
#endif
}

uint8_t current_flags() {
    uint8_t flags = 0u;
    if (g_boot_side == slope::BootSide::Right) {
        flags |= slope::kFlagBootRight;
    }
    if (g_storage.is_recording()) {
        flags |= slope::kFlagFlashActive;
    }
    if (g_imu_saturated) {
        flags |= slope::kFlagImuSaturated;
    }
    if (g_imu.is_simulated()) {
        flags |= slope::kFlagImuSimulated;
    }
    if (g_auto_paused) {
        flags |= slope::kFlagAutoPaused;
    }
    return flags;
}

void update_status_led(uint32_t now_ms) {
#if defined(LED_BUILTIN)
    bool on = false;
    if (g_storage.is_recording() && !g_auto_paused) {
        // Clignotement rapide (4 Hz) : enregistrement actif
        on = ((now_ms / 125u) % 2u) == 0u;
    } else if (g_ble.is_connected()) {
        // Fixe : connecté BLE
        on = true;
    } else {
        // Flash court toutes les 2 s : prêt / advertising / auto-pause
        on = (now_ms % 2000u) < 80u;
    }
    digitalWrite(LED_BUILTIN, on ? LOW : HIGH); // LED active-bas sur XIAO
#else
    (void)now_ms;
#endif
}

void update_auto_pause(float ax_g, float ay_g, float az_g,
                       float gx_dps, float gy_dps, float gz_dps,
                       uint32_t now_ms) {
    if (!g_auto_pause_en || g_imu.is_simulated()) {
        g_auto_paused = false;
        g_still_since_ms = 0u;
        return;
    }
    const float acc_norm_g = sqrtf(ax_g * ax_g + ay_g * ay_g + az_g * az_g);
    const float gyro_norm  = sqrtf(gx_dps * gx_dps + gy_dps * gy_dps + gz_dps * gz_dps);
    // Immobile / télésiège calme : ||a|| proche de 1g et rotation < 5 deg/s
    const bool is_still = (fabsf(acc_norm_g - 1.0f) < 0.06f) && (gyro_norm < 5.0f);
    if (is_still) {
        if (g_still_since_ms == 0u) {
            g_still_since_ms = now_ms;
        } else if (!g_auto_paused && (now_ms - g_still_since_ms >= slope::kAutoPauseTimeoutMs)) {
            g_auto_paused = true;
            g_storage.flush();
        }
    } else {
        g_still_since_ms = 0u;
        g_auto_paused    = false;
    }
}

void process_imu_sample_416hz(float ax_g, float ay_g, float az_g,
                              float gx_dps, float gy_dps, float gz_dps,
                              bool saturated, uint64_t ts64_us, uint32_t now_ms) {
    if (saturated) {
        g_imu_saturated = true;
    }

    slope::SlopeSample decimated{};
    if (!g_dsp.push_416hz(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps, &decimated)) {
        return;
    }

    ++g_samples_104;
    update_auto_pause(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps, now_ms);

    // 1. Remplissage du lot BLE LiveData (10 éch. -> ~10.4 paquets/s)
    if (g_live_idx == 0u) {
        g_live_pkt.seq   = g_live_seq++;
        g_live_pkt.t0_us = static_cast<uint32_t>(ts64_us & 0xFFFFFFFFULL);
        g_live_pkt.dt_us = slope::kStreamPeriodUs;
        g_live_pkt.flags = current_flags();
    }
    g_live_pkt.samples[g_live_idx++] = decimated;

    if (g_live_idx >= slope::kLiveBatchSamples) {
        g_live_pkt.count = g_live_idx;
        g_live_pkt.flags = current_flags();
        g_ble.notify_live_packet(g_live_pkt);
        g_live_idx      = 0u;
        g_imu_saturated = false;
    }

    // 2. Écriture page de 256 octets (.slp) si l'enregistrement Flash est actif et hors auto-pause
    if (g_storage.is_recording() && !g_auto_paused) {
        slope::SlopeFlashBlock block{};
        if (g_block_builder.push_sample(
                ts64_us, decimated, current_flags(), g_last_batt_mv, g_last_temp_c, &block)) {
            g_storage.write_block(block);
        }
    }
}

void on_config_command(slope::ConfigOpcode opcode) {
    switch (opcode) {
        case slope::ConfigOpcode::StartRecording:
            ++g_session_id;
            g_block_builder.reset(g_session_id);
            g_auto_paused    = false;
            g_still_since_ms = 0u;
            g_storage.start_recording();
            Serial.printf("[CMD] Recording STARTED (session=%u)\n",
                          static_cast<unsigned>(g_session_id));
            break;
        case slope::ConfigOpcode::StopRecording:
            g_storage.stop_recording();
            Serial.println("[CMD] Recording STOPPED");
            break;
        case slope::ConfigOpcode::EraseFlash:
            g_storage.erase_all();
            g_session_id = 0u;
            Serial.println("[CMD] Flash ERASED");
            break;
        case slope::ConfigOpcode::SetBootLeft:
            g_boot_side = slope::BootSide::Left;
            save_boot_side(g_boot_side);
            Serial.println("[CMD] Boot side = LEFT (saved)");
            break;
        case slope::ConfigOpcode::SetBootRight:
            g_boot_side = slope::BootSide::Right;
            save_boot_side(g_boot_side);
            Serial.println("[CMD] Boot side = RIGHT (saved)");
            break;
        case slope::ConfigOpcode::SetAutoPauseOff:
            g_auto_pause_en = false;
            g_auto_paused   = false;
            Serial.println("[CMD] Auto-pause OFF");
            break;
        case slope::ConfigOpcode::SetAutoPauseOn:
            g_auto_pause_en = true;
            Serial.println("[CMD] Auto-pause ON");
            break;
    }
}

void handle_serial_cli() {
    while (Serial.available() > 0) {
        const char ch = static_cast<char>(Serial.read());
        if (ch == 's') {
            on_config_command(slope::ConfigOpcode::StartRecording);
        } else if (ch == 'p') {
            on_config_command(slope::ConfigOpcode::StopRecording);
        } else if (ch == 'e') {
            on_config_command(slope::ConfigOpcode::EraseFlash);
        } else if (ch == 'a') {
            on_config_command(g_auto_pause_en ? slope::ConfigOpcode::SetAutoPauseOff
                                              : slope::ConfigOpcode::SetAutoPauseOn);
        } else if (ch == 'i') {
            Serial.printf(
                "[INFO] IMU=%s (FIFO=%s overruns=%lu) | BLE=%s | Rec=%s (AutoPause=%s) | "
                "Flash=%lu/%lu blk | Batt=%u mV | Temp=%.2f C\n",
                g_imu.is_simulated() ? "SYNTHETIC_416HZ" : "LSM6DS3_416HZ",
                g_imu.uses_fifo() ? "ON" : "OFF",
                static_cast<unsigned long>(g_imu.fifo_overruns()),
                g_ble.is_connected() ? "CONNECTED" : "ADV",
                g_storage.is_recording() ? "ON" : "OFF",
                g_auto_paused ? "PAUSED" : (g_auto_pause_en ? "ARMED" : "OFF"),
                static_cast<unsigned long>(g_storage.blocks_used()),
                static_cast<unsigned long>(g_storage.capacity_blocks()),
                static_cast<unsigned>(g_last_batt_mv),
                static_cast<float>(g_last_temp_c) / 100.0f);
        } else if (ch == 'v') {
            const uint32_t total = g_storage.blocks_used();
            uint32_t ok_crc = 0u;
            uint16_t min_vib = 65535u, max_vib = 0u;
            slope::SlopeFlashBlock blk{};
            g_storage.begin_read_session();
            for (uint32_t b = 0u; b < total; ++b) {
                if (g_storage.read_block(b, &blk) && blk.magic == slope::kFlashMagic) {
                    const uint16_t calc = slope::crc16_ccitt_false(
                        reinterpret_cast<const uint8_t*>(&blk),
                        sizeof(slope::SlopeFlashBlock) - sizeof(uint16_t));
                    if (calc == blk.crc16) {
                        ++ok_crc;
                        for (uint8_t k = 0u; k < blk.sample_count; ++k) {
                            if (blk.samples[k].vib_rms < min_vib) min_vib = blk.samples[k].vib_rms;
                            if (blk.samples[k].vib_rms > max_vib) max_vib = blk.samples[k].vib_rms;
                        }
                    }
                }
            }
            g_storage.end_read_session();
            Serial.printf(
                "[VERIFY] %lu/%lu blocs Flash CRC-16 OK (%lu octets) | Vib RMS min=%u mg, max=%u mg\n",
                static_cast<unsigned long>(ok_crc),
                static_cast<unsigned long>(total),
                static_cast<unsigned long>(ok_crc * sizeof(slope::SlopeFlashBlock)),
                total > 0u ? min_vib : 0u,
                max_vib);
        }
    }
}

void on_dump_request(uint32_t start_block, uint32_t block_count) {
    const uint32_t total = g_storage.blocks_used();
    if (start_block >= total) {
        g_dump_active = false;
        g_ble.notify_dump_eof();
        return;
    }
    const uint32_t end_blk =
        (block_count == 0u || start_block + block_count > total) ? total : (start_block + block_count);
    g_storage.begin_read_session();
    g_dump_cur_blk = start_block;
    g_dump_end_blk = end_blk;
    g_dump_chunk   = 0u;
    g_dump_active  = true;
    g_last_dump_ms = millis();
    Serial.printf("[DUMP] Start BLE transfer: blocks [%lu .. %lu)\n",
                  static_cast<unsigned long>(start_block),
                  static_cast<unsigned long>(end_blk));
}

void service_flash_dump(uint32_t now_ms) {
    if (!g_dump_active) return;
    if (!g_ble.is_connected()) {
        g_dump_active = false;
        g_storage.end_read_session();
        return;
    }
    if (now_ms - g_last_dump_ms < 15u) {
        return;
    }
    g_last_dump_ms = now_ms;

    if (g_dump_cur_blk >= g_dump_end_blk) {
        g_dump_active = false;
        g_storage.end_read_session();
        g_ble.notify_dump_eof();
        Serial.println("[DUMP] BLE transfer complete (EOF sent)");
        return;
    }

    if (g_dump_chunk == 0u) {
        if (!g_storage.read_block(g_dump_cur_blk, &g_dump_buf)) {
            g_dump_active = false;
            g_storage.end_read_session();
            g_ble.notify_dump_eof();
            return;
        }
    }

    slope::SlopeDumpChunk chunk{};
    chunk.block_idx    = g_dump_cur_blk;
    chunk.chunk_id     = g_dump_chunk;
    chunk.total_chunks = slope::kDumpChunkCount;
    const uint8_t* raw = reinterpret_cast<const uint8_t*>(&g_dump_buf);
    memcpy(chunk.payload, raw + g_dump_chunk * slope::kDumpChunkBytes, slope::kDumpChunkBytes);
    g_ble.notify_dump_chunk(chunk);

    ++g_dump_chunk;
    if (g_dump_chunk >= slope::kDumpChunkCount) {
        g_dump_chunk = 0u;
        ++g_dump_cur_blk;
    }
}

} // namespace

void setup() {
    Serial.begin(115200);
#if defined(LED_BUILTIN)
    pinMode(LED_BUILTIN, OUTPUT);
    digitalWrite(LED_BUILTIN, HIGH);
#endif

    const uint32_t t_wait = millis();
    while (!Serial && (millis() - t_wait < 1500u)) {
        delay(10);
    }

    g_boot_side         = load_boot_side();
    const bool imu_ok   = g_imu.begin();
    const bool flash_ok = g_storage.begin();
    g_session_id        = g_storage.last_session_id();
    g_last_batt_mv      = read_battery_mv();
    (void)g_imu.read_temperature(&g_last_temp_c);
    const bool ble_ok   = g_ble.begin(g_boot_side, on_config_command, on_dump_request);

    Serial.println("====================================================");
    Serial.printf(" Slope Firmware v%d.%d.%d — Ready\n",
                  SLOPE_FW_VERSION_MAJOR, SLOPE_FW_VERSION_MINOR, SLOPE_FW_VERSION_PATCH);
#if defined(SLOPE_TARGET_ESP32C3)
    Serial.println(" Target : Seeed Studio XIAO ESP32C3");
#elif defined(SLOPE_TARGET_NRF52840)
    Serial.println(" Target : Seeed Studio XIAO nRF52840 Sense");
#endif
    Serial.printf(" IMU    : %s (WHO_AM_I=0x%02X, FIFO=%s, init=%d)\n",
                  g_imu.is_simulated() ? "SYNTHETIC SKIER (no GY-LSM6DS3 on I2C)"
                                       : "Physical LSM6DS3 @ 416 Hz",
                  static_cast<unsigned>(g_imu.who_am_i()),
                  g_imu.uses_fifo() ? "ON" : "OFF",
                  imu_ok ? 1 : 0);
    Serial.printf(" Flash  : %s (%lu/%lu blocks, last_session=%u)\n",
                  flash_ok ? "OK" : "ERR",
                  static_cast<unsigned long>(g_storage.blocks_used()),
                  static_cast<unsigned long>(g_storage.capacity_blocks()),
                  static_cast<unsigned>(g_session_id));
    Serial.printf(" BLE    : %s (%s)\n",
                  ble_ok ? "Advertising" : "ERR",
                  g_boot_side == slope::BootSide::Left ? "SLOPE-L" : "SLOPE-R");
    Serial.println(" Serial : [i]=info  [s]=start  [p]=stop  [a]=auto-pause  [v]=verify  [e]=erase");
    Serial.println("====================================================");

    g_next_imu_us  = micros();
    g_last_stat_ms = millis();
}

void loop() {
    handle_serial_cli();
    const uint32_t now_ms = millis();

    // 1. Acquisition IMU 416 Hz :
    //    - Voie prioritaire : vidage du FIFO matériel LSM6DS3/LSM6DS3TR-C (zéro jitter BLE/Flash)
    //    - Voie repli       : cadencement strict micros() (mode synthétique ou LSM6DSO)
    if (g_imu.uses_fifo()) {
        uint16_t avail = g_imu.available_fifo_samples();
        if (avail > 0u) {
            const uint64_t drain_us = monotonic_us();
            // Bornage par itération de loop pour ne pas retarder le BLE
            const uint16_t to_read = (avail > 32u) ? 32u : avail;
            for (uint16_t k = 0u; k < to_read; ++k) {
                float ax_g = 0.0f, ay_g = 0.0f, az_g = 0.0f;
                float gx_dps = 0.0f, gy_dps = 0.0f, gz_dps = 0.0f;
                bool saturated = false;
                if (!g_imu.read_fifo_sample(&ax_g, &ay_g, &az_g,
                                            &gx_dps, &gy_dps, &gz_dps, &saturated)) {
                    break;
                }
                const uint64_t back_us =
                    static_cast<uint64_t>(avail - 1u - k) * static_cast<uint64_t>(slope::kImuPeriodUs);
                const uint64_t sample_us = (drain_us > back_us) ? (drain_us - back_us) : drain_us;
                process_imu_sample_416hz(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps,
                                         saturated, sample_us, now_ms);
            }
        }
    } else {
        const uint32_t now_us = micros();
        int catchup = 0;
        while (static_cast<int32_t>(now_us - g_next_imu_us) >= 0 && catchup < 4) {
            g_next_imu_us += slope::kImuPeriodUs;
            ++catchup;

            float ax_g = 0.0f, ay_g = 0.0f, az_g = 0.0f;
            float gx_dps = 0.0f, gy_dps = 0.0f, gz_dps = 0.0f;
            bool saturated = false;
            if (!g_imu.read_sample(&ax_g, &ay_g, &az_g,
                                   &gx_dps, &gy_dps, &gz_dps, &g_last_temp_c, &saturated)) {
                continue;
            }
            process_imu_sample_416hz(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps,
                                     saturated, monotonic_us(), now_ms);
        }
    }

    // 2. Service non bloquant du téléchargement FlashDump BLE
    service_flash_dump(now_ms);

    // 3. LED d'état
    update_status_led(now_ms);

    // 4. Mise à jour périodique de la caractéristique `Status` + temp/batterie (1 Hz)
    if (now_ms - g_last_stat_ms >= 1000u) {
        g_last_stat_ms = now_ms;
        if (g_imu.uses_fifo()) {
            (void)g_imu.read_temperature(&g_last_temp_c);
        }
        g_last_batt_mv = read_battery_mv();

        slope::SlopeStatusPayload st{};
        st.fw_major          = SLOPE_FW_VERSION_MAJOR;
        st.fw_minor          = SLOPE_FW_VERSION_MINOR;
        st.boot_side         = static_cast<uint8_t>(g_boot_side);
        st.state_flags       = current_flags();
        st.batt_mv           = g_last_batt_mv;
        st.temp_c_x100       = g_last_temp_c;
        st.flash_blocks_used = g_storage.blocks_used();
        st.sample_counter    = g_samples_104;
        g_ble.update_status(st);
    }
}
