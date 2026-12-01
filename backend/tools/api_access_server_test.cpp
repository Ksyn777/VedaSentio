// CI-only API fixture using real UserRepository, JWT, Database and AlarmRepository.
// Starts a loopback HTTP listener in a disposable PostgreSQL database.
#include "../src/api/ApiServer.h"
#include "../src/auth/JwtService.h"
#include "../src/database/Database.h"
#include "../src/alarms/AlarmRepository.h"
#include "../src/activity/ActivityAnalysis.h"
#include "../src/users/UserRepository.h"
#include "../src/security/CryptoService.h"

#include <pqxx/pqxx>

#include <cstdlib>
#include <iostream>
#include <stdexcept>
#include <string>
#include <utility>

namespace {
std::string required(const char* name) {
    const char* value = std::getenv(name);
    if (!value || !*value)
        throw std::runtime_error(std::string("Missing CI environment: ") + name);
    return value;
}

std::string quote(const std::string& value) {
    std::string result = "'";
    for (char ch : value) {
        if (ch == '\'' || ch == '\\') result += '\\';
        result += ch;
    }
    return result + "'";
}

std::string conninfo() {
    const std::string host = required("VEDASENTIO_DB_HOST");
    const std::string name = required("VEDASENTIO_DB_NAME");
    if (host != "127.0.0.1" || name != "vedasentio_api_ci") {
        throw std::runtime_error("Refusing to use a non-local or non-test database.");
    }
    return "host=" + quote(host) +
           " port=" + quote(required("VEDASENTIO_DB_PORT")) +
           " dbname=" + quote(name) +
           " user=" + quote(required("VEDASENTIO_DB_USER")) +
           " password=" + quote(required("VEDASENTIO_DB_PASSWORD"));
}

void seed_homes(const std::string& connection_string) {
    pqxx::connection conn(connection_string);
    pqxx::work tx(conn);
    tx.exec("INSERT INTO homes(id,name) VALUES('api_home_ci','Owned Test Home'),"
            "('api_other_ci','Other Test Home')");
    tx.exec("INSERT INTO devices(home_id,id,device_type,name) VALUES "
            "('api_home_ci','sos_one','sos_button','SOS One'), "
            "('api_home_ci','sos_two','sos_button','SOS Two'), "
            "('api_other_ci','foreign_door','door_contact','Foreign Door')");
    tx.commit();
}

void seed_users(UserRepository& users) {
    const std::string password = required("VEDASENTIO_API_TEST_PASSWORD");
    const auto make_user = [&](const std::string& email) {
        CreateUserInput input;
        input.email = email;
        input.password = password;
        input.first_name = "CI";
        input.last_name = "Test";
        input.phone = "+48000000000";
        return users.create_user(input);
    };

    auto owner = make_user("api-owner@example.invalid");
    auto caregiver = make_user("api-caregiver@example.invalid");
    auto viewer = make_user("api-viewer@example.invalid");
    auto outsider = make_user("api-outsider@example.invalid");

    users.grant_home_access(owner.id, "api_home_ci", "owner");
    users.grant_home_access(caregiver.id, "api_home_ci", "caregiver");
    users.grant_home_access(viewer.id, "api_home_ci", "viewer");
    users.grant_home_access(outsider.id, "api_other_ci", "owner");
}

void seed_alarms(Database& db, AlarmRepository& alarms) {
    for (const char* device_id : {"sos_one", "sos_two"}) {
        SensorEvent event;
        event.home_id = "api_home_ci";
        event.device_id = device_id;
        event.topic = "vedasentio/api_home_ci/" + event.device_id + "/event";
        event.event_type = "sos_pressed";
        event.value_json = "true";
        event.device_timestamp = "2026-11-22T10:00:00Z";
        event.raw_payload = R"({"timestamp":"2026-11-22T10:00:00Z","event_type":"sos_pressed","value":true})";
        const auto id = db.save_event(event);
        if (!alarms.process_event(event, id).has_value())
            throw std::runtime_error("Could not create CI alarm fixture.");
    }
}

// Controlled-clock synthetic data, confined to this disposable database.
void seed_activity(const std::string& connection_string,UserRepository& users,Database& db) {
    pqxx::connection conn(connection_string);
    pqxx::work tx(conn);
    const long long current=ActivityAnalysis::closed_window(tx);
    tx.exec("INSERT INTO homes(id,name) VALUES ('activity_home_ci','Activity A'),('activity_other_ci','Activity B')");
    tx.exec("INSERT INTO devices(home_id,id,device_type,name) VALUES "
            "('activity_home_ci','door_ci','door_contact','Door'),('activity_other_ci','door_ci','door_contact','Door')");
    auto check=[](bool pass,const char* label){if(!pass)throw std::runtime_error(label);};
    auto seed_window=[&](const std::string& home,long long start,int count,int fault) {
        // fault 1 = missing samples; 2 = process restart; 3 = stream loss.
        tx.exec(R"SQL(
            INSERT INTO activity_observations(home_id,sampled_at,run_id,stream_epoch,door_ids,healthy)
            SELECT $1,to_timestamp($2::bigint+s),
                   CASE WHEN $3::integer=2 AND s>=1800 THEN 9002 ELSE 9001 END,
                   CASE WHEN $3::integer=3 AND s>=1800 THEN 1 ELSE 0 END,
                   '["door_ci"]'::jsonb,true
            FROM generate_series(0,3600,10) s
            WHERE $3::integer<>1 OR s NOT BETWEEN 1700 AND 1900
            ON CONFLICT DO NOTHING
        )SQL",pqxx::params{home,start,fault});
        tx.exec(R"SQL(
            INSERT INTO sensor_events(topic,payload,home_id,device_id,event_type,value,device_timestamp,received_at)
            SELECT 'vedasentio/'||$1||'/door_ci/event','{}',$1,'door_ci',
                   CASE WHEN t=2 THEN 'door_closed' ELSE 'door_opened' END,
                   CASE WHEN t=2 THEN 'false'::jsonb ELSE 'true'::jsonb END,
                   to_timestamp($2::bigint+i*(3600/($3::integer+1))+t),
                   to_timestamp($2::bigint+i*(3600/($3::integer+1))+t)
            FROM generate_series(1,$3::integer) i CROSS JOIN generate_series(0,2) t
        )SQL",pqxx::params{home,start,count});
        ActivityAnalysis::evaluate_window(tx,home,start);
    };
    auto result=[&](const std::string& home,long long start){
        auto rows=tx.exec("SELECT result::text FROM activity_results WHERE home_id=$1 AND window_start=$2",
                          pqxx::params{home,start});
        return nlohmann::json::parse(rows[0][0].as<std::string>());
    };
    const std::string first="activity_home_ci",other="activity_other_ci";
    for(int d=8;d>=2;--d) {
        seed_window(first,current-d*86400,5,0);
        seed_window(other,current-d*86400,10,0);
    }
    check(result(first,current-8*86400)["status"]=="learning","activity cold start");
    seed_window(first,current-86400,0,0);
    check(result(first,current-86400)["reason"]=="low_activity","activity zero openings in normally active window");
    seed_window(first,current-12*3600,5,1);
    seed_window(first,current-8*3600,5,2);
    seed_window(first,current-4*3600,5,3);
    for(int h : {4,8,12})
        check(result(first,current-h*3600)["status"]=="unknown","activity observation fault");
    seed_window(first,current,1,0);
    seed_window(other,current,10,0);
    const auto one=result(first,current),two=result(other,current);
    check(one["reason"]=="low_activity" && one["observed_count"]==1 &&
          one["training_samples"]==7 && one["expected_count_low"]==4,
          "activity exclusion of anomalies and duplicate openings");
    check(two["status"]=="normal" && two["observed_count"]==10 &&
          two["expected_count_low"]==9,"activity home separation");
    ActivityAnalysis::evaluate_window(tx,first,current);
    check(result(first,current)==one,"activity idempotence");
    bool refused=false;
    try {ActivityAnalysis::evaluate_window(tx,first,current+3600);}
    catch(const std::runtime_error&) {refused=true;}
    check(refused,"activity no future window");
    tx.commit();
    CreateUserInput input;
    input.email="activity-owner@example.invalid";
    input.password=required("VEDASENTIO_API_TEST_PASSWORD");
    input.first_name="Activity";input.last_name="CI";input.phone="+48000000000";
    auto owner=users.create_user(input);
    users.grant_home_access(owner.id,first,"owner");
    // Run the real observation entrypoint; previous results remain immutable.
    db.record_activity_observation(false,0);
    pqxx::work read(conn);
    check(read.exec("SELECT count(*) FROM activity_observations WHERE NOT healthy AND home_id='activity_home_ci'")[0][0].as<int>()>0,
          "activity real observation tick");
    read.commit();
    std::cout << "[ACTIVITY-CI] PostgreSQL profile, duplicate, gaps, restart, stream loss, household, idempotence and observation PASS\n";
}

int port() {
    const std::string number = required("VEDASENTIO_API_TEST_PORT");
    try {
        const int p = std::stoi(number);
        if (p < 1024 || p > 65535)
            throw std::runtime_error("Port outside allowed range");
        return p;
    } catch (...) {
        throw std::runtime_error("Invalid CI API port.");
    }
}
}

