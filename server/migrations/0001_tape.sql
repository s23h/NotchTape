-- One row per key. Only the SHA-256 of a key is stored.
CREATE TABLE agents (
  name       TEXT PRIMARY KEY,
  role       TEXT NOT NULL CHECK (role IN ('poster', 'editor', 'device')),
  key_hash   TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  revoked_at INTEGER
);

-- Everything that can appear on the tape. Times are Unix milliseconds.
CREATE TABLE items (
  id         TEXT PRIMARY KEY,
  source     TEXT NOT NULL,             -- agent name, or 'hn'
  key        TEXT NOT NULL,             -- the source's own name for it; reposting updates
  text       TEXT NOT NULL,
  why        TEXT,
  url        TEXT,
  kind       TEXT NOT NULL CHECK (kind IN ('read', 'glance')),
  topic      TEXT,
  explore    INTEGER NOT NULL DEFAULT 0, -- outside the reader's usual interests, on purpose
  state      TEXT NOT NULL DEFAULT 'live' CHECK (state IN ('live', 'done', 'removed', 'muted')),
  pinned     INTEGER NOT NULL DEFAULT 0,
  rank       REAL,                      -- set by an editor; lower comes first
  show_after INTEGER,
  expires_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  edited_by  TEXT,
  UNIQUE (source, key)
);
CREATE INDEX items_expiry ON items (expires_at);

-- What happened to an item. The id comes from the app, so a retry is never counted twice.
CREATE TABLE events (
  id      TEXT PRIMARY KEY,
  item_id TEXT NOT NULL,
  type    TEXT NOT NULL CHECK (type IN ('shown', 'hovered', 'clicked', 'more', 'less')),
  n       INTEGER NOT NULL DEFAULT 1,
  ms      INTEGER,
  at      INTEGER NOT NULL
);
CREATE INDEX events_item ON events (item_id);
