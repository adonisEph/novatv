-- NovaTV family sync schema (Cloudflare D1 / SQLite)
--
-- A "family" is identified by a random key shared between the household's
-- devices. Whoever knows the key can read/write the sync data — the right
-- trust model for family use, NOT for public multi-tenant use.

CREATE TABLE IF NOT EXISTS families (
  family_key TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS favorites (
  family_key TEXT NOT NULL,
  account_ref TEXT NOT NULL,   -- stable hash of the provider account
  type TEXT NOT NULL,          -- live | movie | series
  stream_id TEXT NOT NULL,
  added_at INTEGER NOT NULL,
  PRIMARY KEY (family_key, account_ref, type, stream_id)
);

CREATE TABLE IF NOT EXISTS progress (
  family_key TEXT NOT NULL,
  account_ref TEXT NOT NULL,
  type TEXT NOT NULL,
  stream_id TEXT NOT NULL,
  position_ms INTEGER NOT NULL,
  duration_ms INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (family_key, account_ref, type, stream_id)
);

CREATE INDEX IF NOT EXISTS idx_progress_updated
  ON progress (family_key, updated_at);
