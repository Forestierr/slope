#pragma once

#include <Arduino.h>
#include <Wire.h>
#include <math.h>
#include <stdint.h>

namespace slope {

/**
 * Pilote registre I2C direct pour baromètre Bosch BMP390 (CHIP_ID = 0x60)
 * et BMP388 (CHIP_ID = 0x50) sur le bus Wire partagé (400 kHz).
 *
 * - Zéro bibliothèque externe, zéro allocation dynamique.
 * - Auto-détection à 0x77 (SDO -> 3V3) puis 0x76 (SDO -> GND) ; dégradation gracieuse si absent.
 * - Compensation exacte Bosch (double précision à 10 Hz, < 30 us par lecture).
 * - Mode Normal 25 Hz (OSR_P=x4, OSR_T=x1, IIR coef=3 -> ~0,08 Pa RMS, < 0,06 mA).
 * - Mise en veille Sleep (< 2 uA) avant Deep Sleep MCU.
 */
class HalBaro {
public:
    bool begin(TwoWire* bus = &Wire) {
        bus_     = bus;
        present_ = false;
        addr_    = 0u;
        chip_id_ = 0u;

        if (bus_ == nullptr) {
            return false;
        }

        // Sonde 0x77 (défaut SDO->3V3) puis 0x76 (SDO->GND)
        if (!probe_addr(0x77u) && !probe_addr(0x76u)) {
            return false;
        }

        // Soft reset + attente démarrage NVM (~5 ms)
        (void)write_reg(kRegCmd, 0xB6u);
        delay(5);

        if (!load_calibration()) {
            present_ = false;
            return false;
        }

        if (!configure_normal()) {
            present_ = false;
            return false;
        }

        present_ = true;
        return true;
    }

    bool    is_present() const { return present_; }
    uint8_t i2c_address() const { return addr_; }
    uint8_t chip_id() const { return chip_id_; }

    /**
     * Lecture non bloquante (burst 6 octets I2C) de la pression et température compensées.
     * - `out_pressure_dpa` : pression en dixièmes de Pascal (1 LSB = 0,1 Pa ≈ 0,8 cm).
     * - `out_alt_m`        : altitude barométrique ISA (m) à QNH 1013.25 hPa.
     * - `out_temp_c_x100`  : température ambiante en centièmes de °C (optionnel).
     */
    bool read_sample(uint32_t* out_pressure_dpa,
                     float* out_alt_m = nullptr,
                     int16_t* out_temp_c_x100 = nullptr) {
        if (!present_) {
            return false;
        }

        uint8_t raw[6] = {};
        if (!read_regs(kRegData0, raw, sizeof(raw))) {
            return false;
        }

        const uint32_t uncomp_press = static_cast<uint32_t>(raw[0]) |
                                      (static_cast<uint32_t>(raw[1]) << 8) |
                                      (static_cast<uint32_t>(raw[2]) << 16);
        const uint32_t uncomp_temp  = static_cast<uint32_t>(raw[3]) |
                                      (static_cast<uint32_t>(raw[4]) << 8) |
                                      (static_cast<uint32_t>(raw[5]) << 16);

        // Rejette une lecture invalide (ex. capteur juste réveillé sans mesure prête)
        if (uncomp_press == 0u || uncomp_press == 0x800000u) {
            return false;
        }

        const double temp_c   = compensate_temperature(uncomp_temp);
        const double press_pa = compensate_pressure(uncomp_press, temp_c);

        // Plage physique atmosphérique plausible (300 hPa .. 1200 hPa)
        if (press_pa < 30000.0 || press_pa > 120000.0) {
            return false;
        }

        if (out_pressure_dpa != nullptr) {
            *out_pressure_dpa = static_cast<uint32_t>(press_pa * 10.0 + 0.5);
        }
        if (out_alt_m != nullptr) {
            *out_alt_m = pressure_pa_to_altitude_m(static_cast<float>(press_pa));
        }
        if (out_temp_c_x100 != nullptr) {
            const double scaled = temp_c * 100.0;
            if (scaled > 32767.0) {
                *out_temp_c_x100 = 32767;
            } else if (scaled < -32768.0) {
                *out_temp_c_x100 = -32768;
            } else {
                *out_temp_c_x100 = static_cast<int16_t>(lrint(scaled));
            }
        }
        return true;
    }

