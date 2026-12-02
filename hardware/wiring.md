# VedaSentio R0 — electrical interconnections (SELV only)

## Design status and power
Current firmware [DoorSensor.cpp](../firmware/door_contact_esp32/src/DoorSensor.cpp) uses GPIO19, INPUT_PULLUP, 200 ms debounce, HIGH=open. PlatformIO esp32dev does not identify the physical clone pinout. Other GPIOs below are PROPOSED mapping, not verified firmware assignments. Compare #76/#77 and actual board labels/datasheets before wiring. Never use GPIO number as physical header position.

For bench demo power each ESP32 independently by regulated 5 V USB through its own board USB socket. Use one supply route only; no simultaneous USB plus 5V/VIN/3V3 feed. GPIO logic 3.3 V, never 5 V. Reference for original board (clone must be checked): https://docs.espressif.com/projects/esp-dev-kits/en/latest/esp32/esp32-devkitc/user_guide.html .
Optional AA case: 4×AA holder, matched alkaline/NiMH cells, keyed polarity, switch and protection, converter specified for full loaded cell voltage range and regulated 5 V output (buck-boost as required), ≥1 A transient capability candidate; feed USB only. No USB charging of cells, no bare cells directly to ESP32. Verify actual converter limits, cutoff, load transients, temperature and current before integration; runtime not claimed. No AA pack use with mains detector. Wired USB bench is reference; AA is optional pending validation.

## Common input circuit (one per node)
```text
ESP32 3V3 --- 10k ohm ---+--- 1k ohm --- SIG --- [isolated dry contact] --- ESP32 GND
                         |
                        GPIO
                         |
                       100nF (optional after measurement)
                         |
                        GND
```
External 10k pull-up and firmware INPUT_PULLUP may coexist; optional capacitor is from GPIO to GND (not in series), place near MCU. Signal and GND twisted pair, local short wiring only; external cabling/ESD/surge needs separate validation, add suitable protection before field use. Dry contact must support low-current 3.3 V switching. Verify with ohmmeter disconnected from any powered circuit. No powered output, 5 V, mains, or unknown signal on GPIO. Open contact HIGH; closed LOW. For smoke/CO/gas use an approved electrically isolated potential-free relay accessory and only accessible SELV contact terminals permitted by its manufacturer; no detector supply/GND shared, no opening certified alarm, no mains work.

| Device | GPIO | External wiring | Event on change |
|---|---:|---|---|
| door_contact | 19 confirmed | MC-38 style reed or equivalent; contact closed with magnet near; verify continuity | HIGH door_opened / LOW door_closed |
| sos_button | 25 proposed | momentary NO pushbutton COM/NO | LOW sos_pressed once; release does not clear alarm |
| flood | 26 proposed | dry-contact external leak sensor or float switch for bench demo, closes when water present | LOW flood_detected / HIGH flood_cleared (only verified normal state) |
| smoke | 27 proposed | certified alarm's approved isolated relay accessory COM + selected contact | smoke_detected / smoke_cleared |
| co | 27 proposed | same isolated interface, independent device | co_detected / co_cleared |
| gas | 27 proposed | same isolated interface, independent device | gas_detected / gas_cleared |

Each row is an INDEPENDENT ESP32, so GPIO27 reuse is intentional. Relay polarity/fail state must be measured and configured according to vendor; if possible use a supervised interface for cable cut/power loss, otherwise report the limitation. A two-wire unsupervised input cannot distinguish broken cable from open contact; HIGH does not necessarily prove safety. On SOS, acknowledgement is not resolution; explicit agreed clear signal/workflow required, see #77. For flood no continuously powered bare electrodes; if a powered sensor is selected later, design verified level conversion/isolation and calibration separately. Do not use MQ modules as primary smoke/CO/gas detectors.

## Topology
```mermaid
flowchart TD
  A[Dry reed contact] --> D[ESP32 GPIO19]
  B[NO SOS button] --> S[ESP32 GPIO25]
  C[Remote dry leak contact] --> F[ESP32 GPIO26]
  E[Certified alarm + approved isolated relay] --> I[Separate ESP32 GPIO27]
  D --> R[Home Wi-Fi router]
  S --> R
  F --> R
  I --> R
  R -->|MQTT TLS target| M[Central Mosquitto]
  M --> P[C++20 backend and PostgreSQL]
  P -->|HTTPS target and optional FCM| T[Flutter caregiver]
```
Topic vedasentio/{home_id}/{device_id}/event, event value true for alarm/open and false for clear/closed. SOS release is not sos_resolved. Heartbeat independent; device_offline is backend generated. See [contract](../docs/architecture-mqtt.md), #72, #74, #75. No public plaintext MQTT; target TLS and individually provisioned credentials. No gateway required.

## Physical acceptance after #83
1. Measure power off contact resistance in both states, inspect pinout, continuity and absence of shorts. Verify voltage before connecting GPIO.
2. Bench USB power, measure 3V3 and input logic at GPIO; dry switch events, bounce, held button, restart, cable disconnect, reconnection. Confirm actual firmware GPIO/profile.
3. Register device normally, pair via agreed mechanism, verify heartbeat, event → database → REST → Flutter and optional actual FCM. Verify alarm lifecycle, duplicate handling, no false clear from acknowledgement or offline.
4. Check cable routing, assembly, current/peak load, thermal behavior, Wi-Fi range and outage recovery with case open/closed; record evidence and limitations. For certified devices use only manufacturer test function/approved relay test or isolated switch simulation; never generate toxic gas, CO or smoke.
5. Record results in #84; do not claim physical PASS based on CAD or simulation.
