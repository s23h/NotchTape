-- What the app shows and how. One row; missing until someone changes something.
CREATE TABLE settings (
  id         INTEGER PRIMARY KEY CHECK (id = 1),
  value      TEXT NOT NULL,                 -- JSON
  locked     INTEGER NOT NULL DEFAULT 0,    -- the reader has stopped agents from changing it
  updated_at INTEGER NOT NULL,
  updated_by TEXT NOT NULL
);
