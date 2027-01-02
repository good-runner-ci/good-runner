-- +miyrate Up
-- Why a machine was away, as it told it or as the coordinator saw it.
CREATE TABLE machine_gaps (
  machine_id TEXT NOT NULL REFERENCES machines(id) ON DELETE CASCADE,
  -- The computer's last successful check-in, as it or the coordinator had it.
  began_at TIMESTAMPTZ NOT NULL,
  ended_at TIMESTAMPTZ NOT NULL,
  -- The check-in before, when it was late enough to show the machine offline.
  away_from TIMESTAMPTZ,
  version_before TEXT NOT NULL,
  version_after TEXT NOT NULL,
  os_build INTEGER NOT NULL,
  events JSONB NOT NULL,
  PRIMARY KEY (machine_id, began_at)
);

-- +miyrate Down
DROP TABLE machine_gaps;
