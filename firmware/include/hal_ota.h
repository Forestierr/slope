#pragma once

#include <Arduino.h>
#include <stdint.h>
#include <string.h>

#include "slope_config.h"

#if defined(SLOPE_TARGET_ESP32C3)
#include <esp_ota_ops.h>
#include <esp_partition.h>
#include <esp_system.h>
#include <freertos/FreeRTOS.h>
#include <freertos/portmacro.h>
#if __has_include(<mbedtls/build_info.h>)
#include <mbedtls/build_info.h>
#endif
#if defined(MBEDTLS_VERSION_MAJOR) && (MBEDTLS_VERSION_MAJOR >= 4)
#include <psa/crypto.h>
#define SLOPE_USE_PSA_SHA256 1
#else
#include <mbedtls/sha256.h>
#define SLOPE_USE_PSA_SHA256 0
#endif
#endif

namespace slope {

using OtaAckCallback = void (*)(const SlopeOtaAck& ack);

/**
 * Gestionnaire OTA firmware BLE-only (sans Wi-Fi, zéro allocation dynamique) :
 *   - Cible Seeed XIAO ESP32-C3 : écriture dual-slot (`app0`/`app1`) via `esp_ota_ops`,
 *     effacement incrémental par secteur (`OTA_WITH_SEQUENTIAL_WRITES`), tampon RAM
 *     statique de 4 Ko, vérification SHA-256 complète (`mbedtls_sha256`) et validation
 *     anti-rollback matériel (`esp_ota_mark_app_valid_cancel_rollback()`).
 *   - Cible Seeed XIAO nRF52840 Sense : répond `ErrUnsupported` (DFU natif prévu en V1).
 *
 * Modèle de concurrence :
 *   - `on_control_write()` et `on_data_write()` sont appelés depuis la tâche BLE (NimBLE).
 *     Ils ne font AUCUN accès Flash : ils copient uniquement dans des buffers statiques
 *     protégés par section critique.
 *   - `poll()` s'exécute exclusivement sur `loop()` : réalise les appels `esp_ota_*`,
 *     envoie les notifications `SlopeOtaAck` et déclenche le redémarrage différé.
 */
class HalOta {
public:
    void begin(OtaAckCallback ack_cb) {
        ack_cb_ = ack_cb;
        boot_ms_ = millis();
        pending_verify_ = false;
        confirmed_valid_ = false;

#if defined(SLOPE_TARGET_ESP32C3)
        const esp_partition_t* running = esp_ota_get_running_partition();
        if (running != nullptr) {
            esp_ota_img_states_t ota_state = ESP_OTA_IMG_UNDEFINED;
            if (esp_ota_get_state_partition(running, &ota_state) == ESP_OK &&
                ota_state == ESP_OTA_IMG_PENDING_VERIFY) {
                pending_verify_ = true;
            }
        }
#endif
    }

    bool is_active() const { return active_; }
    bool is_reboot_pending() const { return reboot_pending_; }
    bool is_pending_verify() const { return pending_verify_ && !confirmed_valid_; }
    uint32_t bytes_written() const { return flashed_offset_; }
    uint32_t total_size() const { return total_size_; }

    const char* running_partition_label() const {
#if defined(SLOPE_TARGET_ESP32C3)
        const esp_partition_t* running = esp_ota_get_running_partition();
        return (running != nullptr) ? running->label : "unknown";
#else
        return "native";
#endif
    }

    /**
     * Valide définitivement la nouvelle partition après un démarrage sain
     * (annule le rollback automatique matériel du bootloader ESP-IDF).
     */
    void service_rollback_confirmation(uint32_t now_ms, bool ble_ready) {
#if defined(SLOPE_TARGET_ESP32C3)
        if (!pending_verify_ || confirmed_valid_ || !ble_ready) {
            return;
        }
        if (now_ms - boot_ms_ >= kOtaRollbackConfirmMs) {
            if (esp_ota_mark_app_valid_cancel_rollback() == ESP_OK) {
                confirmed_valid_ = true;
                Serial.printf("[OTA] Partition %s confirmee valide (rollback annule)\n",
                              running_partition_label());
            }
        }
#else
        (void)now_ms;
        (void)ble_ready;
#endif
    }

