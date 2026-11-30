#pragma once

#include <string>

struct Device {
    std::string home_id;
    std::string id;
    std::string device_type;
    std::string name;
    bool is_active;
    std::string last_seen_at;
    bool is_online;
    std::string created_at;
    std::string room;
    std::string lifecycle;
    std::string connection;
    std::string firmware_version;
    std::string test_status;
    std::string test_provenance;
    std::string updated_at;
    bool legacy = true;
    bool revocation_pending = false;
    long long revision = 1;
};
