#pragma once
#include <string>
namespace mqtt
{
class connect_options;
}
std::string mqtt_env(const char *key);
bool mqtt_plaintext_qa();
void configure_mqtt_tls(mqtt::connect_options &options, const std::string &address);
void validate_mqtt_transport(const std::string &address);
