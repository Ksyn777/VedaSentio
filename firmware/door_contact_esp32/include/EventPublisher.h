#pragma once
#include "FirmwareCore.h"

bool publishHeartbeat(const firmware::Config& config);
bool sendSensorEvent(const firmware::Config& config, bool active);
