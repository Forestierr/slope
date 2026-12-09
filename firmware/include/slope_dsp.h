#pragma once

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "slope_config.h"

namespace slope {

// ============================================================================
// 1. CRC-16/CCITT-FALSE (poly = 0x1021, init = 0xFFFF, xorout = 0x0000)
// ============================================================================
inline uint16_t crc16_ccitt_false(const uint8_t* data, size_t len) {
    uint16_t crc = 0xFFFFu;
    for (size_t i = 0; i < len; ++i) {
        crc ^= static_cast<uint16_t>(data[i]) << 8;
        for (uint8_t bit = 0; bit < 8; ++bit) {
            if ((crc & 0x8000u) != 0u) {
                crc = static_cast<uint16_t>((crc << 1) ^ 0x1021u);
            } else {
                crc = static_cast<uint16_t>(crc << 1);
            }
        }
    }
    return crc;
}

// ============================================================================
// 2. Filtre Biquad IIR Direct-Form II Transposed (Zéro allocation dynamique)
// ============================================================================
struct BiquadCoeffs {
    float b0;
    float b1;
    float b2;
    float a1;
    float a2;
};

// Coefficients Butterworth d'ordre 2 exacts à fs = 416 Hz :
// Passe-bas fc = 30 Hz (anti-repliement avant décimation à 104 Hz)
constexpr BiquadCoeffs kButterLp30HzAt416 = {
    0.038529266f, 0.077058532f, 0.038529266f, -1.373126852f, 0.527243917f
};
// Passe-haut fc = 50 Hz (borne basse de la bande vibratoire ski/neige)
constexpr BiquadCoeffs kButterHp50HzAt416 = {
    0.581994825f, -1.163989650f, 0.581994825f, -0.980878941f, 0.347100359f
};
// Passe-bas fc = 190 Hz (borne haute sous Nyquist 208 Hz)
constexpr BiquadCoeffs kButterLp190HzAt416 = {
    0.824986401f, 1.649972803f, 0.824986401f, 1.619104835f, 0.680840770f
};

class BiquadFilter {
public:
    constexpr explicit BiquadFilter(const BiquadCoeffs& c)
        : c_(c), z1_(0.0f), z2_(0.0f) {}

    void reset() {
        z1_ = 0.0f;
        z2_ = 0.0f;
    }

    inline float step(float x) {
        const float y = c_.b0 * x + z1_;
        z1_ = c_.b1 * x - c_.a1 * y + z2_;
        z2_ = c_.b2 * x - c_.a2 * y;
        return y;
    }

private:
    BiquadCoeffs c_;
    float        z1_;
    float        z2_;
};

// ============================================================================
// 3. Fenêtre glissante RMS haute fréquence (~96.15 ms = 40 éch. @ 416 Hz)
// ============================================================================
class VibrationRmsTracker {
public:
    static constexpr size_t kWindowSamples = 40; // ~96.15 ms @ 416 Hz

    VibrationRmsTracker()
        : hp_x_(kButterHp50HzAt416), lp_x_(kButterLp190HzAt416),
          hp_y_(kButterHp50HzAt416), lp_y_(kButterLp190HzAt416),
          hp_z_(kButterHp50HzAt416), lp_z_(kButterLp190HzAt416),
          idx_(0), count_(0), sum_sq_(0.0f) {
        memset(ring_sq_, 0, sizeof(ring_sq_));
    }

    void reset() {
        hp_x_.reset(); lp_x_.reset();
        hp_y_.reset(); lp_y_.reset();
        hp_z_.reset(); lp_z_.reset();
        idx_ = 0;
        count_ = 0;
        sum_sq_ = 0.0f;
        memset(ring_sq_, 0, sizeof(ring_sq_));
    }

    // Entrées en unités g ; retourne l'énergie RMS 3D en mg (uint16_t saturé)
    uint16_t update(float ax_g, float ay_g, float az_g) {
        const float vx = lp_x_.step(hp_x_.step(ax_g));
        const float vy = lp_y_.step(hp_y_.step(ay_g));
        const float vz = lp_z_.step(hp_z_.step(az_g));
        const float mag_sq = vx * vx + vy * vy + vz * vz;

        sum_sq_ -= ring_sq_[idx_];
        ring_sq_[idx_] = mag_sq;
        sum_sq_ += mag_sq;
        idx_ = (idx_ + 1u) % kWindowSamples;
        if (count_ < kWindowSamples) {
            ++count_;
        }

        const float mean_sq = (sum_sq_ > 0.0f && count_ > 0u)
                                  ? (sum_sq_ / static_cast<float>(count_))
                                  : 0.0f;
        const float rms_mg = sqrtf(mean_sq) * 1000.0f;
        if (rms_mg >= 65535.0f) {
            return 65535u;
        }
        return static_cast<uint16_t>(rms_mg + 0.5f);
    }

private:
    BiquadFilter hp_x_, lp_x_;
    BiquadFilter hp_y_, lp_y_;
    BiquadFilter hp_z_, lp_z_;
    size_t       idx_;
    size_t       count_;
    float        sum_sq_;
    float        ring_sq_[kWindowSamples];
};

// ============================================================================
// 4. Pipeline DSP complet 416 Hz -> 104 Hz (SlopeSample)
// ============================================================================
inline int16_t clamp_to_int16(float val) {
    if (val >= 32767.0f) return 32767;
    if (val <= -32768.0f) return -32768;
    return static_cast<int16_t>(lrintf(val));
}

class ImuPipeline416To104 {
public:
    ImuPipeline416To104()
        : lp_ax_(kButterLp30HzAt416),
          lp_ay_(kButterLp30HzAt416),
          lp_az_(kButterLp30HzAt416),
          lp_gx_(kButterLp30HzAt416),
          lp_gy_(kButterLp30HzAt416),
          lp_gz_(kButterLp30HzAt416),
          vib_tracker_(),
          sub_step_(0) {}