    /**
     * Callback léger appelé depuis la tâche BLE sur écriture `OtaControl` (`534c0007-...`).
     */
    void on_control_write(const uint8_t* data, size_t len) {
        if (data == nullptr || len < 1u) {
            return;
        }
        lock();
        const auto op = static_cast<OtaOpcode>(data[0]);
        if (op == OtaOpcode::Start && len >= sizeof(SlopeOtaStartReq)) {
            memcpy(&pending_start_, data, sizeof(SlopeOtaStartReq));
            has_pending_start_ = true;
        } else if (op == OtaOpcode::Commit) {
            has_pending_commit_ = true;
        } else if (op == OtaOpcode::Abort) {
            has_pending_abort_ = true;
        }
        unlock();
    }

    /**
     * Callback léger appelé depuis la tâche BLE sur écriture `OtaData` (`534c0008-...`).
     * Format : [uint32_t offset (LE), uint8_t payload[1..240]].
     */
    void on_data_write(const uint8_t* data, size_t len) {
        if (data == nullptr || len <= sizeof(uint32_t)) {
            return;
        }
        uint32_t offset = 0u;
        memcpy(&offset, data, sizeof(uint32_t));
        const uint8_t* payload = data + sizeof(uint32_t);
        const size_t   plen    = len - sizeof(uint32_t);
        if (plen == 0u || plen > kOtaMaxPayloadBytes) {
            return;
        }

        const uint32_t now_ms = millis();
        lock();
        if (!active_ || flush_requested_ || reboot_pending_) {
            unlock();
            return;
        }

        last_rx_ms_ = now_ms;

        // Si on attend déjà la fin d'une rafale suite à un trou, on ignore le reste
        // de la rafale jusqu'au silence de 30 ms afin d'émettre un unique ACK_WINDOW propre.
        if (resync_pending_) {
            unlock();
            return;
        }

        if (offset == expected_offset_) {
            if ((buf_len_ + plen) <= kOtaWindowBufferBytes &&
                (expected_offset_ + plen) <= total_size_) {
                memcpy(window_buf_ + buf_len_, payload, plen);
                buf_len_ += static_cast<uint16_t>(plen);
                expected_offset_ += static_cast<uint32_t>(plen);
                if (buf_len_ >= window_bytes_ || expected_offset_ == total_size_) {
                    flush_requested_ = true;
                }
            } else {
                // Buffer plein de manière inattendue : flush immédiat avant resync
                flush_requested_ = true;
            }
        } else if (offset > expected_offset_) {
            // Paquet perdu au milieu de la fenêtre : attend la fin de la rafale (30 ms)
            // puis flushe le préfixe contigu déjà reçu et demande la reprise à expected_offset_.
            resync_pending_ = true;
        } else if (buf_len_ == 0u) {
            // Fenêtre déjà flashée réémise suite à une perte d'ACK_WINDOW :
            // ré-émettra ACK_WINDOW(flashed_offset_) après 30 ms de silence.
            resync_pending_ = true;
        }
        // offset < expected_offset_ avec buf_len_ > 0 : doublon tardif, ignoré.
        unlock();
    }

    /**
     * Annulation forcée (ex. perte de connexion BLE ou timeout inactivité).
     */
    void abort(bool send_ack = false) {
        lock();
        const bool was_active = active_;
        active_               = false;
        flush_requested_      = false;
        resync_pending_       = false;
        buf_len_              = 0u;
        expected_offset_      = 0u;
        flashed_offset_       = 0u;
        total_size_           = 0u;
        has_pending_commit_   = false;
        has_pending_abort_    = false;
        unlock();

#if defined(SLOPE_TARGET_ESP32C3)
        if (ota_handle_ != 0u) {
            (void)esp_ota_abort(ota_handle_);
            ota_handle_ = 0u;
        }
        sha_free();
        update_part_ = nullptr;
#endif
        if (was_active) {
            Serial.println("[OTA] Session annulee — reprise mode normal");
        }
        if (send_ack) {
            emit_ack(OtaStatus::Aborted, 0u);
        }
    }

