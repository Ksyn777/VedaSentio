#pragma once
#include "ActivityProfile.h"
#include <pqxx/pqxx>
#include <nlohmann/json.hpp>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

// The analytics path is separate from sensor alarm transactions. All time
// windows use server receipt time and UTC epoch seconds, never device clocks.
class ActivityAnalysis {
public:
    ActivityAnalysis(std::string connection_string, long long& run_id, long long& last_window)
        : conninfo_(std::move(connection_string) + " connect_timeout=2"),
          run_id_(run_id), last_window_(last_window) {}

    // Called by the single lightweight analytics thread, never the MQTT callback.
    void tick(bool stream_ready, long long stream_epoch) {
        pqxx::connection conn(conninfo_);
        long long start;
        {
            pqxx::work tx(conn);
            tx.exec("SET LOCAL statement_timeout = '2s'");
            if (run_id_ == 0)
                run_id_ = tx.exec("SELECT nextval('activity_observation_run_seq')")[0][0].as<long long>();
            start = closed_window(tx);
            tx.exec(R"SQL(
                INSERT INTO activity_observations(home_id,sampled_at,run_id,stream_epoch,door_ids,healthy)
                SELECT h.id,now(),$1,$2,
                       COALESCE(jsonb_agg(d.id ORDER BY d.id) FILTER (WHERE d.id IS NOT NULL),'[]'::jsonb),
                       $3::boolean AND count(d.id)>0 AND COALESCE(bool_and(
                         d.last_seen_at IS NOT NULL AND d.last_seen_at >= now()-interval '60 seconds'
                         AND d.last_seen_at <= now()),false)
                FROM homes h LEFT JOIN devices d ON d.home_id=h.id
                    AND d.is_active AND d.device_type='door_contact'
                GROUP BY h.id ON CONFLICT DO NOTHING
            )SQL", pqxx::params{run_id_,stream_epoch,stream_ready});
            tx.commit();
        }
        if (start == last_window_) return;
        // Bound each DB statement; failures leave an explicit unknown window in the API.
        pqxx::work tx(conn);
        tx.exec("SET LOCAL statement_timeout = '2s'");
        const auto homes = tx.exec("SELECT id FROM homes ORDER BY id");
        for (const auto& home : homes)
            evaluate_window(tx, home[0].as<std::string>(), start);
        tx.exec("DELETE FROM activity_observations WHERE sampled_at < to_timestamp($1::bigint)",
                pqxx::params{start - 3600});
        tx.commit();
        last_window_ = start;
    }

    static long long closed_window(pqxx::work& tx) {
        return tx.exec("SELECT (floor(extract(epoch FROM now())/3600)::bigint-1)*3600")[0][0].as<long long>();
    }

