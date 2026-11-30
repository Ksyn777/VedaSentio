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
    if (first_connection_.exchange(false))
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

void MqttClient::message_arrived(mqtt::const_message_ptr message) {
    try {
        if (message->is_retained()) throw std::runtime_error("Retained event rejected.");
        auto event=parse_sensor_event(message->get_topic(),message->to_string());
        std::lock_guard<std::mutex> lock(pending_mutex_);
        if (pending_.size()>=MAX_PENDING_EVENTS) {
            std::cerr<<"[MQTT] Ingest queue full; event not accepted. No storage receipt was issued.\n";
            return;
        }
        pending_.push_back(std::move(event));
    } catch (...) {
        std::cerr<<"[MQTT] Invalid event rejected.\n";
    }
}

void MqttClient::process_pending() {
    for (int count=0;count<32;++count) {
        SensorEvent event;
        {
            std::lock_guard<std::mutex> lock(pending_mutex_);
            if (pending_.empty()) return;
            event=std::move(pending_.front());
            pending_.pop_front();
        }
        try {
            const auto alarm=alarms_.ingest_event(event,mqtt_plaintext_qa());
            if (alarm && push_notifications_) {
                try { push_notifications_->send_alarm_notification(*alarm); }
                catch (...) { std::cerr<<"[PUSH] Alarm saved, but delivery unavailable.\n"; }
            }
        } catch (...) {
            std::cerr<<"[EVENT] Invalid or unauthorized event rejected, or storage unavailable.\n";
        }
    }
}