    /**
     * Machine à états exécutée exclusivement dans `loop()` (accès Flash sûrs).
     */
    void poll(uint32_t now_ms, bool ble_connected, bool is_recording, uint16_t batt_mv) {
        // 1. Redémarrage différé après un COMMIT validé
        if (reboot_pending_) {
            if (now_ms - reboot_at_ms_ >= 250u) {
                Serial.println("[OTA] Redemarrage sur nouvelle partition...");
                Serial.flush();
#if defined(SLOPE_TARGET_ESP32C3)
                esp_restart();
#endif
            }
            return;
        }

        // 2. Annulation automatique si le BLE décroche en plein transfert
        if (active_ && !ble_connected) {
            Serial.println("[OTA] Deconnexion BLE pendant transfert -> abandon propre");
            abort(false);
            return;
        }

        // 3. Extraction des commandes BLE en attente sous verrou
        bool             do_abort  = false;
        bool             do_start  = false;
        bool             do_commit = false;
        SlopeOtaStartReq start_req{};

        lock();
        if (has_pending_abort_) {
            has_pending_abort_ = false;
            do_abort           = true;
        }
        if (has_pending_start_) {
            has_pending_start_ = false;
            start_req          = pending_start_;
            do_start           = true;
        }
        if (has_pending_commit_) {
            has_pending_commit_ = false;
            do_commit           = true;
        }
        unlock();

        if (do_abort) {
            abort(true);
            return;
        }

        if (do_start) {
            handle_start(start_req, now_ms, is_recording, batt_mv);
            return;
        }

        if (!active_) {
            if (do_commit) {
                emit_ack(OtaStatus::ErrNotActive, 0u);
            }
            return;
        }

        // 4. Vérification si une fenêtre doit être écrite en Flash (complète, resync ou timeout partiel)
        bool should_flush = false;
        lock();
        const uint32_t check_ms   = millis();
        const uint32_t quiet_ms   = elapsed_ms(check_ms, last_rx_ms_);
        if (flush_requested_) {
            should_flush = true;
        } else if (resync_pending_ && (quiet_ms >= kOtaResyncQuietMs)) {
            flush_requested_ = true;
            should_flush     = true;
        } else if (buf_len_ > 0u && (quiet_ms >= kOtaPartialFlushMs)) {
            flush_requested_ = true;
            should_flush     = true;
        }
        unlock();

        if (should_flush) {
            if (!flush_window_to_flash(millis())) {
                return;
            }
        }

        // 5. Validation finale + bascule partition sur COMMIT
        if (do_commit) {
            handle_commit(millis());
            return;
        }

        // 6. Timeout d'inactivité (20 s sans paquet) -> libère le capteur proprement.
        //    Lecture fraîche de millis() + last_rx_ms_ sous verrou pour éviter tout
        //    underflow uint32_t quand on_data_write() (tâche NimBLE) met à jour last_rx_ms_
        //    après l'entrée dans poll() ou pendant flush_window_to_flash().
        lock();
        const uint32_t idle_ms = elapsed_ms(millis(), last_rx_ms_);
        unlock();
        if (idle_ms >= kOtaIdleTimeoutMs) {
            Serial.println("[OTA] Timeout inactivite 20 s -> abandon propre");
            abort(true);
        }
    }

private:
    static inline uint32_t elapsed_ms(uint32_t now_ms, uint32_t since_ms) {
        const int32_t diff = static_cast<int32_t>(now_ms - since_ms);
        return (diff > 0) ? static_cast<uint32_t>(diff) : 0u;
    }
    void lock() {
#if defined(SLOPE_TARGET_ESP32C3)
        portENTER_CRITICAL(&mux_);
#else
        noInterrupts();
#endif
    }

