#include "EventPublisher.h"
#include <Arduino.h>
#include "NetworkManager.h"
#include "TimeService.h"

namespace {
bool publishEvent(const firmware::Config& config, const char* type, bool value) {
    if (!isMqttConnected()) return false;
    char timestamp[25], topic[160], payload[160];
    if (!getUtcTimestamp(timestamp, sizeof(timestamp)) ||
        !firmware::event_topic(config, topic, sizeof(topic))) return false;
    const int n = snprintf(payload, sizeof(payload),
        "{\"timestamp\":\"%s\",\"event_type\":\"%s\",\"value\":%s}",
        timestamp, type, value ? "true" : "false");
    if (n < 0 || static_cast<size_t>(n) >= sizeof(payload)) return false;
    // PubSubClient publish is QoS 0, success is local transport acceptance only.
    return getMqttClient().publish(topic, payload, false);
}
}

bool publishHeartbeat(const firmware::Config& config) {
    return publishEvent(config, "heartbeat", true);
}

bool sendSensorEvent(const firmware::Config& config, bool active) {
    const char* type = firmware::event_type(config.profile, active);
    return type && publishEvent(config, type, active);
}
