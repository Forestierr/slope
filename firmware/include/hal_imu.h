#pragma once

#include <Arduino.h>
#include <Wire.h>
#include <math.h>

#include "slope_config.h"

namespace slope {

/**
 * Driver registre direct pour LSM6DS3 / LSM6DS3TR-C (module GY-LSM6DS3 sur ESP32-C3
 * ou IMU interne sur XIAO nRF52840 Sense) cadencé à 416 Hz, +/-16g, +/-2000 dps.
 *
 * Si aucun capteur physique ne répond sur I2C (ex. test sur bureau d'un XIAO ESP32-C3 nu),
 * bascule automatiquement sur un simulateur de skieur embarqué à 416 Hz.
 */
class HalImu {
public:
    bool begin(int int1_pin = -1) {
        int1_pin_   = int1_pin;
        int1_wired_ = false;

#if defined(PIN_LSM6DS3TR_C_POWER)
        pinMode(PIN_LSM6DS3TR_C_POWER, OUTPUT);
        digitalWrite(PIN_LSM6DS3TR_C_POWER, HIGH);
        delay(15);
#endif

        Wire.begin();
        Wire.setClock(400000); // I2C Fast Mode 400 kHz

        if (probe_bus(&Wire, 0x6Au) || probe_bus(&Wire, 0x6Bu)) {
            simulated_ = false;
            return configure_lsm6ds3();
        }

#if WIRE_INTERFACES_COUNT > 1
        Wire1.begin();
        Wire1.setClock(400000);
        if (probe_bus(&Wire1, 0x6Au) || probe_bus(&Wire1, 0x6Bu)) {
            simulated_ = false;
            return configure_lsm6ds3();
        }
#endif

        // Aucun GY-LSM6DS3 trouvé -> mode synthétique embarqué pour test immédiat
        simulated_ = true;
        sim_step_  = 0;
        return true;
    }

    bool is_simulated() const { return simulated_; }
    bool is_int1_wired() const { return int1_wired_; }
    int  int1_pin() const { return int1_pin_; }
    bool uses_fifo() const { return fifo_enabled_; }
    uint8_t i2c_address() const { return addr_; }
    uint8_t who_am_i() const { return who_am_i_; }
    uint32_t fifo_overruns() const { return fifo_overruns_; }

    /**
     * Réactive le mode actif 416 Hz + FIFO (utile si une mise en veille est annulée
     * suite à un mouvement détecté pendant la phase de préparation WoM).
     */
    bool reconfigure_active() {
        if (simulated_) {
            return true;
        }
        return configure_lsm6ds3();
    }

