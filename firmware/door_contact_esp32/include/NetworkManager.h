#pragma once
#include <PubSubClient.h>
#include "FirmwareCore.h"

// Only the network task may call these functions.
void initNetwork(const firmware::Config& config);
// True only on a newly established MQTT connection.
bool updateNetwork();
bool isWifiConnected();
bool isMqttConnected();
PubSubClient& getMqttClient();
