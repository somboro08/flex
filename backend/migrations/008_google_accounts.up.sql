-- Google accounts do not expose a phone number. The column stays unique
-- (PostgreSQL allows multiple NULL values in a unique index), but the phone
-- can now be added later from the profile screen.
ALTER TABLE users ALTER COLUMN telephone DROP NOT NULL;