    /**
     * Bascule le LSM6DS3 / LSM6DS3TR-C en mode Wake-on-Motion sensible basse consommation
     * (~30-40 uA : gyro OFF, FIFO OFF, accel Low-Power 26 Hz +/-2g, filtre passe-haut SLOPE_FDS=1,
     * interruption latchée LIR=1 sur INT1/INT2). Utilisé pendant un enregistrement (pause > 3 min)
     * afin qu'un simple mouvement naturel de la chaussure réveille le capteur et reprenne la session.
     */
    bool enter_wake_on_motion(uint8_t ths_lsb = kWomThresholdLsb,
                              uint8_t dur_cycles = kWomDurationCycles) {
        if (simulated_ || !int1_wired_) {
            return false;
        }

        // 1. Couper FIFO, gyroscope et interruptions actives (INT1 et INT2)
        if (!write_reg(kRegInt1Ctrl, 0x00u)) return false;
        if (!write_reg(kRegInt2Ctrl, 0x00u)) return false;
        if (!write_reg(kRegMd1Cfg, 0x00u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x00u)) return false;
        if (!write_reg(kRegFifoCtrl5, 0x00u)) return false; // FIFO Bypass (OFF)
        if (!write_reg(kRegCtrl2G, 0x00u)) return false;    // Gyro Power-Down
        fifo_enabled_ = false;

        // 2. INT1/INT2 actif-HAUT en push-pull (BDU=1, IF_INC=1, H_LACTIVE=0, PP_OD=0)
        if (!write_reg(kRegCtrl3C, 0x44u)) return false;
        if (who_am_i_ == 0x69u) {
            if (!write_reg(kRegCtrl4C, 0x00u)) return false;
        }

        // 3. Accéléromètre en mode Low-Power (XL_HM_MODE=1) @ 26 Hz, +/-2g
        //    ODR_XL = 0010b (26 Hz), FS_XL = 00b (+/-2g) -> CTRL1_XL = 0x20
        if (!write_reg(kRegCtrl6C, 0x10u)) return false;
        if (!write_reg(kRegCtrl1Xl, 0x20u)) return false;

        // 4. Seuil et durée Wake-Up (filtre passe-haut : 1 LSB = 2g/64 = 31.25 mg ;
        //    WAKE_DUR = 1 -> 2 cycles consécutifs @ 26 Hz = 77 ms)
        const uint8_t clamped_ths = (ths_lsb > 0x3Fu) ? 0x3Fu : ((ths_lsb == 0u) ? 1u : ths_lsb);
        const uint8_t clamped_dur = (dur_cycles > 3u) ? 3u : dur_cycles;
        if (!write_reg(kRegTapThs6d, 0x00u)) return false;
        if (!write_reg(kRegIntDur2, 0x00u)) return false;
        if (!write_reg(kRegWakeUpDur, static_cast<uint8_t>(clamped_dur << 5))) return false;
        if (!write_reg(kRegWakeUpThs, clamped_ths)) return false;

        // 5. Activation du moteur Wake-Up en filtre passe-haut (SLOPE_FDS=1, bit 4 = 0x10)
        //    + interruption latchée (LIR=1, bit 0 = 0x01) pour ne jamais rater un front :
        //    - LSM6DS3 (0x69) : TAP_CFG = 0x11
        //    - LSM6DS3TR-C (0x6A) & LSM6DSO (0x6C) : + bit 7 INTERRUPTS_ENABLE -> 0x91
        const uint8_t tap_cfg = (who_am_i_ == 0x69u) ? 0x11u : 0x91u;
        if (!write_reg(kRegTapCfg, tap_cfg)) return false;

        // 6. Stabilisation du filtre passe-haut (~5 périodes @ 26 Hz ≈ 200 ms) avant routage INT1/INT2
        delay(200);
        uint8_t src = 0u;
        (void)read_regs(kRegWakeUpSrc, &src, 1u);
        (void)read_regs(kRegTapSrc, &src, 1u);

        // 7. Router l'événement Wake-Up sur INT1 ET INT2 (MD1_CFG & MD2_CFG bit 5 = 0x20)
        if (!write_reg(kRegMd1Cfg, 0x20u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x20u)) return false;
        delay(15);
        (void)read_regs(kRegWakeUpSrc, &src, 1u);
        return true;
    }

