// QA linkage adapter; never linked into the Windows production backend.
#include "../src/push/PushNotificationService.h"
#include <stdexcept>
PushNotificationService::PushNotificationService(std::string, std::string)
{
    throw std::runtime_error("FCM is forbidden in isolated MQTT security CI.");
}
void PushNotificationService::send_alarm_notification(const Alarm &)
{
    throw std::runtime_error("FCM is forbidden in isolated MQTT security CI.");
}
