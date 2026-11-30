#include "MqttTls.h"
#include "MqttSecurityPolicy.h"
#include <cstdlib>
#include <mqtt/async_client.h>
#include <mqtt/ssl_options.h>
#include <stdexcept>

std::string mqtt_env(const char *key)
{
    const auto value = std::getenv(key);
    return value ? value : "";
}
bool mqtt_plaintext_qa()
{
    const auto value = mqtt_env("VEDASENTIO_QA_MQTT_PLAINTEXT");
    if (!value.empty() && value != "true" && value != "false")
        throw std::runtime_error("Invalid explicit MQTT QA setting.");
    return value == "true";
}
void configure_mqtt_tls(mqtt::connect_options &options, const std::string &address)
{
    const auto ca = mqtt_env("VEDASENTIO_MQTT_CA_FILE");
    if (!mqtt_transport_valid(address, ca, mqtt_plaintext_qa()))
        throw std::runtime_error(
            "MQTT requires TLS and CA; plaintext is restricted to explicit loopback QA.");
    if ((address.compare(0, 6, "ssl://") == 0))
    {
        options.set_ssl(mqtt::ssl_options_builder()
                            .trust_store(ca)
                            .enable_server_cert_auth(true)
                            .verify(true)
                            .finalize());
    }
}

void validate_mqtt_transport(const std::string &address)
{
    mqtt::connect_options options;
    configure_mqtt_tls(options, address);
}
