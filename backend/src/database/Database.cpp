#include "Database.h"
#include "../activity/ActivityAnalysis.h"
#include "../mqtt/MqttSecurityPolicy.h"

#include <pqxx/pqxx>

#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <utility>

namespace
{
template <typename RowType>
EventRecord row_to_event(const RowType& row)
{
    EventRecord event;

    event.id = row["id"].template as<long long>();
    event.home_id = row["home_id"].template as<std::string>();
    event.device_id = row["device_id"].template as<std::string>();
    event.event_type = row["event_type"].template as<std::string>();
    event.value_json = row["value"].template as<std::string>();

    if (row["device_timestamp"].is_null())
    {
        event.device_timestamp = "";
    }
    else
    {
        event.device_timestamp =
            row["device_timestamp"].template as<std::string>();
    }

    event.received_at =
        row["received_at"].template as<std::string>();

    return event;
}
}

Database::Database(std::string connection_string)
    : connection_string_(std::move(connection_string))
{
}

void Database::test_connection() const
{
    pqxx::connection connection(connection_string_);

    if (!connection.is_open())
    {
        throw std::runtime_error(
            "Unable to open PostgreSQL connection."
        );
    }

    std::cout << "[DB] Connected to PostgreSQL.\n";
}

void Database::validate_device(
    const std::string& home_id,
    const std::string& device_id
) const
{
    pqxx::connection connection(connection_string_);

    if (!connection.is_open())
    {
        throw std::runtime_error(
            "Unable to open PostgreSQL connection."
        );
    }

    pqxx::work transaction(connection);

    const pqxx::result result = transaction.exec(
        "SELECT is_active FROM devices WHERE home_id = $1 AND id = $2",
        pqxx::params{
            home_id,
            device_id
        }
    );

    transaction.commit();

    if (result.empty())
    {
        throw std::runtime_error(
            "Device '" + device_id +
            "' is not registered in home '" +
            home_id + "'."
        );
    }

    if (!result[0]["is_active"].as<bool>())
    {
        throw std::runtime_error(
            "Device '" + device_id +
            "' is inactive."
        );
    }
}


void Database::update_device_last_seen(
    const std::string& home_id,
    const std::string& device_id
) const
{
    pqxx::connection connection(connection_string_);

    if (!connection.is_open())
    {
        throw std::runtime_error(
            "Unable to open PostgreSQL connection."
        );
    }

    pqxx::work transaction(connection);

    const auto updated = transaction.exec(
        R"SQL(
            UPDATE devices
            SET last_seen_at = NOW()
            WHERE home_id = $1
              AND id = $2 AND is_active
            RETURNING id
        )SQL",
        pqxx::params{
            home_id,
            device_id
        }
    );
    if (updated.empty()) throw std::runtime_error("Device is inactive or unknown.");

    transaction.commit();
}

long long Database::save_event(
    const SensorEvent& event
) const
{
    pqxx::connection connection(connection_string_);

    if (!connection.is_open())
    {
        throw std::runtime_error(
            "Unable to open PostgreSQL connection."
        );
    }

    pqxx::work transaction(connection);

    // Serialize the event insert against retirement of this device.
    const auto active = transaction.exec(
        "SELECT device_type FROM devices WHERE home_id=$1 AND id=$2 AND is_active AND NOT revocation_pending FOR SHARE",
        pqxx::params{event.home_id,event.device_id});
    if (active.empty() || !profile_allows_event(active[0][0].as<std::string>(),event.event_type))
        throw std::runtime_error("Device is inactive, unknown or has an incompatible profile.");

    const pqxx::result result = transaction.exec(
        R"SQL(
            INSERT INTO sensor_events
            (
                topic,
                payload,
                home_id,
                device_id,
                event_type,
                value,
                device_timestamp
            )
            VALUES
            (
                $1,
                $2,
                $3,
                $4,
                $5,
                $6::jsonb,
                $7::timestamptz
            )
            RETURNING id
        )SQL",
        pqxx::params{
            event.topic,
            event.raw_payload,
            event.home_id,
            event.device_id,
            event.event_type,
            event.value_json,
            event.device_timestamp
        }
    );

    const long long event_id =
        result[0]["id"].as<long long>();

    transaction.commit();

    std::cout << "[DB] Structured event saved. id="
              << event_id
              << "\n";

    return event_id;
}

std::vector<Home> Database::get_homes() const
{
    pqxx::connection connection(connection_string_);
    pqxx::read_transaction transaction(connection);

    const pqxx::result result = transaction.exec(
        "SELECT id, name, created_at::text AS created_at, revision "
        "FROM homes "
        "ORDER BY id"
    );

    std::vector<Home> homes;
    homes.reserve(result.size());

    for (const auto& row : result)
    {
        Home home;

        home.id =
            row["id"].as<std::string>();

        home.name =
            row["name"].as<std::string>();

        home.created_at =
            row["created_at"].as<std::string>();

        home.revision = row["revision"].as<long long>();

        homes.push_back(
            std::move(home)
        );
    }

    return homes;
}

