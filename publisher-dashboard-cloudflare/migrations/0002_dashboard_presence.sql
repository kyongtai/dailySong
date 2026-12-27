CREATE TABLE IF NOT EXISTS dashboard_presence (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  active_until INTEGER NOT NULL
);
