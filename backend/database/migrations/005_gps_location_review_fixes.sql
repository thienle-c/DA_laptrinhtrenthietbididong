-- Migration 005: Hoan thien phan he Database GPS sau code review (Thien - Prompt 02.1).
-- Yeu cau: MySQL 8.0.19+ (ho tro CHECK constraint tu 8.0.16 va INSERT ... AS alias tu 8.0.19).
--
-- Tinh an toan (Idempotent):
--   - Chay an toan tren DB chua co 004, da co 004, chay do 004, hoac cai moi tu full schema.
--   - Khong xoa du lieu nghiep vu, khong DROP DATABASE, khong sua bang cua thanh vien khac.
--   - Khong tu y chay len DB dung chung khi chua sao luu va chua duoc chu so huu phe duyet.
--
-- Thay doi chinh:
--   1. Dam bao du 2 bang GPS, 4 CHECK va 2 index tu Migration 004 (xu ly ca truong hop 004 chay do).
--   2. Nang cap 3 cot thoi gian GPS sang DATETIME(3) voi DEFAULT CURRENT_TIMESTAMP(3):
--        - location_shares.consent_updated_at_utc
--        - group_locations.captured_at_utc
--        - group_locations.received_at_utc
--   3. Them cot consent_version tren location_shares va group_locations + CHECK (consent_version >= 1)
--      de chong goi GPS tu phien chia se cu lot vao sau khi tat/bat lai (ke ca trong cung 1 giay).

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

-- 2. Thu tuc tam kiem tra information_schema de ap dung idempotent (an toan khi 004 chay do).
DROP PROCEDURE IF EXISTS sp_cmp177_apply_005;

DELIMITER $$
CREATE PROCEDURE sp_cmp177_apply_005()
BEGIN
  -- 2a. Them cot consent_version cho location_shares neu chua co.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE location_shares
      ADD COLUMN consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0 AFTER is_enabled;
    -- Neu ban ghi cu dang bat chia se (is_enabled = 1), gan consent_version = 1.
    UPDATE location_shares
      SET consent_version = 1
      WHERE is_enabled = 1 AND consent_version = 0;
  END IF;

  -- 2b. Them cot consent_version cho group_locations neu chua co.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND COLUMN_NAME = 'consent_version'
  ) THEN
    ALTER TABLE group_locations
      ADD COLUMN consent_version BIGINT UNSIGNED NOT NULL DEFAULT 1 AFTER user_id;
    -- Dong bo consent_version tu location_shares cho cac dong toa do dang ton tai (neu co).
    UPDATE group_locations gl
      INNER JOIN location_shares ls
        ON ls.group_id = gl.group_id AND ls.user_id = gl.user_id
      SET gl.consent_version = GREATEST(ls.consent_version, 1);
  END IF;

  -- 2c. Nang cap 3 cot thoi gian GPS sang DATETIME(3) (chi trong 2 bang GPS).
  ALTER TABLE location_shares
    MODIFY COLUMN consent_updated_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3);

  ALTER TABLE group_locations
    MODIFY COLUMN captured_at_utc DATETIME(3) NOT NULL,
    MODIFY COLUMN received_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3);

  -- 2d. Dam bao index idx_location_shares_group_enabled ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND INDEX_NAME = 'idx_location_shares_group_enabled'
  ) THEN
    ALTER TABLE location_shares
      ADD KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id);
  END IF;

  -- 2e. Dam bao index idx_group_locations_group_received ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'group_locations'
      AND INDEX_NAME = 'idx_group_locations_group_received'
  ) THEN
    ALTER TABLE group_locations
      ADD KEY idx_group_locations_group_received (group_id, received_at_utc);
  END IF;

  -- 2f. Dam bao CHECK constraints tren location_shares ton tai.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'location_shares'
      AND CONSTRAINT_NAME = 'chk_location_shares_is_enabled'
  ) THEN
    ALTER TABLE location_shares
      ADD CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1));
  END IF;

  -- 2g. Dam bao CHECK constraints tren group_locations ton tai.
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
