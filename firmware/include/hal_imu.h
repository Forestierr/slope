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
    bool begin() {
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
    bool uses_fifo() const { return fifo_enabled_; }
    uint8_t i2c_address() const { return addr_; }
    uint8_t who_am_i() const { return who_am_i_; }
    uint32_t fifo_overruns() const { return fifo_overruns_; }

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
    static constexpr uint8_t kRegFifoCtrl1   = 0x06u;
    static constexpr uint8_t kRegFifoCtrl2   = 0x07u;
    static constexpr uint8_t kRegFifoCtrl3   = 0x08u;
    static constexpr uint8_t kRegFifoCtrl4   = 0x09u;
    static constexpr uint8_t kRegFifoCtrl5   = 0x0Au;
    static constexpr uint8_t kRegInt1Ctrl    = 0x0Du;
    static constexpr uint8_t kRegWhoAmI      = 0x0Fu;
    static constexpr uint8_t kRegCtrl1Xl     = 0x10u;
    static constexpr uint8_t kRegCtrl2G      = 0x11u;
    static constexpr uint8_t kRegCtrl3C      = 0x12u;
    static constexpr uint8_t kRegCtrl4C      = 0x13u;
    static constexpr uint8_t kRegOutTempL    = 0x20u;
    static constexpr uint8_t kRegFifoStatus1 = 0x3Au;
    static constexpr uint8_t kRegFifoDataOutL = 0x3Eu;

    TwoWire* bus_           = &Wire;
    uint8_t  addr_          = 0x6Au;
    uint8_t  who_am_i_      = 0x00u;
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
            // Route FIFO Threshold sur INT1 (bit 3 = INT1_FTH) si broche INT1 câblée
            (void)write_reg(kRegInt1Ctrl, 0x08u);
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
