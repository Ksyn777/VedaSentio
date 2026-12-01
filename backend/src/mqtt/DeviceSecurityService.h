#pragma once
#include "../security/CryptoService.h"
#include <string>

struct DeviceCredentials
{
    std::string username;
    std::string password;
};
class BrokerSecurity
{
  public:
    virtual ~BrokerSecurity() = default;
    virtual void grant(const std::string &home, const std::string &device,
                       const DeviceCredentials &credential) = 0;
    virtual void revoke(const std::string &username) = 0;
};

// Internal capability for the authenticated provisioning flow in #75.
// Deliberately not exposed through registry HTTP or a user JWT.
class DeviceSecurityService
{
  public:
    DeviceSecurityService(std::string connection, const CryptoService &crypto, BrokerSecurity &broker);
    DeviceCredentials provision(const std::string &home, const std::string &device);
    std::string begin_pairing(long long owner, const std::string &home, const std::string &device);
    DeviceCredentials claim_pairing(const std::string &home, const std::string &device,
                                    const std::string &secret);
    void reconcile(const std::string &home, const std::string &device);
    void reconcile_pending();

  private:
    std::string connection_;
    const CryptoService &crypto_;
    BrokerSecurity &broker_;
};