    void reset() {
        lp_ax_.reset(); lp_ay_.reset(); lp_az_.reset();
        lp_gx_.reset(); lp_gy_.reset(); lp_gz_.reset();
        vib_tracker_.reset();
        sub_step_ = 0;
    }

    /**
     * Ingère un échantillon brut à 416 Hz (en g et deg/s).
     * Retourne true tous les 4 appels (104 Hz) en remplissant `out_sample`.
     */
    bool push_416hz(float ax_g, float ay_g, float az_g,
                    float gx_dps, float gy_dps, float gz_dps,
                    SlopeSample* out_sample) {
        const float fax = lp_ax_.step(ax_g);
        const float fay = lp_ay_.step(ay_g);
        const float faz = lp_az_.step(az_g);
        const float fgx = lp_gx_.step(gx_dps);
        const float fgy = lp_gy_.step(gy_dps);
        const float fgz = lp_gz_.step(gz_dps);
        const uint16_t vib_mg = vib_tracker_.update(ax_g, ay_g, az_g);

        ++sub_step_;
        if (sub_step_ >= kDecimationFactor) {
            sub_step_ = 0;
            if (out_sample != nullptr) {
                out_sample->ax = clamp_to_int16(fax * kSampleGToInt16);
                out_sample->ay = clamp_to_int16(fay * kSampleGToInt16);
                out_sample->az = clamp_to_int16(faz * kSampleGToInt16);
                out_sample->gx = clamp_to_int16(fgx * kSampleDpsToInt16);
                out_sample->gy = clamp_to_int16(fgy * kSampleDpsToInt16);
                out_sample->gz = clamp_to_int16(fgz * kSampleDpsToInt16);
                out_sample->vib_rms = vib_mg;
            }
            return true;
        }
        return false;
    }

private:
    BiquadFilter        lp_ax_, lp_ay_, lp_az_;
    BiquadFilter        lp_gx_, lp_gy_, lp_gz_;
    VibrationRmsTracker vib_tracker_;
    uint8_t             sub_step_;
};

// ============================================================================
// 5. Constructeur de pages Flash 256 octets avec CRC-16
// ============================================================================
class FlashBlockBuilder {
public:
    FlashBlockBuilder() { reset(1u); }

    void reset(uint16_t session_id) {
        memset(&block_, 0, sizeof(block_));
        session_id_ = session_id;
        next_block_idx_ = 0u;
    }

    /**
     * Ajoute un échantillon 104 Hz. Retourne true quand la page de 16 échantillons
     * (256 octets) est pleine, signée par CRC-16 et copiée dans `completed_block`.
     */
    bool push_sample(uint64_t timestamp_us, const SlopeSample& s,
                     uint8_t mode_flags, uint16_t batt_mv, int16_t temp_c_x100,
                     SlopeFlashBlock* completed_block,
                     uint32_t pressure_dpa = 0u) {
        if (block_.sample_count == 0u) {
            memset(&block_, 0, sizeof(block_));
            block_.magic       = kFlashMagic;
            block_.session_id  = session_id_;
            block_.block_idx   = next_block_idx_;
            block_.t0_us       = timestamp_us;
            block_.dt_us       = kStreamPeriodUs;
            block_.mode_flags  = mode_flags;
        }

        block_.samples[block_.sample_count] = s;
        ++block_.sample_count;

        if (block_.sample_count >= kFlashBlockSamples) {
            block_.batt_mv      = batt_mv;
            block_.temp_c_x100  = temp_c_x100;
            block_.pressure_dpa = pressure_dpa;
            block_.crc16       = crc16_ccitt_false(
                reinterpret_cast<const uint8_t*>(&block_),
                sizeof(SlopeFlashBlock) - sizeof(uint16_t));
            if (completed_block != nullptr) {
                *completed_block = block_;
            }
            ++next_block_idx_;
            block_.sample_count = 0u;
            return true;
        }
        return false;
    }

    uint32_t next_block_index() const { return next_block_idx_; }

private:
    SlopeFlashBlock block_;
    uint16_t        session_id_;
    uint32_t        next_block_idx_;
};

} // namespace slope
