#pragma once

#include <Arduino.h>
#include <stdint.h>

#include "slope_config.h"

#if defined(SLOPE_TARGET_ESP32C3)
#include <Preferences.h>
#include <driver/gpio.h>
#include <esp_sleep.h>
#elif defined(SLOPE_TARGET_NRF52840)
#include <InternalFileSystem.h>
#include <nrf_gpio.h>
#include <nrf_soc.h>
#endif

namespace slope {

enum class WakeupReason : uint8_t {
    PowerOn = 0,
    Motion  = 1,
    Other   = 2,
};

struct PersistedConfig {
    BootSide boot_side     = BootSide::Right;
    bool     auto_pause_en = true;
    bool     rec_resume    = false; // True si mise en veille pendant un enregistrement actif
};

/**
 * Couche d'abstraction gestion d'énergie et persistance de configuration :
 *   - XIAO ESP32C3 : deep sleep avec réveil GPIO RTC (D1/GPIO3) + NVS Preferences.
 *   - XIAO nRF52840 Sense : System OFF avec GPIO SENSE sur INT1 interne + InternalFS.
 */
class HalPower {
public:
    static int imu_int1_pin() {
#if defined(SLOPE_PIN_IMU_INT1)
        return SLOPE_PIN_IMU_INT1;
#elif defined(SLOPE_TARGET_ESP32C3)
        // D1 = GPIO3 sur Seeed XIAO ESP32C3 (broche RTC compatible deep sleep wakeup)
        return 3;
#elif defined(SLOPE_TARGET_NRF52840)
#if defined(PIN_LSM6DS3TR_C_INT1)
        return PIN_LSM6DS3TR_C_INT1;
#elif defined(LSM6DS3_INT1_PIN)
        return LSM6DS3_INT1_PIN;
#else
        return -1;
#endif
#else
        return -1;
#endif
    }

    static bool is_valid_wakeup_pin(int pin) {
        if (pin < 0) {
            return false;
        }
#if defined(SLOPE_TARGET_ESP32C3)
        return esp_sleep_is_valid_wakeup_gpio(static_cast<gpio_num_t>(pin));
#elif defined(SLOPE_TARGET_NRF52840)
        return true;
#else
        return false;
#endif
    }

    /**
     * À appeler tôt dans setup() (avant Bluefruit.begin() sur nRF52840)
     * afin d'identifier un réveil par Wake-on-Motion.
     */
    WakeupReason detect_wakeup_reason() {
#if defined(SLOPE_TARGET_ESP32C3)
        const uint32_t causes = esp_sleep_get_wakeup_causes();
        if ((causes & (1u << ESP_SLEEP_WAKEUP_GPIO)) != 0u) {
            return WakeupReason::Motion;
        }
        if (causes == 0u || (causes & (1u << ESP_SLEEP_WAKEUP_UNDEFINED)) != 0u) {
            return WakeupReason::PowerOn;
        }
        return WakeupReason::Other;
#elif defined(SLOPE_TARGET_NRF52840)
        const uint32_t reas = NRF_POWER->RESETREAS;
        NRF_POWER->RESETREAS = reas; // Write-1-to-clear
        if ((reas & POWER_RESETREAS_OFF_Msk) != 0u) {
            return WakeupReason::Motion;
        }
        if (reas == 0u || (reas & POWER_RESETREAS_RESETPIN_Msk) != 0u) {
            return WakeupReason::PowerOn;
        }
        return WakeupReason::Other;
#else
        return WakeupReason::PowerOn;
#endif
    }

    static const char* wakeup_reason_name(WakeupReason reason) {
        switch (reason) {
            case WakeupReason::Motion:  return "WAKE_ON_MOTION";
            case WakeupReason::PowerOn: return "POWER_ON";
            case WakeupReason::Other:   return "OTHER";
        }
        return "UNKNOWN";
    }

    /**
     * Charge la configuration persistante (côté L/R et auto-pause).
     * Sur nRF52840, utilise la Flash interne (InternalFS), totalement indépendante
     * de la Flash QSPI 2 Mo des sessions `.slp`.
     */
    PersistedConfig load_config() {
        PersistedConfig cfg{};
#if defined(SLOPE_TARGET_ESP32C3)
        if (prefs_.begin("slope", true)) {
            const uint8_t side = prefs_.getUChar("side", static_cast<uint8_t>(BootSide::Right));
            if (side <= static_cast<uint8_t>(BootSide::Unconfigured)) {
                cfg.boot_side = static_cast<BootSide>(side);
            }
            cfg.auto_pause_en = prefs_.getBool("autopause", true);
            cfg.rec_resume    = prefs_.getBool("recresume", false);
            prefs_.end();
        }
#elif defined(SLOPE_TARGET_NRF52840)
        if (ensure_internal_fs()) {
            Adafruit_LittleFS_Namespace::File f =
                InternalFS.open(kNrfCfgPath, Adafruit_LittleFS_Namespace::FILE_O_READ);
            if (f) {
                NrfConfigRecord rec{};
                if (f.read(reinterpret_cast<uint8_t*>(&rec), sizeof(rec)) == sizeof(rec) &&
                    rec.magic == kNrfCfgMagic &&
                    rec.version == kNrfCfgVersion &&
                    rec.checksum == compute_checksum(rec)) {
                    if (rec.boot_side <= static_cast<uint8_t>(BootSide::Unconfigured)) {
                        cfg.boot_side = static_cast<BootSide>(rec.boot_side);
                    }
                    cfg.auto_pause_en = (rec.auto_pause != 0u);
                    cfg.rec_resume    = (rec.rec_resume != 0u);
                }
                f.close();
            }
        }
#endif
        return cfg;
    }

