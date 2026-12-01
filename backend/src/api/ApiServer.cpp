#include "ApiServer.h"

#include "../alarms/AlarmRepository.h"
#include "../auth/JwtService.h"
#include "../database/Database.h"
#include "../model/Alarm.h"
#include "../model/User.h"
#include "../users/UserRepository.h"
#include "../mqtt/DeviceSecurityService.h"

#include <httplib.h>

#include <algorithm>
#include <charconv>
#include <nlohmann/json.hpp>

#include <iostream>
#include <optional>
#include <regex>
#include <string>
#include <unordered_map>

namespace
{
constexpr long long ACCESS_TOKEN_LIFETIME_SECONDS =
    3600;

void apply_security_headers(
    httplib::Response& response
)
{
    response.set_header(
        "Cache-Control",
        "no-store"
    );

    response.set_header(
        "Pragma",
        "no-cache"
    );

    response.set_header(
        "X-Content-Type-Options",
        "nosniff"
    );
}

void send_json(
    httplib::Response& response,
    const nlohmann::json& body,
    int status = 200
)
{
    response.status =
        status;

    apply_security_headers(
        response
    );

    response.set_content(
        body.dump(2),
        "application/json; charset=utf-8"
    );
}

nlohmann::json user_to_json(
    const User& user
)
{
    return {
        {"id", user.id},
        {"email", user.email},
        {"first_name", user.first_name},
        {"last_name", user.last_name},
        {"phone", user.phone},
        {"is_active", user.is_active},
        {"created_at", user.created_at}
    };
}

nlohmann::json event_to_json(
    const EventRecord& event
)
{
    nlohmann::json value;

    try
    {
        value =
            nlohmann::json::parse(
                event.value_json
            );
    }
    catch (...)
    {
        value =
            event.value_json;
    }

    return {
        {"id", event.id},
        {"home_id", event.home_id},
        {"device_id", event.device_id},
        {"event_type", event.event_type},
        {"value", value},
        {"device_timestamp", event.device_timestamp},
        {"received_at", event.received_at}
    };
}


nlohmann::json alarm_to_json(
    const Alarm& alarm
)
{
    nlohmann::json body = {
        {"id", alarm.id},
        {"home_id", alarm.home_id},
        {"device_id", alarm.device_id},
        {"alarm_type", alarm.alarm_type},
        {"severity", alarm.severity},
        {"status", alarm.status},
        {"started_at", alarm.started_at},
        {"created_at", alarm.created_at},
        {"updated_at", alarm.updated_at}
    };

    body["source_event_id"] = alarm.source_event_id.has_value()
        ? nlohmann::json(*alarm.source_event_id)
        : nlohmann::json(nullptr);

    body["last_event_id"] = alarm.last_event_id.has_value()
        ? nlohmann::json(*alarm.last_event_id)
        : nlohmann::json(nullptr);

    body["acknowledged_at"] = alarm.acknowledged_at.empty()
        ? nlohmann::json(nullptr)
        : nlohmann::json(alarm.acknowledged_at);

    body["acknowledged_by"] = alarm.acknowledged_by.has_value()
        ? nlohmann::json(*alarm.acknowledged_by)
        : nlohmann::json(nullptr);

    body["resolved_at"] = alarm.resolved_at.empty()
        ? nlohmann::json(nullptr)
        : nlohmann::json(alarm.resolved_at);

    body["resolved_by"] = alarm.resolved_by.has_value()
        ? nlohmann::json(*alarm.resolved_by)
        : nlohmann::json(nullptr);

    body["resolution_source"] = alarm.resolution_source.empty()
        ? nlohmann::json(nullptr)
        : nlohmann::json(alarm.resolution_source);

    return body;
}

std::optional<std::string> home_role(
    long long user_id,
    const std::string& home_id,
    UserRepository& users
)
{
    for (const auto& membership : users.get_home_memberships(user_id))
    {
        if (membership.home_id == home_id)
            return membership.role;
    }

    return std::nullopt;
}

bool require_alarm_management_role(
    const User& user,
    const std::string& home_id,
    httplib::Response& response,
    UserRepository& users
)
{
    const auto role = home_role(user.id, home_id, users);

    if (role.has_value() &&
        (*role == "owner" || *role == "caregiver"))
    {
        return true;
    }

    send_json(
        response,
        {{"error", "Alarm management requires owner or caregiver role."}},
        403
    );

    return false;
}

std::optional<long long> parse_positive_decimal(const std::string& value)
{
    if (value.empty())
        return std::nullopt;

    long long number = 0;
    const auto parsed = std::from_chars(
        value.data(),
        value.data() + value.size(),
        number
    );

    if (parsed.ec != std::errc{} ||
        parsed.ptr != value.data() + value.size() ||
        number <= 0)
    {
        return std::nullopt;
    }

    return number;
}

std::optional<int> parse_query_limit(const std::string& value)
{
    const auto parsed = parse_positive_decimal(value);
    if (!parsed.has_value())
        return std::nullopt;

    return static_cast<int>(std::min(*parsed, 500LL));
}

std::optional<std::string> bearer_token(
    const httplib::Request& request
)
{
    const std::string authorization =
        request.get_header_value(
            "Authorization"
        );

    constexpr const char* prefix =
        "Bearer ";

    const std::string prefix_string =
        prefix;

    if (
        authorization.size() <=
            prefix_string.size() ||
        authorization.compare(
            0,
            prefix_string.size(),
            prefix_string
        ) != 0
    )
    {
        return std::nullopt;
    }

    const std::string token =
        authorization.substr(
            prefix_string.size()
        );

    if (token.empty())
    {
        return std::nullopt;
    }

    return token;
}

std::optional<User> authenticated_user(
    const httplib::Request& request,
    httplib::Response& response,
    UserRepository& users,
    JwtService& jwt
)
{
    const auto token =
        bearer_token(request);

    if (!token.has_value())
    {
        response.set_header(
            "WWW-Authenticate",
            "Bearer"
        );

        send_json(
            response,
            {
                {"error", "Authentication required."}
            },
            401
        );

        return std::nullopt;
    }

    try
    {
        const JwtClaims claims =
            jwt.verify_access_token(
                *token
            );

        const auto user =
            users.get_by_id(
                claims.user_id
            );

        if (
            !user.has_value() ||
            !user->is_active
        )
        {
            response.set_header(
                "WWW-Authenticate",
                "Bearer"
            );

            send_json(
                response,
                {
                    {"error", "Invalid authentication token."}
                },
                401
            );

            return std::nullopt;
        }

        return user;
    }
    catch (...)
    {
        response.set_header(
            "WWW-Authenticate",
            "Bearer"
        );

        send_json(
            response,
            {
                {"error", "Invalid or expired authentication token."}
            },
            401
        );

        return std::nullopt;
    }
}

bool require_home_access(
    const User& user,
    const std::string& home_id,
    httplib::Response& response,
    UserRepository& users
)
{
    if (
        users.has_home_access(
            user.id,
            home_id
        )
    )
    {
        return true;
    }

    send_json(
        response,
        {
            {"error", "Access denied."}
        },
        403
    );

    return false;
}
nlohmann::json registry_device_json(const Device& d)
{
    return {
        {"home_id",d.home_id},{"id",d.id},{"device_type",d.device_type},{"name",d.name},
        {"is_active",d.is_active},{"is_online",d.is_online},
        {"last_seen_at",d.last_seen_at.empty()?nlohmann::json(nullptr):nlohmann::json(d.last_seen_at)},
        {"created_at",d.created_at},{"room",d.room},{"lifecycle",d.lifecycle},
        {"connection",d.connection},{"firmware_version",d.firmware_version.empty()?nlohmann::json(nullptr):nlohmann::json(d.firmware_version)},
        {"test_status",d.test_status},{"test_provenance",d.test_provenance},
        {"updated_at",d.updated_at},{"legacy",d.legacy},
        {"revocation_pending",d.revocation_pending},{"revision",d.revision}
    };
}

bool registry_id(const std::string& id)
{
    static const std::regex pattern("^[A-Za-z0-9_-]{1,64}$");
    return std::regex_match(id,pattern);
}

void registry_text(const nlohmann::json& body, const char* field,
                   std::size_t max_chars, bool allow_empty = false)
{
    if (!body.contains(field) || !body[field].is_string())
        throw RegistryError(400,"invalid_field","Invalid text field.");
    const auto value=body[field].get<std::string>();
    std::size_t count=0;
    bool nonspace=false;
    for (unsigned char ch:value) {
        if (ch<32 || ch==127)
            throw RegistryError(400,"invalid_field","Control characters are not allowed.");
        if ((ch&0xc0)!=0x80) ++count;
        if (ch!=' ') nonspace=true;
    }
    if (count>max_chars || (!allow_empty && !nonspace))
        throw RegistryError(400,"invalid_field","Invalid text length.");
}

nlohmann::json registry_body(const httplib::Request& request,const std::string& action)
{
    if (request.body.size()>8192)
        throw RegistryError(400,"invalid_body","Request body too large.");
    const auto body=nlohmann::json::parse(request.body,nullptr,false);
    if (!body.is_object())
        throw RegistryError(400,"invalid_body","Expected JSON object.");
    for (auto it=body.begin();it!=body.end();++it) {
        const auto& key=it.key();
        const bool valid=action=="retire_device"?key=="reason":
            action=="create_device"?(key=="name"||key=="room"||key=="device_type"):
            action=="edit_device"?(key=="name"||key=="room"):key=="name";
        if (!valid) throw RegistryError(400,"invalid_field","Unexpected field.");
    }
    if (action=="retire_device") {
        registry_text(body,"reason",200);
    } else {
        if (action!="edit_device" || body.contains("name")) registry_text(body,"name",100);
        if (body.contains("room")) registry_text(body,"room",100,true);
        if (action=="edit_device" && body.empty())
            throw RegistryError(400,"invalid_body","At least one field required.");
        if (action=="create_device") {
            registry_text(body,"device_type",64);
            const auto type=body["device_type"].get<std::string>();
            if (type!="door_contact" && type!="sos_button" && type!="flood_sensor" &&
                type!="smoke_detector" && type!="co_detector" && type!="gas_detector" &&
                type!="pir_sensor" && type!="temperature_sensor" && type!="humidity_sensor")
                throw RegistryError(400,"invalid_type","Unsupported device type.");
        }
    }
    return body;
}

void registry_command(Database& db, UserRepository& users, JwtService& jwt,
    const httplib::Request& request, httplib::Response& response,
    const std::string& action, const std::string& home, const std::string& device,
    int success)
{
    const auto user=authenticated_user(request,response,users,jwt);
    if (!user) return;
    try {
        if ((!home.empty()&&!registry_id(home)) || (!device.empty()&&!registry_id(device)))
            throw RegistryError(400,"invalid_id","Invalid resource ID.");
        // Check scope before validation and repeat within the write transaction.
        if (!home.empty()) {
            const auto role=home_role(user->id,home,users);
            if (!role || *role!="owner")
                throw RegistryError(403,"forbidden","Owner role required.");
        }
        const bool idem=action=="create_home"||action=="create_device"||action=="retire_device";
        const bool versioned=action=="edit_home"||action=="edit_device"||action=="retire_device";
        std::string key;
        long long revision=0;
        if (idem) {
            key=request.get_header_value("Idempotency-Key");
            static const std::regex uuid("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$");
            if (!std::regex_match(key,uuid))
                throw RegistryError(400,"invalid_idempotency_key","Idempotency-Key UUID required.");
        }
        if (versioned) {
            const auto tag=request.get_header_value("If-Match");
            if (tag.size()<3 || tag.front()!='"' || tag.back()!='"')
                throw RegistryError(400,"invalid_revision","Quoted If-Match revision required.");
            const auto parsed=parse_positive_decimal(tag.substr(1,tag.size()-2));
            if (!parsed) throw RegistryError(400,"invalid_revision","Invalid revision.");
            revision=*parsed;
        }
        const auto body=registry_body(request,action);
        const auto result=db.registry_write(user->id,action,home,device,body,key,revision);
        send_json(response,result,success);
    } catch (const RegistryError& error) {
        send_json(response,{{"error",error.what()},{"code",error.code}},error.status);
    } catch (const std::exception&) {
        // Do not leak DB details, request data, or credentials.
        send_json(response,{{"error","Registry operation unavailable."},{"code","unavailable"}},503);
    }
}

}

