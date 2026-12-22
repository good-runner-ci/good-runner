-- +miyrate Up
CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  github_id BIGINT NOT NULL UNIQUE,
  login TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX accounts_login_lower_idx ON accounts (lower(login));

CREATE TABLE web_sessions (
  token_hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX web_sessions_account_idx ON web_sessions (account_id);

CREATE TABLE installations (
  github_id BIGINT PRIMARY KEY,
  account_login TEXT NOT NULL,
  account_type TEXT NOT NULL DEFAULT 'User' CHECK (account_type IN ('User', 'Organization')),
  state TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'suspended', 'deleted')),
  installed_by_account_id TEXT REFERENCES accounts(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE repos (
  github_id BIGINT PRIMARY KEY,
  installation_id BIGINT NOT NULL REFERENCES installations(github_id),
  full_name TEXT NOT NULL UNIQUE,
  description TEXT NOT NULL DEFAULT '',
  private BOOLEAN NOT NULL,
  state TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'paused', 'suspended', 'deleted')),
  public_help_accepted_at TIMESTAMPTZ,
  public_help_accepted_by TEXT,
  notice_version INTEGER NOT NULL DEFAULT 0 CHECK (notice_version >= 0),
  max_public_jobs INTEGER NOT NULL DEFAULT 20 CHECK (max_public_jobs >= 0),
  backoff_until TIMESTAMPTZ,
  consecutive_failures INTEGER NOT NULL DEFAULT 0 CHECK (consecutive_failures >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (NOT private OR public_help_accepted_at IS NULL)
);

CREATE TABLE machines (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  public_key TEXT NOT NULL UNIQUE,
  key_fingerprint TEXT NOT NULL UNIQUE,
  last_seq BIGINT NOT NULL DEFAULT 0 CHECK (last_seq >= 0),
  state TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'draining', 'frozen', 'revoked')),
  paused BOOLEAN NOT NULL DEFAULT FALSE,
  consecutive_no_shows INTEGER NOT NULL DEFAULT 0 CHECK (consecutive_no_shows >= 0),
  os TEXT NOT NULL,
  arch TEXT NOT NULL,
  cpus INTEGER NOT NULL CHECK (cpus > 0),
  memory_mb INTEGER NOT NULL CHECK (memory_mb > 0),
  disk_mb INTEGER NOT NULL DEFAULT 0 CHECK (disk_mb >= 0),
  agent_version TEXT NOT NULL DEFAULT '',
  offers JSONB NOT NULL DEFAULT '[]'::jsonb,
  bare_metal_accepted_at TIMESTAMPTZ,
  apple_notice_version INTEGER NOT NULL DEFAULT 0 CHECK (apple_notice_version >= 0),
  last_seen_at TIMESTAMPTZ,
  observed_ip TEXT NOT NULL DEFAULT '',
  frozen_reason TEXT,
  frozen_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX machines_account_idx ON machines (account_id);