    // Public to the isolated, controlled-clock integration fixture only.
    // No HTTP endpoint can request evaluation of arbitrary times.
    static void evaluate_window(pqxx::work& tx, const std::string& home, long long start) {
        if (start % 3600 != 0 || start > closed_window(tx))
            throw std::runtime_error("Invalid activity window.");
        if (!tx.exec("SELECT 1 FROM activity_results WHERE home_id=$1 AND window_start=$2",
                     pqxx::params{home,start}).empty()) return;
        const auto coverage_rows = tx.exec(R"SQL(
            WITH samples AS (
              SELECT *, lag(sampled_at) OVER (ORDER BY sampled_at) AS previous
              FROM activity_observations WHERE home_id=$1
                AND sampled_at >= to_timestamp($2::bigint)
                AND sampled_at <= to_timestamp($2::bigint+3625)
            )
            SELECT COALESCE(count(*)>1 AND bool_and(healthy)
                AND count(DISTINCT run_id)=1 AND count(DISTINCT stream_epoch)=1
                AND count(DISTINCT door_ids)=1
                AND min(sampled_at)<=to_timestamp($2::bigint+20)
                AND max(sampled_at)>=to_timestamp($2::bigint+3600)
                AND COALESCE(max(extract(epoch FROM sampled_at-previous)),0)<=25,false) AS complete,
                COALESCE(min(door_ids::text),'[]') AS fingerprint
            FROM samples
        )SQL",pqxx::params{home,start});
        const auto coverage = coverage_rows[0];
        const bool complete = coverage["complete"].as<bool>();
        const std::string doors = coverage["fingerprint"].as<std::string>();
        activity::Features observed;
        std::vector<activity::Features> earlier;
        if (complete) {
            // Repeated open packets without an intervening close are not new openings.
            // Compare against the previous valid door state, including before this window.
            const auto events = tx.exec(R"SQL(
                SELECT floor(extract(epoch FROM e.received_at))::bigint-$2::bigint AS offset_seconds
                FROM sensor_events e
                WHERE e.home_id=$1 AND e.received_at>=to_timestamp($2::bigint)
                  AND e.received_at<to_timestamp($2::bigint+3600)
                  AND e.device_id IN (SELECT jsonb_array_elements_text($3::jsonb))
                  AND e.event_type='door_opened' AND e.value='true'::jsonb
                  AND COALESCE((SELECT p.event_type FROM sensor_events p
                       WHERE p.home_id=e.home_id AND p.device_id=e.device_id
                         AND (p.received_at,p.id)<(e.received_at,e.id)
                         AND ((p.event_type='door_opened' AND p.value='true'::jsonb)
                           OR (p.event_type='door_closed' AND p.value='false'::jsonb))
                       ORDER BY p.received_at DESC,p.id DESC LIMIT 1),'')<>'door_opened'
                ORDER BY e.received_at,e.id
            )SQL",pqxx::params{home,start,doors});
            std::vector<int> offsets;
            for (const auto& event : events) offsets.push_back(event[0].as<int>());
            observed = activity::features(std::move(offsets));
            const auto history = tx.exec(R"SQL(
                SELECT observed_count,longest_gap_seconds FROM activity_results
                WHERE home_id=$1 AND door_ids=$3::jsonb AND window_start<$2
                  AND window_start >= $2::bigint-28*86400
                  AND window_start%86400=$2::bigint%86400
                  AND status IN ('normal','learning')
                ORDER BY window_start
            )SQL",pqxx::params{home,start,doors});
            for (const auto& row : history)
                earlier.push_back({row[0].as<int>(),row[1].as<int>()});
        }
        const auto a = activity::assess(complete,observed,earlier);
        nlohmann::json result = {
            {"window_start_epoch",start},{"window_end_epoch",start+3600},
            {"status",a.status},{"reason",a.reason},{"training_samples",a.samples},
            {"model","hourly_quantiles_v1"},
            {"observed_count",complete?nlohmann::json(observed.count):nlohmann::json(nullptr)},
            {"longest_gap_seconds",complete?nlohmann::json(observed.longest_gap_seconds):nlohmann::json(nullptr)},
            {"expected_count_low",nullptr},{"expected_count_high",nullptr},{"expected_gap_high_seconds",nullptr}
        };
        if (complete && earlier.size()>=activity::minimum_samples) {
            result["expected_count_low"]=a.count_low;
            result["expected_count_high"]=a.count_high;
            result["expected_gap_high_seconds"]=a.gap_high_seconds;
        }
        tx.exec(R"SQL(
            INSERT INTO activity_results(home_id,window_start,door_ids,status,observed_count,longest_gap_seconds,result)
            VALUES($1,$2,$3::jsonb,$4,
                   CASE WHEN $5::boolean THEN $6::integer ELSE NULL END,
                   CASE WHEN $5::boolean THEN $7::integer ELSE NULL END,$8::jsonb)
            ON CONFLICT (home_id,window_start) DO NOTHING
        )SQL",pqxx::params{home,start,doors,std::string(a.status),complete,observed.count,
                            observed.longest_gap_seconds,result.dump()});
    }

    static nlohmann::json read(const std::string& conninfo,const std::string& home) {
        pqxx::connection conn(conninfo + " connect_timeout=2");
        pqxx::work tx(conn);
        tx.exec("SET LOCAL statement_timeout = '2s'");
        const auto start=closed_window(tx);
        const auto rows=tx.exec("SELECT window_start,result::text FROM activity_results "
                                "WHERE home_id=$1 AND window_start<=$2 ORDER BY window_start DESC LIMIT 24",
                                pqxx::params{home,start});
        nlohmann::json latest={{"window_start_epoch",start},{"window_end_epoch",start+3600},
                              {"status","unknown"},{"reason","no_completed_observation"},
                              {"training_samples",0},{"model","hourly_quantiles_v1"},
                              {"observed_count",nullptr},{"longest_gap_seconds",nullptr},
                              {"expected_count_low",nullptr},{"expected_count_high",nullptr},
                              {"expected_gap_high_seconds",nullptr}};
        auto history=nlohmann::json::array();
        for (const auto& row : rows) {
            auto result=nlohmann::json::parse(row[1].as<std::string>());
            if (row[0].as<long long>()==start) latest=result;
            history.push_back(std::move(result));
        }
        tx.commit();
        return {{"home_id",home},{"latest",latest},{"history",history}};
    }
private:
    std::string conninfo_;
    long long& run_id_;
    long long& last_window_;
};
