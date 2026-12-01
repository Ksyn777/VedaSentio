#include "DoorSensor.h"
#include <Arduino.h>

namespace {
int input_pin = 19;
firmware::DebouncedInput input(200);
}

void initDoorSensor(int pin) {
    input_pin = pin;
    pinMode(input_pin, INPUT_PULLUP);
}

firmware::Snapshot sampleDoor() {
    return input.sample(digitalRead(input_pin) == HIGH, millis());
}
