-- Migration 007: Thêm cột state_revision vào location_shares để kiểm soát thứ tự thao tác bật/tắt
-- phía máy chủ (Optimistic Concurrency Control — FIX 08.1 PROMPT 08).
-- Chống trường hợp request bật chia sẻ bị timeout nhưng đến máy chủ muộn sau request tắt chia sẻ.
-- Idempotent, không làm mất dữ liệu hiện có, không chạm bảng của thành viên khác.

SET @has_state_rev := (
  SELECT COUNT(*)
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'location_shares'
    AND COLUMN_NAME = 'state_revision'
);

SET @sql_add_state_rev := IF(
  @has_state_rev = 0,
  'ALTER TABLE location_shares ADD COLUMN state_revision BIGINT UNSIGNED NOT NULL DEFAULT 0 AFTER consent_version',
  'SELECT 1'
);
PREPARE stmt_add_state_rev FROM @sql_add_state_rev;
EXECUTE stmt_add_state_rev;
DEALLOCATE PREPARE stmt_add_state_rev;

-- Backfill tối thiểu cho bản ghi đã có phiên chia sẻ.
UPDATE location_shares
SET state_revision = GREATEST(state_revision, consent_version)
WHERE consent_version > 0 AND state_revision = 0;
