#include "Database.h"
#include <nlohmann/json.hpp>
#include <pqxx/pqxx>
#include <string>

namespace {
using Json = nlohmann::json;

[[noreturn]] void reject(int status, const char* code, const char* message)
{
    throw RegistryError(status, code, message);
}

void authorize(pqxx::work& tx, long long actor, const std::string& home)
{
    const auto account = tx.exec(
        "SELECT id FROM users WHERE id=$1 AND is_active FOR SHARE",
        pqxx::params{actor});
    if (account.empty()) reject(401, "unauthorized", "Invalid account.");
    if (!home.empty()) {
        const auto role = tx.exec(
            "SELECT role FROM user_homes WHERE user_id=$1 AND home_id=$2 FOR SHARE",
            pqxx::params{actor, home});
        if (role.empty() || role[0][0].as<std::string>() != "owner")
            reject(403, "forbidden", "Owner role required.");
    }
}

Json home_result(pqxx::work& tx, const std::string& home)
{
    const auto rows = tx.exec(
        "SELECT jsonb_build_object('id',id,'name',name,'role','owner',"
        "'created_at',created_at,'revision',revision)::text "
        "FROM homes WHERE id=$1", pqxx::params{home});
    if (rows.empty()) reject(404, "not_found", "Home not found.");
    return Json::parse(rows[0][0].as<std::string>());
}

Json device_result(pqxx::work& tx, const std::string& home, const std::string& device)
{
    const auto rows = tx.exec(R"SQL(
        SELECT jsonb_build_object(
            'home_id',home_id,'id',id,'device_type',device_type,'name',name,
            'room',room,'lifecycle',COALESCE(lifecycle,CASE WHEN is_active THEN 'active' ELSE 'retired' END),
            'connection',CASE WHEN NOT is_active AND COALESCE(lifecycle,'retired')='retired' THEN 'not_applicable'
                WHEN NOT is_active OR last_seen_at IS NULL THEN 'unknown'
                WHEN last_seen_at >= now()-interval '2 minutes' THEN 'online' ELSE 'offline' END,
            'is_active',is_active,'is_online',is_active AND COALESCE(last_seen_at >= now()-interval '2 minutes',false),
            'last_seen_at',last_seen_at,'created_at',created_at,'updated_at',updated_at,
            'firmware_version',firmware_version,'test_status',test_status,'test_provenance',test_provenance,
            'legacy',lifecycle IS NULL,'revocation_pending',revocation_pending,'revision',revision)::text
        FROM devices WHERE home_id=$1 AND id=$2
    )SQL", pqxx::params{home,device});
    if (rows.empty()) reject(404, "not_found", "Device not found.");
    return Json::parse(rows[0][0].as<std::string>());
}
}

