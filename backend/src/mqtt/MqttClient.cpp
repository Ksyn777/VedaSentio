#include "MqttClient.h"
#include "SensorEventParser.h"
#include "MqttTls.h"

#include "../alarms/AlarmRepository.h"
#include "../database/Database.h"
#include "../push/PushNotificationService.h"

#include <chrono>
#include <exception>
#include <iostream>
#include <utility>

MqttClient::MqttClient(
    std::string server_address,
    std::string client_id,
    std::string topic_filter,
    int qos,
    Database& database,
    AlarmRepository& alarms,
    PushNotificationService* push_notifications
)
    : server_address_(
          std::move(
              server_address
          )
      ),
      topic_filter_(
          std::move(
              topic_filter
          )
      ),
      qos_(
          qos
      ),
      database_(
          database
      ),
      alarms_(
          alarms
      ),
      push_notifications_(
          push_notifications
      ),
      client_(
          server_address_,
          std::move(
              client_id
          )
      )
{
    client_.set_callback(
        *this
    );
}

void MqttClient::start(
    const std::string& username,
    const std::string& password
)
{
    auto connection_options =
        mqtt::connect_options_builder()
            .user_name(
                username
            )
            .password(
                password
            )
            .clean_session(
                true
            )
            .automatic_reconnect(
                std::chrono::seconds(1),
                std::chrono::seconds(30)
            )
            .finalize();

    configure_mqtt_tls(connection_options,server_address_);

    std::cout
        << "[MQTT] Connecting to "
        << server_address_
        << "...\n";

    client_
        .connect(
            connection_options
        )
        ->wait();

    std::cout
        << "[MQTT] Connected.\n";

    client_
        .subscribe(
            topic_filter_,
            qos_
        )
        ->wait();

    std::cout
        << "[MQTT] Subscribed: "
        << topic_filter_
        << '\n';
}

void MqttClient::connected(const std::string&)
{
    if (!accepting_.load() || first_connection_.exchange(false))
    {
        return;
    }

    try
    {
        // Never wait inside a Paho callback: SUBACK is processed there too.
        client_.subscribe(topic_filter_, qos_);
        std::cout << "[MQTT] Subscription requested: " << topic_filter_ << '\n';
    }
    catch (const mqtt::exception& error)
    {
        std::cerr << "[MQTT] Subscription request failed: " << error.what() << '\n';
    }
}

void MqttClient::connection_lost(
    const std::string& cause
)
{
    ++observation_epoch_;
    std::cerr
        << "[MQTT] Connection lost";

    if (!cause.empty())
    {
        std::cerr
            << ": "
            << cause;
    }

    std::cerr
        << "\n[MQTT] Automatic reconnect is enabled.\n";
}

void MqttClient::message_arrived(mqtt::const_message_ptr message)
{
    try
    {
        if (message->is_retained())
            throw std::runtime_error("Retained event rejected.");
        auto event = parse_sensor_event(message->get_topic(), message->to_string());
        std::lock_guard<std::mutex> lock(pending_mutex_);
        if (!accepting_.load())
            return;
        if (pending_.size() >= MAX_PENDING_EVENTS)
        {
            overflowed_ = true;
            accepting_ = false;
            std::cerr << "[MQTT] FATAL: ingest queue overflow; stream continuity lost, including possible "
                         "critical alarms. Backend stop required.\n";
            return;
        }
        pending_.push_back(std::move(event));
    }
    catch (...)
    {
        std::cerr << "[MQTT] Invalid event rejected.\n";
    }
}

void MqttClient::process_pending()
{
    std::lock_guard<std::mutex> consumer(processing_mutex_);
    for (int count = 0; count < 32; ++count)
    {
        SensorEvent event;
        {
            std::lock_guard<std::mutex> lock(pending_mutex_);
            if (overflowed_.load())
                throw MqttIngestOverflow();
            if (pending_.empty())
                return;
            event = std::move(pending_.front());
            pending_.pop_front();
        }
        try
        {
            const auto epoch = observation_epoch_.load();
            const auto alarm = alarms_.ingest_event(event, mqtt_plaintext_qa());
            if (event.event_type == "heartbeat" && observation_epoch_.load()==epoch)
                confirmed_epoch_.store(epoch);
            if (alarm && push_notifications_)
            {
                try
                {
                    push_notifications_->send_alarm_notification(*alarm);
                }
                catch (...)
                {
                    std::cerr << "[PUSH] Alarm saved, but delivery unavailable.\n";
                }
            }
        }
        catch (...)
        {
            ++observation_epoch_;
            std::cerr << "[EVENT] Invalid or unauthorized event rejected, or storage unavailable.\n";
        }
    }
}

std::size_t MqttClient::pending_count() const
{
    std::lock_guard<std::mutex> lock(pending_mutex_);
    return pending_.size();
}
MqttClient::~MqttClient()
{
    stop();
}
void MqttClient::stop() noexcept
{
    if (stopped_.exchange(true)) return;
    // Never wait for MQTT tokens in a callback. stop is called by its owning thread/destructor.
    accepting_ = false;
    try
    {
        client_.disable_callbacks();
        if (!client_.disconnect()->wait_for(std::chrono::seconds(5)))
            std::cerr << "[MQTT] Disconnect was not confirmed during stop.\n";
    }
    catch (...)
    {
        std::cerr << "[MQTT] Disconnect unavailable during stop.\n";
    }
    std::lock_guard<std::mutex> consumer(processing_mutex_);
    std::lock_guard<std::mutex> lock(pending_mutex_);
    if (!pending_.empty())
        std::cerr << "[MQTT] STOP: " << pending_.size()
                  << " uncommitted events discarded; storage was not confirmed.\n";
    pending_.clear();
}
