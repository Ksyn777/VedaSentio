#!/usr/bin/env bash
set -euo pipefail
out="$1"
mkdir -p "$out"
common=(backend/src/database/Database.cpp backend/src/database/IoTRegistry.cpp
  backend/src/alarms/AlarmRepository.cpp backend/src/users/UserRepository.cpp
  backend/src/auth/JwtService.cpp backend/src/auth/PasswordHasher.cpp backend/src/security/CryptoService.cpp)
security=(backend/src/mqtt/DeviceSecurityService.cpp backend/src/mqtt/DynamicSecurityBroker.cpp
  backend/src/mqtt/MqttTls.cpp backend/src/mqtt/SensorEventParser.cpp)
flags=(-std=c++20 -O1 -g -Wall -Wextra -pthread -Ibackend/src)
libs=(-lpqxx -lpq -lsodium -lpaho-mqttpp3 -lpaho-mqtt3as -lssl -lcrypto -lcpp-httplib)
# Real main/API/MQTT/DB/auth; forbidden Windows FCM transport has a fail-closed QA fixture.
g++ "${flags[@]}" backend/src/main.cpp backend/src/api/ApiServer.cpp backend/src/mqtt/MqttClient.cpp \
  backend/tools/mqtt_security_push_disabled.cpp "${common[@]}" "${security[@]}" "${libs[@]}" -o "$out/vedasentio_backend"
g++ "${flags[@]}" backend/tools/mqtt_security_probe.cpp backend/src/alarms/AlarmRepository.cpp \
  backend/src/security/CryptoService.cpp "${security[@]}" "${libs[@]}" -o "$out/vedasentio_mqtt_security_probe"
g++ "${flags[@]}" backend/tools/create_dev_user.cpp backend/src/users/UserRepository.cpp \
  backend/src/auth/PasswordHasher.cpp backend/src/security/CryptoService.cpp \
  -lpqxx -lpq -lsodium -o "$out/vedasentio_create_dev_user"
