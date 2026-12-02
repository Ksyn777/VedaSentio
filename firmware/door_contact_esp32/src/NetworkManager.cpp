#include "NetworkManager.h"
#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <esp_random.h>
#include "TimeService.h"

namespace {
WiFiClientSecure tls;
PubSubClient mqtt(tls);
const firmware::Config* cfg = nullptr;
firmware::Retry wifi_retry, mqtt_retry;
bool wifi_started = false;
uint32_t wifi_started_at = 0;
bool wifi_was_connected = false;
}

void initNetwork(const firmware::Config& config) {
    cfg = &config;
    WiFi.persistent(false);
    WiFi.onEvent([](WiFiEvent_t event, WiFiEventInfo_t info) {
        Serial.printf("[WIFI_REASON] %d\n",
            (int)info.wifi_sta_disconnected.reason);
    }, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);

    WiFi.mode(WIFI_STA);
    WiFi.setAutoReconnect(false);
    tls.setCACert(config.ca_pem);
    tls.setHandshakeTimeout(5);
    mqtt.setServer(config.broker_host, config.broker_port);
    mqtt.setSocketTimeout(3);
    mqtt.setKeepAlive(20);
    // 2 x 64-byte identifiers plus JSON and MQTT framing.
    if (!mqtt.setBufferSize(512)) {
        cfg = nullptr;
        Serial.println("[MQTT] Brak pamieci bufora. Siec wstrzymana.");
    }
}

bool isWifiConnected() { return WiFi.status() == WL_CONNECTED; }
bool isMqttConnected() { return isWifiConnected() && mqtt.connected(); }
PubSubClient& getMqttClient() { return mqtt; }

bool updateNetwork() {
    if (!cfg) return false;
    const uint32_t now = millis();
    if (!isWifiConnected()) {
        if (wifi_was_connected) {
            tls.stop();
            wifi_was_connected = false;
            wifi_started = false;
            wifi_retry.reset();
            mqtt_retry.reset();
        }
        if (wifi_started) {
            if (firmware::elapsed(now, wifi_started_at, 15000)) {
                WiFi.disconnect(false, false);
                wifi_started = false;
                wifi_retry.failed(now, esp_random());
            }
        } else if (wifi_retry.ready(now)) {
            WiFi.begin(cfg->wifi_ssid, cfg->wifi_password);
            wifi_started = true;
            wifi_started_at = millis();
        }
        return false;
    }
    if (!wifi_was_connected) {
        wifi_was_connected = true;
        wifi_started = false;
        wifi_retry.reset();
        mqtt_retry.reset();
    }

    updateTimeSynchronization();
    if (!isTimeSynchronized()) {
        if (mqtt.connected()) tls.stop();
        return false;
    }

    if (mqtt.connected() && mqtt.loop()) return false;
    if (!mqtt_retry.ready(millis())) return false;
    tls.stop();
    // TLS CA/name verification is mandatory. No setInsecure or plaintext fallback.
    if (mqtt.connect(cfg->mqtt_user, cfg->mqtt_user, cfg->mqtt_password)) {
        mqtt_retry.reset();
        Serial.println("[MQTT] Polaczenie TLS zestawione.");
        return true;
    } else {
        tls.stop();
        mqtt_retry.failed(millis(), esp_random());
        Serial.println("[MQTT] Nie udalo sie polaczyc; ponowienie.");
        return false;
    }
}
