#include "DeviceSecurityService.h"
#include "MqttSecurityPolicy.h"
#include <algorithm>
#include <pqxx/pqxx>
#include <sodium.h>
#include <stdexcept>
#include <utility>
#include <array>

namespace
{
void validate_ids(const std::string &home, const std::string &device)
{
    const auto valid = [](const std::string &id) {
        return !id.empty() && id.size() <= 64 && std::all_of(id.begin(), id.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' ||
                   c == '-';
        });
    };
    if (!valid(home) || !valid(device))
        throw std::runtime_error("Invalid MQTT identity identifiers.");
}
std::string random_hex(std::size_t size)
{
    std::string bytes(size, '\0'), hex(size * 2 + 1, '\0');
    randombytes_buf(bytes.data(), bytes.size());
    sodium_bin2hex(hex.data(), hex.size(), reinterpret_cast<const unsigned char *>(bytes.data()),
                   bytes.size());
    sodium_memzero(bytes.data(), bytes.size());
    hex.pop_back();
    return hex;
}
std::string context(const std::string &home, const std::string &device)
{
    return "mqtt-device-v1/" + home + "/" + device;
}
pqxx::result lock_device(pqxx::work &tx, const std::string &home, const std::string &device)
{
    auto rows = tx.exec(
        "SELECT lifecycle,revocation_pending,device_type FROM devices WHERE home_id=$1 AND id=$2 FOR UPDATE",
        pqxx::params{home, device});
    if (rows.empty())
        throw std::runtime_error("Device not found.");
    return rows;
}
} // namespace
std::string pairing_hash(const std::string &secret)
{
    std::array<unsigned char, crypto_generichash_BYTES> digest{};
    crypto_generichash(digest.data(), digest.size(),
                       reinterpret_cast<const unsigned char *>(secret.data()), secret.size(), nullptr, 0);
    std::string hex(digest.size() * 2 + 1, '\0');
    sodium_bin2hex(hex.data(), hex.size(), digest.data(), digest.size());
    hex.pop_back();
    return hex;
}
DeviceSecurityService::DeviceSecurityService(std::string connection, const CryptoService &crypto,
                                             BrokerSecurity &broker)
    : connection_(std::move(connection)), crypto_(crypto), broker_(broker)
{
}

std::string DeviceSecurityService::begin_pairing(long long owner, const std::string &home,
                                                  const std::string &device)
{
    validate_ids(home, device);
    pqxx::connection conn(connection_);
    pqxx::work tx(conn);
    const auto role = tx.exec("SELECT 1 FROM user_homes WHERE user_id=$1 AND home_id=$2 AND role='owner'",
                              pqxx::params{owner, home});
    if (role.empty()) throw std::runtime_error("Owner role required.");
    auto secret = random_hex(32);
    const auto inserted = tx.exec("INSERT INTO device_pairing_sessions(home_id,device_id,secret_hash,expires_at) "
            "VALUES($1,$2,$3,now()+interval '10 minutes') ON CONFLICT(home_id,device_id) "
            "DO UPDATE SET secret_hash=EXCLUDED.secret_hash,expires_at=EXCLUDED.expires_at,"
            "attempts=0,consumed_at=NULL WHERE device_pairing_sessions.consumed_at IS NOT NULL OR "
            "device_pairing_sessions.expires_at<=now() RETURNING home_id",
            pqxx::params{home, device, pairing_hash(secret)});
    if (inserted.empty()) throw std::runtime_error("Pairing session already exists.");
    const auto row = lock_device(tx, home, device);
    if (row[0]["lifecycle"].is_null() || row[0]["lifecycle"].as<std::string>() != "pending" ||
        row[0]["revocation_pending"].as<bool>())
        throw std::runtime_error("Device is not pending.");
    tx.commit();
    return secret;
}