    void unlock() {
#if defined(SLOPE_TARGET_ESP32C3)
        portEXIT_CRITICAL(&mux_);
#else
        interrupts();
#endif
    }

    void emit_ack(OtaStatus status, uint32_t next_offset) {
        if (ack_cb_ == nullptr) {
            return;
        }
        SlopeOtaAck ack{};
        ack.status      = static_cast<uint8_t>(status);
        ack.reserved    = 0u;
        ack.max_chunk   = kOtaMaxPayloadBytes;
        ack.next_offset = next_offset;
        ack_cb_(ack);
    }

    void handle_start(const SlopeOtaStartReq& req,
                      uint32_t now_ms,
                      bool is_recording,
                      uint16_t batt_mv) {
#if !defined(SLOPE_TARGET_ESP32C3)
        (void)req;
        (void)now_ms;
        (void)is_recording;
        (void)batt_mv;
        emit_ack(OtaStatus::ErrUnsupported, 0u);
        return;
#else
        if (is_recording) {
            Serial.println("[OTA] Refus START : enregistrement .slp actif");
            emit_ack(OtaStatus::ErrRecording, 0u);
            return;
        }
        if (batt_mv > 0u && batt_mv < kOtaMinBatteryMv) {
            Serial.printf("[OTA] Refus START : batterie faible (%u mV < %u mV)\n",
                          static_cast<unsigned>(batt_mv),
                          static_cast<unsigned>(kOtaMinBatteryMv));
            emit_ack(OtaStatus::ErrLowBattery, 0u);
            return;
        }
        if (req.total_size == 0u) {
            emit_ack(OtaStatus::ErrTooLarge, 0u);
            return;
        }

        // Nettoie toute session OTA précédente éventuellement restée ouverte
        if (active_ || ota_handle_ != 0u) {
            abort(false);
        }

        update_part_ = esp_ota_get_next_update_partition(nullptr);
        if (update_part_ == nullptr || req.total_size > update_part_->size) {
            Serial.printf("[OTA] Refus START : taille %lu o > partition (%lu o)\n",
                          static_cast<unsigned long>(req.total_size),
                          static_cast<unsigned long>(update_part_ ? update_part_->size : 0u));
            update_part_ = nullptr;
            emit_ack(OtaStatus::ErrTooLarge, 0u);
            return;
        }

#if defined(OTA_WITH_SEQUENTIAL_WRITES)
        const esp_err_t err = esp_ota_begin(update_part_, OTA_WITH_SEQUENTIAL_WRITES, &ota_handle_);
#else
        const esp_err_t err = esp_ota_begin(update_part_, req.total_size, &ota_handle_);
#endif
        if (err != ESP_OK) {
            Serial.printf("[OTA] esp_ota_begin echoue (err=0x%x)\n", static_cast<unsigned>(err));
            ota_handle_  = 0u;
            update_part_ = nullptr;
            emit_ack(OtaStatus::ErrFlashWrite, 0u);
            return;
        }

        if (!sha_begin()) {
            (void)esp_ota_abort(ota_handle_);
            ota_handle_  = 0u;
            update_part_ = nullptr;
            emit_ack(OtaStatus::ErrFlashWrite, 0u);
            return;
        }

        uint16_t win = (req.window_bytes == 0u) ? kOtaDefaultWindowBytes : req.window_bytes;
        if (win < kOtaMaxPayloadBytes) {
            win = kOtaMaxPayloadBytes;
        }
        if (win > kOtaWindowBufferBytes) {
            win = kOtaWindowBufferBytes;
        }

        lock();
        total_size_      = req.total_size;
        window_bytes_    = win;
        memcpy(expected_sha256_, req.sha256, sizeof(expected_sha256_));
        expected_offset_ = 0u;
        flashed_offset_  = 0u;
        buf_len_         = 0u;
        flush_requested_ = false;
        resync_pending_  = false;
        last_rx_ms_      = now_ms;
        active_          = true;
        unlock();

        Serial.printf("[OTA] Demarrage -> partition '%s' (%lu o, fenetre=%u o)\n",
                      update_part_->label,
                      static_cast<unsigned long>(total_size_),
                      static_cast<unsigned>(window_bytes_));
        emit_ack(OtaStatus::OkReady, 0u);
#endif
    }