int main() {
    std::cout << std::unitbuf;
    try {
        const std::string connection_string = conninfo();
        const int listen_port = port();
        CryptoService crypto(
            required("VEDASENTIO_DATA_ENCRYPTION_KEY_B64"),
            required("VEDASENTIO_LOOKUP_HMAC_KEY_B64"));
        JwtService jwt(required("VEDASENTIO_JWT_SIGNING_KEY_B64"));
        Database db(connection_string);
        UserRepository users(connection_string, crypto);
        AlarmRepository alarms(connection_string);
        db.test_connection();
        seed_homes(connection_string);
        seed_users(users);
        seed_alarms(db, alarms);
        seed_activity(connection_string,users,db);

        // A resolved record distinguishes full history from the open-only
        // query without changing the two active alarm fixtures above.
        {
            pqxx::connection conn(connection_string);
            pqxx::work tx(conn);
            tx.exec("INSERT INTO alarms(home_id,device_id,alarm_type,severity,status,"
                    "resolved_at,resolution_source) VALUES "
                    "('api_home_ci','sos_one','sos','critical','resolved',NOW(),'sensor')");
            tx.commit();
        }

        ApiServer server(db, users, jwt, alarms);
        std::cout << "[API-CI] FIXTURES_READY\n";
        server.start("127.0.0.1", listen_port);
        std::cerr << "[API-CI] HTTP server exited unexpectedly.\n";
        return 1;
    } catch (const std::exception& error) {
        std::cerr << "[API-CI] FAILED: " << error.what() << '\n';
        return 1;
    }
}
