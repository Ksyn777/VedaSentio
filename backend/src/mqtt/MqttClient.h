#pragma once

#include <mqtt/async_client.h>

#include "../model/SensorEvent.h"
#include <atomic>
#include <deque>
#include <mutex>
#include <stdexcept>
#include <string>

class AlarmRepository;
class Database;
class PushNotificationService;

class MqttIngestOverflow : public std::runtime_error
{
  public:
    MqttIngestOverflow()
        : std::runtime_error("MQTT stream continuity lost; backend must stop and be inspected.")
    {
    }
};

class MqttClient final : public virtual mqtt::callback
{
  public:
    MqttClient(std::string server_address, std::string client_id, std::string topic_filter, int qos,
               Database &database, AlarmRepository &alarms, PushNotificationService *push_notifications);

    ~MqttClient();
    void stop() noexcept;
    std::size_t pending_count() const;
    long long observation_epoch() const { return observation_epoch_.load(); }
    bool observation_ready(long long epoch) const {
        return accepting_.load() && !stopped_.load() && !overflowed_.load() &&
               observation_epoch_.load()==epoch && confirmed_epoch_.load()==epoch;
    }

    void start(const std::string &username, const std::string &password);

    // Called by the existing backend loop, never from a Paho callback.
    void process_pending();

    void connected(const std::string &cause) override;

    void connection_lost(const std::string &cause) override;

    void message_arrived(mqtt::const_message_ptr message) override;

  private:
    mutable std::mutex pending_mutex_;
    std::mutex processing_mutex_;
    std::atomic<bool> accepting_{true};
    std::atomic<bool> stopped_{false};
    std::atomic<bool> overflowed_{false};
    // Any detected gap invalidates the sampled activity window, not the alarm path.
    std::atomic<long long> observation_epoch_{0};
    std::atomic<long long> confirmed_epoch_{-1};
    std::deque<SensorEvent> pending_;
    static constexpr std::size_t MAX_PENDING_EVENTS = 256;
    std::string server_address_;
    std::string topic_filter_;
    int qos_;
    Database &database_;
    AlarmRepository &alarms_;
    PushNotificationService *push_notifications_;
    mqtt::async_client client_;
    // Paho also calls connected() for the initial connection. start() owns
    // that subscription and waits for SUBACK outside the callback thread.
    std::atomic<bool> first_connection_{true};
};
