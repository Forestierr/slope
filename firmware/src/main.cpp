#include <Arduino.h>
#include "slope_config.h"

// Point d'entrée minimaliste Phase 1 — Seeed XIAO nRF52840 Sense
// Étapes d'implémentation P1 :
//   1. Initialiser le LSM6DS3 à 416 Hz (+/-16g, +/-2000 dps) avec FIFO matériel
//   2. Calculer le passe-bas (30 Hz -> 104 Hz) + l'énergie RMS (50-200 Hz)
//   3. Écrire les pages de 256 octets (SlopeFlashBlock) dans la QSPI Flash 2 Mo
//   4. Diffuser les paquets SlopeLivePacket via Bluefruit BLE GATT

void setup() {
    Serial.begin(115200);
    pinMode(LED_BUILTIN, OUTPUT);
    digitalWrite(LED_BUILTIN, HIGH); // LED active à l'état bas sur XIAO

    // Attente non bloquante pour usage autonome sur batterie
    const uint32_t start_ms = millis();
    while (!Serial && (millis() - start_ms < 1500)) {
        delay(10);
    }

    Serial.println("========================================");
    Serial.println(" Slope Firmware P1 — Booting");
    Serial.printf(" IMU Target ODR : %u Hz -> Stream %u Hz\n",
                  slope::kImuInternalOdrHz,
                  slope::kStreamOdrHz);
    Serial.printf(" Flash Block    : %u bytes\n",
                  static_cast<unsigned>(sizeof(slope::SlopeFlashBlock)));
    Serial.println("========================================");
}

void loop() {
    // Heartbeat de veille P1 (flash court toutes les 2 s)
    digitalWrite(LED_BUILTIN, LOW);
    delay(20);
    digitalWrite(LED_BUILTIN, HIGH);
    delay(1980);
}
