#pragma once

#include "../model/Device.h"
#include "../model/EventRecord.h"
#include "../model/Home.h"
#include "../model/SensorEvent.h"

#include <nlohmann/json_fwd.hpp>
#include <stdexcept>
#include <optional>
#include <string>
#include <vector>

class RegistryError : public std::runtime_error
{
public:
    RegistryError(int status, const std::string& code, const std::string& message)
        : std::runtime_error(message), status(status), code(code) {}
    int status;
    std::string code;
};

class Database
{
public:
    explicit Database(std::string connection_string);

    void test_connection() const;

    // Validated registry command; authorization is rechecked in the write transaction.
    nlohmann::json registry_write(long long actor, const std::string& action,
        const std::string& home_id, const std::string& device_id,
        const nlohmann::json& body, const std::string& request_key,
        long long revision) const;

    void validate_device(
        const std::string& home_id,
        const std::string& device_id
    ) const;

    void update_device_last_seen(
        const std::string& home_id,
        const std::string& device_id
    ) const;

    long long save_event(
        const SensorEvent& event
    ) const;

    void record_activity_observation(bool stream_ready, long long stream_epoch);
    nlohmann::json get_activity_analysis(const std::string& home_id) const;

    std::vector<Home> get_homes() const;

    std::vector<Device> get_devices(
        const std::string& home_id
    ) const;

    std::vector<EventRecord> get_events(
        const std::string& home_id,
        int limit = 100
    ) const;

    std::optional<EventRecord> get_latest_event(
        const std::string& home_id,
        const std::string& device_id
    ) const;

    void save_mobile_push_notification_token(
        long long user_id,
        const std::string& firebase_cloud_messaging_token,
        const std::string& mobile_platform
    ) const;

    // Idempotent and scoped to the authenticated owner of this token.
    // A token belonging to a different user is never modified.
    void deactivate_mobile_push_notification_token(
        long long user_id,
        const std::string& firebase_cloud_messaging_token
    ) const;

private:
    std::string connection_string_;
    // Used only by the dedicated analytics Database instance, never by HTTP readers.
    long long activity_run_id_ = 0;
    long long activity_last_window_ = -1;
};
