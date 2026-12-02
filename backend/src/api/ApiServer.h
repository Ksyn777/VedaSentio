#pragma once

#include <string>

class AlarmRepository;
class Database;
class JwtService;
class UserRepository;
class DeviceSecurityService;

class ApiServer
{
public:
    ApiServer(
        Database& database,
        UserRepository& users,
        JwtService& jwt,
        AlarmRepository& alarms,
        DeviceSecurityService* device_security = nullptr
    );

    void start(
        const std::string& host,
        int port
    );

private:
    Database& database_;
    UserRepository& users_;
    JwtService& jwt_;
    AlarmRepository& alarms_;
    DeviceSecurityService* device_security_;
};
