#pragma once

#include <Arduino.h>
#include <stdint.h>

#if defined(SLOPE_TARGET_ESP32C3)
#include <driver/gpio.h>
#endif

namespace slope {

/**
 * États visuels haut contraste (lisibles avec gants et à travers la pastille ePTFE).
 */
enum class LedState : uint8_t {
    Off = 0,
    Ready,         // Vert flash court (advertising BLE / prêt)
    BleConnected,  // Bleu doux fixe (connecté BLE hors enregistrement)
    Recording,     // Rouge clignotant 4 Hz (enregistrement Flash actif en descente)
    AutoPaused,    // Ambre flash lent (auto-pause arrêt ou télésiège)
    LowBattery,    // Orange double-flash prioritaire (batterie faible < 3,55 V)
    OtaUpdating,   // Violet/cyan pulsé (mise à jour firmware BLE OTA en cours)
};

/**
 * Pilote LED RGB unifié sans allocation dynamique ni dépendance externe :
 *   - Seeed XIAO ESP32-C3 : LED WS2812B externe sur `SLOPE_PIN_RGB_LED` (défaut D2 / GPIO4)
 *     pilotée via le périphérique matériel RMT (`neopixelWrite`, zéro blocage d'IRQ).
 *   - Seeed XIAO nRF52840 Sense : LED RGB embarquée active-bas (`LED_RED`, `LED_GREEN`, `LED_BLUE`).
 */
class HalLed {
public:
    static constexpr int rgb_pin() {
#if defined(SLOPE_PIN_RGB_LED)
        return SLOPE_PIN_RGB_LED;
#elif defined(SLOPE_TARGET_ESP32C3)
        return D2; // GPIO4 sur Seeed XIAO ESP32-C3 (cf. hardware/pcb/slope_p1_esp32c3_wiring.svg)
#else
        return -1;
#endif
    }

    void begin() {
        last_r_ = 0xFFu;
        last_g_ = 0xFFu;
        last_b_ = 0xFFu;

#if defined(SLOPE_TARGET_ESP32C3)
        const int pin = rgb_pin();
        if (pin >= 0) {
            gpio_hold_dis(static_cast<gpio_num_t>(pin));
            pinMode(pin, OUTPUT);
            digitalWrite(pin, LOW);
        }
#if defined(LED_BUILTIN)
        pinMode(LED_BUILTIN, OUTPUT);
        digitalWrite(LED_BUILTIN, HIGH);
#endif
#elif defined(SLOPE_TARGET_NRF52840)
#if defined(LED_RED)
        pinMode(LED_RED, OUTPUT);
        digitalWrite(LED_RED, HIGH);
#endif
#if defined(LED_GREEN)
        pinMode(LED_GREEN, OUTPUT);
        digitalWrite(LED_GREEN, HIGH);
#endif
#if defined(LED_BLUE)
        pinMode(LED_BLUE, OUTPUT);
        digitalWrite(LED_BLUE, HIGH);
#endif
#elif defined(LED_BUILTIN)
        pinMode(LED_BUILTIN, OUTPUT);
        digitalWrite(LED_BUILTIN, HIGH);
#endif
        set_rgb(0u, 0u, 0u);
    }

    /**
     * Met à jour la LED selon l'état système courant (non bloquant, anti-spam RMT).
     */
    void update(LedState state, uint32_t now_ms) {
        uint8_t r = 0u, g = 0u, b = 0u;
        switch (state) {
            case LedState::Off:
                break;

            case LedState::LowBattery: {
                // Double-flash orange vif toutes les 2 s (prioritaire)
                const uint32_t phase = now_ms % 2000u;
                if (phase < 90u || (phase >= 210u && phase < 300u)) {
                    r = 42u;
                    g = 14u;
                    b = 0u;
                }
                break;
            }

            case LedState::Recording: {
                // Clignotement rouge rapide (4 Hz) en descente active
                if (((now_ms / 125u) % 2u) == 0u) {
                    r = 38u;
                    g = 0u;
                    b = 0u;
                }
                break;
            }

            case LedState::AutoPaused: {
                // Flash ambre/jaune doux toutes les 2 s (télésiège ou arrêt)
                if ((now_ms % 2000u) < 160u) {
                    r = 34u;
                    g = 20u;
                    b = 0u;
                }
                break;
            }

            case LedState::BleConnected: {
                // Bleu doux continu (connecté BLE hors REC)
                r = 0u;
                g = 10u;
                b = 32u;
                break;
            }

            case LedState::Ready: {
                // Flash vert court toutes les 2 s (prêt / advertising)
                if ((now_ms % 2000u) < 90u) {
                    r = 0u;
                    g = 34u;
                    b = 8u;
                }
                break;
            }

            case LedState::OtaUpdating: {
                // Alternance rapide violet / cyan (mise à jour firmware OTA BLE en cours)
                if (((now_ms / 180u) % 2u) == 0u) {
                    r = 28u;
                    g = 0u;
                    b = 40u;
                } else {
                    r = 0u;
                    g = 24u;
                    b = 36u;
                }
                break;
            }
        }
        set_rgb(r, g, b);
    }

    /**
     * Extinction propre avant Deep Sleep (maintien ligne DIN à LOW sur ESP32-C3).
     */
    void enter_sleep() {
        set_rgb(0u, 0u, 0u);
#if defined(SLOPE_TARGET_ESP32C3)
        const int pin = rgb_pin();
        if (pin >= 0) {
            delayMicroseconds(80); // Latch reset WS2812B (> 50 us)
            digitalWrite(pin, LOW);
            gpio_hold_en(static_cast<gpio_num_t>(pin));
        }
#endif
    }

private:
    void set_rgb(uint8_t r, uint8_t g, uint8_t b) {
        if (r == last_r_ && g == last_g_ && b == last_b_) {
            return;
        }
        last_r_ = r;
        last_g_ = g;
        last_b_ = b;

#if defined(SLOPE_TARGET_ESP32C3)
        const int pin = rgb_pin();
        if (pin >= 0) {
            rgbLedWrite(pin, r, g, b);
        }
#if defined(LED_BUILTIN)
        const bool any_on = (r | g | b) != 0u;
        digitalWrite(LED_BUILTIN, any_on ? LOW : HIGH);
#endif
#elif defined(SLOPE_TARGET_NRF52840)
#if defined(LED_RED)
        digitalWrite(LED_RED, (r > 0u) ? LOW : HIGH);
#endif
#if defined(LED_GREEN)
        digitalWrite(LED_GREEN, (g > 0u) ? LOW : HIGH);
#endif
#if defined(LED_BLUE)
        digitalWrite(LED_BLUE, (b > 0u) ? LOW : HIGH);
#endif
#elif defined(LED_BUILTIN)
        const bool any_on = (r | g | b) != 0u;
        digitalWrite(LED_BUILTIN, any_on ? LOW : HIGH);
#endif
    }

    uint8_t last_r_ = 0xFFu;
    uint8_t last_g_ = 0xFFu;
    uint8_t last_b_ = 0xFFu;
};

} // namespace slope