std::vector<Device> Database::get_devices(
    const std::string& home_id
) const
{
    pqxx::connection connection(connection_string_);
    pqxx::read_transaction transaction(connection);

    const pqxx::result result = transaction.exec(
        R"SQL(
            SELECT
                home_id,
                id,
                device_type,
                name,
                is_active,
                last_seen_at::text AS last_seen_at,
                CASE
                    WHEN is_active = TRUE
                     AND last_seen_at IS NOT NULL
                     AND last_seen_at >= NOW() - INTERVAL '2 minutes'
                    THEN TRUE
                    ELSE FALSE
                END AS is_online,
                created_at::text AS created_at,
                room, COALESCE(lifecycle,CASE WHEN is_active THEN 'active' ELSE 'retired' END) AS lifecycle,
                lifecycle IS NULL AS legacy,
                firmware_version, test_status, test_provenance, revocation_pending,
                revision, updated_at::text AS updated_at
            FROM devices
            WHERE home_id = $1
            ORDER BY id
        )SQL",
        pqxx::params{
            home_id
        }
    );

    std::vector<Device> devices;
    devices.reserve(result.size());

    for (const auto& row : result)
    {
        Device device;

        device.home_id =
            row["home_id"].as<std::string>();

        device.id =
            row["id"].as<std::string>();

        device.device_type =
            row["device_type"].as<std::string>();

        device.name =
            row["name"].as<std::string>();

        device.is_active =
            row["is_active"].as<bool>();

        if (row["last_seen_at"].is_null())
        {
            device.last_seen_at = "";
        }
        else
        {
            device.last_seen_at =
                row["last_seen_at"].as<std::string>();
        }

        device.is_online =
            row["is_online"].as<bool>();

        device.created_at =
            row["created_at"].as<std::string>();

        device.room = row["room"].as<std::string>();
        device.lifecycle = row["lifecycle"].as<std::string>();
        device.legacy = row["legacy"].as<bool>();
        device.firmware_version = row["firmware_version"].is_null()
            ? "" : row["firmware_version"].as<std::string>();
        device.test_status = row["test_status"].as<std::string>();
        device.test_provenance = row["test_provenance"].as<std::string>();
        device.revocation_pending = row["revocation_pending"].as<bool>();
        device.revision = row["revision"].as<long long>();
        device.updated_at = row["updated_at"].as<std::string>();
        device.connection = device.lifecycle == "retired" ? "not_applicable"
            : !device.is_active || device.last_seen_at.empty() ? "unknown"
            : device.is_online ? "online" : "offline";

        devices.push_back(
            std::move(device)
        );
    }

    return devices;
}

std::vector<EventRecord> Database::get_events(
    const std::string& home_id,
    int limit
) const
{
    limit = std::clamp(
        limit,
        1,
        500
    );

    pqxx::connection connection(connection_string_);
    pqxx::read_transaction transaction(connection);

    const pqxx::result result = transaction.exec(
        R"SQL(
            SELECT
                id,
                home_id,
                device_id,
                event_type,
                value::text AS value,
                device_timestamp::text AS device_timestamp,
                received_at::text AS received_at
            FROM sensor_events
            WHERE home_id = $1
            ORDER BY received_at DESC
            LIMIT $2
        )SQL",
        pqxx::params{
            home_id,
            limit
        }
    );

    std::vector<EventRecord> events;
    events.reserve(result.size());

    for (const auto& row : result)
    {
        events.push_back(
            row_to_event(row)
        );
    }

    return events;
}

std::optional<EventRecord> Database::get_latest_event(
    const std::string& home_id,
    const std::string& device_id
) const
{
    pqxx::connection connection(connection_string_);
    pqxx::read_transaction transaction(connection);

    const pqxx::result result = transaction.exec(
        R"SQL(
            SELECT
                id,
                home_id,
                device_id,
                event_type,
                value::text AS value,
                device_timestamp::text AS device_timestamp,
                received_at::text AS received_at
            FROM sensor_events
            WHERE home_id = $1
              AND device_id = $2
            ORDER BY received_at DESC
            LIMIT 1
        )SQL",
        pqxx::params{
            home_id,
            device_id
        }
    );

    if (result.empty())
    {
        return std::nullopt;
    }

    return row_to_event(
        result[0]
    );
}


void Database::save_mobile_push_notification_token(
    long long user_id,
    const std::string& firebase_cloud_messaging_token,
    const std::string& mobile_platform
) const
{
    pqxx::connection connection(connection_string_);

    if (!connection.is_open())
    {
        throw std::runtime_error(
            "Unable to open PostgreSQL connection."
        );
    }

    pqxx::work transaction(connection);

    transaction.exec(
        R"SQL(
            INSERT INTO mobile_push_tokens
            (
                user_id,
                fcm_token,
                platform,
                is_active,
                last_registered_at,
                updated_at
            )
            VALUES
            (
                $1,
                $2,
                $3,
                TRUE,
                NOW(),
                NOW()
            )
            ON CONFLICT (fcm_token)
            DO UPDATE SET
                user_id = EXCLUDED.user_id,
                platform = EXCLUDED.platform,
                is_active = TRUE,
                last_registered_at = NOW(),
                updated_at = NOW()
        )SQL",
        pqxx::params{
            user_id,
            firebase_cloud_messaging_token,
            mobile_platform
        }
    );

    transaction.commit();
}

void Database::deactivate_mobile_push_notification_token(
    long long user_id,
    const std::string& firebase_cloud_messaging_token
) const
{
    pqxx::connection connection(connection_string_);
    pqxx::work transaction(connection);

    // Keep the token out of logs and do not reveal token ownership.
    transaction.exec(
        R"SQL(
            UPDATE mobile_push_tokens
            SET is_active = FALSE, updated_at = NOW()
            WHERE user_id = $1
              AND fcm_token = $2
              AND is_active = TRUE
        )SQL",
        pqxx::params{
            user_id,
            firebase_cloud_messaging_token
        }
    );

    transaction.commit();
}

void Database::record_activity_observation(bool stream_ready,long long stream_epoch)
{
    ActivityAnalysis analysis(connection_string_,activity_run_id_,activity_last_window_);
    analysis.tick(stream_ready,stream_epoch);
}

nlohmann::json Database::get_activity_analysis(const std::string& home_id) const
{
    return ActivityAnalysis::read(connection_string_,home_id);
}
