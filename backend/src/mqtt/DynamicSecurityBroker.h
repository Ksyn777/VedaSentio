#pragma once
#include "DeviceSecurityService.h"
#include <nlohmann/json_fwd.hpp>
#include <string>

class DynamicSecurityBroker final : public BrokerSecurity
{
  public:
    DynamicSecurityBroker(std::string address, std::string username, std::string password);
    void grant(const std::string &home, const std::string &device,
               const DeviceCredentials &credential) override;
    void revoke(const std::string &username) override;

  private:
    nlohmann::json request(nlohmann::json command, const std::string &accepted_error = "");
    std::string address_;
    std::string username_;
    std::string password_;
};