    /**
     * Bascule le LSM6DS3 / LSM6DS3TR-C en mode réveil par DOUBLE-TAP matériel uniquement
     * (gyro OFF, FIFO OFF, accel 416 Hz +/-2g, axes X/Y/Z activés, interruption latchée LIR=1
     * sur INT1/INT2). Utilisé hors enregistrement (veille normale / transport sac / voiture)
     * afin d'éviter tout réveil parasite tout en permettant un allumage franc par 2 taps.
     */
    bool enter_double_tap_wakeup(uint8_t ths_lsb = kDoubleTapThresholdLsb,
                                 uint8_t int_dur2 = kDoubleTapIntDur2) {
        if (simulated_ || !int1_wired_) {
            return false;
        }

        // 1. Couper FIFO, gyroscope et interruptions actives (INT1 et INT2)
        if (!write_reg(kRegInt1Ctrl, 0x00u)) return false;
        if (!write_reg(kRegInt2Ctrl, 0x00u)) return false;
        if (!write_reg(kRegMd1Cfg, 0x00u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x00u)) return false;
        if (!write_reg(kRegFifoCtrl5, 0x00u)) return false; // FIFO Bypass (OFF)
        if (!write_reg(kRegCtrl2G, 0x00u)) return false;    // Gyro Power-Down
        fifo_enabled_ = false;

        // 2. INT1/INT2 actif-HAUT en push-pull (BDU=1, IF_INC=1, H_LACTIVE=0, PP_OD=0)
        if (!write_reg(kRegCtrl3C, 0x44u)) return false;
        if (who_am_i_ == 0x69u) {
            if (!write_reg(kRegCtrl4C, 0x00u)) return false;
        }

        // 3. Accéléromètre @ 416 Hz, +/-2g (recommandé par ST AN4650 § 5.4 / AN5130 § 5.5)
        //    XL_HM_MODE = 0 (High-Performance requis pour le détecteur de tap @ 416 Hz)
        if (!write_reg(kRegCtrl6C, 0x00u)) return false;
        if (!write_reg(kRegCtrl1Xl, 0x60u)) return false;

        // 4. Activation du moteur Double-Tap sur les 3 axes X/Y/Z + LIR=1 (INT1 latché HAUT) :
        //    - LSM6DS3 (0x69) : TAP_X|Y|Z_EN (0x0E) | LIR (0x01) = 0x0F
        //    - LSM6DS3TR-C (0x6A) & LSM6DSO (0x6C) : + INTERRUPTS_ENABLE (0x80) = 0x8F
        const uint8_t tap_cfg = (who_am_i_ == 0x69u) ? 0x0Fu : 0x8Fu;
        if (!write_reg(kRegTapCfg, tap_cfg)) return false;

        // 5. Seuil tap (1 LSB = 2g/32 = 62.5 mg) et fenêtres temporelles (SHOCK / QUIET / DUR)
        const uint8_t clamped_ths = (ths_lsb > 0x1Fu) ? 0x1Fu : ((ths_lsb == 0u) ? 1u : ths_lsb);
        if (!write_reg(kRegTapThs6d, clamped_ths)) return false;
        if (!write_reg(kRegIntDur2, int_dur2)) return false;
        if (!write_reg(kRegWakeUpDur, 0x00u)) return false;
        // Bit 7 (0x80) = SINGLE_DOUBLE_TAP=1 (active la reconnaissance Double-Tap)
        if (!write_reg(kRegWakeUpThs, 0x80u)) return false;

        // 6. Stabilisation courte avant routage de INT1_DOUBLE_TAP (bit 3 = 0x08)
        delay(40);
        uint8_t src = 0u;
        (void)read_regs(kRegTapSrc, &src, 1u);
        (void)read_regs(kRegWakeUpSrc, &src, 1u);

        // 7. Router UNIQUEMENT le Double-Tap sur INT1 ET INT2 (MD1_CFG & MD2_CFG bit 3 = 0x08)
        if (!write_reg(kRegMd1Cfg, 0x08u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x08u)) return false;
        delay(10);
        (void)read_regs(kRegTapSrc, &src, 1u);
        return true;
    }

    /**
     * Retourne le nombre d'échantillons 6 axes complets (6 mots int16 = 12 o)
     * disponibles dans le FIFO matériel LSM6DS3 / LSM6DS3TR-C.
     */
    uint16_t available_fifo_samples() {
        if (simulated_ || !fifo_enabled_) {
            return 0u;
        }
        uint8_t st[2] = {0u, 0u};
        if (!read_regs(kRegFifoStatus1, st, 2u)) {
            return 0u;
        }
        // FIFO_STATUS2 bit 6 = FIFO_OVER_RUN
        if ((st[1] & 0x40u) != 0u) {
            ++fifo_overruns_;
        }
        // DIFF_FIFO[11:0] = nombre de mots 16-bit non lus dans le FIFO
        // Chaque échantillon 6 axes = 6 mots (Gx, Gy, Gz, Ax, Ay, Az)
        const uint16_t words = static_cast<uint16_t>(((st[1] & 0x0Fu) << 8) | st[0]);
        return static_cast<uint16_t>(words / 6u);
    }

