-- Store the stable Google account identifier ("sub" claim) so a Google
-- sign-in can find the right Flex account even when the e-mail differs.
-- Linking stays optional: accounts created with a phone number can attach
-- Google later from their profile.
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_sub VARCHAR(255);

-- PostgreSQL allows multiple NULL values in a unique index, so unlinked
-- accounts are unaffected.
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_google_sub ON users (google_sub)
    WHERE google_sub IS NOT NULL;
