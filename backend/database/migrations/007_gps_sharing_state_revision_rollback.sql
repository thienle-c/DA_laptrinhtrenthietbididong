-- Rollback Migration 007: Gỡ cột state_revision khỏi location_shares.
-- Lưu ý: Chỉ gỡ siêu dữ liệu kiểm soát xung đột bật/tắt; giữ nguyên is_enabled, consent_version và group_locations.

SET @has_state_rev := (
  SELECT COUNT(*)
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'location_shares'
    AND COLUMN_NAME = 'state_revision'
);

SET @sql_drop_state_rev := IF(
  @has_state_rev > 0,
  'ALTER TABLE location_shares DROP COLUMN state_revision',
  'SELECT 1'
);
PREPARE stmt_drop_state_rev FROM @sql_drop_state_rev;
EXECUTE stmt_drop_state_rev;
DEALLOCATE PREPARE stmt_drop_state_rev;
