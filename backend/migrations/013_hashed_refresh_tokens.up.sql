-- ============================================
-- Flex API - Migration 013: hashed refresh tokens
-- ============================================
-- Refresh tokens are now stored as SHA-256 digests in sessions.refresh_token.
-- Existing plaintext sessions remain valid: the API upgrades each row to the
-- hashed form the first time the raw token is presented.
--
-- The duplicated plaintext column on users is no longer used by the API. Clear
-- any legacy value so a database dump cannot be replayed as a session.

UPDATE users SET refresh_token = NULL WHERE refresh_token IS NOT NULL;

-- The lookup index already exists from 001_init. Recreate it defensively for
-- databases that were bootstrapped from an older schema dump.
CREATE INDEX IF NOT EXISTS idx_sessions_refresh_token ON sessions(refresh_token);
