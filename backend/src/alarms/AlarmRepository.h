#pragma once

#include "../model/Alarm.h"
#include "../model/SensorEvent.h"

#include <optional>
#include <string>
#include <vector>

namespace pqxx { class transaction_base; }

class AlarmRepository
{
public:
    explicit AlarmRepository(
        std::string connection_string
    );

    // Validated MQTT ingest: identity, heartbeat, event and alarm share one device lock/commit.
    std::optional<Alarm> ingest_event(const SensorEvent& event, bool allow_legacy_qa) const;

    std::optional<Alarm> process_event(
        const SensorEvent& event,
        long long event_id
    ) const;

    std::optional<Alarm> open_device_offline_alarm(
        const std::string& home_id,
        const std::string& device_id
    ) const;

    bool resolve_device_offline_alarm(
        const std::string& home_id,
        const std::string& device_id
    ) const;

    std::vector<Alarm> get_alarms(
        const std::string& home_id,
        bool active_only,
        int limit = 100,
        std::optional<long long> after_id = std::nullopt
    ) const;

    std::optional<Alarm> acknowledge_alarm(
        const std::string& home_id,
        long long alarm_id,
        long long user_id
    ) const;

private:
    std::optional<Alarm> process_event_in_transaction(pqxx::transaction_base& transaction,
        const SensorEvent& event, long long event_id) const;
    std::string connection_string_;
};
