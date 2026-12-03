-- Give every phone-less account a stable placeholder before restoring the
-- NOT NULL constraint, so the down migration always succeeds.
UPDATE users
   SET telephone = 'google-' || substr(id::text, 1, 13)
 WHERE telephone IS NULL;

ALTER TABLE users ALTER COLUMN telephone SET NOT NULL;
