-- Only the server-side Apple verification flow may populate these tables.
CREATE TABLE subscriptions (
  ref TEXT PRIMARY KEY,
  valid_until INTEGER NOT NULL,
  stopped INTEGER NOT NULL DEFAULT 0 CHECK(stopped IN (0, 1))
) STRICT;

CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  subscription TEXT NOT NULL REFERENCES subscriptions(ref),
  spki TEXT NOT NULL,
  sign_count INTEGER NOT NULL DEFAULT 0 CHECK(sign_count >= 0),
  stopped INTEGER NOT NULL DEFAULT 0 CHECK(stopped IN (0, 1)),
  challenge TEXT,
  deadline INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE INDEX devices_by_subscription ON devices(subscription);
