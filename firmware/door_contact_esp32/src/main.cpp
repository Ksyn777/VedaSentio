#include <WiFi.h>
#include <time.h>
#include <Arduino.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#include "DoorSensor.h"
#include "EventPublisher.h"
#include "NetworkManager.h"
#include "secrets.h"

namespace {
portMUX_TYPE snapshot_lock = portMUX_INITIALIZER_UNLOCKED;
firmware::Snapshot latest;

firmware::Snapshot readSnapshot() {
    portENTER_CRITICAL(&snapshot_lock);
    const auto copy = latest;
    portEXIT_CRITICAL(&snapshot_lock);
    return copy;
}

// Single owner of WiFi, MQTT, TLS and NTP operations. Slow DNS/TLS/CONNACK
// cannot block the Arduino loop that polls the dry contact.
void networkTask(void*) {
    initNetwork(firmwareConfig);
    firmware::Delivery delivery;
    firmware::Retry publish_retry;
    bool state_published = false;
    uint32_t last_state_publish = 0;
    for (;;) {
        // Reset before a potentially successful reconnect in updateNetwork.
        if (!isMqttConnected()) delivery.disconnected();
        if (updateNetwork()) {
            delivery.disconnected();
            publish_retry.reset();
        }
        if (!isMqttConnected()) {
            delivery.disconnected();
            publish_retry.reset();
        } else if (publish_retry.ready(millis())) {
            bool ok = true;
            if (delivery.heartbeat_due(millis())) {
                ok = publishHeartbeat(firmwareConfig);
                if (ok) delivery.heartbeat_published(millis());
            }
            const auto snapshot = readSnapshot();
            const auto profile = firmwareConfig.profile;
            const bool alarm_input = profile == firmware::Profile::sos ||
                                     profile == firmware::Profile::flood;
            // Keep a clear at least one full second after the last state write.
            // Server rejects ambiguous equal-second timestamps; never bypass it.
            if (ok && delivery.state_due(snapshot) &&
                (!alarm_input || !state_published ||
                 firmware::elapsed(millis(), last_state_publish, 1100))) {
                ok = sendSensorEvent(firmwareConfig, snapshot.value);
                if (ok) {
                    delivery.state_published(snapshot);
                    state_published = true;
                    last_state_publish = millis();
                }
            }
            if (ok) publish_retry.reset();
            else publish_retry.failed(millis());
        }
        static uint32_t last_diag = 0;
        if (millis() - last_diag >= 5000) {
            last_diag = millis();
            Serial.printf(
                "[DIAG] WiFi=%d IP=%s NTP=%d MQTT=%d\n",
                (int)WiFi.status(),
                WiFi.localIP().toString().c_str(),
                (int)(time(nullptr) >= 1704067200),
                getMqttClient().state()
            );
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }
}
}

void setup() {
    Serial.begin(115200);
    initInput(firmwareConfig);
    if (!firmware::valid_config(firmwareConfig)) {
        Serial.println("[SYSTEM] Brak poprawnej konfiguracji lokalnej. Odczyt GPIO bez sieci.");
        return;
    }
    if (xTaskCreate(networkTask, "mqtt_tls", 8192, nullptr, 1, nullptr) != pdPASS) {
        Serial.println("[SYSTEM] Brak pamieci zadania sieciowego. Odczyt GPIO bez sieci.");
    }
}

void loop() {
    const auto sample = sampleInput();
    portENTER_CRITICAL(&snapshot_lock);
    latest = sample;
    portEXIT_CRITICAL(&snapshot_lock);
    delay(5);
}