DeviceCredentials DeviceSecurityService::claim_pairing(const std::string &home, const std::string &device,
                                                        const std::string &secret)
{
    validate_ids(home, device);
    pqxx::connection conn(connection_);
    pqxx::work tx(conn);
    const auto device_row = tx.exec("SELECT lifecycle,revocation_pending FROM devices WHERE home_id=$1 AND id=$2",
                                    pqxx::params{home, device});
    const auto session = tx.exec("SELECT secret_hash,attempts,expires_at>now() AS valid,consumed_at "
                                 "FROM device_pairing_sessions WHERE home_id=$1 AND device_id=$2 FOR UPDATE",
                                 pqxx::params{home, device});
    if (session.empty() || !session[0]["consumed_at"].is_null() || !session[0]["valid"].as<bool>() ||
        session[0]["attempts"].as<int>() >= 5 || device_row.empty() || device_row[0]["lifecycle"].is_null() ||
        device_row[0]["lifecycle"].as<std::string>() != "pending" ||
        device_row[0]["revocation_pending"].as<bool>())
        throw std::runtime_error("Pairing unavailable.");
    const auto provided = pairing_hash(secret);
    const auto expected = session[0]["secret_hash"].as<std::string>();
    if (secret.size() != 64 || sodium_memcmp(provided.data(), expected.data(), expected.size()) != 0)
    {
        tx.exec("UPDATE device_pairing_sessions SET attempts=attempts+1 WHERE home_id=$1 AND device_id=$2",
                pqxx::params{home, device});
        tx.commit();
        throw std::runtime_error("Pairing unavailable.");
    }
    // Keep the session row locked while the existing #74 provisioning performs
    // its durable intent and broker ACK. On failure it remains retryable.
    auto credentials = provision(home, device);
    tx.exec("UPDATE device_pairing_sessions SET consumed_at=now() WHERE home_id=$1 AND device_id=$2",
            pqxx::params{home, device});
    tx.commit();
    return credentials;
}

DeviceCredentials DeviceSecurityService::provision(const std::string &home, const std::string &device)
{
    validate_ids(home, device);
    {
        pqxx::connection conn(connection_);
        pqxx::work tx(conn);
        const auto row = lock_device(tx, home, device);
        const auto state = row[0]["lifecycle"].is_null() ? "legacy" : row[0]["lifecycle"].as<std::string>();
        if (state == "retired" || row[0]["revocation_pending"].as<bool>())
            throw std::runtime_error("Retired device cannot be provisioned.");
        if (!profile_allows_event(row[0]["device_type"].as<std::string>(), "heartbeat"))
            throw std::runtime_error("Unsupported device profile.");
        const auto existing =
            tx.exec("SELECT username FROM device_mqtt_credentials WHERE home_id=$1 AND device_id=$2",
                    pqxx::params{home, device});
        if (existing.empty())
        {
            if (state != "pending")
                throw std::runtime_error("Only pending devices can acquire a new identity.");
            auto secret = random_hex(32);
            const auto encrypted = crypto_.encrypt_field(secret, context(home, device));
            sodium_memzero(secret.data(), secret.size());
            tx.exec("INSERT INTO device_mqtt_credentials(home_id,device_id,username,secret_ciphertext,state) "
                    "VALUES($1,$2,$3,$4,'pending')",
                    pqxx::params{home, device, "vs_device_" + random_hex(16), encrypted});
        }
        tx.commit(); // Durable intent precedes any broker operation.
    }
    reconcile(home, device);
    pqxx::connection conn(connection_);
    pqxx::work tx(conn);
    const auto device_row = lock_device(tx, home, device);
    if (device_row[0]["lifecycle"].as<std::string>() == "retired" ||
        device_row[0]["revocation_pending"].as<bool>())
        throw std::runtime_error("Device was retired during provisioning.");
    const auto row = tx.exec("SELECT username,secret_ciphertext FROM device_mqtt_credentials WHERE "
                             "home_id=$1 AND device_id=$2 AND state='ready'",
                             pqxx::params{home, device});
    if (row.empty())
        throw std::runtime_error("Provisioning is incomplete.");
    DeviceCredentials result{
        row[0]["username"].as<std::string>(),
        crypto_.decrypt_field(row[0]["secret_ciphertext"].as<std::string>(), context(home, device))};
    tx.commit();
    return result;
}

