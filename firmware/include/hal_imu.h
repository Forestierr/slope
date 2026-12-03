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
    uint8_t i2c_address() const { return addr_; }

    /**
     * Lit un échantillon 6 axes (en g et deg/s) + température (en 0.01 °C).
     */
    bool read_sample(float* ax_g, float* ay_g, float* az_g,
                     float* gx_dps, float* gy_dps, float* gz_dps,
                     int16_t* temp_c_x100) {
        if (simulated_) {
            generate_synthetic(ax_g, ay_g, az_g, gx_dps, gy_dps, gz_dps, temp_c_x100);
            return true;
        }

        // Lecture burst de 14 octets depuis OUT_TEMP_L (0x20) jusqu'à OUTZ_H_XL (0x2D)
        bus_->beginTransmission(addr_);
        bus_->write(0x20u);
        if (bus_->endTransmission(false) != 0) {
            return false;
        }

        const uint8_t requested = 14u;
        if (bus_->requestFrom(addr_, requested) != requested) {
            return false;
        }

        uint8_t buf[14];
        for (uint8_t i = 0; i < requested; ++i) {
            buf[i] = static_cast<uint8_t>(bus_->read());
        }

        const int16_t raw_temp = static_cast<int16_t>((buf[1] << 8) | buf[0]);
        const int16_t raw_gx   = static_cast<int16_t>((buf[3] << 8) | buf[2]);
        const int16_t raw_gy   = static_cast<int16_t>((buf[5] << 8) | buf[4]);
        const int16_t raw_gz   = static_cast<int16_t>((buf[7] << 8) | buf[6]);
        const int16_t raw_ax   = static_cast<int16_t>((buf[9] << 8) | buf[8]);
        const int16_t raw_ay   = static_cast<int16_t>((buf[11] << 8) | buf[10]);
        const int16_t raw_az   = static_cast<int16_t>((buf[13] << 8) | buf[12]);

        // LSM6DS3 : Temp (°C) = 25.0 + raw_temp / 16.0 (LSM6DS3) ou / 256.0 (LSM6DS3TR-C)
        const float temp_scale = (who_am_i_ == 0x6Au) ? (100.0f / 256.0f) : (100.0f / 16.0f);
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
    static constexpr uint8_t kRegWhoAmI  = 0x0Fu;
    static constexpr uint8_t kRegCtrl1Xl = 0x10u;
    static constexpr uint8_t kRegCtrl2G  = 0x11u;
    static constexpr uint8_t kRegCtrl3C  = 0x12u;

    TwoWire* bus_       = &Wire;
    uint8_t  addr_      = 0x6Au;
    uint8_t  who_am_i_  = 0x00u;
    bool     simulated_ = true;
    uint32_t sim_step_  = 0u;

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

    bool configure_lsm6ds3() {
        // BDU = 1 (Block Data Update), IF_INC = 1 (auto-increment burst read)
        if (!write_reg(kRegCtrl3C, 0x44u)) return false;
        // CTRL1_XL : ODR_XL = 0110b (416 Hz), FS_XL = 01b (+/-16g), BW_XL = 10b (100 Hz AA) -> 0x66
        if (!write_reg(kRegCtrl1Xl, 0x66u)) return false;
        // CTRL2_G  : ODR_G  = 0110b (416 Hz), FS_G  = 11b (+/-2000 dps) -> 0x6C
        if (!write_reg(kRegCtrl2G, 0x6Cu)) return false;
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
