#pragma once
#include "FirmwareCore.h"

void initDoorSensor(int pin);
firmware::Snapshot sampleDoor();
