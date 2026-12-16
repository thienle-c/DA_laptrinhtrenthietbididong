-- Migration 004: Bo sung rang buoc toan ven va chi muc cho phan he GPS (Thien).
-- Ap dung mot lan tren database CMP177 hien huu (MySQL 8.0.16+) sau khi sao luu.
-- Khong chay tren database cai moi tu 00_cmp177_full_schema.sql phien ban da tich hop 004.
-- Khong xoa du lieu cu, khong DROP DATABASE va khong sua bang cua thanh vien khac.
--
-- Kiem tra truoc khi chay:
--   SELECT VERSION(), DATABASE(), @@session.time_zone;
--   SHOW TABLES LIKE 'location_shares';
--   SHOW TABLES LIKE 'group_locations';
--   SELECT CONSTRAINT_NAME, TABLE_NAME FROM information_schema.TABLE_CONSTRAINTS
--   WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN ('location_shares', 'group_locations');

SET time_zone = '+00:00';

-- 1. Dam bao hai bang GPS ton tai neu nang cap tu schema cu chua co bang GPS.
--    Neu hai bang da ton tai tu 00_cmp177_full_schema.sql, lenh nay giu nguyen du lieu.
CREATE TABLE IF NOT EXISTS location_shares (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  is_enabled TINYINT(1) NOT NULL DEFAULT 0,
  consent_updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (group_id, user_id),
  CONSTRAINT fk_location_shares_membership FOREIGN KEY (group_id, user_id)
    REFERENCES group_members(group_id, user_id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS group_locations (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_m DECIMAL(8,2) NULL,
  captured_at_utc DATETIME NOT NULL,
  received_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (group_id, user_id),
  KEY idx_group_locations_captured (group_id, captured_at_utc),
  CONSTRAINT fk_group_locations_share FOREIGN KEY (group_id, user_id)
    REFERENCES location_shares(group_id, user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Bo sung CHECK constraint va chi muc truy van chia se theo doan tren location_shares.
ALTER TABLE location_shares
  ADD CONSTRAINT chk_location_shares_is_enabled
    CHECK (is_enabled IN (0, 1)),
  ADD KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id);

-- 3. Bo sung CHECK constraint toa do/do chinh xac va chi muc do tuoi vi tri theo gio may chu.
ALTER TABLE group_locations
  ADD CONSTRAINT chk_group_locations_latitude
    CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000),
  ADD CONSTRAINT chk_group_locations_longitude
    CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000),
  ADD CONSTRAINT chk_group_locations_accuracy
    CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00),
  ADD KEY idx_group_locations_group_received (group_id, received_at_utc);