    /**
     * Formule hypsométrique ISA standard (QNH = 101325 Pa).
     * Pour les variations d'altitude (vitesse verticale vz), le biais QNH s'annule.
     */
    static float pressure_pa_to_altitude_m(float pressure_pa) {
        if (pressure_pa <= 0.0f) {
            return 0.0f;
        }
        return 44330.0f * (1.0f - powf(pressure_pa / 101325.0f, 0.19029495f));
    }

    /**
     * Bascule le BMP390 en mode Sleep (< 2 uA) avant Deep Sleep MCU.
     */
    bool enter_sleep() {
        if (!present_) {
            return true;
        }
        return write_reg(kRegPwrCtrl, 0x00u);
    }

    /**
     * Réactive le mode Normal 25 Hz (si une mise en veille est annulée).
     */
    bool wake_normal() {
        if (!present_) {
            return true;
        }
        return configure_normal();
    }

private:
    static constexpr uint8_t kRegChipId  = 0x00u;
    static constexpr uint8_t kRegData0   = 0x04u;
    static constexpr uint8_t kRegPwrCtrl = 0x1Bu;
    static constexpr uint8_t kRegOsr     = 0x1Cu;
    static constexpr uint8_t kRegOdr     = 0x1Du;
    static constexpr uint8_t kRegConfig  = 0x1Fu;
    static constexpr uint8_t kRegCalib0  = 0x31u;
    static constexpr uint8_t kRegCmd     = 0x7Eu;

    static constexpr uint8_t kChipIdBmp388 = 0x50u;
    static constexpr uint8_t kChipIdBmp390 = 0x60u;

    struct CalibData {
        double t1, t2, t3;
        double p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11;
    };

    bool probe_addr(uint8_t address) {
        addr_ = address;
        uint8_t id = 0u;
        if (read_regs(kRegChipId, &id, 1u) && (id == kChipIdBmp390 || id == kChipIdBmp388)) {
            chip_id_ = id;
            return true;
        }
        return false;
    }

    bool configure_normal() {
        // OSR : osr_p = x4 (0x02), osr_t = x1 (0x00)
        if (!write_reg(kRegOsr, 0x02u)) return false;
        // ODR : 25 Hz (0x03 -> période 40 ms, mesure toujours fraîche à 10 Hz de polling)
        if (!write_reg(kRegOdr, 0x03u)) return false;
        // IIR filter : coef = 3 (0x02 << 1 = 0x04)
        if (!write_reg(kRegConfig, 0x04u)) return false;
        // PWR_CTRL : press_en=1 (bit 0), temp_en=1 (bit 1), mode=Normal (bits 5:4 = 11b) -> 0x33
        if (!write_reg(kRegPwrCtrl, 0x33u)) return false;
        return true;
    }

