#pragma once
#include <algorithm>
#include <array>
#include <string>

inline bool profile_allows_event(const std::string &profile, const std::string &event)
{
    constexpr std::array<std::array<const char *, 3>, 9> profiles{
        {{"door_contact", "door_opened", "door_closed"},
         {"sos_button", "sos_pressed", "sos_resolved"},
         {"flood_sensor", "flood_detected", "flood_cleared"},
         {"smoke_detector", "smoke_detected", "smoke_cleared"},
         {"co_detector", "co_detected", "co_cleared"},
         {"gas_detector", "gas_detected", "gas_cleared"},
         {"pir_sensor", "motion_detected", "motion_cleared"},
         {"temperature_sensor", "temperature_reading", "temperature_reading"},
         {"humidity_sensor", "humidity_reading", "humidity_reading"}}};
    const std::string canonical = profile == "gas_sensor"     ? "gas_detector"
                                  : profile == "co_sensor"    ? "co_detector"
                                  : profile == "smoke_sensor" ? "smoke_detector"
                                                              : profile;
    for (const auto &item : profiles)
        if (canonical == item[0])
            return event == "heartbeat" || event == item[1] || event == item[2];
    return false;
}

inline bool mqtt_transport_valid(const std::string &uri, const std::string &ca, bool qa)
{
    const bool tls = (uri.compare(0, 6, "ssl://") == 0);
    if (!tls && !(uri.compare(0, 6, "tcp://") == 0))
        return false;
    const auto authority = uri.substr(6);
    const auto colon = authority.find(':');
    if (colon == std::string::npos || colon == 0)
        return false;
    const auto host = authority.substr(0, colon);
    const auto digits = authority.substr(colon + 1);
    if (digits.empty() || digits.size() > 5)
        return false;
    if (!std::all_of(host.begin(), host.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' ||
                   c == '-';
        }))
        return false;
    int port = 0;
    for (const char digit : digits)
    {
        if (digit < '0' || digit > '9')
            return false;
        port = port * 10 + (digit - '0');
    }
    if (port < 1 || port > 65535)
        return false;
    if (tls)
        return !ca.empty();
    return qa && (host == "127.0.0.1" || host == "localhost");
}
