#include <Arduino.h>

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

slope::BootSide             g_boot_side    = slope::BootSide::Right;
uint16_t                    g_session_id   = 1u;
uint16_t                    g_live_seq     = 0u;
uint32_t                    g_samples_104  = 0u;
int16_t                     g_last_temp_c  = 2000;

slope::SlopeLivePacket      g_live_pkt{};
uint8_t                     g_live_idx     = 0u;

uint32_t                    g_next_imu_us  = 0u;
uint32_t                    g_last_stat_ms = 0u;

// État non bloquant du transfert BLE FlashDump (1 fragment de 134 o toutes les 15 ms)
bool                        g_dump_active  = false;
uint32_t                    g_dump_cur_blk = 0u;
uint32_t                    g_dump_end_blk = 0u;
uint8_t                     g_dump_chunk   = 0u;
uint32_t                    g_last_dump_ms = 0u;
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

uint8_t current_flags() {
    uint8_t flags = 0u;
    if (g_boot_side == slope::BootSide::Right) {
        flags |= slope::kFlagBootRight;
    }
    if (g_storage.is_recording()) {
        flags |= slope::kFlagFlashActive;
    }
    if (g_imu.is_simulated()) {
        flags |= slope::kFlagImuSimulated;
    }
    return flags;
}

void on_config_command(slope::ConfigOpcode opcode) {
    switch (opcode) {
        case slope::ConfigOpcode::StartRecording:
            ++g_session_id;
            g_block_builder.reset(g_session_id);
            g_storage.start_recording();
            Serial.println("[CMD] Recording STARTED");
            break;
        case slope::ConfigOpcode::StopRecording:
            g_storage.stop_recording();
            Serial.println("[CMD] Recording STOPPED");
            break;
        case slope::ConfigOpcode::EraseFlash:
            g_storage.erase_all();
            Serial.println("[CMD] Flash ERASED");
            break;
        case slope::ConfigOpcode::SetBootLeft:
            g_boot_side = slope::BootSide::Left;
            Serial.println("[CMD] Boot side = LEFT");
            break;
        case slope::ConfigOpcode::SetBootRight:
            g_boot_side = slope::BootSide::Right;
            Serial.println("[CMD] Boot side = RIGHT");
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
        } else if (ch == 'i') {
            Serial.printf(
                "[INFO] IMU=%s | BLE=%s | Rec=%s | FlashBlocks=%lu | Samples104=%lu | Temp=%.2f C\n",
                g_imu.is_simulated() ? "SYNTHETIC_416HZ" : "LSM6DS3_416HZ",
                g_ble.is_connected() ? "CONNECTED" : "ADV",
                g_storage.is_recording() ? "ON" : "OFF",
                static_cast<unsigned long>(g_storage.blocks_used()),
                static_cast<unsigned long>(g_samples_104),
                static_cast<float>(g_last_temp_c) / 100.0f);
        } else if (ch == 'v') {
            const uint32_t total = g_storage.blocks_used();
            uint32_t ok_crc = 0u;
            uint16_t min_vib = 65535u, max_vib = 0u;
            slope::SlopeFlashBlock blk{};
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
        return;
    }
    if (now_ms - g_last_dump_ms < 15u) {
        return;
    }
    g_last_dump_ms = now_ms;

    if (g_dump_cur_blk >= g_dump_end_blk) {
        g_dump_active = false;
        g_ble.notify_dump_eof();
        Serial.println("[DUMP] BLE transfer complete (EOF sent)");
        return;
    }

    if (g_dump_chunk == 0u) {
        if (!g_storage.read_block(g_dump_cur_blk, &g_dump_buf)) {
            g_dump_active = false;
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
#endif

    const uint32_t t_wait = millis();
    while (!Serial && (millis() - t_wait < 1500u)) {
        delay(10);
    }

    const bool imu_ok   = g_imu.begin();
    const bool flash_ok = g_storage.begin();
    const bool ble_ok   = g_ble.begin(g_boot_side, on_config_command, on_dump_request);

    Serial.println("====================================================");
    Serial.println(" Slope Firmware P1 — Ready");
#if defined(SLOPE_TARGET_ESP32C3)
    Serial.println(" Target : Seeed Studio XIAO ESP32C3");
#elif defined(SLOPE_TARGET_NRF52840)
    Serial.println(" Target : Seeed Studio XIAO nRF52840 Sense");
#endif
    Serial.printf(" IMU    : %s (init=%d)\n",
                  g_imu.is_simulated() ? "SYNTHETIC SKIER (no GY-LSM6DS3 on I2C)"
                                       : "Physical LSM6DS3 @ 416 Hz",
                  imu_ok ? 1 : 0);
    Serial.printf(" Flash  : %s (%lu blocks stored)\n",
                  flash_ok ? "OK" : "ERR",
                  static_cast<unsigned long>(g_storage.blocks_used()));
    Serial.printf(" BLE    : %s (SLOPE-R)\n", ble_ok ? "Advertising" : "ERR");
    Serial.println(" Serial : [i]=info  [s]=start rec  [p]=pause rec  [v]=verify CRC  [e]=erase");
    Serial.println("====================================================");

    g_next_imu_us  = micros();
    g_last_stat_ms = millis();
}

void loop() {
    handle_serial_cli();

    // Cadencement strict à 416 Hz (période 2404 us) sans dérive cumulative
    const uint32_t now_us = micros();
    int catchup = 0;
    while (static_cast<int32_t>(now_us - g_next_imu_us) >= 0 && catchup < 4) {
        g_next_imu_us += slope::kImuPeriodUs;
        ++catchup;

        float ax_g = 0.0f, ay_g = 0.0f, az_g = 0.0f;
        float gx_dps = 0.0f, gy_dps = 0.0f, gz_dps = 0.0f;
        if (!g_imu.read_sample(&ax_g, &ay_g, &az_g, &gx_dps, &gy_dps, &gz_dps, &g_last_temp_c)) {
            continue;
        }

        slope::SlopeSample decimated{};
        if (g_dsp.push_416hz(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps, &decimated)) {
            const uint64_t ts64_us = monotonic_us();
            ++g_samples_104;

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
                g_ble.notify_live_packet(g_live_pkt);
                g_live_idx = 0u;
            }

            // 2. Écriture page de 256 octets (.slp) si l'enregistrement Flash est actif
            if (g_storage.is_recording()) {
                slope::SlopeFlashBlock block{};
                if (g_block_builder.push_sample(
                        ts64_us, decimated, current_flags(), 3950u, g_last_temp_c, &block)) {
                    g_storage.write_block(block);
                }
            }
        }
    }

    // 3. Service non bloquant du téléchargement FlashDump BLE
    const uint32_t now_ms = millis();
    service_flash_dump(now_ms);

    // 4. Mise à jour périodique de la caractéristique `Status` (1 Hz)
    if (now_ms - g_last_stat_ms >= 1000u) {
        g_last_stat_ms = now_ms;
        slope::SlopeStatusPayload st{};
        st.fw_major          = SLOPE_FW_VERSION_MAJOR;
        st.fw_minor          = SLOPE_FW_VERSION_MINOR;
        st.boot_side         = static_cast<uint8_t>(g_boot_side);
        st.state_flags       = current_flags();
        st.batt_mv           = 3950u;
        st.temp_c_x100       = g_last_temp_c;
        st.flash_blocks_used = g_storage.blocks_used();
        st.sample_counter    = g_samples_104;
        g_ble.update_status(st);
    }
}
