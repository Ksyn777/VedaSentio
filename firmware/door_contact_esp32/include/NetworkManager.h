#pragma once
#include <PubSubClient.h>
#include "FirmwareCore.h"

// Only the network task may call these functions.
void initNetwork(const firmware::Config& config);
void updateNetwork();
bool isWifiConnected();
bool isMqttConnected();
PubSubClient& getMqttClient();
