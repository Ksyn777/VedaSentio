#include "../src/alarms/AlarmRepository.h"
#include "../src/database/Database.h"
#include "../src/mqtt/MqttClient.h"
#include "../src/push/PushNotificationService.h"

#include <iostream>
#include <map>
#include <stdexcept>
#include <thread>
#include <vector>

// No database or push is started; these definitions only satisfy linkage of
// the unchanged message handler. Invoking it is outside this lifecycle test.
Database::Database(std::string value) : connection_string_(value) {}
AlarmRepository::AlarmRepository(std::string value) : connection_string_(value) {}
void Database::validate_device(const std::string &, const std::string &) const
{
    throw std::logic_error("Unexpected storage call");
}
void Database::update_device_last_seen(const std::string &, const std::string &) const
{
    throw std::logic_error("Unexpected storage call");
}
long long Database::save_event(const SensorEvent &) const
{
    throw std::logic_error("Unexpected storage call");
}
bool AlarmRepository::resolve_device_offline_alarm(const std::string &, const std::string &) const
{
    throw std::logic_error("Unexpected storage call");
}
std::optional<Alarm> AlarmRepository::process_event(const SensorEvent &, long long) const
{
    throw std::logic_error("Unexpected storage call");
}
int ingested_events = 0;
std::vector<std::pair<std::string, std::string>> ingested_order;
std::optional<Alarm> AlarmRepository::ingest_event(const SensorEvent &event, bool) const
{
    ++ingested_events;
    ingested_order.emplace_back(event.device_id, event.device_timestamp);
    return std::nullopt;
}
void PushNotificationService::send_alarm_notification(const Alarm &)
{
    throw std::logic_error("Unexpected push call");
}

void require(bool condition, const char *description)
{
    if (!condition)
        throw std::runtime_error(description);
}

int main()
{
    try
    {
#ifdef _WIN32
        _putenv_s("VEDASENTIO_QA_MQTT_PLAINTEXT", "true");
#else
        setenv("VEDASENTIO_QA_MQTT_PLAINTEXT", "true", 1);
#endif
        Database database("unused");
        AlarmRepository alarms("unused");
        MqttClient client("tcp://127.0.0.1:28883", "test", "vedasentio/+/+/event", 1, database, alarms,
                          nullptr);
        client.start("test", "test");
        auto input = std::make_shared<mqtt::message>();
        input->topic = "vedasentio/home_test/sos_test/event";
        input->payload = R"({"timestamp":"2026-11-30T12:00:00Z","event_type":"sos_pressed","value":true})";
        client.message_arrived(input);
        require(ingested_events == 0,
                "Callback must enqueue without accessing DB or waiting for broker RPC locks");
        client.process_pending();
        require(ingested_events == 1, "Existing backend loop must process queued events");

        require(mqtt::test::options.minimum == 1 && mqtt::test::options.maximum == 30,
                "Paho automatic reconnect must use 1-30 seconds");
        require(mqtt::test::options.clean, "Clean session must remain enabled");
        require(mqtt::test::subscriptions == 1 && mqtt::test::subscription_waits == 1,
                "Initial connection must subscribe once and wait for SUBACK");
        client.connection_lost("test outage");
        require(mqtt::test::connects == 1 && mqtt::test::subscriptions == 1,
                "Connection loss must leave reconnect to Paho");
        mqtt::test::notify_connected();
        mqtt::test::notify_connected();
        require(mqtt::test::subscriptions == 3 && mqtt::test::subscription_waits == 1,
                "Each reconnect must subscribe asynchronously");
        require(mqtt::test::topic == "vedasentio/+/+/event" && mqtt::test::qos == 1,
                "Reconnect must preserve topic and QoS");
        mqtt::test::fail_subscription = true;
        mqtt::test::notify_connected();
        mqtt::test::fail_subscription = false;
        mqtt::test::notify_connected();
        require(mqtt::test::subscriptions == 4,
                "Callback must contain subscribe errors and allow later recovery");
        require(!mqtt::test::waited_in_callback, "Callbacks must never wait on tokens");
        client.message_arrived(input);
        client.connection_lost("queued");
        mqtt::test::notify_connected();
        client.process_pending();
        require(ingested_events == 2, "Reconnect must preserve accepted queue entries");
        const auto produce = [&](const std::string &device) {
            for (int i = 0; i < 50; ++i)
            {
                auto item = std::make_shared<mqtt::message>();
                item->topic = "vedasentio/home_test/" + device + "/event";
                const auto second = (i < 10 ? "0" : "") + std::to_string(i);
                item->payload = R"({"timestamp":"2026-11-30T12:00:)" + second +
                                R"(Z","event_type":"sos_pressed","value":true})";
                client.message_arrived(item);
            }
        };
        std::thread producer1(produce, "p0"), producer2(produce, "p1");
        producer1.join();
        producer2.join();
        require(client.pending_count() == 100 && ingested_events == 2, "Concurrent callbacks only enqueue");
        const auto consume = [&]() {
            client.process_pending();
            client.process_pending();
        };
        std::thread consumer1(consume), consumer2(consume);
        consumer1.join();
        consumer2.join();
        require(ingested_events == 102 && client.pending_count() == 0,
                "Concurrent drain must neither lose nor duplicate events");
        std::map<std::string, std::string> previous;
        for (const auto &[device, stamp] : ingested_order)
        {
            if (device == "p0" || device == "p1")
            {
                require(previous[device].empty() || previous[device] < stamp,
                        "Per-device FIFO must be preserved");
                previous[device] = stamp;
            }
        }
        for (int i = 0; i < 257; ++i)
            client.message_arrived(input);
        require(client.pending_count() == 256, "Queue memory must remain bounded");
        bool gap_rejected = false;
        try
        {
            client.process_pending();
        }
        catch (const MqttIngestOverflow &)
        {
            gap_rejected = true;
        }
        require(gap_rejected && ingested_events == 102, "No queued clear may execute after a stream gap");
        client.stop();
        require(client.pending_count() == 0, "Explicit stop must discard and report uncommitted work");
        client.message_arrived(input);
        const auto before_stop = mqtt::test::subscriptions;
        mqtt::test::notify_connected();
        require(client.pending_count() == 0 && mqtt::test::subscriptions == before_stop,
                "Stopped client cannot accept or resubscribe");
        std::cout << "[TEST] MQTT lifecycle: OK (simulated transport, no broker)\n";
        return 0;
    }
    catch (const std::exception &error)
    {
        std::cerr << "[TEST] " << error.what() << '\n';
        return 1;
    }
}
