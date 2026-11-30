// QA-only native adapter for the production service, parser, ingest and TLS code.
// Requires a uniquely named disposable local DB. No HTTP provisioning shortcut.
#include "alarms/AlarmRepository.h"
#include "mqtt/DeviceSecurityService.h"
#include "mqtt/DynamicSecurityBroker.h"
#include "mqtt/MqttTls.h"
#include "mqtt/SensorEventParser.h"
#include <fstream>
#include <iostream>
#include <mqtt/async_client.h>
#include <nlohmann/json.hpp>
#include <regex>

namespace
{
std::string required(const char *name)
{
    auto value = mqtt_env(name);
    if (value.empty())
        throw std::runtime_error("Missing test setting.");
    return value;
}
std::string quote(const std::string &value)
{
    std::string text = "'";
    for (char c : value)
    {
        if (c == '\'' || c == '\\')
            text += '\\';
        text += c;
    }
    return text + "'";
}
std::string connection()
{
    const auto name = required("VEDASENTIO_DB_NAME");
    if (required("VEDASENTIO_DB_HOST") != "127.0.0.1" ||
        !std::regex_match(name, std::regex("vs74_[a-f0-9]{12}")))
        throw std::runtime_error("Refusing non-disposable DB.");
    return "host=127.0.0.1 port=" + quote(required("VEDASENTIO_DB_PORT")) + " dbname=" + quote(name) +
           " user=" + quote(required("VEDASENTIO_DB_USER")) +
           " password=" + quote(required("VEDASENTIO_DB_PASSWORD"));
}
struct FailAfterGrant : BrokerSecurity
{
    BrokerSecurity &real;
    explicit FailAfterGrant(BrokerSecurity &broker) : real(broker) {}
    void grant(const std::string &h, const std::string &d, const DeviceCredentials &c) override
    {
        real.grant(h, d, c);
        throw std::runtime_error("Simulated lost broker ACK / final DB transaction failure.");
    }
    void revoke(const std::string &u) override
    {
        real.revoke(u);
    }
};
} // namespace
int main(int argc, char **argv)
{
    try
    {
        if (argc < 2)
            throw std::runtime_error("Missing probe command.");
        const auto conn = connection();
        const auto address =
            "ssl://" + required("VEDASENTIO_MQTT_HOST") + ":" + required("VEDASENTIO_MQTT_PORT");
        const std::string command = argv[1];
        if (command == "ping")
        {
            mqtt::async_client client(address, "vs74_tls_probe");
            auto opts = mqtt::connect_options_builder()
                            .user_name(required("VEDASENTIO_MQTT_USER"))
                            .password(required("VEDASENTIO_MQTT_PASSWORD"))
                            .clean_session(true)
                            .connect_timeout(std::chrono::seconds(3))
                            .finalize();
            configure_mqtt_tls(opts, address);
            if (!client.connect(opts)->wait_for(std::chrono::seconds(5)))
                throw std::runtime_error("Connection timeout.");
            client.disconnect()->wait();
        }
        else if (command == "ingest")
        {
            nlohmann::json input;
            std::cin >> input;
            AlarmRepository alarms(conn);
            alarms.ingest_event(
                parse_sensor_event(input.at("topic").get<std::string>(), input.at("payload").dump()), false);
        }
        else
        {
            if (argc != 4)
                throw std::runtime_error("Missing probe identifiers.");
            CryptoService crypto(required("VEDASENTIO_DATA_ENCRYPTION_KEY_B64"),
                                 required("VEDASENTIO_LOOKUP_HMAC_KEY_B64"));
            DynamicSecurityBroker broker(address, required("VEDASENTIO_MQTT_ADMIN_USER"),
                                         required("VEDASENTIO_MQTT_ADMIN_PASSWORD"));
            FailAfterGrant failure(broker);
            DeviceSecurityService service(
                conn, crypto, command == "provision-fail" ? static_cast<BrokerSecurity &>(failure) : broker);
            if (command == "provision" || command == "provision-fail")
            {
                auto credentials = service.provision(argv[2], argv[3]);
                // Private, short-lived file owned by the QA runner, never console or repo.
                std::ofstream output(required("VEDASENTIO_SECURITY_TEST_OUTPUT"), std::ios::binary);
                if (!output)
                    throw std::runtime_error("Missing private QA output.");
                output << nlohmann::json{{"username", credentials.username},
                                         {"password", credentials.password}}
                              .dump();
                sodium_memzero(credentials.password.data(), credentials.password.size());
            }
            else if (command == "reconcile")
                service.reconcile(argv[2], argv[3]);
            else
                throw std::runtime_error("Unknown probe command.");
        }
        std::cout << "[MQTT SECURITY PROBE] PASS\n";
        return 0;
    }
    catch (...)
    {
        std::cerr << "[MQTT SECURITY PROBE] Operation rejected or unconfirmed.\n";
        return 2;
    }
}
