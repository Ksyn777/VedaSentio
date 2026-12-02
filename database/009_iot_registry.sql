-- #73: additive registry metadata, no deletion or credential issuance.
BEGIN;
ALTER TABLE homes ADD COLUMN revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0);
ALTER TABLE devices
    ADD COLUMN room text NOT NULL DEFAULT '',
    ADD COLUMN lifecycle text CHECK (lifecycle IN ('pending','paired','active','retired')),
    ADD COLUMN firmware_version text,
    ADD COLUMN test_status text NOT NULL DEFAULT 'not_tested' CHECK (test_status IN ('not_tested','passed','failed')),
    ADD COLUMN test_provenance text NOT NULL DEFAULT 'none' CHECK (test_provenance IN ('none','software','physical')),
    ADD COLUMN revocation_pending boolean NOT NULL DEFAULT false,
    ADD COLUMN revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
    ADD CONSTRAINT device_registry_lifecycle_check CHECK
        (lifecycle IS NULL OR (is_active = (lifecycle IN ('paired','active'))));
-- NULL lifecycle explicitly identifies legacy rows, including development seed
-- inserted after migration. Reads derive active/retired from existing is_active.
-- No legacy row acquires new credentials or evidence of pairing.
CREATE TABLE iot_registry_requests (
    actor_id bigint NOT NULL,
    scope text NOT NULL,
    request_key uuid NOT NULL,
    payload jsonb NOT NULL,
    response jsonb,
    PRIMARY KEY (actor_id,scope,request_key)
);
CREATE TABLE iot_registry_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    actor_id bigint NOT NULL,
    home_id text NOT NULL,
    device_id text,
    action text NOT NULL,
    reason text,
    created_at timestamptz NOT NULL DEFAULT now()
);
COMMIT;