nlohmann::json Database::registry_write(long long actor, const std::string& action,
    const std::string& home_id, const std::string& device_id,
    const nlohmann::json& body, const std::string& request_key,
    long long revision) const
{
    pqxx::connection connection(connection_string_);
    pqxx::work tx(connection);
    authorize(tx, actor, home_id);
    const auto scope = action + "/" + home_id + "/" + device_id;
    const auto request = Json{{"body",body},{"revision",revision}}.dump();
    if (!request_key.empty()) {
        tx.exec("INSERT INTO iot_registry_requests(actor_id,scope,request_key,payload) "
            "VALUES ($1,$2,$3::uuid,$4::jsonb) ON CONFLICT DO NOTHING",
            pqxx::params{actor,scope,request_key,request});
        const auto row = tx.exec(
            "SELECT payload=$4::jsonb AS same,response::text FROM iot_registry_requests "
            "WHERE actor_id=$1 AND scope=$2 AND request_key=$3::uuid FOR UPDATE",
            pqxx::params{actor,scope,request_key,request});
        if (!row[0]["same"].as<bool>()) reject(409,"idempotency_conflict","Idempotency key already used with different data.");
        if (!row[0]["response"].is_null()) {
            auto result = Json::parse(row[0]["response"].as<std::string>());
            if (action == "create_home") authorize(tx, actor, result.at("id").get<std::string>());
            tx.commit();
            return result;
        }
    }

    auto home = home_id;
    auto device = device_id;
    Json result;
    std::string reason;
    if (action == "create_home") {
        const auto row = tx.exec(
            "INSERT INTO homes(id,name) VALUES ('home_'||replace(gen_random_uuid()::text,'-',''),$1) RETURNING id",
            pqxx::params{body.at("name").get<std::string>()});
        home = row[0][0].as<std::string>();
        tx.exec("INSERT INTO user_homes(user_id,home_id,role) VALUES($1,$2,'owner')",
            pqxx::params{actor,home});
        result = home_result(tx,home);
    } else if (action == "edit_home") {
        const auto row = tx.exec("SELECT revision FROM homes WHERE id=$1 FOR UPDATE",pqxx::params{home});
        if (row.empty()) reject(404,"not_found","Home not found.");
        if (row[0][0].as<long long>() != revision) reject(409,"revision_conflict","Home revision changed.");
        tx.exec("UPDATE homes SET name=$2,revision=revision+1 WHERE id=$1",
            pqxx::params{home,body.at("name").get<std::string>()});
        result = home_result(tx,home);
    } else if (action == "create_device") {
        const auto row = tx.exec(
            "INSERT INTO devices(home_id,id,device_type,name,room,is_active,lifecycle) "
            "VALUES($1,'device_'||replace(gen_random_uuid()::text,'-',''),$2,$3,$4,false,'pending') RETURNING id",
            pqxx::params{home,body.at("device_type").get<std::string>(),body.at("name").get<std::string>(),
                         body.value("room",std::string{})});
        device = row[0][0].as<std::string>();
        result = device_result(tx,home,device);
    } else if (action == "edit_device" || action == "retire_device") {
        const auto row = tx.exec(
            "SELECT revision,COALESCE(lifecycle,CASE WHEN is_active THEN 'active' ELSE 'retired' END) AS state "
            "FROM devices WHERE home_id=$1 AND id=$2 FOR UPDATE", pqxx::params{home,device});
        if (row.empty()) reject(404,"not_found","Device not found.");
        if (row[0]["revision"].as<long long>() != revision) reject(409,"revision_conflict","Device revision changed.");
        const auto state = row[0]["state"].as<std::string>();
        if (state=="retired") reject(409,"invalid_state","Device is retired.");
        if (action=="edit_device") {
            tx.exec("UPDATE devices SET name=CASE WHEN $3::boolean THEN $4 ELSE name END,"
                "room=CASE WHEN $5::boolean THEN $6 ELSE room END,revision=revision+1,updated_at=now() "
                "WHERE home_id=$1 AND id=$2",pqxx::params{home,device,body.contains("name"),
                body.value("name",std::string{}),body.contains("room"),body.value("room",std::string{})});
        } else {
            reason=body.at("reason").get<std::string>();
            // Deny ingest in this transaction; #74 reconciles the broker revoke.
            // Pending devices can already have partially granted credentials.
            tx.exec("UPDATE devices SET is_active=false,lifecycle='retired',"
                "revocation_pending=($3 OR EXISTS(SELECT 1 FROM device_mqtt_credentials c WHERE c.home_id=$1 AND c.device_id=$2 AND c.state!=\'revoked\')),revision=revision+1,updated_at=now() WHERE home_id=$1 AND id=$2",
                pqxx::params{home,device,state!="pending"});
        }
        result=device_result(tx,home,device);
    } else {
        reject(400,"invalid_action","Unknown registry command.");
    }

    tx.exec("INSERT INTO iot_registry_audit(actor_id,home_id,device_id,action,reason) "
        "VALUES($1,$2,NULLIF($3,''),$4,NULLIF($5,''))",pqxx::params{actor,home,device,action,reason});
    if (!request_key.empty()) {
        tx.exec("UPDATE iot_registry_requests SET response=$4::jsonb "
            "WHERE actor_id=$1 AND scope=$2 AND request_key=$3::uuid",
            pqxx::params{actor,scope,request_key,result.dump()});
    }
    tx.commit();
    return result;
}
