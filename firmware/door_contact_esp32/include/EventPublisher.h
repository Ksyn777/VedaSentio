#pragma once
#include "FirmwareCore.h"

bool publishHeartbeat(const firmware::Config& config);
bool sendDoorEvent(const firmware::Config& config, bool doorOpen);