    bool flush_window_to_flash(uint32_t now_ms) {
#if !defined(SLOPE_TARGET_ESP32C3)
        (void)now_ms;
        return false;
#else
        // Note : tant que `flush_requested_ == true`, `on_data_write()` n'accède pas à `window_buf_`.
        const uint16_t to_write = buf_len_;
        if (to_write > 0u) {
            const esp_err_t err = esp_ota_write(ota_handle_, window_buf_, to_write);
            if (err != ESP_OK) {
                Serial.printf("[OTA] esp_ota_write echoue @ %lu (err=0x%x)\n",
                              static_cast<unsigned long>(flashed_offset_),
                              static_cast<unsigned>(err));
                abort(false);
                emit_ack(OtaStatus::ErrFlashWrite, flashed_offset_);
                return false;
            }
            if (!sha_update(window_buf_, to_write)) {
                abort(false);
                emit_ack(OtaStatus::ErrFlashWrite, flashed_offset_);
                return false;
            }
            flashed_offset_ += to_write;
        }

        lock();
        buf_len_         = 0u;
        flush_requested_ = false;
        resync_pending_  = false;
        expected_offset_ = flashed_offset_;
        last_rx_ms_      = millis();
        unlock();

        emit_ack(OtaStatus::AckWindow, flashed_offset_);
        return true;
#endif
    }

    void handle_commit(uint32_t now_ms) {
#if !defined(SLOPE_TARGET_ESP32C3)
        (void)now_ms;
        emit_ack(OtaStatus::ErrUnsupported, 0u);
        return;
#else
        // Flush un éventuel reliquat présent dans le tampon avant validation
        if (buf_len_ > 0u) {
            lock();
            flush_requested_ = true;
            unlock();
            if (!flush_window_to_flash(now_ms)) {
                return;
            }
        }

        if (flashed_offset_ != total_size_) {
            Serial.printf("[OTA] Refus COMMIT : incomplet (%lu / %lu o)\n",
                          static_cast<unsigned long>(flashed_offset_),
                          static_cast<unsigned long>(total_size_));
            emit_ack(OtaStatus::ErrNotActive, flashed_offset_);
            return;
        }

        uint8_t computed_sha[32]{};
        const bool sha_ok = sha_finish(computed_sha);

        if (!sha_ok || memcmp(computed_sha, expected_sha256_, sizeof(computed_sha)) != 0) {
            Serial.println("[OTA] Echec COMMIT : SHA-256 invalide -> rejet anti-brick !");
            abort(false);
            emit_ack(OtaStatus::ErrSha256Mismatch, flashed_offset_);
            return;
        }

        const esp_err_t end_err = esp_ota_end(ota_handle_);
        ota_handle_             = 0u;
        if (end_err != ESP_OK) {
            Serial.printf("[OTA] esp_ota_end echoue (err=0x%x)\n",
                          static_cast<unsigned>(end_err));
            abort(false);
            emit_ack(OtaStatus::ErrInvalidImage, flashed_offset_);
            return;
        }

        const esp_err_t boot_err = esp_ota_set_boot_partition(update_part_);
        if (boot_err != ESP_OK) {
            Serial.printf("[OTA] esp_ota_set_boot_partition echoue (err=0x%x)\n",
                          static_cast<unsigned>(boot_err));
            abort(false);
            emit_ack(OtaStatus::ErrFlashWrite, flashed_offset_);
            return;
        }

        lock();
        active_ = false;
        unlock();
        reboot_pending_ = true;
        reboot_at_ms_   = now_ms;

        Serial.printf("[OTA] SHA-256 OK ! Partition boot = '%s' (%lu o) -> reboot dans 250 ms\n",
                      update_part_->label,
                      static_cast<unsigned long>(flashed_offset_));
        emit_ack(OtaStatus::CommitOkRebooting, flashed_offset_);
#endif
    }

#if defined(SLOPE_TARGET_ESP32C3)
    bool sha_begin() {
        sha_free();
#if SLOPE_USE_PSA_SHA256
        if (psa_crypto_init() != PSA_SUCCESS) {
            return false;
        }
        sha_op_ = psa_hash_operation_init();
        if (psa_hash_setup(&sha_op_, PSA_ALG_SHA_256) != PSA_SUCCESS) {
            psa_hash_abort(&sha_op_);
            sha_op_ = psa_hash_operation_init();
            return false;
        }
        sha_initialized_ = true;
        return true;
#else
        mbedtls_sha256_init(&sha_ctx_);
        (void)mbedtls_sha256_starts(&sha_ctx_, 0);
        sha_initialized_ = true;
        return true;
#endif
    }