    bool load_calibration() {
        uint8_t b[21] = {};
        if (!read_regs(kRegCalib0, b, sizeof(b))) {
            return false;
        }

        const uint16_t nvm_t1  = static_cast<uint16_t>(b[0] | (b[1] << 8));
        const uint16_t nvm_t2  = static_cast<uint16_t>(b[2] | (b[3] << 8));
        const int8_t   nvm_t3  = static_cast<int8_t>(b[4]);
        const int16_t  nvm_p1  = static_cast<int16_t>(b[5] | (b[6] << 8));
        const int16_t  nvm_p2  = static_cast<int16_t>(b[7] | (b[8] << 8));
        const int8_t   nvm_p3  = static_cast<int8_t>(b[9]);
        const int8_t   nvm_p4  = static_cast<int8_t>(b[10]);
        const uint16_t nvm_p5  = static_cast<uint16_t>(b[11] | (b[12] << 8));
        const uint16_t nvm_p6  = static_cast<uint16_t>(b[13] | (b[14] << 8));
        const int8_t   nvm_p7  = static_cast<int8_t>(b[15]);
        const int8_t   nvm_p8  = static_cast<int8_t>(b[16]);
        const int16_t  nvm_p9  = static_cast<int16_t>(b[17] | (b[18] << 8));
        const int8_t   nvm_p10 = static_cast<int8_t>(b[19]);
        const int8_t   nvm_p11 = static_cast<int8_t>(b[20]);

        // Facteurs d'échelle exacts issus de la datasheet Bosch BMP390 (annexe 8.4)
        cal_.t1  = static_cast<double>(nvm_t1) * 256.0;                 // / 2^-8
        cal_.t2  = static_cast<double>(nvm_t2) / 1073741824.0;          // / 2^30
        cal_.t3  = static_cast<double>(nvm_t3) / 281474976710656.0;     // / 2^48
        cal_.p1  = (static_cast<double>(nvm_p1) - 16384.0) / 1048576.0; // / 2^20
        cal_.p2  = (static_cast<double>(nvm_p2) - 16384.0) / 536870912.0; // / 2^29
        cal_.p3  = static_cast<double>(nvm_p3) / 4294967296.0;          // / 2^32
        cal_.p4  = static_cast<double>(nvm_p4) / 137438953472.0;        // / 2^37
        cal_.p5  = static_cast<double>(nvm_p5) * 8.0;                   // / 2^-3
        cal_.p6  = static_cast<double>(nvm_p6) / 64.0;                  // / 2^6
        cal_.p7  = static_cast<double>(nvm_p7) / 256.0;                 // / 2^8
        cal_.p8  = static_cast<double>(nvm_p8) / 32768.0;               // / 2^15
        cal_.p9  = static_cast<double>(nvm_p9) / 281474976710656.0;     // / 2^48
        cal_.p10 = static_cast<double>(nvm_p10) / 281474976710656.0;    // / 2^48
        cal_.p11 = static_cast<double>(nvm_p11) / 36893488147419103232.0; // / 2^65
        return true;
    }

    double compensate_temperature(uint32_t uncomp_temp) const {
        const double pd1 = static_cast<double>(uncomp_temp) - cal_.t1;
        const double pd2 = pd1 * cal_.t2;
        return pd2 + (pd1 * pd1) * cal_.t3;
    }

    double compensate_pressure(uint32_t uncomp_press, double t_lin) const {
        const double t2 = t_lin * t_lin;
        const double t3 = t2 * t_lin;

        const double out1 = cal_.p5 + (cal_.p6 * t_lin) + (cal_.p7 * t2) + (cal_.p8 * t3);
        const double p    = static_cast<double>(uncomp_press);
        const double out2 = p * (cal_.p1 + (cal_.p2 * t_lin) + (cal_.p3 * t2) + (cal_.p4 * t3));

        const double p2   = p * p;
        const double p3   = p2 * p;
        const double out3 = p2 * (cal_.p9 + cal_.p10 * t_lin) + p3 * cal_.p11;

        return out1 + out2 + out3;
    }

    bool write_reg(uint8_t reg, uint8_t val) {
        bus_->beginTransmission(addr_);
        bus_->write(reg);
        bus_->write(val);
        return bus_->endTransmission() == 0;
    }

    bool read_regs(uint8_t reg, uint8_t* buf, size_t len) {
        bus_->beginTransmission(addr_);
        bus_->write(reg);
        if (bus_->endTransmission(false) != 0) {
            return false;
        }
        const size_t got = bus_->requestFrom(static_cast<int>(addr_), static_cast<int>(len));
        if (got != len) {
            return false;
        }
        for (size_t i = 0; i < len; ++i) {
            buf[i] = static_cast<uint8_t>(bus_->read());
        }
        return true;
    }

    TwoWire*  bus_     = nullptr;
    bool      present_ = false;
    uint8_t   addr_    = 0u;
    uint8_t   chip_id_ = 0u;
    CalibData cal_{};
};

} // namespace slope
