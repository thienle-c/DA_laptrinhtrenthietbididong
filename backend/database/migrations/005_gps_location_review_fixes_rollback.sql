-- Rollback cho Migration 005 (dua cau truc 2 bang GPS ve trang thai sau Migration 004).
-- Script nay KHONG xoa bang location_shares / group_locations va KHONG xoa ban ghi toa do.
--
-- CANH BAO MAT DU LIEU PHU:
-- - Xoa cot consent_version se lam mat so phien chia se cua cac ban ghi hien tai.
-- - Chuyen DATETIME(3) ve DATETIME se cat bo phan mili-giay cua 3 cot thoi gian GPS.

DROP PROCEDURE IF EXISTS sp_cmp177_rollback_005;

DELIMITER $$
CREATE PROCEDURE sp_cmp177_rollback_005()
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND CONSTRAINT_NAME = 'chk_group_locations_consent_version'
  ) THEN
    ALTER TABLE group_locations
      DROP CHECK chk_group_locations_consent_version;
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE group_locations
      DROP COLUMN consent_version;
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE location_shares
      DROP COLUMN consent_version;
  END IF;

  ALTER TABLE location_shares
    MODIFY COLUMN consent_updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP;

  ALTER TABLE group_locations
    MODIFY COLUMN captured_at_utc DATETIME NOT NULL,
    MODIFY COLUMN received_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP;
END$$
DELIMITER ;

CALL sp_cmp177_rollback_005();
DROP PROCEDURE IF EXISTS sp_cmp177_rollback_005;
