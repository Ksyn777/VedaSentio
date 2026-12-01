#pragma once
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cstdio>

namespace firmware {

enum class Profile { door, sos, flood, pir };

inline const char* event_type(Profile profile, bool active) {
    switch (profile) {
        case Profile::door: return active ? "door_opened" : "door_closed";
        case Profile::sos: return active ? "sos_pressed" : "sos_resolved";
        case Profile::flood: return active ? "flood_detected" : "flood_cleared";
        case Profile::pir: return active ? "motion_detected" : "motion_cleared";
    }
    return nullptr;
}

struct Config {
    const char* wifi_ssid;
    const char* wifi_password;
    const char* broker_host;
    uint16_t broker_port;
    const char* ca_pem;
    const char* home_id;
    const char* device_id;
    const char* mqtt_user;
    const char* mqtt_password;
    int input_pin;
    Profile profile;
    bool active_high;
};

inline bool valid_id(const char* s) {
    if (!s || std::strlen(s) == 0 || std::strlen(s) > 64) return false;
    for (; *s; ++s) {
        const char c = *s;
        if (!(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') &&
            !(c >= '0' && c <= '9') && c != '_' && c != '-') return false;
    }
    return true;
}

inline bool valid_config(const Config& c) {
    if (!c.wifi_ssid || !c.wifi_password || !c.broker_host ||
        !c.ca_pem || !c.mqtt_user || !c.mqtt_password) return false;
    if (!*c.wifi_ssid || !*c.wifi_password || !*c.broker_host ||
        !*c.mqtt_user || !*c.mqtt_password || c.broker_port == 0 ||
        c.input_pin != 19 || !event_type(c.profile, true)) return false;
    if (std::strcmp(c.wifi_ssid, "CHANGE_ME") == 0 ||
        std::strcmp(c.wifi_password, "CHANGE_ME") == 0 ||
        std::strcmp(c.mqtt_user, "CHANGE_ME") == 0 ||
        std::strcmp(c.mqtt_password, "CHANGE_ME") == 0) return false;
    // CA syntax is only an early configuration check. The TLS stack validates
    // the actual certificate, chain, name and validity period at connection.
    return valid_id(c.home_id) && valid_id(c.device_id) &&
        std::strstr(c.ca_pem, "-----BEGIN CERTIFICATE-----") &&
        std::strstr(c.ca_pem, "-----END CERTIFICATE-----");
}

inline bool event_topic(const Config& c, char* out, std::size_t capacity) {
    if (!valid_id(c.home_id) || !valid_id(c.device_id)) return false;
    const int n = std::snprintf(out, capacity, "vedasentio/%s/%s/event",
                               c.home_id, c.device_id);
    return n >= 0 && static_cast<std::size_t>(n) < capacity;
}

inline bool elapsed(uint32_t now, uint32_t previous, uint32_t interval) {
    return static_cast<uint32_t>(now - previous) >= interval;
}

// A bounded retry schedule, with caller-supplied jitter for deterministic tests.
class Retry {
public:
    bool ready(uint32_t now) const { return !waiting_ || elapsed(now, last_, delay_); }
    void failed(uint32_t now, uint32_t jitter = 0) {
        last_ = now;
        delay_ = base_ + jitter % 501;
        if (delay_ > 30000) delay_ = 30000;
        base_ = base_ < 15000 ? base_ * 2 : 30000;
        waiting_ = true;
    }
    void reset() { waiting_ = false; base_ = 1000; delay_ = 0; }
    uint32_t delay() const { return delay_; }
private:
    uint32_t last_ = 0, delay_ = 0, base_ = 1000;
    bool waiting_ = false;
};

// GPIO polling never waits for Wi-Fi/TLS. State is stable only after debounce.
struct Snapshot {
    bool valid = false;
    bool value = false;
    uint32_t version = 0;
};

class DebouncedInput {
public:
    explicit DebouncedInput(uint32_t debounce_ms = 200) : debounce_(debounce_ms) {}
    Snapshot sample(bool raw, uint32_t now) {
        if (!started_ || raw != raw_) {
            started_ = true; raw_ = raw; changed_ = now;
        }
        if (elapsed(now, changed_, debounce_) &&
            (!state_.valid || state_.value != raw_)) {
            state_.valid = true; state_.value = raw_; ++state_.version;
        }
        return state_;
    }
private:
    uint32_t debounce_, changed_ = 0;
    bool started_ = false, raw_ = false;
    Snapshot state_;
};

// SOS is a local latched request. Release is NOT resolution; reboot without
// a request does not emit a clear. Reset needs a separate deliberately held
// input, observed released first, with the SOS button released.
class SosLatch {
public:
    Snapshot update(const Snapshot& press, const Snapshot& reset) {
        if (press.valid && press.value) set(true);
        if (reset.valid && !reset.value) reset_armed_ = true;
        if (reset.valid && reset.value && reset_armed_) {
            reset_armed_ = false;
            if (press.valid && !press.value) set(false);
        }
        return state_;
    }
private:
    void set(bool value) {
        if (!state_.valid || state_.value != value) {
            state_.valid = true; state_.value = value; ++state_.version;
        }
    }
    Snapshot state_;
    bool reset_armed_ = false;
};

// Latest stable state only, not a durable event log. A stale completion
// cannot acknowledge a newer sample. Reconnect republishes the current state.
class Delivery {
public:
    void disconnected() { heartbeat_sent_ = false; state_sent_ = false; }
    bool heartbeat_due(uint32_t now) const {
        return !heartbeat_sent_ || elapsed(now, last_heartbeat_, 30000);
    }
    void heartbeat_published(uint32_t now) { heartbeat_sent_ = true; last_heartbeat_ = now; }
    bool state_due(const Snapshot& s) const {
        return heartbeat_sent_ && s.valid && (!state_sent_ || version_ != s.version);
    }
    void state_published(const Snapshot& s) { state_sent_ = true; version_ = s.version; }
private:
    bool heartbeat_sent_ = false, state_sent_ = false;
    uint32_t last_heartbeat_ = 0, version_ = 0;
};

} // namespace firmware