    bool sha_update(const uint8_t* data, size_t len) {
        if (!sha_initialized_ || len == 0u) {
            return sha_initialized_;
        }
#if SLOPE_USE_PSA_SHA256
        return psa_hash_update(&sha_op_, data, len) == PSA_SUCCESS;
#else
        (void)mbedtls_sha256_update(&sha_ctx_, data, len);
        return true;
#endif
    }

    bool sha_finish(uint8_t out_sha256[32]) {
        if (!sha_initialized_) {
            return false;
        }
#if SLOPE_USE_PSA_SHA256
        size_t out_len = 0u;
        const psa_status_t st = psa_hash_finish(&sha_op_, out_sha256, 32u, &out_len);
        sha_op_ = psa_hash_operation_init();
        sha_initialized_ = false;
        return (st == PSA_SUCCESS) && (out_len == 32u);
#else
        (void)mbedtls_sha256_finish(&sha_ctx_, out_sha256);
        mbedtls_sha256_free(&sha_ctx_);
        sha_initialized_ = false;
        return true;
#endif
    }

    void sha_free() {
        if (!sha_initialized_) {
            return;
        }
#if SLOPE_USE_PSA_SHA256
        (void)psa_hash_abort(&sha_op_);
        sha_op_ = psa_hash_operation_init();
#else
        mbedtls_sha256_free(&sha_ctx_);
#endif
        sha_initialized_ = false;
    }
#endif

    OtaAckCallback ack_cb_ = nullptr;

    // État anti-rollback
    uint32_t boot_ms_         = 0u;
    bool     pending_verify_  = false;
    bool     confirmed_valid_ = false;

    // État transfert OTA (tampon statique 4 Ko : zéro allocation dynamique)
    uint8_t  window_buf_[kOtaWindowBufferBytes]{};
    uint8_t  expected_sha256_[32]{};
    uint32_t total_size_      = 0u;
    uint16_t window_bytes_    = kOtaDefaultWindowBytes;
    uint16_t buf_len_         = 0u;
    uint32_t expected_offset_ = 0u;
    uint32_t flashed_offset_  = 0u;
    uint32_t last_rx_ms_      = 0u;

    volatile bool active_             = false;
    volatile bool flush_requested_    = false;
    volatile bool resync_pending_     = false;
    volatile bool has_pending_start_  = false;
    volatile bool has_pending_commit_ = false;
    volatile bool has_pending_abort_  = false;
    SlopeOtaStartReq pending_start_{};

    bool     reboot_pending_ = false;
    uint32_t reboot_at_ms_   = 0u;

#if defined(SLOPE_TARGET_ESP32C3)
    portMUX_TYPE           mux_             = portMUX_INITIALIZER_UNLOCKED;
    const esp_partition_t* update_part_     = nullptr;
    esp_ota_handle_t       ota_handle_      = 0u;
#if SLOPE_USE_PSA_SHA256
    psa_hash_operation_t   sha_op_          = PSA_HASH_OPERATION_INIT;
#else
    mbedtls_sha256_context sha_ctx_{};
#endif
    bool                   sha_initialized_ = false;
#endif
};

} // namespace slope
