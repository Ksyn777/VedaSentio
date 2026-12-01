-- Disposable, bounded proof of possession. No plaintext secret is stored.
BEGIN;
CREATE TABLE device_pairing_sessions (
    home_id text NOT NULL,
    device_id text NOT NULL,
    secret_hash text NOT NULL,
    expires_at timestamptz NOT NULL,
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 5),
    consumed_at timestamptz,
    PRIMARY KEY (home_id,device_id),
    FOREIGN KEY (home_id,device_id) REFERENCES devices(home_id,id)
);
COMMIT;
