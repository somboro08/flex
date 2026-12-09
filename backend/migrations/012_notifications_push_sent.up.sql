-- ============================================
-- Flex API - Migration 012: push delivery tracking
-- ============================================
-- push_sent_at is set when a notification has been handed to FCM for at
-- least one of the user's devices. Notifications that never reached a device
-- (for example because the user was signed out and had no registered token)
-- keep a NULL value so they can be delivered the next time the app registers.

ALTER TABLE notifications ADD COLUMN IF NOT EXISTS push_sent_at TIMESTAMPTZ;

-- Fast lookup of the notifications that still need a catch-up push when a
-- user signs in or registers a device again.
CREATE INDEX IF NOT EXISTS idx_notifications_pending_push
    ON notifications (user_id, created_at DESC)
    WHERE push_sent_at IS NULL AND is_read = FALSE;