ApiServer::ApiServer(
    Database& database,
    UserRepository& users,
    JwtService& jwt,
    AlarmRepository& alarms,
    DeviceSecurityService* device_security
)
    : database_(database),
      users_(users),
      jwt_(jwt),
      alarms_(alarms),
      device_security_(device_security)
{
}

void ApiServer::start(
    const std::string& host,
    int port
)
{
    httplib::Server server;

    server.Get(
        "/api/health",
        [](
            const httplib::Request&,
            httplib::Response& response
        )
        {
            send_json(
                response,
                {
                    {"status", "ok"},
                    {"service", "vedasentio-backend"}
                }
            );
        }
    );

    server.Post(
        "/api/auth/login",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            try
            {
                if (request.body.size() > 8192)
                {
                    send_json(
                        response,
                        {
                            {"error", "Request body is too large."}
                        },
                        413
                    );

                    return;
                }

                nlohmann::json body;

                try
                {
                    body =
                        nlohmann::json::parse(
                            request.body
                        );
                }
                catch (...)
                {
                    send_json(
                        response,
                        {
                            {"error", "Invalid JSON body."}
                        },
                        400
                    );

                    return;
                }

                if (
                    !body.contains("email") ||
                    !body["email"].is_string() ||
                    !body.contains("password") ||
                    !body["password"].is_string()
                )
                {
                    send_json(
                        response,
                        {
                            {"error", "E-mail and password are required."}
                        },
                        400
                    );

                    return;
                }

                const std::string email =
                    body["email"]
                        .get<std::string>();

                const std::string password =
                    body["password"]
                        .get<std::string>();

                if (
                    email.empty() ||
                    email.size() > 320 ||
                    password.empty() ||
                    password.size() > 1024
                )
                {
                    send_json(
                        response,
                        {
                            {"error", "Invalid credentials."}
                        },
                        401
                    );

                    return;
                }

                std::optional<User> user;

                try
                {
                    user =
                        users_.authenticate(
                            email,
                            password
                        );
                }
                catch (...)
                {
                    user =
                        std::nullopt;
                }

                if (!user.has_value())
                {
                    send_json(
                        response,
                        {
                            {"error", "Invalid credentials."}
                        },
                        401
                    );

                    return;
                }

                const std::string token =
                    jwt_.create_access_token(
                        user->id,
                        ACCESS_TOKEN_LIFETIME_SECONDS
                    );

                send_json(
                    response,
                    {
                        {
                            "access_token",
                            token
                        },
                        {
                            "token_type",
                            "Bearer"
                        },
                        {
                            "expires_in",
                            ACCESS_TOKEN_LIFETIME_SECONDS
                        },
                        {
                            "user",
                            user_to_json(*user)
                        }
                    }
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] Login error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Authentication service error."}
                    },
                    500
                );
            }
        }
    );

    server.Get(
        "/api/me",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!user.has_value())
            {
                return;
            }

            try
            {
                nlohmann::json memberships =
                    nlohmann::json::array();

                for (
                    const auto& membership :
                    users_.get_home_memberships(
                        user->id
                    )
                )
                {
                    memberships.push_back(
                        {
                            {
                                "home_id",
                                membership.home_id
                            },
                            {
                                "role",
                                membership.role
                            }
                        }
                    );
                }

                nlohmann::json body =
                    user_to_json(*user);

                body["homes"] =
                    memberships;

                send_json(
                    response,
                    body
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] /api/me error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to load user profile."}
                    },
                    500
                );
            }
        }
    );

    server.Get(
        "/api/homes",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!user.has_value())
            {
                return;
            }

            try
            {
                std::unordered_map<
                    std::string,
                    std::string
                > role_by_home;

                for (
                    const auto& membership :
                    users_.get_home_memberships(
                        user->id
                    )
                )
                {
                    role_by_home[
                        membership.home_id
                    ] =
                        membership.role;
                }

                nlohmann::json body =
                    nlohmann::json::array();

                for (
                    const auto& home :
                    database_.get_homes()
                )
                {
                    const auto role =
                        role_by_home.find(
                            home.id
                        );

                    if (
                        role ==
                        role_by_home.end()
                    )
                    {
                        continue;
                    }

                    body.push_back(
                        {
                            {"id", home.id},
                            {"name", home.name},
                            {"role", role->second},
                            {"revision", home.revision},
                            {
                                "created_at",
                                home.created_at
                            }
                        }
                    );
                }

                send_json(
                    response,
                    body
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] /api/homes error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to load homes."}
                    },
                    500
                );
            }
        }
    );

    server.Get(
        R"(/api/homes/([^/]+)/devices)",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!user.has_value())
            {
                return;
            }

            try
            {
                const std::string home_id =
                    request.matches[1];

                if (
                    !require_home_access(
                        *user,
                        home_id,
                        response,
                        users_
                    )
                )
                {
                    return;
                }

                nlohmann::json body =
                    nlohmann::json::array();

                for (
                    const auto& device :
                    database_.get_devices(
                        home_id
                    )
                )
                {
                    body.push_back(registry_device_json(device));
                }

                send_json(
                    response,
                    body
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] devices error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to load devices."}
                    },
                    500
                );
            }
        }
    );

    // #73: registry writes, separate from pairing and broker credentials.
    server.Post("/api/homes",[this](const auto& req,auto& res){
        registry_command(database_,users_,jwt_,req,res,"create_home","","",201);
    });
    server.Patch(R"(/api/homes/([^/]+))",[this](const auto& req,auto& res){
        registry_command(database_,users_,jwt_,req,res,"edit_home",req.matches[1].str(),"",200);
    });
    server.Post(R"(/api/homes/([^/]+)/devices)",[this](const auto& req,auto& res){
        registry_command(database_,users_,jwt_,req,res,"create_device",req.matches[1].str(),"",201);
    });
    server.Get(R"(/api/homes/([^/]+)/devices/([^/]+))",[this](const auto& req,auto& res){
        const auto user=authenticated_user(req,res,users_,jwt_);
        if (!user) return;
        try {
            const auto home=req.matches[1].str(), device=req.matches[2].str();
            if (!registry_id(home)||!registry_id(device))
                throw RegistryError(400,"invalid_id","Invalid resource ID.");
            if (!require_home_access(*user,home,res,users_)) return;
            for (const auto& d:database_.get_devices(home)) {
                if (d.id==device) { send_json(res,registry_device_json(d)); return; }
            }
            throw RegistryError(404,"not_found","Device not found.");
        } catch (const RegistryError& e) {
            send_json(res,{{"error",e.what()},{"code",e.code}},e.status);
        } catch (const std::exception&) {
            send_json(res,{{"error","Registry unavailable."},{"code","unavailable"}},503);
        }
    });
    server.Patch(R"(/api/homes/([^/]+)/devices/([^/]+))",[this](const auto& req,auto& res){
        registry_command(database_,users_,jwt_,req,res,"edit_device",req.matches[1].str(),req.matches[2].str(),200);
    });
    server.Post(R"(/api/homes/([^/]+)/devices/([^/]+)/retire)",[this](const auto& req,auto& res){
        registry_command(database_,users_,jwt_,req,res,"retire_device",req.matches[1].str(),req.matches[2].str(),202);
    });
    server.Post(R"(/api/homes/([^/]+)/devices/([^/]+)/pairing)",[this](const auto& req,auto& res){
        const auto user=authenticated_user(req,res,users_,jwt_);
        if (!user) return;
        const auto home=req.matches[1].str(),device=req.matches[2].str();
        if (!registry_id(home)||!registry_id(device)) {
            send_json(res,{{"error","Invalid resource ID."}},400); return;
        }
        if (home_role(user->id,home,users_)!=std::optional<std::string>{"owner"}) {
            send_json(res,{{"error","Owner role required."}},403); return;
        }
        if (!device_security_) { send_json(res,{{"error","Pairing unavailable."}},503); return; }
        try {
            const auto secret=device_security_->begin_pairing(user->id,home,device);
            res.set_header("Cache-Control","no-store");
            send_json(res,{{"pairing_secret",secret},{"expires_in_seconds",600}},201);
        } catch (const std::exception&) {
            send_json(res,{{"error","Pairing unavailable."}},409);
        }
    });
    // Local simulator/USB adapter only. The backend HTTP listener is bound to 127.0.0.1.
    server.Post(R"(/api/local/pairing/([^/]+)/([^/]+)/claim)",[this](const auto& req,auto& res){
        const auto home=req.matches[1].str(),device=req.matches[2].str();
        if (!registry_id(home)||!registry_id(device)||req.body.size()>256) {
            send_json(res,{{"error","Invalid pairing request."}},400); return;
        }
        const auto body=nlohmann::json::parse(req.body,nullptr,false);
        if (!body.is_object()||body.size()!=1||!body.contains("pairing_secret")||
            !body["pairing_secret"].is_string()) {
            send_json(res,{{"error","Invalid pairing request."}},400); return;
        }
        if (!device_security_) { send_json(res,{{"error","Pairing unavailable."}},503); return; }
        try {
            const auto credentials=device_security_->claim_pairing(home,device,body["pairing_secret"].template get<std::string>());
            res.set_header("Cache-Control","no-store");
            send_json(res,{{"client_id",credentials.username},{"username",credentials.username},
                           {"password",credentials.password}},200);
        } catch (const std::exception&) {
            send_json(res,{{"error","Pairing unavailable."}},409);
        }
    });

    server.Get(R"(/api/homes/([^/]+)/activity-analysis)",[this](const auto& req,auto& res){
        const auto user=authenticated_user(req,res,users_,jwt_);
        if (!user) return;
        try {
            const auto home=req.matches[1].str();
            if (!registry_id(home)) { send_json(res,{{"error","Invalid resource ID."}},400); return; }
            if (!require_home_access(*user,home,res,users_)) return;
            send_json(res,database_.get_activity_analysis(home));
        } catch (...) {
            send_json(res,{{"error","Activity analysis unavailable."}},503);
        }
    });

    server.Get(
        R"(/api/homes/([^/]+)/events)",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!user.has_value())
            {
                return;
            }

            try
            {
                const std::string home_id =
                    request.matches[1];

                if (
                    !require_home_access(
                        *user,
                        home_id,
                        response,
                        users_
                    )
                )
                {
                    return;
                }

                int limit = 100;

                if (request.has_param("limit"))
                {
                    const auto parsed = parse_query_limit(
                        request.get_param_value("limit")
                    );
                    if (!parsed.has_value())
                    {
                        send_json(response, {{"error", "Invalid limit parameter."}}, 400);
                        return;
                    }
                    limit = *parsed;
                }

                nlohmann::json body =
                    nlohmann::json::array();

                for (
                    const auto& event :
                    database_.get_events(
                        home_id,
                        limit
                    )
                )
                {
                    body.push_back(
                        event_to_json(event)
                    );
                }

                send_json(
                    response,
                    body
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] events error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to load events."}
                    },
                    500
                );
            }
        }
    );

    server.Get(
        R"(/api/homes/([^/]+)/devices/([^/]+)/latest)",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!user.has_value())
            {
                return;
            }

            try
            {
                const std::string home_id =
                    request.matches[1];

                const std::string device_id =
                    request.matches[2];

                if (
                    !require_home_access(
                        *user,
                        home_id,
                        response,
                        users_
                    )
                )
                {
                    return;
                }

                const auto event =
                    database_.get_latest_event(
                        home_id,
                        device_id
                    );

                if (!event.has_value())
                {
                    send_json(
                        response,
                        {
                            {"error", "No event found."}
                        },
                        404
                    );

                    return;
                }

                send_json(
                    response,
                    event_to_json(*event)
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] latest event error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to load latest event."}
                    },
                    500
                );
            }
        }
    );


    server.Get(
        R"(/api/homes/([^/]+)/alarms)",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user = authenticated_user(
                request,
                response,
                users_,
                jwt_
            );

            if (!user.has_value())
                return;

            try
            {
                const std::string home_id = request.matches[1];

                if (!require_home_access(
                        *user,
                        home_id,
                        response,
                        users_
                    ))
                {
                    return;
                }

                bool active_only = false;
                int limit = 100;

                if (request.has_param("active"))
                {
                    const std::string value =
                        request.get_param_value("active");

                    if (value != "true" && value != "false" &&
                        value != "1" && value != "0")
                    {
                        send_json(response, {{"error", "Invalid active parameter."}}, 400);
                        return;
                    }
                    active_only = value == "true" || value == "1";
                }

                if (request.has_param("limit"))
                {
                    const auto parsed = parse_query_limit(
                        request.get_param_value("limit")
                    );
                    if (!parsed.has_value())
                    {
                        send_json(response, {{"error", "Invalid limit parameter."}}, 400);
                        return;
                    }
                    limit = *parsed;
                }

                std::optional<long long> after_id;
                if (request.has_param("after_id"))
                {
                    const auto value = request.get_param_value("after_id");
                    after_id = value == "0"
                        ? std::optional<long long>{0}
                        : parse_positive_decimal(value);
                    if (!after_id.has_value())
                    {
                        send_json(response, {{"error", "Invalid after_id parameter."}}, 400);
                        return;
                    }
                }

                nlohmann::json body = nlohmann::json::array();

                for (const auto& alarm : alarms_.get_alarms(
                         home_id,
                         active_only,
                         limit,
                         after_id
                     ))
                {
                    body.push_back(alarm_to_json(alarm));
                }

                send_json(response, body);
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] alarms error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {{"error", "Unable to load alarms."}},
                    500
                );
            }
        }
    );

    server.Post(
        R"(/api/homes/([^/]+)/alarms/([0-9]+)/acknowledge)",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user = authenticated_user(
                request,
                response,
                users_,
                jwt_
            );

            if (!user.has_value())
                return;

            try
            {
                const std::string home_id = request.matches[1];

                if (!require_home_access(
                        *user,
                        home_id,
                        response,
                        users_
                    ))
                {
                    return;
                }

                if (!require_alarm_management_role(
                        *user,
                        home_id,
                        response,
                        users_
                    ))
                {
                    return;
                }

                const auto parsed_alarm_id = parse_positive_decimal(
                    request.matches[2].str()
                );
                if (!parsed_alarm_id.has_value())
                {
                    send_json(response, {{"error", "Invalid alarm identifier."}}, 400);
                    return;
                }

                const auto alarm = alarms_.acknowledge_alarm(
                    home_id,
                    *parsed_alarm_id,
                    user->id
                );

                if (!alarm.has_value())
                {
                    send_json(
                        response,
                        {{"error", "Active alarm not found."}},
                        404
                    );
                    return;
                }

                send_json(
                    response,
                    alarm_to_json(*alarm)
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] acknowledge alarm error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {{"error", "Unable to acknowledge alarm."}},
                    500
                );
            }
        }
    );


    server.Post(
        "/api/mobile-devices/push-token",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto authenticated_mobile_user =
                authenticated_user(
                    request,
                    response,
                    users_,
                    jwt_
                );

            if (!authenticated_mobile_user.has_value())
            {
                return;
            }

            try
            {
                if (request.body.size() > 16384)
                {
                    send_json(
                        response,
                        {
                            {"error", "Request body is too large."}
                        },
                        413
                    );

                    return;
                }

                nlohmann::json request_body;

                try
                {
                    request_body =
                        nlohmann::json::parse(
                            request.body
                        );
                }
                catch (...)
                {
                    send_json(
                        response,
                        {
                            {"error", "Invalid JSON body."}
                        },
                        400
                    );

                    return;
                }

                if (!request_body.contains("fcm_token"))
                {
                    send_json(
                        response,
                        {
                            {"error", "FCM token is required."}
                        },
                        400
                    );

                    return;
                }

                if (!request_body["fcm_token"].is_string())
                {
                    send_json(
                        response,
                        {
                            {"error", "FCM token must be a string."}
                        },
                        400
                    );

                    return;
                }

                if (!request_body.contains("platform"))
                {
                    send_json(
                        response,
                        {
                            {"error", "Mobile platform is required."}
                        },
                        400
                    );

                    return;
                }

                if (!request_body["platform"].is_string())
                {
                    send_json(
                        response,
                        {
                            {"error", "Mobile platform must be a string."}
                        },
                        400
                    );

                    return;
                }

                const std::string firebase_cloud_messaging_token =
                    request_body["fcm_token"].get<std::string>();

                const std::string mobile_platform =
                    request_body["platform"].get<std::string>();

                if (firebase_cloud_messaging_token.empty())
                {
                    send_json(
                        response,
                        {
                            {"error", "FCM token cannot be empty."}
                        },
                        400
                    );

                    return;
                }

                if (firebase_cloud_messaging_token.size() > 8192)
                {
                    send_json(
                        response,
                        {
                            {"error", "FCM token is too long."}
                        },
                        400
                    );

                    return;
                }

                bool mobile_platform_is_supported = false;

                if (mobile_platform == "android")
                {
                    mobile_platform_is_supported = true;
                }

                if (mobile_platform == "ios")
                {
                    mobile_platform_is_supported = true;
                }

                if (!mobile_platform_is_supported)
                {
                    send_json(
                        response,
                        {
                            {"error", "Unsupported mobile platform."}
                        },
                        400
                    );

                    return;
                }

                database_.save_mobile_push_notification_token(
                    authenticated_mobile_user->id,
                    firebase_cloud_messaging_token,
                    mobile_platform
                );

                send_json(
                    response,
                    {
                        {"status", "registered"},
                        {"platform", mobile_platform}
                    }
                );
            }
            catch (const std::exception& error)
            {
                std::cerr
                    << "[API] push token registration error: "
                    << error.what()
                    << '\n';

                send_json(
                    response,
                    {
                        {"error", "Unable to register mobile device."}
                    },
                    500
                );
            }
        }
    );

    // Only the current authenticated user may revoke this token. Returning
    // the same result for an absent/foreign token prevents enumeration.
    server.Delete(
        "/api/mobile-devices/push-token",
        [this](
            const httplib::Request& request,
            httplib::Response& response
        )
        {
            const auto user = authenticated_user(
                request, response, users_, jwt_
            );
            if (!user.has_value())
                return;

            if (request.body.size() > 16384)
            {
                send_json(response, {{"error", "Request body is too large."}}, 413);
                return;
            }

            nlohmann::json body;
            try
            {
                body = nlohmann::json::parse(request.body);
            }
            catch (...)
            {
                send_json(response, {{"error", "Invalid JSON body."}}, 400);
                return;
            }

            if (!body.is_object() ||
                !body.contains("fcm_token") ||
                !body["fcm_token"].is_string())
            {
                send_json(response, {{"error", "FCM token is required."}}, 400);
                return;
            }

            const std::string token = body["fcm_token"].get<std::string>();
            if (token.empty() || token.size() > 8192)
            {
                send_json(response, {{"error", "Invalid FCM token."}}, 400);
                return;
            }

            try
            {
                database_.deactivate_mobile_push_notification_token(user->id, token);
                send_json(response, {{"status", "unregistered"}});
            }
            catch (const std::exception&)
            {
                // Do not log FCM tokens or database errors containing secrets.
                std::cerr << "[API] Could not unregister mobile push token.\n";
                send_json(response, {{"error", "Unable to unregister device."}}, 500);
            }
        }
    );

    std::cout
        << "[API] Listening on http://"
        << host
        << ":"
        << port
        << '\n';

    if (!server.listen(host, port))
    {
        std::cerr
            << "[API] Failed to start HTTP server.\n";
    }
}
