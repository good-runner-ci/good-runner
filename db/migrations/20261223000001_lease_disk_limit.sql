-- +miyrate Up
ALTER TABLE leases ADD COLUMN disk_limit_mb INTEGER CHECK (disk_limit_mb > 0);

-- +miyrate Down
ALTER TABLE leases DROP COLUMN disk_limit_mb;
