-- Migration 005: Hoan thien phan he Database GPS sau code review (Thien - Prompt 02.1 & 02.2).
-- Yeu cau: MySQL 8.0.19+ (ho tro CHECK constraint tu 8.0.16 va INSERT ... AS alias tu 8.0.19).
--
-- Tinh an toan (Idempotent & Khong ALTER thua):
--   - Chay an toan tren DB chua co 004, da co 004, chay do 004, chay do 005, hoac cai moi tu full schema.
--   - Kiem tra DATETIME_PRECISION truoc khi ALTER TABLE MODIFY COLUMN (khong ALTER khi da la DATETIME(3)).
--   - Kiem tra du lieu GPS & is_enabled hop le truoc khi them CHECK constraints (fail-fast bang SIGNAL 45000).
--   - Khong tu dong khoi phuc quyen chia se cu (is_enabled = 1, consent_version = 0) neu chua xac minh phien:
--     chuyen ve is_enabled = 0 va xoa dong group_locations chua co phien de bao ve quyen rieng tu.
--   - Khong xoa du lieu nghiep vu cua thanh vien khac, khong DROP DATABASE.
--   - Khong tu y chay len DB dung chung cmp177_tour_manager khi chua sao luu va chua duoc phe duyet.

SET time_zone = '+00:00';

-- 1. Dam bao hai bang GPS ton tai neu nang cap tu schema cu chua co bang GPS.
CREATE TABLE IF NOT EXISTS location_shares (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  is_enabled TINYINT(1) NOT NULL DEFAULT 0,
  consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0,
  consent_updated_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (group_id, user_id),
  CONSTRAINT fk_location_shares_membership FOREIGN KEY (group_id, user_id)
    REFERENCES group_members(group_id, user_id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS group_locations (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  consent_version BIGINT UNSIGNED NOT NULL DEFAULT 1,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_m DECIMAL(8,2) NULL,
  captured_at_utc DATETIME(3) NOT NULL,
  received_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (group_id, user_id),
  KEY idx_group_locations_captured (group_id, captured_at_utc),
  CONSTRAINT fk_group_locations_share FOREIGN KEY (group_id, user_id)
    REFERENCES location_shares(group_id, user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Thu tuc tam kiem tra information_schema & tinh hop le du lieu truoc khi ALTER.
DROP PROCEDURE IF EXISTS sp_cmp177_apply_005;

DELIMITER $$
CREATE PROCEDURE sp_cmp177_apply_005()
BEGIN
  DECLARE v_invalid_count BIGINT DEFAULT 0;

  -- 2a. Kiem tra du lieu hien huu truoc khi them CHECK constraints (fail-fast neu du lieu hong).
  SELECT COUNT(*) INTO v_invalid_count
  FROM location_shares
  WHERE is_enabled NOT IN (0, 1);
  IF v_invalid_count > 0 THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Migration 005 aborted: invalid location_shares.is_enabled values found.';
  END IF;

  SELECT COUNT(*) INTO v_invalid_count
  FROM group_locations
  WHERE latitude < -90.0000000 OR latitude > 90.0000000
     OR longitude < -180.0000000 OR longitude > 180.0000000
     OR (accuracy_m IS NOT NULL AND accuracy_m < 0.00);
  IF v_invalid_count > 0 THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Migration 005 aborted: invalid group_locations coordinates or negative accuracy_m found.';
  END IF;

  -- 2b. Them cot consent_version cho location_shares neu chua co.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE location_shares
      ADD COLUMN consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0 AFTER is_enabled;
  END IF;

  -- 2c. Them cot consent_version cho group_locations neu chua co.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE group_locations
      ADD COLUMN consent_version BIGINT UNSIGNED NOT NULL DEFAULT 1 AFTER user_id;
  END IF;

  -- 2d. Backfill an toan (luon chay ngoai khoi ADD COLUMN de phuc hoi duoc neu 005 bi gian doan giua chung).
  --     Khong tu dong khoi phuc quyen chia se cu (is_enabled = 1 nhung consent_version = 0):
  --     xoa toa do chua co phien hop le va chuyen trang thai ve tat (is_enabled = 0) de nguoi dung chu dong bat lai.
  DELETE gl
  FROM group_locations gl
  INNER JOIN location_shares ls
    ON ls.group_id = gl.group_id AND ls.user_id = gl.user_id
  WHERE ls.consent_version = 0;

  UPDATE location_shares
  SET is_enabled = 0,
      consent_updated_at_utc = UTC_TIMESTAMP(3)
  WHERE is_enabled = 1 AND consent_version = 0;

  -- 2e. Chi nang cap DATETIME(3) khi DATETIME_PRECISION chua phai 3 (khong ALTER thua).
  IF EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND COLUMN_NAME = 'consent_updated_at_utc'
      AND (DATETIME_PRECISION IS NULL OR DATETIME_PRECISION <> 3)
  ) THEN
    ALTER TABLE location_shares
      MODIFY COLUMN consent_updated_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3);
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND COLUMN_NAME IN ('captured_at_utc', 'received_at_utc')
      AND (DATETIME_PRECISION IS NULL OR DATETIME_PRECISION <> 3)
  ) THEN
    ALTER TABLE group_locations
      MODIFY COLUMN captured_at_utc DATETIME(3) NOT NULL,
      MODIFY COLUMN received_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3);
  END IF;

  -- 2f. Dam bao index idx_location_shares_group_enabled ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND INDEX_NAME = 'idx_location_shares_group_enabled'
  ) THEN
    ALTER TABLE location_shares
      ADD KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id);
  END IF;

  -- 2g. Dam bao index idx_group_locations_group_received ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND INDEX_NAME = 'idx_group_locations_group_received'
  ) THEN
    ALTER TABLE group_locations
      ADD KEY idx_group_locations_group_received (group_id, received_at_utc);
  END IF;

  -- 2h. Dam bao 5 CHECK constraints ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND CONSTRAINT_NAME = 'chk_location_shares_is_enabled'
  ) THEN
    ALTER TABLE location_shares
      ADD CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND CONSTRAINT_NAME = 'chk_group_locations_latitude'
  ) THEN
    ALTER TABLE group_locations
      ADD CONSTRAINT chk_group_locations_latitude
        CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND CONSTRAINT_NAME = 'chk_group_locations_longitude'
  ) THEN
    ALTER TABLE group_locations
      ADD CONSTRAINT chk_group_locations_longitude
        CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND CONSTRAINT_NAME = 'chk_group_locations_accuracy'
  ) THEN
    ALTER TABLE group_locations
      ADD CONSTRAINT chk_group_locations_accuracy
        CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND CONSTRAINT_NAME = 'chk_group_locations_consent_version'
  ) THEN
    ALTER TABLE group_locations
      ADD CONSTRAINT chk_group_locations_consent_version
        CHECK (consent_version >= 1);
  END IF;
END$$
DELIMITER ;

CALL sp_cmp177_apply_005();
DROP PROCEDURE IF EXISTS sp_cmp177_apply_005;
