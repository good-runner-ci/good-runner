-- +miyrate Up
ALTER TABLE machines ADD COLUMN driver_error text NOT NULL DEFAULT '';

-- +miyrate Down
ALTER TABLE machines DROP COLUMN driver_error;