    /**
     * Lit un échantillon 6 axes depuis le FIFO matériel (Gx, Gy, Gz, Ax, Ay, Az).
     * Met `*saturated` à true si au moins un axe atteint la pleine échelle int16.
     */
    bool read_fifo_sample(float* ax_g, float* ay_g, float* az_g,
                          float* gx_dps, float* gy_dps, float* gz_dps,
                          bool* saturated = nullptr) {
        if (simulated_ || !fifo_enabled_) {
            return false;
        }
        uint8_t buf[12];
        if (!read_regs(kRegFifoDataOutL, buf, 12u)) {
            return false;
        }
        const int16_t raw_gx = static_cast<int16_t>((buf[1] << 8) | buf[0]);
        const int16_t raw_gy = static_cast<int16_t>((buf[3] << 8) | buf[2]);
        const int16_t raw_gz = static_cast<int16_t>((buf[5] << 8) | buf[4]);
        const int16_t raw_ax = static_cast<int16_t>((buf[7] << 8) | buf[6]);
        const int16_t raw_ay = static_cast<int16_t>((buf[9] << 8) | buf[8]);
        const int16_t raw_az = static_cast<int16_t>((buf[11] << 8) | buf[10]);

        if (saturated != nullptr) {
            *saturated = is_int16_saturated(raw_gx) || is_int16_saturated(raw_gy) ||
                         is_int16_saturated(raw_gz) || is_int16_saturated(raw_ax) ||
                         is_int16_saturated(raw_ay) || is_int16_saturated(raw_az);
        }

        *gx_dps = static_cast<float>(raw_gx) * kGyroLsbToDps;
        *gy_dps = static_cast<float>(raw_gy) * kGyroLsbToDps;
        *gz_dps = static_cast<float>(raw_gz) * kGyroLsbToDps;

        *ax_g = static_cast<float>(raw_ax) * kAccelLsbToG;
        *ay_g = static_cast<float>(raw_ay) * kAccelLsbToG;
        *az_g = static_cast<float>(raw_az) * kAccelLsbToG;
        return true;
    }

    /**
     * Lit la température interne du die IMU en centièmes de °C (à appeler à ~1 Hz en mode FIFO).
     */
    bool read_temperature(int16_t* temp_c_x100) {
        if (temp_c_x100 == nullptr) return false;
        if (simulated_) {
            *temp_c_x100 = -250;
            return true;
        }
        uint8_t buf[2];
        if (!read_regs(kRegOutTempL, buf, 2u)) {
            return false;
        }
        const int16_t raw_temp = static_cast<int16_t>((buf[1] << 8) | buf[0]);
        // LSM6DS3 (0x69) : 16 LSB/°C ; LSM6DS3TR-C (0x6A) & LSM6DSO (0x6C) : 256 LSB/°C
        const float temp_scale = (who_am_i_ == 0x69u) ? (100.0f / 16.0f) : (100.0f / 256.0f);
        *temp_c_x100 = static_cast<int16_t>(2500.0f + static_cast<float>(raw_temp) * temp_scale);
        return true;
    }

