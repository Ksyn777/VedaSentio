#include "mqtt/MqttSecurityPolicy.h"
#include <array>
#include <iostream>
#include <stdexcept>
#include <string>
int main()
{
    int checks = 0;
    const auto expect = [&](bool ok) {
        ++checks;
        if (!ok)
            throw std::runtime_error("MQTT policy assertion failed");
    };
    expect(mqtt_transport_valid("ssl://server.example:8883", "/ca.pem", false));
    expect(!mqtt_transport_valid("ssl://server.example:8883", "", false));
    expect(!mqtt_transport_valid("tcp://127.0.0.1:1883", "", false));
    expect(mqtt_transport_valid("tcp://127.0.0.1:28883", "", true));
    expect(!mqtt_transport_valid("tcp://other.example:1883", "", true));
    for (auto uri : {"ssl://user:password@server:8883", "tcp://127.0.0.1:1883/path", "ws://127.0.0.1:80",
                     "ssl://server:0"})
        expect(!mqtt_transport_valid(uri, "/ca.pem", true));
    const std::array profiles{std::array{"door_contact", "door_opened", "door_closed"},
                              std::array{"sos_button", "sos_pressed", "sos_resolved"},
                              std::array{"flood_sensor", "flood_detected", "flood_cleared"},
                              std::array{"smoke_detector", "smoke_detected", "smoke_cleared"},
                              std::array{"co_detector", "co_detected", "co_cleared"},
                              std::array{"gas_detector", "gas_detected", "gas_cleared"},
                              std::array{"pir_sensor", "motion_detected", "motion_cleared"},
                              std::array{"temperature_sensor", "temperature_reading", "temperature_reading"},
                              std::array{"humidity_sensor", "humidity_reading", "humidity_reading"}};
    for (const auto &profile : profiles)
    {
        expect(profile_allows_event(profile[0], "heartbeat"));
        for (const auto &other : profiles)
        {
            expect(profile_allows_event(profile[0], other[1]) == (profile == other));
            expect(profile_allows_event(profile[0], other[2]) == (profile == other));
        }
    }
    for (const auto &legacy : {std::array{"gas_sensor", "gas_detected", "gas_cleared"},
                               std::array{"co_sensor", "co_detected", "co_cleared"},
                               std::array{"smoke_sensor", "smoke_detected", "smoke_cleared"}})
    {
        expect(profile_allows_event(legacy[0], legacy[1]));
        expect(profile_allows_event(legacy[0], legacy[2]));
        expect(profile_allows_event(legacy[0], "heartbeat"));
        expect(!profile_allows_event(legacy[0], "sos_pressed"));
    }
    expect(!profile_allows_event("unknown", "heartbeat"));
    expect(!profile_allows_event("door_contact", "device_offline"));
    std::cout << "[MQTT SECURITY POLICY] " << checks << " checks PASS\n";
}
