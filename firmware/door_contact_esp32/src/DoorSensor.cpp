#include "DoorSensor.h"
#include <Arduino.h>

namespace {
int input_pin = 19;
constexpr int reset_pin = 18;
bool active_high = true;
firmware::Profile profile = firmware::Profile::door;
firmware::DebouncedInput input(200), reset_input(2000);
firmware::SosLatch sos;
}

void initInput(const firmware::Config& config) {
    // Invalid configurations still use a safe default input for the bench.
    input_pin = 19;
    profile = config.profile;
    active_high = config.active_high;
    pinMode(input_pin, profile == firmware::Profile::pir ? INPUT : INPUT_PULLUP);
    if (profile == firmware::Profile::sos) pinMode(reset_pin, INPUT_PULLUP);
}

firmware::Snapshot sampleInput() {
    const auto now = millis();
    const auto sample = input.sample((digitalRead(input_pin) == HIGH) == active_high, now);
    if (profile != firmware::Profile::sos) return sample;
    const auto reset = reset_input.sample(digitalRead(reset_pin) == LOW, now);
    return sos.update(sample, reset);
}
