-- Irreversible data cleanup: legacy plaintext refresh tokens cannot be
-- restored. Sessions keep working with the hashed values stored by the API.
SELECT 1;
