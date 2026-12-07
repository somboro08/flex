-- ============================================
-- Flex API - Migration 011: app messaging & remote control
-- ============================================

-- Content shown inside the app (modal, bottom sheet or home card).
CREATE TABLE IF NOT EXISTS app_messages (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    kind        VARCHAR(20) NOT NULL CHECK (kind IN ('modal', 'bottomsheet', 'card')),
    title       VARCHAR(255) NOT NULL,
    body        TEXT NOT NULL,
    image_url   TEXT,
    cta_label   VARCHAR(100),
    cta_route   TEXT,
    audience    VARCHAR(20) NOT NULL DEFAULT 'all'
                CHECK (audience IN ('all', 'guests', 'authenticated')),
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    starts_at   TIMESTAMPTZ,
    ends_at     TIMESTAMPTZ,
    priority    INTEGER NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_app_messages_active
    ON app_messages (kind, is_active, priority DESC, created_at DESC);

-- Remote app control (blocked / forced update / message) and future flags.
CREATE TABLE IF NOT EXISTS app_settings (
    key         VARCHAR(100) PRIMARY KEY,
    value       JSONB NOT NULL,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
