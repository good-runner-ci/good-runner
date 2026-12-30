-- +miyrate Up
-- Counts every withdrawal of help and every change that ends it, so an enable
-- that began before one can't write over it.
ALTER TABLE repos ADD COLUMN consent_revision BIGINT NOT NULL DEFAULT 0;
ALTER TABLE repos ADD COLUMN visibility_checked_at TIMESTAMPTZ;

-- The donor notice for private repos is accepted per repo. A commitment made
-- while the repo was public carries none.
ALTER TABLE commitments ADD COLUMN private_notice_version INTEGER NOT NULL DEFAULT 0 CHECK (private_notice_version >= 0);
-- Accepting an invitation to a private repo already showed its private notice.
UPDATE commitments c SET private_notice_version = a.donor_notice_version
FROM accounts a, repos r, invitations v
WHERE a.id = c.account_id AND r.github_id = c.repo_id AND r.private
  AND v.repo_id = c.repo_id AND v.login = lower(a.login) AND v.accepted_at IS NOT NULL;

-- The badge looks a repo up by name, then counts its commitments.
CREATE INDEX repos_full_name_lower_idx ON repos (lower(full_name));
CREATE INDEX commitments_repo_idx ON commitments (repo_id);

-- +miyrate Down
DROP INDEX commitments_repo_idx;
DROP INDEX repos_full_name_lower_idx;
ALTER TABLE commitments DROP COLUMN private_notice_version;
ALTER TABLE repos DROP COLUMN visibility_checked_at;
ALTER TABLE repos DROP COLUMN consent_revision;
