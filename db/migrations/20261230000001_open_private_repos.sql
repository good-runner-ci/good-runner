-- +miyrate Up
-- An acceptance is of one notice, for the visibility the repo had that day.
-- The check means neither kind can ever stand for the other.
ALTER TABLE repos ADD COLUMN accepted_as_private BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE repos DROP CONSTRAINT repos_check;
ALTER TABLE repos ADD CONSTRAINT repos_acceptance_matches_visibility
  CHECK (public_help_accepted_at IS NULL OR accepted_as_private = private);

-- +miyrate Down
UPDATE repos SET public_help_accepted_at = NULL, public_help_accepted_by = NULL WHERE private;
ALTER TABLE repos DROP CONSTRAINT repos_acceptance_matches_visibility;
ALTER TABLE repos ADD CONSTRAINT repos_check CHECK (NOT private OR public_help_accepted_at IS NULL);
ALTER TABLE repos DROP COLUMN accepted_as_private;
