#include <Arduino.h>
#include <math.h>

#include "hal_baro.h"
#include "hal_ble.h"
#include "hal_imu.h"
#include "hal_led.h"
#include "hal_ota.h"
#include "hal_power.h"
#include "hal_storage.h"
#include "slope_config.h"
#include "slope_dsp.h"

namespace {

slope::HalImu               g_imu;
slope::HalBaro              g_baro;
slope::HalLed               g_led;
slope::HalStorage           g_storage;
slope::HalBle               g_ble;
slope::HalOta               g_ota;
slope::HalPower             g_power;
slope::ImuPipeline416To104  g_dsp;
slope::FlashBlockBuilder    g_block_builder;

bool                        g_ble_ready        = false;
slope::BootSide             g_boot_side        = slope::BootSide::Right;
uint16_t                    g_session_id       = 1u;
uint16_t                    g_live_seq         = 0u;
uint32_t                    g_samples_104      = 0u;
int16_t                     g_last_temp_c      = 2000;
uint16_t                    g_last_batt_mv     = 0u;
uint16_t                    g_last_vib_rms_mg  = 0u;
bool                        g_imu_saturated    = false;

// Baromètre BMP390 (10 Hz non bloquant + buffer circulaire 5 s pour vitesse verticale vz)
uint32_t                    g_last_baro_ms     = 0u;
uint32_t                    g_last_press_dpa   = 0u;
float                       g_last_alt_m       = 0.0f;
float                       g_baro_vz_mps      = 0.0f;
float                       g_alt_hist[slope::kBaroVzWindowSamples]{};
uint8_t                     g_alt_hist_idx     = 0u;
uint8_t                     g_alt_hist_count   = 0u;

// Auto-pause Flash sur arrêt / télésiège (désactivable pour ski de rando / ski de fond)
bool                        g_auto_pause_en    = true;
bool                        g_auto_paused      = false;
bool                        g_still_paused     = false;
bool                        g_still_tracking   = false;
uint32_t                    g_still_since_ms   = 0u;
bool                        g_lift_paused      = false;
bool                        g_lift_tracking    = false;
uint32_t                    g_lift_since_ms    = 0u;

// Estimation en ligne du biais gyroscopique statique (compense l'offset d'usine LSM6DS3 ±10 °/s
// et la dérive thermique au froid pour la détection d'immobilité / gros mouvement sans altérer
// les échantillons bruts transmis en BLE ou enregistrés en Flash).
bool                        g_gyro_track_init   = false;
bool                        g_gyro_bias_ready   = false;
float                       g_gyro_track_dps[3] = {0.0f, 0.0f, 0.0f};
float                       g_gyro_bias_dps[3]  = {0.0f, 0.0f, 0.0f};
uint16_t                    g_bias_quiet_streak = 0u;

// Gestion d'énergie : Wake-on-Motion & Deep Sleep adaptatif (1 min idle / 3 min BLE ou REC)
slope::WakeupReason         g_wakeup_reason      = slope::WakeupReason::PowerOn;
bool                        g_auto_sleep_en      = true;
bool                        g_can_deep_sleep     = false;
uint32_t                    g_last_big_motion_ms = 0u;
uint8_t                     g_big_motion_streak  = 0u;
bool                        g_prev_ble_connected = false;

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

// File d'attente statique pour différer les commandes BLE Config / FlashDump hors de la
// tâche NimBLE (pile 4 Ko : interdit tout accès LittleFS / NVS / Serial dans un callback BLE).
constexpr uint8_t           kBleCmdQueueCap    = 8u;
slope::ConfigOpcode         g_ble_cmd_queue[kBleCmdQueueCap]{};
uint8_t                     g_ble_cmd_head     = 0u;
uint8_t                     g_ble_cmd_tail     = 0u;
bool                        g_ble_dump_pending = false;
uint32_t                    g_ble_dump_start   = 0u;
uint32_t                    g_ble_dump_count   = 0u;
#if defined(SLOPE_TARGET_ESP32C3)
portMUX_TYPE                g_ble_cmd_mux      = portMUX_INITIALIZER_UNLOCKED;
#endif

inline void ble_queue_lock() {
#if defined(SLOPE_TARGET_ESP32C3)
    portENTER_CRITICAL(&g_ble_cmd_mux);
#else
    noInterrupts();
#endif
}

inline void ble_queue_unlock() {
#if defined(SLOPE_TARGET_ESP32C3)
    portEXIT_CRITICAL(&g_ble_cmd_mux);
#else
    interrupts();
#endif
}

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
    delayMicroseconds(50);
#endif
    analogReadResolution(12);
    const uint32_t raw = static_cast<uint32_t>(analogRead(PIN_VBAT));
#if defined(VBAT_ENABLE)
    digitalWrite(VBAT_ENABLE, HIGH); // Coupe le pont diviseur pour éviter toute fuite batterie
#endif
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

void save_persisted_config(bool rec_resume = false) {
    slope::PersistedConfig cfg{};
    cfg.boot_side     = g_boot_side;
    cfg.auto_pause_en = g_auto_pause_en;
    cfg.rec_resume    = rec_resume;
    (void)g_power.save_config(cfg);
}

void reset_auto_pause_state() {
    g_auto_paused    = false;
    g_still_paused   = false;
    g_still_tracking = false;
    g_still_since_ms = 0u;
    g_lift_paused    = false;
    g_lift_tracking  = false;
    g_lift_since_ms  = 0u;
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
    if (g_baro.is_present()) {
        flags |= slope::kFlagBaroPresent;
    }
    if (g_ota.is_active() || g_ota.is_reboot_pending()) {
        flags |= slope::kFlagOtaActive;
    }
    return flags;
}

void update_status_led(uint32_t now_ms) {
    slope::LedState state = slope::LedState::Ready;
    if (g_ota.is_active() || g_ota.is_reboot_pending()) {
        state = slope::LedState::OtaUpdating;
    } else if (g_last_batt_mv > 0u && g_last_batt_mv < slope::kBatteryLowMv) {
        state = slope::LedState::LowBattery;
    } else if (g_storage.is_recording()) {
        state = g_auto_paused ? slope::LedState::AutoPaused : slope::LedState::Recording;
    } else if (g_ble.is_connected()) {
        state = slope::LedState::BleConnected;
    }
    g_led.update(state, now_ms);
}

/**
 * Polling barométrique BMP390 non bloquant à 10 Hz + détection de remontée mécanique.
 * Strictement désactivée si `g_auto_pause_en == false` (ski de rando / ski de fond).
 */
void service_barometer(uint32_t now_ms) {
    if (!g_baro.is_present()) {
        return;
    }
    if (now_ms - g_last_baro_ms < slope::kBaroPollPeriodMs) {
        return;
    }
    g_last_baro_ms = now_ms;

    uint32_t press_dpa = 0u;
    float    alt_m     = 0.0f;
    int16_t  baro_temp = g_last_temp_c;
    if (!g_baro.read_sample(&press_dpa, &alt_m, &baro_temp)) {
        return;
    }

    g_last_press_dpa = press_dpa;
    g_last_alt_m     = alt_m;
    g_last_temp_c    = baro_temp; // Température ambiante BMP390 plus fidèle que le die IMU

    // Calcul de la vitesse verticale lissée vz sur fenêtre glissante de 5.0 s (50 éch. @ 10 Hz)
    if (g_alt_hist_count < slope::kBaroVzWindowSamples) {
        g_alt_hist[g_alt_hist_idx] = alt_m;
        g_alt_hist_idx = static_cast<uint8_t>((g_alt_hist_idx + 1u) % slope::kBaroVzWindowSamples);
        ++g_alt_hist_count;
        g_baro_vz_mps = 0.0f;
    } else {
        const float oldest_alt_m = g_alt_hist[g_alt_hist_idx];
        g_alt_hist[g_alt_hist_idx] = alt_m;
        g_alt_hist_idx = static_cast<uint8_t>((g_alt_hist_idx + 1u) % slope::kBaroVzWindowSamples);
        const float window_s = static_cast<float>(slope::kBaroVzWindowSamples) *
                               (static_cast<float>(slope::kBaroPollPeriodMs) * 1e-3f);
        g_baro_vz_mps = (alt_m - oldest_alt_m) / window_s;
    }

    // Détection télésiège / télécabine uniquement si auto-pause activée (ski de piste)
    if (!g_auto_pause_en) {
        g_lift_paused   = false;
        g_lift_tracking = false;
        g_auto_paused   = g_still_paused;
        return;
    }

    const bool climbing_smoothly =
        (g_baro_vz_mps > slope::kBaroLiftClimbMinMps) &&
        (g_last_vib_rms_mg < slope::kBaroLiftMaxVibMg);

    if (g_lift_paused) {
        // Maintien éveillé pendant une longue télécabine / télésiège si REC est armé
        if (g_storage.is_recording() && g_baro_vz_mps > slope::kBaroLiftClimbMinMps) {
            g_last_big_motion_ms = now_ms;
        }
        // Reprise immédiate au début de descente ou sur vibration franche de glisse/carving
        if (g_baro_vz_mps < slope::kBaroDescentResumeMps ||
            g_last_vib_rms_mg >= slope::kBaroDescentResumeVibMg) {
            g_lift_paused   = false;
            g_lift_tracking = false;
        }
    } else if (climbing_smoothly) {
        if (!g_lift_tracking) {
            g_lift_tracking = true;
            g_lift_since_ms = now_ms;
        } else if (now_ms - g_lift_since_ms >= slope::kBaroLiftConfirmMs) {
            g_lift_paused = true;
            if (g_storage.is_recording()) {
                g_storage.flush();
            }
        }
    } else {
        g_lift_tracking = false;
    }

    g_auto_paused = g_still_paused || g_lift_paused;
}

void update_motion_state(const slope::SlopeSample& decimated, uint32_t now_ms) {
    g_last_vib_rms_mg = decimated.vib_rms;

    if (g_imu.is_simulated()) {
        reset_auto_pause_state();
        g_big_motion_streak  = 0u;
        g_last_big_motion_ms = now_ms;
        return;
    }

    // Travaille sur le signal filtré LP 30 Hz (104 Hz) pour filtrer le bruit haute fréquence
    const float ax_g   = static_cast<float>(decimated.ax) / slope::kSampleGToInt16;
    const float ay_g   = static_cast<float>(decimated.ay) / slope::kSampleGToInt16;
    const float az_g   = static_cast<float>(decimated.az) / slope::kSampleGToInt16;
    const float gx_dps = static_cast<float>(decimated.gx) / slope::kSampleDpsToInt16;
    const float gy_dps = static_cast<float>(decimated.gy) / slope::kSampleDpsToInt16;
    const float gz_dps = static_cast<float>(decimated.gz) / slope::kSampleDpsToInt16;

    const float acc_norm_g     = sqrtf(ax_g * ax_g + ay_g * ay_g + az_g * az_g);
    const float acc_delta_g    = fabsf(acc_norm_g - 1.0f);
    const float raw_gyro_norm  = sqrtf(gx_dps * gx_dps + gy_dps * gy_dps + gz_dps * gz_dps);

    // 0. Suivi court-terme et estimation adaptative du biais gyroscopique à l'arrêt
    if (!g_gyro_track_init) {
        g_gyro_track_dps[0] = gx_dps;
        g_gyro_track_dps[1] = gy_dps;
        g_gyro_track_dps[2] = gz_dps;
        g_gyro_track_init   = true;
    } else {
        g_gyro_track_dps[0] += slope::kGyroTrackEmaAlpha * (gx_dps - g_gyro_track_dps[0]);
        g_gyro_track_dps[1] += slope::kGyroTrackEmaAlpha * (gy_dps - g_gyro_track_dps[1]);
        g_gyro_track_dps[2] += slope::kGyroTrackEmaAlpha * (gz_dps - g_gyro_track_dps[2]);
    }

    const float dvx           = gx_dps - g_gyro_track_dps[0];
    const float dvy           = gy_dps - g_gyro_track_dps[1];
    const float dvz           = gz_dps - g_gyro_track_dps[2];
    const float gyro_var_norm = sqrtf(dvx * dvx + dvy * dvy + dvz * dvz);

    const float cgx            = g_gyro_bias_ready ? (gx_dps - g_gyro_bias_dps[0]) : gx_dps;
    const float cgy            = g_gyro_bias_ready ? (gy_dps - g_gyro_bias_dps[1]) : gy_dps;
    const float cgz            = g_gyro_bias_ready ? (gz_dps - g_gyro_bias_dps[2]) : gz_dps;
    float       gyro_corr_norm = sqrtf(cgx * cgx + cgy * cgy + cgz * cgz);

    const bool steady_plate =
        (acc_delta_g < slope::kStillAccelTolG) &&
        (raw_gyro_norm < slope::kGyroMaxStaticBiasDps) &&
        (gyro_var_norm < slope::kStillGyroVarMaxDps);

    if (steady_plate) {
        if (g_bias_quiet_streak < 65535u) {
            ++g_bias_quiet_streak;
        }
        if ((!g_gyro_bias_ready && g_bias_quiet_streak >= slope::kGyroBiasLockSamples104) ||
            (g_gyro_bias_ready && gyro_corr_norm >= slope::kStillGyroMaxDps &&
             g_bias_quiet_streak >= slope::kGyroBiasRelockSamples104)) {
            g_gyro_bias_dps[0] = g_gyro_track_dps[0];
            g_gyro_bias_dps[1] = g_gyro_track_dps[1];
            g_gyro_bias_dps[2] = g_gyro_track_dps[2];
            g_gyro_bias_ready  = true;
            const float rx     = gx_dps - g_gyro_bias_dps[0];
            const float ry     = gy_dps - g_gyro_bias_dps[1];
            const float rz     = gz_dps - g_gyro_bias_dps[2];
            gyro_corr_norm     = sqrtf(rx * rx + ry * ry + rz * rz);
        } else if (g_gyro_bias_ready &&
                   g_bias_quiet_streak >= slope::kGyroBiasLockSamples104 &&
                   gyro_corr_norm < slope::kStillGyroMaxDps) {
            g_gyro_bias_dps[0] += slope::kGyroBiasEmaAlpha * (gx_dps - g_gyro_bias_dps[0]);
            g_gyro_bias_dps[1] += slope::kGyroBiasEmaAlpha * (gy_dps - g_gyro_bias_dps[1]);
            g_gyro_bias_dps[2] += slope::kGyroBiasEmaAlpha * (gz_dps - g_gyro_bias_dps[2]);
            const float rx      = gx_dps - g_gyro_bias_dps[0];
            const float ry      = gy_dps - g_gyro_bias_dps[1];
            const float rz      = gz_dps - g_gyro_bias_dps[2];
            gyro_corr_norm      = sqrtf(rx * rx + ry * ry + rz * rz);
        }
    } else {
        g_bias_quiet_streak = 0u;
    }

    // 1. Auto-pause REC sur immobilité fine (file d'attente / arrêt pendant 30 s)
    if (!g_auto_pause_en) {
        reset_auto_pause_state();
    } else {
        const bool is_still = g_gyro_bias_ready
            ? ((acc_delta_g < slope::kStillAccelTolG) && (gyro_corr_norm < slope::kStillGyroMaxDps))
            : steady_plate;
        if (is_still) {
            if (!g_still_tracking) {
                g_still_tracking = true;
                g_still_since_ms = now_ms;
            } else if (!g_still_paused &&
                       (now_ms - g_still_since_ms >= slope::kAutoPauseTimeoutMs)) {
                g_still_paused = true;
                if (g_storage.is_recording()) {
                    g_storage.flush();
                }
            }
        } else {
            g_still_tracking = false;
            g_still_paused   = false;
        }
        g_auto_paused = g_still_paused || g_lift_paused;
    }

    // 2. Détection de gros mouvement soutenu (>= ~48 ms) pour maintenir l'appareil éveillé
    const bool big_motion = (acc_delta_g > slope::kBigMotionAccelDeltaG) ||
                            (gyro_corr_norm > slope::kBigMotionGyroMinDps);
    if (big_motion) {
        if (g_big_motion_streak < 255u) {
            ++g_big_motion_streak;
        }
        if (g_big_motion_streak >= slope::kBigMotionMinSamples104) {
            g_last_big_motion_ms = now_ms;
        }
    } else {
        g_big_motion_streak = 0u;
    }
}

uint32_t current_sleep_timeout_ms() {
    if (g_storage.is_recording()) {
        return slope::kSleepTimeoutRecordingMs; // 3 min (arrêt propre + veille)
    }
    if (g_ble.is_connected()) {
        return slope::kSleepTimeoutConnectedMs; // 3 min (connecté BLE)
    }
    return slope::kSleepTimeoutIdleMs;          // 1 min (non connecté hors REC)
}

void enter_deep_sleep(const char* reason) {
    if (!g_can_deep_sleep) {
        Serial.println("[PWR] Deep sleep bloque (IMU absent/simule ou INT1 non cable)");
        return;
    }

    const int  int1_pin  = g_imu.int1_pin();
    const bool rec_mode  = g_storage.is_recording();
    const char* wake_str = rec_mode ? "MOTION_HPF (reprise REC auto)" : "DOUBLE_TAP (veille/transport)";

    Serial.printf("[PWR] Preparation deep sleep (%s) | Wake=%s | BLE=%s | Rec=%s | INT1=GPIO%d\n",
                  reason,
                  wake_str,
                  g_ble.is_connected() ? "CONNECTED" : "ADV",
                  rec_mode ? "ON" : "OFF",
                  int1_pin);

    // 1. Flush préventif et choix du moteur de réveil matériel sur INT1 :
    //    - En mode enregistrement actif : réveil au moindre mouvement (HPF +/-2g) + reprise auto REC.
    //    - Hors enregistrement (sac/voiture/étagère) : réveil UNIQUEMENT sur Double-Tap matériel.
    g_storage.flush();
    const bool armed_ok = rec_mode ? g_imu.enter_wake_on_motion()
                                   : g_imu.enter_double_tap_wakeup();
    if (!armed_ok) {
        Serial.println("[PWR] Echec config reveil IMU -> veille annulee");
        (void)g_imu.reconfigure_active();
        g_last_big_motion_ms = millis();
        return;
    }

    // 2. Si un événement survient déjà pendant la stabilisation (INT1 == HIGH), on annule
    if (digitalRead(int1_pin) == HIGH) {
        Serial.println("[PWR] Evenement detecte pendant preparation -> veille annulee");
        (void)g_imu.reconfigure_active();
        g_last_big_motion_ms = millis();
        return;
    }

    // 3. Persister l'état de reprise auto uniquement si un enregistrement était en cours
    save_persisted_config(rec_mode);

    // 4. Extinction propre : BMP390 Sleep (<2 uA), Flash DPD, arrêt BLE, LED OFF, puis Deep Sleep
    (void)g_baro.enter_sleep();
    g_storage.enter_low_power();
    g_ble.stop();
    g_led.enter_sleep();
    Serial.printf("[PWR] Entree en Deep Sleep (%s)...\n", wake_str);
    if (!g_power.enter_deep_sleep(int1_pin)) {
        Serial.println("[PWR] Echec entree deep sleep MCU -> reprise active");
        save_persisted_config(false);
        (void)g_baro.wake_normal();
        (void)g_imu.reconfigure_active();
        g_led.begin();
        g_last_big_motion_ms = millis();
    }
}

void service_power_management(uint32_t now_ms) {
    const bool ble_conn = g_ble.is_connected();
    if (ble_conn != g_prev_ble_connected) {
        g_prev_ble_connected = ble_conn;
        g_last_big_motion_ms = now_ms; // Fenêtre fraîche à chaque connexion/déconnexion BLE
    }

    // Ne jamais s'endormir pendant un transfert FlashDump ou une mise à jour OTA BLE
    if (g_dump_active || g_ota.is_active() || g_ota.is_reboot_pending()) {
        g_last_big_motion_ms = now_ms;
        return;
    }

    if (!g_auto_sleep_en || !g_can_deep_sleep) {
        return;
    }

    const uint32_t timeout_ms = current_sleep_timeout_ms();
    if (now_ms - g_last_big_motion_ms >= timeout_ms) {
        const char* cause = g_storage.is_recording() ? "3 min immobile (REC)"
                          : ble_conn                 ? "3 min immobile (BLE)"
                                                     : "1 min immobile (non connecte)";
        enter_deep_sleep(cause);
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
    update_motion_state(decimated, now_ms);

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
        if (g_block_builder.push_sample(ts64_us,
                                        decimated,
                                        current_flags(),
                                        g_last_batt_mv,
                                        g_last_temp_c,
                                        &block,
                                        g_last_press_dpa)) {
            g_storage.write_block(block);
        }
    }
}

void publish_ble_status() {
    slope::SlopeStatusPayload st{};
    st.fw_major          = SLOPE_FW_VERSION_MAJOR;
    st.fw_minor          = SLOPE_FW_VERSION_MINOR;
    st.boot_side         = static_cast<uint8_t>(g_boot_side);
    st.state_flags       = current_flags();
    st.batt_mv           = g_last_batt_mv;
    st.temp_c_x100       = g_last_temp_c;
    st.flash_blocks_used = g_storage.blocks_used();
    st.sample_counter    = g_samples_104;
    st.pressure_dpa      = g_last_press_dpa;
    g_ble.update_status(st);
}

void on_config_command(slope::ConfigOpcode opcode) {
    g_last_big_motion_ms = millis();
    if (g_ota.is_active() || g_ota.is_reboot_pending()) {
        return;
    }
    switch (opcode) {
        case slope::ConfigOpcode::StartRecording:
            ++g_session_id;
            g_block_builder.reset(g_session_id);
            reset_auto_pause_state();
            g_storage.start_recording();
            Serial.printf("[CMD] Recording STARTED (session=%u)\n",
                          static_cast<unsigned>(g_session_id));
            break;
        case slope::ConfigOpcode::StopRecording:
            g_storage.stop_recording();
            reset_auto_pause_state();
            save_persisted_config(false);
            Serial.println("[CMD] Recording STOPPED");
            break;
        case slope::ConfigOpcode::EraseFlash:
            g_storage.erase_all();
            g_session_id = 0u;
            Serial.println("[CMD] Flash ERASED");
            break;
        case slope::ConfigOpcode::SetBootLeft:
            if (g_boot_side != slope::BootSide::Left) {
                g_boot_side = slope::BootSide::Left;
                save_persisted_config();
            }
            Serial.println("[CMD] Boot side = LEFT (saved)");
            break;
        case slope::ConfigOpcode::SetBootRight:
            if (g_boot_side != slope::BootSide::Right) {
                g_boot_side = slope::BootSide::Right;
                save_persisted_config();
            }
            Serial.println("[CMD] Boot side = RIGHT (saved)");
            break;
        case slope::ConfigOpcode::SetAutoPauseOff:
            reset_auto_pause_state();
            if (g_auto_pause_en) {
                g_auto_pause_en = false;
                save_persisted_config();
            }
            Serial.println("[CMD] Auto-pause OFF — mode rando/fond (montees enregistrees, saved)");
            break;
        case slope::ConfigOpcode::SetAutoPauseOn:
            if (!g_auto_pause_en) {
                g_auto_pause_en = true;
                save_persisted_config();
            }
            Serial.println("[CMD] Auto-pause ON — mode piste (arret + telesiege, saved)");
            break;
        case slope::ConfigOpcode::EnterSleep:
            Serial.println("[CMD] Deep sleep demande via BLE");
            enter_deep_sleep("commande BLE");
            return;
    }
    publish_ble_status();
}

void handle_serial_cli() {
    while (Serial.available() > 0) {
        const char ch = static_cast<char>(Serial.read());
        g_last_big_motion_ms = millis();
        if (ch == 's') {
            on_config_command(slope::ConfigOpcode::StartRecording);
        } else if (ch == 'p') {
            on_config_command(slope::ConfigOpcode::StopRecording);
        } else if (ch == 'e') {
            on_config_command(slope::ConfigOpcode::EraseFlash);
        } else if (ch == 'a') {
            on_config_command(g_auto_pause_en ? slope::ConfigOpcode::SetAutoPauseOff
                                              : slope::ConfigOpcode::SetAutoPauseOn);
        } else if (ch == 'w') {
            g_auto_sleep_en = !g_auto_sleep_en;
            Serial.printf("[CMD] Auto deep-sleep %s\n", g_auto_sleep_en ? "ON" : "OFF");
        } else if (ch == 'z') {
            enter_deep_sleep("commande serie [z]");
        } else if (ch == 'i') {
            const uint32_t now_ms     = millis();
            const uint32_t timeout_ms = current_sleep_timeout_ms();
            const uint32_t idle_ms    = now_ms - g_last_big_motion_ms;
            const uint32_t rem_s      = (idle_ms < timeout_ms) ? ((timeout_ms - idle_ms) / 1000u) : 0u;
            const char*    pause_str  = g_lift_paused  ? "PAUSED_LIFT"
                                      : g_still_paused ? "PAUSED_STILL"
                                      : g_auto_pause_en ? "ARMED"
                                                        : "OFF";
            Serial.printf(
                "[INFO] Side=%s | Wake=%s | IMU=%s (FIFO=%s INT1=%s overruns=%lu Bias=%s[%+.1f,%+.1f,%+.1f]) | "
                "Baro=%s (%.2f hPa, alt=%.1f m, vz=%+.2f m/s) | BLE=%s | "
                "Rec=%s (AutoPause=%s) | Sleep=%s (%lus/%lus) | Flash=%lu/%lu blk | "
                "Batt=%u mV | Temp=%.2f C\n",
                g_boot_side == slope::BootSide::Left ? "L" : "R",
                slope::HalPower::wakeup_reason_name(g_wakeup_reason),
                g_imu.is_simulated() ? "SYNTHETIC_416HZ" : "LSM6DS3_416HZ",
                g_imu.uses_fifo() ? "ON" : "OFF",
                g_imu.is_int1_wired() ? "OK" : "NO",
                static_cast<unsigned long>(g_imu.fifo_overruns()),
                g_gyro_bias_ready ? "LOCK" : "WAIT",
                g_gyro_bias_dps[0],
                g_gyro_bias_dps[1],
                g_gyro_bias_dps[2],
                g_baro.is_present() ? "BMP390" : "NONE",
                static_cast<float>(g_last_press_dpa) / 1000.0f,
                g_last_alt_m,
                g_baro_vz_mps,
                g_ble.is_connected() ? "CONNECTED" : "ADV",
                g_storage.is_recording() ? "ON" : "OFF",
                pause_str,
                !g_can_deep_sleep ? "BLOCKED" : (g_auto_sleep_en ? "ARMED" : "OFF"),
                static_cast<unsigned long>(rem_s),
                static_cast<unsigned long>(timeout_ms / 1000u),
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

void on_ble_config_write(slope::ConfigOpcode opcode) {
    ble_queue_lock();
    const uint8_t next_head = static_cast<uint8_t>((g_ble_cmd_head + 1u) % kBleCmdQueueCap);
    if (next_head != g_ble_cmd_tail) {
        g_ble_cmd_queue[g_ble_cmd_head] = opcode;
        g_ble_cmd_head                  = next_head;
    }
    ble_queue_unlock();
}

void on_ble_dump_write(uint32_t start_block, uint32_t block_count) {
    ble_queue_lock();
    g_ble_dump_start   = start_block;
    g_ble_dump_count   = block_count;
    g_ble_dump_pending = true;
    ble_queue_unlock();
}

void service_pending_ble_commands() {
    while (true) {
        bool                has_cmd = false;
        slope::ConfigOpcode op      = slope::ConfigOpcode::StopRecording;
        ble_queue_lock();
        if (g_ble_cmd_tail != g_ble_cmd_head) {
            op             = g_ble_cmd_queue[g_ble_cmd_tail];
            g_ble_cmd_tail = static_cast<uint8_t>((g_ble_cmd_tail + 1u) % kBleCmdQueueCap);
            has_cmd        = true;
        }
        ble_queue_unlock();
        if (!has_cmd) {
            break;
        }
        on_config_command(op);
    }

    bool     has_dump   = false;
    uint32_t dump_start = 0u;
    uint32_t dump_count = 0u;
    ble_queue_lock();
    if (g_ble_dump_pending) {
        dump_start         = g_ble_dump_start;
        dump_count         = g_ble_dump_count;
        g_ble_dump_pending = false;
        has_dump           = true;
    }
    ble_queue_unlock();
    if (has_dump) {
        on_dump_request(dump_start, dump_count);
    }
}

void on_ota_ack(const slope::SlopeOtaAck& ack) {
    g_ble.notify_ota_ack(ack);
}

void on_ota_control(const uint8_t* data, size_t len) {
    g_ota.on_control_write(data, len);
}

void on_ota_data(const uint8_t* data, size_t len) {
    g_ota.on_data_write(data, len);
}

} // namespace

void setup() {
    // Détecte la cause du réveil AVANT Bluefruit.begin() (SoftDevice prend NRF_POWER)
    g_wakeup_reason = g_power.detect_wakeup_reason();

    Serial.begin(115200);
    g_led.begin();

    // Sur réveil Wake-on-Motion sur neige, on n'attend pas le port USB afin
    // de démarrer l'advertising BLE en < 100 ms.
    if (g_wakeup_reason != slope::WakeupReason::Motion) {
        const uint32_t t_wait = millis();
        while (!Serial && (millis() - t_wait < 1500u)) {
            delay(10);
        }
    }

    const slope::PersistedConfig cfg = g_power.load_config();
    g_boot_side                      = cfg.boot_side;
    g_auto_pause_en                  = cfg.auto_pause_en;

    const int  int1_pin = slope::HalPower::imu_int1_pin();
    const bool imu_ok   = g_imu.begin(int1_pin);
    const bool baro_ok  = g_baro.begin(&Wire);
    const bool flash_ok = g_storage.begin();
    g_session_id        = g_storage.last_session_id();
    bool resumed_rec    = false;
    if (cfg.rec_resume) {
        save_persisted_config(false);
        if (g_wakeup_reason == slope::WakeupReason::Motion && flash_ok) {
            if (g_session_id == 0u) {
                g_session_id = 1u;
            }
            g_block_builder.reset(g_session_id);
            reset_auto_pause_state();
            resumed_rec = g_storage.start_recording();
        }
    }
    g_last_batt_mv      = read_battery_mv();
    if (!baro_ok || !g_baro.read_sample(&g_last_press_dpa, &g_last_alt_m, &g_last_temp_c)) {
        (void)g_imu.read_temperature(&g_last_temp_c);
    }
    g_ota.begin(on_ota_ack);
    const bool ble_ok = g_ble.begin(g_boot_side,
                                    on_ble_config_write,
                                    on_ble_dump_write,
                                    on_ota_control,
                                    on_ota_data);
    g_ble_ready       = ble_ok;

    // Garde-fou strict : jamais de deep sleep sans IMU physique ET broche INT1 câblée/valide
    g_can_deep_sleep = (!g_imu.is_simulated()) &&
                       g_imu.is_int1_wired() &&
                       slope::HalPower::is_valid_wakeup_pin(int1_pin);

    Serial.println("====================================================");
    Serial.printf(" Slope Firmware v%d.%d.%d — Ready\n",
                  SLOPE_FW_VERSION_MAJOR, SLOPE_FW_VERSION_MINOR, SLOPE_FW_VERSION_PATCH);
#if defined(SLOPE_TARGET_ESP32C3)
    Serial.println(" Target : Seeed Studio XIAO ESP32C3");
#elif defined(SLOPE_TARGET_NRF52840)
    Serial.println(" Target : Seeed Studio XIAO nRF52840 Sense");
#endif
    Serial.printf(" OTA    : part='%s' (pending_verify=%s)\n",
                  g_ota.running_partition_label(),
                  g_ota.is_pending_verify() ? "YES" : "NO");
    Serial.printf(" Wake   : %s\n", slope::HalPower::wakeup_reason_name(g_wakeup_reason));
    Serial.printf(" IMU    : %s (WHO_AM_I=0x%02X, FIFO=%s, INT1=%s/GPIO%d, init=%d)\n",
                  g_imu.is_simulated() ? "SYNTHETIC SKIER (no GY-LSM6DS3 on I2C)"
                                       : "Physical LSM6DS3 @ 416 Hz",
                  static_cast<unsigned>(g_imu.who_am_i()),
                  g_imu.uses_fifo() ? "ON" : "OFF",
                  g_imu.is_int1_wired() ? "OK" : "NOT_WIRED",
                  int1_pin,
                  imu_ok ? 1 : 0);
    Serial.printf(" Baro   : %s (addr=0x%02X, id=0x%02X, P=%.2f hPa)\n",
                  baro_ok ? "Physical BMP390/388 @ 25 Hz" : "NOT DETECTED (optional)",
                  static_cast<unsigned>(g_baro.i2c_address()),
                  static_cast<unsigned>(g_baro.chip_id()),
                  static_cast<float>(g_last_press_dpa) / 1000.0f);
    Serial.printf(" LED    : RGB pin=%d (Vert=pret, Bleu=BLE, Rouge=REC, Ambre=pause, Orange=batt, Violet=OTA)\n",
                  slope::HalLed::rgb_pin());
    Serial.printf(" Power  : DeepSleep=%s (idle=%lus->DoubleTap, REC=%lus->MotionHPF, auto-pause=%s%s)\n",
                  g_can_deep_sleep ? "ARMED" : "DISABLED (no IMU/INT1)",
                  static_cast<unsigned long>(slope::kSleepTimeoutIdleMs / 1000u),
                  static_cast<unsigned long>(slope::kSleepTimeoutRecordingMs / 1000u),
                  g_auto_pause_en ? "ON (piste: arret+telesiege)" : "OFF (rando/fond)",
                  resumed_rec ? ", REC RESUMED" : "");
    Serial.printf(" Flash  : %s (%lu/%lu blocks, last_session=%u)\n",
                  flash_ok ? "OK" : "ERR",
                  static_cast<unsigned long>(g_storage.blocks_used()),
                  static_cast<unsigned long>(g_storage.capacity_blocks()),
                  static_cast<unsigned>(g_session_id));
    Serial.printf(" BLE    : %s (%s)\n",
                  ble_ok ? "Advertising" : "ERR",
                  g_boot_side == slope::BootSide::Left ? "SLOPE-L" : "SLOPE-R");
    Serial.println(" Serial : [i]=info [s]=start [p]=stop [a]=auto-pause [w]=auto-sleep [z]=sleep [v]=verify [e]=erase");
    Serial.println("====================================================");

    const uint32_t boot_ms = millis();
    g_next_imu_us          = micros();
    g_last_baro_ms         = boot_ms;
    g_last_stat_ms         = boot_ms;
    g_last_big_motion_ms   = boot_ms;
    g_prev_ble_connected   = g_ble.is_connected();
}

void loop() {
    handle_serial_cli();
    service_pending_ble_commands();
    const uint32_t now_ms = millis();

    // 0. Validation anti-rollback matériel (après 3 s de boot sain) & service OTA BLE
    g_ota.service_rollback_confirmation(now_ms, g_ble_ready);
    g_ota.poll(now_ms, g_ble.is_connected(), g_storage.is_recording(), g_last_batt_mv);

    // Pendant une mise à jour OTA BLE, on suspend IMU/Baro/FlashDump pour dédier 100 %
    // du CPU et de la bande passante BLE au flashage sans perte.
    if (g_ota.is_active() || g_ota.is_reboot_pending()) {
        if (g_dump_active) {
            g_dump_active = false;
            g_storage.end_read_session();
        }
        g_last_big_motion_ms = now_ms;
        g_next_imu_us        = micros();
        update_status_led(now_ms);
        delay(2);
        return;
    }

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

    // 2. Lecture baromètre BMP390 non bloquante (10 Hz) + auto-pause télésiège (si activée)
    service_barometer(now_ms);

    // 3. Service non bloquant du téléchargement FlashDump BLE
    service_flash_dump(now_ms);

    // 4. LED RGB d'état
    update_status_led(now_ms);

    // 5. Mise à jour périodique de la caractéristique `Status` + temp/batterie/pression (1 Hz)
    if (now_ms - g_last_stat_ms >= 1000u) {
        g_last_stat_ms = now_ms;
        if (!g_baro.is_present() && g_imu.uses_fifo()) {
            (void)g_imu.read_temperature(&g_last_temp_c);
        }
        g_last_batt_mv = read_battery_mv();
        publish_ble_status();
    }

    // 6. Gestion d'énergie (deep sleep adaptatif + Wake-on-Motion)
    service_power_management(now_ms);
}
