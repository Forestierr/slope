#pragma once

#include <Arduino.h>
#include <string.h>

#include "slope_config.h"

#if defined(SLOPE_TARGET_ESP32C3)
#include <BLE.h>
#include <esp_timer.h>
#elif defined(SLOPE_TARGET_NRF52840)
#include <bluefruit.h>
#endif

namespace slope {

using ConfigCommandHandler = void (*)(ConfigOpcode opcode);
using DumpRequestHandler   = void (*)(uint32_t start_block, uint32_t block_count);

/**
 * Serveur GATT BLE 5.0 unifié implémentant docs/protocol-ble.md :
 *   - Pile BLE native (<BLE.h> / NimBLE core) d'Arduino-ESP32 4.x sur Seeed XIAO ESP32C3
 *   - Bluefruit SoftDevice sur Seeed XIAO nRF52840 Sense
 */
class HalBle {
public:
    bool begin(BootSide side,
               ConfigCommandHandler cmd_handler,
               DumpRequestHandler dump_handler = nullptr) {
        cmd_handler_  = cmd_handler;
        dump_handler_ = dump_handler;
        const char* dev_name = (side == BootSide::Left)  ? "SLOPE-L"
                             : (side == BootSide::Right) ? "SLOPE-R"
                                                         : "SLOPE-U";

#if defined(SLOPE_TARGET_ESP32C3)
        if (!BLE.begin(dev_name)) {
            return false;
        }
        BLE.setMTU(247);
        BLE.setPower(6); // +6 dBm pour traverser la combinaison de ski

        server_ = BLE.createServer();
        if (!server_) {
            return false;
        }

        server_.onConnect([this](BLEServer /*srv*/, const BLEConnInfo& /*conn*/) {
            connected_ = true;
        });
        server_.onDisconnect([this](BLEServer srv, const BLEConnInfo& /*conn*/, uint8_t /*reason*/) {
            connected_ = false;
            srv.startAdvertising();
        });

        BLEService svc = server_.createService(BLEUUID(kUuidSlopeService));
        if (!svc) {
            return false;
        }

        chr_config_ = svc.createCharacteristic(
            BLEUUID(kUuidCharConfig),
            BLEProperty::Read | BLEProperty::Write,
            BLEPermission::ReadWriteOpen);
        chr_config_.onWrite([this](BLECharacteristic c, const BLEConnInfo& /*conn*/) {
            size_t len = 0;
            const uint8_t* data = c.getValue(&len);
            if (data != nullptr && len >= 1u && cmd_handler_ != nullptr) {
                cmd_handler_(static_cast<ConfigOpcode>(data[0]));
            }
        });

        chr_live_ = svc.createCharacteristic(
            BLEUUID(kUuidCharLiveData),
            BLEProperty::Read | BLEProperty::Notify,
            BLEPermission::ReadOpen);

        chr_sync_ = svc.createCharacteristic(
            BLEUUID(kUuidCharSync),
            BLEProperty::WriteNR | BLEProperty::Write | BLEProperty::Notify,
            BLEPermission::WriteOpen);
        chr_sync_.onWrite([](BLECharacteristic c, const BLEConnInfo& /*conn*/) {
            const uint64_t t2_us = static_cast<uint64_t>(esp_timer_get_time());
            size_t len = 0;
            const uint8_t* data = c.getValue(&len);
            if (data != nullptr && len >= sizeof(uint64_t)) {
                SlopeSyncFrame reply{};
                memcpy(&reply.t1_phone_us, data, sizeof(uint64_t));
                reply.t2_sensor_us = t2_us;
                c.setValue(reply);
                c.notify();
            }
        });

        chr_dump_ = svc.createCharacteristic(
            BLEUUID(kUuidCharFlashDump),
            BLEProperty::Write | BLEProperty::Notify,
            BLEPermission::WriteOpen);
        chr_dump_.onWrite([this](BLECharacteristic c, const BLEConnInfo& /*conn*/) {
            size_t len = 0;
            const uint8_t* data = c.getValue(&len);
            if (data != nullptr && dump_handler_ != nullptr) {
                uint32_t start_blk = 0u;
                uint32_t blk_count = 0u;
                if (len >= sizeof(SlopeDumpRequest)) {
                    SlopeDumpRequest req{};
                    memcpy(&req, data, sizeof(req));
                    start_blk = req.start_block;
                    blk_count = req.block_count;
                } else if (len >= sizeof(uint32_t)) {
                    memcpy(&start_blk, data, sizeof(uint32_t));
                }
                dump_handler_(start_blk, blk_count);
            }
        });

        chr_status_ = svc.createCharacteristic(
            BLEUUID(kUuidCharStatus),
            BLEProperty::Read | BLEProperty::Notify,
            BLEPermission::ReadOpen);

        if (!server_.start()) {
            return false;
        }

        BLEAdvertising adv = BLE.getAdvertising();
        adv.addServiceUUID(BLEUUID(kUuidSlopeService));
        return static_cast<bool>(adv.start());

#elif defined(SLOPE_TARGET_NRF52840)
        Bluefruit.configPrphBandwidth(BANDWIDTH_MAX);
        Bluefruit.begin();
        Bluefruit.setTxPower(4); // +4 dBm
        Bluefruit.setName(dev_name);

        svc_.begin();

        chr_config_.setProperties(CHR_PROPS_READ | CHR_PROPS_WRITE);
        chr_config_.setPermission(SECMODE_OPEN, SECMODE_OPEN);
        chr_config_.setMaxLen(8);
        chr_config_.begin();

        chr_live_.setProperties(CHR_PROPS_NOTIFY);
        chr_live_.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
        chr_live_.setFixedLen(sizeof(SlopeLivePacket));
        chr_live_.begin();

        chr_sync_.setProperties(CHR_PROPS_WRITE_WO_RESP | CHR_PROPS_WRITE | CHR_PROPS_NOTIFY);
        chr_sync_.setPermission(SECMODE_OPEN, SECMODE_OPEN);
        chr_sync_.setFixedLen(sizeof(SlopeSyncFrame));
        chr_sync_.begin();

        chr_status_.setProperties(CHR_PROPS_READ | CHR_PROPS_NOTIFY);
        chr_status_.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
        chr_status_.setFixedLen(sizeof(SlopeStatusPayload));
        chr_status_.begin();

        Bluefruit.Advertising.addFlags(BLE_GAP_ADV_FLAGS_LE_ONLY_GENERAL_DISC_MODE);
        Bluefruit.Advertising.addTxPower();
        Bluefruit.Advertising.addService(svc_);
        Bluefruit.ScanResponse.addName();
        Bluefruit.Advertising.restartOnDisconnect(true);
        Bluefruit.Advertising.setInterval(160, 800);
        Bluefruit.Advertising.start(0);
        return true;
#else
        (void)dev_name;
        return false;
#endif
    }