    /**
     * Lit un échantillon 6 axes direct (mode synthétique ou repli sans FIFO).
     */
    bool read_sample(float* ax_g, float* ay_g, float* az_g,
                     float* gx_dps, float* gy_dps, float* gz_dps,
                     int16_t* temp_c_x100, bool* saturated = nullptr) {
        if (saturated != nullptr) {
            *saturated = false;
        }
        if (simulated_) {
            generate_synthetic(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps, temp_c_x100);
            return true;
        }

        // Lecture burst de 14 octets depuis OUT_TEMP_L (0x20) jusqu'à OUTZ_H_XL (0x2D)
        uint8_t buf[14];
        if (!read_regs(kRegOutTempL, buf, 14u)) {
            return false;
        }

        const int16_t raw_temp = static_cast<int16_t>((buf[1] << 8) | buf[0]);
        const int16_t raw_gx   = static_cast<int16_t>((buf[3] << 8) | buf[2]);
        const int16_t raw_gy   = static_cast<int16_t>((buf[5] << 8) | buf[4]);
        const int16_t raw_gz   = static_cast<int16_t>((buf[7] << 8) | buf[6]);
        const int16_t raw_ax   = static_cast<int16_t>((buf[9] << 8) | buf[8]);
        const int16_t raw_ay   = static_cast<int16_t>((buf[11] << 8) | buf[10]);
        const int16_t raw_az   = static_cast<int16_t>((buf[13] << 8) | buf[12]);

        if (saturated != nullptr) {
            *saturated = is_int16_saturated(raw_gx) || is_int16_saturated(raw_gy) ||
                         is_int16_saturated(raw_gz) || is_int16_saturated(raw_ax) ||
                         is_int16_saturated(raw_ay) || is_int16_saturated(raw_az);
        }

        const float temp_scale = (who_am_i_ == 0x69u) ? (100.0f / 16.0f) : (100.0f / 256.0f);
        *temp_c_x100 = static_cast<int16_t>(2500.0f + static_cast<float>(raw_temp) * temp_scale);

        *gx_dps = static_cast<float>(raw_gx) * kGyroLsbToDps;
        *gy_dps = static_cast<float>(raw_gy) * kGyroLsbToDps;
        *gz_dps = static_cast<float>(raw_gz) * kGyroLsbToDps;

        *ax_g = static_cast<float>(raw_ax) * kAccelLsbToG;
        *ay_g = static_cast<float>(raw_ay) * kAccelLsbToG;
        *az_g = static_cast<float>(raw_az) * kAccelLsbToG;
        return true;
    }

private:
    static constexpr uint8_t kRegFifoCtrl1    = 0x06u;
    static constexpr uint8_t kRegFifoCtrl2    = 0x07u;
    static constexpr uint8_t kRegFifoCtrl3    = 0x08u;
    static constexpr uint8_t kRegFifoCtrl4    = 0x09u;
    static constexpr uint8_t kRegFifoCtrl5    = 0x0Au;
    static constexpr uint8_t kRegInt1Ctrl     = 0x0Du;
    static constexpr uint8_t kRegInt2Ctrl     = 0x0Eu;
    static constexpr uint8_t kRegWhoAmI       = 0x0Fu;
    static constexpr uint8_t kRegCtrl1Xl      = 0x10u;
    static constexpr uint8_t kRegCtrl2G       = 0x11u;
    static constexpr uint8_t kRegCtrl3C       = 0x12u;
    static constexpr uint8_t kRegCtrl4C       = 0x13u;
    static constexpr uint8_t kRegCtrl6C       = 0x15u;
    static constexpr uint8_t kRegWakeUpSrc    = 0x1Bu;
    static constexpr uint8_t kRegTapSrc       = 0x1Cu;
    static constexpr uint8_t kRegOutTempL     = 0x20u;
    static constexpr uint8_t kRegFifoStatus1  = 0x3Au;
    static constexpr uint8_t kRegFifoDataOutL = 0x3Eu;
    static constexpr uint8_t kRegTapCfg       = 0x58u;
    static constexpr uint8_t kRegTapThs6d     = 0x59u;
    static constexpr uint8_t kRegIntDur2      = 0x5Au;
    static constexpr uint8_t kRegWakeUpThs    = 0x5Bu;
    static constexpr uint8_t kRegWakeUpDur    = 0x5Cu;
    static constexpr uint8_t kRegMd1Cfg       = 0x5Eu;
    static constexpr uint8_t kRegMd2Cfg       = 0x5Fu;

    TwoWire* bus_           = &Wire;
    uint8_t  addr_          = 0x6Au;
    uint8_t  who_am_i_      = 0x00u;
    int      int1_pin_      = -1;
    bool     int1_wired_    = false;
    bool     simulated_     = true;
    bool     fifo_enabled_  = false;
    uint32_t sim_step_      = 0u;
    uint32_t fifo_overruns_ = 0u;

    static inline bool is_int16_saturated(int16_t raw) {
        return (raw == 32767) || (raw == -32768);
    }

    bool probe_bus(TwoWire* candidate, uint8_t addr) {
        candidate->beginTransmission(addr);
        candidate->write(kRegWhoAmI);
        if (candidate->endTransmission(false) != 0) {
            return false;
        }
        if (candidate->requestFrom(addr, static_cast<uint8_t>(1)) != 1) {
            return false;
        }
        const uint8_t id = static_cast<uint8_t>(candidate->read());
        // 0x69 = LSM6DS3, 0x6A = LSM6DS3TR-C / LSM6DSL, 0x6C = LSM6DSO
        if (id == 0x69u || id == 0x6Au || id == 0x6Cu) {
            bus_      = candidate;
            addr_     = addr;
            who_am_i_ = id;
            return true;
        }
        return false;
    }

