-- #74: encrypted retry material, never returned by registry GET.
BEGIN;
CREATE TABLE device_mqtt_credentials (
    home_id text NOT NULL,
    device_id text NOT NULL,
    username text NOT NULL UNIQUE,
    secret_ciphertext text,
    state text NOT NULL CHECK (state IN ('pending','ready','revoked')),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY(home_id,device_id),
    FOREIGN KEY(home_id,device_id) REFERENCES devices(home_id,id)
);
-- No legacy activation, backfill or history deletion.
COMMIT;
