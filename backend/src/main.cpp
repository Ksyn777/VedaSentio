#include "alarms/AlarmRepository.h"
#include "api/ApiServer.h"
#include "config/RuntimeConfig.h"
#include "auth/JwtService.h"
#include "database/Database.h"
#include "mqtt/MqttClient.h"
#include "mqtt/MqttTls.h"
#include "mqtt/DynamicSecurityBroker.h"
#include "push/PushNotificationService.h"
#include "security/CryptoService.h"
#include "users/UserRepository.h"

#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace
{
constexpr const char* MQTT_CLIENT_ID =
    "vedasentio_backend";

constexpr const char* MQTT_TOPIC_FILTER =
    "vedasentio/+/+/event";

constexpr int MQTT_QOS =
    1;

constexpr const char* API_HOST =
    "127.0.0.1";

constexpr int DEVICE_STATUS_CHECK_SECONDS =
    10;

std::string require_env(
    const char* name
)
{
    const char* value =
        std::getenv(
            name
        );

    if (
        value == nullptr ||
        *value == '\0'
    )
    {
        throw std::runtime_error(
            std::string(
                "Missing required environment variable: "
            ) +
            name
        );
    }

    return value;
}

std::string optional_env(
    const char* name
)
{
    const char* value =
        std::getenv(
            name
        );

    if (
        value == nullptr ||
        *value == '\0'
    )
    {
        return std::string();
    }

    return value;
}

std::string quote_conninfo_value(
    const std::string& value
)
{
    std::string result;

    result.reserve(
        value.size() +
        2
    );

    result.push_back(
        '\''
    );

    for (char character : value)
    {
        if (
            character == '\\' ||
            character == '\''
        )
        {
            result.push_back(
                '\\'
            );
        }

        result.push_back(
            character
        );
    }

    result.push_back(
        '\''
    );

    return result;
}

std::string build_database_connection_string()
{
    const std::string host =
        require_env(
            "VEDASENTIO_DB_HOST"
        );

    const std::string port =
        require_env(
            "VEDASENTIO_DB_PORT"
        );

    const std::string database =
        require_env(
            "VEDASENTIO_DB_NAME"
        );

    const std::string user =
        require_env(
            "VEDASENTIO_DB_USER"
        );

    const std::string password =
        require_env(
            "VEDASENTIO_DB_PASSWORD"
        );

    return
        "host=" +
        quote_conninfo_value(
            host
        ) +
        " port=" +
        quote_conninfo_value(
            port
        ) +
        " dbname=" +
        quote_conninfo_value(
            database
        ) +
        " user=" +
        quote_conninfo_value(
            user
        ) +
        " password=" +
        quote_conninfo_value(
            password
        );
}

void check_device_connection_status(
    Database& database,
    AlarmRepository& alarms,
    PushNotificationService* push_notifications
)
{
    try
    {
        const std::vector<Home> homes =
            database.get_homes();

        for (const Home& home : homes)
        {
            const std::vector<Device> devices =
                database.get_devices(
                    home.id
                );

            for (const Device& device : devices)
            {
                if (!device.is_active)
                {
                    continue;
                }

                if (device.is_online)
                {
                    alarms.resolve_device_offline_alarm(
                        home.id,
                        device.id
                    );

                    continue;
                }

                if (device.last_seen_at.empty())
                {
                    continue;
                }

                const std::optional<Alarm> newly_opened_alarm =
                    alarms.open_device_offline_alarm(
                        home.id,
                        device.id
                    );

                if (
                    newly_opened_alarm.has_value() &&
                    push_notifications != nullptr
                )
                {
                    try
                    {
                        push_notifications
                            ->send_alarm_notification(
                                newly_opened_alarm.value()
                            );
                    }
                    catch (const std::exception& push_error)
                    {
                        std::cerr
                            << "[PUSH] Offline alarm saved, but notification failed: "
                            << push_error.what()
                            << '\n';
                    }
                }
            }
        }
    }
    catch (const std::exception& error)
    {
        std::cerr
            << "[DEVICE] Offline status check failed: "
            << error.what()
            << '\n';
    }
}
}