    /**
     * Vérifie électriquement que la broche MCU `int1_pin_` est bien reliée à `INT1`
     * du LSM6DS3 en basculant la polarité push-pull au repos (`H_LACTIVE` 0 <-> 1)
     * contre les résistances pull-up / pull-down internes du MCU.
     * Empêche toute mise en deep sleep irréversible si INT1 n'est pas câblée.
     */
    bool probe_int1_pin() {
        if (int1_pin_ < 0) {
            return false;
        }
        // Toutes les sources INT1 & INT2 coupées -> état repos strictement déterminé par H_LACTIVE
        if (!write_reg(kRegInt1Ctrl, 0x00u)) return false;
        if (!write_reg(kRegInt2Ctrl, 0x00u)) return false;
        if (!write_reg(kRegMd1Cfg, 0x00u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x00u)) return false;

        // 1. H_LACTIVE=0 (repos LOW en push-pull) vs INPUT_PULLUP MCU -> doit lire LOW
        if (!write_reg(kRegCtrl3C, 0x44u)) return false;
        pinMode(int1_pin_, INPUT_PULLUP);
        delay(2);
        const int low_read = digitalRead(int1_pin_);

        // 2. H_LACTIVE=1 (repos HIGH en push-pull) vs INPUT_PULLDOWN MCU -> doit lire HIGH
        if (!write_reg(kRegCtrl3C, 0x64u)) return false;
        pinMode(int1_pin_, INPUT_PULLDOWN);
        delay(2);
        const int high_read = digitalRead(int1_pin_);

        // 3. Restauration actif-HAUT (repos LOW)
        (void)write_reg(kRegCtrl3C, 0x44u);
        pinMode(int1_pin_, INPUT_PULLDOWN);
        return (low_read == LOW) && (high_read == HIGH);
    }

    bool write_reg(uint8_t reg, uint8_t val) {
        bus_->beginTransmission(addr_);
        bus_->write(reg);
        bus_->write(val);
        return bus_->endTransmission() == 0;
    }

    bool read_regs(uint8_t start_reg, uint8_t* out, uint8_t len) {
        bus_->beginTransmission(addr_);
        bus_->write(start_reg);
        if (bus_->endTransmission(false) != 0) {
            return false;
        }
        if (bus_->requestFrom(addr_, len) != len) {
            return false;
        }
        for (uint8_t i = 0u; i < len; ++i) {
            out[i] = static_cast<uint8_t>(bus_->read());
        }
        return true;
    }

