#include "DynamicSecurityBroker.h"
#include "MqttTls.h"
#include <chrono>
#include <mqtt/async_client.h>
#include <nlohmann/json.hpp>
#include <sodium.h>
#include <stdexcept>

using Json = nlohmann::json;
namespace
{
std::string correlation()
{
    unsigned char bytes[16];
    randombytes_buf(bytes, sizeof bytes);
    char hex[33];
    sodium_bin2hex(hex, sizeof hex, bytes, sizeof bytes);
    return hex;
}
Json acl(const char *type, const std::string &topic)
{
    return {{"acltype", type}, {"topic", topic}, {"allow", true}, {"priority", 0}};
}
} // namespace
DynamicSecurityBroker::DynamicSecurityBroker(std::string address, std::string username, std::string password)
    : address_(std::move(address)), username_(std::move(username)), password_(std::move(password))
{
    if (!(address_.compare(0, 6, "ssl://") == 0) || username_.empty() || password_.empty())
        throw std::runtime_error("Broker administration requires a separate TLS identity.");
}
Json DynamicSecurityBroker::request(Json command, const std::string &accepted_error)
{
    // No callback waits: a dedicated, bounded RPC connection uses Paho's consume queue.
    // Each command has a unique client and correlation ID; stale replies cannot satisfy it.
    try
    {
        const auto id = correlation();
        mqtt::async_client client(address_, "vs_admin_" + id);
        auto options = mqtt::connect_options_builder()
                           .user_name(username_)
                           .password(password_)
                           .clean_session(true)
                           .connect_timeout(std::chrono::seconds(4))
                           .finalize();
        configure_mqtt_tls(options, address_);
        client.start_consuming();
        const auto wait = [](const auto &token) {
            if (!token->wait_for(std::chrono::seconds(5)))
                throw std::runtime_error("Broker RPC timeout.");
        };
        wait(client.connect(options));
        wait(client.subscribe("$CONTROL/dynamic-security/v1/response", 1));
        command["correlationData"] = id;
        wait(client.publish("$CONTROL/dynamic-security/v1", Json{{"commands", Json::array({command})}}.dump(),
                            1, false));
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        while (std::chrono::steady_clock::now() < deadline)
        {
            auto message = client.try_consume_message_for(std::chrono::milliseconds(100));
            if (!message)
                continue;
            const auto data = Json::parse(message->to_string());
            for (const auto &response : data.at("responses"))
            {
                if (response.value("correlationData", std::string{}) != id)
                    continue;
                if (response.value("command", std::string{}) != command.at("command").get<std::string>())
                    continue;
                const auto error = response.value("error", std::string{});
                if (!error.empty() && error != accepted_error)
                    throw std::runtime_error("Broker denied security command.");
                wait(client.disconnect());
                return response;
            }
        }
        throw std::runtime_error("Broker RPC timeout.");
    }
    catch (...)
    {
        // MQTT/library errors may include remote strings; never echo request, credentials or raw reply.
        throw std::runtime_error("Broker security operation was not confirmed.");
    }
}
void DynamicSecurityBroker::grant(const std::string &home, const std::string &device,
                                  const DeviceCredentials &credential)
{
    const auto defaults = request({{"command", "getDefaultACLAccess"}}).at("data").at("acls");
    for (const char *type : {"publishClientSend", "publishClientReceive", "subscribe"})
    {
        bool denied = false;
        for (const auto &rule : defaults)
            if (rule.value("acltype", std::string{}) == type && !rule.value("allow", true))
                denied = true;
        if (!denied)
            throw std::runtime_error("Broker must deny unmatched ACLs before device provisioning.");
    }
    const auto topic = "vedasentio/" + home + "/" + device;
    const auto &user = credential.username;
    request({{"command", "createClient"}, {"username", user}, {"clientid", user}}, "Client already exists");
    request({{"command", "disableClient"}, {"username", user}});
    const auto acls =
        Json::array({acl("publishClientSend", topic + "/event"), acl("subscribeLiteral", topic + "/receipt"),
                     acl("publishClientReceive", topic + "/receipt")});
    request({{"command", "createRole"}, {"rolename", user}, {"acls", acls}, {"allowwildcardsubs", false}},
            "Role already exists");
    // Replace, rather than accumulate, permissions on an idempotent retry.
    request({{"command", "modifyRole"}, {"rolename", user}, {"acls", acls}, {"allowwildcardsubs", false}});
    request({{"command", "modifyClient"},
             {"username", user},
             {"clientid", user},
             {"password", credential.password},
             {"roles", Json::array({Json{{"rolename", user}, {"priority", 0}}})},
             {"groups", Json::array()}});
    request({{"command", "enableClient"}, {"username", user}});
    const auto verified = request({{"command", "getClient"}, {"username", user}}).at("data").at("client");
    if (verified.value("disabled", false) || verified.at("clientid") != user)
        throw std::runtime_error("Broker identity verification failed.");
}
void DynamicSecurityBroker::revoke(const std::string &username)
{
    request({{"command", "disableClient"}, {"username", username}}, "Client not found");
    // The idempotent disable both persists the deny and kicks any active sessions.
    const auto result = request({{"command", "getClient"}, {"username", username}}, "Client not found");
    if (!result.contains("error") && !result.at("data").at("client").value("disabled", false))
        throw std::runtime_error("Broker revocation was not confirmed.");
}