    bool is_connected() const {
#if defined(SLOPE_TARGET_ESP32C3)
        return connected_;
#elif defined(SLOPE_TARGET_NRF52840)
        return Bluefruit.connected();
#else
        return false;
#endif
    }

    void notify_live_packet(const SlopeLivePacket& pkt) {
        if (!is_connected()) return;
#if defined(SLOPE_TARGET_ESP32C3)
        if (chr_live_ && chr_live_.getSubscribedCount() > 0) {
            chr_live_.notify(reinterpret_cast<const uint8_t*>(&pkt), sizeof(pkt));
        }
#elif defined(SLOPE_TARGET_NRF52840)
        if (chr_live_.notifyEnabled()) {
            chr_live_.notify(&pkt, sizeof(pkt));
        }
#endif
    }

    void notify_dump_chunk(const SlopeDumpChunk& chunk) {
        if (!is_connected()) return;
#if defined(SLOPE_TARGET_ESP32C3)
        if (chr_dump_ && chr_dump_.getSubscribedCount() > 0) {
            chr_dump_.notify(reinterpret_cast<const uint8_t*>(&chunk), sizeof(chunk));
        }
#else
        (void)chunk;
#endif
    }

    void notify_dump_eof() {
        if (!is_connected()) return;
#if defined(SLOPE_TARGET_ESP32C3)
        if (chr_dump_ && chr_dump_.getSubscribedCount() > 0) {
            const uint8_t eof[6] = {0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0x00u};
            chr_dump_.notify(eof, sizeof(eof));
        }
#endif
    }

    void update_status(const SlopeStatusPayload& st) {
#if defined(SLOPE_TARGET_ESP32C3)
        if (chr_status_) {
            chr_status_.setValue(st);
            if (is_connected() && chr_status_.getSubscribedCount() > 0) {
                chr_status_.notify();
            }
        }
#elif defined(SLOPE_TARGET_NRF52840)
        chr_status_.write(&st, sizeof(st));
        if (is_connected() && chr_status_.notifyEnabled()) {
            chr_status_.notify(&st, sizeof(st));
        }
#endif
    }

private:
    ConfigCommandHandler cmd_handler_  = nullptr;
    DumpRequestHandler   dump_handler_ = nullptr;

#if defined(SLOPE_TARGET_ESP32C3)
    BLEServer         server_;
    BLECharacteristic chr_config_;
    BLECharacteristic chr_live_;
    BLECharacteristic chr_sync_;
    BLECharacteristic chr_dump_;
    BLECharacteristic chr_status_;
    bool              connected_ = false;

#elif defined(SLOPE_TARGET_NRF52840)
    BLEService        svc_{kUuidSlopeService};
    BLECharacteristic chr_config_{kUuidCharConfig};
    BLECharacteristic chr_live_{kUuidCharLiveData};
    BLECharacteristic chr_sync_{kUuidCharSync};
    BLECharacteristic chr_status_{kUuidCharStatus};
#endif
};

} // namespace slope
