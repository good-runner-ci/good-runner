-- +miyrate Up
ALTER TABLE accounts ADD COLUMN github_created_at TIMESTAMPTZ;
ALTER TABLE accounts ADD COLUMN donor_notice_version INTEGER NOT NULL DEFAULT 0 CHECK (donor_notice_version >= 0);
ALTER TABLE accounts ADD COLUMN donor_notice_accepted_at TIMESTAMPTZ;
ALTER TABLE accounts ADD COLUMN suspended_at TIMESTAMPTZ;
ALTER TABLE accounts ADD COLUMN suspended_reason TEXT NOT NULL DEFAULT '';

ALTER TABLE repos ADD COLUMN suspended_at TIMESTAMPTZ;
ALTER TABLE repos ADD COLUMN suspended_reason TEXT NOT NULL DEFAULT '';

-- What the donor lets good-runner use. slots jobs run at once and share use_*.
-- hours_mask has bit h set when jobs may start in hour h of time_zone.
ALTER TABLE machines ADD COLUMN slots INTEGER NOT NULL DEFAULT 1 CHECK (slots BETWEEN 1 AND 8);
ALTER TABLE machines ADD COLUMN use_cpus INTEGER;
ALTER TABLE machines ADD COLUMN use_memory_mb INTEGER;
ALTER TABLE machines ADD COLUMN use_disk_mb INTEGER NOT NULL DEFAULT 81920 CHECK (use_disk_mb > 0);
ALTER TABLE machines ADD COLUMN hours_mask INTEGER NOT NULL DEFAULT 16777215 CHECK (hours_mask BETWEEN 0 AND 16777215);
ALTER TABLE machines ADD COLUMN time_zone TEXT NOT NULL DEFAULT 'UTC';
UPDATE machines SET use_cpus = GREATEST(1, (cpus + 1) / 2), use_memory_mb = GREATEST(1, memory_mb / 2);
ALTER TABLE machines ALTER COLUMN use_cpus SET NOT NULL;
ALTER TABLE machines ALTER COLUMN use_memory_mb SET NOT NULL;
ALTER TABLE machines ADD CHECK (use_cpus BETWEEN 1 AND cpus);
ALTER TABLE machines ADD CHECK (use_memory_mb BETWEEN 1 AND memory_mb);

-- Apple's licence warning is accepted per repo, not for the whole list.
CREATE TABLE machine_macos_repos (
  machine_id TEXT NOT NULL REFERENCES machines(id) ON DELETE CASCADE,
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  PRIMARY KEY (machine_id, repo_id)
);

CREATE TABLE blocks (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (account_id, repo_id)
);

-- A donor asked to help a repo whose maintainer approves each machine.
CREATE TABLE asks (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (account_id, repo_id)
);

CREATE TABLE invitations (
  repo_id BIGINT NOT NULL REFERENCES repos(github_id) ON DELETE CASCADE,
  login TEXT NOT NULL CHECK (login = lower(login)),
  invited_by TEXT NOT NULL,
  accepted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (repo_id, login)
);
CREATE INDEX invitations_login_idx ON invitations (login);

-- The repos GitHub said this account maintains when it last signed in. It only
-- fills the maintainer's list: every change asks GitHub again.
CREATE TABLE maintained_repos (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  github_id BIGINT NOT NULL,
  full_name TEXT NOT NULL,
  private BOOLEAN NOT NULL,
  PRIMARY KEY (account_id, github_id)
);

CREATE TABLE reports (
  id BIGSERIAL PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  repo_id BIGINT REFERENCES repos(github_id) ON DELETE SET NULL,
  message TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX leases_machine_created_idx ON leases (machine_id, created_at DESC);
CREATE INDEX leases_repo_created_idx ON leases (repo_id, created_at DESC);

-- +miyrate Down
DROP INDEX leases_repo_created_idx;
DROP INDEX leases_machine_created_idx;
DROP TABLE reports;
DROP TABLE maintained_repos;
DROP TABLE invitations;
DROP TABLE asks;
DROP TABLE blocks;
DROP TABLE machine_macos_repos;
ALTER TABLE machines DROP COLUMN time_zone;
ALTER TABLE machines DROP COLUMN hours_mask;
ALTER TABLE machines DROP COLUMN use_disk_mb;
ALTER TABLE machines DROP COLUMN use_memory_mb;
ALTER TABLE machines DROP COLUMN use_cpus;
ALTER TABLE machines DROP COLUMN slots;
ALTER TABLE repos DROP COLUMN suspended_reason;
ALTER TABLE repos DROP COLUMN suspended_at;
ALTER TABLE accounts DROP COLUMN suspended_reason;
ALTER TABLE accounts DROP COLUMN suspended_at;
ALTER TABLE accounts DROP COLUMN donor_notice_accepted_at;
ALTER TABLE accounts DROP COLUMN donor_notice_version;
ALTER TABLE accounts DROP COLUMN github_created_at;