void DeviceSecurityService::reconcile(const std::string &home, const std::string &device)
{
    validate_ids(home, device);
    pqxx::connection conn(connection_);
    pqxx::work tx(conn);
    // Same row lock order as retire and ingest. No enable can overtake a committed retire.
    const auto device_row = lock_device(tx, home, device);
    const auto row = tx.exec("SELECT username,secret_ciphertext,state FROM device_mqtt_credentials WHERE "
                             "home_id=$1 AND device_id=$2 FOR UPDATE",
                             pqxx::params{home, device});
    const bool retired =
        !device_row[0]["lifecycle"].is_null() && device_row[0]["lifecycle"].as<std::string>() == "retired";
    if (retired || device_row[0]["revocation_pending"].as<bool>())
    {
        if (!row.empty() && row[0]["state"].as<std::string>() != "revoked")
        {
            broker_.revoke(row[0]["username"].as<std::string>());
            tx.exec(
                "UPDATE device_mqtt_credentials SET state='revoked',secret_ciphertext=NULL,updated_at=now() "
                "WHERE home_id=$1 AND device_id=$2",
                pqxx::params{home, device});
        }
        // Legacy has no identity on the secure broker and is denied by strict ingest.
        tx.exec("UPDATE devices SET revocation_pending=false WHERE home_id=$1 AND id=$2",
                pqxx::params{home, device});
    }
    else if (!row.empty() && row[0]["state"].as<std::string>() == "pending")
    {
        if (device_row[0]["lifecycle"].is_null() || device_row[0]["lifecycle"].as<std::string>() != "pending")
            throw std::runtime_error("Unexpected provisioning lifecycle.");
        DeviceCredentials credentials{
            row[0]["username"].as<std::string>(),
            crypto_.decrypt_field(row[0]["secret_ciphertext"].as<std::string>(), context(home, device))};
        try
        {
            broker_.grant(home, device, credentials);
        }
        catch (...)
        {
            sodium_memzero(credentials.password.data(), credentials.password.size());
            throw;
        }
        sodium_memzero(credentials.password.data(), credentials.password.size());
        tx.exec("UPDATE device_mqtt_credentials SET state='ready',updated_at=now() WHERE home_id=$1 AND "
                "device_id=$2",
                pqxx::params{home, device});
        tx.exec("UPDATE devices SET "
                "lifecycle='paired',is_active=true,last_seen_at=NULL,revision=revision+1,updated_at=now() "
                "WHERE home_id=$1 AND id=$2",
                pqxx::params{home, device});
    }
    tx.commit(); // Failed/uncertain broker ACK leaves the committed intent pending.
}
void DeviceSecurityService::reconcile_pending()
{
    pqxx::connection conn(connection_);
    pqxx::read_transaction tx(conn);
    const auto rows = tx.exec(
        "SELECT d.home_id,d.id FROM devices d LEFT JOIN device_mqtt_credentials c ON "
        "c.home_id=d.home_id AND c.device_id=d.id "
        "WHERE d.revocation_pending OR c.state='pending' "
        "ORDER BY d.revocation_pending DESC,COALESCE(c.updated_at,d.updated_at),d.home_id,d.id LIMIT 1");
    for (const auto &row : rows)
    {
        // One failed identity must not starve revocation of the others.
        try
        {
            reconcile(row[0].as<std::string>(), row[1].as<std::string>());
        }
        catch (...)
        {
            // Rotate failed work so one bad identity cannot starve other revocations.
            pqxx::connection retry_conn(connection_);
            pqxx::work retry(retry_conn);
            retry.exec(
                "UPDATE device_mqtt_credentials SET updated_at=now() WHERE home_id=$1 AND device_id=$2",
                pqxx::params{row[0].as<std::string>(), row[1].as<std::string>()});
            retry.commit();
        }
    }
}
