#pragma once

#include <Arduino.h>
#include "slope_config.h"

#if defined(SLOPE_TARGET_ESP32C3)
#include <FS.h>
#include <LittleFS.h>
#elif defined(SLOPE_TARGET_NRF52840)
#include <Adafruit_LittleFS.h>
#include <InternalFileSystem.h>
#endif

namespace slope {

/**
 * Couche de stockage persistant par blocs de 256 octets (`SlopeFlashBlock`).
 * - Sur XIAO ESP32C3 : partition Flash interne LittleFS (`/session.slp`).
 * - Sur XIAO nRF52840 : InternalFS (extensible vers QSPI externe 2 Mo P25Q16H).
 */
class HalStorage {
public:
    static constexpr const char* kSessionPath = "/session.slp";

    bool begin() {
#if defined(SLOPE_TARGET_ESP32C3)
        mounted_ = LittleFS.begin(true);
        if (mounted_) {
            refresh_block_count();
        }
        return mounted_;
#elif defined(SLOPE_TARGET_NRF52840)
        mounted_ = InternalFS.begin();
        if (mounted_) {
            refresh_block_count();
        }
        return mounted_;
#else
        mounted_ = false;
        return false;
#endif
    }

    bool start_recording() {
        if (!mounted_) return false;
        if (recording_) return true;
#if defined(SLOPE_TARGET_ESP32C3)
        log_file_ = LittleFS.open(kSessionPath, FILE_APPEND);
        recording_ = static_cast<bool>(log_file_);
#elif defined(SLOPE_TARGET_NRF52840)
        recording_ = log_file_.open(kSessionPath, Adafruit_LittleFS_Namespace::FILE_O_WRITE);
#endif
        return recording_;
    }

    void stop_recording() {
        if (recording_) {
            log_file_.flush();
            log_file_.close();
            recording_ = false;
        }
    }

    bool write_block(const SlopeFlashBlock& block) {
        if (!recording_) return false;
        const size_t written = log_file_.write(
            reinterpret_cast<const uint8_t*>(&block), sizeof(SlopeFlashBlock));
        if (written == sizeof(SlopeFlashBlock)) {
            ++blocks_used_;
            if ((blocks_used_ & 0x0Fu) == 0u) {
                log_file_.flush();
            }
            return true;
        }
        return false;
    }

    bool read_block(uint32_t block_idx, SlopeFlashBlock* out) {
        if (!mounted_ || out == nullptr) return false;
        if (recording_) {
            log_file_.flush();
        }

#if defined(SLOPE_TARGET_ESP32C3)
        fs::File f = LittleFS.open(kSessionPath, FILE_READ);
        if (!f) return false;
        if (!f.seek(block_idx * sizeof(SlopeFlashBlock))) {
            f.close();
            return false;
        }
        const size_t n = f.read(reinterpret_cast<uint8_t*>(out), sizeof(SlopeFlashBlock));
        f.close();
        return n == sizeof(SlopeFlashBlock);
#elif defined(SLOPE_TARGET_NRF52840)
        Adafruit_LittleFS_Namespace::File f(InternalFS);
        if (!f.open(kSessionPath, Adafruit_LittleFS_Namespace::FILE_O_READ)) return false;
        if (!f.seek(block_idx * sizeof(SlopeFlashBlock))) {
            f.close();
            return false;
        }
        const int n = f.read(reinterpret_cast<uint8_t*>(out), sizeof(SlopeFlashBlock));
        f.close();
        return n == static_cast<int>(sizeof(SlopeFlashBlock));
#else
        (void)block_idx;
        return false;
#endif
    }

    bool erase_all() {
        stop_recording();
        if (!mounted_) return false;
#if defined(SLOPE_TARGET_ESP32C3)
        if (LittleFS.exists(kSessionPath)) {
            LittleFS.remove(kSessionPath);
        }
#elif defined(SLOPE_TARGET_NRF52840)
        if (InternalFS.exists(kSessionPath)) {
            InternalFS.remove(kSessionPath);
        }
#endif
        blocks_used_ = 0u;
        return true;
    }

    bool is_recording() const { return recording_; }
    uint32_t blocks_used() const { return blocks_used_; }

private:
    bool     mounted_     = false;
    bool     recording_   = false;
    uint32_t blocks_used_ = 0u;
#if defined(SLOPE_TARGET_ESP32C3)
    fs::File log_file_;
#elif defined(SLOPE_TARGET_NRF52840)
    Adafruit_LittleFS_Namespace::File log_file_{InternalFS};
#endif

    void refresh_block_count() {
#if defined(SLOPE_TARGET_ESP32C3)
        if (LittleFS.exists(kSessionPath)) {
            fs::File f = LittleFS.open(kSessionPath, FILE_READ);
            if (f) {
                blocks_used_ = static_cast<uint32_t>(f.size() / sizeof(SlopeFlashBlock));
                f.close();
            }
        }
#elif defined(SLOPE_TARGET_NRF52840)
        Adafruit_LittleFS_Namespace::File f(InternalFS);
        if (f.open(kSessionPath, Adafruit_LittleFS_Namespace::FILE_O_READ)) {
            blocks_used_ = static_cast<uint32_t>(f.size() / sizeof(SlopeFlashBlock));
            f.close();
        }
#endif
    }
};

} // namespace slope
