DROP INDEX IF EXISTS idx_notifications_pending_push;
ALTER TABLE notifications DROP COLUMN IF EXISTS push_sent_at;
