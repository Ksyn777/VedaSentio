-- Academic activity analysis: bounded observations and hourly features.
BEGIN;
CREATE SEQUENCE activity_observation_run_seq;
CREATE TABLE activity_observations (
    home_id TEXT NOT NULL REFERENCES homes(id) ON DELETE CASCADE,
    sampled_at TIMESTAMPTZ NOT NULL,
    run_id BIGINT NOT NULL,
    stream_epoch BIGINT NOT NULL,
    door_ids JSONB NOT NULL,
    healthy BOOLEAN NOT NULL,
    PRIMARY KEY (home_id, sampled_at)
);
CREATE TABLE activity_results (
    home_id TEXT NOT NULL REFERENCES homes(id) ON DELETE CASCADE,
    window_start BIGINT NOT NULL CHECK (window_start % 3600 = 0),
    door_ids JSONB NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('unknown','learning','normal','anomaly')),
    observed_count INTEGER,
    longest_gap_seconds INTEGER,
    result JSONB NOT NULL,
    PRIMARY KEY (home_id, window_start)
);
CREATE INDEX activity_door_event_lookup ON sensor_events (home_id, device_id, received_at, id)
    WHERE event_type IN ('door_opened','door_closed');
COMMIT;
