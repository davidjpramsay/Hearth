PRAGMA foreign_keys = ON;
BEGIN IMMEDIATE;
-- The native grant has no general household or browser authority. Pending codes live in memory.
CREATE TABLE photo_companions (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  connection_id TEXT NOT NULL REFERENCES controller_phone_connections(id) ON DELETE CASCADE,
  session_hash TEXT NOT NULL REFERENCES companion_sessions(token_hash) ON DELETE CASCADE,
  secret_hash TEXT NOT NULL UNIQUE CHECK(length(secret_hash) = 64),
  label TEXT NOT NULL CHECK(length(label) BETWEEN 1 AND 40),
  approved_at TEXT NOT NULL,
  approval_request TEXT NOT NULL,
  approval_hash TEXT NOT NULL CHECK(length(approval_hash) = 64),
  revoked_at TEXT,
  UNIQUE(household_id, approval_request)
) STRICT;
-- Only photos supplied exclusively by iPhones have shares. Each request key is
-- scoped to a device on the server. Disconnection freezes the last choice.
CREATE TABLE photo_companion_shares (
  upload_request TEXT PRIMARY KEY,
  asset_id TEXT NOT NULL REFERENCES photo_assets(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL DEFAULT 0 CHECK (revision >= 0),
  visible INTEGER NOT NULL DEFAULT 1 CHECK (visible IN (0,1))
) STRICT;
CREATE INDEX photo_companion_shares_asset ON photo_companion_shares(asset_id,visible);
INSERT INTO schema_migrations(version,name,applied_at)
  VALUES (41,'photo_companions',strftime('%Y-%m-%dT%H:%M:%fZ','now'));
COMMIT;