    bool configure_lsm6ds3() {
        // Nettoyage complet d'un éventuel état Wake-on-Motion ou Double-Tap précédent (INT1/INT2)
        if (!write_reg(kRegMd1Cfg, 0x00u)) return false;
        if (!write_reg(kRegMd2Cfg, 0x00u)) return false;
        if (!write_reg(kRegTapCfg, 0x00u)) return false;
        if (!write_reg(kRegTapThs6d, 0x00u)) return false;
        if (!write_reg(kRegIntDur2, 0x00u)) return false;
        if (!write_reg(kRegWakeUpThs, 0x00u)) return false;
        if (!write_reg(kRegWakeUpDur, 0x00u)) return false;
        if (!write_reg(kRegInt1Ctrl, 0x00u)) return false;
        if (!write_reg(kRegInt2Ctrl, 0x00u)) return false;
        // XL_HM_MODE = 0 (High-Performance obligatoire à 416 Hz)
        if (!write_reg(kRegCtrl6C, 0x00u)) return false;
        uint8_t dummy_src = 0u;
        (void)read_regs(kRegWakeUpSrc, &dummy_src, 1u);
        (void)read_regs(kRegTapSrc, &dummy_src, 1u);

        // Détection matérielle du câblage de INT1 avant d'activer les interruptions FIFO
        int1_wired_ = probe_int1_pin();

        // BDU = 1 (Block Data Update), IF_INC = 1 (auto-increment burst read)
        if (!write_reg(kRegCtrl3C, 0x44u)) return false;

        // Configuration passe-bas accéléromètre adaptée au WHO_AM_I pour préserver
        // intégralement la bande vibratoire 50-190 Hz (Nyquist 208 Hz @ 416 Hz) :
        // - LSM6DS3 (0x69) : ODR=416Hz (0110), FS=+/-16g (01), BW_XL=200Hz (01) -> 0x65
        //   + CTRL4_C.XL_BW_SCAL_ODR = 1 (0x80) pour activer la sélection manuelle BW_XL.
        // - LSM6DS3TR-C / LSM6DSL (0x6A) : ODR=416Hz (0110), FS=+/-16g (01),
        //   LPF1_BW_SEL=0 (ODR/2 = 208 Hz), BW0_XL=0 -> 0x64.
        // - LSM6DSO (0x6C) : ODR=416Hz (0110), FS=+/-16g (01), LPF2_XL_EN=0 (ODR/2) -> 0x64.
        if (who_am_i_ == 0x69u) {
            if (!write_reg(kRegCtrl4C, 0x80u)) return false;
            if (!write_reg(kRegCtrl1Xl, 0x65u)) return false;
        } else {
            if (!write_reg(kRegCtrl1Xl, 0x64u)) return false;
        }

        // CTRL2_G : ODR_G = 0110b (416 Hz), FS_G = 11b (+/-2000 dps) -> 0x6C
        if (!write_reg(kRegCtrl2G, 0x6Cu)) return false;

        // Activation du FIFO matériel en mode Continuous @ 416 Hz sur LSM6DS3 (0x69)
        // et LSM6DS3TR-C (0x6A) pour éliminer tout jitter temporel lié au BLE / Flash.
        if (who_am_i_ == 0x69u || who_am_i_ == 0x6Au) {
            // Reset FIFO en mode Bypass puis configuration
            if (!write_reg(kRegFifoCtrl5, 0x00u)) return false;
            // Watermark = 24 mots (4 échantillons 6 axes = 1 pas décimé à 104 Hz)
            if (!write_reg(kRegFifoCtrl1, 24u)) return false;
            if (!write_reg(kRegFifoCtrl2, 0x00u)) return false;
            // DEC_FIFO_GYRO = 001 (x1), DEC_FIFO_XL = 001 (x1) -> 0x09
            if (!write_reg(kRegFifoCtrl3, 0x09u)) return false;
            if (!write_reg(kRegFifoCtrl4, 0x00u)) return false;
            // Route FIFO Threshold sur INT1 & INT2 (bit 3 = 0x08) si broche IRQ câblée
            const uint8_t fifo_int = int1_wired_ ? 0x08u : 0x00u;
            (void)write_reg(kRegInt1Ctrl, fifo_int);
            (void)write_reg(kRegInt2Ctrl, fifo_int);
            // ODR_FIFO = 0110b (416 Hz), FIFO_MODE = 110b (Continuous) -> 0x36
            if (!write_reg(kRegFifoCtrl5, 0x36u)) return false;
            fifo_enabled_ = true;
        } else {
            fifo_enabled_ = false;
        }
        return true;
    }

    void generate_synthetic(float* ax_g, float* ay_g, float* az_g,
                            float* gx_dps, float* gy_dps, float* gz_dps,
                            int16_t* temp_c_x100) {
        const float t = static_cast<float>(sim_step_) / static_cast<float>(kImuInternalOdrHz);
        ++sim_step_;

        // Virage sinusoïdal à 0.4 Hz (période 2.5 s), angle de carre +/- 45 deg
        constexpr float kTurnFreqHz = 0.4f;
        constexpr float kTwoPi      = 6.2831853f;
        const float omega_turn      = kTwoPi * kTurnFreqHz;
        const float roll_rad        = 0.785398f * sinf(omega_turn * t); // +/- 45 deg
        const float roll_rate_dps   = (0.785398f * omega_turn * cosf(omega_turn * t)) * 57.29578f;

        // Alternance toutes les 10 s : carving propre (vib 35 mg) vs dérapage (vib 450 mg @ 115 Hz)
        const bool is_skidding = (static_cast<uint32_t>(t / 10.0f) % 2u) == 1u;
        const float chatter_amp = is_skidding ? 0.60f : 0.05f;
        const float chatter     = chatter_amp * sinf(kTwoPi * 115.0f * t);

        // En virage équilibré, la charge normale apparente suit ~ 1 / cos(roll) + vibration latérale
        const float normal_load_g = 1.0f / fmaxf(0.45f, cosf(roll_rad));

        *ax_g        = 0.05f * sinf(omega_turn * 2.0f * t);
        *ay_g        = chatter;
        *az_g        = normal_load_g;
        *gx_dps      = roll_rate_dps;
        *gy_dps      = 3.0f * cosf(omega_turn * t);
        *gz_dps      = -28.0f * sinf(omega_turn * t);
        *temp_c_x100 = -250; // -2.50 °C simulé
    }
};

} // namespace slope