int main()
{
    std::cout << std::unitbuf;
    try
    {
        const RuntimeConfig config = RuntimeConfig::from_environment();
        validate_mqtt_transport(config.mqtt_address());

        std::cout
            << "[VedaSentio] Backend starting...\n";

        const std::string mqtt_username =
            require_env(
                "VEDASENTIO_MQTT_USER"
            );

        const std::string mqtt_password =
            require_env(
                "VEDASENTIO_MQTT_PASSWORD"
            );

        const std::string database_connection_string =
            build_database_connection_string();

        CryptoService crypto(
            require_env(
                "VEDASENTIO_DATA_ENCRYPTION_KEY_B64"
            ),
            require_env(
                "VEDASENTIO_LOOKUP_HMAC_KEY_B64"
            )
        );

        JwtService jwt(
            require_env(
                "VEDASENTIO_JWT_SIGNING_KEY_B64"
            )
        );

        UserRepository users(
            database_connection_string,
            crypto
        );

        Database database(
            database_connection_string
        );

        AlarmRepository alarms(
            database_connection_string
        );

        database.test_connection();

        std::unique_ptr<PushNotificationService>
            push_notifications;

        const std::string firebase_service_account_path =
            optional_env(
                "GOOGLE_APPLICATION_CREDENTIALS"
            );

        if (!firebase_service_account_path.empty())
        {
            push_notifications =
                std::make_unique<
                    PushNotificationService
                >(
                    database_connection_string,
                    firebase_service_account_path
                );
        }
        else
        {
            std::cout
                << "[PUSH] GOOGLE_APPLICATION_CREDENTIALS is not set. "
                << "Automatic push notifications are disabled.\n";
        }

        std::unique_ptr<DynamicSecurityBroker> broker_security;
        std::unique_ptr<DeviceSecurityService> device_security;
        if (!mqtt_plaintext_qa()) {
            const auto admin_user=require_env("VEDASENTIO_MQTT_ADMIN_USER");
            if (admin_user==mqtt_username) throw std::runtime_error("MQTT backend and admin must be separate identities.");
            broker_security=std::make_unique<DynamicSecurityBroker>(
                config.mqtt_address(),admin_user,require_env("VEDASENTIO_MQTT_ADMIN_PASSWORD"));
            device_security=std::make_unique<DeviceSecurityService>(database_connection_string,crypto,*broker_security);
        }

        ApiServer api_server(
            database,
            users,
            jwt,
            alarms,
            device_security.get()
        );

        std::thread api_thread(
            [&api_server, &config]()
            {
                api_server.start(
                    API_HOST,
                    config.api_port
                );
            }
        );

        api_thread.detach();

        MqttClient mqtt_client(
            config.mqtt_address(),
            MQTT_CLIENT_ID,
            MQTT_TOPIC_FILTER,
            MQTT_QOS,
            database,
            alarms,
            push_notifications.get()
        );

        mqtt_client.start(
            mqtt_username,
            mqtt_password
        );

        std::cout
            << "[VedaSentio] Waiting for structured events...\n";

        // Analytics has its own database connection and cannot block the
        // MQTT consumer or the existing alarm/status loop.
        std::jthread activity_worker([&](std::stop_token stop) {
            Database analysis_db(database_connection_string);
            while (!stop.stop_requested()) {
                try {
                    const auto epoch = mqtt_client.observation_epoch();
                    analysis_db.record_activity_observation(
                        mqtt_client.observation_ready(epoch) && mqtt_client.pending_count()==0, epoch);
                } catch (...) {
                    std::cerr << "[ACTIVITY] Analysis unavailable; missing observation is unknown.\n";
                }
                for (int i=0; i<10 && !stop.stop_requested(); ++i)
                    std::this_thread::sleep_for(std::chrono::seconds(1));
            }
        });

        auto last_device_status_check =
            std::chrono::steady_clock::now() -
            std::chrono::seconds(
                DEVICE_STATUS_CHECK_SECONDS
            );

        while (true)
        {
            try { mqtt_client.process_pending(); }
            catch (const MqttIngestOverflow& error) {
                std::cerr << "[VedaSentio] FATAL: " << error.what() << '\n' << std::flush;
                // API is detached in the current architecture: fail-stop without
                // unwinding its live references or accepting more data after a gap.
                std::_Exit(EXIT_FAILURE);
            }
            const auto now =
                std::chrono::steady_clock::now();

            if (
                now - last_device_status_check >=
                std::chrono::seconds(
                    DEVICE_STATUS_CHECK_SECONDS
                )
            )
            {
                if (device_security) {
                    try { device_security->reconcile_pending(); }
                    catch (...) { std::cerr << "[MQTT SECURITY] Reconciliation unavailable; pending devices remain blocked.\n"; }
                }
                check_device_connection_status(
                    database,
                    alarms,
                    push_notifications.get()
                );

                last_device_status_check =
                    now;
            }

            std::this_thread::sleep_for(
                std::chrono::milliseconds(100)
            );
        }
    }
    catch (const mqtt::exception& error)
    {
        std::cerr
            << "[MQTT] Error: "
            << error.what()
            << '\n';

        return 1;
    }
    catch (const std::exception& error)
    {
        std::cerr
            << "[VedaSentio] Error: "
            << error.what()
            << '\n';

        return 1;
    }
}
