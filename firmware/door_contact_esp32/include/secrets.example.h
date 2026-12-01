#pragma once
#include "FirmwareCore.h"

// Copy to ignored include/secrets.h. Fill locally, then flash over USB.
// This example intentionally cannot connect.
static const firmware::Config firmwareConfig{
    "CHANGE_ME", // Wi-Fi SSID
    "CHANGE_ME", // Wi-Fi password
    "broker.example.invalid", // DNS name matching the TLS certificate
    8883,
    "CHANGE_ME", // CA certificate PEM, not the private key
    "home_CHANGE_ME",
    "device_CHANGE_ME",
    "CHANGE_ME", // MQTT username (also client ID, from local claim)
    "CHANGE_ME", // MQTT password from local claim
    19, // GPIO for bench input
    firmware::Profile::door, // door, sos, flood, pir (digital profiles)
    true // active-high for existing normally-closed door contact
};
