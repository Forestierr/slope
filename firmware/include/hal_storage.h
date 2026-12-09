#pragma once

#include <Arduino.h>
#include "slope_config.h"

#if defined(SLOPE_TARGET_ESP32C3)
#include <FS.h>
#include <LittleFS.h>
#elif defined(SLOPE_TARGET_NRF52840)
#include <Adafruit_SPIFlash.h>
#endif

namespace slope {

/**
 * Couche de stockage persistant par pages de 256 octets (`SlopeFlashBlock`).
 * - Sur XIAO ESP32C3 : partition Flash interne LittleFS (`/session.slp`).
 * - Sur XIAO nRF52840 Sense : Flash QSPI NOR 2 Mo (P25Q16H) via `Adafruit_SPIFlash`
 *   écrite directement par pages de 256 octets (zéro overhead système de fichiers).
 */
class HalStorage {
public:
    static constexpr const char* kSessionPath   = "/session.slp";
    static constexpr uint32_t    kSectorBytes   = 4096u;
    static constexpr uint32_t    kPagesPerSector = kSectorBytes / sizeof(SlopeFlashBlock); // 16

    bool begin() {
#if defined(SLOPE_TARGET_ESP32C3)
        mounted_ = LittleFS.begin(true);
        if (mounted_) {
            capacity_blocks_ = static_cast<uint32_t>(LittleFS.totalBytes() / sizeof(SlopeFlashBlock));
            refresh_block_count();
        }
        return mounted_;
#elif defined(SLOPE_TARGET_NRF52840)
        mounted_ = qspi_flash_.begin();
        if (mounted_) {
            capacity_blocks_ = qspi_flash_.size() / sizeof(SlopeFlashBlock);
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
        close_dump_reader();
#if defined(SLOPE_TARGET_ESP32C3)
        log_file_ = LittleFS.open(kSessionPath, FILE_APPEND);
        recording_ = static_cast<bool>(log_file_);
#elif defined(SLOPE_TARGET_NRF52840)
        recording_ = (blocks_used_ < capacity_blocks_);
#endif
        return recording_;
    }

    void stop_recording() {
        if (recording_) {
#if defined(SLOPE_TARGET_ESP32C3)
            log_file_.flush();
            log_file_.close();
#endif
            recording_ = false;
        }
    }

    void flush() {
#if defined(SLOPE_TARGET_ESP32C3)
        if (recording_) {
            log_file_.flush();
        }
#endif
    }

    bool write_block(const SlopeFlashBlock& block) {
        if (!recording_) return false;
        if (capacity_blocks_ > 0u && blocks_used_ >= capacity_blocks_) {
            stop_recording();
            return false;
        }
#if defined(SLOPE_TARGET_ESP32C3)
        const size_t written = log_file_.write(
            reinterpret_cast<const uint8_t*>(&block), sizeof(SlopeFlashBlock));
        if (written == sizeof(SlopeFlashBlock)) {
            ++blocks_used_;
            last_session_id_ = block.session_id;
            if ((blocks_used_ & 0x0Fu) == 0u) {
                log_file_.flush();
            }
            return true;
        }
        return false;
#elif defined(SLOPE_TARGET_NRF52840)
        const uint32_t addr = blocks_used_ * sizeof(SlopeFlashBlock);
        // Effacement à la volée du secteur de 4 Ko avant d'écrire sa première page
        if ((blocks_used_ % kPagesPerSector) == 0u) {
            if (!qspi_flash_.eraseSector(addr / kSectorBytes)) {
                return false;
            }
        }
        const uint32_t written = qspi_flash_.writeBuffer(
            addr, reinterpret_cast<const uint8_t*>(&block), sizeof(SlopeFlashBlock));
        if (written == sizeof(SlopeFlashBlock)) {
            ++blocks_used_;
            last_session_id_ = block.session_id;
            return true;
        }
        return false;
#else
        (void)block;
        return false;
#endif
    }

    /**
     * Prépare la lecture séquentielle (ex. avant un FlashDump BLE) en flushant une seule fois.
     */
    void begin_read_session() {
        flush();
#if defined(SLOPE_TARGET_ESP32C3)
        close_dump_reader();
        if (mounted_ && LittleFS.exists(kSessionPath)) {
            dump_file_ = LittleFS.open(kSessionPath, FILE_READ);
        }
#endif
    }

    void end_read_session() {
        close_dump_reader();
    }

    bool read_block(uint32_t block_idx, SlopeFlashBlock* out) {
        if (!mounted_ || out == nullptr || block_idx >= blocks_used_) return false;
#if defined(SLOPE_TARGET_ESP32C3)
        if (dump_file_) {
            if (!dump_file_.seek(block_idx * sizeof(SlopeFlashBlock))) {
                return false;
            }
            return dump_file_.read(reinterpret_cast<uint8_t*>(out), sizeof(SlopeFlashBlock)) ==
                   sizeof(SlopeFlashBlock);
        }
        flush();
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
        const uint32_t addr = block_idx * sizeof(SlopeFlashBlock);
        const uint32_t n = qspi_flash_.readBuffer(
            addr, reinterpret_cast<uint8_t*>(out), sizeof(SlopeFlashBlock));
        return n == sizeof(SlopeFlashBlock);
#else
        (void)block_idx;
        return false;
#endif
    }

    bool erase_all() {
        stop_recording();
        close_dump_reader();
        if (!mounted_) return false;
#if defined(SLOPE_TARGET_ESP32C3)
        if (LittleFS.exists(kSessionPath)) {
            LittleFS.remove(kSessionPath);
        }
#elif defined(SLOPE_TARGET_NRF52840)
        // Efface uniquement les secteurs utilisés (+ 1er secteur pour invalider le magic)
        const uint32_t sectors_to_erase =
            (blocks_used_ == 0u) ? 1u : ((blocks_used_ + kPagesPerSector - 1u) / kPagesPerSector);
        for (uint32_t s = 0u; s < sectors_to_erase; ++s) {
            qspi_flash_.eraseSector(s);
        }
#endif
        blocks_used_ = 0u;
        return true;
    }

    /**
     * Ferme proprement les descripteurs Flash et passe la mémoire en basse consommation
     * avant le deep sleep (Deep Power-Down 0xB9 sur QSPI P25Q16H nRF52840).
     */
    void enter_low_power() {
        stop_recording();
        close_dump_reader();
        if (!mounted_) return;
#if defined(SLOPE_TARGET_ESP32C3)
        LittleFS.end();
#elif defined(SLOPE_TARGET_NRF52840)
        qspi_flash_.waitUntilReady();
        // Commande JEDEC Deep Power-Down (0xB9) -> chute de ~1.5 mA à ~1 uA sur P25Q16H
        (void)qspi_transport_.runCommand(0xB9u);
        qspi_flash_.end();
#endif
        mounted_ = false;
    }

    bool is_recording() const { return recording_; }
    uint32_t blocks_used() const { return blocks_used_; }
    uint32_t capacity_blocks() const { return capacity_blocks_; }
    uint16_t last_session_id() const { return last_session_id_; }

private:
    bool     mounted_         = false;
    bool     recording_       = false;
    uint32_t blocks_used_     = 0u;
    uint32_t capacity_blocks_ = 0u;
    uint16_t last_session_id_ = 0u;

#if defined(SLOPE_TARGET_ESP32C3)
    fs::File log_file_;
    fs::File dump_file_;
#elif defined(SLOPE_TARGET_NRF52840)
    Adafruit_FlashTransport_QSPI qspi_transport_;
    Adafruit_SPIFlash            qspi_flash_{&qspi_transport_};
#endif

    void close_dump_reader() {
#if defined(SLOPE_TARGET_ESP32C3)
        if (dump_file_) {
            dump_file_.close();
        }
#endif
    }

    void refresh_block_count() {
        blocks_used_     = 0u;
        last_session_id_ = 0u;
#if defined(SLOPE_TARGET_ESP32C3)
        if (LittleFS.exists(kSessionPath)) {
            fs::File f = LittleFS.open(kSessionPath, FILE_READ);
            if (f) {
                blocks_used_ = static_cast<uint32_t>(f.size() / sizeof(SlopeFlashBlock));
                if (blocks_used_ > 0u &&
                    f.seek((blocks_used_ - 1u) * sizeof(SlopeFlashBlock))) {
                    SlopeFlashBlock last{};
                    if (f.read(reinterpret_cast<uint8_t*>(&last), sizeof(last)) == sizeof(last) &&
                        last.magic == kFlashMagic) {
                        last_session_id_ = last.session_id;
                    }
                }
                f.close();
            }
        }
#elif defined(SLOPE_TARGET_NRF52840)
        // Recherche dichotomique du 1er bloc libre (magic != kFlashMagic) en O(log N)
        uint32_t lo = 0u;
        uint32_t hi = capacity_blocks_;
        uint32_t magic = 0u;
        while (lo < hi) {
            const uint32_t mid = lo + ((hi - lo) >> 1);
            qspi_flash_.readBuffer(mid * sizeof(SlopeFlashBlock),
                                   reinterpret_cast<uint8_t*>(&magic), sizeof(magic));
            if (magic == kFlashMagic) {
                lo = mid + 1u;
            } else {
                hi = mid;
            }
        }
        blocks_used_ = lo;
        if (blocks_used_ > 0u) {
            SlopeFlashBlock last{};
            if (qspi_flash_.readBuffer((blocks_used_ - 1u) * sizeof(SlopeFlashBlock),
                                       reinterpret_cast<uint8_t*>(&last),
                                       sizeof(last)) == sizeof(last) &&
                last.magic == kFlashMagic) {
                last_session_id_ = last.session_id;
            }
        }
#endif
    }
};

} // namespace slope