    bool save_config(const PersistedConfig& cfg) {
#if defined(SLOPE_TARGET_ESP32C3)
        if (!prefs_.begin("slope", false)) {
            return false;
        }
        prefs_.putUChar("side", static_cast<uint8_t>(cfg.boot_side));
        prefs_.putBool("autopause", cfg.auto_pause_en);
        prefs_.putBool("recresume", cfg.rec_resume);
        prefs_.end();
        return true;
#elif defined(SLOPE_TARGET_NRF52840)
        if (!ensure_internal_fs()) {
            return false;
        }
        if (InternalFS.exists(kNrfCfgPath)) {
            InternalFS.remove(kNrfCfgPath);
        }
        Adafruit_LittleFS_Namespace::File f =
            InternalFS.open(kNrfCfgPath, Adafruit_LittleFS_Namespace::FILE_O_WRITE);
        if (!f) {
            return false;
        }
        NrfConfigRecord rec{};
        rec.magic      = kNrfCfgMagic;
        rec.version    = kNrfCfgVersion;
        rec.boot_side  = static_cast<uint8_t>(cfg.boot_side);
        rec.auto_pause = cfg.auto_pause_en ? 1u : 0u;
        rec.rec_resume = cfg.rec_resume ? 1u : 0u;
        rec.checksum   = compute_checksum(rec);
        const size_t n = f.write(reinterpret_cast<const uint8_t*>(&rec), sizeof(rec));
        f.close();
        return n == sizeof(rec);
#else
        (void)cfg;
        return false;
#endif
    }

    /**
     * Arme le réveil matériel sur front/niveau HAUT de `int1_pin` puis entre en veille profonde.
     * Ne retourne jamais en cas de succès (le MCU redémarre dans setup() au réveil).
     */
    bool enter_deep_sleep(int int1_pin) {
        if (!is_valid_wakeup_pin(int1_pin)) {
            return false;
        }
#if defined(SLOPE_TARGET_ESP32C3)
        const gpio_num_t gpio = static_cast<gpio_num_t>(int1_pin);
        gpio_hold_dis(gpio);
        gpio_pullup_dis(gpio);
        gpio_pulldown_en(gpio);
        const uint64_t mask = (1ULL << static_cast<uint32_t>(int1_pin));
        if (esp_sleep_enable_gpio_wakeup_on_hp_periph_powerdown(
                mask, ESP_GPIO_WAKEUP_GPIO_HIGH) != ESP_OK) {
            return false;
        }
        Serial.flush();
        delay(20);
        esp_deep_sleep_start();
        return true;
#elif defined(SLOPE_TARGET_NRF52840)
#if defined(VBAT_ENABLE)
        // Coupe le pont diviseur batterie pour éviter toute fuite en veille
        pinMode(VBAT_ENABLE, OUTPUT);
        digitalWrite(VBAT_ENABLE, HIGH);
#endif
#if defined(PIN_LSM6DS3TR_C_POWER)
        // Maintient l'alimentation du LSM6DS3TR-C interne en mode Wake-on-Motion
        pinMode(PIN_LSM6DS3TR_C_POWER, OUTPUT);
        digitalWrite(PIN_LSM6DS3TR_C_POWER, HIGH);
#endif
        nrf_gpio_cfg_sense_input(
            g_ADigitalPinMap[int1_pin],
            NRF_GPIO_PIN_PULLDOWN,
            NRF_GPIO_PIN_SENSE_HIGH);
        Serial.flush();
        delay(20);

        uint8_t sd_enabled = 0u;
        if (sd_softdevice_is_enabled(&sd_enabled) == NRF_SUCCESS && sd_enabled != 0u) {
            (void)sd_power_system_off();
        } else {
            NRF_POWER->SYSTEMOFF = 1u;
        }
        while (true) {
            __WFE();
        }
        return true;
#else
        return false;
#endif
    }

private:
#if defined(SLOPE_TARGET_ESP32C3)
    Preferences prefs_;
#elif defined(SLOPE_TARGET_NRF52840)
    static constexpr const char* kNrfCfgPath    = "/slope_cfg.bin";
    static constexpr uint32_t    kNrfCfgMagic   = 0x534C4346u; // "SLCF"
    static constexpr uint8_t     kNrfCfgVersion = 2u;

    #pragma pack(push, 1)
    struct NrfConfigRecord {
        uint32_t magic;
        uint8_t  version;
        uint8_t  boot_side;
        uint8_t  auto_pause;
        uint8_t  rec_resume;
        uint8_t  checksum;
    };
    #pragma pack(pop)

    bool internal_fs_ready_ = false;

    bool ensure_internal_fs() {
        if (!internal_fs_ready_) {
            internal_fs_ready_ = InternalFS.begin();
        }
        return internal_fs_ready_;
    }

    static uint8_t compute_checksum(const NrfConfigRecord& rec) {
        const uint8_t* raw = reinterpret_cast<const uint8_t*>(&rec);
        uint8_t sum = 0xA5u;
        for (size_t i = 0u; i < sizeof(NrfConfigRecord) - 1u; ++i) {
            sum = static_cast<uint8_t>((sum ^ raw[i]) + 0x1Du);
        }
        return sum;
    }
#endif
};

} // namespace slope