CREATE TABLE enrolments (
  id TEXT PRIMARY KEY,
  user_code TEXT NOT NULL UNIQUE,
  poll_secret_hash TEXT NOT NULL UNIQUE,
  public_key TEXT NOT NULL,
  key_fingerprint TEXT NOT NULL,
  name TEXT NOT NULL,
  os TEXT NOT NULL,
  arch TEXT NOT NULL,
  cpus INTEGER NOT NULL CHECK (cpus > 0),
  memory_mb INTEGER NOT NULL CHECK (memory_mb > 0),
  agent_version TEXT NOT NULL,
  state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'approved', 'denied')),
  account_id TEXT REFERENCES accounts(id),
  machine_id TEXT REFERENCES machines(id),
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE commitments (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  rank INTEGER NOT NULL CHECK (rank > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (account_id, repo_id),
  UNIQUE (account_id, rank)
);

CREATE TABLE approvals (
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  machine_id TEXT NOT NULL REFERENCES machines(id) ON DELETE CASCADE,
  state TEXT NOT NULL CHECK (state IN ('pending', 'approved', 'denied', 'revoked')),
  decided_by TEXT,
  decided_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (repo_id, machine_id)
);

CREATE TABLE jobs (
  github_job_id BIGINT PRIMARY KEY,
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  run_id BIGINT NOT NULL CHECK (run_id > 0),
  event TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL DEFAULT '',
  label TEXT NOT NULL,
  os TEXT NOT NULL CHECK (os IN ('linux', 'macos', 'windows')),
  arch TEXT NOT NULL CHECK (arch IN ('x64', 'arm64')),
  status TEXT NOT NULL CHECK (status IN ('queued', 'in_progress', 'completed')),
  runner_name TEXT,
  conclusion TEXT,
  queued_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX jobs_queued_idx ON jobs (repo_id, queued_at) WHERE status = 'queued';
CREATE INDEX jobs_run_idx ON jobs (run_id);

CREATE TABLE leases (
  id TEXT PRIMARY KEY,
  machine_id TEXT NOT NULL REFERENCES machines(id),
  repo_id BIGINT NOT NULL REFERENCES repos(github_id),
  hinted_job_id BIGINT NOT NULL REFERENCES jobs(github_job_id),
  actual_job_id BIGINT REFERENCES jobs(github_job_id),
  github_runner_id BIGINT,
  os TEXT NOT NULL CHECK (os IN ('linux', 'macos', 'windows')),
  arch TEXT NOT NULL CHECK (arch IN ('x64', 'arm64')),
  isolation TEXT NOT NULL CHECK (isolation IN ('vm', 'host')),
  approved_lease BOOLEAN NOT NULL DEFAULT FALSE,
  state TEXT NOT NULL CHECK (state IN ('offered', 'started', 'running', 'ended')),
  end_reason TEXT CHECK (end_reason IS NULL OR end_reason IN ('completed', 'no_job', 'expired', 'stopped', 'machine_lost', 'driver_error', 'refused_version')),
  ready_by TIMESTAMPTZ NOT NULL,
  started_at TIMESTAMPTZ,
  ended_at TIMESTAMPTZ,
  detail TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((state = 'ended' AND end_reason IS NOT NULL) OR (state <> 'ended' AND end_reason IS NULL))
);
CREATE UNIQUE INDEX leases_one_live_hinted_job_idx ON leases (hinted_job_id) WHERE state <> 'ended' AND actual_job_id IS NULL;
CREATE UNIQUE INDEX leases_one_live_actual_job_idx ON leases (actual_job_id) WHERE state <> 'ended' AND actual_job_id IS NOT NULL;
CREATE INDEX leases_machine_live_idx ON leases (machine_id) WHERE state <> 'ended';
CREATE INDEX leases_repo_unapproved_live_idx ON leases (repo_id) WHERE state <> 'ended' AND approved_lease = FALSE;

CREATE TABLE webhook_deliveries (
  delivery_id TEXT PRIMARY KEY,
  event TEXT NOT NULL,
  action TEXT NOT NULL DEFAULT '',
  received_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE audit (
  id BIGSERIAL PRIMARY KEY,
  actor TEXT NOT NULL,
  action TEXT NOT NULL,
  subject TEXT NOT NULL,
  detail JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX audit_subject_idx ON audit (subject, created_at DESC);

CREATE TABLE notifications (
  id BIGSERIAL PRIMARY KEY,
  account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  recipient_login TEXT NOT NULL,
  kind TEXT NOT NULL,
  subject TEXT NOT NULL,
  message TEXT NOT NULL,
  read_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX notifications_recipient_idx ON notifications (recipient_login, created_at DESC);

-- +miyrate Down
DROP TABLE notifications;
DROP TABLE audit;
DROP TABLE webhook_deliveries;
DROP TABLE leases;
DROP TABLE jobs;
DROP TABLE approvals;
DROP TABLE commitments;
DROP TABLE enrolments;
DROP TABLE machines;
DROP TABLE repos;
DROP TABLE installations;
DROP TABLE web_sessions;
DROP TABLE accounts;
